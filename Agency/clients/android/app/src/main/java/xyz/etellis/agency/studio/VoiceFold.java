package xyz.etellis.agency.studio;

import android.animation.ValueAnimator;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.graphics.Rect;
import android.os.SystemClock;
import android.view.MotionEvent;
import android.view.View;

/** One continuous silk ribbon. Only real mic or playback callbacks drive motion. */
final class VoiceFold extends View {
    private static final double TAU=Math.PI*2;
    private static final int COLUMNS=182, FACE=10, ROUND=8;
    private static final int HALF=FACE+ROUND, RING=2*HALF, VERTICES=COLUMNS*RING;
    private static final double THICKNESS=.073;
    private static final int[][] RAMP={
        {24,34,40},{36,74,92},{170,189,199},{233,236,233},
        {108,149,160},{51,85,110},{24,34,40}
    };
    private static final int FRAME_MS=34, STALE_MS=140;
    private final boolean dark;
    private final float density;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.DITHER_FLAG);
    private final Paint material=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.DITHER_FLAG);
    private final Shader shadow;
    private final Rect visible=new Rect();
    // One closed, indexed surface. All buffers are reused, including the
    // reverse side and edge. No screen-space strokes or independent cells.
    private final float[] points=new float[VERTICES*2];
    private final int[] colors=new int[VERTICES];
    private final short[] triangles=new short[VERTICES*6];
    private final double[] depth=new double[COLUMNS],point=new double[3];
    private final int[] order=new int[COLUMNS];
    private final double[] face=new double[RING],across=new double[RING],height=new double[RING];
    private final double[] normalV=new double[RING],normalZ=new double[RING];
    private final Section section=new Section();
    private double wantedInput,wantedOutput,input,output,phase;
    private long inputAt,outputAt,lastFrame,speakingSince;
    private boolean spoken,measured,foreground,aggregated,posted,listening;
    private double lift,velocity,overlap,paintedOverlap;
    private float fromX,fromY,rimRadius;
    private final double[] rolledX=new double[RING],rolledZ=new double[RING];
    private boolean floating;
    private double paintedInput,paintedOutput,paintedPhase,paintedLift=-1;
    private int triangleCount;
    private final Paint resolve=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final Rect destination=new Rect();
    private Bitmap buffer;
    private Canvas samples;
    private final Runnable next=()->{
        posted=false;
        if(canMove()&&getLocalVisibleRect(visible))invalidate();
        else park();
    };

    VoiceFold(MainActivity activity){
        super(activity);
        dark=activity.dark;
        density=activity.getResources().getDisplayMetrics().density;
        paint.setColor(Color.WHITE);
        makeProfile();
        for(int j=0;j<RING;j++){
            double angle=Math.PI+j*TAU/RING;
            rolledX[j]=Math.cos(angle);rolledZ[j]=Math.sin(angle);
        }
        rimRadius=density*28;
        shadow=new RadialGradient(0,0,1,new int[]{0xff080b14,0x900c1023,0x00071123},
                new float[]{0,.42f,1},Shader.TileMode.CLAMP);
        material.setShader(shadow);
        setFocusableInTouchMode(true);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
        setContentDescription("Stop voice and return to Director");
        setSaveEnabled(false);
    }

    @Override public CharSequence getAccessibilityClassName(){
        return android.widget.Button.class.getName();
    }

    void anchor(float x,float y,float diameter){
        fromX=x;fromY=y;
        rimRadius=diameter*VoiceKey.RADIUS/64;
        invalidate();
    }
    void flying(boolean active){
        floating=active;
        describe();
        if(!active)wantedInput=wantedOutput=overlap=0;
        requestFrame();
    }
    private void describe(){
        String action=listening&&spoken?"Listening and speaking. ":listening?"Listening. ":spoken?"Speaking. ":"";
        String label=action+"Stop voice and return to Director";
        if(!label.contentEquals(getContentDescription()))setContentDescription(label);
    }
    @Override public boolean onTouchEvent(MotionEvent event){
        if(floating&&event.getActionMasked()==MotionEvent.ACTION_DOWN){
            // Only the floating object and a finger-sized margin take taps.
            // The rest of the office remains interactive without a scrim.
            float scale=(float)blend(rimRadius,Math.min(getWidth()*.26f,getHeight()*.398f),lift);
            if(Math.abs(event.getX()-getWidth()*.5f)>1.82f*scale+12*density||
                    Math.abs(event.getY()-getHeight()*.48f)>1.13f*scale+12*density)return false;
        }
        return super.onTouchEvent(event);
    }

    void listening(boolean active){
        listening=active;
        if(!active)wantedInput=overlap=0;
        describe();
        requestFrame();
    }
    void input(float level){
        if(!canMove())return;
        wantedInput=Float.isFinite(level)?clamp(level):0;
        inputAt=SystemClock.uptimeMillis();
        requestFrame();
    }
    void output(float level){
        if(!Float.isFinite(level)||!canMove())return;
        wantedOutput=clamp(level);
        outputAt=SystemClock.uptimeMillis();
        measured=true;
        requestFrame();
    }
    void speaking(boolean active){
        spoken=active;
        measured=false;
        speakingSince=SystemClock.uptimeMillis();
        wantedOutput=overlap=0;
        describe();
        requestFrame();
    }
    // Audio and its callbacks stop synchronously. Only the visual landing
    // continues, so interrupt and dismissal never wait for an animation.
    void clear(){
        wantedInput=wantedOutput=input=output=overlap=0;
        spoken=measured=listening=false;
        speakingSince=inputAt=outputAt=0;
        describe();
        if(canMove()&&lift>0)requestFrame();
        else{park();invalidate();}
    }
    // A foreground dialog can be briefly covered or scrolled. Discard the
    // samples and pending frame, but let Director own the actual mic state.
    private void park(){
        removeCallbacks(next);
        posted=false;
        lift=velocity=0;
        input=output=wantedInput=wantedOutput=phase=overlap=0;
        lastFrame=inputAt=outputAt=0;
    }
    private boolean canMove(){
        return aggregated&&foreground&&isAttachedToWindow()&&ValueAnimator.areAnimatorsEnabled();
    }
    private boolean elevated(){
        return floating;
    }
    private void requestFrame(){
        if(posted||!isAttachedToWindow())return;
        if(!ValueAnimator.areAnimatorsEnabled()){
            // With system motion off the control changes between two still poses.
            double target=floating?1:0;
            if(lift!=target){lift=target;invalidate();}
            return;
        }
        if(!canMove())return;
        if(!spoken&&wantedInput==0&&wantedOutput==0&&input==0&&output==0&&overlap==0&&lift==(elevated()?1:0))return;
        posted=true;
        long wait=FRAME_MS-(SystemClock.uptimeMillis()-lastFrame);
        postDelayed(next,Math.max(0,wait));
    }
    @Override protected void onAttachedToWindow(){
        super.onAttachedToWindow();
        foreground=hasWindowFocus();
    }
    @Override public void onVisibilityAggregated(boolean visible){
        super.onVisibilityAggregated(visible);
        aggregated=visible;
        if(!visible)park();else requestFrame();
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        foreground=focused;
        if(!focused){park();invalidate();}
        else requestFrame();
    }
    @Override protected void onDetachedFromWindow(){
        floating=spoken=measured=listening=false;speakingSince=0;
        park();super.onDetachedFromWindow();
    }
    static double envelope(double from,double to,double milliseconds){
        double time=to>from?48:155;
        double value=blend(from,to,1-Math.exp(-milliseconds/time));
        return value<.004?0:value;
    }
    static double overlapLevel(double rawInput,double rawOutput){
        return rawInput>.39&&rawOutput>.22?clamp((Math.min(rawInput,rawOutput)-.22)*2.8):0;
    }
    private void advance(long now){
        if(now-inputAt>STALE_MS)wantedInput=0;
        if(now-outputAt>STALE_MS)wantedOutput=0;
        if(spoken&&now-speakingSince>120000)spoken=false;
        if(lastFrame!=0&&now-lastFrame<31){requestFrame();return;}
        double dt=lastFrame==0?FRAME_MS:Math.min(70,Math.max(0,now-lastFrame));
        // Gate gold on raw concurrent measurements, never the release
        // envelope of the previous turn or a TTS timing-only callback.
        double shared=listening&&spoken&&measured&&Math.abs(inputAt-outputAt)<=85?
                overlapLevel(wantedInput,wantedOutput):0;
        overlap=envelope(overlap,shared,dt*1.3);
        input=envelope(input,wantedInput,dt);
        output=envelope(output,wantedOutput,dt);
        // Critically damped travel. Preserve position and velocity through a
        // barge-in, with no idle bounce and no coupling to the audio queue.
        double target=elevated()?1:0;
        double omega=target>lift?.020:.033;
        double delta=lift-target,slope=velocity+omega*delta,decay=Math.exp(-omega*dt);
        lift=clamp(target+(delta+slope*dt)*decay);
        velocity=(velocity-omega*slope*dt)*decay;
        if(Math.abs(lift-target)<.0015){lift=target;velocity=0;}
        if(target==0&&lift==0){input=output=phase=overlap=0;}
        // Timing alone permits a quiet reverse glint. It never creates
        // artificial amplitude or changes the geometric energy.
        double rate=(input-output)*4.4;
        if(spoken&&!measured&&output==0&&input==0)rate=-.36;
        phase=(phase+rate*dt/1000)%TAU;
        lastFrame=now;
        if(lift!=target||input!=0||output!=0||overlap!=0||spoken&&!measured)requestFrame();
        else lastFrame=0;
    }
    @Override protected void onDraw(Canvas canvas){
        super.onDraw(canvas);
        if(canMove())advance(SystemClock.uptimeMillis());
        else{
            input=output=phase=velocity=overlap=0;
            lift=foreground&&aggregated&&floating?1:0;
        }
        // The mesh starts and ends exactly on the source key. Translation,
        // profile and scale use the same continuous spring coordinate.
        float parked=(float)(1-lift);
        setTranslationX(fromX*parked);setTranslationY(fromY*parked);
        paintShadow(canvas);
        if(samples==null) {
            paintBand(canvas,getWidth(),getHeight());
        } else {
            buffer.eraseColor(Color.TRANSPARENT);
            paintBand(samples,getWidth(),getHeight());
            canvas.drawBitmap(buffer,null,destination,resolve);
        }
    }

    // drawVertices coverage depends on the GPU. Resolve a single reusable
    // transparent surface for the outside, inside and overlapping contours.
    @Override protected void onSizeChanged(int w,int h,int oldW,int oldH){
        super.onSizeChanged(w,h,oldW,oldH);
        samples=null;
        buffer=null;
        if(w<=0||h<=0)return;
        float ratio=Math.min(2f,Math.min(1728f/w,1120f/h));
        if(ratio<=1.05f)return;
        int sw=(int)Math.ceil(w*ratio),sh=(int)Math.ceil(h*ratio);
        buffer=Bitmap.createBitmap(sw,sh,Bitmap.Config.ARGB_8888);
        samples=new Canvas(buffer);
        samples.scale((float)sw/w,(float)sh/h);
        destination.set(0,0,w,h);
    }

    private void paintShadow(Canvas c){
        if(lift<=0)return;
        float raised=(float)lift;
        int saved=c.save();
        c.translate(getWidth()*.5f+getHeight()*.045f*raised,getHeight()*(.56f+.25f*raised));
        c.scale(getWidth()*(.09f+.27f*raised),getHeight()*(.05f+.10f*raised));
        material.setAlpha(Math.round((dark?181:87)*raised));
        c.drawCircle(0,0,1,material);
        c.restoreToCount(saved);
    }

    private static double clamp(double value){return Math.max(0,Math.min(1,value));}
    private static double blend(double a,double b,double f){return a+(b-a)*f;}
    private static int channel(double color){return (int)Math.min(255,Math.max(0,Math.round(color)));}
    private static int rgb(double red,double green,double blue){
        return Color.rgb(channel(red),channel(green),channel(blue));
    }

    // A projected point in the local frame of a Möbius section. Advancing
    // one turn reverses both axes, including the small thickness coordinate.
    private static final class Section {
        double c,s,ct,st,width,center;
        void set(double u,double energy,double phase){
            c=Math.cos(u);s=Math.sin(u);
            double wave=Math.sin(2*u-phase);
            double twist=u*.5-.48+.31*energy*wave;
            ct=Math.cos(twist);st=Math.sin(twist);
            width=.32+energy*(.055+.035*Math.cos(3*u-phase))+.006*Math.sin(5*u+.6)+.003*Math.sin(9*u-1.1);
            center=.2*Math.sin(2*u-.6)+.15*energy*wave;
        }
        void project(double span,double zLocal,double[] p){
            double r=1+span*ct-zLocal*st;
            double x=1.18*r*c,y=r*s;
            double h=span*st+zLocal*ct+center;
            double up=.48*y+.87727*h;
            double z=.87727*y-.48*h;
            double projection=1/(1-.093*z);
            p[0]=(x+.13*up)*projection;
            p[1]=(up-.13*x)*projection;
            p[2]=z;
        }
    }
    static void bandEdge(double u,double v,double energy,double phase,double[] result){
        bandEdge(u,v,0,energy,phase,result);
    }
    static void bandEdge(double u,double v,double zLocal,double energy,double phase,double[] result){
        Section cross=new Section();
        cross.set(u,energy,phase);
        cross.project(v*cross.width,zLocal,result);
    }

    // Both faces meet semicircular returns tangentially. The slight crown
    // has zero slope at the join and rotates with the material.
    private void makeProfile(){
        for(int j=0;j<HALF;j++){
            if(j<=FACE){
                double v=2.0*j/FACE-1;
                face[j]=v;
                height[j]=THICKNESS+.022*(1-v*v)*(1-v*v);
                normalV[j]=.356*v*(1-v*v);
                normalZ[j]=1;
            }else{
                double a=Math.PI*(j-FACE)/ROUND;
                face[j]=1;
                normalV[j]=Math.sin(a);
                normalZ[j]=Math.cos(a);
                across[j]=THICKNESS*normalV[j];
                height[j]=THICKNESS*normalZ[j];
            }
            face[j+HALF]=-face[j];
            across[j+HALF]=-across[j];
            height[j+HALF]=-height[j];
            normalV[j+HALF]=-normalV[j];
            normalZ[j+HALF]=-normalZ[j];
        }
    }
    private void sample(int i,double energy){
        double u=TAU*i/COLUMNS;
        Section q=section;
        q.set(u,energy,phase);
        q.project(0,0,point);depth[i]=point[2];
        double f=3+2.98*Math.sin(u-phase+.36*(input-output));
        int k=(int)f;
        double sweep=Math.pow(.5+.5*Math.cos(u-phase),3);
        double saturation=clamp(.70+.08*sweep+.105*lift+.155*energy);
        double cr=blend(211,blend(RAMP[k][0],RAMP[k+1][0],f-k),saturation);
        double cg=blend(221,blend(RAMP[k][1],RAMP[k+1][1],f-k),saturation);
        double cb=blend(222,blend(RAMP[k][2],RAMP[k+1][2],f-k),saturation);
        if(overlap>0){
            double gold=.6*overlap*Math.pow(.5+.5*Math.sin(u+.12),5);
            cr=blend(cr,255,gold);cg=blend(cg,185,gold);cb=blend(cb,59,gold);
        }
        double flat=q.width-THICKNESS,meridian=Math.cos(.5*u),side=Math.sin(.5*u);
        int rim=VoiceKey.hue(i,COLUMNS);
        for(int j=0;j<RING;j++){
            int v=i*RING+j;
            q.project(face[j]*flat+across[j],height[j],point);
            // The rolled perimeter and the airborne surface share one mesh.
            // A half-turn in the circular profile gives both endpoints the
            // same seam, so there is no crossfade or second object.
            double round=1+.065*(rolledX[j]*meridian+rolledZ[j]*side);
            double high=rolledZ[j]*meridian-rolledX[j]*side;
            points[v*2]=(float)blend(q.c*round,point[0],lift);
            points[v*2+1]=(float)blend(q.s*round,point[1],lift);

            // The reflection, sheen and color fields all live in the rolling
            // frame of the strip. A half turn reverses v and the meridian.
            double nv=normalV[j],nz=normalZ[j];
            double radial=nv*q.ct-nz*q.st,axial=nv*q.st+nz*q.ct;
            double ny=radial*q.s*.48+axial*.87727;
            double cameraZ=radial*q.s*.87727-axial*.48;
            double incidence=-.32*q.c*radial-.71*ny+.62*cameraZ;
            double near=clamp(.5+point[2]*.39),nap=face[j]*meridian;
            double sheen=.5+.5*Math.cos(3*u-.7-phase+.65*nap);
            sheen=sheen*sheen*sheen;sheen*=sheen;
            double fold=.94+.055*nap-.072*face[j]*face[j];
            double intensity=fold*(.39+.41*near+.19*incidence+.145*sheen+.19*energy*sweep);
            double highlight=Math.max(0,incidence);highlight*=highlight;
            double glint=near*(sheen*30+13*sweep)+32*highlight*highlight;
            double roll=.78+.29*high;
            colors[v]=rgb(blend(((rim>>16)&255)*roll,(dark?12:10)+intensity*cr+glint+(2+3*energy)*near,lift),
                    blend(((rim>>8)&255)*roll,(dark?16:15)+intensity*cg+glint,lift),
                    blend((rim&255)*roll,(dark?23:21)+intensity*cb+glint*.98,lift));
        }
    }
    private int triangle(int offset,int a,int b,int c){
        int x=a*2,y=b*2,z=c*2;
        // Keep only the near-facing triangles. This is one continuous solid,
        // with a round lip rather than overlapping double-sided flat strips.
        float area=(points[y]-points[x])*(points[z+1]-points[x+1])-
                (points[y+1]-points[x+1])*(points[z]-points[x]);
        if(area>0){
            triangles[offset++]=(short)a;
            triangles[offset++]=(short)b;
            triangles[offset++]=(short)c;
        }
        return offset;
    }
    private int surface(double energy){
        for(int i=0;i<COLUMNS;i++){
            sample(i,energy);
            int k=i;
            while(k>0&&depth[order[k-1]]>depth[i]){order[k]=order[k-1];k--;}
            order[k]=i;
        }
        int offset=0;
        for(int n=0;n<COLUMNS;n++){
            int i=order[n],base=i*RING;
            int next=i+1==COLUMNS?0:base+RING;
            // Share the original vertices at the seam, shifted exactly half
            // a ring so that front and back swap without a hairline crack.
            int shift=i+1==COLUMNS?HALF:0;
            for(int j=0;j<RING;j++){
                int a=base+j,b=next+(j+shift)%RING;
                int c=next+(j+1+shift)%RING,d=base+(j+1)%RING;
                offset=triangle(offset,a,b,d);
                offset=triangle(offset,d,b,c);
            }
        }
        return offset;
    }
    private void paintBand(Canvas canvas,int width,int height){
        double energy=Math.min(1,input+output);
        float pose=(float)lift;
        float scale=(float)blend(rimRadius,Math.min(width*.26f,height*.398f),pose);
        if(scale<1)return;
        if(paintedInput!=input||paintedOutput!=output||paintedPhase!=phase||paintedLift!=lift||paintedOverlap!=overlap){
            triangleCount=surface(energy);
            paintedInput=input;paintedOutput=output;paintedPhase=phase;paintedLift=lift;paintedOverlap=overlap;
        }
        int save=canvas.save();
        float travel=4*pose*(1-pose);
        float lean=(float)(input-output);
        float center=.5f-.035f*pose+.055f*travel+pose*(.025f*(float)input-.015f*(float)output);
        canvas.translate(width*.5f-.08f*scale*pose,height*center);
        canvas.rotate(4*lean*pose);
        canvas.skew(-.10f*travel,0);
        canvas.scale(scale,scale*(1-.22f*travel));
        canvas.drawVertices(Canvas.VertexMode.TRIANGLES,points.length,points,0,null,0,
                colors,0,triangles,0,triangleCount,paint);
        canvas.restoreToCount(save);
    }
}
