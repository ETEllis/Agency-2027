package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;

import android.app.NotificationManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.SoundPool;
import android.os.Build;
import android.os.SystemClock;
import android.view.HapticFeedbackConstants;
import android.view.View;

import org.json.JSONObject;

import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;
import java.util.function.Consumer;

/** Short foreground feedback. No device permission, audio focus or event queue. */
final class StudioFeedback {
    enum Cue {
        SELECT("Select a team",R.raw.agency_select,.52f),
        SWITCH("Change a setting",R.raw.agency_switch,.46f),
        SEND("Request accepted",R.raw.agency_send,.59f),
        LIFT("Start a call",R.raw.agency_lift,.48f),
        DOCK("End a call",R.raw.agency_dock,.49f),
        STEP("Timeline step",R.raw.agency_step,.34f),
        REVIEW("Review requested",R.raw.agency_review,.58f),
        COMPLETE("Run completed",R.raw.agency_complete,.63f),
        ATTENTION("Run failed",R.raw.agency_attention,.56f);

        final String title;
        final int resource;
        final float gain;
        Cue(String title,int resource,float gain){this.title=title;this.resource=resource;this.gain=gain;}
    }
    interface Output {
        void prepare();
        void silence();
        void release();
        boolean audioAllowed();
        void sound(Cue cue);
        void pulse(View view,int effect);
    }

    private static final class Device implements Output {
        private final MainActivity a;
        private final int[] ids=new int[Cue.values().length];
        private final boolean[] ready=new boolean[ids.length];
        private SoundPool pool;
        private int stream;

        Device(MainActivity a){this.a=a;}
        @Override public void prepare(){
            if(pool!=null)return;
            try{
                AudioAttributes attributes=new AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build();
                pool=new SoundPool.Builder().setAudioAttributes(attributes).setMaxStreams(1).build();
                pool.setOnLoadCompleteListener((source,id,status)->{
                    if(source!=pool||status!=0)return;
                    for(int i=0;i<ids.length;i++)if(ids[i]==id)ready[i]=true;
                });
                for(Cue cue:Cue.values())ids[cue.ordinal()]=pool.load(a,cue.resource,1);
            }catch(RuntimeException unavailable){release();}
        }
        @Override public void silence(){
            if(pool!=null&&stream!=0)pool.stop(stream);
            stream=0;
        }
        @Override public void release(){
            if(pool==null)return;
            SoundPool old=pool;pool=null;stream=0;
            old.setOnLoadCompleteListener(null);
            old.release();
            Arrays.fill(ready,false);Arrays.fill(ids,0);
        }
        @Override public boolean audioAllowed(){
            try{
                AudioManager audio=a.getSystemService(AudioManager.class);
                NotificationManager notifications=a.getSystemService(NotificationManager.class);
                if(audio==null||notifications==null||audio.getMode()!=AudioManager.MODE_NORMAL)return false;
                int enabled=android.provider.Settings.System.getInt(a.getContentResolver(),
                        android.provider.Settings.System.SOUND_EFFECTS_ENABLED,1);
                return permitsSound(enabled!=0,audio.getRingerMode(),audio.isStreamMute(AudioManager.STREAM_SYSTEM),
                        audio.getStreamVolume(AudioManager.STREAM_SYSTEM),notifications.getCurrentInterruptionFilter());
            }catch(RuntimeException unavailable){return false;}
        }
        @Override public void sound(Cue cue){
            if(pool==null||!ready[cue.ordinal()])return;
            // A late load must never turn into a delayed or out-of-context sound.
            stream=pool.play(ids[cue.ordinal()],cue.gain,cue.gain,1,0,1f);
        }
        @Override public void pulse(View view,int effect){
            // No IGNORE flags. Respect view, system and accessibility preferences.
            if(view!=null&&view.isAttachedToWindow())view.performHapticFeedback(effect);
        }
    }

    private final MainActivity a;
    private final Output output;
    private static final String SOUND="officeSounds", HAPTIC="officeHaptics";
    private final LinkedHashSet<String> seen=new LinkedHashSet<>();
    private final long[] last=new long[Cue.values().length];
    private boolean foreground,seeded,sounds,haptics;
    private int session;
    private long lastPulse;
    private final Runnable followThrough=this::finishPulse;
    private void finishPulse(){
        if(foreground&&haptics&&!busy())pulse(a.frame,HapticFeedbackConstants.CLOCK_TICK);
    }

    StudioFeedback(MainActivity a){this(a,new Device(a));}
    StudioFeedback(MainActivity a,Output output){this.a=a;this.output=output;}
    private SharedPreferences preferences(){return a.getPreferences(Context.MODE_PRIVATE);}
    static boolean permitsSound(boolean enabled,int ringer,boolean muted,int volume,int interruptions){
        return enabled&&ringer==AudioManager.RINGER_MODE_NORMAL&&!muted&&volume>0
                &&interruptions==NotificationManager.INTERRUPTION_FILTER_ALL;
    }
    boolean sounds(){return sounds;}
    boolean haptics(){return haptics;}
    int session(){return session;}
    void resume(){
        sounds=preferences().getBoolean(SOUND,true);
        haptics=preferences().getBoolean(HAPTIC,true);
        foreground=true;
        if(sounds)output.prepare();
    }
    void pause(){
        foreground=false;
        offline();
        quiet();
        output.release();
    }
    void offline(){seeded=false;session++;}
    void current(){seeded=foreground;}
    void sounds(boolean enabled){
        sounds=enabled;
        preferences().edit().putBoolean(SOUND,enabled).apply();
        if(enabled&&foreground)output.prepare();else output.release();
    }
    void haptics(boolean enabled){
        haptics=enabled;
        if(!enabled)a.ui.removeCallbacks(followThrough);
        preferences().edit().putBoolean(HAPTIC,enabled).apply();
    }
    void quiet(){
        a.ui.removeCallbacks(followThrough);
        output.silence();
    }
    private boolean busy(){return a.voice.usingAudio();}
    private void pulse(View view,int effect){
        long now=SystemClock.uptimeMillis();
        if(lastPulse>0&&now-lastPulse<47)return;
        lastPulse=now;
        output.pulse(view,effect);
    }
    void press(View view,boolean firm){
        if(!foreground||!haptics||busy())return;
        pulse(view,firm?HapticFeedbackConstants.VIRTUAL_KEY:HapticFeedbackConstants.CONTEXT_CLICK);
    }
    private static int effect(Cue cue){
        int api=Build.VERSION.SDK_INT;
        switch(cue){
            case STEP:return api>=34?HapticFeedbackConstants.SEGMENT_FREQUENT_TICK:HapticFeedbackConstants.CLOCK_TICK;
            case SELECT:return api>=34?HapticFeedbackConstants.SEGMENT_TICK:HapticFeedbackConstants.CONTEXT_CLICK;
            case SWITCH:return api>=34?HapticFeedbackConstants.TOGGLE_ON:HapticFeedbackConstants.KEYBOARD_TAP;
            case LIFT:return api>=30?HapticFeedbackConstants.GESTURE_START:HapticFeedbackConstants.VIRTUAL_KEY;
            case DOCK:return api>=30?HapticFeedbackConstants.GESTURE_END:HapticFeedbackConstants.VIRTUAL_KEY_RELEASE;
            case ATTENTION:return api>=30?HapticFeedbackConstants.REJECT:HapticFeedbackConstants.LONG_PRESS;
            case REVIEW:return HapticFeedbackConstants.CONTEXT_CLICK;
            default:return api>=30?HapticFeedbackConstants.CONFIRM:HapticFeedbackConstants.VIRTUAL_KEY;
        }
    }
    void lift(){
        // The real lift is tactile only. Never feed a start tone into the mic.
        quiet();
        if(foreground&&haptics)pulse(a.frame,effect(Cue.LIFT));
    }
    void preview(Cue cue,View source){play(cue,source,true);}
    void emit(Cue cue,View source){play(cue,source,false);}
    private void play(Cue cue,View source,boolean preview){
        if(!foreground||busy()||(!sounds&&!haptics))return;
        long now=SystemClock.uptimeMillis();
        int index=cue.ordinal();
        long min=cue==Cue.STEP?84:cue==Cue.SELECT||cue==Cue.SWITCH?90:230;
        if(!preview&&last[index]>0&&now-last[index]<min)return;
        last[index]=now;
        a.ui.removeCallbacks(followThrough);
        if(sounds&&output.audioAllowed())output.sound(cue);
        if(haptics){
            pulse(source,effect(cue));
            if(cue==Cue.REVIEW||cue==Cue.COMPLETE)
                a.ui.postDelayed(followThrough,cue==Cue.REVIEW?115:72);
        }
    }
    private boolean remember(String key){
        if(!seen.add(key))return false;
        if(seen.size()>2048)seen.remove(seen.iterator().next());
        return true;
    }
    void accepted(String action,JSONObject reply,int started){
        if(!foreground||started!=session||reply==null)return;
        switch(action){
            case "run":case "message":case "handoff":case "branch":case "revise":
            case "challenge":case "retry":case "wake":break;
            default:return;
        }
        long rev=reply.optLong("rev");
        if(rev>0&&remember("send/"+rev+"/"+action+"/"+reply.optString("id")))emit(Cue.SEND,a.frame);
    }
    // Compare authoritative snapshots only. Rows, timeline cursor, replay and
    // historical events have no route to a completion or failure cue.
    void snapshot(JSONObject before,JSONObject after,boolean first,Consumer<String> review){
        if(first)seen.clear();
        boolean live=foreground&&seeded&&!first&&after.optLong("rev")>before.optLong("rev");
        current();
        Set<String> pending=new HashSet<>();
        for(JSONObject d:items(before,"decisions"))
            if("pending".equals(d.optString("status")))pending.add(d.optString("id"));
        boolean decision=false,failed=false,complete=false;
        for(JSONObject d:items(after,"decisions")){
            String id=d.optString("id");
            if(id.isEmpty()||!"pending".equals(d.optString("status")))continue;
            if(remember("review/"+id)&&live&&!pending.contains(id)){
                decision=true;
                if(!busy())review.accept(id);
            }
        }
        Map<String,JSONObject> previous=new HashMap<>();
        for(JSONObject job:items(before,"jobs"))previous.put(job.optString("id"),job);
        for(JSONObject job:items(after,"jobs")){
            String id=job.optString("id"),status=job.optString("status");
            if(id.isEmpty()||!("done".equals(status)||"failed".equals(status)))continue;
            int version=job.optInt("revision");
            if(!remember("run/"+id+"/"+version+"/"+status)||!live)continue;
            JSONObject old=previous.get(id);
            if(old==null||version<old.optInt("revision"))continue;
            switch(old.optString("status")){
                case "running":case "queued":case "paused":case "waiting":break;
                default:continue;
            }
            if("failed".equals(status))failed=true;else complete=true;
        }
        // One motif per batch even if several devices advanced the same job.
        if(failed)emit(Cue.ATTENTION,a.frame);
        else if(decision)emit(Cue.REVIEW,a.frame);
        else if(complete)emit(Cue.COMPLETE,a.frame);
    }
}
