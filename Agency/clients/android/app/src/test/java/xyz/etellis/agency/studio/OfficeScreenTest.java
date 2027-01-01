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
        assertNotNull(require(EditText.class,e->"Device token".equals(String.valueOf(e.getHint()))&&
                (e.getInputType()&InputType.TYPE_MASK_VARIATION)==InputType.TYPE_TEXT_VARIATION_PASSWORD));
        assertTrue(Observatory.selected(activity));
        assertNotNull(require(Observatory.class,v->true));
        draw("phone-pairing");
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
    private static final class SetupPeer extends FirstRun.Transport {
        final ArrayList<String> requests=new ArrayList<>();
        final JSONObject state;
        boolean configured,available=true,signedIn=true,pending;
        JSONObject scan=json("providers",new JSONArray(),"voices",new JSONArray());
        String reused="",base="";
        String profile="",effort="",fast="",assigned="",voiceModel="";
        SetupPeer(JSONObject current)throws Exception{state=new JSONObject(current.toString());}
        private JSONObject status(){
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
        assertNotNull(action("Link my device"));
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
        peer.configured=true;assertTrue(activity.setup.offer());settleSetup();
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
        tap(action("Sign in with ChatGPT"));settleSetup();
        assertNotNull(action("Open OpenAI sign-in"));
        assertTrue((activity.getWindow().getAttributes().flags&android.view.WindowManager.LayoutParams.FLAG_SECURE)!=0);
        assertFalse(activity.getPreferences(Context.MODE_PRIVATE).getAll().toString().contains("DEMO-ONLY"));
        tap(action("Cancel sign-in"));settleSetup();
        assertFalse(peer.pending);assertTrue(peer.requests.contains("setup/login/cancel"));
        tap(action("Set up later"));
        int count=peer.requests.size();
        shadowOf(Looper.getMainLooper()).idleFor(4,TimeUnit.SECONDS);drain();
        assertEquals(count,peer.requests.size());
        assertFalse(peer.requests.contains("action/localOnly"));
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
