// Optional CPU-only decoder for the Studio voice lane. Uses the installed
// whisper.cpp library. The host supplies 16 kHz mono little-endian PCM on
// stdin, the trusted model and CPU backend as arguments. No listener or files.
#include <whisper.h>
#include <ggml-backend.h>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

int main(int argc, char **argv) {
    if (argc != 4 || argv[1][0] != '/' || argv[2][0] != '/') {
        std::fprintf(stderr, "Usage: agency-listen /model.bin /libggml-cpu.so en < input.pcm\n");
        return 2;
    }
    std::vector<float> samples;
    std::array<unsigned char,8192> buf{};
    while (size_t n = std::fread(buf.data(),1,buf.size(),stdin)) {
        if (n%2 || samples.size()+n/2 > 60*WHISPER_SAMPLE_RATE) return 3;
        for(size_t i=0;i<n;i+=2) {
            auto value=static_cast<int16_t>(buf[i]|static_cast<uint16_t>(buf[i+1])<<8);
            samples.push_back(static_cast<float>(value)/32768.0f);
        }
    }
    if (samples.empty() || std::ferror(stdin)) return 3;
    const char *accelerate=std::getenv("AGENCY_WHISPER_BLAS");
    if (accelerate && accelerate[0]=='/' && !ggml_backend_load(accelerate)) return 4;
    if (!ggml_backend_load(argv[2])) return 4;
    auto params=whisper_context_default_params();
    params.use_gpu=false;
    auto *ctx=whisper_init_from_file_with_params(argv[1],params);
    if (!ctx) return 5;
    auto opts=whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    opts.language=argv[3];
    opts.n_threads=2;
    opts.no_context=true;
    opts.no_timestamps=true;
    opts.print_realtime=false;
    opts.print_progress=false;
    opts.print_timestamps=false;
    opts.print_special=false;
    opts.greedy.best_of=1;
    opts.temperature_inc=0;
    int rc=whisper_full(ctx,opts,samples.data(),static_cast<int>(samples.size()));
    if (rc==0) {
        for(int n=0;n<whisper_full_n_segments(ctx);++n) {
            auto text=whisper_full_get_segment_text(ctx,n);
            if (text) std::fputs(text,stdout);
        }
        std::fputc('\n',stdout);
    }
    whisper_free(ctx);
    return rc==0 ? 0 : 6;
}
