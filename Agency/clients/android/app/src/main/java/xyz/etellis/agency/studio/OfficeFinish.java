package xyz.etellis.agency.studio;

import android.app.Activity;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Outline;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;

import java.util.Random;

/** A local choice of surface. Only the office and connection panels use the finish. */
final class OfficeFinish extends Drawable {
    private static final String KEY="officeFinish";
    static final String[] IDS={"limestone","crystal","sea","titanium"};
    static final String[] NAMES={"Limestone","Crystal","Sea glass","Titanium"};
    private static Bitmap fibers,brushed;

    private final int index;
    private final boolean dark;
    private final float dp,radius;
    private final Paint brush=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF outer=new RectF(),inside=new RectF();
    private final BitmapShader texture;
    private Shader base,light,edge;
    private int focus,alpha=255;
    private ColorFilter filter;

    static int current(Activity activity){
        String id=activity.getPreferences(Context.MODE_PRIVATE).getString(KEY,IDS[0]);
        for(int i=0;i<IDS.length;i++)if(IDS[i].equals(id))return i;
        return 0;
    }

    static void select(Activity activity,int index){
        activity.getPreferences(Context.MODE_PRIVATE).edit().putString(KEY,IDS[index]).apply();
    }

    OfficeFinish(MainActivity activity,int index,int radiusDp){
        this.index=index;
        dark=activity.dark;
        dp=activity.getResources().getDisplayMetrics().density;
        radius=dp*radiusDp;
        texture=index==0||index==3?new BitmapShader(tile(index==3),Shader.TileMode.REPEAT,Shader.TileMode.REPEAT):null;
    }

    // Small deterministic texture tiles keep strokes and fibers fixed as the
    // timeline refreshes. No canvas snapshot or GPU readback is needed.
    static BitmapShader powder(){
        return new BitmapShader(tile(false),Shader.TileMode.REPEAT,Shader.TileMode.REPEAT);
    }
    private static Bitmap tile(boolean metal){
        if(metal&&brushed!=null)return brushed;
        if(!metal&&fibers!=null)return fibers;
        int width=144,height=112;
        int[] pixels=new int[width*height];
        Random pattern=new Random(metal?71:29);
        for(int y=0;y<height;y++){
            int sweep=pattern.nextInt(23)-11,streak=0;
            for(int x=0;x<width;x++){
                if(x%24==0)streak=pattern.nextInt(13)-6;
                int value=metal?sweep+streak+pattern.nextInt(7)-3:pattern.nextInt(17)-8;
                pixels[y*width+x]=(Math.abs(value)<<24)|(value>0?0x00ffffff:0x00171d20);
            }
        }
        Bitmap tile=Bitmap.createBitmap(pixels,width,height,Bitmap.Config.ARGB_8888);
        if(metal)brushed=tile;else fibers=tile;
        return tile;
    }
    void focus(boolean on,int color){
        focus=on?color:0;
        invalidateSelf();
    }
    @Override public void getOutline(Outline outline){
        outline.setRoundRect(getBounds(),radius);
        outline.setAlpha(alpha/255f);
    }
    @Override protected void onBoundsChange(Rect bounds){
        if(bounds.isEmpty())return;
        outer.set(bounds);
        outer.inset(.65f*dp,.65f*dp);
        inside.set(outer);inside.inset(dp*1.55f,dp*1.55f);
        int[] colors;
        switch(index){
            case 1:
                colors=dark?new int[]{0xdd293639,0xd71f292f,0xd8131d25,0xe7354144}:
                        new int[]{0xeaffffff,0xd2f7fbfe,0xd3effaff,0xe7ffffff};
                break;
            case 2:
                colors=dark?new int[]{0xf22d4846,0xec203435,0xf0183234,0xf82c4545}:
                        new int[]{0xf3edfff9,0xe5d8f4ee,0xe4cbe9e7,0xf2e3f7f3};
                break;
            case 3:
                colors=dark?new int[]{0xff393f46,0xff23292d,0xff333b40,0xff23282d}:
                        new int[]{0xffe0e2df,0xfff2f2ef,0xffd5d9db,0xffeeefec};
                break;
            default:
                colors=dark?new int[]{0xf7292c2b,0xf4252a29,0xf0232726,0xf42a2c29}:
                        new int[]{0xfdfffcf7,0xfbfffcf4,0xfafbf8ef,0xfbfffcf5};
        }
        base=new LinearGradient(outer.left,outer.top,index==3?outer.left:outer.centerX(),outer.bottom,colors,
                new float[]{0,.28f,.74f,1},Shader.TileMode.CLAMP);
        light=new LinearGradient(outer.left,outer.top,outer.right,outer.bottom,
                new int[]{0x99ffffff,0x18ffffff,0x00ffffff,0x13ffffff,0x88ffffff},
                new float[]{0,.17f,.56f,.87f,1},Shader.TileMode.CLAMP);
        edge=new LinearGradient(outer.left,outer.top,outer.right,outer.bottom,
                new int[]{0xeeffffff,0x6cffffff,0x4f718389,0xc1ffffff,0x6a3c5058},
                new float[]{0,.26f,.55f,.78f,1},Shader.TileMode.CLAMP);
    }
    private void coat(Canvas c,RectF shape,float rounding,Shader shader,float weight,int opacity){
        brush.setColor(0xffffffff);
        brush.setStyle(weight==0?Paint.Style.FILL:Paint.Style.STROKE);
        brush.setStrokeWidth(weight*dp);
        brush.setShader(shader);brush.setAlpha(opacity*alpha/255);
        c.drawRoundRect(shape,rounding,rounding,brush);
    }
    @Override public void draw(Canvas c){
        if(base==null)return;
        brush.setColorFilter(filter);
        coat(c,outer,radius,base,0,255);
        if(texture!=null)coat(c,outer,radius,texture,0,255);
        if(index==1||index==2){
            coat(c,outer,radius,light,0,index==1?(dark?47:109):(dark?26:72));
            coat(c,inside,radius-dp*1.55f,light,2.1f,index==1?188:107);
        }
        coat(c,outer,radius,edge,1.15f,index==0?116:237);
        if(focus!=0){
            brush.setShader(null);brush.setColor(focus);brush.setStrokeWidth(2*dp);
            c.drawRoundRect(inside,radius-1.55f*dp,radius-1.55f*dp,brush);
        }
    }
    @Override public void setAlpha(int value){alpha=value;invalidateSelf();}
    @Override public void setColorFilter(ColorFilter f){filter=f;invalidateSelf();}
    @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
}
