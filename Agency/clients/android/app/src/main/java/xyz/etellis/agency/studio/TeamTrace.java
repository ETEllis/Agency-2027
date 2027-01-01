package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PointF;
import android.graphics.Typeface;
import android.os.Bundle;
import android.text.TextPaint;
import android.text.TextUtils;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.accessibility.AccessibilityNodeInfo;

import org.json.JSONArray;
import org.json.JSONObject;

import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** The same recorded event IDs drive the team, time cursor and accessible event list. */
final class TeamTrace extends View {
    interface Listener {
        void role(JSONObject role);
        void event(int index);
        default void highlighted(String roleID) {}
    }
    static final int STAGE=0xff090b10;
    private static final int[] COLORS={0xffd3e2ef,0xff33d6f3,0xffad80ff,0xff4d92ff,0xffff665f,0xffd7eb64,0xff54e2b3,0xffffc366,0xffff96ba,0xfff5ad80};
    // Same hues, lowered luminance for readable labels and paths on paper.
    private static final int[] ON_PAPER={0xff344c63,0xff006574,0xff6935a0,0xff2855a1,0xffa32d27,
            0xff565f04,0xff0b6650,0xff874f08,0xff8f3158,0xff874320};
    private final boolean light;
    private final int surface,ink;
    private final int[] palette;
    private final List<JSONObject> roles,events;
    private final List<List<Integer>> lanes=new ArrayList<>();
    private final List<List<JSONObject>> partners=new ArrayList<>();
    private final JSONArray edges;
    private final Map<String,Integer> indexes=new HashMap<>();
    private final float[] positions;
    private final PointF[] points;
    private final PairOptics[] optics;
    private final TextPaint p=new TextPaint(Paint.ANTI_ALIAS_FLAG);
    private final Path strand=new Path(),wave=new Path();
    private final float dp,sp;
    private final int slop;
    private final Listener target;
    private final boolean time;
    private final ScaleGestureDetector scaleGesture;
    private int focus,keyboardRole=-1;
    private float zoom=1,tx=0,ty=0,x0,y0;
    private boolean moved,scrolling;
    TeamTrace(Context context,JSONObject team,List<JSONObject> events,boolean time,int focus,Listener target){
        super(context);
        setSoundEffectsEnabled(false);
        light=context instanceof MainActivity&&!((MainActivity)context).dark;
        surface=light?0xfffaf7ef:STAGE;
        ink=light?0xff151b20:0xfff6f3ea;
        palette=light?ON_PAPER:COLORS;
        dp=getResources().getDisplayMetrics().density;
        sp=Math.min(dp*1.26f,getResources().getDisplayMetrics().scaledDensity);
        slop=ViewConfiguration.get(context).getScaledTouchSlop();
        this.target=target;this.time=time;this.events=events;this.focus=focus;
        roles=items(team,"roles");edges=team.optJSONArray("edges");
        points=new PointF[roles.size()];optics=new PairOptics[roles.size()];
        positions=new float[events.size()];
        for(int i=0;i<roles.size();i++) {
            JSONObject role=roles.get(i);points[i]=new PointF();
            indexes.put(role.optString("id"),i);
            List<JSONObject> members=items(role,"partners");partners.add(members);
            for(JSONObject member:members)indexes.put(member.optString("id"),i);
            optics[i]=new PairOptics(COLORS[i%COLORS.length],i,members.size()>1);
            lanes.add(new ArrayList<>());
        }
        long[] timestamps=new long[events.size()];long last=0;
        for(int i=0;i<events.size();i++){
            JSONObject e=events.get(i);
            int a=index(e,"actor"),b=index(e,"target");
            if(a>=0)lanes.get(a).add(i);
            if(b>=0&&b!=a)lanes.get(b).add(i);
            try{last=Math.max(last,Instant.parse(e.optString("at")).toEpochMilli());}catch(Exception ignored){}
            timestamps[i]=last;
        }
        for(int i=0;i<events.size();i++){
            float order=i/(float)Math.max(1,events.size()-1);
            // Reserve some space for ordering simultaneous events.
            positions[i]=last==timestamps[0]?order:.6f*(timestamps[i]-timestamps[0])/(last-timestamps[0])+.4f*order;
        }
        setFocusable(true);setClickable(true);describe();
        if(light){
            setBackground(((MainActivity)context).surface(surface,15));
            setClipToOutline(true);
        }else setBackgroundColor(surface);
        p.setTypeface(Typeface.create(Typeface.DEFAULT,560,false));
        scaleGesture=new ScaleGestureDetector(context,new ScaleGestureDetector.SimpleOnScaleGestureListener(){
            @Override public boolean onScale(ScaleGestureDetector detector){
                float before=zoom;
                zoom=Math.max(1,Math.min(time?12:5,before*detector.getScaleFactor()));
                float x=detector.getFocusX()-(time?origin():getWidth()/2f);
                float y=detector.getFocusY()-getHeight()/2f;
                tx=x-(x-tx)*zoom/before;
                if(!time)ty=y-(y-ty)*zoom/before;
                moved=true;bound();invalidate();return true;
            }
        });
    }
    private int index(JSONObject e,String key){return e==null?-1:indexes.getOrDefault(e.optString(key),-1);}
    void selectRole(String roleID){
        if(roleID==null)return;
        for(int i=0;i<roles.size();i++){
            if(roleID.equals(roles.get(i).optString("id"))){
                keyboardRole=i;
                target.highlighted(roleID);
                describe();invalidate();
                return;
            }
        }
    }
    private void describe(){
        String description;
        if(time){
            description="Event timeline. ";
            if(focus>=0&&focus<events.size())description+=(focus+1)+" of "+events.size()+", "+events.get(focus).optString("kind")+". ";
            description+="Use the slider or the event list for details.";
        }else{
            description="Team map, "+roles.size()+" roles. ";
            if(keyboardRole>=0)description+=roles.get(keyboardRole).optString("name")+". ";
            description+="Use People and permissions for a list.";
        }
        setContentDescription(description);
    }
    void setFocus(int i){
        focus=i;
        if(time&&i>=0&&i<positions.length){
            float at=x(i);
            if(at<origin())tx+=origin()-at;
            else if(at>getWidth()-12*dp)tx+=getWidth()-12*dp-at;
            bound();
        }
        describe();invalidate();
    }
    void zoom(float delta){
        zoom=delta==0?1:Math.max(1,Math.min(time?12:5,zoom+delta));
        bound();setFocus(focus);
    }
    private void bound(){
        if(time){
            tx=Math.max(-span()*(zoom-1),Math.min(0,tx));ty=0;
        }else{
            float x=getWidth()*(zoom-1)/2f,y=getHeight()*(zoom-1)/2f;
            tx=Math.min(x,Math.max(-x,tx));ty=Math.min(y,Math.max(-y,ty));
        }
    }
    private void pen(int color,float width){
        p.setStyle(Paint.Style.STROKE);p.setStrokeCap(Paint.Cap.ROUND);
        p.setColor(color);p.setStrokeWidth(width*dp);
    }
    private void label(Canvas c,String name,float x,float y,float max,boolean center,int color){
        p.setTextSize((center?12.5f:12f)*sp);
        p.setTextAlign(center?Paint.Align.CENTER:Paint.Align.LEFT);
        String text=TextUtils.ellipsize(name,p,Math.max(5,max),TextUtils.TruncateAt.END).toString();
        pen(surface,4f);c.drawText(text,x,y,p);
        p.setStyle(Paint.Style.FILL);p.setColor(color);c.drawText(text,x,y,p);
    }
    @Override protected void onDraw(Canvas c){
        super.onDraw(c);
        if(time)weave(c);else network(c);
        if(isFocused()&&!isInTouchMode()){
            pen(light?0xff075864:0xff99e5e5,2);c.drawRect(dp,dp,getWidth()-dp,getHeight()-dp,p);
        }
    }
    private static boolean reversal(JSONObject e){
        String kind=e.optString("kind");
        return kind.equals("failed")||kind.equals("return")||kind.equals("conflict")||kind.equals("denied")||kind.equals("blocked");
    }
    private void network(Canvas c){
        float w=getWidth(),h=getHeight();
        // The two foundation roles share the central axis. Leave room for a
        // complete caption and the next active halo, including larger text.
        float maxLens=roles.size()>=9?19.5f:23f;
        float radius=Math.min(maxLens*dp,Math.max(15*dp,w*.060f));
        float clear=radius+13*dp;
        for(int i=0;i<roles.size();i++){
            JSONObject r=roles.get(i);
            points[i].set(w/2+((float)r.optDouble("x",.5)-.5f)*(w-2*clear)*zoom+tx,
                h/2-10*dp+((float)r.optDouble("y",.5)-.5f)*(h-2*clear-17*dp)*zoom+ty);
        }
        pen(light?0xaa506376:0x58b1bfd2,.9f);
        for(int i=0;edges!=null&&i<edges.length();i++){
            JSONArray path=edges.optJSONArray(i);if(path==null)continue;
            int a=path.optInt(0)-1,b=path.optInt(1)-1;
            if(a<0||b<0||a>=roles.size()||b>=roles.size())continue;
            c.drawLine(points[a].x,points[a].y,points[b].x,points[b].y,p);
        }
        JSONObject current=focus>=0&&focus<events.size()?events.get(focus):null;
        int source=index(current,"actor"),dest=index(current,"target");
        if(source>=0&&dest>=0&&source!=dest){
            int beam=reversal(current)?(light?0xffa92919:0xffff775f):(light?0xff006978:0xff65e0ee);
            PointF a=points[source],b=points[dest];
            pen(beam,5);p.setAlpha(36);c.drawLine(a.x,a.y,b.x,b.y,p);
            pen(beam,1.8f);c.drawLine(a.x,a.y,b.x,b.y,p);
            float x=.48f*a.x+.52f*b.x,y=.48f*a.y+.52f*b.y;
            double direction=Math.atan2(b.y-a.y,b.x-a.x);
            int save=c.save();
            c.translate(x,y);
            c.rotate((float)Math.toDegrees(direction));
            for(int mark=0;mark<2;mark++){
                float tip=(mark*6f+.5f)*dp;
                c.drawLine(tip-3.6f*dp,-3.7f*dp,tip,0,p);
                c.drawLine(tip-3.6f*dp,3.7f*dp,tip,0,p);
            }
            c.restoreToCount(save);
        }
        for(int i=0;i<roles.size();i++){
            PointF point=points[i];JSONObject role=roles.get(i);
            int active=0;
            if(current!=null&&(i==source||i==dest)){
                List<JSONObject> people=partners.get(i);
                for(int k=0;k<people.size();k++){
                    String id=people.get(k).optString("id");
                    if(id.equals(current.optString("actor"))||id.equals(current.optString("target")))active|=k==0?1:2;
                }
                if(active==0)active=3;
            }
            optics[i].draw(c,point.x,point.y,radius,active,i==keyboardRole);
            float maxWidth=roles.size()<4?w*.35f:Math.max(w*.28f,73*dp);
            label(c,role.optString("name"),point.x,point.y+radius+15.5f*sp,maxWidth,true,active!=0?ink:(light?0xff39434d:0xffd1d9e2));
        }
    }
    private float lane(int i){
        return roles.size()==1?getHeight()*.5f:24*dp+i*(getHeight()-48*dp)/Math.max(1,roles.size()-1);
    }
    private float origin(){return Math.min(getWidth()*.32f,94*sp);}
    private float span(){return Math.max(1,getWidth()-origin()-16*dp);}
    private float x(int i){return origin()+positions[i]*span()*zoom+tx;}
    // Both cubic halves have a horizontal tangent at the high point and
    // the baseline. Neither side crosses the strand it opened from.
    private static void lens(Path path,float x,float base,float span,float rise,float lean){
        float start=x-span,end=x+span,peak=x+span*lean;
        float before=peak-start,after=end-peak,top=base+rise;
        path.cubicTo(start+before*.35f,base,peak-before*.51f,top,peak,top);
        path.cubicTo(peak+after*.51f,top,end-after*.35f,base,end,base);
    }
    private void weave(Canvas c){
        int saved=c.save();
        c.clipRect(origin()-5*dp,0,getWidth(),getHeight());
        for(int i=0;i<roles.size();i++){
            float center=lane(i);
            List<JSONObject> people=partners.get(i);
            List<Integer> passed=lanes.get(i);
            for(int n=0;n<people.size();n++){
                float base=center+(n-(people.size()-1)*.5f)*4.3f*dp;
                int color=palette[i%palette.length];
                if(n%2==1)color=PairOptics.mix(color,light?0xff111b22:0xffffffff,light?.28f:.41f);
                strand.rewind();strand.moveTo(origin()-5*dp,base);
                for(int j=0;j<passed.size();j++){
                    int k=passed.get(j);float at=x(k);
                    float prev=j==0?origin()-12*dp:x(passed.get(j-1));
                    float next=j+1==passed.size()?getWidth()+3*dp:x(passed.get(j+1));
                    float r=Math.max(dp,Math.min(19*dp,Math.min(at-prev,next-at)*.49f));
                    if(at+r<origin()-4*dp||at-r>getWidth())continue;
                    JSONObject event=events.get(k);
                    String person=people.get(n).optString("id");
                    String actor=event.optString("actor"),to=event.optString("target");
                    if(actor.isEmpty()||to.isEmpty()||actor.equals(to))continue;
                    boolean sent=actor.equals(person),received=to.equals(person),active=sent||received;
                    boolean outgoing=sent||!received&&index(event,"actor")==i;
                    float lean=outgoing?.18f:-.18f;
                    float amplitude=active?(outgoing?9.2f:6.6f):2.65f;
                    float rise=(n%2==0?-1:1)*Math.min(amplitude*dp,Math.max(1.9f*dp,r*.78f));
                    strand.lineTo(at-r,base);
                    lens(strand,at,base,r,rise,lean);
                    if(active){
                        wave.rewind();wave.moveTo(at-r,base);
                        lens(wave,at,base,r,rise,lean);
                        pen(color,sent?5.4f:3.8f);p.setAlpha(k<=focus?43:12);c.drawPath(wave,p);
                        pen(color,sent?2.65f:1.7f);p.setAlpha(k<=focus?255:104);c.drawPath(wave,p);
                    }
                }
                strand.lineTo(getWidth()-5*dp,base);
                pen(color,1.1f);p.setAlpha(light?188:152);c.drawPath(strand,p);
            }
        }
        for(int k=0;k<events.size();k++){
            JSONObject e=events.get(k);int a=index(e,"actor"),b=index(e,"target");
            if(a<0)a=b;if(a<0)continue;
            float cx=x(k),cy=lane(a);
            if(cx<origin()-5*dp||cx>getWidth()+5*dp)continue;
            if(b>=0&&a!=b){
                pen(k==focus?ink:(light?0x9264737f:0x50ffffff),k==focus?1.6f:.7f);
                c.drawLine(cx,cy,cx,lane(b),p);
            }
            if(reversal(e)){
                pen(light?0xffa82b21:0xffff816b,2);c.drawLine(cx-4*dp,cy-4*dp,cx+4*dp,cy+4*dp,p);c.drawLine(cx-4*dp,cy+4*dp,cx+4*dp,cy-4*dp,p);
            }else if(e.optString("kind").matches("approval|complete|artifact|checkpoint|decision")){
                pen(ink,1.6f);c.drawCircle(cx,cy,4*dp,p);
            }
        }
        if(focus>=0&&focus<positions.length){
            float cx=x(focus);
            pen(light?0xff96480c:0xffffc58f,1.4f);c.drawLine(cx,9*dp,cx,getHeight()-9*dp,p);
            p.setStyle(Paint.Style.FILL);c.drawCircle(cx,9*dp,3*dp,p);
        }
        c.restoreToCount(saved);
        for(int i=0;i<roles.size();i++)
            label(c,roles.get(i).optString("name"),9*dp,lane(i)+4*sp,origin()-18*dp,false,palette[i%palette.length]);
    }
    private void select(int index){
        if(index<0||index>=events.size())return;
        if(index==focus&&scrolling)return;
        if(index!=focus&&getContext() instanceof MainActivity)
            ((MainActivity)getContext()).feedback.emit(StudioFeedback.Cue.STEP,this);
        target.event(index);
    }
    private void scrub(float position){
        if(positions.length==0)return;
        int low=0,high=positions.length-1;
        while(low<high){
            int mid=(low+high)/2;
            if(x(mid)<position)low=mid+1;else high=mid;
        }
        if(low>0&&Math.abs(x(low-1)-position)<Math.abs(x(low)-position))low--;
        select(low);
    }
    private boolean cycle(int by) {
        if(time){
            if(events.isEmpty())return false;
            select(Math.min(events.size()-1,Math.max(0,focus+by)));
        }else{
            if(roles.isEmpty())return false;
            keyboardRole=keyboardRole<0?0:Math.max(0,Math.min(roles.size()-1,keyboardRole+by));
            target.highlighted(roles.get(keyboardRole).optString("id"));
            PointF point=points[keyboardRole];
            if(point.x<26*dp||point.x>getWidth()-26*dp||point.y<26*dp||point.y>getHeight()-26*dp){
                tx+=getWidth()/2f-point.x;ty+=getHeight()/2f-point.y;bound();
            }
            describe();invalidate();
        }
        return true;
    }
    @Override public boolean onKeyDown(int key,KeyEvent e){
        switch(key){
            case KeyEvent.KEYCODE_DPAD_LEFT:return cycle(-1);
            case KeyEvent.KEYCODE_DPAD_RIGHT:return cycle(1);
            case KeyEvent.KEYCODE_PLUS:case KeyEvent.KEYCODE_EQUALS:zoom(.5f);return true;
            case KeyEvent.KEYCODE_MINUS:zoom(-.5f);return true;
            case KeyEvent.KEYCODE_0:zoom(0);return true;
        }
        return super.onKeyDown(key,e);
    }
    @Override public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info){
        super.onInitializeAccessibilityNodeInfo(info);
        info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD);
        info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD);
        if(time&&!events.isEmpty())info.setRangeInfo(AccessibilityNodeInfo.RangeInfo.obtain(
            AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_INT,1,events.size(),Math.max(1,focus+1)));
    }
    @Override public boolean performAccessibilityAction(int action,Bundle arguments){
        if(action==AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)return cycle(1);
        if(action==AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)return cycle(-1);
        return super.performAccessibilityAction(action,arguments);
    }
    @Override public boolean onTouchEvent(MotionEvent e){
        scaleGesture.onTouchEvent(e);
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:
                moved=false;scrolling=false;x0=e.getX();y0=e.getY();
                if(zoom>1)getParent().requestDisallowInterceptTouchEvent(true);
                if(!time&&ValueAnimator.areAnimatorsEnabled()){
                    animate().cancel();setRotationY(3*(x0/getWidth()-.5f));setRotationX(-2*(y0/getHeight()-.5f));
                }
                return true;
            case MotionEvent.ACTION_POINTER_DOWN:
                getParent().requestDisallowInterceptTouchEvent(true);moved=true;return true;
            case MotionEvent.ACTION_POINTER_UP:
                int next=e.getActionIndex()==0?1:0;
                if(next<e.getPointerCount()){x0=e.getX(next);y0=e.getY(next);}
                return true;
            case MotionEvent.ACTION_MOVE:
                float dx=e.getX()-x0,dy=e.getY()-y0;
                if(Math.hypot(dx,dy)>slop)moved=true;
                if(scaleGesture.isInProgress()||!moved)return true;
                if(zoom>1){
                    tx+=dx;ty+=dy;bound();invalidate();x0=e.getX();y0=e.getY();
                }else if(time&&(scrolling||Math.abs(dx)>Math.abs(dy))){
                    scrolling=true;
                    getParent().requestDisallowInterceptTouchEvent(true);scrub(e.getX());
                }
                return true;
            case MotionEvent.ACTION_CANCEL:
            case MotionEvent.ACTION_UP:
                getParent().requestDisallowInterceptTouchEvent(false);
                if(!time)animate().rotationX(0).rotationY(0).setDuration(160).start();
                if(e.getActionMasked()==MotionEvent.ACTION_UP&&!moved){
                    if(time){scrub(e.getX());super.performClick();}
                    else{
                        int nearest=-1;double distance=30*dp;
                        for(int i=0;i<roles.size();i++){
                            double delta=Math.hypot(e.getX()-points[i].x,e.getY()-points[i].y);
                            if(delta<distance){nearest=i;distance=delta;}
                        }
                        if(nearest>=0){keyboardRole=nearest;describe();performClick();}
                    }
                }
                return true;
            default:return true;
        }
    }
    @Override public boolean performClick(){
        super.performClick();
        if(time&&focus>=0&&focus<positions.length){target.event(focus);return true;}
        if(!time&&!roles.isEmpty()){
            if(keyboardRole<0)keyboardRole=0;
            if(getContext() instanceof MainActivity)((MainActivity)getContext()).tactile(this,false);
            target.highlighted(roles.get(keyboardRole).optString("id"));
            target.role(roles.get(keyboardRole));
            invalidate();return true;
        }
        return false;
    }
}
