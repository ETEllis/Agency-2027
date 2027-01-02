//go:build agencyllama && cgo

#include "runtime.h"
#include <llama.h>
#include <mtmd-helper.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>

extern int office_emit(uintptr_t, char *, int);
struct office_engine {
    struct llama_model *model;
    const struct llama_vocab *vocab;
    char *projector;
    mtmd_context *media;
    int context,threads;
};
struct office_call {
    office_engine *engine;
    struct llama_context *ctx;
    struct llama_batch_ext *batch;
    struct llama_sampler *sampler;
    mtmd_helper_gen_audio *speaker;
    atomic_bool cancelled;
    int n_in,n_out;
};

static pthread_once_t once = PTHREAD_ONCE_INIT;
static void quiet(enum ggml_log_level level, const char *text, void *data) {
    (void)level; (void)text; (void)data;
}
static void startup(void) {
    llama_log_set(quiet,NULL);
    mtmd_helper_log_set(quiet,NULL);
    llama_backend_init();
}

void office_model_close(office_engine *m) {
    if (!m) return;
    if (m->media) mtmd_free(m->media);
    if (m->model) llama_model_free(m->model);
    free(m->projector);
    free(m);
}
office_engine *office_model_open(const char *path, const char *projector, int context, int threads) {
    pthread_once(&once,startup);
    office_engine *m=calloc(1,sizeof(*m));
    if (!m) return NULL;
    struct llama_model_params params=llama_model_default_params();
    params.n_gpu_layers=0;
    m->model=llama_model_load_from_file(path,params);
    if (!m->model) {office_model_close(m);return NULL;}
    m->vocab=llama_model_get_vocab(m->model);
    m->context=context;
    m->threads=threads;
    if (projector && projector[0]) m->projector=strdup(projector);
    return m;
}
static bool aborted(void *p) {return atomic_load(&((office_call *)p)->cancelled);}
office_call *office_create(office_engine *m) {
    office_call *c=calloc(1,sizeof(*c));
    if (!c) return NULL;
    atomic_init(&c->cancelled,false);
    c->engine=m;
    return c;
}
void office_cancel(office_call *c){if(c)atomic_store(&c->cancelled,true);}
void office_destroy(office_call *c) {
    if(!c)return;
    if(c->speaker)mtmd_helper_gen_audio_free(c->speaker);
    if(c->sampler)llama_sampler_free(c->sampler);
    if(c->batch)llama_batch_ext_free(c->batch);
    if(c->ctx)llama_free(c->ctx);
    free(c);
}
int office_input(office_call *c){return c->n_in;}
int office_count(office_call *c){return c->n_out;}

static bool prepare(office_call *c,bool speech,bool media){
    office_engine *m=c->engine;
    if(media&&!m->media) {
        if(!m->projector)return false;
        struct mtmd_context_params mp=mtmd_context_params_default();
        mp.use_gpu=false;
        mp.warmup=false;
        mp.n_threads=m->threads;
        mp.image_max_tokens=512;
        m->media=mtmd_init_from_file(m->projector,m->model,mp);
        if(!m->media)return false;
    }
    struct llama_context_params opts=llama_context_default_params();
    opts.n_ctx=m->context;
    opts.n_batch=256;
    opts.n_ubatch=256;
    opts.n_threads=m->threads;
    opts.n_threads_batch=m->threads;
    opts.embeddings=speech;
    opts.abort_callback=aborted;
    opts.abort_callback_data=c;
    c->ctx=llama_init_from_model(m->model,opts);
    if(!c->ctx)return false;
    c->batch=llama_batch_ext_init(c->ctx);
    c->sampler=llama_sampler_init_greedy();
    return c->batch && c->sampler;
}

static int decode(office_call *c, const llama_token *tokens, int n, int base) {
    for(int off=0;off<n;){
        if(aborted(c))return -1;
        int size=n-off;
        if(size>256)size=256;
        llama_batch_ext_clear(c->batch);
        for(int i=0;i<size;i++){
            int k=llama_batch_ext_add_token(c->batch,0,tokens[off+i]);
            if(k<0)return -1;
            llama_pos pos=base+off+i;
            llama_batch_ext_set_pos(c->batch,k,&pos);
        }
        if(off+size==n)llama_batch_ext_set_output_logits(c->batch,size-1,true);
        if(llama_process(c->ctx,LLAMA_PROCESS_TYPE_DECODE,c->batch))return -1;
        off+=size;
    }
    return 0;
}
static int media_prompt(office_call *c,const char *prompt,const unsigned char *file,size_t size){
    mtmd_context *m=c->engine->media;
    struct mtmd_helper_bitmap_wrapper b=mtmd_helper_bitmap_init_from_buf(m,file,size,false,mtmd_helper_init_opt_default());
    if(b.video_ctx)mtmd_helper_video_free(b.video_ctx);
    if(!b.bitmap)return -3;
    const mtmd_bitmap *inputs[]={b.bitmap};
    mtmd_input_text text={prompt,strlen(prompt),false,true};
    mtmd_input_chunks *chunks=mtmd_input_chunks_init();
    int result=-3;
    if(chunks&&!mtmd_tokenize(m,chunks,&text,inputs,1)){
        if(mtmd_helper_get_n_tokens(chunks)+8>=(size_t)c->engine->context) result=-2;
        else {
            llama_pos past=0;
            if(!mtmd_helper_eval_chunks(m,c->ctx,chunks,0,0,256,true,&past)){
                c->n_in=past;
                result=0;
            }
        }
    }
    if(chunks)mtmd_input_chunks_free(chunks);
    mtmd_bitmap_free(b.bitmap);
    return result;
}
int office_run(office_call *c,const char *prompt,const char *grammar,int limit,const unsigned char *file,size_t size,uintptr_t out) {
    if(!prepare(c,false,size!=0))return size?-3:-1;
    office_engine *m=c->engine;
    if (grammar && grammar[0]) {
        struct llama_sampler *rule=llama_sampler_init_grammar(m->vocab,grammar,"root");
        if (!rule) return -1;
        struct llama_sampler *selection=llama_sampler_chain_init(llama_sampler_chain_default_params());
        llama_sampler_chain_add(selection,rule);
        llama_sampler_chain_add(selection,c->sampler);
        c->sampler=selection;
    }
    if(size){
        int result=media_prompt(c,prompt,file,size);
        if(result!=0)return result;
    } else {
        int n=-llama_tokenize(m->vocab,prompt,(int)strlen(prompt),NULL,0,false,true);
        if(n<=0||n+8>=m->context)return -2;
        llama_token *tokens=calloc((size_t)n,sizeof(*tokens));
        if(!tokens)return -1;
        int count=llama_tokenize(m->vocab,prompt,(int)strlen(prompt),tokens,n,false,true);
        int result=count==n?decode(c,tokens,n,0):-1;
        free(tokens);
        if(result)return result;
        c->n_in=n;
    }
    for(int pos=c->n_in;pos<m->context&&c->n_out<limit;pos++){
        if(aborted(c))return -1;
        llama_token next=llama_sampler_sample(c->sampler,c->ctx,-1);
        if(llama_vocab_is_eog(m->vocab,next))return 0;
        char buf[4096];
        int len=llama_token_to_piece(m->vocab,next,buf,sizeof(buf),0,false);
        if(len<0)return -1;
        c->n_out++;
        if(len&&office_emit(out,buf,len))return -1;
        if(decode(c,&next,1,pos))return -1;
    }
    return -4;
}

int office_speak(office_call *c,const char *prompt,const char **data,size_t *count){
    if(!prepare(c,true,true))return -1;
    c->speaker=mtmd_helper_gen_audio_init(c->ctx,c->engine->media);
    if(!c->speaker)return -1;
    struct mtmd_helper_gen_audio_inp input=mtmd_helper_gen_audio_inp_default();
    input.prompt=prompt;
    input.prompt_len=strlen(prompt);
    input.out_type=MTMD_HELPER_GEN_AUDIO_OUTTYPE_WAV;
    input.lang="en";
    input.temp=0.4;
    if(mtmd_helper_gen_audio_set_input(c->speaker,&input))return -1;
    int left;
    do{
        if(aborted(c))return -1;
        left=mtmd_helper_gen_audio_step_prompt(c->speaker,256);
    }while(left>0);
    if(left<0)return -1;
    const float *h=llama_get_embeddings_ith(c->ctx,-1);
    for(int i=0;i<1400;i++){
        if(aborted(c))return -1;
        const float *out=NULL;
        bool stop=false;
        llama_token next=mtmd_helper_gen_audio_next_is_text(c->speaker)?llama_sampler_sample(c->sampler,c->ctx,-1):LLAMA_TOKEN_NULL;
        if(mtmd_helper_gen_audio_step_gen(c->speaker,next,h,&out,&stop))return -1;
        if(stop||!out){int rate;int64_t samples;return mtmd_helper_gen_audio_get_output(c->speaker,&rate,data,count,&samples);}
        h=out;
    }
    return -1;
}
