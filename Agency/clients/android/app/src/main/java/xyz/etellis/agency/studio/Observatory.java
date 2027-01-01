package xyz.etellis.agency.studio;

import android.animation.ValueAnimator;
import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.ContentObserver;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.RadialGradient;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.SweepGradient;
import android.graphics.drawable.Drawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.Button;

import java.util.Random;
import java.util.List;
import org.json.JSONObject;

/** One fixed optical window. Only travel speed follows the authorized office snapshot. */
final class Observatory extends View {
    private static final String WINDOW="officeWindow", PAUSED="orbitPaused";
    static boolean selected(Activity a){
        return !"coast".equals(a.getPreferences(Context.MODE_PRIVATE).getString(WINDOW,"observatory"));
    }
    static void choose(Activity a,boolean space){
        a.getPreferences(Context.MODE_PRIVATE).edit().putString(WINDOW,space?"observatory":"coast").apply();
    }

    static final class Wall extends Drawable {
        private final boolean dark;
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        private Shader surface,grain;
        Wall(boolean dark){
            this.dark=dark;
            grain=OfficeFinish.powder();
        }
        @Override protected void onBoundsChange(Rect r){
            if(r.isEmpty())return;
            surface=new LinearGradient(0,0,r.width()*.65f,r.height(),
                dark?new int[]{0xff323739,0xff22282a,0xff161a1e}:
                        new int[]{0xfffbfaf5,0xffeeeee9,0xffd9dcd9},null,Shader.TileMode.CLAMP);
        }
        @Override public void draw(Canvas c){
            paint.setShader(surface);paint.setAlpha(255);c.drawRect(getBounds(),paint);
            paint.setShader(grain);paint.setAlpha(172);c.drawRect(getBounds(),paint);
        }
        @Override public void setAlpha(int a){paint.setAlpha(a);invalidateSelf();}
        @Override public void setColorFilter(ColorFilter f){paint.setColorFilter(f);invalidateSelf();}
        @Override public int getOpacity(){return PixelFormat.OPAQUE;}
    }

    // A hundred columns puts both sides of the 8% dissolve precisely on mesh vertices.
    private static final int COLS=100, ROWS=36;
    static final double STEP=.92, LOOP=3*STEP, HALF_HEIGHT=.4;
    private static final double HALF_WIDTH=HALF_HEIGHT/3;
    private static final float STAR_PERIOD=2.72f;
    private static final int NEAR=36, FAR=94;
    private static final long FRAME_MS=42;
    private final MainActivity office;
    private final PowerManager power;
    private final Bitmap[] panorama=new Bitmap[3];
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final Paint sky=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final Path aperture=new Path();
    private final RectF glintRing=new RectF();
    private final Rect visible=new Rect();
    private final float[] grid=new float[(COLS+1)*(ROWS+1)*2];
    private final int[] feather=new int[(COLS+1)*(ROWS+1)];
    private final float[] stars=new float[(NEAR+FAR)*2],screen=new float[stars.length];
    private float cx,cy,radius;
    private Shader bevel,shade,ring,glass,gasket;
    private boolean dark,attached,paused,foreground,visibleInTree,limited;
    private long last;
    private double time, speed=.55, targetSpeed=.55;
    private final double[] position=new double[3];
    private final Runnable tick=()->{
        if(canTurn()&&getLocalVisibleRect(visible))invalidate();
        else last=0;
    };
    private final BroadcastReceiver battery=new BroadcastReceiver(){
        @Override public void onReceive(Context context,Intent intent){refreshMotion();}
    };
    private final ContentObserver motion=new ContentObserver(new Handler(Looper.getMainLooper())){
        @Override public void onChange(boolean selfChange){refreshMotion();}
    };

    Observatory(MainActivity office){
        super(office);
        this.office=office;
        dark=office.dark;
        power=office.getSystemService(PowerManager.class);
        paused=office.getPreferences(Context.MODE_PRIVATE).getBoolean(PAUSED,false);
        BitmapFactory.Options decode=new BitmapFactory.Options();
        decode.inScaled=false;
        panorama[0]=BitmapFactory.decodeResource(getResources(),R.drawable.agency_orbit,decode);
        panorama[1]=BitmapFactory.decodeResource(getResources(),R.drawable.agency_reach,decode);
        panorama[2]=BitmapFactory.decodeResource(getResources(),R.drawable.agency_veil,decode);
        for(int y=0;y<=ROWS;y++){
            for(int x=0;x<=COLS;x++){
                int alpha=Math.round(255*seamAlpha(x/(float)COLS));
                feather[y*(COLS+1)+x]=(alpha<<24)|0x00ffffff;
            }
        }
        Random random=new Random(0x4147454e43594cL);
        for(int i=0;i<stars.length;i++)stars[i]=(random.nextFloat()-.5f)*2.72f;
        setFocusable(true);setClickable(true);setSoundEffectsEnabled(false);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        setOnClickListener(v->{
            if(limited)return;
            paused=!paused;
            office.getPreferences(Context.MODE_PRIVATE).edit().putBoolean(PAUSED,paused).apply();
            office.tactile(v,false);
            refreshMotion();
        });
        refreshMotion();
    }

    void foreground(boolean active){
        foreground=active;
        refreshMotion();
    }
    void appearance(boolean night){
        if(night==dark)return;
        dark=night;optics();invalidate();
    }
    void scrolled(){
        if(!canTurn())return;
        if(!getLocalVisibleRect(visible)){removeCallbacks(tick);last=0;}
        else if(last==0)invalidate();
    }
    private boolean canTurn(){
        return attached&&foreground&&visibleInTree&&hasWindowFocus()&&!paused&&!limited;
    }
    private void refreshMotion(){
        limited=!ValueAnimator.areAnimatorsEnabled()||power!=null&&power.isPowerSaveMode();
        removeCallbacks(tick);last=0;
        String description=limited?"Observatory. Motion disabled by the device.":paused?
                "Observatory. Resume orbit.":"Observatory. Pause orbit.";
        if(!description.contentEquals(getContentDescription()==null?"":getContentDescription()))
            setContentDescription(description);
        setClickable(!limited);
        invalidate();
    }
    @Override protected void onAttachedToWindow(){
        super.onAttachedToWindow();attached=true;
        IntentFilter filter=new IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED);
        if(Build.VERSION.SDK_INT>=33)getContext().registerReceiver(battery,filter,Context.RECEIVER_NOT_EXPORTED);
        else getContext().registerReceiver(battery,filter);
        getContext().getContentResolver().registerContentObserver(
                android.provider.Settings.Global.getUriFor(android.provider.Settings.Global.ANIMATOR_DURATION_SCALE),false,motion);
        refreshMotion();
    }
    @Override protected void onDetachedFromWindow(){
        attached=false;last=0;removeCallbacks(tick);
        getContext().unregisterReceiver(battery);
        getContext().getContentResolver().unregisterContentObserver(motion);
        super.onDetachedFromWindow();
    }
    @Override public void onWindowFocusChanged(boolean focus){
        super.onWindowFocusChanged(focus);refreshMotion();
    }
    @Override public void onVisibilityAggregated(boolean shown){
        super.onVisibilityAggregated(shown);
        visibleInTree=shown;refreshMotion();
    }
    @Override public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info){
        super.onInitializeAccessibilityNodeInfo(info);
        if(!limited)info.setClassName(Button.class.getName());
    }
    @Override public boolean onTouchEvent(android.view.MotionEvent event){
        if(event.getActionMasked()==android.view.MotionEvent.ACTION_DOWN&&
                Math.hypot(event.getX()-cx,event.getY()-cy)>1.11f*radius)return false;
        // Keep the native tap semantics. Scrolling the page never steers the sky.
        return super.onTouchEvent(event);
    }

    @Override protected void onSizeChanged(int w,int h,int oldW,int oldH){
        cx=w*.5f;cy=h*.49f;radius=Math.min(w,h)*.418f;
        optics();
    }
    private void optics(){
        if(radius<=0)return;
        float r=radius;
        aperture.rewind();
        aperture.addCircle(cx,cy,r,Path.Direction.CW);
        glintRing.set(cx-r*.967f,cy-r*.967f,cx+r*.967f,cy+r*.967f);
        shade=new RadialGradient(cx,cy+r*.032f,r*1.17f,
                new int[]{0x00000000,dark?0xd004060a:0x69222930,0x00212831},
                new float[]{0,.92f,1},Shader.TileMode.CLAMP);
        bevel=new SweepGradient(cx,cy,dark?
                new int[]{0xff48545e,0xff121920,0xff5f6f77,0xff303942,0xff869597,0xff292c31,0xff48545e}:
                new int[]{0xffa4a7a5,0xff747a7d,0xfffbfaf5,0xffc7c9c8,0xffffffff,0xff919899,0xffa4a7a5},
                new float[]{0,.16f,.32f,.48f,.65f,.84f,1});
        ring=new LinearGradient(cx,cy-r,cx,cy+r,dark?
                new int[]{0xff161c23,0xff44505b,0xff222731,0xff77818b}:
                new int[]{0xff92979b,0xffc3c8ca,0xffe4e4e0,0xfffcfbf6},
                new float[]{0,.32f,.76f,1},Shader.TileMode.CLAMP);
        gasket=new RadialGradient(cx,cy,r*1.043f,
                new int[]{0xff05070b,0xff080b0e,0xff35393d,0xff0b0e13},
                new float[]{0,.97f,.991f,1},Shader.TileMode.CLAMP);
        glass=new RadialGradient(cx,cy,r,
                new int[]{0x00000000,0x00000000,0x24020514,0x46142439,0x7776dcef,0x87010810},
                new float[]{0,.72f,.896f,.958f,.982f,1},Shader.TileMode.CLAMP);
    }

    private void disk(Canvas c,Shader material,float size){
        paint.setStyle(Paint.Style.FILL);paint.setShader(material);paint.setAlpha(255);
        c.drawCircle(cx,cy,radius*size,paint);
    }
    // Input is the client's existing per-device newest-first job projection.
    static double pace(boolean online,List<JSONObject> recent){
        if(!online)return .24;
        boolean waiting=false;
        for(int i=0;i<recent.size();i++){
            JSONObject job=recent.get(i);
            switch(job.optString("status")){
                case "running":
                    double progress=Math.max(0,Math.min(100,job.optInt("progress")))/100.0;
                    return .9+2.45*progress*progress;
                case "queued":case "paused":case "waiting":
                    waiting=true;break;
            }
        }
        return waiting?.24:.55;
    }
    void updatePace(){
        targetSpeed=pace(office.online,office.recent);
    }
    static float seamAlpha(float horizontal){
        float t=Math.min(1,Math.max(0,horizontal/.08f));
        return t*t*(3-2*t);
    }
    static double wrap(double value,double period){
        return value-Math.floor(value/period)*period;
    }
    // Keep time unwrapped. Sky panels, near stars, and distant stars wrap in
    // their own coordinate systems, independently of the ship's attitude.
    static void course(double t,double[] p){
        p[0]=.163+.0045*t+.007*Math.sin(.23*t)+.0025*Math.sin(.61*t);
        p[1]=.524+.057*Math.sin(.151*t-.18)+.011*Math.sin(.53*t);
        p[2]=.15*Math.sin(.128*t-.52)+.024*Math.sin(.47*t)+.007*Math.sin(.97*t);
    }
    private void advance(long now){
        if(last>0){
            double dt=Math.min(.125,(now-last)/1000d);
            double demand=office.online?targetSpeed:.24;
            // Exact integral of an exponentially easing speed, in seconds.
            double delta=(speed-demand)*(1-Math.exp(-dt/.85));
            time+=demand*dt+.85*delta;
            speed-=delta;
        }
        last=now;
    }
    static float refraction(float x,float y){
        float r2=Math.min(1,x*x+y*y);
        // Center magnification compresses the profile at the rim. Unit radius
        // stays exactly on the aperture, even at maximum pitch and roll.
        return 1+.075f*(1-r2*r2*r2);
    }
    private void projectSky(Canvas c,double center,double latitude){
        double x0=wrap(center,LOOP);
        int first=(int)Math.floor((x0-HALF_WIDTH-.08)/STEP);
        int finalPanel=(int)Math.floor((x0+HALF_WIDTH)/STEP);
        for(int panel=first;panel<=finalPanel;panel++){
            int index=Math.floorMod(panel,panorama.length);
            float left=(float)((panel*STEP-x0)/HALF_WIDTH);
            int cursor=0;
            for(int j=0;j<=ROWS;j++){
                float y=(float)((j/(double)ROWS-latitude)/HALF_HEIGHT);
                for(int i=0;i<=COLS;i++){
                    float x=left+i*(float)(1/(COLS*HALF_WIDTH));
                    float magnification=radius*refraction(x,y);
                    grid[cursor++]=x*magnification;
                    grid[cursor++]=y*magnification;
                }
            }
            // Earlier panels remain opaque on their trailing edges. The next
            // panel blends over that full coverage instead of fading to black.
            c.drawBitmapMesh(panorama[index],COLS,ROWS,grid,0,panel==first?null:feather,0,sky);
        }
    }
    private float projectStars(Canvas c,double dx,double dy,double bank){
        float ref=0;
        float cos=(float)Math.cos(bank),sin=(float)Math.sin(bank);
        for(int i=0;i<stars.length;i+=2){
            double parallax=i<NEAR*2?1.66:.57;
            float x=(float)wrap(stars[i]-dx*parallax+STAR_PERIOD*.5,STAR_PERIOD)-STAR_PERIOD*.5f;
            float y=(float)wrap(stars[i+1]-dy*parallax+STAR_PERIOD*.5,STAR_PERIOD)-STAR_PERIOD*.5f;
            float s=refraction(x,y);
            x*=s;y*=s;
            screen[i]=x*radius;screen[i+1]=y*radius;
            // Evaluate incidence on the fixed bezel after the sky has banked.
            float sx=cos*x-sin*y+.57f,sy=sin*x+cos*y+.76f;
            ref=Math.max(ref,1-(sx*sx+sy*sy)*22);
        }
        paint.setShader(null);paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setColor(0xaed3eaff);
        paint.setStrokeWidth(Math.max(1f,radius*.0044f));
        c.drawPoints(screen,NEAR*2,FAR*2,paint);
        paint.setColor(0xe8fff5d8);
        paint.setStrokeWidth(Math.max(1.4f,radius*.0064f));
        c.drawPoints(screen,0,NEAR*2,paint);
        return ref;
    }
    @Override protected void onDraw(Canvas c){
        super.onDraw(c);
        if(radius<=0||panorama[0]==null||panorama[1]==null||panorama[2]==null)return;
        boolean animate=canTurn()&&getLocalVisibleRect(visible);
        if(animate)advance(SystemClock.uptimeMillis());else last=0;
        course(time,position);
        disk(c,shade,1.17f);
        disk(c,ring,1.108f);
        disk(c,bevel,1.095f);
        disk(c,ring,1.055f);
        disk(c,gasket,1.043f);
        int saved=c.save();
        c.clipPath(aperture);
        int skyLayer=c.save();
        c.translate(cx,cy);
        c.rotate((float)Math.toDegrees(position[2]));
        projectSky(c,position[0],position[1]);
        float light=projectStars(c,(position[0]-.163)/HALF_WIDTH,(position[1]-.524)/HALF_HEIGHT,position[2]);
        c.restoreToCount(skyLayer);
        float glint=(float)(position[2]*32+Math.sin(time*.113)*4);
        disk(c,glass,1);
        paint.setShader(null);paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setColor(0xffffffff);
        paint.setAlpha(38+Math.round(light*71));paint.setStrokeWidth(radius*.013f);
        c.drawArc(glintRing,201+glint*.45f,75,false,paint);
        paint.setAlpha(72+Math.round(light*140));paint.setStrokeWidth(radius*.005f);
        c.drawArc(glintRing,226+glint,18+15*light,false,paint);
        paint.setColor(0x4cacd9f3);paint.setStrokeWidth(radius*.008f);
        c.drawArc(glintRing,30-glint*.7f,39,false,paint);
        c.restoreToCount(saved);
        if(isFocused()&&!isInTouchMode()){
            paint.setColor(dark?0xff8cdbd8:0xff115e69);paint.setStrokeWidth(office.dp(2));
            c.drawCircle(cx,cy,radius*1.13f,paint);
        }
        removeCallbacks(tick);
        if(animate)postDelayed(tick,FRAME_MS);
    }
}
