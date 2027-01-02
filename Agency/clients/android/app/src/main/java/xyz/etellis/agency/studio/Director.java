package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.Manifest;
import android.animation.ValueAnimator;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.AudioFormat;
import android.media.MediaDataSource;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.speech.RecognitionListener;
import android.speech.SpeechRecognizer;
import android.speech.tts.TextToSpeech;
import android.speech.tts.Voice;
import android.speech.tts.UtteranceProgressListener;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONObject;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

final class Director {
    static final int MIC=11;
    private final MainActivity a;
    private final ExecutorService listen = Executors.newFixedThreadPool(2);
    private AlertDialog call;
    private VoiceFold fold;
    private Button homePhone;
    private int requestedMic=-1;
    private boolean airborne,returning,restoreDim,homeOrigin,direct,settingsReady;
    private String notice="";
    private final View.OnLayoutChangeListener sizeListener=(view,l,t,r,b,oldL,oldT,oldR,oldB)->{
        if(airborne&&(r-l!=oldR-oldL||b-t!=oldB-oldT)){
            fold.setLayoutParams(flightBounds(view));
            if(homeOrigin)positionKey(homePhone,view);
        }
    };
    private final Runnable land=this::landIfQuiet;
    private final Runnable landed=()->returnToPanel(true);
    private final Handler audioUI=new Handler(Looper.getMainLooper());
    private final ConcurrentHashMap<String,Levels> utterances=new ConcurrentHashMap<>();
    private int utteranceNumber,playbackEpoch;
    private Levels playing;
    private long started;
    private int lastBucket;
    private final Runnable sampleOutput=this::playbackLevel;
    private TextToSpeech tts;
    private boolean localOutput, listening, speaking;
    private SpeechRecognizer recognizer;
    private LocalUtterance localRecording;
    private boolean useLocalRecorder;
    private MediaPlayer player;
    private String room="",job="",fast="local",deep="",voice="local:default",previous="";
    private int revision=-1, current, generation, callID,spokenLength,jobRevision;
    private Button mic,submit,first,review;
    private CheckBox hostAudio, readAloud,handsFree;
    private EditText input;
    private TextView note,quick,analysis;
    private LinearLayout history;
    private OfficeClient.Stream active;
    private String transcript="",fastText="",deepText="";
    Director(MainActivity activity){a=activity;}

    private static void rim(Button phone,boolean parked){
        if(phone!=null&&phone.getBackground() instanceof VoiceKey)
            ((VoiceKey)phone.getBackground()).parked(parked);
    }
    void homeKey(Button phone){
        homePhone=phone;
        if(airborne){
            rim(phone,false);
            if(!homeOrigin)return;
            phone.post(()->{
                if(airborne&&homeOrigin&&homePhone==phone&&fold.getParent() instanceof View)
                    positionKey(phone,(View)fold.getParent());
            });
        }
    }
    private void issue(String text){
        notice=text;
        note.setText(text);
    }
    void dial(String roomID,String initial){
        if(stopFloating()||requestedMic==callID)return;
        if(!a.owner()&&roomID.isEmpty()){a.toast("Choose a room first.");return;}
        open(roomID,"",initial);
        if(call==null)return;
        if(!a.online||a.client==null||a.find("rooms",room)==null){
            issue("Reconnect to call Director. You can still type.");return;
        }
        // Local capture can start before the office replies. Automatic turns
        // require a separately verified local route and an empty original draft.
        homeOrigin=true;
        direct=initial.trim().isEmpty();
        listen();
    }

    void open(String roomID,String jobID,String initial) {
        if(stopFloating())return;
        close();
        String choice=roomID;
        if(choice.isEmpty()&&a.find("rooms","desk")!=null)choice="desk";
        if(choice.isEmpty()&&!items(a.state,"rooms").isEmpty())choice=items(a.state,"rooms").get(0).optString("id");
        if(choice.isEmpty()){a.toast("Create a room first.");return;}
        final int identity=++callID;
        room=choice;job=jobID;
        JSONObject chosenJob=a.find("jobs",job);
        jobRevision=chosenJob==null?0:chosenJob.optInt("revision");
        previous="";current=0;revision=-1;fast="local";deep="";voice="local:default";
        LinearLayout card=a.vertical();
        a.label(card,a.name("rooms",room)+" · "+a.state.optString("host"));
        boolean omni=SetupChoices.omni(a);
        useLocalRecorder=omni&&(!a.setup.api.hasRecognizer(a)||!a.setup.canDictate());
        boolean hasEngine=a.setup.api.hasVoiceEngine(a);
        a.text(card,useLocalRecorder?"Speak in English, then pause or tap the ribbon to finish. Back cancels. Up to 30 seconds on this device.":
                "Tap the phone to listen. Tap the floating ribbon or go back to stop.",14,a.muted);
        if(a.owner()&&!omni&&(!hasEngine||!a.setup.api.hasRecognizer(a)))
            a.button(card,"Set up offline voice",false,a.setup::open);
        fold=new VoiceFold(a);
        fold.setSoundEffectsEnabled(false);
        fold.setOnClickListener(v->{
            if(localRecording!=null&&listening)localRecording.finish();
            else stopFloating();
        });
        input=a.edit(card,"Talk or type",initial,true);
        LinearLayout controls=a.row(card);
        controls.setGravity(Gravity.CENTER);
        if(a.compactText())controls.setOrientation(LinearLayout.VERTICAL);
        mic=a.phoneButton(controls,a.dp(60),()->{homeOrigin=false;direct=false;listen();});
        mic.setContentDescription("Listen on this device");
        mic.setTooltipText("Listen on this device");
        a.button(controls,"Interrupt",false,()->{stopInput();interrupt();note.setText("Interrupted. Your work stays in the room.");});
        submit=a.button(controls,"Ask",true,this::ask);
        note=a.text(card,"Opening voice session…",14,a.muted);
        note.setAccessibilityLiveRegion(android.view.View.ACCESSIBILITY_LIVE_REGION_POLITE);
        note.setTextIsSelectable(false);
        submit.setEnabled(false);
        a.label(card,"Director");
        quick=a.text(card,"",16,a.ink);
        a.label(card,"Advisory review");
        analysis=a.text(card,"",15,a.muted);
        LinearLayout tools=a.row(card);
        first=a.button(tools,"Spoken answer",false,()->a.choose("Speaking model",a.models(),p->{interrupt();fast=p.optString("id");setLabels();}));
        review=a.button(tools,"Review model",false,()->{
            List<JSONObject> options=a.models();options.add(0,json("id","","name","Off"));
            a.choose("Reasoning model",options,p->{interrupt();deep=p.optString("id");setLabels();});
        });
        readAloud=a.toggle(card,"Read responses on this device",true);
        hostAudio=a.toggle(card,"Use the office voice",false);
        handsFree=a.toggle(card,"Hands-free local turns",false);
        hostAudio.setOnCheckedChangeListener((v,b)->{interrupt();setLabels();});
        readAloud.setOnCheckedChangeListener((v,b)->{if(!b)silence();setLabels();});
        a.button(card,chosenJob==null?"Prepare assignment":"Review revised brief",false,this::assign);
        a.button(card,"Refresh transcript",false,()->history(identity));
        history=a.vertical();card.addView(history,-1,-2);
        call=a.dialog("Director",card);
        call.setOnDismissListener(d->{if(callID==identity)close();});
        if(hasEngine&&tts==null)try{tts=new TextToSpeech(a,status->audioUI.post(()->{
            if(identity!=callID||call==null||tts==null||status!=TextToSpeech.SUCCESS||tts.getVoices()==null)return;
            tts.setOnUtteranceProgressListener(new PlaybackEvents());
            Locale local=Locale.getDefault();
            List<Voice> choices=SetupChoices.offlineVoices(tts.getVoices(),local);
            Voice fallback=SetupChoices.preferredVoice(choices,a.setup.localVoice(),local);
            localOutput=fallback!=null&&tts.setVoice(fallback)==TextToSpeech.SUCCESS;
        }));}catch(RuntimeException unavailable){localOutput=false;}
        a.read(c->a.setup.api.call(c,"voice/settings",null),config->{
            if(identity!=callID)return;
            String profile=config.optString("fast");
            fast=profile.isEmpty()?FirstRun.defaultProfile(a.models(),a.state.optString("defaultModel","local")):profile;
            deep=config.optString("deep");
            JSONObject assignments=config.optJSONObject("assignments");
            voice=assignments==null?config.optString("voice"):assignments.optString("director.lead",config.optString("voice"));
            if(a.setup.hostPlayback()&&(voice.startsWith("local:")||!a.state.optBoolean("localOnly",true)))hostAudio.setChecked(true);
            else if(omni&&!hasEngine){
                voice="local:agency-female";hostAudio.setChecked(true);
            }
            settingsReady=true;
            setLabels();
        });
        history(identity);
    }
    boolean floating(){return airborne;}
    boolean usingAudio(){
        return airborne||listening||speaking||recognizer!=null||player!=null||!utterances.isEmpty()
                ||active!=null&&readAloud!=null&&readAloud.isChecked();
    }
    private boolean isRecordingOrSpeaking(){return listening||speaking;}
    private FrameLayout.LayoutParams flightBounds(View stage){
        // Use the space above the editor on a tall phone. Keep the handset,
        // composer and Go key accessible while a conversation is in flight.
        boolean upright=stage.getHeight()>stage.getWidth()*1.18f;
        int width=Math.min(a.dp(458),Math.max(a.dp(120),Math.round(stage.getWidth()*(upright?.78f:.72f))));
        int height=Math.min(Math.round(.64f*width),Math.max(a.dp(96),stage.getHeight()-a.dp(32)));
        FrameLayout.LayoutParams frame=new FrameLayout.LayoutParams(width,height,Gravity.TOP|Gravity.CENTER_HORIZONTAL);
        frame.topMargin=Math.max(0,Math.round(stage.getHeight()*(upright?.265f:.46f)-height*.5f));
        return frame;
    }
    private void positionKey(Button key,View stage){
        if(key==null||stage==null||!key.isAttachedToWindow()||key.getWidth()==0)return;
        int[] origin=new int[2],host=new int[2];
        key.getLocationOnScreen(origin);
        stage.getLocationOnScreen(host);
        float dx=origin[0]+key.getWidth()*.5f-host[0]-stage.getWidth()*.5f;
        FrameLayout.LayoutParams frame=flightBounds(stage);
        float dy=origin[1]+key.getHeight()*.5f-host[1]-frame.topMargin-frame.height*.5f;
        fold.anchor(dx,dy,Math.min(key.getWidth(),key.getHeight()));
    }
    // The handset rim becomes the projected ribbon. The existing panel stays
    // alive, retaining transcript, edits, consent switches and scroll position.
    private void takeOff(){
        audioUI.removeCallbacks(land);
        audioUI.removeCallbacks(landed);
        returning=false;
        if(fold==null||call==null||a.isFinishing()||a.isDestroyed())return;
        if(airborne){fold.flying(true);return;}
        Window window=call.getWindow();
        if(window==null)return;
        FrameLayout stage=(FrameLayout)a.frame.getParent();
        if(stage==null)return;
        if(homePhone==null||!homePhone.isAttachedToWindow())homeOrigin=false;
        Button source=homeOrigin?homePhone:mic;
        positionKey(source,stage);
        InputMethodManager ime=a.getSystemService(InputMethodManager.class);
        if(ime!=null){
            if(input.getWindowToken()!=null)ime.hideSoftInputFromWindow(input.getWindowToken(),0);
            if(source.getWindowToken()!=null)ime.hideSoftInputFromWindow(source.getWindowToken(),0);
        }
        restoreDim=(window.getAttributes().flags&WindowManager.LayoutParams.FLAG_DIM_BEHIND)!=0;
        window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
        window.getDecorView().animate().cancel();
        call.hide();
        airborne=true;
        rim(homePhone,false);rim(mic,false);
        fold.flying(true);
        stage.addOnLayoutChangeListener(sizeListener);
        stage.addView(fold,flightBounds(stage));
        fold.requestFocus();
        a.feedback.lift();
        a.backHandling();
    }
    private void landIfQuiet(){
        if(!airborne||isRecordingOrSpeaking()||returning)return;
        if(!ValueAnimator.areAnimatorsEnabled()){returnToPanel(true);return;}
        returning=true;
        if(homeOrigin&&fold.getParent() instanceof View)positionKey(homePhone,(View)fold.getParent());
        fold.flying(false);
        // Audio was already released. This only hands the final projected
        // perimeter back to the physical key and reveals the same panel.
        audioUI.postDelayed(landed,285);
    }
    private void returnToPanel(boolean show){
        audioUI.removeCallbacks(land);
        audioUI.removeCallbacks(landed);
        returning=false;
        if(!airborne)return;
        airborne=false;
        if(fold.getParent() instanceof ViewGroup){
            ViewGroup stage=(ViewGroup)fold.getParent();
            stage.removeOnLayoutChangeListener(sizeListener);
            stage.removeView(fold);
        }
        rim(mic,true);rim(homePhone,true);
        homeOrigin=direct=false;
        if(!a.isDestroyed())a.backHandling();
        if(!show||call==null||a.isFinishing()||a.isDestroyed())return;
        Window window=call.getWindow();
        if(window==null)return;
        if(restoreDim)window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
        View panel=window.getDecorView();
        boolean animate=ValueAnimator.areAnimatorsEnabled();
        panel.setAlpha(animate?.22f:1f);
        panel.setScaleY(animate?.9f:1f);
        panel.setTranslationY(animate?a.dp(10):0);
        call.show();
        if(animate)panel.animate().alpha(1).scaleY(1).translationY(0).setDuration(215).start();
        mic.requestFocus();
        a.feedback.emit(StudioFeedback.Cue.DOCK,mic);
    }
    private void afterAudio(){
        if(!airborne||isRecordingOrSpeaking())return;
        // Consecutive on-device utterances and hands-free turns can hand off
        // in the same event loop. There is no audio delay or extra recording.
        audioUI.removeCallbacks(land);
        audioUI.postDelayed(land,ValueAnimator.areAnimatorsEnabled()?92:0);
    }
    private void captureState(boolean active){
        listening=active;
        if(fold==null)return;
        if(active)takeOff();
        fold.listening(active);
        if(!active)afterAudio();
    }
    private void playbackState(boolean active){
        speaking=active;
        if(fold==null)return;
        if(active)takeOff();
        fold.speaking(active);
        if(!active)afterAudio();
    }
    boolean stopFloating(){
        if(!airborne)return false;
        if(returning){returnToPanel(true);return true;}
        // Stop both physical paths first. A network cancellation and the
        // visible return are independent of permission to record or play.
        stopInput();
        interrupt(true);
        if(note!=null)issue("Voice stopped. Your work stays in the room.");
        audioUI.removeCallbacks(land);
        landIfQuiet();
        return true;
    }

    private void history(int id){
        if(active!=null){a.toast("Interrupt the current reply before refreshing.");return;}
        String selected=room;
        a.read(c->a.setup.api.call(c,"voice/transcript?room="+Uri.encode(selected)+"&session=director",null),r->{
            if(callID!=id || !selected.equals(room)||active!=null)return;
            revision=r.optInt("revision");
            submit.setEnabled(true);
            history.removeAllViews();
            List<JSONObject> events=items(r,"events");
            int start=Math.max(0,events.size()-40);
            if(start>0)a.text(history,"Showing the latest 40 transcript events.",13,a.muted);
            for(int i=events.size()-1;i>=start;i--){
                JSONObject e=events.get(i);
                if("done".equals(e.optString("kind")))continue;
                a.label(history,e.optString("kind")+" · "+e.optString("lane")+" · "+e.optInt("revision"));
                a.text(history,e.optString("text"),14,a.ink);
            }
            if(notice.isEmpty()&&!listening)note.setText("Connected · revision "+revision);
        });
    }
    private boolean local(String id){
        JSONObject profile=a.find("profiles",id);
        return profile!=null&&profile.optBoolean("local");
    }
    private boolean hosted() {
        return !local(fast) || !deep.isEmpty()&&!local(deep)
            || readAloud.isChecked()&&hostAudio.isChecked()&&!voice.startsWith("local:");
    }
    private void setLabels(){
        first.setText("Answer · "+a.name("profiles",fast));
        review.setText("Review · "+(deep.isEmpty()?"Off":a.name("profiles",deep)));
        if(hosted()||useLocalRecorder)handsFree.setChecked(false);
        handsFree.setEnabled(!hosted()&&!useLocalRecorder);
        if(useLocalRecorder)handsFree.setText("Tap the phone for each Liquid recording");
        hostAudio.setEnabled(readAloud.isChecked());
    }
    private void ask(){
        if(revision<0||!a.online){a.toast("Reconnect and refresh the transcript first.");return;}
        String words=a.value(input);
        if(words.isEmpty()){input.setError("Enter your request.");return;}
        stopInput();
        if(hosted())a.confirm("Use hosted profiles?","The selected providers may receive your request and room context. Charges may apply.","Send turn",()->send(words,false));
        else send(words,true);
    }
    private boolean readyProfile(String id){
        JSONObject profile=a.find("profiles",id);
        return profile!=null&&profile.optBoolean("local")&&profile.optBoolean("ready");
    }
    private boolean localTurnReady(){
        return settingsReady&&revision>=0&&a.online&&a.client!=null&&a.find("rooms",room)!=null&&
                readyProfile(fast)&&(deep.isEmpty()||readyProfile(deep))&&!hosted();
    }
    static boolean offlinePlayback(boolean office,String voice,boolean androidReady){
        return office?voice.startsWith("local:"):androidReady;
    }
    private boolean automaticTurn(String before){
        return before.isEmpty()&&localTurnReady()&&(handsFree.isChecked()||
                direct&&offlinePlayback(hostAudio.isChecked(),voice,localOutput&&tts!=null));
    }
    private void send(String text,boolean localOnly){
        if(call==null||a.client==null)return;
        if(localOnly&&hosted()){issue("The voice route changed. Review the profiles before sending.");return;}
        notice="";
        interrupt();
        final int update=++generation;
        final OfficeClient office=a.client;
        final OfficeClient.Stream socket=new OfficeClient.Stream();
        active=socket;fastText="";deepText="";spokenLength=0;previous=text;input.setText("");
        quick.setText("");analysis.setText("");note.setText("Waiting for Director…");
        JSONObject body=json("room",room,"session","director","job",job,"text",text,"revision",revision,"fast",fast,"deep",deep,"localOnly",localOnly);
        listen.execute(()->{
            try{
                a.setup.api.turn(office,body,socket,e->a.ui.post(()->{if(update==generation&&call!=null&&a.client==office)receive(e);}));
            }catch(Exception error){
                a.ui.post(()->{
                    if(update!=generation||call==null||a.client!=office)return;
                    active=null;note.setText(error.getMessage()+" Refresh before continuing.");
                    if(a.value(input).isEmpty())input.setText(text);
                    silence();stopInput();
                });
            }
        });
        if(localOnly&&!useLocalRecorder&&handsFree.isChecked()&&localTurnReady())listen();
    }
    private void receive(JSONObject e){
        String kind=e.optString("kind"),lane=e.optString("lane"),text=e.optString("text");
        if("transcript".equals(kind)){
            revision=e.optInt("revision");current=revision;
            note.setText("Listening · revision "+revision);return;
        }
        if(e.optInt("revision")!=current)return;
        if(kind.equals("stale")){stopInput();interrupt();issue("A newer turn replaced this answer. Refresh the conversation.");return;}
        if(kind.equals("error")){
            issue(text);
            if(lane.equals("fast")){silence();stopInput();}
            return;
        }
        if(kind.equals("done")){
            active=null;
            if(notice.isEmpty())note.setText("Responded · "+e.optLong("latencyMs")+" ms");
            return;
        }
        boolean end="final".equals(kind);
        if(!end&&!"delta".equals(kind))return;
        if("deep".equals(lane)){
            deepText=end?text:deepText+text;
            analysis.setText((end?"Review · ":"Checking · ")+deepText);
        }else{
            fastText=end?text:fastText+text;quick.setText((end?"":"Provisional · ")+fastText);
            if(readAloud.isChecked()){
                if(hostAudio.isChecked()&&end){
                    int stamp=generation,epoch=playbackEpoch;
                    JSONObject payload=json("voice",voice,"text",fastText,"room",room,"session","director","revision",revision);
                    a.read(c->a.setup.api.preview(c,payload),bytes->{
                        if(stamp!=generation||epoch!=playbackEpoch||call==null||!readAloud.isChecked()||!hostAudio.isChecked())return;
                        if(bytes==null||bytes.length==0){issue("No audio returned. Read the answer here.");return;}
                        play(bytes);
                    });
                }else if(!hostAudio.isChecked()){
                    int split=end?fastText.length():Math.max(fastText.lastIndexOf('.'),Math.max(fastText.lastIndexOf('?'),fastText.lastIndexOf('!')))+1;
                    if(split>spokenLength){
                        String words=fastText.substring(spokenLength,split).trim();spokenLength=split;
                        if(!words.isEmpty()&&tts!=null&&localOutput)speakLocal(words);
                        else if(!localOutput)note.setText("No offline voice for your language. Text is available.");
                    }
                }
            }
        }
    }
    // Recognizers report dB on different scales. Learn the ambient floor
    // before speech, freeze it during speech and reject invalid samples.
    static final class MicLevels {
        float floor=Float.NaN;
        boolean began;
        float sample(float db){
            if(!Float.isFinite(db))return 0;
            if(Float.isNaN(floor))floor=began?(db<0?-48f:0f):db;
            if(!began){
                if(db<floor)floor=db;
                else if(db-floor<1.5f)floor+=.1f*(db-floor);
            }
            float span=floor<-15?36f:10f;
            return Math.max(0,Math.min(1,(db-floor-.75f)/span));
        }
    }

    // Audio callbacks can run ahead of playback. Store only a short, bounded
    // envelope of normalized PCM measurements. No audio callback bytes escape.
    static final class Levels {
        static final int INTERVAL_MS=40;
        private int rate,encoding,channels,window,samples,filled;
        private double energy;
        private float[] envelope;
        private ByteBuffer media;
        private int stride;

        synchronized void begin(int sampleRate,int format,int count){
            if(sampleRate<8000||sampleRate>192000||count<1||count>8)return;
            if(format!=AudioFormat.ENCODING_PCM_16BIT&&format!=AudioFormat.ENCODING_PCM_8BIT&&
                    format!=AudioFormat.ENCODING_PCM_FLOAT)return;
            rate=sampleRate;encoding=format;channels=count;
            window=sampleRate*INTERVAL_MS/1000*count;
            stride=format==AudioFormat.ENCODING_PCM_16BIT?2:format==AudioFormat.ENCODING_PCM_FLOAT?4:1;
        }
        synchronized int elapsed(int frames){return rate==0?0:(int)(frames*1000L/rate);}
        private static float level(double value,int n){
            if(n<=0||value<=0)return 0f;
            double rms=Math.sqrt(value/n);
            // Map -53 dBFS through -14 dBFS onto the visible span.
            return (float)Math.max(0,Math.min(1,(20*Math.log10(rms)+53)/39));
        }
        private double square(ByteBuffer b,int offset){
            double x;
            if(encoding==AudioFormat.ENCODING_PCM_16BIT)x=b.getShort(offset)/32768.0;
            else if(encoding==AudioFormat.ENCODING_PCM_8BIT)x=((b.get(offset)&255)-128)/128.0;
            else x=b.getFloat(offset);
            return Double.isFinite(x)?x*x:0;
        }
        synchronized void accept(byte[] pcm){
            if(window==0||pcm==null||pcm.length==0)return;
            if(envelope==null)envelope=new float[1500];
            ByteBuffer b=ByteBuffer.wrap(pcm).order(ByteOrder.nativeOrder());
            for(int i=0;i<=pcm.length-stride&&filled<envelope.length;i+=stride){
                energy+=square(b,i);
                if(++samples>=window){
                    envelope[filled++]=level(energy,samples);
                    samples=0;energy=0;
                }
            }
        }
        synchronized float at(int bucket){
            if(bucket<0)return -1;
            if(media!=null){
                long start=(long)bucket*window*stride;
                if(start>=media.limit())return -1;
                int end=Math.min((int)start+window*stride,media.limit()),n=0;
                double sum=0;
                for(int i=(int)start;i<=end-stride;i+=stride){sum+=square(media,i);n++;}
                return level(sum,n);
            }
            if(envelope==null)return -1;
            return bucket<filled?envelope[bucket]:-1;
        }

        static Levels wav(byte[] audio){
            if(audio==null||audio.length<44)return null;
            ByteBuffer b=ByteBuffer.wrap(audio).order(ByteOrder.LITTLE_ENDIAN);
            if(b.getInt(0)!=0x46464952||b.getInt(8)!=0x45564157)return null;
            Levels result=new Levels();
            for(int start=12;start<=audio.length-8;){
                int tag=b.getInt(start),size=b.getInt(start+4),data=start+8;
                if(size<0||size>audio.length-data)return null;
                if(tag==0x20746d66&&size>=16){
                    int codec=b.getShort(data),bits=b.getShort(data+14);
                    int fmt=codec==1&&bits==16?AudioFormat.ENCODING_PCM_16BIT:
                            codec==1&&bits==8?AudioFormat.ENCODING_PCM_8BIT:
                            codec==3&&bits==32?AudioFormat.ENCODING_PCM_FLOAT:0;
                    result.begin(b.getInt(data+4),fmt,b.getShort(data+2));
                    if(result.window==0||result.stride*result.channels!=b.getShort(data+12))return null;
                }else if(tag==0x61746164&&result.window>0&&size>0){
                    // Slice the exact buffer MediaPlayer already owns. Release it
                    // with playback and measure only the currently playing window.
                    b.position(data);b.limit(data+size);
                    result.media=b.slice().order(ByteOrder.LITTLE_ENDIAN);
                    return result;
                }
                start=data+size+(size&1);
            }
            return null;
        }
    }

    private void speakLocal(String words){
        String id=callID+"-"+generation+"-"+(++utteranceNumber);
        a.feedback.quiet();
        utterances.put(id,new Levels());
        if(tts.speak(words,TextToSpeech.QUEUE_ADD,null,id)==TextToSpeech.ERROR){
            utterances.remove(id);
            note.setText("Speech unavailable. You can still read the answer.");
        }
    }

    private final class PlaybackEvents extends UtteranceProgressListener {
        @Override public void onBeginSynthesis(String id,int rate,int format,int channels){
            Levels track=utterances.get(id);
            if(track!=null)track.begin(rate,format,channels);
        }
        @Override public void onAudioAvailable(String id,byte[] audio){
            Levels track=utterances.get(id);
            if(track!=null)track.accept(audio);
        }
        @Override public void onStart(String id){
            long when=SystemClock.uptimeMillis();
            audioUI.post(()->{
                Levels track=utterances.get(id);
                if(track==null||fold==null||call==null)return;
                audioUI.removeCallbacks(sampleOutput);
                playing=track;started=when;lastBucket=-1;
                playbackState(true);
                playbackLevel();
            });
        }
        @Override public void onRangeStart(String id,int start,int end,int frame){
            long when=SystemClock.uptimeMillis();
            audioUI.post(()->{
                if(frame>=0&&playing!=null&&utterances.get(id)==playing)started=when-playing.elapsed(frame);
            });
        }
        private void finished(String id){
            audioUI.post(()->{
                Levels track=utterances.remove(id);
                if(track==null||track!=playing)return;
                audioUI.removeCallbacks(sampleOutput);
                playing=null;playbackState(false);
            });
        }
        @Override public void onDone(String id){finished(id);}
        @Override public void onStop(String id,boolean interrupted){finished(id);}
        @Override public void onError(String id){finished(id);}
        @Override public void onError(String id,int errorCode){finished(id);}
    }

    private void playbackLevel(){
        if(!speaking||fold==null||playing==null||call==null)return;
        long elapsed=SystemClock.uptimeMillis()-started;
        if(player!=null){
            try{elapsed=player.getCurrentPosition();}
            catch(IllegalStateException error){silence();return;}
        }
        int bucket=(int)(elapsed/Levels.INTERVAL_MS);
        if(bucket>lastBucket){
            float measured=playing.at(bucket);
            if(measured>=0){fold.output(measured);lastBucket=bucket;}
        }
        audioUI.postDelayed(sampleOutput,Levels.INTERVAL_MS);
    }

    private void interrupt(){interrupt(false);}
    private void interrupt(boolean keepTranscript){
        generation++;
        boolean cancel=active!=null||speaking||tts!=null&&tts.isSpeaking();
        int rev=current;current=0;silence();
        if(fold!=null){
            fold.clear();
            if(listening)fold.listening(true);
        }
        OfficeClient.Stream stream=active;active=null;
        if(stream!=null)listen.execute(stream::interrupt);
        if(cancel&&rev>0&&a.client!=null){
            JSONObject body=json("room",room,"job",job,"session","director","revision",rev);
            OfficeClient endpoint=a.client;
            listen.execute(()->{try{endpoint.request("voice/interrupt",body);}catch(Exception ignored){}});
            if(!keepTranscript&&quick!=null){quick.setText("");analysis.setText("");}
        }
    }
    private void assign(){
        String draft=a.value(input);if(draft.isEmpty())draft=previous;
        if(draft.isEmpty()){a.toast("Provide an assignment first.");return;}
        stopInput();interrupt();
        String goal=draft;
        JSONObject jobState=a.find("jobs",job);
        if(jobState!=null){
            if(jobState.optInt("revision")!=jobRevision){a.toast("The brief changed. Reopen it before revising.");return;}
            a.confirm("Replace the brief?","Before\n"+jobState.optString("brief")+"\n\nProposed\n"+goal,"Revise",()->a.providerConsent(jobState.optString("model"),
                    ()->a.action(json("action","revise","job",job,"brief",goal,"version",jobRevision),r->close())));
        }else a.choose("Send to a team",items(a.state,"presets"),team->a.confirm("Assign to "+team.optString("name")+"?",goal,"Assign",
                ()->a.providerConsent(fast,()->a.action(json("action","run","preset",team.optString("id"),"brief",goal,"room",room,"model",fast),
                        r->{close();a.open("run/"+r.optString("id"));}))));
    }
    private void listen(){
        if(localRecording!=null){if(listening)localRecording.finish();return;}
        if(listening){stopInput();return;}
        if(useLocalRecorder&&!SetupChoices.omni(a)){issue("Select Liquid Omni again to record on this device.");return;}
        if(!useLocalRecorder&&!a.setup.api.hasRecognizer(a)){issue("No offline microphone service. Set up voice or type a request.");return;}
        if(a.checkSelfPermission(Manifest.permission.RECORD_AUDIO)!=PackageManager.PERMISSION_GRANTED){
            if(requestedMic==callID)return;
            requestedMic=callID;
            a.requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO},MIC);return;
        }
        stopInput();
        if(useLocalRecorder){localListen();return;}
        try{
            recognizer=SpeechRecognizer.createOnDeviceSpeechRecognizer(a);
            final SpeechRecognizer source=recognizer;
            final String before=input.getText().toString();
            recognizer.setRecognitionListener(new RecognitionListener(){
                private final MicLevels meter=new MicLevels();
                private boolean finished;
                public void onReadyForSpeech(Bundle p){
                    if(source!=recognizer)return;
                    notice="";
                    captureState(true);
                    note.setText("Listening on this device");
                }
                public void onBeginningOfSpeech(){
                    if(source==recognizer){meter.began=true;interrupt();}
                }
                public void onRmsChanged(float db){
                    // RecognitionListener callbacks run on Android’s main thread.
                    if(source==recognizer&&!finished&&fold!=null)fold.input(meter.sample(db));
                }
                public void onBufferReceived(byte[] b){}
                public void onEndOfSpeech(){
                    finished=true;
                    if(source==recognizer&&fold!=null)fold.listening(false);
                }
                public void onError(int code){
                    if(source!=recognizer)return;
                    stopInput();
                    if(SetupChoices.omni(a)&&(code==SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED||
                            code==SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE||code==SpeechRecognizer.ERROR_SERVER_DISCONNECTED)){
                        useLocalRecorder=true;setLabels();issue("Android dictation is unavailable. Tap the phone to use Liquid on this device.");
                    }else issue("Dictation paused. Type or listen again.");
                }
                private void words(Bundle packet,boolean end){
                    if(source!=recognizer)return;
                    ArrayList<String> result=packet.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
                    String heard=result==null||result.isEmpty()||result.get(0)==null?"":result.get(0).trim();
                    if(!heard.isEmpty()){
                        String gap=before.isEmpty()||Character.isWhitespace(before.charAt(before.length()-1))?"":" ";
                        transcript=before+gap+heard;input.setText(transcript);input.setSelection(transcript.length());
                    }
                    if(end){
                        stopInput();
                        boolean automatic=automaticTurn(before);
                        direct=false;
                        if(heard.isEmpty()){issue("No words recognized. Try again or type.");return;}
                        if(automatic){
                            handsFree.setChecked(true);
                            send(transcript,true);
                        }else issue("Review your words, then tap Ask to send.");
                    }
                }
                public void onResults(Bundle r){words(r,true);}
                public void onPartialResults(Bundle r){words(r,false);}
                public void onEvent(int i,Bundle b){}
            });
            Intent request=DeviceSpeech.intent(a.setup.dictationLanguage());
            a.feedback.quiet();
            recognizer.startListening(request);
            if(source!=recognizer)return;
            captureState(true);
            mic.setSelected(true);mic.setContentDescription("Stop listening");
        }catch(Exception e){
            stopInput();
            if(SetupChoices.omni(a)){useLocalRecorder=true;setLabels();issue("Tap the phone to use Liquid on this device.");}
            else issue("Microphone unavailable. Type a request.");
        }
    }
    private void localListen(){
        if(!SetupChoices.omni(a)||!a.online||call==null)return;
        interrupt();
        final LocalUtterance capture=new LocalUtterance();
        final OfficeClient office=a.client;
        final String before=input.getText().toString();
        final boolean fromPhone=direct;
        localRecording=capture;
        a.feedback.quiet();
        mic.setSelected(true);mic.setContentDescription("Finish recording");
        fold.setContentDescription("Finish recording");
        issue("Listening on this device. Pause to finish.");
        captureState(true);
        listen.execute(()->{
            if(capture.cancelled())return;
            try{
                byte[] pcm=capture.read(a.setup.api.microphone(),level->audioUI.post(()->{
                    if(localRecording==capture&&listening&&fold!=null)fold.input(level);
                }));
                if(capture.cancelled()){java.util.Arrays.fill(pcm,(byte)0);return;}
                audioUI.post(()->{
                    if(localRecording!=capture||call==null||a.client!=office||!SetupChoices.omni(a)){
                        java.util.Arrays.fill(pcm,(byte)0);
                        if(localRecording==capture)stopInput();
                        return;
                    }
                    if(pcm.length==0){stopInput();issue("No speech heard. Try again or type.");return;}
                    captureState(false);mic.setEnabled(false);
                    issue("Transcribing on this device…");
                    listen.execute(()->transcribe(capture,office,pcm,before,fromPhone));
                });
            }catch(Exception failure){
                audioUI.post(()->{if(localRecording==capture){stopInput();issue("Couldn’t record. Check the microphone or type a request.");}});
            }
        });
    }
    private void transcribe(LocalUtterance capture,OfficeClient office,byte[] pcm,String before,boolean fromPhone){
        try{
            if(capture.cancelled())return;
            String words=a.setup.api.localTranscript(office,pcm,capture.request);
            audioUI.post(()->{
                if(localRecording!=capture||call==null)return;
                localRecording=null;stopInput();
                if(a.client!=office||!SetupChoices.omni(a)){issue("The model changed. Record again on this device.");return;}
                if(words.isEmpty()){issue("No speech heard. Try again or type.");return;}
                String current=input.getText().toString();
                transcript=current+(current.isEmpty()||Character.isWhitespace(current.charAt(current.length()-1))?"":" ")+words;
                input.setText(transcript);input.setSelection(transcript.length());
                boolean automatic=fromPhone&&before.isEmpty()&&current.isEmpty()&&localTurnReady()&&
                        offlinePlayback(hostAudio.isChecked(),voice,localOutput&&tts!=null);
                direct=false;
                if(automatic)send(transcript,true);
                else issue("Review your words, then tap Ask to send.");
            });
        }catch(Exception error){
            audioUI.post(()->{if(localRecording==capture){stopInput();issue("Couldn’t transcribe locally. Try a shorter recording or type.");}});
        }finally{java.util.Arrays.fill(pcm,(byte)0);}
    }
    void permission(boolean ok){
        if(call==null||requestedMic!=callID)return;
        requestedMic=-1;
        if(!ok)issue("Microphone permission is off. You can type.");
        else if(!listening&&recognizer==null)listen();
    }
    private void stopInput(){
        requestedMic=-1;
        if(localRecording!=null){
            LocalUtterance capture=localRecording;localRecording=null;
            capture.cancel();
            if(!listen.isShutdown())listen.execute(capture.request::interrupt);
        }
        if(recognizer!=null){SpeechRecognizer old=recognizer;recognizer=null;old.cancel();old.destroy();}
        captureState(false);
        if(mic!=null){mic.setEnabled(true);mic.setSelected(false);mic.setContentDescription("Listen on this device");}
        if(fold!=null&&useLocalRecorder)fold.setContentDescription("Stop voice");
    }
    void play(byte[] bytes){
        a.feedback.quiet();
        silence();
        try {
            MediaPlayer output=new MediaPlayer();player=output;
            output.setDataSource(new MediaDataSource(){
                @Override public int readAt(long position,byte[] buffer,int offset,int size){
                    if(position<0||position>=bytes.length)return -1;
                    int n=Math.min(size,bytes.length-(int)position);System.arraycopy(bytes,(int)position,buffer,offset,n);return n;
                }
                @Override public long getSize(){return bytes.length;}
                @Override public void close(){}
            });
            output.setOnPreparedListener(p->{
                if(player!=p)return;
                try{
                    p.start();
                    playbackState(true);
                    if(fold!=null){
                        // Encoded audio stays with MediaPlayer. Only standard
                        // PCM WAV can expose levels without recording playback.
                        playing=Levels.wav(bytes);
                        if(playing!=null){lastBucket=-1;playbackLevel();}
                    }
                }catch(IllegalStateException error){silence();a.toast("Playback is unavailable.");}
            });
            output.setOnCompletionListener(p->{if(player==p)endPlayback(false);});
            output.setOnErrorListener((p,what,extra)->{if(player==p){silence();a.toast("Audio preview unavailable.");}return true;});
            output.prepareAsync();
        }catch(Exception e){silence();a.toast("Playback is unavailable.");}
    }
    void silence(){endPlayback(true);}
    private void endPlayback(boolean cancelled){
        playbackEpoch++;
        utterances.clear();
        audioUI.removeCallbacks(sampleOutput);
        if(tts!=null)tts.stop();
        playing=null;playbackState(false);
        if(fold!=null&&cancelled&&!listening)fold.clear();
        if(player!=null){
            MediaPlayer old=player;player=null;
            old.setOnPreparedListener(null);old.setOnCompletionListener(null);old.setOnErrorListener(null);
            old.release();
        }
    }
    void close(){
        callID++;
        returnToPanel(false);
        stopInput();
        interrupt();
        if(call!=null){AlertDialog currentDialog=call;call=null;currentDialog.dismiss();}
        if(tts!=null){tts.setOnUtteranceProgressListener(null);tts.shutdown();tts=null;}
        audioUI.removeCallbacksAndMessages(null);
        localOutput=false;
        if(fold!=null){fold.clear();fold=null;}
        settingsReady=direct=homeOrigin=false;notice="";
        previous="";transcript="";fastText="";deepText="";
    }
    void destroy(){close();listen.shutdownNow();}
}
