package xyz.etellis.agency.studio;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;

/**
 * Each partner owns a separate curved lens. A single sheet of light runs across
 * both, with a dark cut and a fine rim. Only recorded activity lights a rim.
 */
final class PairOptics {
    private static final int GROUND=0xff090b10;
    private final Path left=new Path(),right=new Path();
    private final Paint brush=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final LinearGradient leftLight, rightLight, rim;
    private final RadialGradient halo;
    private final int color;

    PairOptics(int tint,int signature,boolean paired){
        color=tint;
        if(paired){
            half(left,signature,-1);half(right,signature,1);
        }else left.addCircle(0,0,20,Path.Direction.CW);
        int bright=mix(tint,0xffffffff,.63f);
        leftLight=new LinearGradient(-11,-20,7,22,
                new int[]{bright,tint,mix(tint,GROUND,.18f),mix(tint,0xffffffff,.34f)},
                new float[]{0,.28f,.83f,1},Shader.TileMode.CLAMP);
        rightLight=new LinearGradient(16,-21,3,21,
                new int[]{mix(tint,0xffffffff,.49f),mix(tint,GROUND,.42f),mix(tint,GROUND,.68f),tint},
                new float[]{0,.24f,.69f,1},Shader.TileMode.CLAMP);
        rim=new LinearGradient(-14,-20,12,20,
                new int[]{0xcfffffff,0x37ffffff,0x1affffff,0xa3ffffff},
                new float[]{0,.3f,.71f,1},Shader.TileMode.CLAMP);
        halo=new RadialGradient(0,0,31,new int[]{tint,Color.argb(105,Color.red(tint),Color.green(tint),Color.blue(tint)),tint&0xffffff},
                new float[]{0,.58f,1},Shader.TileMode.CLAMP);
    }
    static int mix(int a,int b,float t){
        return Color.rgb(Math.round(Color.red(a)*(1-t)+Color.red(b)*t),
            Math.round(Color.green(a)*(1-t)+Color.green(b)*t),
            Math.round(Color.blue(a)*(1-t)+Color.blue(b)*t));
    }

    private static void half(Path shape,int signature,int side){
        shape.moveTo(0,-20);
        switch(signature%10){
            case 0:shape.lineTo(0,20);break;
            case 1:shape.cubicTo(-1,-9,-9,3,0,20);break;
            case 2:shape.cubicTo(18,-4,-13,8,0,20);break;
            case 3:shape.lineTo(-7,-4);shape.lineTo(0,20);break;
            case 4:shape.lineTo(-8,2);shape.lineTo(6,-3);shape.lineTo(0,20);break;
            case 5:shape.lineTo(-6,-7);shape.lineTo(3,3);shape.lineTo(-3,10);shape.lineTo(0,20);break;
            case 6:shape.lineTo(0,-5);shape.lineTo(-6,-5);shape.lineTo(-6,6);shape.lineTo(0,6);shape.lineTo(0,20);break;
            case 7:shape.lineTo(0,-9);shape.lineTo(6,-9);shape.lineTo(6,2);shape.lineTo(0,2);shape.lineTo(0,20);break;
            case 8:shape.cubicTo(-13,-6,9,-6,0,20);break;
            default:shape.lineTo(0,-2);shape.lineTo(7,-2);shape.lineTo(7,9);shape.lineTo(0,9);shape.lineTo(0,20);
        }
        shape.arcTo(-20,-20,20,20,90,side<0?180:-180,false);
        shape.close();
    }

    void draw(Canvas c,float x,float y,float radius,int active,boolean focused){
        int save=c.save();
        c.translate(x,y);
        float scale=radius/20;c.scale(scale,scale);
        brush.setShader(null);brush.setColor(GROUND);brush.setStyle(Paint.Style.FILL);
        c.drawCircle(0,0,23,brush);
        if(active!=0){
            brush.setShader(halo);c.drawCircle(0,0,31,brush);
            brush.setShader(null);brush.setColor(GROUND);c.drawCircle(0,0,21.5f,brush);
        }
        drawLens(c,left,leftLight,right.isEmpty()?0:-.8f,active==0||active==1||active==3);
        if(!right.isEmpty())drawLens(c,right,rightLight,.8f,active==0||active==2||active==3);
        brush.setShader(null);brush.setColor(0x8affffff);
        brush.setStyle(Paint.Style.STROKE);brush.setStrokeWidth(1.2f);brush.setStrokeCap(Paint.Cap.ROUND);
        c.drawArc(-18.2f,-18.2f,18.2f,18.2f,214,43,false,brush);
        if(active!=0||focused){
            brush.setColor(focused?0xffffd29b:color);
            brush.setStrokeWidth(focused?2.1f:1.4f);
            c.drawCircle(0,0,24,brush);
        }
        c.restoreToCount(save);
    }
    private void drawLens(Canvas c,Path lens,Shader light,float offset,boolean bright){
        int save=c.save();c.translate(offset,0);
        brush.setStyle(Paint.Style.FILL);
        brush.setShader(light);brush.setAlpha(bright?255:145);c.drawPath(lens,brush);
        brush.setAlpha(255);brush.setShader(rim);brush.setStyle(Paint.Style.STROKE);
        brush.setStrokeWidth(.85f);c.drawPath(lens,brush);
        c.restoreToCount(save);
    }
}
