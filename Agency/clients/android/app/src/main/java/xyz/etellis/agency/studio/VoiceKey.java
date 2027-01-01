package xyz.etellis.agency.studio;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.Shader;
import android.graphics.SweepGradient;
import android.graphics.drawable.Drawable;

/** Silver handset with the voice ribbon coiled around its outside edge. */
final class VoiceKey extends Drawable {
    private final boolean dark;
    private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.DITHER_FLAG);
    private final StudioMark handset;
    static final float RADIUS=29.5f;
    private static final int[] SILK={0xff536875,0xff254f63,0xffb5c6ce,0xffedece6,0xff698890,
            0xff344959,0xff8ba3ae,0xffdbe4e5,0xff536875};
    private final SweepGradient rim=new SweepGradient(0,0,SILK,null);
    private boolean parked=true;
    boolean parked(){return parked;}
    void parked(boolean value){
        if(parked!=value){parked=value;invalidateSelf();}
    }
    static int hue(int i,int count){
        float f=(float)i*(SILK.length-1)/count;
        int k=(int)f;
        int a=SILK[k],b=SILK[k+1];
        float t=f-k;
        return android.graphics.Color.rgb(
                Math.round((1-t)*((a>>16)&255)+t*((b>>16)&255)),
                Math.round((1-t)*((a>>8)&255)+t*((b>>8)&255)),
                Math.round((1-t)*(a&255)+t*(b&255)));
    }
    private final LinearGradient well,face;
    private boolean held,focused;
    VoiceKey(Context context,boolean dark){
        this.dark=dark;
        handset=new StudioMark("phone",0xff172328,26);
        handset.setBounds(-13,-13,13,13);
        well=new LinearGradient(0,-30,4,28,dark?0xff070a0c:0xff85847c,dark?0xff899193:0xfff8f6ef,Shader.TileMode.CLAMP);
        face=new LinearGradient(-10,-24,12,26,dark?
                new int[]{0xfff1f5f4,0xffcbd3d5,0xff9ba7ad,0xffe0e5e6}:
                new int[]{0xffffffff,0xfff0f2f0,0xffcbd0d1,0xfff7faf9},
                new float[]{0,.26f,.8f,1},Shader.TileMode.CLAMP);
    }
    @Override public boolean isStateful(){return true;}
    @Override protected boolean onStateChange(int[] state){
        boolean down=false,focus=false;
        for(int s:state){if(s==android.R.attr.state_pressed)down=true;if(s==android.R.attr.state_focused)focus=true;}
        if(down==held&&focus==focused)return false;
        held=down;focused=focus;invalidateSelf();return true;
    }
    @Override public void draw(Canvas c){
        Rect bounds=getBounds();
        float unit=Math.min(bounds.width(),bounds.height())/64f;
        int saved=c.save();
        c.translate(bounds.exactCenterX(),bounds.exactCenterY());
        c.scale(unit,unit);
        p.setStyle(Paint.Style.FILL);p.setColor(0xffffffff);p.setShader(well);c.drawCircle(0,0,29,p);
        p.setShader(null);
        if(parked){
            p.setStyle(Paint.Style.STROKE);
            p.setColor(dark?0x82050815:0x5f615066);p.setStrokeWidth(4.75f);
            c.drawCircle(0,.25f,RADIUS,p);
            p.setColor(0xffffffff);p.setShader(rim);p.setStrokeWidth(3.85f);
            c.drawCircle(0,0,RADIUS,p);
            p.setShader(null);
            p.setColor(0xa1ffffff);p.setStrokeWidth(.92f);
            c.drawArc(-30,-30,30,30,185,135,false,p);
            p.setColor(0x6fffffff);p.setStrokeWidth(.64f);
            c.drawArc(-28.8f,-28.8f,28.8f,28.8f,12,94,false,p);
            p.setColor(0x4b36304c);p.setStrokeWidth(.88f);
            c.drawCircle(0,0,27.85f,p);
            p.setStyle(Paint.Style.FILL);
        }
        p.setColor(dark?0xff161a1b:0xff999a92);c.drawCircle(0,1.4f,25.5f,p);
        c.translate(0,held?1.5f:-.5f);
        p.setColor(0xffffffff);p.setShader(face);c.drawCircle(0,0,25.45f,p);
        p.setShader(null);p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(1.2f);
        p.setColor(dark?0x84b9cccd:0xcfffffff);c.drawCircle(0,0,24.9f,p);
        c.drawArc(-23,-23,23,23,212,71,false,p);
        if(held||focused){
            p.setColor(dark?0xffc6faf4:0xff125365);p.setStrokeWidth(2);
            c.drawCircle(0,0,25.6f,p);
        }
        handset.draw(c);c.restoreToCount(saved);
    }
    @Override public void setAlpha(int alpha){p.setAlpha(alpha);invalidateSelf();}
    @Override public void setColorFilter(ColorFilter filter){p.setColorFilter(filter);invalidateSelf();}
    @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
}
