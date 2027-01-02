package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.item;
import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.joined;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.IOException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.Consumer;

public final class MainActivity extends Activity {
    interface Request<T> { T send(OfficeClient client) throws Exception; }
    final Handler ui = new Handler(Looper.getMainLooper());
    final ExecutorService io = Executors.newSingleThreadExecutor();
    OfficeClient client;
    JSONObject state = json(), me = json();
    final List<JSONObject> recent = new ArrayList<>();
    final Set<String> pending = new HashSet<>();
    final ArrayDeque<String> history = new ArrayDeque<>();
    String route="office", team="director", model="local", allowedRoom="", brief="";
    private Uri link;
    private static final String PENDING_TEAM="agency.pending.team";
    private boolean visible, checking, pairing, writing;
    boolean online, dark, deviceOffice;
    private static final String THEME="agency.ui.theme";
    static final String[] THEMES={"System","Light","Dark"};
    android.view.ContextThemeWrapper palette;
    int paper, panel, ink, muted, relay, gold, ok, problem;
    LinearLayout frame, column, tabs;
    private ScrollView scroll;
    private LinearLayout content;
    private TextView connection;
    private Coast coast;
    private Observatory observatory;
    private Observatory.Wall cabin;
    private boolean inOrbit;
    private AlertDialog modal;
    private final Runnable nextCheck = this::refresh;
    private final String channel="agency-review";
    private static final int NOTIFY=4, LOCAL=17;
    private static final String NETWORK=Manifest.permission.ACCESS_LOCAL_NETWORK;
    private final Work work = new Work(this);
    private final Settings settings = new Settings(this);
    private final FieldNotes notes = new FieldNotes(this);
    RepeatWork repeats=new RepeatWork(this);
    FirstRun setup = new FirstRun(this);
    final OfficeLinks links = new OfficeLinks(this);
    final Director voice = new Director(this);
    StudioFeedback feedback=new StudioFeedback(this);
    private OfficeClient deferred;
    private boolean rememberDeferred, nearbyClient, permissionRequested, restoreAttempt, rebuilding;
    private int lastClass=-1;
    private Runnable unregisterBack;
    private EditText addressField,tokenField,pinField;
    private CheckBox keepField;
    private boolean manualPairing;
    int accent, onAccent, rule, tint;

    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        colors(getResources().getConfiguration());
        FrameLayout root=new FrameLayout(this);
        // All Studio surfaces have explicit light and dark paints.
        root.setForceDarkAllowed(false);
        coast=new Coast(this,dark);
        cabin=new Observatory.Wall(dark);
        root.addView(coast,-1,-1);
        root.setBackgroundColor(paper);
        frame=vertical();
        root.addView(frame,-1,-1);
        setContentView(root);
        edgeToEdge();
        frame.addOnLayoutChangeListener((view,l,t,r,b,ol,ot,or,ob)->{
            if(r<=l||b<=t)return;
            int next=sizeClass();
            if(next!=lastClass) {
                boolean changed=lastClass!=-1;
                lastClass=next;
                if(changed)ui.post(this::reflow);
            }
            adjustWidth();
        });
        if(saved!=null) route=saved.getString("route","office");
        rememberLink(getIntent()==null?null:getIntent().getData());
        if("review".equals(getIntent().getStringExtra("show")))route="review";
        opening();
        pairing=true;
        io.execute(()->{
            try {
                OfficeClient previous=OfficeClient.restore(this);
                ui.post(()->{
                    if(isDestroyed()) return;
                    pairing=false;
                    if(previous!=null) {restoreAttempt=true;connect(previous,true);}
                    else startDeviceOffice();
                });
            }catch(Exception e){ui.post(()->{pairing=false;pairForm("Pair again to open this office.");});}
        });
    }
    private void edgeToEdge(){
        Window window=getWindow();
        window.setStatusBarColor(android.graphics.Color.TRANSPARENT);
        window.setNavigationBarColor(android.graphics.Color.TRANSPARENT);
        window.setNavigationBarContrastEnforced(true);
        if(Build.VERSION.SDK_INT>=30){
            window.setDecorFitsSystemWindows(false);
            frame.setOnApplyWindowInsetsListener((v,insets)->{
                android.graphics.Insets safe=insets.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout()|WindowInsets.Type.ime());
                v.setPadding(safe.left,safe.top,safe.right,safe.bottom);
                if(tabs!=null&&!rail())tabs.setVisibility(insets.isVisible(WindowInsets.Type.ime())?View.GONE:View.VISIBLE);
                return insets;
            });
        }else{
            window.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE|
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION|
                (dark?0:View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR|View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR));
            frame.setOnApplyWindowInsetsListener((v,insets)->{
                v.setPadding(insets.getSystemWindowInsetLeft(),insets.getSystemWindowInsetTop(),
                    insets.getSystemWindowInsetRight(),insets.getSystemWindowInsetBottom());return insets;
            });
        }
        if(Build.VERSION.SDK_INT>=30&&window.getInsetsController()!=null){
            int bits=WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS|WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS;
            window.getInsetsController().setSystemBarsAppearance(dark?0:bits,bits);
        }
        frame.requestApplyInsets();
    }
    @Override protected void onStart(){
        super.onStart();visible=true;
        if(observatory!=null)observatory.foreground(true);
        if(deferred!=null&&hasLAN()){resumePairing();return;}
        if(client!=null){setup.foreground();refresh();}
    }
    @Override protected void onResume(){super.onResume();feedback.resume();}
    @Override protected void onPause(){feedback.pause();super.onPause();}
    @Override protected void onStop(){
        visible=false;ui.removeCallbacks(nextCheck);work.stop();voice.close();setup.background();
        if(observatory!=null)observatory.foreground(false);
        super.onStop();
    }
    @Override protected void onDestroy(){
        if(modal!=null)modal.dismiss();
        notes.cancel();setup.reset();
        if(unregisterBack!=null)unregisterBack.run();
        ui.removeCallbacksAndMessages(null);io.shutdownNow();voice.destroy();
        super.onDestroy();
    }
    @Override public void onSaveInstanceState(Bundle state){
        state.putString("route",setup.active()?setup.destination():route);super.onSaveInstanceState(state);
    }
    int themeChoice(){
        int selected=getPreferences(MODE_PRIVATE).getInt(THEME,0);
        return selected>=0&&selected<THEMES.length?selected:0;
    }
    void chooseTheme(int selected){
        if(selected<0||selected>=THEMES.length)return;
        getPreferences(MODE_PRIVATE).edit().putInt(THEME,selected).apply();
        refreshTheme(getResources().getConfiguration());
        reflow();
    }
    private void refreshTheme(Configuration cfg){
        colors(cfg);
        ((View)frame.getParent()).setBackgroundColor(paper);
        getWindow().setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(paper));
        edgeToEdge();
        coast.update(dark);
        cabin=new Observatory.Wall(dark);
        if(observatory!=null)observatory.appearance(dark);
    }
    @Override public void onConfigurationChanged(Configuration cfg){
        super.onConfigurationChanged(cfg);
        refreshTheme(cfg);
        frame.post(this::reflow);
    }
    private void reflow(){
        if(isDestroyed()||rebuilding)return;
        rebuilding=true;
        // Repaint this destination in place. The draft owners retain the text.
        // Save just a view tag and selection, never an additional credential copy.
        View old=frame.findFocus();
        Object tag=old instanceof EditText?old.getTag():null;
        int start=tag==null?-1:((EditText)old).getSelectionStart();
        int end=tag==null?-1:((EditText)old).getSelectionEnd();
        try{
            if(client!=null)render(true);
            else if(pairing)opening();
            else if(!permissionRequested)pairForm("");
            if(tag!=null){
                View next=frame.findViewWithTag(tag);
                if(next instanceof EditText){
                    EditText field=(EditText)next;
                    field.requestFocus();
                    if(start>=0&&end>=0)field.setSelection(Math.min(start,field.length()),Math.min(end,field.length()));
                }
            }
        }finally{rebuilding=false;}
    }
    @Override public void onBackPressed(){
        if(voice!=null&&voice.stopFloating())return;
        if(Build.VERSION.SDK_INT>=33)return;
        if(setup.active()||!history.isEmpty()||client!=null&&!route.equals("office"))back();
        else super.onBackPressed();
    }
    private void back(){
        if(setup.active()){setup.back();return;}
        if(voice!=null&&voice.stopFloating())return;
        if(!history.isEmpty())route=history.pop();
        else if(client!=null&&!route.equals("office"))route="office";
        else return;
        page++;render(false);
    }
    void backHandling(){
        boolean needed=(voice!=null&&voice.floating())||(client!=null&&(!history.isEmpty()||!route.equals("office")));
        if(!needed&&unregisterBack!=null){unregisterBack.run();unregisterBack=null;}
        if(needed&&unregisterBack==null&&Build.VERSION.SDK_INT>=33)unregisterBack=BackApi.install(this);
    }
    // Keep newer platform types out of the activity's fields on Android 10–12.
    private static final class BackApi{
        static Runnable install(MainActivity a){
            android.window.OnBackInvokedDispatcher dispatcher=a.getOnBackInvokedDispatcher();
            android.window.OnBackInvokedCallback callback=Build.VERSION.SDK_INT>=34?MotionBack.create(a):a::back;
            dispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT,callback);
            return ()->dispatcher.unregisterOnBackInvokedCallback(callback);
        }
    }
    private static final class MotionBack{
        static android.window.OnBackAnimationCallback create(MainActivity a){
            return new android.window.OnBackAnimationCallback(){
                public void onBackStarted(android.window.BackEvent e){
                    if(!a.voice.floating()&&a.scroll!=null)a.scroll.animate().cancel();
                }
                public void onBackProgressed(android.window.BackEvent e){
                    if(a.voice.floating()||a.scroll==null||!android.animation.ValueAnimator.areAnimatorsEnabled())return;
                    float amount=e.getProgress();
                    int direction=e.getSwipeEdge()==android.window.BackEvent.EDGE_LEFT?1:-1;
                    a.scroll.setTranslationX(direction*a.dp(30)*amount);
                    a.scroll.setAlpha(1-.25f*amount);
                    a.scroll.setScaleX(1-.03f*amount);a.scroll.setScaleY(1-.03f*amount);
                }
                public void onBackCancelled(){
                    if(!a.voice.floating()&&a.scroll!=null)a.scroll.animate().translationX(0).alpha(1).scaleX(1).scaleY(1).setDuration(155).start();
                }
                public void onBackInvoked(){a.back();}
            };
        }
    }
    private void colors(Configuration cfg){
        int selected=themeChoice();
        dark=selected==2||selected==0&&(cfg.uiMode & Configuration.UI_MODE_NIGHT_MASK)==Configuration.UI_MODE_NIGHT_YES;
        // Override just this client’s themed resources. The activity continues
        // to receive the original device mode when System is reselected.
        Configuration local=new Configuration(cfg);
        local.uiMode=(cfg.uiMode&~Configuration.UI_MODE_NIGHT_MASK) |
            (dark?Configuration.UI_MODE_NIGHT_YES:Configuration.UI_MODE_NIGHT_NO);
        palette=new android.view.ContextThemeWrapper(this,R.style.Agency);
        palette.applyOverrideConfiguration(local);
        paper=dark?0xff151819:0xfff5efe4;
        panel=dark?0xff242827:0xfffffcf6;
        ink=dark?0xfff5efe6:0xff202426;
        muted=dark?0xffc0c6c3:0xff484b48;
        relay=dark?0xff85d7d1:0xff0d5b66;
        gold=dark?0xfff2be87:0xff82431d;
        accent=dark?0xfff5ae65:0xffa44814;
        onAccent=dark?0xff2e160a:0xfffff9f1;
        tint=dark?0xff283f3d:0xffd3e8e3;
        rule=dark?0x35e8eff0:0x242c332f;
        ok=dark?0xff9cda9d:0xff316342;
        problem=dark?0xffffa999:0xff922d23;
    }
    int dp(float x){return Math.round(getResources().getDisplayMetrics().density*x);}
    private int viewport(){
        int width=frame==null?0:frame.getWidth()-frame.getPaddingLeft()-frame.getPaddingRight();
        if(width<=0&&Build.VERSION.SDK_INT>=30)width=getWindowManager().getCurrentWindowMetrics().getBounds().width();
        return width>0?Math.round(width/getResources().getDisplayMetrics().density):getResources().getConfiguration().screenWidthDp;
    }
    private int sizeClass(){int width=viewport();return width>=1200?3:width>=840?2:width>=600?1:0;}
    boolean wide(){return sizeClass()>=2;}
    private boolean rail(){return sizeClass()>=1;}
    private int gutter(){return wide()?32:rail()?24:viewport()<=345?8:18;}
    boolean compactText(){return getResources().getConfiguration().fontScale>1.25f||viewport()<340;}
    LinearLayout vertical(){LinearLayout l=new LinearLayout(this);l.setOrientation(LinearLayout.VERTICAL);return l;}
    LinearLayout row(LinearLayout parent){
        LinearLayout l=new LinearLayout(this);l.setGravity(Gravity.CENTER_VERTICAL);parent.addView(l, -1,-2);return l;
    }
    void gap(LinearLayout parent,int height){
        View space=new View(this);space.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        parent.addView(space,-1,Math.max(1,dp(height)));
    }
    void divider(LinearLayout parent){
        View line=new View(this);line.setBackgroundColor(rule);
        line.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        parent.addView(line,-1,Math.max(1,dp(.75f)));
    }
    LinearLayout panel(LinearLayout parent){
        divider(parent);
        LinearLayout box=vertical();
        box.setPadding(0,dp(10),0,dp(14));parent.addView(box,-1,-2);
        return box;
    }
    GradientDrawable surface(int color,int radius){
        GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radius));return d;
    }
    void flexible(View view){view.setLayoutParams(new LinearLayout.LayoutParams(0,-2,1));}
    TextView text(LinearLayout parent,String value,int size,int color){
        TextView t=new TextView(palette);t.setText(value);t.setTextColor(color);t.setTextSize(size);
        t.setTypeface(Typeface.create("sans-serif",Typeface.NORMAL));
        t.setLineSpacing(dp(2),1);t.setPadding(0,dp(5),0,dp(5));
        t.setTextIsSelectable(true);
        parent.addView(t,-1,-2);return t;
    }
    TextView label(LinearLayout parent,String value){
        TextView t=text(parent,value,13,gold);t.setTextIsSelectable(false);
        t.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));t.setLetterSpacing(.035f);return t;
    }
    void title(String title){
        TextView t=text(column,title,wide()?32:27,ink);
        t.setTextIsSelectable(false);t.setTypeface(Typeface.create(Typeface.DEFAULT,630,false));
        t.setLetterSpacing(-.033f);t.setAccessibilityHeading(true);
    }
    void heading(LinearLayout parent,String value) {
        TextView t=text(parent,value,19,ink);t.setTypeface(Typeface.create(Typeface.DEFAULT,610,false));
        t.setTextIsSelectable(false);t.setLetterSpacing(-.018f);
        t.setAccessibilityHeading(true);t.setPadding(0,dp(13),0,dp(6));
    }
    StudioMark glyph(String name,int color,int size){return new StudioMark(name,color,dp(size));}
    void tactile(View v,boolean confirm){feedback.press(v,confirm);}
    android.graphics.drawable.Drawable pressed(int color,int radius,int ripple){
        GradientDrawable selected=surface(color,radius);
        GradientDrawable focused=surface(color,radius);
        focused.setStroke(dp(2),relay);
        android.graphics.drawable.StateListDrawable states=new android.graphics.drawable.StateListDrawable();
        states.addState(new int[]{android.R.attr.state_focused},focused);
        states.addState(new int[0],selected);
        return new android.graphics.drawable.RippleDrawable(android.content.res.ColorStateList.valueOf(ripple),states,surface(0xffffffff,radius));
    }
    void touch(View v,float down){
        // A single platform press response works for touch, mouse and keys.
        // The lens, microphone and amber face retain their own pressed paints.
        if(!android.animation.ValueAnimator.areAnimatorsEnabled())return;
        android.animation.StateListAnimator states=new android.animation.StateListAnimator();
        android.animation.ObjectAnimator press=scaleKey(v,down);
        press.setDuration(80);press.setInterpolator(new android.view.animation.DecelerateInterpolator());
        states.addState(new int[]{android.R.attr.state_enabled,android.R.attr.state_pressed},press);
        android.animation.ObjectAnimator release=scaleKey(v,1f);
        release.setDuration(185);release.setInterpolator(new android.view.animation.OvershootInterpolator(.72f));
        states.addState(new int[0],release);
        v.setStateListAnimator(states);
    }
    private android.animation.ObjectAnimator scaleKey(View v,float scale){
        return android.animation.ObjectAnimator.ofPropertyValuesHolder(v,
                android.animation.PropertyValuesHolder.ofFloat(View.SCALE_X,scale),
                android.animation.PropertyValuesHolder.ofFloat(View.SCALE_Y,scale));
    }
    Button button(LinearLayout parent,String text,boolean primary,Runnable task){
        Button b=new Button(palette);b.setSoundEffectsEnabled(false);b.setStateListAnimator(null);b.setAllCaps(false);b.setMinHeight(dp(48));b.setMinimumWidth(dp(48));b.setMinWidth(dp(48));
        b.setText(text);b.setTextSize(15);b.setPadding(dp(9),dp(6),dp(9),dp(6));b.setTextColor(primary?onAccent:relay);
        b.setTypeface(Typeface.create(Typeface.DEFAULT,primary?620:540,false));b.setLetterSpacing(0f);
        b.setBackground(pressed(primary?accent:0,primary?23:17,primary?0x33ffffff:0x33369a9a));
        b.setOnClickListener(v->{if(primary)tactile(v,true);task.run();});
        b.setCompoundDrawablePadding(dp(7));
        if(primary)touch(b,.965f);
        parent.addView(b,-1,-2);if(parent.getOrientation()==LinearLayout.HORIZONTAL)flexible(b);return b;
    }
    Button phoneButton(LinearLayout parent,int size,Runnable task){
        Button phone=button(parent,"",false,task);
        phone.setPadding(0,0,0,0);
        phone.setBackground(new VoiceKey(this,dark));
        phone.setContentDescription(getString(R.string.director));
        phone.setLayoutParams(new LinearLayout.LayoutParams(size,size));
        phone.setOnClickListener(v->{task.run();if(!voice.floating())tactile(v,false);});
        touch(phone,.93f);
        return phone;
    }
    EditText edit(LinearLayout parent,String hint,String value,boolean multi){
        EditText t=new EditText(palette);t.setHint(hint);t.setContentDescription(hint);
        t.setText(value);t.setTextColor(ink);t.setHintTextColor(muted);
        t.setTextSize(16);t.setSingleLine(!multi);t.setMinHeight(dp(50));t.setMinLines(multi?2:1);t.setMaxLines(multi?8:1);
        t.setBackgroundTintList(android.content.res.ColorStateList.valueOf(relay));
        t.setSaveEnabled(false);parent.addView(t,-1,-2);return t;
    }
    EditText secret(LinearLayout parent,String hint){
        EditText t=edit(parent,hint,"",false);
        t.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
        t.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        t.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
        t.setImeOptions(t.getImeOptions()|android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        return t;
    }
    String value(EditText text){return text.getText().toString().trim();}
    void observe(EditText edit,Consumer<String> changed){
        edit.addTextChangedListener(new TextWatcher(){
            public void beforeTextChanged(CharSequence s,int start,int count,int after){}
            public void onTextChanged(CharSequence s,int start,int before,int count){changed.accept(s.toString());}
            public void afterTextChanged(Editable e){}
        });
    }
    CheckBox toggle(LinearLayout parent,String value,boolean checked){
        CheckBox option=new CheckBox(palette);option.setSoundEffectsEnabled(false);option.setText(value);option.setTextColor(ink);option.setChecked(checked);option.setMinHeight(dp(48));
        parent.addView(option,-1,-2);return option;
    }
    AlertDialog dialog(String name,LinearLayout content){
        ScrollView container=new ScrollView(palette);container.addView(content,-1,-2);
        content.setPadding(dp(20),dp(10),dp(20),dp(18));
        AlertDialog d=new AlertDialog.Builder(palette).setTitle(name).setView(container).setNegativeButton("Close",null).create();
        if(modal!=null)modal.dismiss();
        modal=d;d.show();
        Window w=d.getWindow();
        if(w!=null){
            w.setBackgroundDrawable(surface(panel,26));
            w.setLayout(Math.min(dp(550),Math.max(dp(256),dp(viewport()-24))),-2);
            w.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        }
        return d;
    }
    void confirm(String title,String detail,String verb,Runnable task){
        new AlertDialog.Builder(palette).setTitle(title).setMessage(detail).setNegativeButton("Cancel",null)
            .setPositiveButton(verb,(d,b)->task.run()).show();
    }
    void choose(String prompt,List<JSONObject> options,Consumer<JSONObject> accept){
        if(options.isEmpty()){toast("No available choices");return;}
        String[] labels=new String[options.size()];
        for(int i=0;i<labels.length;i++){
            JSONObject x=options.get(i);labels[i]=x.optString("name",x.optString("title",x.optString("id")));
            if(x.has("role")) labels[i]=x.optString("role")+" · "+labels[i];
        }
        new AlertDialog.Builder(palette).setTitle(prompt).setItems(labels,(d,i)->accept.accept(options.get(i))).setNegativeButton("Cancel",null).show();
    }
    void options(String title,String[] items,Consumer<String> accept){
        new AlertDialog.Builder(palette).setTitle(title).setItems(items,(d,i)->accept.accept(items[i])).setNegativeButton("Cancel",null).show();
    }
    void toast(String message){if(!isDestroyed())Toast.makeText(this,message,Toast.LENGTH_LONG).show();}
    boolean owner(){return me.optBoolean("owner");}
    JSONObject find(String kind,String id){return item(state,kind,id);}
    String name(String kind,String id){JSONObject x=find(kind,id);return x==null?id:x.optString("name",id);}
    List<JSONObject> models(){
        List<JSONObject> options=new ArrayList<>();
        for(JSONObject m:items(state,"profiles"))if((m.optBoolean("local")&&(owner()||m.optBoolean("ready")))||
                (owner()&&!state.optBoolean("localOnly",true)))options.add(m);
        return options;
    }
    List<JSONObject> members(){
        return items(state,"agents");
    }
    void providerConsent(String profile,Runnable action){
        JSONObject p=find("profiles",profile);
        if(p!=null&&p.optBoolean("local")&&state.optBoolean("localOnly"))action.run();
        else confirm("Allow hosted work?","This office can send selected context to hosted providers. Usage charges may apply.","Continue",action);
    }
    LinearLayout frosted(LinearLayout parent){
        LinearLayout box=vertical();
        OfficeFinish finish=new OfficeFinish(this,OfficeFinish.current(this),25);
        box.setBackground(finish);box.setElevation(dp(3));box.setOutlineAmbientShadowColor(0x59392719);
        box.setOutlineSpotShadowColor(0x62392719);
        box.setPadding(dp(17),dp(10),dp(17),dp(14));
        parent.addView(box,-1,-2);
        return box;
    }
    private int viewHeight(){
        int h=frame.getHeight();
        return h>0?Math.round(h/getResources().getDisplayMetrics().density):getResources().getConfiguration().screenHeightDp;
    }
    private int artGap(){
        int h=viewHeight();
        if(getResources().getConfiguration().orientation==Configuration.ORIENTATION_PORTRAIT)
            return Math.min(380,Math.max(115,Math.round(h*.324f)-62));
        return wide()?Math.min(122,Math.max(24,h/8)):Math.min(238,Math.max(58,Math.round(Math.min(h*.30f,viewport()*.74f))-58));
    }
    void placeWindow(LinearLayout support){
        if(!inOrbit){gap(column,artGap());return;}
        if(observatory==null)observatory=new Observatory(this);
        observatory.updatePace();
        observatory.foreground(visible);
        int h=viewHeight();
        if(wide()){
            gap(column,Math.max(26,Math.min(158,h/7)));
            gap(support,Math.max(14,Math.min(86,h/12)));
            support.addView(observatory,-1,dp(Math.min(620,Math.max(235,Math.round(h*.60f)))));
        }else{
            int size=Math.min(368,Math.min(viewport()-32,Math.max(174,Math.round(h*.34f))));
            column.addView(observatory,-1,dp(Math.max(120,size)));
            gap(column,10);
        }
    }
    private void opening(){
        initPage();brand();
        LinearLayout support=split(.53f);
        placeWindow(support);adjustWidth();
        text(frosted(column),"Opening your office…",17,ink).setTextIsSelectable(false);
    }
    private void startDeviceOffice(){
        if(client!=null||pairing||permissionRequested)return;
        pairing=true;restoreAttempt=false;deferred=null;
        opening();
        DeviceOffice.start(this,(String baseURL,String token)->{
            if(isDestroyed()||isFinishing()||client!=null)return;
            pairing=false;
            if(baseURL==null||token==null||baseURL.isEmpty()||token.isEmpty()){
                pairForm("The built-in office couldn’t start. Try again or use a device link.");return;
            }
            try{
                if(!baseURL.matches("http://127[.]0[.]0[.]1:[0-9]{1,5}"))throw new IOException();
                OfficeClient local=new OfficeClient(baseURL,token,"");
                deviceOffice=true;
                connect(local,false);
            }catch(Exception failed){
                deviceOffice=false;pairForm("This device’s office could not start. Try again or pair another office.");
            }
        });
    }
    void pairForm(String issue){
        if(isDestroyed())return;
        String previous=addressField==null?"":addressField.getText().toString();
        String secretValue=tokenField==null?"":tokenField.getText().toString();
        String pin=pinField==null?"":pinField.getText().toString();
        boolean save=keepField==null||keepField.isChecked();
        initPage();backHandling();brand();
        LinearLayout support=split(.53f);
        placeWindow(support);
        adjustWidth();
        LinearLayout form=frosted(column);
        heading(form,"Open your office");
        if(!issue.isEmpty())text(form,issue,15,problem).setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        if(deferred!=null){
            button(form,"Allow local access",true,this::requestLAN);
            button(form,"App permissions",false,this::appPermissions);
            button(form,"Forget saved pairing",false,()->{deferred=null;disconnect("");});
        }
        button(form,"Use this device",deferred==null,this::startDeviceOffice);
        button(form,"Paste device link",false,links::paste);
        button(form,manualPairing?"Hide advanced options":"Advanced",false,()->{
            manualPairing=!manualPairing;
            if(!manualPairing&&tokenField!=null)tokenField.setText("");
            pairForm(issue);
        });
        if(!manualPairing)return;
        divider(form);
        text(form,"Use the address and token supplied by an office you trust.",15,muted).setTextIsSelectable(false);
        addressField=edit(form,"Office address · https://",previous,false);
        addressField.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
        tokenField=secret(form,"Device token");tokenField.setText(secretValue);
        pinField=edit(form,"Certificate fingerprint, if private",pin,false);
        pinField.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        addressField.setTag("office-origin");tokenField.setTag("office-token");pinField.setTag("office-pin");
        keepField=toggle(form,"Remember on this device",save);
        gap(form,8);
        Button open=button(form,"Open office",true,()->{
            if(pairing||permissionRequested)return;
            try {
                restoreAttempt=false;
                connect(new OfficeClient(value(addressField),value(tokenField),value(pinField)),keepField.isChecked());
            } catch(Exception e){toast(e.getMessage());}
        });
        open.setCompoundDrawablesRelative(null,null,glyph("arrow",onAccent,20),null);
        button(form,"How do I pair?",false,()->new AlertDialog.Builder(palette)
            .setTitle("Pair this device")
            .setMessage("From your host, open Settings and choose Devices. Grant this phone or tablet access to the rooms you need. Enter its HTTPS address, paste the issued token and check any private fingerprint with the owner. Remembered tokens are encrypted with Android Keystore.")
            .setPositiveButton("Got it",null).show());
    }
    void enterOfficeAddress(){
        manualPairing=true;
        disconnect("");
    }
    private boolean hasLAN(){
        return Build.VERSION.SDK_INT<37 || checkSelfPermission(NETWORK)==PackageManager.PERMISSION_GRANTED;
    }
    private void appPermissions(){
        startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.parse("package:"+getPackageName())));
    }
    private void requestLAN(){
        if(permissionRequested)return;
        if(hasLAN()){resumePairing();return;}
        permissionRequested=true;
        requestPermissions(new String[]{NETWORK},LOCAL);
    }
    private void resumePairing(){
        if(deferred!=null){
            OfficeClient next=deferred;
            boolean save=rememberDeferred;
            deferred=null;
            if(client==next){refresh();return;}
            connect(next,save);
        }
    }
    private void needAccess(OfficeClient candidate,boolean remember){
        pairing=false;deferred=candidate;rememberDeferred=remember;
        // Denial and revocation never trigger a loop of permission dialogs.
        if(restoreAttempt){
            pairForm("Grant nearby-device access to reopen the saved local office.");
            return;
        }
        new AlertDialog.Builder(palette).setTitle("Connect over your local network?")
            .setMessage("Android needs Nearby devices permission to reach "+candidate.origin+". Agency will connect to this host without scanning your network.")
            .setPositiveButton("Continue",(d,w)->requestLAN())
            .setNegativeButton("Cancel",(d,w)->deferred=null)
            .setOnCancelListener(d->deferred=null).show();
    }
    private boolean holdForAccess(){
        if(client==null||!nearbyClient||hasLAN())return false;
        deferred=client;rememberDeferred=false;
        online=false;feedback.offline();voice.close();ui.removeCallbacks(nextCheck);render(true);
        return true;
    }
    private void connect(OfficeClient candidate,boolean remember){
        if(pairing||client!=null)return;
        pairing=true;
        deferred=null;
        io.execute(()->{
            try{
                boolean nearby=!candidate.publicOnly&&Build.VERSION.SDK_INT>=37&&LocalAccess.nearby(candidate.origin);
                if(nearby&&!hasLAN()){
                    ui.post(()->{if(!isDestroyed())needAccess(candidate,remember);});return;
                }
                candidate.checkBeforeConnecting(()->{
                    if(nearby&&!hasLAN())throw new IOException("Enable local network access to reach this office.");
                });
                JSONObject device=candidate.request("me",null), snapshot=candidate.state(true);
                if(remember)candidate.remember(this);else OfficeClient.forget(this);
                ui.post(()->{
                    if(isDestroyed())return;
                    pairing=false;client=candidate;me=device;nearbyClient=nearby;online=true;apply(snapshot,true);
                    addressField=null;tokenField=null;pinField=null;keepField=null;manualPairing=false;
                    if(!owner() && !items(state,"rooms").isEmpty())allowedRoom=items(state,"rooms").get(0).optString("id");
                    applyIncomingLink(false);
                    if(!setup.offer())render(false);
                    scheduleRefresh();
                });
            }catch(Exception e){ui.post(()->{
                pairing=false;
                if(isDestroyed())return;
                boolean local=deviceOffice;deviceOffice=false;
                pairForm(local?"The local office didn’t respond. Try again or pair another office.":"Check the address, device token and fingerprint, then try again.");
            });}
        });
    }
    void linkOffice(OfficeClient authorized,boolean remember){
        if(pairing||permissionRequested)return;
        disconnect("");
        connect(authorized,remember);
    }
    void disconnect(String why){
        links.forget();notes.cancel();
        setup.reset();feedback.offline();feedback.quiet();voice.close();work.stop();pendingFile=null;ui.removeCallbacks(nextCheck);
        if(modal!=null)modal.dismiss();
        client=null;deferred=null;nearbyClient=false;restoreAttempt=false;deviceOffice=false;
        addressField=null;tokenField=null;pinField=null;keepField=null;
        state=json();me=json();recent.clear();pending.clear();history.clear();
        route="office";brief="";model="local";team="director";allowedRoom="";online=false;writing=false;checking=false;
        OfficeClient.forget(this);work.clear();settings.clear();pairForm(why);
    }
    void failed(Exception failure){
        if(failure instanceof OfficeClient.Failure && ((OfficeClient.Failure)failure).status==401) {
            disconnect("That pairing is no longer valid. Get a fresh token from the host.");
        } else toast(failure.getMessage()==null?"Office request failed.":failure.getMessage());
    }
    private void scheduleRefresh(){
        ui.removeCallbacks(nextCheck);
        if(visible&&client!=null&&(!nearbyClient||hasLAN()))ui.postDelayed(nextCheck,online?2500:6500);
    }
    private void refresh(){
        OfficeClient current=client;
        if(current==null||checking||!visible||holdForAccess())return;
        checking=true;
        io.execute(()->{
            try{
                JSONObject fresh=current.state(false);
                ui.post(()->{
                    if(isDestroyed()||client!=current)return;
                    checking=false;
                    boolean redraw=!online||fresh!=null;
                    online=true;
                    if(fresh!=null)apply(fresh,false);
                    else{
                        feedback.current();
                        if(redraw&&observatory!=null)observatory.updatePace();
                    }
                    if(redraw&&visible)render(true);
                    scheduleRefresh();
                });
            }catch(Exception e){
                ui.post(()->{
                    if(isDestroyed()||client!=current)return;
                    checking=false;
                    if(e instanceof OfficeClient.Failure&&((OfficeClient.Failure)e).status==401){failed(e);return;}
                    if(holdForAccess())return;
                    if(online){online=false;feedback.offline();voice.close();render(true);}
                    scheduleRefresh();
                });
            }
        });
    }
    void apply(JSONObject fresh,boolean first) {
        if(!first&&state.optLong("rev")>fresh.optLong("rev"))return;
        feedback.snapshot(state,fresh,first,this::notifyReview);
        String previous=state.optString("defaultModel","local");
        state=fresh;
        if(first||brief.trim().isEmpty()&&model.equals(previous))
            model=FirstRun.defaultProfile(models(),state.optString("defaultModel","local"));
        recent.clear();recent.addAll(items(state,"jobs"));
        recent.sort((a,b)->b.optString("updated").compareTo(a.optString("updated")));
        if(observatory!=null)observatory.updatePace();
        pending.clear();
        for(JSONObject d:items(state,"decisions")) if("pending".equals(d.optString("status"))) {
            pending.add(d.optString("id"));
        }
    }
    <T>void read(Request<T> task,Consumer<T> result){
        OfficeClient current=client;
        if(current==null||nearbyClient&&!hasLAN())return;
        long generation=page;
        io.execute(()->{
            try{
                T data=task.send(current);
                ui.post(()->{if(client==current&&!isDestroyed()&&generation==page)result.accept(data);});
            }catch(Exception e){ui.post(()->{if(client==current&&!isDestroyed())failed(e);});}
        });
    }
    void action(JSONObject value,Consumer<JSONObject> result){
        if(holdForAccess())return;
        if(!online||client==null){toast("Reconnect before sending. This action has not been queued.");return;}
        if(writing){toast("Waiting for the previous action");return;}
        writing=true;
        int session=feedback.session();
        OfficeClient current=client;
        io.execute(()->{
            try{
                JSONObject response=current.action(value);
                JSONObject after=null;
                try {after=current.state(true);} catch(Exception ignored){}
                JSONObject fresh=after;
                ui.post(()->{
                    if(isDestroyed()||current!=client)return;
                    writing=false;
                    feedback.accepted(value.optString("action"),response,session);
                    if(fresh!=null)apply(fresh,false);
                    else {online=false;feedback.offline();toast("Action accepted. Reconnect to inspect the latest state.");}
                    if(result!=null)result.accept(response);
                    if(visible&&client!=null)render(true);
                    scheduleRefresh();
                });
            }catch(Exception e){ui.post(()->{if(!isDestroyed()&&client==current){writing=false;failed(e);refresh();}});}
        });
    }
    private static final int SAVE_DOCUMENT = 17;
    private byte[] pendingFile;
    void save(String name,String type,byte[] data) {
        pendingFile=data;
        Intent save=new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType(type.split(";")[0]).putExtra(Intent.EXTRA_TITLE,new java.io.File(name).getName());
        try { startActivityForResult(save,SAVE_DOCUMENT); }
        catch (android.content.ActivityNotFoundException e) { pendingFile=null;toast("No document provider available."); }
    }
    @Override protected void onActivityResult(int request,int result,Intent intent) {
        super.onActivityResult(request,result,intent);
        if(request==FieldNotes.PICK){notes.result(result,intent);return;}
        if(request!=SAVE_DOCUMENT)return;
        byte[] bytes=pendingFile;pendingFile=null;
        if(result!=RESULT_OK||intent==null||intent.getData()==null||bytes==null)return;
        Uri destination=intent.getData();
        io.execute(()->{
            try (java.io.OutputStream stream=getContentResolver().openOutputStream(destination,"wt")) {
                if(stream==null)throw new IOException();
                stream.write(bytes);
                ui.post(()->toast("File saved."));
            } catch (Exception e) {ui.post(()->toast("The file could not be saved."));}
        });
    }
    private long page;
    void open(String next){
        if(!route.equals(next))history.push(route);
        route=next;page++;render(false);
    }
    void show(String next){
        history.clear();route=next;page++;render(false);
    }
    void redraw(){render(true);}
    void setupPage(String destination,boolean keepScroll){
        route=destination;page++;
        View focus=getCurrentFocus();
        if(focus instanceof EditText)focus.clearFocus();
        render(keepScroll);
    }
    private void initPage(){
        connection=null;tabs=null;
        if(observatory!=null&&observatory.getParent() instanceof ViewGroup)
            ((ViewGroup)observatory.getParent()).removeView(observatory);
        frame.removeAllViews();
        frame.setOrientation(rail()&&client!=null?LinearLayout.HORIZONTAL:LinearLayout.VERTICAL);
        boolean scene=client==null||route.equals("office")||setup.active()&&wide();
        inOrbit=scene&&Observatory.selected(this);
        coast.setVisibility(scene&&!inOrbit?View.VISIBLE:View.GONE);
        coast.wide(wide());
        if(inOrbit)frame.setBackground(cabin);
        else frame.setBackgroundColor(scene?0:paper);
        scroll=new ScrollView(palette);
        scroll.setFillViewport(true);scroll.setClipToPadding(false);scroll.setVerticalScrollBarEnabled(false);
        coast.setTranslationY(0);coast.setAlpha(1);
        if(scene)scroll.setOnScrollChangeListener((v,x,y,oldX,oldY)->{
            if(v!=scroll)return;
            if(inOrbit){if(observatory!=null)observatory.scrolled();return;}
            coast.setTranslationY(-Math.max(y,0)*.62f);
            coast.setAlpha(1f-Math.min(1f,Math.max(0f,y/(float)dp(335))));
        });
        content=new LinearLayout(this);content.setGravity(Gravity.TOP);
        int edge=dp(gutter());
        content.setPadding(edge,dp(rail()?18:8),edge,dp(28));
        column=vertical();content.addView(column,-1,-2);
        FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-1,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);
        scroll.addView(content,lp);
        if(rail()&&client!=null)frame.addView(scroll,new LinearLayout.LayoutParams(0,-1,1));
        else frame.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        adjustWidth();
    }
    LinearLayout split(float firstWeight){
        if(!wide())return column;
        column.setLayoutParams(new LinearLayout.LayoutParams(0,-2,firstWeight));
        LinearLayout support=vertical();
        LinearLayout.LayoutParams side=new LinearLayout.LayoutParams(0,-2,1f-firstWeight);
        side.setMarginStart(dp(sizeClass()==3?44:25));content.addView(support,side);
        return support;
    }
    private void adjustWidth(){
        if(content==null)return;
        FrameLayout.LayoutParams lp=(FrameLayout.LayoutParams)content.getLayoutParams();
        int max=content.getChildCount()>1||route.equals("office")?1400:800;
        int width=viewport()>(max+(rail()&&client!=null?92:0))?dp(max):-1;
        if(lp.width!=width){lp.width=width;content.setLayoutParams(lp);}
    }
    void brand(){
        LinearLayout head=row(column);
        TextView word=text(head,"Agency",28,dark?0xffffffff:0xff101114);
        word.setTextIsSelectable(false);
        word.setTypeface(getResources().getFont(R.font.agency_signature));
        word.setPadding(0,0,0,0);
        word.setLetterSpacing(0);word.setLineSpacing(0,1);
        word.setTextDirection(View.TEXT_DIRECTION_LTR);
        word.setContentDescription("Agency");
        word.setAccessibilityHeading(true);
        word.setSingleLine();flexible(word);
        if(setup.active()){
            Button later=button(head,setup.closeLabel(),false,setup::skip);
            later.setLayoutParams(new LinearLayout.LayoutParams(-2,-2));
        }else if(client!=null){
            TextView status=text(head,online?"Connected":"Offline",13,online?ok:problem);
            status.setTextIsSelectable(false);status.setGravity(Gravity.CENTER);
            status.setMinHeight(dp(48));status.setMinWidth(dp(48));
            status.setPadding(dp(8),0,dp(8),0);status.setTypeface(Typeface.create(Typeface.DEFAULT,560,false));
            status.setLayoutParams(new LinearLayout.LayoutParams(-2,-2));
            status.setBackground(pressed(dark?0xd2192123:0xeafff8ec,24,0x33389f95));
            status.setOnClickListener(v->{if(nearbyClient&&!hasLAN())requestLAN();else refresh();});
            status.setContentDescription(status.getText()+". Refresh office.");
            if(compactText()){
                status.setText(online?"●":"○");
                status.setTextSize(18);
            }
            connection=status;
        }
    }
    private void render(boolean keep){
        if(client==null||isDestroyed())return;
        if(keep&&!rebuilding&&getCurrentFocus() instanceof EditText&&(!nearbyClient||hasLAN())){
            if(connection!=null){
                connection.setText(online?"Connected":"Offline");
                connection.setTextColor(online?ok:problem);
                connection.setContentDescription(connection.getText()+". Refresh office.");
            }
            return;
        }
        int y=keep&&scroll!=null?scroll.getScrollY():0;
        work.stop();
        initPage();backHandling();
        if(!setup.active()&&(!history.isEmpty()||route.contains("/"))){
            LinearLayout bar=row(column);
            Button previous=button(bar,"Back",false,this::back);
            previous.setCompoundDrawablesRelative(glyph("back",relay,21),null,null,null);
            previous.setLayoutParams(new LinearLayout.LayoutParams(-2,-2));
        }
        if(!online){
            if(nearbyClient&&!hasLAN()){
                text(column,"Local access is off. Saved work is still visible.",14,problem);
                LinearLayout row=row(column);
                button(row,"Allow access",false,this::requestLAN);
                button(row,"App settings",false,this::appPermissions);
            }else text(column,"Offline · Showing the last update. Reconnect before making changes.",14,problem);
        }
        if(setup.active())setup.draw();
        else if(route.equals("office"))home();
        else if(route.equals("review"))work.review();
        else if(route.equals("teams"))work.teams();
        else if(route.equals("rooms"))work.rooms();
        else if(route.startsWith("room/"))work.room(route.substring(5));
        else if(route.startsWith("run/"))work.run(route.substring(4));
        else if(route.startsWith("team/"))work.team(route.substring(5));
        else settings.display(route);
        if(!setup.active())navigation();else frame.requestApplyInsets();
        adjustWidth();
        if(y>0){ScrollView saved=scroll;saved.post(()->saved.scrollTo(0,y));}
        if(!keep&&!inOrbit&&android.animation.ValueAnimator.areAnimatorsEnabled()){
            scroll.setAlpha(.7f);scroll.setTranslationY(dp(6));
            scroll.animate().alpha(1).translationY(0).setDuration(175)
                .setInterpolator(new android.view.animation.DecelerateInterpolator()).start();
        }
    }
    private void navigation(){
        tabs=new LinearLayout(this);tabs.setGravity(Gravity.CENTER);
        tabs.setBackgroundColor(dark?0xf01b201f:0xfafbf6ec);
        if(rail()){
            tabs.setOrientation(LinearLayout.VERTICAL);
            tabs.setPadding(dp(4),dp(12),dp(4),dp(12));
            ScrollView dock=new ScrollView(palette);dock.setFillViewport(true);dock.setVerticalScrollBarEnabled(false);
            dock.addView(tabs,-1,-2);
            frame.addView(dock,0,new LinearLayout.LayoutParams(dp(compactText()?104:88),-1));
        }else{
            tabs.setPadding(dp(5),dp(5),dp(5),dp(5));
            frame.addView(tabs,-1,-2);
        }
        nav("Office","office");nav("Rooms","rooms");nav("Teams","teams");
        nav("Review","review");nav("Settings","setup");
        frame.requestApplyInsets();
    }
    private void nav(String label,String key){
        boolean on=route.equals(key)
            ||key.equals("office")&&route.startsWith("run/")
            ||key.equals("rooms")&&route.startsWith("room/")
            ||key.equals("teams")&&route.startsWith("team/")
            ||key.equals("setup")&&!route.contains("/")&&!route.matches("office|rooms|teams|review");
        boolean count=key.equals("review")&&!pending.isEmpty();
        LinearLayout item=vertical();
        item.setGravity(Gravity.CENTER);item.setFocusable(true);item.setClickable(true);item.setSoundEffectsEnabled(false);
        item.setSelected(on);
        item.setContentDescription(count?label+", "+pending.size()+" pending":label);
        item.setTooltipText(item.getContentDescription());
        item.setPadding(0,dp(4),0,dp(4));item.setMinimumHeight(dp(rail()?75:64));
        item.setBackground(pressed(0,28,0x233ba1a3));
        item.setOnClickListener(v->{
            tactile(v,false);
            if(key.equals("setup")&&!on)open(key);
            else show(key);
        });
        item.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        item.setAccessibilityDelegate(new View.AccessibilityDelegate(){
            @Override public void onInitializeAccessibilityNodeInfo(View host,android.view.accessibility.AccessibilityNodeInfo node){
                super.onInitializeAccessibilityNodeInfo(host,node);
                node.setClassName(Button.class.getName());node.setSelected(host.isSelected());
            }
        });
        FrameLayout iconBox=new FrameLayout(this);
        if(on)iconBox.setBackground(surface(tint,17));
        ImageView icon=new ImageView(this);icon.setImageDrawable(glyph(key,on?relay:muted,23));
        iconBox.addView(icon,new FrameLayout.LayoutParams(dp(23),dp(23),Gravity.CENTER));
        if(count){
            TextView badge=new TextView(palette);badge.setGravity(Gravity.CENTER);badge.setTextSize(10);
            badge.setTextColor(onAccent);badge.setText(pending.size()>9?"9+":String.valueOf(pending.size()));
            badge.setBackground(surface(accent,12));badge.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            iconBox.addView(badge,new FrameLayout.LayoutParams(dp(19),dp(18),Gravity.TOP|Gravity.END));
        }
        item.addView(iconBox,dp(54),dp(32));
        TextView caption=text(item,label,12,on?ink:muted);
        caption.setPadding(0,dp(2),0,0);caption.setTextIsSelectable(false);caption.setGravity(Gravity.CENTER);
        caption.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        caption.setTypeface(Typeface.create(Typeface.DEFAULT,on?665:515,false));
        caption.setSingleLine();caption.setEllipsize(android.text.TextUtils.TruncateAt.END);
        if(!rail()&&compactText())caption.setVisibility(View.GONE);
        if(rail())tabs.addView(item,-1,-2);else tabs.addView(item,new LinearLayout.LayoutParams(0,-2,1));
    }
    private void selectTeam(String id){
        if(find("presets",id)==null){toast("This team isn’t available in the current office.");return;}
        if(id.equals(team))return;
        feedback.emit(StudioFeedback.Cue.SELECT,frame);
        team=id;
        int offset=scroll.getScrollY();
        render(false);
        ScrollView current=scroll;
        if(offset>0)current.post(()->current.scrollTo(0,offset));
    }
    private void allTeams(){
        choose("Choose a team",items(state,"presets"),value->selectTeam(value.optString("id")));
    }
    private void home(){
        if(find("presets",team)==null&&!items(state,"presets").isEmpty())team=items(state,"presets").get(0).optString("id");
        if(!FirstRun.contains(models(),model))model=FirstRun.defaultProfile(models(),state.optString("defaultModel","local"));
        LinearLayout support=split(inOrbit?.51f:.55f);
        brand();
        placeWindow(support);
        int station=DeskHardware.station(team);
        String teamName=DeskHardware.name(team,name("presets",team));
        LinearLayout desk=frosted(column);
        int pad=dp(viewport()<=345?8:wide()?14:10);
        desk.setPadding(pad,pad,pad,dp(12));
        desk.setElevation(dp(5));
        LinearLayout console=row(desk);
        console.setBaselineAligned(false);
        LinearLayout page=vertical();
        console.addView(page,new LinearLayout.LayoutParams(0,-2,1));
        page.setPadding(dp(10),dp(3),dp(9),dp(3));
        GradientDrawable sheet=surface(dark?0xef151b1e:0xe9fffef9,18);
        sheet.setStroke(dp(1),dark?0x54778185:0x40747168);
        page.setBackground(sheet);

        LinearLayout title=row(page);
        Button header=button(title,teamName,false,this::allTeams);
        header.setTypeface(Typeface.create(Typeface.DEFAULT,630,false));
        header.setTextColor(ink);header.setTextSize(wide()?15:14);
        header.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
        header.setPadding(0,0,0,0);
        header.setCompoundDrawablePadding(dp(5));
        header.setCompoundDrawablesRelative(DeskHardware.display(this,station),null,glyph("down",muted,16),null);
        header.setContentDescription(teamName+". Choose a team.");
        Button info=button(title,"",false,()->open("team/"+team));
        info.setLayoutParams(new LinearLayout.LayoutParams(dp(48),dp(48)));
        info.setPadding(dp(14),0,dp(14),0);
        info.setCompoundDrawablesRelative(glyph("info",muted,20),null,null,null);
        info.setContentDescription("Inspect "+teamName+" and its permissions");
        info.setTooltipText("Inspect team");
        EditText prompt=edit(page,DeskHardware.prompt(team),brief,true);
        prompt.setTextSize(wide()?23:20);
        prompt.setMinLines(2);prompt.setMaxLines(7);
        prompt.setMinHeight(dp(wide()?104:84));
        prompt.setGravity(Gravity.TOP|Gravity.START);
        prompt.setBackground(null);
        prompt.setPadding(dp(2),dp(6),dp(2),dp(7));
        prompt.setLineSpacing(dp(2),1);
        prompt.setLetterSpacing(-.023f);
        prompt.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_CAP_SENTENCES|InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        prompt.setContentDescription("Assignment brief");prompt.setTag("office-brief");
        observe(prompt,s->brief=s);
        prompt.setOnFocusChangeListener((v,on)->sheet.setStroke(dp(on?2:1),on?relay:rule));

        LinearLayout controls=row(page);
        Button chosen=button(controls,name("profiles",model),false,()->choose("Reason with",models(),value->{model=value.optString("id");render(false);}));
        chosen.setTextColor(muted);chosen.setTextSize(14);
        chosen.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);chosen.setPadding(dp(2),0,dp(5),0);
        chosen.setMaxLines(2);chosen.setEllipsize(android.text.TextUtils.TruncateAt.END);
        chosen.setCompoundDrawablesRelative(glyph("setup",muted,17),null,glyph("down",muted,16),null);
        chosen.setContentDescription("Reasoning model, "+chosen.getText()+". Change model.");
        notes.draw(controls);

        LinearLayout rail=vertical();
        int width=dp(wide()?76:compactText()?66:60);
        LinearLayout.LayoutParams channel=new LinearLayout.LayoutParams(width,-1);
        channel.setMarginStart(dp(wide()?12:7));
        console.addView(rail,channel);
        rail.setGravity(Gravity.CENTER_HORIZONTAL);
        Button phone=phoneButton(rail,width,()->voice.dial(allowedRoom,brief));
        voice.homeKey(phone);
        phone.setTooltipText("Call Director. Hold for text and voice settings.");
        phone.setOnLongClickListener(v->{voice.open(allowedRoom,"",brief);return true;});
        phone.setAccessibilityDelegate(new View.AccessibilityDelegate(){
            @Override public void onInitializeAccessibilityNodeInfo(View host,android.view.accessibility.AccessibilityNodeInfo info){
                super.onInitializeAccessibilityNodeInfo(host,info);
                info.addAction(new android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(
                        android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK,"Call Director. Tap the floating ribbon to stop"));
                info.addAction(new android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(
                        android.view.accessibility.AccessibilityNodeInfo.ACTION_LONG_CLICK,"Open text, transcript and voice settings"));
            }
        });
        phone.setOnKeyListener((v,key,event)->{
            if(key!=android.view.KeyEvent.KEYCODE_F10||!event.isShiftPressed())return false;
            if(event.getAction()==android.view.KeyEvent.ACTION_UP)phone.performLongClick();
            return true;
        });
        rail.addView(new DeskHardware.Grille(this),new LinearLayout.LayoutParams(-1,0,1));
        Runnable assign=()->{
            if(brief.trim().isEmpty()){prompt.setError("Describe the outcome");prompt.requestFocus();return;}
            if(!owner()&&allowedRoom.isEmpty()){toast("Choose a room");return;}
            prompt.clearFocus();
            String copy=brief.trim();
            providerConsent(model,()->action(json("action","run","preset",team,"model",model,"brief",copy,"room",owner()?null:allowedRoom),reply->{
                if(brief.trim().equals(copy)){brief="";model=FirstRun.defaultProfile(models(),state.optString("defaultModel","local"));}
                open("run/"+reply.optString("id"));
            }));
        };
        Button go=button(rail,"Go",true,assign);
        go.setTextColor(0xff311906);go.setTextSize(wide()?17:15);
        go.setTypeface(Typeface.create(Typeface.DEFAULT,730,false));
        go.setPadding(dp(7),0,dp(7),0);
        go.setMinHeight(dp(48));go.setMinWidth(dp(48));
        go.setBackground(new DeskHardware.Amber(this));
        go.setCompoundDrawablePadding(dp(1));
        go.setCompoundDrawablesRelative(null,null,compactText()?null:glyph("arrow",0xff311906,17),null);
        go.setLayoutParams(new LinearLayout.LayoutParams(width,width));
        go.setContentDescription("Go. Assign to "+teamName);
        prompt.setOnKeyListener((v,key,event)->{
            if(key!=android.view.KeyEvent.KEYCODE_ENTER||!event.isCtrlPressed())return false;
            if(event.getAction()==android.view.KeyEvent.ACTION_UP)go.performClick();return true;
        });
        if(!owner())button(desk,"Room · "+name("rooms",allowedRoom),false,()->choose("Work in",items(state,"rooms"),value->{allowedRoom=value.optString("id");render(false);}));
        gap(desk,7);
        DeskHardware.Bank bank=new DeskHardware.Bank(this,station,index->{
            if(index==5){allTeams();return;}
            selectTeam(DeskHardware.IDS[index]);
        });
        desk.addView(bank,-1,-2);
        JSONObject current=find("presets",team);
        if(current!=null){
            TextView summary=text(desk,current.optString("summary"),13,ink);
            summary.setTextIsSelectable(false);summary.setGravity(Gravity.CENTER);
            summary.setPadding(dp(3),dp(6),dp(3),dp(2));
            String access=joined(current.optJSONArray("access"));
            if(!access.isEmpty()){
                TextView note=text(desk,"Access · "+access,12,muted);
                note.setTextIsSelectable(false);note.setGravity(Gravity.CENTER);
                note.setPadding(dp(3),dp(2),dp(3),0);
            }
        }
        if(!pending.isEmpty()){
            gap(column,10);
            button(column,pending.size()+" waiting for you",true,()->show("review"));
        }
        if(!recent.isEmpty()){
            LinearLayout jobs=column;
            if(wide()){
                gap(column,16);
                jobs=frosted(column);
            }
            heading(jobs,"Recent work");gap(jobs,5);
            for(JSONObject job:recent)work.jobRow(jobs,job);
        }
    }
    private void notifyReview(String id) {
        if(!getPreferences(MODE_PRIVATE).getBoolean("notifications",false))return;
        if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED)return;
        NotificationManager nm=getSystemService(NotificationManager.class);
        // Foreground review sound and vibration are handled once above.
        // Android keeps any existing per-channel preferences the owner set.
        NotificationChannel requests=new NotificationChannel(channel,"Review requests",NotificationManager.IMPORTANCE_LOW);
        requests.setSound(null,null);requests.enableVibration(false);
        nm.createNotificationChannel(requests);
        Intent i=new Intent(this,MainActivity.class).putExtra("show","review").addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent open=PendingIntent.getActivity(this,0,i,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
        nm.notify(id.hashCode(),new Notification.Builder(this,channel).setSmallIcon(R.drawable.alert)
                .setContentTitle("Agency needs your decision").setContentText("Review the proposed change.").setContentIntent(open).setAutoCancel(true).build());
    }
    void alerts(boolean enable){
        getPreferences(MODE_PRIVATE).edit().putBoolean("notifications",enable).apply();
        if(enable&&Build.VERSION.SDK_INT>=33) requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},NOTIFY);
    }
    @Override protected void onNewIntent(Intent intent){
        super.onNewIntent(intent);
        setIntent(intent);
        rememberLink(intent==null?null:intent.getData());
        if(client!=null){
            applyIncomingLink(!setup.active());
            if(!setup.active())render(false);
        }
    }
    static String teamId(Uri incoming){
        if(incoming==null||!"agency".equals(incoming.getScheme())||!"team".equals(incoming.getHost()))return "";
        String id=incoming.getLastPathSegment();
        return id!=null&&id.matches("[A-Za-z0-9._-]{1,64}")?id:"";
    }
    private void rememberLink(Uri incoming){
        link=incoming;
        String id=teamId(incoming);
        if(!id.isEmpty())getPreferences(MODE_PRIVATE).edit().putString(PENDING_TEAM,id).apply();
    }
    void applyIncomingLink(boolean openOffice){
        if(client==null)return;
        String pending=teamId(link);
        if(pending.isEmpty())pending=getPreferences(MODE_PRIVATE).getString(PENDING_TEAM,"");
        if(!pending.isEmpty()&&find("presets",pending)!=null){
            team=pending;route="office";
            getPreferences(MODE_PRIVATE).edit().remove(PENDING_TEAM).apply();
            link=null;
            if(openOffice)show("office");
            return;
        }
        if(link!=null&&"agency".equals(link.getScheme())&&link.getLastPathSegment()!=null){
            String id=link.getLastPathSegment();
            if("room".equals(link.getHost())&&find("rooms",id)!=null)route="room/"+id;
            else if("run".equals(link.getHost())&&find("jobs",id)!=null)route="run/"+id;
            link=null;
        }
    }
    @Override public void onRequestPermissionsResult(int code,String[] names,int[] results){
        super.onRequestPermissionsResult(code,names,results);
        boolean granted=results.length>0&&results[0]==PackageManager.PERMISSION_GRANTED;
        if(code==LOCAL){
            permissionRequested=false;
            if(granted){resumePairing();}
            else if(client==null)pairForm("Nearby devices access is off. Allow it to connect to this local office, or use a public HTTPS host.");
            else holdForAccess();
            return;
        }
        if(code==NOTIFY&&!granted){alerts(false);toast("Notifications remain off");redraw();}
        if(code==Director.MIC)voice.permission(granted);
        if(code==OfficeLinks.LAN)links.permission(granted);
    }
}
