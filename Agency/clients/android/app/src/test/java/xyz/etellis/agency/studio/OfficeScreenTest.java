package xyz.etellis.agency.studio;

import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;
import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.AlertDialog;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.os.Looper;
import android.text.InputType;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.SeekBar;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.GraphicsMode;
import org.robolectric.annotation.LooperMode;
import org.robolectric.shadows.ShadowAlertDialog;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Predicate;

/** Native Android framework rehearsal. No login, provider calls or real device credentials. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk=37, qualifiers="w412dp-h915dp-port-notnight-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@LooperMode(LooperMode.Mode.PAUSED)
public final class OfficeScreenTest {
    private static final String CHECKOUT="A hat, two offers, one tap";
    private static final String[] NAMES={"Director","Scout","Architect","Maker","Challenger",
            "Integrator","Operator","Editor","Rehearsal","Publisher"};
    private static final String[] PARTNERS={"lead","steward","explorer","curator","planner","specifier",
            "builder","refiner","tester","examiner","synthesist","resolver","runner","monitor",
            "reviewer","chronicler","stager","advocate","packager","verifier"};
    private ActivityController<MainActivity> controller;
    private MainActivity activity;
    private final AtomicInteger attempts=new AtomicInteger();
    private static final class Silent implements StudioFeedback.Output {
        final ArrayList<StudioFeedback.Cue> sounds=new ArrayList<>();
        final ArrayList<Integer> pulses=new ArrayList<>();
        int starts,releases,stops;
        boolean allowed=true;
        public void prepare(){starts++;}
        public void release(){releases++;}
        public void silence(){stops++;}
        public boolean audioAllowed(){return allowed;}
        public void sound(StudioFeedback.Cue cue){sounds.add(cue);}
        public void pulse(View view,int effect){pulses.add(effect);}
    }
    private final Silent output=new Silent();

    @Before public void launch() throws Exception {
        Context ctx=RuntimeEnvironment.getApplication();
        ctx.getSharedPreferences("pairing",Context.MODE_PRIVATE).edit().clear().commit();
        ctx.getSharedPreferences("MainActivity",Context.MODE_PRIVATE).edit().clear().commit();
        controller=Robolectric.buildActivity(MainActivity.class);
        activity=controller.get();
        // Exercise the production gates with a silent sink. Never initialize
        // a real SoundPool or vibrate hardware in this framework rehearsal.
        activity.feedback=new StudioFeedback(activity,output);
        controller.setup();
        // Allow the real asynchronous empty-pairing lookup to finish before
        // installing a test-only snapshot. No remembered token is ever written.
        drain();
        assertNull(activity.client);
        layout();
    }

    @After public void close() throws Exception {
        if(activity==null)return;
        try{
            drain();
            assertEquals("No transport calls are allowed",0,attempts.get());
            assertTrue(activity.getSharedPreferences("pairing",Context.MODE_PRIVATE).getAll().isEmpty());
        }finally{
            controller.pause().stop().destroy();
        }
    }

    private void drain() throws Exception {
        activity.io.submit(()->{}).get(5,TimeUnit.SECONDS);
        shadowOf(Looper.getMainLooper()).idle();
    }

    private void layout(){
        // Advance only a finite interval. The production sky may have an
        // indefinite frame callback and must never make this test unbounded.
        shadowOf(Looper.getMainLooper()).idleFor(260,TimeUnit.MILLISECONDS);
        View root=activity.findViewById(android.R.id.content);
        android.content.res.Configuration cfg=activity.getResources().getConfiguration();
        int w=activity.dp(cfg.screenWidthDp),h=activity.dp(cfg.screenHeightDp);
        root.measure(View.MeasureSpec.makeMeasureSpec(w,View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(h,View.MeasureSpec.EXACTLY));
        root.layout(0,0,w,h);
        shadowOf(Looper.getMainLooper()).idle();
        assertTrue(root.getWidth()>0&&root.getHeight()>0);
    }

    private static <T extends View> T locate(View root,Class<T> type,Predicate<T> test){
        if(root.getVisibility()!=View.VISIBLE)return null;
        if(type.isInstance(root)&&test.test(type.cast(root)))return type.cast(root);
        if(root instanceof ViewGroup){
            ViewGroup group=(ViewGroup)root;
            for(int i=0;i<group.getChildCount();i++){
                T value=locate(group.getChildAt(i),type,test);
                if(value!=null)return value;
            }
        }
        return null;
    }
    private <T extends View>T require(Class<T> type,Predicate<T> test){
        T view=locate(activity.frame,type,test);
        assertNotNull("Expected visible "+type.getSimpleName(),view);
        return view;
    }
    private Button action(String text){
        return require(Button.class,b->text.contentEquals(b.getText()));
    }
    private void tap(View v){
        assertTrue("Control must be enabled",v.isEnabled());
        assertTrue("Control did not handle click",v.performClick());
        layout();
    }
    private void choose(String prefix,String choice){
        tap(require(Button.class,b->b.getText().toString().startsWith(prefix)));
        AlertDialog dialog=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull("Selection dialog",dialog);
        assertTrue(dialog.isShowing());
        ListView list=dialog.getListView();
        assertNotNull(list);
        for(int i=0;i<list.getCount();i++){
            if(choice.equals(String.valueOf(list.getItemAtPosition(i)))){
                list.performItemClick(list.getAdapter().getView(i,null,list),i,list.getItemIdAtPosition(i));
                layout();
                assertFalse(dialog.isShowing());
                return;
            }
        }
        fail("No such choice: "+choice);
    }

    private void draw(String name) throws Exception {draw(name,true);}
    private void draw(String name,boolean reflow) throws Exception {
        if(reflow)layout();
        View root=activity.findViewById(android.R.id.content);
        // Never export a nonempty password field, even if the field masks it.
        assertNull(locate(root,EditText.class,e->
                (e.getInputType()&InputType.TYPE_MASK_VARIATION)==InputType.TYPE_TEXT_VARIATION_PASSWORD
                &&e.length()>0));
        Bitmap image=Bitmap.createBitmap(root.getWidth(),root.getHeight(),Bitmap.Config.ARGB_8888);
        try{
            root.draw(new Canvas(image));
            int first=image.getPixel(0,0),changed=0;
            for(int y=0;y<image.getHeight();y+=12)
                for(int x=0;x<image.getWidth();x+=12)
                    if(image.getPixel(x,y)!=first)changed++;
            assertTrue("Android frame was blank",changed>20);
            String target=System.getenv("AGENCY_ANDROID_SHOTS");
            if(target!=null&&!target.trim().isEmpty()){
                File dir=new File(target);
                assertTrue(dir.isDirectory()||dir.mkdirs());
                try(FileOutputStream out=new FileOutputStream(new File(dir,name+".png"))){
                    assertTrue(image.compress(Bitmap.CompressFormat.PNG,100,out));
                }
            }
        }finally{image.recycle();}
    }

    @Test public void launchesAtPrivatePairingWithEmptyCredential() throws Exception {
        assertFalse(activity.wide());
        TextView brand=require(TextView.class,v->"Agency".contentEquals(v.getText()));
        assertEquals("Agency",String.valueOf(brand.getContentDescription()));
        assertNotNull(brand.getTypeface());
        assertNull(locate(activity.frame,EditText.class,e->true));
        draw("phone-pairing");
        tap(action("Advanced"));
        assertNotNull(require(EditText.class,e->"Device token".equals(String.valueOf(e.getHint()))&&
                (e.getInputType()&InputType.TYPE_MASK_VARIATION)==InputType.TYPE_TEXT_VARIATION_PASSWORD));
        assertTrue(Observatory.selected(activity));
        assertNotNull(require(Observatory.class,v->true));
        draw("phone-advanced-pairing");
        // Reject malformed login locally, before a client can be created.
        tap(action("Open office"));
        drain();
        assertNull(activity.client);
        assertEquals(0,attempts.get());
    }

    private static Bitmap capture(View v){
        assertTrue("Measured Android control required",v.getWidth()>0&&v.getHeight()>0);
        Bitmap image=Bitmap.createBitmap(v.getWidth(),v.getHeight(),Bitmap.Config.ARGB_8888);
        v.draw(new Canvas(image));
        return image;
    }

    private static void exportDialog(View dialog,String name)throws IOException{
        String path=System.getenv("AGENCY_ANDROID_SHOTS");
        if(path==null||path.trim().isEmpty())return;
        File folder=new File(path);
        assertTrue(folder.isDirectory()||folder.mkdirs());
        assertNull(locate(dialog,EditText.class,v->v.length()>0));
        Bitmap frame=capture(dialog);
        try(FileOutputStream out=new FileOutputStream(new File(folder,name+".png"))){
            assertTrue(frame.compress(Bitmap.CompressFormat.PNG,100,out));
        }finally{frame.recycle();}
    }

    // Model native start/stop callbacks only in the test process. No source
    // permission, recognizer, provider or speaker is needed for this test.
    private void voiceState(String change,boolean active)throws Exception{
        Method method=Director.class.getDeclaredMethod(change,boolean.class);
        method.setAccessible(true);
        method.invoke(activity.voice,active);
    }
    private void measureDirector(View root){
        root.measure(View.MeasureSpec.makeMeasureSpec(activity.dp(388),View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(activity.dp(840),View.MeasureSpec.AT_MOST));
        root.layout(0,0,root.getMeasuredWidth(),root.getMeasuredHeight());
    }
    private static void advanceFold(VoiceFold fold,float[] levels,boolean playback){
        advanceFold(fold,levels,playback,false);
    }
    private static void advanceFold(VoiceFold fold,float[] levels,boolean playback,boolean both){
        Bitmap target=Bitmap.createBitmap(fold.getWidth(),fold.getHeight(),Bitmap.Config.ARGB_8888);
        Canvas canvas=new Canvas(target);
        try{
            int frames=levels==null?22:levels.length;
            for(int i=0;i<frames;i++){
                if(levels!=null){
                    if(playback||both)fold.output(levels[i]);
                    if(!playback||both)fold.input(levels[i]);
                }
                shadowOf(Looper.getMainLooper()).idleFor(40,TimeUnit.MILLISECONDS);
                fold.draw(canvas);
            }
        }finally{target.recycle();}
    }

    private Bitmap restingKey(VoiceKey key){
        Bitmap still=Bitmap.createBitmap(120,120,Bitmap.Config.ARGB_8888);
        android.graphics.Rect old=key.copyBounds();int[] state=key.getState();
        key.setState(new int[0]);
        key.setBounds(0,0,120,120);key.draw(new Canvas(still));
        key.setBounds(old);key.setState(state);
        return still;
    }

    @Test public void directorFoldMeasuresMicAndSpeechSeparately() throws Exception {
        installOffice();
        // The native controls and lifecycles run without a host, device
        // permission or speaker. No synthetic sample is sent by the activity.
        OfficeClient sentinel=activity.client;
        activity.client=null;
        activity.online=false;
        Button phone=require(Button.class,b->b.getBackground() instanceof VoiceKey);
        VoiceKey rim=(VoiceKey)phone.getBackground();
        assertTrue(rim.parked()&&phone.isClickable()&&phone.isLongClickable());
        assertTrue(phone.performClick());
        shadowOf(Looper.getMainLooper()).idle();
        AlertDialog offline=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull(offline);
        assertNotNull(locate(offline.getWindow().getDecorView(),TextView.class,
                v->v.getText().toString().contains("Reconnect to call Director")));
        assertFalse(activity.voice.floating());
        activity.voice.close();
        shadowOf(Looper.getMainLooper()).idle();
        assertTrue(phone.performAccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_LONG_CLICK,null));
        shadowOf(Looper.getMainLooper()).idle();
        AlertDialog dialog=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull(dialog);
        assertTrue(dialog.isShowing());
        View root=dialog.getWindow().getDecorView();
        measureDirector(root);
        assertNull("The resting ribbon must live on the handset",locate(root,VoiceFold.class,v->true));
        Button key=locate(root,Button.class,b->b.getBackground() instanceof VoiceKey);
        assertNotNull(key);
        assertTrue(key.isFocusable()&&key.isClickable());
        assertEquals("Listen on this device",key.getContentDescription());
        assertTrue(key.getHeight()>=activity.dp(48));
        VoiceKey panelRim=(VoiceKey)key.getBackground();
        assertTrue(panelRim.parked());
        EditText prompt=locate(root,EditText.class,v->"Talk or type".equals(String.valueOf(v.getHint())));
        assertNotNull(prompt);
        exportDialog(root,"phone-director-parked");
        ViewGroup office=(ViewGroup)activity.frame.getParent();
        int siblings=office.getChildCount(),dim=android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND;
        int originalDim=dialog.getWindow().getAttributes().flags&dim;
        android.widget.CheckBox handsFree=locate(root,android.widget.CheckBox.class,
                v->"Hands-free local turns".contentEquals(v.getText()));
        assertNotNull(handsFree);
        handsFree.setChecked(true);
        Method automatic=Director.class.getDeclaredMethod("automaticTurn",String.class);
        automatic.setAccessible(true);
        assertEquals(Boolean.FALSE,automatic.invoke(activity.voice,""));
        Field loaded=Director.class.getDeclaredField("settingsReady"),revision=Director.class.getDeclaredField("revision");
        loaded.setAccessible(true);revision.setAccessible(true);
        loaded.setBoolean(activity.voice,true);revision.setInt(activity.voice,0);
        JSONObject profile=activity.find("profiles","local");
        activity.online=true;activity.client=sentinel;
        try{
            profile.put("ready",false);
            assertEquals("Unready routes need the panel",Boolean.FALSE,automatic.invoke(activity.voice,""));
            profile.put("ready",true);
            assertEquals(Boolean.TRUE,automatic.invoke(activity.voice,""));
            assertEquals("Existing edits stay private",Boolean.FALSE,automatic.invoke(activity.voice,"Keep this draft"));
            profile.put("local",false);
            assertEquals("Hosted routes require consent",Boolean.FALSE,automatic.invoke(activity.voice,""));
        }finally{
            activity.client=null;activity.online=false;
            profile.put("local",true);
        }
        prompt.setText("Keep this draft");
        Bitmap still=restingKey(rim);
        // Use the actual home anchor without invoking capture hardware.
        Field fromHome=Director.class.getDeclaredField("homeOrigin");
        fromHome.setAccessible(true);fromHome.setBoolean(activity.voice,true);
        voiceState("captureState",true);
        layout();
        VoiceFold fold=locate(office,VoiceFold.class,v->true);
        assertNotNull("Director needs one live surface",fold);
        assertTrue(fold.isAttachedToWindow());
        // Robolectric can attach a dialog without delivering a focus event.
        fold.onVisibilityAggregated(true);fold.onWindowFocusChanged(true);
        assertTrue(fold.isFocusable()&&fold.isClickable());
        assertEquals(Button.class.getName(),fold.getAccessibilityClassName());
        assertTrue(activity.voice.floating());
        assertTrue(output.stops>0);
        assertTrue("Call lift must be haptic only",output.sounds.isEmpty());
        activity.feedback.preview(StudioFeedback.Cue.SEND,activity.frame);
        assertTrue("Never preview into a microphone",output.sounds.isEmpty());
        assertFalse(rim.parked());
        assertSame(office,fold.getParent());
        assertEquals(siblings+1,office.getChildCount());
        assertFalse(root.getVisibility()==View.VISIBLE);
        assertEquals(0,dialog.getWindow().getAttributes().flags&dim);
        assertTrue(fold.getContentDescription().toString().contains("Stop voice"));
        assertTrue("A suspended ribbon needs room",fold.getHeight()>activity.dp(148));
        assertTrue(fold.getWidth()>=activity.dp(260));
        float[] sample={.24f,.35f,.61f,.79f,.48f,.23f,.3f,.8f,.65f,.41f,.35f,.55f,.7f,.83f,.45f,.66f,.59f,.72f};
        advanceFold(fold,null,false);
        Bitmap quiet=capture(fold);
        advanceFold(fold,sample,false);
        Bitmap first=capture(fold);
        draw("phone-director-input",false);

        // A hands-free handoff must preserve a single surface through the gap.
        voiceState("captureState",false);
        voiceState("playbackState",true);
        advanceFold(fold,sample,true);
        assertTrue(activity.voice.floating());
        assertEquals(siblings+1,office.getChildCount());
        Bitmap second=capture(fold);
        activity.feedback.emit(StudioFeedback.Cue.COMPLETE,activity.frame);
        assertTrue("Never interrupt playback",output.sounds.isEmpty());
        draw("phone-director-output",false);
        try{
            assertFalse("The mic must change the airborne strip",quiet.sameAs(first));
            assertFalse("Playback must change the airborne strip",quiet.sameAs(second));
            assertFalse("Mic and playback need distinct activity",first.sameAs(second));
            Field gold=VoiceFold.class.getDeclaredField("overlap");
            gold.setAccessible(true);
            assertEquals("Sequential turns cannot create gold",0,gold.getDouble(fold),0);
            voiceState("captureState",true);
            advanceFold(fold,sample,true,true);
            assertTrue("Two concurrent measured levels warm the fold",gold.getDouble(fold)>0);
            draw("phone-director-overlap",false);
            assertTrue(fold.performClick());
            Method audio=Director.class.getDeclaredMethod("isRecordingOrSpeaking");
            audio.setAccessible(true);
            assertEquals("Audio stops before the animation",Boolean.FALSE,audio.invoke(activity.voice));
            assertEquals(0,gold.getDouble(fold),0);
            shadowOf(Looper.getMainLooper()).idleFor(620,TimeUnit.MILLISECONDS);
            assertFalse(activity.voice.floating());
            assertTrue(rim.parked());
            assertEquals(Arrays.asList(StudioFeedback.Cue.DOCK),output.sounds);
            assertEquals(siblings,office.getChildCount());
            assertFalse(fold.isAttachedToWindow());
            assertSame(prompt,locate(root,EditText.class,v->v==prompt));
            assertEquals("Keep this draft",prompt.getText().toString());
            assertTrue(handsFree.isChecked());
            assertEquals(originalDim,dialog.getWindow().getAttributes().flags&dim);
            assertEquals(View.VISIBLE,root.getVisibility());
            Bitmap stopped=restingKey(rim);
            try{assertTrue("Interrupt must restore the identical rolled rim",still.sameAs(stopped));}
            finally{stopped.recycle();}
            Button cancel=locate(root,Button.class,v->"Interrupt".contentEquals(v.getText()));
            assertNotNull(cancel);
            assertTrue(cancel.performClick());

            // Natural completion, Back, and close while airborne all release
            // the overlay. Panel capture uses the smaller panel handset.
            voiceState("captureState",true);
            assertFalse(panelRim.parked());
            assertFalse("The visible phone must not duplicate the airborne rim",rim.parked());
            assertSame(fold,locate(office,VoiceFold.class,v->true));
            voiceState("captureState",false);
            shadowOf(Looper.getMainLooper()).idleFor(620,TimeUnit.MILLISECONDS);
            assertFalse(activity.voice.floating());
            assertTrue(panelRim.parked());
            assertEquals(View.VISIBLE,root.getVisibility());
            String before=activity.route;
            voiceState("playbackState",true);
            assertTrue(activity.voice.floating());
            activity.onBackPressed();
            assertEquals(Boolean.FALSE,audio.invoke(activity.voice));
            shadowOf(Looper.getMainLooper()).idleFor(620,TimeUnit.MILLISECONDS);
            assertFalse(activity.voice.floating());
            assertEquals(before,activity.route);
            assertEquals("Keep this draft",prompt.getText().toString());
            assertTrue(handsFree.isChecked());
            voiceState("captureState",true);
            assertSame(office,fold.getParent());
        }finally{
            still.recycle();quiet.recycle();first.recycle();second.recycle();
            activity.voice.close();
        }
        assertEquals(siblings,office.getChildCount());
        assertFalse(activity.voice.floating());
        assertFalse(dialog.isShowing());
        assertEquals(0,attempts.get());
    }

    private static JSONObject transition(int rev,String state,int version,String decision){
        JSONArray decisions=new JSONArray();
        if(decision!=null)decisions.put(json("id",decision,"status","pending"));
        return json("rev",rev,"jobs",new JSONArray().put(json("id","run","status",state,"revision",version)),
                "decisions",decisions);
    }

    @Test public void feedbackFollowsAuthoritativeChangesWithoutRestoringOrReplayingAlerts(){
        StudioFeedback fx=activity.feedback;
        ArrayList<String> reviews=new ArrayList<>();
        JSONObject first=transition(7,"running",1,"old");
        JSONObject pending=transition(8,"waiting",1,"new");
        JSONObject complete=transition(9,"done",1,null);
        JSONObject next=transition(10,"running",2,null);
        JSONObject failed=transition(11,"failed",2,null);
        fx.snapshot(json(),first,true,reviews::add);
        assertTrue(output.sounds.isEmpty()&&reviews.isEmpty());
        fx.snapshot(first,pending,false,reviews::add);
        fx.snapshot(first,pending,false,reviews::add);
        fx.snapshot(pending,complete,false,reviews::add);
        fx.snapshot(complete,next,false,reviews::add);
        fx.snapshot(next,failed,false,reviews::add);
        assertEquals(Arrays.asList("new"),reviews);
        assertEquals(Arrays.asList(StudioFeedback.Cue.REVIEW,StudioFeedback.Cue.COMPLETE,
                StudioFeedback.Cue.ATTENTION),output.sounds);
        int session=fx.session();
        fx.accepted("run",json(),session);
        fx.accepted("profile",json("id","profile","rev",12),session);
        assertEquals(3,output.sounds.size());
        fx.accepted("run",json("id","run","rev",12),session);
        shadowOf(Looper.getMainLooper()).idleFor(300,TimeUnit.MILLISECONDS);
        fx.accepted("run",json("id","run","rev",12),session);
        assertEquals(4,output.sounds.size());
        assertEquals(StudioFeedback.Cue.SEND,output.sounds.get(3));
        fx.pause();
        assertTrue(output.releases>0);
        fx.preview(StudioFeedback.Cue.COMPLETE,activity.frame);
        fx.resume();
        fx.accepted("run",json("id","old","rev",13),session);
        fx.snapshot(next,transition(14,"done",2,"restored"),false,reviews::add);
        fx.offline();
        fx.snapshot(next,transition(15,"done",3,"offline"),false,reviews::add);
        assertEquals(Arrays.asList("new"),reviews);
        assertEquals(4,output.sounds.size());
    }

    @Test public void soundsAndHapticsAreIndependentAndSystemMuteAlwaysWins() throws Exception {
        int normal=android.media.AudioManager.RINGER_MODE_NORMAL,all=android.app.NotificationManager.INTERRUPTION_FILTER_ALL;
        assertTrue(StudioFeedback.permitsSound(true,normal,false,5,all));
        assertFalse(StudioFeedback.permitsSound(false,normal,false,5,all));
        assertFalse(StudioFeedback.permitsSound(true,normal,true,5,all));
        assertFalse(StudioFeedback.permitsSound(true,normal,false,0,all));
        assertFalse(StudioFeedback.permitsSound(true,normal,false,5,android.app.NotificationManager.INTERRUPTION_FILTER_NONE));
        assertFalse(StudioFeedback.permitsSound(true,android.media.AudioManager.RINGER_MODE_SILENT,false,5,all));
        assertFalse(StudioFeedback.permitsSound(true,android.media.AudioManager.RINGER_MODE_VIBRATE,false,5,all));
        assertEquals(9,StudioFeedback.Cue.values().length);
        for(StudioFeedback.Cue cue:StudioFeedback.Cue.values()){
            try(java.io.DataInputStream wav=new java.io.DataInputStream(activity.getResources().openRawResource(cue.resource))){
                byte[] header=new byte[44];wav.readFully(header);
                java.nio.ByteBuffer bytes=java.nio.ByteBuffer.wrap(header).order(java.nio.ByteOrder.LITTLE_ENDIAN);
                assertEquals(0x46464952,bytes.getInt(0));assertEquals(0x45564157,bytes.getInt(8));
                assertEquals(1,bytes.getShort(20));assertEquals(1,bytes.getShort(22));
                assertEquals(44100,bytes.getInt(24));assertEquals(16,bytes.getShort(34));
            }
        }
        installOffice();
        activity.show("setup");layout();
        tap(action("Sounds and haptics"));
        AlertDialog dialog=ShadowAlertDialog.getLatestAlertDialog();
        View root=dialog.getWindow().getDecorView();
        android.widget.CheckBox sounds=locate(root,android.widget.CheckBox.class,c->"Sounds".contentEquals(c.getText()));
        android.widget.CheckBox haptics=locate(root,android.widget.CheckBox.class,c->"Haptics".contentEquals(c.getText()));
        Button preview=locate(root,Button.class,b->"Preview".contentEquals(b.getText()));
        assertNotNull(preview);
        assertTrue(sounds.isChecked()&&haptics.isChecked());
        assertTrue(output.sounds.isEmpty());
        preview.performClick();
        assertEquals(Arrays.asList(StudioFeedback.Cue.SEND),output.sounds);
        assertEquals(1,output.pulses.size());
        haptics.performClick();preview.performClick();
        assertEquals(2,output.sounds.size());assertEquals(1,output.pulses.size());
        sounds.performClick();
        assertFalse(preview.isEnabled());
        haptics.performClick();
        shadowOf(Looper.getMainLooper()).idleFor(100,TimeUnit.MILLISECONDS);
        preview.performClick();
        assertEquals(2,output.sounds.size());assertEquals(2,output.pulses.size());
        activity.feedback.pause();activity.feedback.resume();
        assertFalse(activity.feedback.sounds());assertTrue(activity.feedback.haptics());
        sounds.performClick();output.allowed=false;
        shadowOf(Looper.getMainLooper()).idleFor(100,TimeUnit.MILLISECONDS);
        preview.performClick();
        assertEquals(2,output.sounds.size());assertEquals(3,output.pulses.size());
        dialog.dismiss();
    }

    @Test public void skyUsesVisibleRunningProgressWithoutReversingOrExposingAnEdge(){
        JSONObject done=json("status","complete","progress",100);
        JSONObject paused=json("status","paused"), queued=json("status","queued"),waiting=json("status","waiting");
        JSONObject half=json("status","running","progress",50),full=json("status","running","progress",120);
        assertEquals(.55,Observatory.pace(true,Arrays.asList(done)),1e-9);
        for(JSONObject idle:Arrays.asList(paused,queued,waiting))
            assertEquals(.24,Observatory.pace(true,Arrays.asList(done,idle)),1e-9);
        assertEquals(.24,Observatory.pace(false,Arrays.asList(full)),1e-9);
        assertEquals(1.5125,Observatory.pace(true,Arrays.asList(paused,half,full)),1e-9);
        assertEquals(3.35,Observatory.pace(true,Arrays.asList(full,half)),1e-9);
        assertEquals(.9,Observatory.pace(true,Arrays.asList(json("status","running","progress",-10))),1e-9);

        assertEquals(2.76,Observatory.LOOP,1e-9);
        assertEquals(0,Observatory.wrap(Observatory.LOOP,Observatory.LOOP),1e-9);
        assertEquals(2.75,Observatory.wrap(-.01,Observatory.LOOP),1e-9);
        assertEquals(0,Observatory.seamAlpha(0),0);
        assertEquals(.5,Observatory.seamAlpha(.04f),1e-6);
        assertEquals(1,Observatory.seamAlpha(.08f),0);
        double[] p=new double[3];
        Observatory.course(0,p);
        assertArrayEquals(new double[]{.163,.524-.057*Math.sin(.18),-.15*Math.sin(.52)},p,1e-9);
        double previous=p[0];
        for(int i=1;i<=3200;i++){
            Observatory.course(i*.25,p);
            assertTrue("Pan smoothly across the wrap",p[0]>previous&&p[0]-previous<.002);
            assertTrue("No top or bottom crop",p[1]>=Observatory.HALF_HEIGHT&&p[1]+Observatory.HALF_HEIGHT<=1);
            assertTrue(Math.abs(p[2])<=.181);
            previous=p[0];
        }
        assertTrue("Cover all three panels and the return",previous>Observatory.LOOP);
        float last=0;
        for(int i=1;i<=100;i++){
            float r=i*.01f,projected=r*Observatory.refraction(r,0);
            assertTrue("Glass must not fold back at the rim",projected>last);
            last=projected;
        }
        assertEquals(1f,last,1e-6f);
    }

    @Test public void silkBandHasOneHalfTwistAndMatchesTheAttackReleaseClock(){
        double[] first=new double[3],second=new double[3];
        for(double phase:new double[]{-4.19,.0,.72,3.14,5.43})
            for(double energy:new double[]{0,.16,.87,1})
                for(double u:new double[]{0,.49,2.04,4.92})
                    for(double v:new double[]{-1,-.47,0,.39,1}){
                        VoiceFold.bandEdge(u+Math.PI*2,v,energy,phase,first);
                        VoiceFold.bandEdge(u,-v,energy,phase,second);
                        assertArrayEquals("A seam must meet the reversed row",first,second,1e-11);
                        for(double h:new double[]{-.095,-.073,-.036,.018,.073,.095}){
                            VoiceFold.bandEdge(u+Math.PI*2,-v,-h,energy,phase,first);
                            VoiceFold.bandEdge(u,v,h,energy,phase,second);
                            assertArrayEquals("The rounded return inverts with the face",first,second,1e-11);
                        }
                    }
        VoiceFold.bandEdge(0,-1,1,.7,first);
        VoiceFold.bandEdge(0,1,1,.7,second);
        assertTrue("The cross section must retain width",Math.abs(first[0]-second[0])>.2);
        assertEquals(1-Math.exp(-1),VoiceFold.envelope(0,1,48),1e-8);
        assertEquals(Math.exp(-1),VoiceFold.envelope(1,0,155),1e-8);
        assertEquals(0,VoiceFold.envelope(.0042,0,34),0);
    }

    @Test public void audioMetersUseMeasuredSamplesAndRespectSilence(){
        assertEquals(0,VoiceFold.overlapLevel(0,.85),0);
        assertEquals(0,VoiceFold.overlapLevel(.8,0),0);
        assertEquals(0,VoiceFold.overlapLevel(.39,.87),0);
        assertEquals(0,VoiceFold.overlapLevel(.91,.22),0);
        assertEquals(.504,VoiceFold.overlapLevel(.4,.67),1e-6);
        assertEquals(1,VoiceFold.overlapLevel(.85,.86),0);
        Director.MicLevels mic=new Director.MicLevels();
        assertEquals(0f,mic.sample(-46f),0f);
        assertEquals(0f,mic.sample(-45.8f),0f);
        mic.began=true;
        float middle=mic.sample(-29f);
        assertTrue(middle>0&&middle<1);
        assertTrue(mic.sample(-9f)>middle);
        assertEquals(0f,mic.sample(Float.NaN),0f);

        Director.Levels meter=new Director.Levels();
        meter.begin(16000,android.media.AudioFormat.ENCODING_PCM_16BIT,1);
        byte[] quiet=new byte[1280];
        byte[] sound=new byte[1280];
        java.nio.ByteBuffer pcm=java.nio.ByteBuffer.wrap(sound).order(java.nio.ByteOrder.nativeOrder());
        for(int i=0;i<640;i++)pcm.putShort((short)(i%2==0?4000:-4000));
        meter.accept(quiet);meter.accept(sound);
        Arrays.fill(sound,(byte)0);
        assertEquals(0f,meter.at(0),0f);
        assertTrue(meter.at(1)>.8f&&meter.at(1)<1);
        assertEquals(-1f,meter.at(2),0f);
        assertEquals(40,meter.elapsed(640));
        assertNull("No inferred envelope for compressed bytes",Director.Levels.wav(new byte[512]));

        java.nio.ByteBuffer wav=java.nio.ByteBuffer.allocate(44+quiet.length*2).order(java.nio.ByteOrder.LITTLE_ENDIAN);
        wav.putInt(0x46464952).putInt(wav.capacity()-8).putInt(0x45564157).putInt(0x20746d66);
        wav.putInt(16).putShort((short)1).putShort((short)1).putInt(16000).putInt(32000);
        wav.putShort((short)2).putShort((short)16).putInt(0x61746164).putInt(quiet.length*2);
        wav.put(quiet);
        while(wav.hasRemaining())wav.putShort((short)4000);
        Director.Levels file=Director.Levels.wav(wav.array());
        assertNotNull(file);
        assertEquals(0f,file.at(0),0f);
        assertEquals(meter.at(1),file.at(1),.0001f);
        assertEquals(-1f,file.at(2),0f);
    }

    private void checkSockets(int selected,boolean singleRow){
        DeskHardware.Bank bank=require(DeskHardware.Bank.class,v->true);
        assertEquals("Five ready teams and one More selector",6,bank.getChildCount());
        int first=bank.getChildAt(0).getTop();
        for(int i=0;i<6;i++){
            Button b=(Button)bank.getChildAt(i);
            assertEquals(DeskHardware.LABELS[i],b.getText().toString());
            assertEquals("A single active station",selected==i,b.isSelected());
            assertTrue(b.getCompoundDrawables()[1] instanceof DeskHardware.Socket);
            assertTrue("Button requires a touch target",b.getWidth()>=activity.dp(48)&&b.getHeight()>=activity.dp(48));
            assertTrue("No label can extend beyond the socket bank",b.getLeft()>=0&&b.getRight()<=bank.getWidth());
            assertNotNull(b.getLayout());
            assertEquals("A complete text label",1,b.getLineCount());
            assertEquals("No label truncation",0,b.getLayout().getEllipsisCount(0));
            if(singleRow){
                assertEquals(first,b.getTop());
                android.graphics.Rect visible=new android.graphics.Rect();
                assertTrue("Every team must be visible on entry",b.getGlobalVisibleRect(visible));
                assertTrue("No clipped team shortcuts",visible.width()>=b.getWidth()-1);
            }
        }
        if(!singleRow)assertTrue("Large text needs a second row",bank.getChildAt(5).getTop()>first);
    }

    @Test public void phoneOfficeRetainsDraftAcrossTeamAndProfileSelection() throws Exception {
        installOffice();
        assertFalse(activity.wide());
        assertEquals(LinearLayout.HORIZONTAL,activity.tabs.getOrientation());
        checkSockets(0,true);
        assertTrue(action("Go").getBackground() instanceof DeskHardware.Amber);
        require(Button.class,b->b.getBackground() instanceof VoiceKey);
        require(TextView.class,v->v.getText().toString().startsWith("Access · "));
        draw("phone-office");
        EditText words=require(EditText.class,e->"Assignment brief".equals(String.valueOf(e.getContentDescription())));
        words.setText("Compare the two offers.");
        assertEquals("Compare the two offers.",activity.brief);
        tap(action("Studio"));
        assertEquals(Arrays.asList(StudioFeedback.Cue.SELECT),output.sounds);
        assertEquals("studio",activity.team);
        checkSockets(2,true);
        choose("Local model","Local reviewer");
        assertEquals("review",activity.model);
        assertEquals("Compare the two offers.",require(EditText.class,
                e->"Assignment brief".equals(String.valueOf(e.getContentDescription()))).getText().toString());
        assertTrue(action("Go").isEnabled());
        assertNotNull(require(Button.class,b->"Talk to Director".equals(String.valueOf(b.getContentDescription()))));
        choose("More","Checkout rehearsal");
        assertEquals("checkout",activity.team);
        assertEquals("Compare the two offers.",activity.brief);
        checkSockets(5,true);
        DeskHardware.Bank bank=require(DeskHardware.Bank.class,v->true);
        for(int i=0;i<bank.getChildCount();i++)((Button)bank.getChildAt(i)).setTextSize(21);
        bank.requestLayout();
        layout();
        checkSockets(5,false);
        draw("phone-larger-team-labels");
    }

    private void assertPalette(boolean dark){
        assertEquals("Requested app mode",dark,activity.dark);
        int expected=dark?android.content.res.Configuration.UI_MODE_NIGHT_YES:android.content.res.Configuration.UI_MODE_NIGHT_NO;
        int mode=activity.palette.getResources().getConfiguration().uiMode;
        assertEquals("Night-qualified assets follow the app",expected,mode&android.content.res.Configuration.UI_MODE_NIGHT_MASK);
        float background=android.graphics.Color.luminance(activity.paper);
        for(int color:new int[]{activity.ink,activity.muted,activity.relay}){
            float text=android.graphics.Color.luminance(color);
            assertTrue("Contrast against the page", (Math.max(text,background)+.05f)/(Math.min(text,background)+.05f)>=4.5f);
        }
    }

    private void themeThroughSettings(String name){
        tap(require(LinearLayout.class,v->"Settings".equals(String.valueOf(v.getContentDescription()))));
        assertEquals("setup",activity.route);
        choose("Theme · ",name);
        tap(action("Back"));
    }

    @Test public void themeKeepsTheOfficeDraftAndWindowFinish() throws Exception {
        installOffice();
        assertEquals(0,activity.themeChoice());
        assertPalette(false);
        OfficeFinish.select(activity,2);
        tap(action("Launch"));
        EditText input=require(EditText.class,e->"Assignment brief".equals(String.valueOf(e.getContentDescription())));
        input.setText("Review both drafts before launch.");
        themeThroughSettings("Dark");
        assertEquals("office",activity.route);
        assertPalette(true);
        assertEquals(2,activity.themeChoice());
        assertEquals(2,OfficeFinish.current(activity));
        assertTrue(Observatory.selected(activity));
        assertEquals("launch",activity.team);
        assertEquals("Review both drafts before launch.",require(EditText.class,
                e->"Assignment brief".equals(String.valueOf(e.getContentDescription()))).getText().toString());
        checkSockets(4,true);
        draw("phone-office-dark");
        themeThroughSettings("Light");
        assertPalette(false);
        assertEquals(1,activity.themeChoice());
        assertEquals(2,OfficeFinish.current(activity));
        assertEquals("Review both drafts before launch.",activity.brief);
        checkSockets(4,true);
        draw("phone-office-light");
        themeThroughSettings("System");
        assertEquals(0,activity.themeChoice());
        assertPalette(false);
    }

    @Test @Config(sdk=37,qualifiers="w412dp-h915dp-port-night-mdpi")
    public void systemNightCanBeOverriddenWithoutLosingRoomText() throws Exception {
        installOffice();
        assertPalette(true);
        Observatory.choose(activity,false);
        activity.show("office");layout();
        draw("phone-coast-dark");
        activity.show("room/desk");layout();
        EditText words=require(EditText.class,e->"room-draft/desk".equals(e.getTag()));
        words.setText("  Unsent room note  ");
        activity.chooseTheme(1);layout();
        assertPalette(false);
        assertEquals("room/desk",activity.route);
        assertEquals("  Unsent room note  ",require(EditText.class,e->"room-draft/desk".equals(e.getTag())).getText().toString());
        activity.chooseTheme(0);layout();
        assertPalette(true);
        assertFalse(Observatory.selected(activity));
    }

    @Test @Config(sdk=37,qualifiers="w1280dp-h850dp-land-notnight-mdpi")
    public void paletteKeepsTraceSelectionAndKeyboardRole() throws Exception {
        installOffice();
        activity.open("run/example");layout();
        TeamTrace graph=require(TeamTrace.class,v->true);
        int right=android.view.KeyEvent.KEYCODE_DPAD_RIGHT;
        assertTrue(graph.onKeyDown(right,new android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN,right)));
        assertTrue(graph.onKeyDown(right,new android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN,right)));
        assertTrue(graph.getContentDescription().toString().contains("Scout"));
        tap(action("Time"));
        int event=2;
        require(SeekBar.class,v->true).setProgress(event);
        themeThroughSettings("Dark");
        assertPalette(true);
        assertEquals("run/example",activity.route);
        assertTrue(action("Time").isSelected());
        assertEquals(event,require(SeekBar.class,v->true).getProgress());
        draw("tablet-time-dark");
        tap(action("Team"));
        assertTrue(require(TeamTrace.class,v->true).getContentDescription().toString().contains("Scout"));
        activity.chooseTheme(1);layout();
        assertPalette(false);
        assertEquals(event,require(SeekBar.class,v->true).getProgress());
        assertTrue(require(TeamTrace.class,v->true).getContentDescription().toString().contains("Scout"));
        draw("tablet-team-light");
    }

    @Test public void finishesAndWindowSelectionsAreIndependent() throws Exception {
        installOffice();
        assertEquals(0,OfficeFinish.current(activity));
        for(int i:new int[]{1,2,3,0}){
            activity.show("setup");layout();
            choose("Appearance · ",OfficeFinish.NAMES[i]);
            assertEquals(i,OfficeFinish.current(activity));
            assertTrue(Observatory.selected(activity));
            activity.show("office");layout();
            assertNotNull(require(View.class,v->v.getBackground() instanceof OfficeFinish));
            draw("phone-"+OfficeFinish.IDS[i]);
        }
        activity.show("setup");layout();
        choose("Appearance · ","Sea glass");
        choose("Window · ","Coast");
        assertFalse(Observatory.selected(activity));
        assertEquals(2,OfficeFinish.current(activity));
        activity.show("office");layout();
        assertNull(locate(activity.frame,Observatory.class,v->true));
        assertNotNull(locate(activity.findViewById(android.R.id.content),Coast.class,v->true));
        draw("phone-coast");
        activity.show("setup");layout();
        choose("Window · ","Observatory");
        assertTrue(Observatory.selected(activity));
        assertEquals(2,OfficeFinish.current(activity));
    }

    @Test @Config(sdk=37,qualifiers="w1280dp-h850dp-land-notnight-mdpi")
    public void tabletTraceUsesTheSelectedCheckoutEventInBothViews() throws Exception {
        installOffice();
        assertTrue("Expanded window",activity.wide());
        assertEquals(LinearLayout.VERTICAL,activity.tabs.getOrientation());
        checkSockets(0,true);
        draw("tablet-office");
        tap(require(LinearLayout.class,v->String.valueOf(v.getContentDescription()).startsWith(CHECKOUT+".")));
        assertEquals("run/example",activity.route);
        require(TeamTrace.class,v->String.valueOf(v.getContentDescription()).startsWith("Team map, 10 roles"));
        require(TextView.class,v->v.getText().toString().startsWith("Run complete · 100%"));
        require(TextView.class,v->v.getText().toString().contains("Director · Lead"));
        require(TextView.class,v->v.getText().toString().contains("Publisher · Verifier"));
        assertNull(locate(activity.frame,TextView.class,v->v.getText().toString().contains("publisher.verifier")
                ||v.getText().toString().contains("director.lead")));
        draw("tablet-team");
        tap(action("Time"));
        SeekBar slider=require(SeekBar.class,v->true);
        assertEquals(items(activity.state,"events").size()-1,slider.getMax());
        int failure=-1;
        for(int i=0;i<items(activity.state,"events").size();i++)
            if("failed".equals(items(activity.state,"events").get(i).optString("kind")))failure=i;
        assertTrue("Fixture must include the failing check",failure>=0);
        slider.setProgress(failure);
        TeamTrace timeline=require(TeamTrace.class,v->true);
        assertTrue(timeline.getContentDescription().toString().contains("failed"));
        int then=items(activity.state,"events").get(failure).optInt("progress");
        require(TextView.class,v->v.getText().toString().contains("Check failed · "+then+"% at this step"));
        require(TextView.class,v->v.getText().toString().contains("Challenger · Tester"));
        require(TextView.class,v->v.getText().toString().contains("Integrator · Resolver"));
        draw("tablet-time");
        assertEquals(Arrays.asList(StudioFeedback.Cue.SWITCH),output.sounds);
        timeline.onKeyDown(android.view.KeyEvent.KEYCODE_DPAD_RIGHT,
                new android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN,android.view.KeyEvent.KEYCODE_DPAD_RIGHT));
        assertEquals(StudioFeedback.Cue.STEP,output.sounds.get(output.sounds.size()-1));
        int manualCount=output.sounds.size();
        slider.setProgress(0);
        tap(action("Replay"));
        shadowOf(Looper.getMainLooper()).idleFor(920,TimeUnit.MILLISECONDS);
        tap(action("Pause replay"));
        assertEquals("Recorded events and programmatic cursor moves stay quiet",manualCount,output.sounds.size());
        slider.setProgress(failure);
        tap(action("Team"));
        assertEquals(failure,require(SeekBar.class,v->true).getProgress());
        tap(action("Latest"));
        assertEquals(slider.getMax(),require(SeekBar.class,v->true).getProgress());
    }

    // Exercise the production wizard with an in-memory protocol peer. It never
    // signs in, opens a browser, synthesizes media, or persists an actual key.
    private static class SetupPeer extends FirstRun.Transport {
        final ArrayList<String> requests=new ArrayList<>();
        final JSONObject state;
        boolean configured,available=true,signedIn=true,pending,hasEngine=true,hasInstaller;
        @Override boolean hasVoiceEngine(MainActivity a){return hasEngine;}
        @Override android.content.Intent voiceInstaller(MainActivity a){
            return hasInstaller?new android.content.Intent(android.speech.tts.TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA):null;
        }
        JSONObject scan=json("providers",new JSONArray(),"voices",new JSONArray());
        String reused="",base="";
        String profile="",effort="",fast="",assigned="",voiceModel="";
        SetupPeer(JSONObject current)throws Exception{state=new JSONObject(current.toString());}
        JSONObject status(){
            return json("configured",configured,"localOnly",state.optBoolean("localOnly"),
                    "defaultModel",state.optString("defaultModel","local"),
                    "codex",json("available",available,"signedIn",signedIn,"method",signedIn?"chatgpt":"none",
                    "state",signedIn?"signedIn":pending?"pending":"idle",
                    "userCode",pending?"DEMO-ONLY":"","verificationUri",pending?"https://auth.openai.com/codex/device":""));
        }
        @Override JSONObject call(OfficeClient client,String path,JSONObject body)throws Exception{
            if("state".equals(path))return new JSONObject(state.toString());
            String op=body==null?"":body.optString("action");
            requests.add(path+(op.isEmpty()?"":"/"+op));
            if("setup".equals(path))return status();
            if("setup/scan".equals(path))return scan;
            if("setup/login".equals(path)){pending=op.equals("start");return status();}
            if("setup/catalog".equals(path)){
                assertFalse(state.getBoolean("localOnly"));
                assertEquals("",body.optString("key"));
                return json("provider",body.getString("provider"),"models",new JSONArray().put(json(
                        "id","test-model","name","Atlas","context",16384,"source","provider",
                        "defaultEffort","low","efforts",new JSONArray().put("low").put("max"))));
            }
            if("voice/settings".equals(path)){
                if(body!=null){
                    fast=body.optString("fast");
                    assigned=body.optString("assigned");
                    if(body.has("options"))voiceModel=body.getJSONObject("options").getJSONObject("openai").getString("model");
                }
                return json("fast",fast,"providers",new JSONArray().put(json("id","openai","name","OpenAI",
                    "ready",true,"configured",true,"tts",true,"stt",true,"models",new JSONArray().put("tone-1").put("tone-2")))
                        .put(json("id","elevenlabs","name","ElevenLabs","ready",false,"configured",false,"tts",true,
                                "models",new JSONArray().put("demo-voice-model"))));
            }
            if(path.startsWith("voice/voices?provider=openai"))
                return json("voices",new JSONArray().put(json("id","openai:demo","name","Studio sample","preview",false)));
            if("action".equals(path)){
                state.put("rev",state.optLong("rev")+1);
                if("localOnly".equals(op))state.put("localOnly",body.getBoolean("enabled"));
                else if("profile".equals(op)){
                    JSONObject p=body.getJSONObject("profile");
                    profile=p.getString("id");effort=p.getString("effort");reused=body.optString("id");base=p.optString("baseURL");
                    assertFalse(profile.isEmpty());assertNull(OfficeClient.item(state,"profiles",profile));
                    state.getJSONArray("profiles").put(p);
                }else if("test".equals(op)){
                    OfficeClient.item(state,"profiles",profile).put("ready",true).put("effectiveEffort",effort);
                    return json("id",profile,"text","Connected.");
                }else if("defaultModel".equals(op)){
                    assertTrue(OfficeClient.item(state,"profiles",profile).getBoolean("ready"));
                    state.put("defaultModel",body.getString("model"));
                }else throw new AssertionError("Unexpected office action");
                return json("id",profile);
            }
            throw new AssertionError("Unexpected setup request");
        }
        @Override byte[] preview(OfficeClient client,JSONObject request){throw new AssertionError("Unexpected synthesis");}
    }
    /** Entirely synthetic provider and starter catalogs. No HTTP or model generation. */
    private static final class OnboardingPeer extends SetupPeer {
        static final String REF="https://api.refuseless.com/v1";
        String installID="",voiceKey="",savedKey="";
        String authorization="https://auth.openai.com/api/accounts/authorize?client_id=dynamic_agent_client"+
                "&redirect_uri=http%3A%2F%2F127.0.0.1%3A34341%2Fauth%2Fcallback&response_type=code"+
                "&state=sample&nonce=sample_nonce&ext_agent_host_id=sample_host&code_challenge=sample_code&code_challenge_method=S256";
        int reads,installs,modelQueries,voiceQueries,networkChecks,plans;
        JSONObject hostRequest,noteRequest,previewRequest;
        int localReads,stops,claims,invites;
        String destination="";
        boolean liquid;
        volatile int recordings,transcriptions;
        volatile JSONObject turnRequest;
        @Override void turn(OfficeClient client,JSONObject body,OfficeClient.Stream socket,OfficeClient.VoiceHandler handler)throws Exception{
            assertTrue(liquid);assertTrue(body.getBoolean("localOnly"));turnRequest=body;
            handler.receive(json("kind","transcript","revision",1,"lane","user"));
            handler.receive(json("kind","final","revision",1,"lane","fast","text","An offline response."));
            handler.receive(json("kind","done","revision",1,"latencyMs",50));
        }
        FixtureMicrophone recording;
        final java.util.concurrent.CountDownLatch transcribed=new java.util.concurrent.CountDownLatch(1);
        @Override boolean hasRecognizer(MainActivity a){return false;}
        @Override LocalUtterance.Source microphone(){
            recordings++;recording=new FixtureMicrophone(8);return recording;
        }
        @Override String localTranscript(OfficeClient client,byte[] pcm,OfficeClient.Stream request){
            assertTrue(liquid);assertTrue(client.origin.startsWith("http://127.0.0.1:"));
            assertEquals((8+60)*640,pcm.length);transcriptions++;transcribed.countDown();return "local note";
        }
        JSONArray localVoices(){
            return new JSONArray().put(json("id","local:agency-female","name","Alto · Liquid","preview",true))
                    .put(json("id","local:agency-male","name","Baritone · Liquid","preview",true));
        }
        @Override byte[] preview(OfficeClient client,JSONObject request){
            if(!liquid||!request.optString("voice").startsWith("local:"))throw new AssertionError("Unexpected synthesis");
            previewRequest=request;return new byte[0];
        }
        boolean failInstall,failCatalog,browser,failAccount,failScan,initializing;
        Runnable beforeModelReply,beforeVoiceReply;
        OnboardingPeer(JSONObject current)throws Exception{
            super(current);available=false;signedIn=false;
            JSONObject provider=json("id","refuseless","provider","compatible","baseURL",REF,"method","api","name","Refuseless");
            JSONObject eleven=json("id","elevenlabs","name","ElevenLabs","voices",new JSONArray());
            scan=json("onDevice",true,"providers",new JSONArray().put(provider),"voices",new JSONArray().put(eleven),
                    "starter",starter("available","small"));
        }
        JSONObject starter(String state,String id){
            return json("id",id,"name","small".equals(id)?"Pocket":"Full","state",state,"bytes",500_000_000,
                    "received","installing".equals(state)?125_000_000:0,"profileID","starter","choices",new JSONArray()
                    .put(json("id","small","name","Pocket","bytes",500_000_000,"state","available"))
                    .put(json("id","full","name","Full","bytes",900_000_000,"state","available")));
        }
        JSONObject status(){
            if(!browser)return super.status();
            return json("configured",false,"codex",json("available",true,"browser",true,"signedIn",signedIn,
                    "state",signedIn?"signedIn":pending?(initializing?"starting":"pending"):"idle","method",signedIn?"chatgpt":"none",
                    "verificationUri",pending&&!initializing?authorization:""));
        }
        @Override JSONObject call(OfficeClient client,String path,JSONObject body)throws Exception{
            if("setup/invite".equals(path)){
                assertTrue(client.publicOnly);assertEquals("public",body.getString("network"));invites++;
                String ticket=java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(new byte[32]);
                return json("webLink",client.origin+"/#pair="+ticket,"expires",Instant.now().plusSeconds(260).toString());
            }
            if("setup/claim".equals(path)){
                claims++;destination=client.origin;
                assertTrue(client.publicOnly);assertEquals(1,body.length());
                assertEquals(43,body.getString("ticket").length());
                throw new IOException("Expired fixture");
            }
            if(liquid&&path.startsWith("voice/transcript?"))return json("revision",0,"events",new JSONArray());
            if(liquid&&"voice/settings".equals(path)){
                if(body!=null){
                    if(body.has("assigned"))assigned=body.optString("assigned");
                    fast=body.optString("fast");
                }
                return json("fast","starter","localOnly",true,"assignments",assigned.isEmpty()?json():json("director.lead",assigned),
                        "providers",new JSONArray().put(json("id","local","name","On this host","ready",true,
                        "configured",true,"tts",true,"stt",true,"models",new JSONArray().put("system"))));
            }
            if(liquid&&path.startsWith("voice/voices?provider=local")){
                localReads++;return json("voices",localVoices(),"next","");
            }
            if("setup/understand".equals(path)){
                noteRequest=body;
                return json("text","Test observation");
            }
            if("setup/network".equals(path)){
                networkChecks++;
                return json("connected",true,"privateNetwork","Tailscale","detail","Private connection detected.",
                        "links",new JSONArray().put(json("name","Tailscale","url","https://tailscale.com/download"))
                                .put(json("name","Unsafe","url","http://bad.invalid")));
            }
            if("hosting".equals(path)){
                plans++;
                return json("plans",new JSONArray().put(json("id","aws","name","AWS Lightsail"))
                        .put(json("id","gcp","name","Google Cloud"))
                        .put(json("id","vps","name","Your Linux host"))
                        .put(json("id","oracle","name","Oracle Cloud","estimate","Check the console for current costs.")));
            }
            if("setup/host".equals(path)){
                hostRequest=body;
                return json("script","# mock installer","steps",new JSONArray().put("Review the price.").put("Install in your own account."),
                        "consoleURL","oracle".equals(body.optString("provider"))?"https://cloud.oracle.com/":"http://bad.invalid",
                        "cleanup","Remove the server and review your billing.");
            }
            if(failAccount&&"setup".equals(path)||failScan&&"setup/scan".equals(path))throw new IOException();
            if("setup/login".equals(path)&&"logout".equals(body.optString("action")))signedIn=false;
            if("setup/starter".equals(path)){
                if(body!=null&&"cancel".equals(body.optString("action"))){
                    stops++;return starter("failed",installID).put("detail","Download paused. Select this model to resume.");
                }
                if(body!=null){
                    installs++;
                    installID=body.optString("id","small");
                    return starter("installing",installID);
                }
                reads++;
                if(failInstall)return starter("failed",installID).put("detail","Free up space.");
                JSONObject ready=json("id","starter","name","Pocket","model",installID,"provider","starter","ready",true,"local",true);
                state.getJSONArray("profiles").put(ready);
                state.put("defaultModel","starter").put("rev",state.optLong("rev")+1);
                return starter("ready",installID);
            }
            if("setup/catalog".equals(path)&&body.has("key")){
                modelQueries++;
                assertFalse(state.optBoolean("localOnly"));
                assertEquals(REF,body.optString("baseURL"));
                assertEquals("compatible",body.optString("provider"));
                if(beforeModelReply!=null){Runnable r=beforeModelReply;beforeModelReply=null;r.run();}
                if(failCatalog)throw new IOException("Unsafe provider detail "+body.optString("key"));
                String name=body.optString("key").endsWith("second")?"Second":"First";
                return json("provider","compatible","models",new JSONArray()
                        .put(json("id","base","name",name,"efforts",new JSONArray().put("off").put("low").put("high").put("max"),
                                "defaultEffort","low","source","provider"))
                        .put(json("id","new","name","Next","efforts",new JSONArray().put("off").put("high"),"defaultEffort","off")));
            }
            if("action".equals(path)&&"profile".equals(body.optString("action")))savedKey=body.optString("key");
            if("voice/catalog".equals(path)){
                voiceQueries++;
                assertFalse(state.optBoolean("localOnly"));
                assertEquals("elevenlabs",body.optString("provider"));
                if(beforeVoiceReply!=null){Runnable r=beforeVoiceReply;beforeVoiceReply=null;r.run();}
                if(failCatalog)throw new IOException("Unsafe provider detail "+body.optString("key"));
                boolean next=body.has("cursor");
                String name=body.optString("key").endsWith("second")?"Pearl":"Rose";
                return json("models",new JSONArray().put("flash").put("studio"),"next",next?"":"next",
                        "voices",new JSONArray().put(json("id","fish:ignored","name","Wrong service"))
                        .put(json("id","elevenlabs:"+name,"name",name))
                        .put(json("id",next?"elevenlabs:River":"elevenlabs:"+name,"name",next?"River":name)));
            }
            if("voice/key".equals(path)){
                assertEquals("elevenlabs",body.optString("provider"));
                voiceKey=body.getString("key");return call(client,"voice/settings",null);
            }
            if("voice/settings".equals(path)&&!voiceKey.isEmpty()){
                if(body!=null){
                    assigned=body.optString("assigned");
                    voiceModel=body.getJSONObject("options").getJSONObject("elevenlabs").getString("model");
                }
                return json("providers",new JSONArray().put(json("id","elevenlabs","name","ElevenLabs",
                        "ready",true,"configured",true,"tts",true,"models",new JSONArray().put("flash").put("studio"))));
            }
            return super.call(client,path,body);
        }
    }

    private OnboardingPeer standalone()throws Exception{
        installOffice();activity.deviceOffice=true;
        OnboardingPeer peer=new OnboardingPeer(activity.state);
        activity.setup=new FirstRun(activity,peer);
        return peer;
    }
    private EditText setupKey(){return require(EditText.class,e->"setup-key".equals(e.getTag()));}
    private void debounce()throws Exception{
        shadowOf(Looper.getMainLooper()).idleFor(600,TimeUnit.MILLISECONDS);settleSetup();
    }
    private void provider() throws Exception {
        assertTrue(activity.setup.offer());settleSetup();
        tap(action("Models and providers"));chooseResult("Providers","Refuseless");
    }
    private void voiceProvider() throws Exception {
        tap(action("Browse voices"));settleSetup();choose("Playback · ","ElevenLabs");
    }
    private void noChoice(String prefix){
        assertNull(locate(activity.frame,Button.class,v->v.getText().toString().startsWith(prefix)));
    }

    @Test public void freshInstallNeedsNoAccountAndOpensAfterVerifiedDownload()throws Exception{
        OnboardingPeer peer=standalone();
        peer.failAccount=true;
        assertTrue(activity.setup.offer());settleSetup();
        assertEquals(0,peer.installs);
        assertFalse(activity.setup.hostPlayback());
        noChoice("Advanced connection");
        assertNotNull(require(TextView.class,v->v.getText().toString().contains("500 MB")));
        installOfflineVoice();draw("android-fresh-install");
        tap(action("Download & start"));settleSetup();
        assertEquals(1,peer.installs);
        assertEquals("small",peer.installID);
        assertNotNull(require(TextView.class,t->t.getText().toString().contains("25%")));
        draw("android-installing");
        shadowOf(Looper.getMainLooper()).idleFor(1300,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals(1,peer.reads);
        assertEquals("office",activity.route);
        assertEquals("starter",activity.model);assertEquals("starter",peer.fast);
        assertFalse(activity.setup.hostPlayback());
        assertFalse(peer.requests.contains("action/localOnly"));
        assertFalse(peer.requests.contains("action/test"));
        assertTrue(activity.getPreferences(Context.MODE_PRIVATE).getBoolean(activity.setup.preferenceKey(),false));
        draw("android-local-office");
    }

    @Test public void alternateDownloadFailureIsRecoverableAndNeverRepeatsThePost()throws Exception{
        OnboardingPeer peer=standalone();
        peer.failInstall=true;
        assertTrue(activity.setup.offer());settleSetup();
        tap(action("Choose another local model"));
        AlertDialog choices=ShadowAlertDialog.getLatestAlertDialog();
        Button full=locate(choices.getWindow().getDecorView(),Button.class,b->b.getText().toString().startsWith("Full · 900 MB"));
        assertNotNull(full);tap(full);
        assertEquals(0,peer.installs);
        tap(action("Download & start"));settleSetup();
        assertEquals("full",peer.installID);
        shadowOf(Looper.getMainLooper()).idleFor(1500,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals(1,peer.installs);assertTrue(activity.setup.active());
        assertNotNull(action("Retry download"));
        shadowOf(Looper.getMainLooper()).idleFor(3000,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals(1,peer.reads);assertEquals(1,peer.installs);
        peer.failInstall=false;tap(action("Retry download"));settleSetup();
        tap(action("Set up later"));shadowOf(Looper.getMainLooper()).idleFor(3000,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals(1,peer.reads);assertEquals(2,peer.installs);assertEquals("full",peer.installID);
    }

    @Test public void readyLocalProfileWinsEvenWhenACloudAccountAndStarterAreAvailable()throws Exception{
        OnboardingPeer peer=standalone();
        peer.signedIn=true;peer.available=true;
        JSONObject local=json("id","ready","name","Available here","model","on-device","ready",true,"local",true);
        JSONObject hosted=json("id","hosted","name","Remote","ready",true,"local",false);
        for(JSONObject state:new JSONObject[]{activity.state,peer.state}){
            state.getJSONArray("profiles").put(hosted).put(local);
            state.put("defaultModel","ready");
        }
        assertTrue(activity.setup.offer());settleSetup();
        noChoice("Download & start");
        installOfflineVoice();draw("android-local-ready");
        tap(action("Start with this model"));settleSetup();
        assertEquals("ready",peer.fast);assertEquals("ready",activity.model);
        assertEquals(0,peer.installs);assertTrue(peer.state.optBoolean("localOnly"));
    }

    @Test public void pastedKeyNeedsConsentOnceAndTracksEachModelsOwnReasoning()throws Exception{
        OnboardingPeer peer=standalone();provider();
        setupKey().setText("abl_demo_first");setupKey().setText("abl_demo_second");
        assertEquals(0,peer.modelQueries);debounce();assertEquals(0,peer.modelQueries);
        confirmSetup(true);settleSetup();
        assertEquals(1,peer.modelQueries);
        assertNotNull(action("Model · Second"));assertNotNull(action("Reasoning · Automatic (low)"));
        choose("Reasoning · ","max");
        choose("Model · ","Next");assertNotNull(action("Reasoning · Automatic (off)"));
        choose("Reasoning · ","high");
        assertTrue(peer.savedKey.isEmpty());
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains("abl_demo"));
        tap(action("Save new profile"));settleSetup();
        assertEquals("abl_demo_second",peer.savedKey);assertEquals("high",peer.effort);
        assertFalse(peer.requests.contains("action/test"));
        assertEquals(1,java.util.Collections.frequency(peer.requests,"action/localOnly"));
    }

    @Test public void supersededCatalogAndFailedRetryCannotSaveStaleResultsOrRevealTheKey()throws Exception{
        OnboardingPeer peer=standalone();
        activity.state.put("localOnly",false);peer.state.put("localOnly",false);provider();
        peer.beforeModelReply=()->activity.ui.post(()->setupKey().setText("abl_demo_second"));
        setupKey().setText("abl_demo_first");debounce();noChoice("Model · First");debounce();
        assertEquals(2,peer.modelQueries);assertNotNull(action("Model · Second"));
        peer.failCatalog=true;setupKey().setText("abl_secret_test");noChoice("Save new profile");debounce();
        noChoice("Model · Second");noChoice("Save new profile");
        assertNotNull(require(TextView.class,v->v.getText().toString().startsWith("Couldn’t load models")));
        assertNull(locate(activity.frame,TextView.class,t->!(t instanceof EditText)&&t.getText().toString().contains("abl_secret")));
        setupKey().setText("abl_leave_before_lookup");activity.setup.background();debounce();
        assertEquals(3,peer.modelQueries);assertEquals(0,setupKey().length());assertTrue(peer.savedKey.isEmpty());
    }

    @Test public void voiceCatalogIsStatelessPagedAndBindsTheSelectedVersionOnlyWithConsent()throws Exception{
        OnboardingPeer peer=standalone();
        assertTrue(activity.setup.offer());settleSetup();voiceProvider();
        setupKey().setText("fake-voice-first");debounce();assertEquals(0,peer.voiceQueries);
        confirmSetup(true);settleSetup();assertEquals(2,peer.voiceQueries);
        assertNotNull(action("Voice · Rose"));noChoice("Preview voice");
        choose("Voice model · ","studio");
        noChoice("More voices");assertEquals(2,peer.voiceQueries);
        assertTrue(peer.voiceKey.isEmpty());assertTrue(peer.assigned.isEmpty());
        choose("Voice · ","River");assertNotNull(action("Voice model · studio"));
        tap(action("Connect & use this voice"));settleSetup();
        assertEquals("fake-voice-first",peer.voiceKey);assertEquals("elevenlabs:River",peer.assigned);
        assertEquals("studio",peer.voiceModel);assertTrue(activity.setup.hostPlayback());
        assertTrue(activity.setup.active());assertNotNull(action("Download & start"));
        assertNotNull(require(TextView.class,t->t.getText().toString().startsWith("Voice saved.")));
        assertEquals(1,java.util.Collections.frequency(peer.requests,"action/localOnly"));
    }

    @Test public void editingVoiceKeysRejectsLateRepliesAndFailedCatalogLeavesNothingToConnect()throws Exception{
        OnboardingPeer peer=standalone();
        activity.state.put("localOnly",false);peer.state.put("localOnly",false);
        assertTrue(activity.setup.offer());settleSetup();voiceProvider();
        peer.beforeVoiceReply=()->activity.ui.post(()->setupKey().setText("fake-voice-second"));
        setupKey().setText("fake-voice-first");debounce();noChoice("Voice · Rose");debounce();
        assertTrue(peer.voiceQueries>=3&&peer.voiceQueries<=4);assertNotNull(action("Voice · Pearl"));
        peer.failCatalog=true;setupKey().setText("fake-voice-third");debounce();
        noChoice("Connect & use");noChoice("Voice · ");assertTrue(peer.voiceKey.isEmpty());
        assertNotNull(require(TextView.class,v->v.getText().toString().startsWith("Couldn’t load voices")));
        tap(action("Back to connections"));settleSetup();
        assertTrue(peer.assigned.isEmpty());
    }

    @Test public void officialBrowserLoginOpensOnlyOnRequestAndResumesWithOfficeStatus()throws Exception{
        OnboardingPeer peer=standalone();peer.browser=true;
        assertTrue(activity.setup.offer());settleSetup();
        assertNull(shadowOf(activity).getNextStartedActivity());
        tap(action("Sign in with ChatGPT"));settleSetup();
        assertFalse(peer.requests.contains("setup/login/start"));assertNull(shadowOf(activity).getNextStartedActivity());
        confirmSetup(true);settleSetup();
        android.content.Intent opened=shadowOf(activity).getNextStartedActivity();
        assertNotNull(opened);assertEquals(peer.authorization,opened.getDataString());
        assertNotNull(action("Open OpenAI sign-in"));
        activity.setup.background();activity.setup.foreground();settleSetup();
        assertNull(shadowOf(activity).getNextStartedActivity());
        tap(action("Open OpenAI sign-in"));assertNotNull(shadowOf(activity).getNextStartedActivity());
        peer.pending=false;peer.signedIn=true;
        activity.setup.background();activity.setup.foreground();settleSetup();
        assertNotNull(action("Continue with ChatGPT"));tap(action("Advanced"));
        tap(action("Sign out of ChatGPT"));confirmSetup(true);settleSetup();
        assertFalse(peer.signedIn);assertNotNull(action("Sign in with ChatGPT"));
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains("sample_nonce"));
    }

    @Test public void credentialsAndBrowserRedirectsAreBoundToTheirSelectedService()throws Exception{
        OnboardingPeer peer=standalone();String valid=peer.authorization;
        assertTrue(FirstRun.browserLink(valid));
        assertTrue(FirstRun.browserLink(valid.replace("dynamic_agent_client","oaiapp_ABC")));
        for(String bad:new String[]{valid.replace("auth.openai.com","evil.invalid"),valid.replace("127.0.0.1","127.0.0.2"),
                valid.replace("callback","callback%3Fbad"),valid.replace("auth.openai.com","auth.openai.com@evil.invalid"),
                valid.replace("S256","plain"),valid.replace("dynamic_agent_client","other"),valid+"&redirect_uri=bad",valid+"&redirect%5Furi=bad",
                valid.replace("34341","0"),valid.replace("34341","65536"),valid+"#test"})
            assertFalse(FirstRun.browserLink(bad));
        assertTrue(SetupChoices.automaticCatalog("refuseless","compatible",OnboardingPeer.REF));
        assertFalse(SetupChoices.automaticCatalog("refuseless","compatible",OnboardingPeer.REF+".invalid"));
        assertFalse(SetupChoices.automaticCatalog("compatible","compatible",OnboardingPeer.REF));
        assertFalse(SetupChoices.automaticCatalog("refuseless","openai",OnboardingPeer.REF));
        peer.scan.getJSONArray("providers").getJSONObject(0).put("baseURL","https://bad.invalid/v1");
        activity.state.put("localOnly",false);peer.state.put("localOnly",false);
        provider();setupKey().setText("abl_demo_first");debounce();tap(action("Find models"));settleSetup();
        assertEquals(0,peer.modelQueries);assertTrue(peer.savedKey.isEmpty());
    }

    @Test public void installedOfflineVoicesPreferExactLocaleThenQualityAndLatency(){
        java.util.Locale here=java.util.Locale.UK;
        java.util.Set<String> installed=java.util.Collections.emptySet();
        android.speech.tts.Voice high=new android.speech.tts.Voice("high",here,500,100,false,installed);
        android.speech.tts.Voice slow=new android.speech.tts.Voice("slow",here,500,400,false,installed);
        android.speech.tts.Voice low=new android.speech.tts.Voice("low",here,100,100,false,installed);
        android.speech.tts.Voice remote=new android.speech.tts.Voice("remote",here,600,10,true,installed);
        android.speech.tts.Voice american=new android.speech.tts.Voice("american",java.util.Locale.US,600,10,false,installed);
        android.speech.tts.Voice missing=new android.speech.tts.Voice("missing",here,600,10,false,
                java.util.Collections.singleton(android.speech.tts.TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED));
        java.util.List<android.speech.tts.Voice> results=SetupChoices.offlineVoices(Arrays.asList(slow,remote,low,missing,american,high),here);
        assertEquals(Arrays.asList(high,slow,low,american),results);
        assertSame(high,SetupChoices.preferredVoice(results,"",here));
        assertSame(low,SetupChoices.preferredVoice(results,"low",here));
        assertNull(SetupChoices.preferredVoice(results,"",java.util.Locale.KOREA));
    }

    @Test public void privateNetworkAndHostSetupAreOptionalAndNeverDeployOrShareCredentials()throws Exception{
        OnboardingPeer peer=standalone();peer.browser=true;
        assertTrue(activity.setup.offer());settleSetup();
        assertEquals(0,peer.networkChecks);assertEquals(0,peer.plans);
        installOfflineVoice();draw("android-on-device");
        tap(action("Keep working while I’m away"));settleSetup();
        assertEquals(1,peer.networkChecks);assertEquals(1,peer.plans);
        assertNull(peer.hostRequest);
        assertNotNull(action("Connect an existing office"));
        tap(action("Set up a VPN"));
        assertNotNull(action("Tailscale  ↗"));noChoice("Unsafe");
        draw("android-away");
        tap(action("Oracle Cloud"));assertNotNull(action("Prepare setup instructions"));
        assertNull(peer.hostRequest);
        tap(action("Prepare setup instructions"));settleSetup();
        assertEquals("oracle",peer.hostRequest.getString("provider"));
        assertEquals("arm64",peer.hostRequest.getString("arch"));
        assertEquals("",peer.hostRequest.getString("domain"));
        assertEquals(3,peer.hostRequest.length());
        assertNotNull(action("Open provider console  ↗"));
        draw("android-host-instructions");
        tap(action("Review install script"));
        AlertDialog dialog=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull(locate(dialog.getWindow().getDecorView(),TextView.class,t->t.getText().toString().contains("mock installer")));
        dialog.dismiss();
        tap(action("Connect an existing office"));
        AlertDialog paste=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull(locate(paste.getWindow().getDecorView(),EditText.class,e->"Paste device link".contentEquals(e.getHint())));
        paste.dismiss();
        assertEquals(0,peer.installs);assertNull(shadowOf(activity).getNextStartedActivity());
        assertTrue(peer.state.getBoolean("localOnly"));
    }

    @Test public void hostInstructionsSupportPrivateMachinesAndValidateOptionalDomain()throws Exception{
        OnboardingPeer peer=standalone();activity.show("setup");layout();
        tap(action("Keep working while I’m away"));settleSetup();
        assertNotNull(action("Google Cloud"));assertNotNull(action("AWS Lightsail"));tap(action("Your Linux host"));
        tap(action("Advanced"));EditText input=require(EditText.class,e->"setup-domain".equals(e.getTag()));
        input.setText("https://office.example.com/wrong");
        tap(action("Prepare setup instructions"));settleSetup();assertNull(peer.hostRequest);
        input=require(EditText.class,e->"setup-domain".equals(e.getTag()));input.setText("office.example.com");
        tap(action("Prepare setup instructions"));settleSetup();
        assertEquals("office.example.com",peer.hostRequest.getString("domain"));
        assertEquals("vps",peer.hostRequest.getString("provider"));
        assertEquals("amd64",peer.hostRequest.getString("arch"));
        noChoice("Open provider console");
        tap(action("Set up later"));assertEquals("setup",activity.route);
    }

    @Test public void hostLinksAndPinnedVpnInvitationsUseAnExactAllowList()throws Exception{
        assertTrue(SetupAway.safeLink("https://console.cloud.google.com/compute/instances"));
        assertTrue(SetupAway.safeLink("https://tailscale.com/download"));
        for(String url:new String[]{"http://tailscale.com","https://www.wireguard.com@bad.invalid","https://console.cloud.google.com.evil.invalid/",
                "https://github.com:8443","https://aws.amazon.com//evil.invalid","javascript:evil()","https://name@aws.amazon.com"})
            assertFalse(SetupAway.safeLink(url));
        String pin=String.join("",java.util.Collections.nCopies(64,"a")),ticket=java.util.Base64.getUrlEncoder()
                .withoutPadding().encodeToString(new byte[32]);
        for(String ip:new String[]{"100.63.255.255","100.64.0.1","100.127.255.254","100.128.0.1"}){
            String origin="https://"+ip+":8443";
            JSONObject value=json("origin",origin,"pin",pin,"ticket",ticket);
            String link="agency://connect#"+java.util.Base64.getUrlEncoder().withoutPadding()
                    .encodeToString(value.toString().getBytes(StandardCharsets.UTF_8));
            if(ip.startsWith("100.64")||ip.startsWith("100.127"))assertEquals(origin,OfficeLinks.parse(link).origin);
            else assertThrows(IOException.class,()->OfficeLinks.parse(link));
        }
    }

    @Test public void offlineDictationUsesAnInstalledDialectAndNeverFallsBackToRemoteCapture(){
        assertEquals("en-GB",DeviceSpeech.matchingLanguage(Arrays.asList("fr-FR","en-US","en_GB"),java.util.Locale.UK));
        assertEquals("en-US",DeviceSpeech.matchingLanguage(Arrays.asList("fr-FR","en-US"),java.util.Locale.UK));
        assertEquals("",DeviceSpeech.matchingLanguage(Arrays.asList("fr-FR","en-US"),java.util.Locale.KOREA));
        android.content.Intent request=DeviceSpeech.intent("en-GB");
        assertEquals("en-GB",request.getStringExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE));
        assertTrue(request.getBooleanExtra(android.speech.RecognizerIntent.EXTRA_PREFER_OFFLINE,false));
    }

    @Test public void onDeviceScanOffersOnlyRealLoopbackModelsAndSkipsCloudAliases()throws Exception{
        OnboardingPeer peer=standalone();
        JSONObject row=json("id","ollama","provider","ollama","method","local","name","Ollama",
                "baseURL","http://127.0.0.1:11434","models",new JSONArray()
                        .put(json("id","hosted:cloud")).put(json("id","embed-only")).put(json("id","local-model","name","Installed")));
        peer.scan.getJSONArray("providers").put(row);
        assertTrue(activity.setup.offer());settleSetup();
        noChoice("Download & start");
        assertNotNull(require(TextView.class,v->v.getText().toString().startsWith("Installed")));
        assertFalse(peer.requests.contains("action/profile"));
        assertFalse(peer.requests.contains("action/test"));
        assertEquals("local-model",SetupChoices.installedModel(row).getString("id"));
        row.put("baseURL","https://unrelated.invalid");
        assertNull(SetupChoices.installedModel(row));
    }

    @Test public void scanCanRecoverAndVoiceKeysUseTheSameChecksWhenOpenedFromSettings()throws Exception{
        OnboardingPeer peer=standalone();peer.failScan=true;
        assertTrue(activity.setup.offer());settleSetup();
        assertNotNull(action("Advanced"));assertNotNull(action("Scan again"));
        peer.failScan=false;tap(action("Scan again"));settleSetup();assertNotNull(action("Download & start"));
        tap(action("Set up later"));
        activity.setup.openVoice("elevenlabs");settleSetup();
        setupKey().setText("abl_example_wrong_service");debounce();
        assertEquals(0,peer.voiceQueries);assertTrue(peer.voiceKey.isEmpty());
        assertNotNull(require(TextView.class,v->v.getText().toString().contains("Choose Refuseless")));
    }

    @Test public void aChatAppHintNeverClaimsTheUserHasSignedIn()throws Exception{
        OnboardingPeer peer=standalone();peer.browser=true;
        android.content.pm.PackageInfo app=new android.content.pm.PackageInfo();
        app.packageName="com.openai.chatgpt";app.applicationInfo=new android.content.pm.ApplicationInfo();
        app.applicationInfo.packageName=app.packageName;app.applicationInfo.enabled=true;
        shadowOf(activity.getPackageManager()).installPackage(app);
        assertTrue(activity.setup.offer());settleSetup();
        assertNotNull(require(TextView.class,t->t.getText().toString().startsWith("ChatGPT is installed.")));
        assertNotNull(action("Sign in with ChatGPT"));noChoice("Continue with ChatGPT");
        assertNull(shadowOf(activity).getNextStartedActivity());assertFalse(peer.signedIn);
    }

    private static byte[] wavFixture(int hz,int channels,int seconds){
        int length=hz*channels*seconds*2;
        return java.nio.ByteBuffer.allocate(44+length).order(java.nio.ByteOrder.LITTLE_ENDIAN)
                .putInt(0x46464952).putInt(36+length).putInt(0x45564157).putInt(0x20746d66).putInt(16)
                .putShort((short)1).putShort((short)channels).putInt(hz).putInt(hz*channels*2)
                .putShort((short)(channels*2)).putShort((short)16).putInt(0x61746164).putInt(length).array();
    }

    private static byte[] imageFixture(){
        Bitmap sample=Bitmap.createBitmap(1920,960,Bitmap.Config.ARGB_8888);
        try{
            sample.eraseColor(0xFF88AA22);
            java.io.ByteArrayOutputStream out=new java.io.ByteArrayOutputStream();
            assertTrue(sample.compress(Bitmap.CompressFormat.PNG,100,out));return out.toByteArray();
        }finally{sample.recycle();}
    }

    private OnboardingPeer withMedia(String id)throws Exception{
        OnboardingPeer peer=standalone();
        activity.state.getJSONArray("profiles").put(json("id","starter","model",id,"provider","starter",
                "name","Local model","local",true,"ready",true));
        activity.state.put("defaultModel","starter");
        activity.model="starter";activity.brief="Save this thought.";
        activity.show("office");layout();
        return peer;
    }

    private void chooseNote(String action){
        tap(require(Button.class,b->"Add a field note on this device".contentEquals(b.getContentDescription())));
        AlertDialog dialog=ShadowAlertDialog.getLatestAlertDialog();
        Button source=locate(dialog.getWindow().getDecorView(),Button.class,b->action.contentEquals(b.getText()));
        assertNotNull(source);tap(source);
        org.robolectric.shadows.ShadowActivity.IntentForResult pick=shadowOf(activity).getNextStartedActivityForResult();
        assertEquals(FieldNotes.PICK,pick.requestCode);
        assertEquals(android.content.Intent.ACTION_OPEN_DOCUMENT,pick.intent.getAction());
        assertTrue(pick.intent.getBooleanExtra(android.content.Intent.EXTRA_LOCAL_ONLY,false));
    }

    private void deliverNote(byte[] data)throws Exception{
        android.net.Uri file=android.net.Uri.parse("content://agency.test/selected");
        shadowOf(activity.getContentResolver()).registerInputStream(file,new java.io.ByteArrayInputStream(data));
        activity.onActivityResult(FieldNotes.PICK,android.app.Activity.RESULT_OK,new android.content.Intent().setData(file));
        settleSetup();
    }

    @Test public void photoBecomesAnEditableLocalObservationOnlyAfterReview()throws Exception{
        OnboardingPeer peer=withMedia("qwen-light");
        draw("android-field-note");
        chooseNote("Describe a photo");
        deliverNote(imageFixture());
        assertNotNull(peer.noteRequest);assertEquals("image",peer.noteRequest.getString("kind"));
        assertEquals(3,peer.noteRequest.length());assertFalse(peer.noteRequest.getString("prompt").contains(activity.brief));
        byte[] payload=android.util.Base64.decode(peer.noteRequest.getString("data"),android.util.Base64.NO_WRAP);
        assertEquals(0xff,payload[0]&255);assertEquals(0xd8,payload[1]&255);
        android.graphics.BitmapFactory.Options bounds=new android.graphics.BitmapFactory.Options();
        bounds.inJustDecodeBounds=true;
        android.graphics.BitmapFactory.decodeByteArray(payload,0,payload.length,bounds);
        assertEquals(1280,bounds.outWidth);assertEquals(640,bounds.outHeight);
        assertEquals("Save this thought.",activity.brief);
        AlertDialog dialog=ShadowAlertDialog.getLatestAlertDialog();
        EditText review=locate(dialog.getWindow().getDecorView(),EditText.class,t->"Observation".contentEquals(t.getHint()));
        assertNotNull(review);assertEquals("Test observation",review.getText().toString());
        review.setText("Reviewed text");
        tap(locate(dialog.getWindow().getDecorView(),Button.class,b->"Add to brief".contentEquals(b.getText())));
        assertEquals("Save this thought.\n\nPhoto observation\nReviewed text",activity.brief);
        assertFalse(peer.requests.contains("action/run"));
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains("Reviewed text"));
    }

    @Test public void wavObservationNeverRunsOnALinkedOfficeOrAfterAChangedModel()throws Exception{
        OnboardingPeer peer=withMedia("lfm-omni");
        chooseNote("Transcribe a WAV");deliverNote(wavFixture(16000,1,1));
        assertEquals("audio",peer.noteRequest.getString("kind"));
        AlertDialog review=ShadowAlertDialog.getLatestAlertDialog();
        review.dismiss();layout();assertEquals("Save this thought.",activity.brief);
        peer.noteRequest=null;
        chooseNote("Transcribe a WAV");activity.model="review";deliverNote(wavFixture(16000,1,1));
        assertNull(peer.noteRequest);assertEquals("Save this thought.",activity.brief);
        activity.deviceOffice=false;activity.model="starter";activity.show("office");layout();
        assertNull(locate(activity.frame,Button.class,b->"Add a field note on this device".contentEquals(b.getContentDescription())));
        activity.deviceOffice=true;activity.state.put("defaultModel","review");activity.show("office");layout();
        assertNull(locate(activity.frame,Button.class,b->"Add a field note on this device".contentEquals(b.getContentDescription())));
    }

    @Test public void wavAndFileLimitsRejectUnsafeOrUnsupportedMediaBeforeTheOffice()throws Exception{
        byte[] audio=wavFixture(48000,2,3);
        assertArrayEquals(audio,FieldNotes.wav(audio));
        byte[] compressed=audio.clone();compressed[20]=3;
        byte[] wrongDepth=audio.clone();wrongDepth[34]=8;
        byte[] truncated=audio.clone();truncated[40]=127;
        for(byte[] bad:new byte[][]{compressed,wrongDepth,truncated,new byte[4],wavFixture(7999,1,2),
                wavFixture(48001,1,2),wavFixture(16000,3,2),wavFixture(8000,1,31)})
            assertThrows(IOException.class,()->FieldNotes.wav(bad));
        assertEquals(44+30*2*16000,FieldNotes.wav(wavFixture(16000,1,30)).length);
        assertThrows(IOException.class,()->FieldNotes.bounded(new java.io.ByteArrayInputStream(new byte[5*1024*1024+1])));
        OnboardingPeer peer=withMedia("lfm-omni");
        chooseNote("Transcribe a WAV");deliverNote(compressed);
        assertNull(peer.noteRequest);assertEquals("Save this thought.",activity.brief);
    }

    @Test public void setupUsesTheInstalledOfflineVoiceWithoutRecording()throws Exception{
        OnboardingPeer peer=standalone();peer.browser=true;
        assertTrue(activity.setup.offer());settleSetup();
        installOfflineVoice();
        tap(action("Download & start"));settleSetup();
        shadowOf(Looper.getMainLooper()).idleFor(1300,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals("office",activity.route);
        assertEquals("native-local",activity.setup.localVoice());
        assertFalse(activity.setup.hostPlayback());
        assertFalse(activity.voice.floating());
        assertNull(shadowOf(activity).getLastRequestedPermission());
    }

    private void installOfflineVoice()throws Exception{
        org.robolectric.shadows.ShadowTextToSpeech.addVoice(new android.speech.tts.Voice("native-local",java.util.Locale.getDefault(),
                500,100,false,java.util.Collections.emptySet()));
        android.speech.tts.TextToSpeech engine=org.robolectric.shadows.ShadowTextToSpeech.getLastTextToSpeechInstance();
        assertNotNull(engine);
        shadowOf(engine).getOnInitListener().onInit(android.speech.tts.TextToSpeech.SUCCESS);
        settleSetup();
    }

    @Test public void quickConnectionIsOneExplicitSaveAndTestWithNoGenerationOnCancel()throws Exception{
        OnboardingPeer peer=standalone();activity.state.put("localOnly",false);peer.state.put("localOnly",false);
        provider();setupKey().setText("abl_demo_first");debounce();
        tap(action("Connect & start"));confirmSetup(false);settleSetup();
        assertTrue(peer.savedKey.isEmpty());assertFalse(peer.requests.contains("action/test"));
        tap(action("Connect & start"));confirmSetup(true);settleSetup();settleSetup();
        assertEquals("abl_demo_first",peer.savedKey);assertEquals(1,java.util.Collections.frequency(peer.requests,"action/test"));
        assertEquals("office",activity.route);assertEquals(peer.profile,activity.model);assertEquals(peer.profile,peer.fast);
        assertFalse(activity.setup.hostPlayback());assertFalse(peer.requests.contains("action/run"));
    }

    @Test public void offlineCachedModelsCannotBecomeTheRecommendedLocalChoice()throws Exception{
        OnboardingPeer peer=standalone();
        JSONObject cached=json("id","local","provider","ollama","local",true,"ready",true,"model","old");
        activity.state.put("profiles",new JSONArray().put(cached));
        peer.scan.getJSONArray("providers").put(json("id","ollama","profileID","local","provider","ollama",
                "baseURL","http://127.0.0.1:11434","method","local","live",false,
                "models",new JSONArray().put(json("id","old","name","Stale model"))));
        assertTrue(activity.setup.offer());settleSetup();
        assertNotNull(action("Download & start"));noChoice("Start with this model");
    }

    @Test public void delayedBrowserAuthorizationRespectsDenialAndOpensExactlyOnce()throws Exception{
        OnboardingPeer peer=standalone();peer.browser=true;peer.initializing=true;
        assertTrue(activity.setup.offer());settleSetup();
        tap(action("Sign in with ChatGPT"));confirmSetup(false);settleSetup();
        assertFalse(peer.pending);assertTrue(peer.state.getBoolean("localOnly"));
        tap(action("Sign in with ChatGPT"));confirmSetup(true);settleSetup();
        assertTrue(peer.pending);assertNull(shadowOf(activity).getNextStartedActivity());
        peer.initializing=false;shadowOf(Looper.getMainLooper()).idleFor(2700,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals(peer.authorization,shadowOf(activity).getNextStartedActivity().getDataString());
        shadowOf(Looper.getMainLooper()).idleFor(2700,TimeUnit.MILLISECONDS);settleSetup();
        assertNull(shadowOf(activity).getNextStartedActivity());
        tap(action("Cancel sign-in"));settleSetup();assertFalse(peer.pending);
    }

    @Test public void savedProviderCanRecheckAnotherKeyWithoutOverwritingTheExistingConnection()throws Exception{
        OnboardingPeer peer=standalone();peer.state.put("localOnly",false);activity.state.put("localOnly",false);
        peer.scan.getJSONArray("providers").getJSONObject(0).put("configured",true).put("live",false)
                .put("models",new JSONArray().put(json("id","cached","name","Saved model")));
        provider();tap(action("Use a different key"));
        setupKey().setText("abl_demo_second");debounce();
        assertEquals(1,peer.modelQueries);assertNotNull(action("Model · Second"));
        tap(action("Back to connections"));settleSetup();assertTrue(peer.savedKey.isEmpty());
        assertFalse(peer.requests.contains("action/test"));
    }

    private static final class ScheduleSink implements RepeatWork.Submit {
        final MainActivity a;
        final ArrayList<JSONObject> sent=new ArrayList<>();
        ScheduleSink(MainActivity activity){a=activity;}
        public void send(JSONObject body,java.util.function.Consumer<JSONObject> done){
            sent.add(body);
            try{
                if("schedule".equals(body.getString("action"))){
                    JSONObject schedule=new JSONObject(body.getJSONObject("schedule").toString()).put("id","repeat");
                    a.state.put("schedules",new JSONArray().put(schedule));
                }else{
                    JSONObject old=OfficeClient.item(a.state,"schedules",body.getString("id"));
                    old.put("paused",!old.getBoolean("paused"));
                }
                if(done!=null)done.accept(json("id","repeat"));
                a.redraw();
            }catch(Exception invalid){throw new AssertionError(invalid);}
        }
    }

    private ScheduleSink repeatable()throws Exception{
        installOffice();activity.deviceOffice=true;
        JSONObject original=activity.find("jobs","example");
        original.put("owner","owner").put("brief","Review the checkout and flag changes.").put("budget",12000);
        ScheduleSink sink=new ScheduleSink(activity);activity.repeats=new RepeatWork(activity,sink);
        activity.show("run/example");layout();
        return sink;
    }

    private static Button modalButton(AlertDialog dialog,String text){
        Button button=locate(dialog.getWindow().getDecorView(),Button.class,b->text.contentEquals(b.getText()));
        assertNotNull(text,button);return button;
    }

    private void chooseCadence(AlertDialog dialog,String from,String to){
        tap(modalButton(dialog,from));
        AlertDialog popup=ShadowAlertDialog.getLatestAlertDialog();
        ListView list=popup.getListView();
        for(int i=0;i<list.getCount();i++)if(to.contentEquals(list.getItemAtPosition(i).toString())){
            list.performItemClick(list.getAdapter().getView(i,null,list),i,list.getItemIdAtPosition(i));layout();return;
        }
        fail("Missing cadence");
    }

    @Test public void automaticRepeatsRequireExplicitApprovalAndKeepTheCompletedAssignmentScope()throws Exception{
        ScheduleSink sink=repeatable();draw("android-completed-work");
        tap(action("Keep doing this"));
        AlertDialog editor=ShadowAlertDialog.getLatestAlertDialog();
        chooseCadence(editor,"Every day","Every week");
        tap(modalButton(editor,"Save"));confirmSetup(false);
        assertTrue(sink.sent.isEmpty());
        tap(modalButton(editor,"Save"));confirmSetup(true);
        assertEquals(1,sink.sent.size());assertEquals("schedules",activity.route);
        JSONObject body=sink.sent.get(0),source=activity.find("jobs","example"),s=body.getJSONObject("schedule");
        assertEquals("schedule",body.getString("action"));assertTrue(body.getBoolean("approve"));
        assertEquals("example",s.getString("sourceJob"));assertEquals(source.getInt("revision"),s.getInt("sourceVersion"));
        assertEquals(604800,s.getInt("interval"));
        assertTrue(java.time.OffsetDateTime.parse(s.getString("at")).toInstant().isAfter(Instant.now()));
        for(String key:new String[]{"room","preset","model","budget","brief"})assertEquals(source.get(key),s.get(key));
        assertFalse(s.has("sourceGrant"));assertFalse(s.has("lastJob"));
        draw("android-schedules");
        tap(action("Pause"));assertEquals(2,sink.sent.size());assertFalse(sink.sent.get(1).has("approve"));
        tap(action("Resume"));confirmSetup(false);assertEquals(2,sink.sent.size());
        tap(action("Resume"));confirmSetup(true);assertTrue(sink.sent.get(2).getBoolean("approve"));
        tap(action("Original assignment"));noChoice("Keep doing this");tap(action("Manage repeats"));
        AlertDialog again=ShadowAlertDialog.getLatestAlertDialog();
        chooseCadence(again,"Every week","On a new room message");
        tap(modalButton(again,"Save"));confirmSetup(true);
        JSONObject edit=sink.sent.get(3).getJSONObject("schedule");
        assertEquals("repeat",edit.getString("id"));assertEquals("message",edit.getString("trigger"));
        assertEquals("",edit.getString("at"));assertEquals(0,edit.getInt("interval"));
        for(String key:new String[]{"sourceJob","sourceVersion","room","preset","model","budget"})assertEquals(s.get(key),edit.get(key));
    }

    @Test public void manualAndPausedRepeatsStayDormantAndStaleRevisionsAreRejected()throws Exception{
        ScheduleSink sink=repeatable();
        tap(action("Keep doing this"));AlertDialog editor=ShadowAlertDialog.getLatestAlertDialog();
        chooseCadence(editor,"Every day","Only when I ask");
        tap(modalButton(editor,"Save"));
        assertEquals(1,sink.sent.size());assertFalse(sink.sent.get(0).has("approve"));
        assertEquals("manual",sink.sent.get(0).getJSONObject("schedule").getString("trigger"));
        tap(action("Edit"));editor=ShadowAlertDialog.getLatestAlertDialog();
        chooseCadence(editor,"Only when I ask","When room context changes");
        android.widget.CheckBox pause=locate(editor.getWindow().getDecorView(),android.widget.CheckBox.class,
                check->"Save paused".contentEquals(check.getText()));
        assertNotNull(pause);pause.performClick();assertTrue(pause.isChecked());tap(modalButton(editor,"Save"));
        assertEquals(2,sink.sent.size());assertFalse(sink.sent.get(1).has("approve"));
        assertTrue(sink.sent.get(1).getJSONObject("schedule").getBoolean("paused"));
        tap(action("Edit"));editor=ShadowAlertDialog.getLatestAlertDialog();
        activity.find("jobs","example").put("revision",58);tap(modalButton(editor,"Save"));
        assertEquals(2,sink.sent.size());
    }

    @Test public void repeatAffordanceRequiresAnOwnerAndAnUncontestedOriginal()throws Exception{
        repeatable();
        JSONObject job=activity.find("jobs","example");
        assertTrue(RepeatWork.eligible(true,activity.state,job));
        assertFalse(RepeatWork.eligible(false,activity.state,job));
        for(String field:new String[]{"guestOnly","competing","transferID","transferTo","source","status","home"}){
            JSONObject altered=new JSONObject(job.toString());
            if("guestOnly".equals(field)||"competing".equals(field))altered.put(field,true);
            else altered.put(field,"source".equals(field)?"schedule/repeat":"elsewhere");
            assertFalse(field,RepeatWork.eligible(true,json("node","here"),altered));
        }
        activity.me.put("owner",false);activity.show("run/example");layout();noChoice("Keep doing this");
    }

    @Test public void bothLiquidVoicesAreSelectablePreviewableAndLocalOnly()throws Exception{
        OnboardingPeer peer=withMedia("lfm-omni");peer.liquid=true;
        JSONObject source=json("id","local","name","Agency","source","device","ready",true,"voices",peer.localVoices());
        peer.scan.put("voices",new JSONArray().put(source));
        assertTrue(activity.setup.offer());settleSetup();installOfflineVoice();
        tap(action("Browse voices"));settleSetup();
        chooseResult("Voices","Alto · Liquid");
        assertNotNull(action("Playback · Agency on this device"));
        tap(action("Preview voice"));settleSetup();
        assertEquals("local:agency-female",peer.previewRequest.getString("voice"));
        assertFalse(peer.previewRequest.getBoolean("preview"));
        choose("Voice · ","Baritone · Liquid");tap(action("Preview voice"));settleSetup();
        assertEquals("local:agency-male",peer.previewRequest.getString("voice"));
        tap(action("Save and open Agency"));settleSetup();
        assertTrue(activity.setup.hostPlayback());assertEquals("local:agency-male",peer.assigned);
        assertTrue(activity.state.optBoolean("localOnly"));assertFalse(peer.requests.contains("action/localOnly"));
        assertTrue(peer.voiceKey.isEmpty());
        assertTrue(Director.offlinePlayback(true,"local:agency-male",false));
        assertFalse(Director.offlinePlayback(true,"elevenlabs:remote",true));
        assertTrue(Director.offlinePlayback(false,"",true));
        activity.setup.open();settleSetup();tap(action("Browse voices"));settleSetup();
        assertNotNull(action("Voice · Baritone · Liquid"));
        draw("android-liquid-voice");
        choose("Playback · ","Android offline");installOfflineVoice();
        tap(action("Save and open Agency"));settleSetup();assertFalse(activity.setup.hostPlayback());
        assertEquals("native-local",activity.setup.localVoice());
    }

    @Test public void localProviderRefreshFindsOfficeVoicesEvenWithoutAnInitialInventory()throws Exception{
        OnboardingPeer peer=withMedia("lfm-omni");peer.liquid=true;
        activity.setup.open();settleSetup();tap(action("Browse voices"));settleSetup();
        choose("Playback · ","Agency on this device");settleSetup();
        assertNotNull(action("Voice · Alto · Liquid"));assertEquals(1,peer.localReads);
        assertTrue(peer.state.getBoolean("localOnly"));
    }

    @Test public void downloadCanBePausedAndResumedWithoutSwitchingModels()throws Exception{
        OnboardingPeer peer=standalone();assertTrue(activity.setup.offer());settleSetup();
        tap(action("Download & start"));settleSetup();
        tap(action("Pause download"));settleSetup();
        assertEquals(1,peer.stops);assertTrue(activity.setup.active());
        shadowOf(Looper.getMainLooper()).idleFor(2800,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals(0,peer.reads);
        tap(action("Resume download"));settleSetup();
        assertEquals(2,peer.installs);assertEquals("small",peer.installID);
    }

    @Test public void httpsInvitationsRequireReviewAndClaimOnlyTheNamedHostWithoutLanPermission()throws Exception{
        OnboardingPeer peer=standalone();OfficeClient current=activity.client;
        String ticket=java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(new byte[32]);
        String valid="https://office.example.com/#pair="+ticket;
        assertEquals("office.example.com",OfficeLinks.hostedHost(valid));
        for(String invalid:new String[]{valid.replace("https","http"),valid.replace("office.example.com","user@host.invalid"),
                valid.replace("office.example.com","127.0.0.1"),valid+"!",valid.replace("/#","/unsafe/#"),
                valid.replace("/#","/?secret=1#"),valid.replace("office.example.com","foo.local")})
            assertTrue(OfficeLinks.hostedHost(invalid).isEmpty());
        for(boolean accept:new boolean[]{false,true}){
            activity.links.paste();layout();AlertDialog form=ShadowAlertDialog.getLatestAlertDialog();
            EditText entry=locate(form.getWindow().getDecorView(),EditText.class,e->"Paste device link".contentEquals(e.getHint()));
            entry.setText(valid);tap(modalButton(form,"Check link"));
            assertEquals(0,entry.length());assertNull(shadowOf(activity).getNextStartedActivity());confirmSetup(accept);
            settleSetup();assertEquals(accept?1:0,peer.claims);
            if(accept)assertEquals("https://office.example.com",peer.destination);
            assertNull(shadowOf(activity).getNextStartedActivity());
            assertNull(shadowOf(activity).getLastRequestedPermission());
            assertSame(current,activity.client);
        }
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains(ticket));
    }

    @Test public void publicOfficeTransportRejectsPinsAndEveryPrivateAddressFamily()throws Exception{
        String token=java.util.UUID.randomUUID().toString();
        String pin=String.join("",java.util.Collections.nCopies(64,"f"));
        assertThrows(IOException.class,()->new OfficeClient("https://office.example.com",token,pin,true));
        assertThrows(IOException.class,()->new OfficeClient("http://127.0.0.1",token,"",true));
        assertThrows(IOException.class,()->new OfficeClient("https://office.example.com:8000",token,"",true));
        for(String ip:new String[]{"0.0.0.0","127.0.0.1","10.1.2.3","100.81.1.1","172.16.1.2","192.168.2.1",
                "169.254.3.4","::1","fc00::1","fe80::1","ff02::1"})
            assertFalse(ip,OfficeClient.publicAddress(java.net.InetAddress.getByName(ip)));
        assertTrue(OfficeClient.publicAddress(java.net.InetAddress.getByName("1.1.1.1")));
    }

    @Test public void connectingAnotherDeviceFromAHostedOfficeDoesNotRequestLanOrAutomaticallyShare()throws Exception{
        OnboardingPeer peer=standalone();activity.deviceOffice=false;
        activity.client=new OfficeClient("https://office.example.com",java.util.UUID.randomUUID().toString(),"",true);
        activity.links.invite();assertEquals(0,peer.invites);confirmSetup(false);settleSetup();assertEquals(0,peer.invites);
        activity.links.invite();confirmSetup(true);settleSetup();
        assertEquals(1,peer.invites);
        AlertDialog share=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull(modalButton(share,"Share one-use link"));
        assertNull(shadowOf(activity).getNextStartedActivity());
        assertNull(shadowOf(activity).getLastRequestedPermission());
        share.dismiss();
    }

    /** The desk rehearsal accepts local sandbox sends only. No real provider implementation is available here. */
    private static final class ContactPeer extends SetupPeer {
        final JSONObject desk=json("live",false,"localOnly",true,"rate",5,"voiceCapture",false,"publicOrigin","",
                "identities",new JSONArray(),"messages",new JSONArray(),"grants",new JSONArray(),"audit",new JSONArray(),
                "providers",new JSONArray().put(json("id","resend","configured",false))
                        .put(json("id","twilioSid","configured",false)).put(json("id","twilio","configured",false))
                        .put(json("id","resendWebhook","configured",false)).put(json("id","inbound","configured",false)));
        final java.util.Set<String> receipts=new java.util.HashSet<>();
        final ArrayList<JSONObject> commands=new ArrayList<>();
        boolean changeOnRead,loseReceipt;
        int reads;
        ContactPeer(JSONObject state)throws Exception{super(state);}
        JSONObject sender(String id){return OfficeClient.item(desk,"identities",id);}
        JSONObject grant(String id){return OfficeClient.item(desk,"grants",id);}
        JSONObject message(String id){return OfficeClient.item(desk,"messages",id);}
        int count(String action){
            int value=0;for(JSONObject row:commands)if(action.equals(row.optString("action")))value++;return value;
        }
        JSONObject last(){return commands.get(commands.size()-1);}
        @Override JSONObject call(OfficeClient client,String path,JSONObject body)throws Exception{
            if(!"contact/state".equals(path))return super.call(client,path,body);
            assertNull(body);reads++;
            if(changeOnRead){desk.getJSONArray("messages").getJSONObject(0).put("text","Changed after review");changeOnRead=false;}
            desk.put("localOnly",state.getBoolean("localOnly"));
            return new JSONObject(desk.toString());
        }
        @Override JSONObject contact(OfficeClient client,JSONObject body,String requestID)throws Exception{
            assertFalse(requestID.isEmpty());assertTrue(receipts.add(requestID));
            assertNotNull(UUID.fromString(requestID));
            JSONObject record=new JSONObject(body.toString());record.remove("key");commands.add(record);
            String action=body.getString("action"),id=body.optString("id","fixture-"+commands.size());
            boolean sandbox=!desk.getBoolean("live");
            switch(action){
                case "identity":{
                    assertTrue(OfficeClient.item(state,"rooms",body.getString("room")).getJSONArray("members").toString().contains(body.getString("actor")));
                    desk.getJSONArray("identities").put(json("id",id,"name",body.getString("name"),"actor",body.getString("actor"),
                            "room",body.getString("room"),"shared",body.getBoolean("shared"),"channel",body.getString("channel"),
                            "address",body.getString("address")));break;
                }
                case "grant":{
                    assertNotNull(sender(body.getString("identity")));
                    desk.getJSONArray("grants").put(json("id",id,"identity",body.getString("identity"),"actor",body.getString("actor"),
                            "remaining",body.getBoolean("durable")?-1:1,"revoked",false,"sandbox",sandbox,"recipient",body.getString("recipient")));break;
                }
                case "revoke":grant(id).put("revoked",true);break;
                case "draft":case "simulate":{
                    boolean incoming="simulate".equals(action);
                    JSONObject grant=incoming?null:grant(body.getString("grant"));
                    JSONObject source=sender(incoming?body.getString("identity"):grant.getString("identity"));
                    if(incoming)assertTrue(sandbox);else assertTrue(ContactDesk.available(grant,!sandbox,null));
                    desk.getJSONArray("messages").put(json("id",id,"identity",source.getString("id"),"room",source.getString("room"),
                            "actor",incoming?source.getString("actor"):grant.getString("actor"),"channel",source.getString("channel"),
                            "from",incoming?body.getString("from"):source.getString("address"),
                            "to",incoming?source.getString("address"):grant.getString("recipient"),
                            "direction",incoming?"inbound":"outbound","subject",body.getString("subject"),"text",body.getString("text"),
                            "replyTo",body.optString("replyTo"),"grant",body.optString("grant"),"status",incoming?"received":"pending",
                            "sandbox",sandbox,"created","2027-01-01T12:03:00Z"));break;
                }
                case "decide":{
                    assertEquals("pending",message(id).getString("status"));
                    message(id).put("status",body.getBoolean("approve")?"approved":"denied");break;
                }
                case "send":{
                    assertTrue("Live sends are forbidden in this test",sandbox);
                    assertTrue(body.getBoolean("confirm"));assertTrue(ContactDesk.canDeliver(desk,message(id)));
                    message(id).put("status",loseReceipt?"uncertain":"sandbox");
                    JSONObject grant=grant(message(id).getString("grant"));
                    if(grant.getInt("remaining")==1)grant.put("remaining",0);
                    if(loseReceipt)throw new IOException("Lost fixture receipt");
                    break;
                }
                case "resolve":{
                    assertTrue(body.getBoolean("confirm"));assertEquals("uncertain",message(id).getString("status"));
                    message(id).put("status",body.getBoolean("approve")?"accepted":"failed").put("providerId",body.getString("text"));break;
                }
                case "configure":{
                    assertFalse(body.getBoolean("live")&&state.getBoolean("localOnly"));
                    for(String key:new String[]{"live","voiceCapture","rate","publicOrigin"})desk.put(key,body.get(key));
                    break;
                }
                case "key":{
                    boolean remove=body.getString("key").isEmpty();if(remove)assertTrue(body.getBoolean("confirm"));
                    OfficeClient.item(desk,"providers",body.getString("provider")).put("configured",!remove);break;
                }
                default:throw new AssertionError("Unknown contact action");
            }
            desk.getJSONArray("audit").put(json("id",id,"kind",action,"text","Fixture activity","at","2027-01-01T12:00:00Z"));
            return json("id",id);
        }
    }

    private ContactPeer desk(boolean onboarding)throws Exception{
        installOffice();activity.deviceOffice=true;
        activity.state.put("agents",new JSONArray().put(json("id","director.lead","name","Ada","role","Director"))
                .put(json("id","scout.lead","name","Bryn","role","Scout")));
        activity.find("rooms","desk").put("members",new JSONArray().put("director.lead").put("scout.lead"));
        ContactPeer peer=new ContactPeer(activity.state);
        activity.setup=new FirstRun(activity,peer);
        if(onboarding){assertTrue(activity.setup.offer());settleSetup();}
        else{activity.show("setup");layout();}
        assertEquals(0,peer.reads);tap(action("Contact desk"));settleSetup();
        assertEquals(1,peer.reads);assertTrue(activity.setup.inContacts());
        assertTrue((activity.getWindow().getAttributes().flags&android.view.WindowManager.LayoutParams.FLAG_SECURE)!=0);
        return peer;
    }
    private AlertDialog topForm(){
        AlertDialog form=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull(form);assertTrue(form.isShowing());return form;
    }
    private EditText modalField(AlertDialog form,String name){
        EditText field=locate(form.getWindow().getDecorView(),EditText.class,e->name.contentEquals(e.getHint()));
        assertNotNull(name,field);return field;
    }
    private void sendForm(AlertDialog form,String label)throws Exception{
        tap(modalButton(form,label));settleSetup();
    }
    private void assignEmail()throws Exception{
        tap(action("Add a sender"));AlertDialog form=topForm();
        modalField(form,"Email address").setText("desk@example.net");
        sendForm(form,"Assign sender");
    }
    private void recipient(boolean ongoing)throws Exception{
        tap(action("Authorize recipient"));AlertDialog form=topForm();
        modalField(form,"Recipient").setText("sample@example.net");
        if(ongoing)locate(form.getWindow().getDecorView(),android.widget.CheckBox.class,c->true).setChecked(true);
        tap(modalButton(form,"Review permission"));confirmSetup(true);settleSetup();
    }
    private void draftEmail()throws Exception{
        tap(action("Inbox"));tap(action("Compose"));AlertDialog form=topForm();
        modalField(form,"Subject").setText("Sandbox rehearsal");modalField(form,"Message").setText("A private draft.");
        sendForm(form,"Save draft");
    }
    private void approveEmail()throws Exception{
        tap(action("Approve draft"));confirmSetup(true);settleSetup();
    }

    @Test public void contactDeskSeparatesSandboxDraftApprovalSendAndRevocation()throws Exception{
        ContactPeer peer=desk(false);draw("android-contact-desk");
        assertTrue(peer.commands.isEmpty());assignEmail();
        assertEquals("identity",peer.last().getString("action"));
        assertEquals("desk",peer.last().getString("room"));assertEquals("director.lead",peer.last().getString("actor"));
        recipient(true);assertTrue(peer.last().getBoolean("durable"));draw("android-contact-access");
        draftEmail();assertEquals("draft",peer.last().getString("action"));assertEquals(0,peer.count("send"));
        draw("android-contact-draft");tap(action("Approve draft"));confirmSetup(false);
        assertEquals(0,peer.count("decide"));approveEmail();assertEquals(1,peer.count("decide"));
        assertEquals(0,peer.count("send"));draw("android-contact-approved");
        tap(action("Review sandbox send"));settleSetup();confirmSetup(false);assertEquals(0,peer.count("send"));
        tap(action("Review sandbox send"));settleSetup();confirmSetup(true);settleSetup();
        assertEquals(1,peer.count("send"));assertTrue(peer.last().getBoolean("confirm"));noChoice("Review sandbox send");
        tap(action("Senders"));tap(action("Revoke"));confirmSetup(true);settleSetup();
        assertEquals(1,peer.count("revoke"));assertTrue(peer.desk.getJSONArray("grants").getJSONObject(0).getBoolean("revoked"));
        tap(action("Activity"));assertNotNull(require(TextView.class,t->"Private activity".contentEquals(t.getText())));
        tap(action("Close"));assertEquals("setup",activity.route);
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains("example.net"));
    }

    @Test public void contactDeskIncomingNeedsAnExactSameModeGrantAndAnExplicitReply()throws Exception{
        ContactPeer peer=desk(true);assignEmail();
        tap(action("Test incoming message"));AlertDialog form=topForm();
        modalField(form,"Incoming text").setText("Incoming text stays in the inbox.");sendForm(form,"Record incoming");
        String incoming=peer.desk.getJSONArray("messages").getJSONObject(0).getString("id");
        assertEquals(0,peer.count("draft"));assertEquals(0,peer.count("grant"));
        assertNotNull(require(TextView.class,t->t.getText().toString().startsWith("Incoming messages are untrusted")));
        tap(action("Draft a reply"));form=topForm();assertFalse(modalField(form,"Recipient").isEnabled());
        assertEquals("sample@example.net",modalField(form,"Recipient").getText().toString());
        tap(modalButton(form,"Review permission"));confirmSetup(true);settleSetup();
        assertFalse(peer.last().getBoolean("durable"));form=topForm();
        assertTrue(modalField(form,"Message").getText().toString().isEmpty());
        modalField(form,"Message").setText("Manual reply.");sendForm(form,"Save draft");
        assertEquals(incoming,peer.last().getString("replyTo"));assertEquals(0,peer.count("send"));
        tap(action("Decline"));settleSetup();assertFalse(peer.last().getBoolean("approve"));noChoice("Review sandbox send");
        tap(action("Close"));settleSetup();assertNotNull(action("Contact desk"));
        assertFalse(peer.requests.contains("action/run"));assertFalse(peer.requests.contains("action/localOnly"));
    }

    @Test public void contactDeskAccountConsentAndCredentialsAreSeparateFromDelivery()throws Exception{
        ContactPeer peer=desk(false);tap(action("Accounts"));draw("android-contact-accounts");
        tap(action("Email · Resend"));AlertDialog form=topForm();
        assertNotNull(modalButton(form,"Create a Resend account  ↗"));
        EditText secret=modalField(form,"Resend API key");secret.setText("fixture-resend");
        assertTrue(peer.commands.isEmpty());assertFalse(secret.isSaveEnabled());
        assertTrue((form.getWindow().getAttributes().flags&android.view.WindowManager.LayoutParams.FLAG_SECURE)!=0);
        sendForm(form,"Save credentials");assertEquals(0,secret.length());assertEquals("resend",peer.last().getString("provider"));
        tap(action("Texts & calls · Twilio"));form=topForm();
        assertNotNull(modalButton(form,"Create a Twilio account  ↗"));
        modalField(form,"Twilio account SID").setText("AC"+String.join("",java.util.Collections.nCopies(32,"a")));
        modalField(form,"Twilio auth token").setText("fixture-twilio");sendForm(form,"Save credentials");
        assertEquals(3,peer.count("key"));assertEquals("twilio",peer.last().getString("provider"));
        assertNull(shadowOf(activity).getNextStartedActivity());
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains("fixture-"));
        tap(action("Set up live delivery"));form=topForm();
        EditText endpoint=modalField(form,"HTTPS address for incoming messages (optional)");
        endpoint.setText("https://user@office.example.com/path");
        tap(modalButton(form,"Review live delivery"));assertNotNull(endpoint.getError());
        endpoint.setText("https://office.example.com");
        tap(modalButton(form,"Review live delivery"));confirmSetup(false);assertEquals(0,peer.count("configure"));
        tap(modalButton(form,"Review live delivery"));confirmSetup(true);confirmSetup(true);settleSetup();
        assertEquals(1,peer.count("configure"));assertTrue(peer.desk.getBoolean("live"));assertFalse(peer.state.getBoolean("localOnly"));
        assertEquals(0,peer.count("send"));tap(action("Switch to sandbox"));confirmSetup(true);settleSetup();
        assertFalse(peer.desk.getBoolean("live"));assertEquals(0,peer.count("send"));
    }

    @Test public void contactDeskRejectsStaleDraftAndNeverRetriesAnUncertainDelivery()throws Exception{
        ContactPeer peer=desk(false);assignEmail();recipient(false);draftEmail();approveEmail();
        peer.changeOnRead=true;
        tap(action("Review sandbox send"));settleSetup();
        assertEquals(0,peer.count("send"));assertNotNull(require(TextView.class,t->t.getText().toString().startsWith("Delivery conditions changed")));
        peer.loseReceipt=true;tap(action("Review sandbox send"));settleSetup();confirmSetup(true);settleSetup();
        assertEquals(1,peer.count("send"));noChoice("Review sandbox send");tap(action("Refresh"));settleSetup();
        assertEquals(1,peer.count("send"));tap(action("Record verified outcome"));AlertDialog form=topForm();
        modalField(form,"Provider receipt ID").setText("synthetic-record-1");
        tap(modalButton(form,"Provider accepted"));confirmSetup(true);settleSetup();
        assertEquals(1,peer.count("send"));assertEquals(1,peer.count("resolve"));assertTrue(peer.last().getBoolean("confirm"));
    }

    @Test public void contactDeskBindsSmsAndPhoneToDifferentIdentitiesAndHonorsRoomMembership()throws Exception{
        ContactPeer peer=desk(false);
        for(String label:new String[]{"Text message","Phone call"}){
            tap(action("Add a sender"));AlertDialog form=topForm();chooseCadence(form,"Channel · Email",label);
            chooseCadence(form,"Specialist · Ada","Scout · Bryn");
            modalField(form,"Phone number with country code").setText("+12025550112");
            sendForm(form,"Assign sender");
            assertEquals("scout.lead",peer.last().getString("actor"));
            assertEquals("Text message".equals(label)?"sms":"call",peer.last().getString("channel"));
        }
        assertEquals(2,peer.count("identity"));assertEquals(0,peer.count("send"));assertEquals(0,peer.count("key"));
        tap(action("Close"));activity.me.put("owner",false);activity.show("setup");layout();
        noChoice("Contact desk");int count=peer.reads;activity.setup.openContacts();settleSetup();assertEquals(count,peer.reads);
    }

    @Test public void contactDeskCannotSwitchSandboxApprovalToLiveOrFollowChangedRecipients()throws Exception{
        ContactPeer peer=desk(false);assignEmail();recipient(false);draftEmail();approveEmail();
        JSONObject m=peer.desk.getJSONArray("messages").getJSONObject(0);
        assertTrue(ContactDesk.canDeliver(peer.desk,m));peer.desk.put("live",true);
        assertFalse(ContactDesk.canDeliver(peer.desk,m));peer.desk.put("live",false);
        peer.desk.getJSONArray("grants").getJSONObject(0).put("recipient","other@example.net");
        assertFalse(ContactDesk.canDeliver(peer.desk,m));
        tap(action("Review sandbox send"));settleSetup();assertEquals(0,peer.count("send"));
        noChoice("Review sandbox send");
    }

    private OnboardingPeer withoutDeviceSpeech()throws Exception{
        OnboardingPeer peer=standalone();peer.hasEngine=false;peer.hasInstaller=true;peer.liquid=true;peer.browser=true;
        JSONObject pack=peer.scan.getJSONObject("starter");
        pack.put("name","Qwen3.5 0.8B").put("bytes",737504352);
        pack.getJSONArray("choices").put(json("id","lfm-omni","state","available","name","Liquid LFM3 Omni 2B","bytes",1391216800));
        return peer;
    }
    @Test public void noAndroidVoiceOffersAnOptionalSizedLiquidAlternativeAndSetsAltoAfterInstall()throws Exception{
        OnboardingPeer peer=withoutDeviceSpeech();assertTrue(activity.setup.offer());settleSetup();
        assertEquals(0,peer.installs);assertNotNull(action("Download & start"));assertNotNull(action("Install Android voices"));
        assertNull(locate(activity.frame,TextView.class,t->t.getText().toString().contains("Checking device voices")));
        draw("android-voice-alternative");
        tap(action("Download Liquid for voice · 1.4 GB"));settleSetup();assertEquals("lfm-omni",peer.installID);
        shadowOf(Looper.getMainLooper()).idleFor(1300,TimeUnit.MILLISECONDS);settleSetup();
        assertEquals("office",activity.route);assertTrue(SetupChoices.omni(activity));assertTrue(activity.setup.hostPlayback());
        assertEquals("local:agency-female",peer.assigned);assertNull(shadowOf(activity).getLastRequestedPermission());
    }
    @Test public void noAndroidInstallerShowsTheTextRouteAndAStalledVoiceProbeTimesOut()throws Exception{
        OnboardingPeer peer=withoutDeviceSpeech();peer.hasEngine=true;peer.hasInstaller=false;
        assertTrue(activity.setup.offer());settleSetup();
        shadowOf(Looper.getMainLooper()).idleFor(3,TimeUnit.SECONDS);settleSetup();
        assertNull(locate(activity.frame,TextView.class,t->t.getText().toString().contains("Checking device voices")));
        assertNotNull(action("Download Liquid for voice · 1.4 GB"));noChoice("Install Android voices");
        assertNotNull(action("Download & start"));assertEquals(0,peer.installs);
        peer.scan.getJSONObject("starter").getJSONArray("choices").getJSONObject(2).put("state","unavailable");
        peer.hasEngine=false;tap(action("Scan again"));settleSetup();
        noChoice("Download Liquid");assertNotNull(action("Download & start"));assertEquals(0,peer.installs);
    }
    @Test public void systemVoiceInstallRequiresItsOwnDeliberateAction()throws Exception{
        OnboardingPeer peer=withoutDeviceSpeech();assertTrue(activity.setup.offer());settleSetup();
        assertNull(shadowOf(activity).getNextStartedActivity());
        tap(action("Install Android voices"));
        assertEquals(android.speech.tts.TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA,shadowOf(activity).getNextStartedActivity().getAction());
        assertEquals(0,peer.installs);assertNull(shadowOf(activity).getLastRequestedPermission());
    }
    @Test @Config(sdk=37,qualifiers="w375dp-h792dp-port-notnight-mdpi")
    public void soloCompletedAnswerAndNaturalActionsComeBeforeTheHiddenSingleDotTrace()throws Exception{
        installOffice();activity.deviceOffice=true;
        JSONObject team=activity.find("presets","checkout");
        team.put("kind","solo").put("roles",new JSONArray().put(json("id","director","name","Director","x",.5,"y",.5,
                "partners",new JSONArray().put(json("id","director.lead","name","Lead","role","Director"))))).put("edges",new JSONArray());
        JSONObject job=activity.find("jobs","example");
        String result="Join us for a warm sunset picnic by the lake.";
        job.put("owner","owner").put("title","Write a warm ten word invitation to our sunset picnic")
                .put("preset","director").put("result",result).put("brief","Write a short invitation.");
        JSONArray events=activity.state.getJSONArray("events");
        events.getJSONObject(events.length()-1).put("text",result);
        activity.show("run/example");layout();
        TextView answer=require(TextView.class,t->"solo-answer".equals(t.getTag()));
        assertEquals(result,answer.getText().toString());
        assertTrue(answer.getGlobalVisibleRect(new android.graphics.Rect()));
        assertTrue(action("Ask a follow-up").getGlobalVisibleRect(new android.graphics.Rect()));
        assertTrue(action("Keep doing this").getGlobalVisibleRect(new android.graphics.Rect()));
        assertNull(locate(activity.frame,TeamTrace.class,t->true));draw("android-solo-answer");
        tap(action("Copy"));
        assertEquals(result,activity.getSystemService(android.content.ClipboardManager.class).getPrimaryClip().getItemAt(0).getText().toString());
        tap(action("Share"));
        android.content.Intent chooser=shadowOf(activity).getNextStartedActivity();
        assertEquals(android.content.Intent.ACTION_CHOOSER,chooser.getAction());
        android.content.Intent content=chooser.getParcelableExtra(android.content.Intent.EXTRA_INTENT,android.content.Intent.class);
        assertEquals(result,content.getStringExtra(android.content.Intent.EXTRA_TEXT));assertNull(content.getPackage());
        tap(action("How it happened"));assertNotNull(require(TeamTrace.class,t->true));
        assertNotNull(action("Time"));assertNotNull(action("Team"));assertEquals(result,events.getJSONObject(events.length()-1).getString("text"));
        tap(action("Hide details"));job.put("status","running").put("progress",42).put("result","");
        events.getJSONObject(events.length()-1).put("kind","working").put("text","Reviewing the invitation.");
        activity.redraw();layout();noChoice("Keep doing this");
        assertNull(locate(activity.frame,TeamTrace.class,t->true));
        assertEquals(42,require(android.widget.ProgressBar.class,p->"solo-progress".equals(p.getTag())).getProgress());
        draw("android-solo-progress");
        team.getJSONArray("roles").getJSONObject(0).getJSONArray("partners").put(json("id","second"));
        assertFalse(Work.solo(team));
    }

    private static final class FixtureMicrophone implements LocalUtterance.Source {
        int remaining,frames;
        boolean closed;
        FixtureMicrophone(int count){remaining=count;}
        public int read(short[] frame){
            frames++;boolean loud=remaining-->0;
            for(int i=0;i<frame.length;i++)frame[i]=loud?(short)(i%2==0?1000:-1000):0;
            return frame.length;
        }
        public void close(){closed=true;}
    }

    @Test public void pcmCaptureCapsDurationStopsAfterAPauseAndNeverSendsSilenceOrCancellation()throws Exception{
        FixtureMicrophone speech=new FixtureMicrophone(8);
        byte[] result=new LocalUtterance().read(speech,level->assertTrue(level>=0&&level<=1));
        assertTrue(speech.closed);assertEquals((8+60)*640,result.length);
        assertEquals(0xe8,result[0]&255);assertEquals(3,result[1]&255);
        FixtureMicrophone continuous=new FixtureMicrophone(5000);
        assertEquals(960000,new LocalUtterance().read(continuous,level->{}).length);assertTrue(continuous.closed);
        FixtureMicrophone quiet=new FixtureMicrophone(0);
        assertEquals(0,new LocalUtterance().read(quiet,level->{}).length);assertEquals(350,quiet.frames);assertTrue(quiet.closed);
        LocalUtterance cancelled=new LocalUtterance();FixtureMicrophone stopped=new FixtureMicrophone(400);
        assertEquals(0,cancelled.read(stopped,level->cancelled.cancel()).length);assertTrue(stopped.closed);
        OfficeClient remote=new OfficeClient("https://office.example.com",UUID.randomUUID().toString(),"");
        assertThrows(IOException.class,()->remote.localTranscript(result,new OfficeClient.Stream()));
    }

    @Test public void pcmFallbackRunsOnlyAfterPermissionOnEmbeddedOmniAndPreservesTypedWords()throws Exception{
        OnboardingPeer peer=withMedia("lfm-omni");peer.liquid=true;peer.hasEngine=false;
        activity.voice.open("desk","","My existing words");settleSetup();
        AlertDialog dialog=topForm();
        Button mic=locate(dialog.getWindow().getDecorView(),Button.class,b->"Listen on this device".equals(String.valueOf(b.getContentDescription())));
        assertNotNull(mic);assertEquals(0,peer.recordings);assertNull(shadowOf(activity).getLastRequestedPermission());
        tap(mic);assertNotNull(shadowOf(activity).getLastRequestedPermission());assertEquals(0,peer.recordings);
        shadowOf(activity.getApplication()).grantPermissions(android.Manifest.permission.RECORD_AUDIO);
        activity.voice.permission(true);
        for(int i=0;i<100&&peer.transcribed.getCount()>0;i++){
            shadowOf(Looper.getMainLooper()).idle();peer.transcribed.await(10,TimeUnit.MILLISECONDS);
        }
        assertTrue(peer.transcribed.await(1,TimeUnit.SECONDS));settleSetup();layout();
        assertEquals(1,peer.recordings);assertEquals(1,peer.transcriptions);assertTrue(peer.recording.closed);
        assertEquals("My existing words local note",modalField(dialog,"Talk or type").getText().toString());
        assertNull(locate(dialog.getWindow().getDecorView(),TextView.class,t->t.getText().toString().contains("No offline microphone service")));
        assertTrue(activity.state.getBoolean("localOnly"));assertFalse(peer.requests.contains("action/localOnly"));
        activity.voice.close();
    }

    @Test public void pcmFallbackIsNeverExposedOnAPairedOfficeOrTextOnlyModel()throws Exception{
        OnboardingPeer peer=withMedia("qwen-light");peer.liquid=true;peer.hasEngine=false;
        activity.voice.open("desk","","");settleSetup();
        AlertDialog dialog=topForm();assertNotNull(modalButton(dialog,"Set up offline voice"));
        tap(locate(dialog.getWindow().getDecorView(),Button.class,b->"Listen on this device".equals(String.valueOf(b.getContentDescription()))));
        assertEquals(0,peer.recordings);assertNull(shadowOf(activity).getLastRequestedPermission());
        activity.voice.close();activity.find("profiles","starter").put("model","lfm-omni");activity.deviceOffice=false;
        activity.voice.open("desk","","");settleSetup();dialog=topForm();
        tap(locate(dialog.getWindow().getDecorView(),Button.class,b->"Listen on this device".equals(String.valueOf(b.getContentDescription()))));
        assertEquals(0,peer.recordings);assertNull(shadowOf(activity).getLastRequestedPermission());activity.voice.close();
    }

    @Test public void pcmHomeButtonUsesTheLocalTurnAndRequestsAltoForTheReply()throws Exception{
        OnboardingPeer peer=withMedia("lfm-omni");peer.liquid=true;peer.hasEngine=false;
        activity.brief="";activity.show("office");layout();
        tap(require(Button.class,b->b.getBackground() instanceof VoiceKey));settleSetup();
        assertNotNull(shadowOf(activity).getLastRequestedPermission());assertEquals(0,peer.recordings);
        shadowOf(activity.getApplication()).grantPermissions(android.Manifest.permission.RECORD_AUDIO);
        activity.voice.permission(true);
        for(int i=0;i<120&&peer.previewRequest==null;i++){
            drain();java.util.concurrent.TimeUnit.MILLISECONDS.sleep(5);
        }
        settleSetup();assertEquals(1,peer.recordings);assertEquals(1,peer.transcriptions);
        assertNotNull(peer.turnRequest);assertEquals("local note",peer.turnRequest.getString("text"));
        assertTrue(peer.turnRequest.getBoolean("localOnly"));assertEquals("starter",peer.turnRequest.getString("fast"));
        assertNotNull(peer.previewRequest);assertEquals("local:agency-female",peer.previewRequest.getString("voice"));
        assertEquals("An offline response.",peer.previewRequest.getString("text"));
        assertTrue(activity.state.getBoolean("localOnly"));assertFalse(peer.requests.contains("action/localOnly"));
        activity.voice.close();
    }

    private SetupPeer prepareSetup()throws Exception{
        installOffice();
        SetupPeer peer=new SetupPeer(activity.state);
        activity.setup=new FirstRun(activity,peer);
        return peer;
    }
    private void settleSetup()throws Exception{
        for(int i=0;i<4;i++)drain();
        layout();
    }
    private void confirmSetup(boolean positive){
        AlertDialog modal=ShadowAlertDialog.getLatestAlertDialog();
        assertNotNull(modal);assertTrue(modal.isShowing());
        tap(modal.getButton(positive?AlertDialog.BUTTON_POSITIVE:AlertDialog.BUTTON_NEGATIVE));
    }

    @Test public void setupIsPerOfficeAndReturnsToTheOriginalBrief()throws Exception{
        SetupPeer peer=prepareSetup();
        activity.brief="Keep this brief.";
        activity.deviceOffice=true;
        String key=activity.setup.preferenceKey();
        assertNotEquals(key,FirstRun.preferenceKey("https://another.example","owner"));
        assertTrue(activity.setup.offer());settleSetup();
        assertEquals(Arrays.asList("setup","setup/scan"),peer.requests);
        assertNotNull(action("Continue with ChatGPT"));
        assertNotNull(action("Advanced"));
        assertNull(activity.tabs);
        draw("phone-first-run");
        tap(action("Set up later"));
        assertEquals("office",activity.route);
        assertEquals("Keep this brief.",activity.brief);
        assertFalse(activity.setup.offer());
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getBoolean(key,true));
        activity.show("setup");layout();tap(action("Set up Agency"));settleSetup();
        assertNotNull(action("Continue with ChatGPT"));
        tap(action("Set up later"));
        assertEquals("setup",activity.route);
        activity.me=json("id","other-owner","owner",true);
        activity.deviceOffice=false;peer.configured=true;assertTrue(activity.setup.offer());settleSetup();
        assertEquals("setup",activity.route);
        assertFalse(activity.setup.active());
        activity.me=json("id","limited","owner",false);
        assertFalse(activity.setup.offer());
        int before=peer.requests.size();
        activity.setup.open();layout();
        assertNotNull(action("Save and open Agency"));
        assertNull(locate(activity.frame,Button.class,b->b.getText().toString().contains("ChatGPT")));
        assertEquals(before,peer.requests.size());
        tap(action("Save and open Agency"));
        assertEquals(before,peer.requests.size());
    }

    @Test public void campaignTeamLinkSurvivesFirstRunSetup()throws Exception{
        controller.pause().stop().destroy();
        android.content.Intent incoming=new android.content.Intent(android.content.Intent.ACTION_VIEW,
                android.net.Uri.parse("agency://team/launch"));
        controller=Robolectric.buildActivity(MainActivity.class,incoming);
        activity=controller.get();
        activity.feedback=new StudioFeedback(activity,output);
        controller.setup();
        drain();
        OnboardingPeer peer=standalone();
        activity.applyIncomingLink(false);
        assertEquals("launch",activity.team);
        assertTrue(activity.setup.offer());settleSetup();
        tap(action("Set up later"));settleSetup();
        assertEquals("launch",activity.team);
        assertEquals("office",activity.route);
        assertFalse(activity.setup.active());
        assertTrue(activity.getPreferences(Context.MODE_PRIVATE).getString("agency.pending.team","").isEmpty());
        assertNotNull(require(Button.class,b->b.getContentDescription()!=null&&
                b.getContentDescription().toString().startsWith("Launch agency.")));
        assertEquals(0,peer.installs);
    }

    @Test public void campaignTeamLinkIsKeptUntilTheOfficeCanApplyIt()throws Exception{
        assertEquals("launch",MainActivity.teamId(android.net.Uri.parse("agency://team/launch")));
        assertEquals("launch",MainActivity.teamId(android.net.Uri.parse("agency://team/launch?x=1")));
        assertEquals("",MainActivity.teamId(android.net.Uri.parse("https://etellis.github.io/Agency-2027/desk/?team=launch")));
        controller.pause().stop().destroy();
        android.content.Intent incoming=new android.content.Intent(android.content.Intent.ACTION_VIEW,
                android.net.Uri.parse("agency://team/launch"));
        controller=Robolectric.buildActivity(MainActivity.class,incoming);
        activity=controller.get();
        activity.feedback=new StudioFeedback(activity,output);
        controller.setup();
        drain();
        assertEquals("launch",activity.getPreferences(Context.MODE_PRIVATE).getString("agency.pending.team",""));
        OnboardingPeer peer=standalone();
        activity.applyIncomingLink(false);
        assertTrue(activity.setup.offer());settleSetup();
        assertEquals("launch",activity.team);
        tap(action("Set up later"));settleSetup();
        assertEquals("launch",activity.team);
        activity.onNewIntent(new android.content.Intent(android.content.Intent.ACTION_VIEW,
                android.net.Uri.parse("agency://team/research")));
        layout();
        assertEquals("research",activity.team);
        assertEquals("office",activity.route);
        assertEquals(0,peer.installs);
    }

    @Test public void hostedSetupRequiresConsentAndAppliesTheTestedModelAndVoice()throws Exception{
        SetupPeer peer=prepareSetup();
        assertTrue(activity.setup.offer());settleSetup();
        tap(action("Continue with ChatGPT"));
        assertEquals(Arrays.asList("setup","setup/scan"),peer.requests);
        confirmSetup(true);settleSetup();
        assertEquals(Arrays.asList("setup","setup/scan","action/localOnly","setup/catalog"),peer.requests);
        assertNotNull(action("Model · Atlas"));
        choose("Reasoning · ","max");
        draw("phone-setup-model");
        tap(action("Save new profile"));settleSetup();
        assertEquals("max",peer.effort);
        assertFalse(peer.requests.contains("action/test"));
        tap(action("Test model"));
        assertFalse(peer.requests.contains("action/test"));
        confirmSetup(true);settleSetup();
        tap(action("Use for new briefs"));settleSetup();
        assertEquals(peer.profile,activity.model);
        choose("Playback · ","OpenAI");
        choose("Voice model · ","tone-2");
        tap(action("Find voices"));settleSetup();
        draw("phone-setup-voice");
        tap(action("Preview voice"));confirmSetup(false);
        assertTrue(peer.assigned.isEmpty());
        tap(action("Save and open Agency"));settleSetup();
        assertEquals("office",activity.route);
        assertEquals(peer.profile,peer.fast);
        assertEquals("openai:demo",peer.assigned);assertEquals("tone-2",peer.voiceModel);
        assertTrue(activity.setup.hostPlayback());
        assertFalse(activity.setup.offer());
        assertFalse(activity.voice.floating());
    }

    @Test @Config(sdk=37,qualifiers="w1280dp-h850dp-land-night-mdpi")
    public void tabletCanStartIndependentlyAndADeviceCodeDiesWithThePage()throws Exception{
        SetupPeer peer=prepareSetup();
        peer.available=false;peer.signedIn=false;activity.deviceOffice=true;
        assertTrue(activity.setup.offer());settleSetup();
        assertNotNull(action("Connect a ChatGPT office"));
        tap(action("Advanced"));
        assertNotNull(action("Use an OpenAI API key"));
        assertNotNull(action("Advanced connection"));
        assertTrue(activity.wide());draw("tablet-setup");
        choose("Advanced connection","OpenAI-compatible");
        EditText endpoint=require(EditText.class,e->"setup-url".equals(e.getTag()));
        EditText secret=require(EditText.class,e->"setup-key".equals(e.getTag()));
        assertFalse(secret.isSaveEnabled());
        endpoint.setText("https://example.invalid/v1");secret.setText("temporary-layout-probe");
        endpoint.setText("https://other.invalid/v1");
        assertEquals(0,secret.length());
        peer.available=true;
        tap(action("Back to connections"));settleSetup();
        tap(action("Sign in with ChatGPT"));confirmSetup(true);settleSetup();
        assertNotNull(action("Open OpenAI sign-in"));
        assertTrue((activity.getWindow().getAttributes().flags&android.view.WindowManager.LayoutParams.FLAG_SECURE)!=0);
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains("DEMO-ONLY"));
        tap(action("Cancel sign-in"));settleSetup();
        assertFalse(peer.pending);assertTrue(peer.requests.contains("setup/login/cancel"));
        tap(action("Set up later"));
        int count=peer.requests.size();
        shadowOf(Looper.getMainLooper()).idleFor(4,TimeUnit.SECONDS);drain();
        assertEquals(count,peer.requests.size());
        assertEquals(1,java.util.Collections.frequency(peer.requests,"action/localOnly"));
        assertFalse(peer.requests.contains("setup/catalog"));
    }

    private void chooseResult(String listName,String rowName){
        ListView list=require(ListView.class,v->listName.contentEquals(v.getContentDescription()));
        for(int i=0;i<list.getCount();i++){
            SetupResults.Entry entry=(SetupResults.Entry)list.getItemAtPosition(i);
            if(!rowName.equals(entry.title))continue;
            assertTrue(list.performItemClick(list.getAdapter().getView(i,null,list),i,list.getItemIdAtPosition(i)));
            layout();return;
        }
        fail("Expected inventory choice was missing");
    }

    @Test public void inventoryFillsModelsAndReusesTheConnectionWithoutCopyingASecret()throws Exception{
        SetupPeer peer=prepareSetup();
        String url="https://example.invalid/v1";
        JSONObject saved=json("id","existing","provider","compatible","baseURL",url,"name","Existing",
                "model","first","local",false,"ready",true);
        activity.state.put("localOnly",false).getJSONArray("profiles").put(saved);
        peer.state.put("localOnly",false).getJSONArray("profiles").put(saved);
        JSONObject row=json("id","service","name","Example","provider","compatible","baseURL",url,
                "method","api","configured",true,"profileID","existing","models",new JSONArray()
                        .put(json("id","first","name","First model"))
                        .put(json("id","next","name","Second model","efforts",new JSONArray().put("medium").put("max"))));
        peer.scan=json("providers",new JSONArray().put(row),"voices",new JSONArray());
        String receipt=activity.setup.preferenceKey();
        assertTrue(receipt.startsWith("agency.setup.2."));
        activity.getPreferences(Context.MODE_PRIVATE).edit().putBoolean(receipt.replace("agency.setup.2.","agency.setup.1."),false).apply();
        assertTrue(activity.setup.offer());settleSetup();
        draw("phone-discovered");
        assertEquals(Arrays.asList("setup","setup/scan"),peer.requests);
        tap(action("Models and providers"));
        chooseResult("Models","First model");
        assertNotNull(action("Use for new briefs"));
        tap(action("Back to connections"));settleSetup();
        chooseResult("Models","Second model");
        choose("Reasoning · ","max");
        tap(action("Save new profile"));settleSetup();
        assertEquals("existing",peer.reused);assertNotEquals("existing",peer.profile);
        assertEquals(url,peer.base);assertEquals("max",peer.effort);
        assertFalse(peer.requests.contains("action/test"));
        assertFalse(peer.requests.contains("setup/catalog"));
    }

    @Test public void standalonePrefillsNamedApiAndSeparatesSavedNamesFromPlayableVoices()throws Exception{
        SetupPeer peer=prepareSetup();
        activity.deviceOffice=true;peer.available=false;peer.signedIn=false;
        JSONObject directory=json("id","groq","provider","compatible","baseURL","https://api.groq.com/openai/v1",
                "name","Groq","method","api","configured",false,"loginURL","https://console.groq.com/keys");
        JSONObject unavailable=json("id","desktop","method","local","provider","ollama","name","Desktop only");
        JSONObject library=json("id","elevenlabs","name","ElevenLabs","source","library","configured",false,"ready",false,
                "loginURL","https://elevenlabs.io/app/settings/api-keys",
                "voices",new JSONArray().put(json("name","Sample voice","id","elevenlabs:sample","preview",true)));
        peer.scan=json("onDevice",true,"providers",new JSONArray().put(unavailable).put(directory),"voices",new JSONArray().put(library));
        assertTrue(activity.setup.offer());settleSetup();
        tap(action("Models and providers"));
        assertEquals(1,require(ListView.class,v->"Providers".contentEquals(v.getContentDescription())).getCount());
        chooseResult("Providers","Groq");
        assertNotNull(action("Get a key · console.groq.com"));
        assertNull(locate(activity.frame,EditText.class,e->"setup-url".equals(e.getTag())));
        assertNotNull(require(EditText.class,e->"setup-key".equals(e.getTag())));
        tap(action("Back to connections"));settleSetup();
        tap(action("Browse voices"));settleSetup();
        chooseResult("Voices","Sample voice");
        assertNotNull(action("Get a key · elevenlabs.io"));
        assertNull(locate(activity.frame,Button.class,b->"Preview voice".contentEquals(b.getText())));
        assertNull(locate(activity.frame,Button.class,b->"Save and open Agency".contentEquals(b.getText())));
        assertFalse(peer.requests.contains("action/localOnly"));
        assertFalse(peer.requests.contains("voice/key"));
        assertTrue(SetupResults.accountHost("https://console.groq.com@bad.invalid/keys").isEmpty());
        assertTrue(SetupResults.accountHost("https://bad.invalid/keys").isEmpty());
    }

    @Test public void linkAndCatalogMetadataAreConstrained()throws Exception{
        assertTrue(FirstRun.verificationLink("https://auth.openai.com/codex/device"));
        for(String bad:new String[]{"javascript:alert(1)","http://auth.openai.com/device",
                "https://auth.openai.com@unauthorized.invalid/device","https://auth.openai.com.untrusted.invalid",
                "https://auth.openai.com:8888/device","https://auth.openai.com//untrusted.invalid"})
            assertFalse(FirstRun.verificationLink(bad));
        String[] levels=FirstRun.levels(json("efforts",new JSONArray().put("none").put("high").put("high")));
        assertArrayEquals(new String[]{"auto","none","high"},levels);
        assertEquals("On",FirstRun.effortLabel("ollama",levels,"high"));
        assertEquals("Off",FirstRun.effortLabel("ollama",levels,"none"));
        assertArrayEquals(new String[]{"auto"},FirstRun.levels(null));
        assertEquals(4096,FirstRun.contextLimit("ollama","","local",131072));
        assertEquals(2048,FirstRun.contextLimit("compatible","http://127.0.0.1:8080","tiny",2048));
        assertFalse(FirstRun.localEndpoint("ollama","","remote:cloud"));
        assertFalse(FirstRun.localEndpoint("compatible","https://localhost.untrusted.invalid/","text"));
        String pin=String.join("",java.util.Collections.nCopies(64,"a"));
        String ticket=String.join("",java.util.Collections.nCopies(43,"x"));
        String origin="https://192.168.1.40:8443";
        JSONObject payload=json("pin",pin,"ticket",ticket,"origin",origin);
        java.util.function.Function<JSONObject,String> link=m->"agency://connect#"+java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(m.toString().getBytes(StandardCharsets.UTF_8));
        assertEquals(origin,OfficeLinks.parse(link.apply(payload)).origin);
        for(String bad:new String[]{link.apply(json("pin",pin,"ticket",ticket,"origin","http://192.168.1.40:8080")),
                link.apply(json("pin",pin,"ticket",ticket,"origin","https://untrusted.invalid:8443")),
                link.apply(json("pin",pin,"ticket",ticket,"origin",origin+"/path")),link.apply(json("pin","","ticket",ticket,"origin",origin)),
                link.apply(json("pin",pin,"ticket","short","origin",origin)),link.apply(payload)+"=","agency://connect#malformed"}){
            try{OfficeLinks.parse(bad);fail("Invalid invitation accepted");}
            catch(IOException expected){assertFalse(expected.getMessage().contains(ticket));}
        }
    }

    @SuppressWarnings("unchecked")
    private void installOffice() throws Exception {
        JSONObject safe=fixture();
        // No request is sent. The sentinel client prevents a future accidental
        // read from leaking a token or turning a test into a network operation.
        activity.client=new OfficeClient("http://127.0.0.1:7463",UUID.randomUUID().toString(),"");
        activity.client.checkBeforeConnecting(()->{
            attempts.incrementAndGet();
            throw new IOException("Transport disabled during native rehearsal");
        });
        activity.me=json("name","Rehearsal","owner",true);
        activity.online=true;
        Method apply=MainActivity.class.getDeclaredMethod("apply",JSONObject.class,boolean.class);
        apply.setAccessible(true);
        apply.invoke(activity,safe,true);
        Field work=MainActivity.class.getDeclaredField("work");
        work.setAccessible(true);
        Field snapshots=Work.class.getDeclaredField("snapshots");
        snapshots.setAccessible(true);
        Map<String,JSONObject> runs=(Map<String,JSONObject>)snapshots.get(work.get(activity));
        runs.put("example",OfficeClient.item(safe,"presets","checkout"));
        activity.show("office");
        layout();
    }

    /**
     * Reduce a real GET /api/state to one anonymous checkout. The ten-role
     * geometry, edges, event order, timing, status, routing and progress come
     * from the host. No private strings, token, host address, real ID, account
     * name, prompt, decision body or artifact can enter a screenshot.
     */
    private static JSONObject fixture() throws Exception {
        String path=System.getenv("AGENCY_ANDROID_TEST_STATE");
        JSONObject host=null,recorded=null,run=null;
        if(path!=null&&!path.trim().isEmpty()){
            File file=new File(path);
            assertTrue("Expected a small office snapshot",file.isFile()&&file.length()<(32L<<20));
            host=new JSONObject(new String(Files.readAllBytes(file.toPath()),StandardCharsets.UTF_8));
            assertEquals(1,host.getInt("version"));
            recorded=OfficeClient.item(host,"presets","checkout");
            assertNotNull("Expected the checkout preset",recorded);
            for(JSONObject candidate:items(host,"jobs")){
                if("checkout".equals(candidate.optString("preset"))&&"done".equals(candidate.optString("status"))){
                    run=candidate;
                    if(CHECKOUT.equals(candidate.optString("title")))break;
                }
            }
            assertNotNull("No completed checkout in provided snapshot",run);
        }
        Map<String,String> actors=new HashMap<>();
        JSONArray roles=new JSONArray(),edges=new JSONArray(),events=new JSONArray();
        double[][] coords={{.5,.05},{.82,.19},{.18,.19},{.82,.40},{.18,.40},{.5,.5},{.82,.66},{.18,.66},{.5,.80},{.5,.96}};
        if(recorded!=null)assertEquals(10,recorded.getJSONArray("roles").length());
        for(int i=0;i<NAMES.length;i++){
            JSONObject from=recorded==null?null:recorded.getJSONArray("roles").getJSONObject(i);
            String key=NAMES[i].toLowerCase(java.util.Locale.ROOT);
            if(from!=null){
                actors.put(from.getString("id"),key);
                assertEquals(2,from.getJSONArray("partners").length());
            }
            JSONArray partners=new JSONArray();
            for(int j=0;j<2;j++){
                String member=PARTNERS[i*2+j],id=key+"."+member;
                partners.put(json("id",id,"name",member,"role",NAMES[i],"mission","Review this checkout."));
                if(from!=null)actors.put(from.getJSONArray("partners").getJSONObject(j).getString("id"),id);
            }
            roles.put(json("id",key,"name",NAMES[i],"partners",partners,
                    "x",from==null?coords[i][0]:from.getDouble("x"),
                    "y",from==null?coords[i][1]:from.getDouble("y")));
        }
        if(recorded!=null){
            JSONArray original=recorded.getJSONArray("edges");
            for(int i=0;i<original.length();i++){
                JSONArray e=original.getJSONArray(i);
                edges.put(new JSONArray().put(e.getInt(0)).put(e.getInt(1)));
            }
            assertEquals(22,edges.length());
            for(JSONObject e:items(host,"events")){
                if(!run.getString("id").equals(e.optString("job")))continue;
                String kind=e.optString("kind");
                if(!Arrays.asList("start","run","queued","route","working","checkpoint","evidence",
                        "failed","return","decision","approval","artifact","complete","message").contains(kind))kind="update";
                String note="Recorded checkout event";
                if("failed".equals(kind))note="Two offers stacked. Paid 700 cents, expected 800.";
                else if("complete".equals(kind))note="Checkout verified.";
                else if("return".equals(kind))note="The plan needs a discount rule.";
                events.put(event(events.length(),Instant.parse(e.getString("at")),kind,
                        actors.getOrDefault(e.optString("actor"),"system"),
                        actors.getOrDefault(e.optString("target"),""),e.optInt("progress"),note));
            }
            assertTrue("A real checkout needs recorded events",events.length()>0);
            System.out.println("Android framework replay read "+events.length()+" checkout events from the supplied host snapshot.");
        }else{
            int[][] links={{1,2},{1,3},{1,6},{2,3},{2,4},{2,6},{3,5},{3,6},{4,5},{4,6},{4,7},{5,6},{5,8},
                    {6,7},{6,8},{6,9},{7,8},{7,9},{7,10},{8,9},{8,10},{9,10}};
            for(int[] edge:links)edges.put(new JSONArray().put(edge[0]).put(edge[1]));
            Instant first=Instant.parse("2027-01-01T00:00:00Z");
            events.put(event(0,first,"route","director.lead","maker.builder",5,"Start a one-tap checkout."));
            events.put(event(1,first.plusSeconds(1),"checkpoint","maker.builder","challenger.tester",34,"First draft."));
            events.put(event(2,first.plusSeconds(2),"failed","challenger.tester","integrator.resolver",27,"Two offers stacked."));
            events.put(event(3,first.plusSeconds(3),"return","integrator.resolver","architect.planner",27,"Clarify the rule."));
            events.put(event(4,first.plusSeconds(4),"decision","architect.planner","maker.refiner",54,"Keep only the best offer."));
            events.put(event(5,first.plusSeconds(5),"complete","publisher.verifier","",100,"Checkout verified."));
            System.out.println("Android framework replay used the synthetic CI fixture.");
        }
        JSONArray presets=new JSONArray();
        for(String id:new String[]{"director","pair","studio","research","launch","checkout"}){
            String label="checkout".equals(id)?"Checkout rehearsal":id;
            JSONObject preset=json("id",id,"name",label,"summary","director".equals(id)?
                    "Talk through a request and leave with a practical next step.":"Check a brief with this team.",
                    "kind","checkout".equals(id)?"fixture":id,"access",new JSONArray().put("Current brief").put("Room artifacts"));
            if("checkout".equals(id)||"studio".equals(id))preset.put("roles",roles).put("edges",edges);
            presets.put(preset);
        }
        JSONObject job=json("id","example","title",CHECKOUT,"room","desk","owner","director.lead",
                "model","local","preset","checkout","status","done","progress",run==null?100:run.getInt("progress"),
                "revision",run==null?1:run.optInt("revision",1),"artifacts",new JSONArray());
        JSONArray profiles=new JSONArray().put(json("id","local","name","Local model","local",true))
                .put(json("id","review","name","Local reviewer","local",true));
        return json("version",1,"rev",1,"host","Office host","localOnly",true,"profiles",profiles,
                "rooms",new JSONArray().put(json("id","desk","name","Office")),"presets",presets,
                "jobs",new JSONArray().put(job),"events",events,"devices",new JSONArray(),
                "decisions",new JSONArray(),"schedules",new JSONArray(),"agents",new JSONArray());
    }

    private static JSONObject event(int order,Instant at,String kind,String actor,String target,int progress,String note){
        return json("id","e"+order,"seq",order+1,"at",at.toString(),"room","desk","job","example",
                "kind",kind,"actor",actor,"target",target,"progress",progress,"text",note);
    }
}
