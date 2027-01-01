package xyz.etellis.agency.studio;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;

/** Original, consistently sized line icons. Every interactive use also has a text label. */
final class StudioMark extends Drawable {
    private final String glyph;
    private final int size;
    private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path=new Path();

    StudioMark(String glyph,int color,int px){
        this.glyph=glyph;size=px;
        p.setStyle(Paint.Style.STROKE);
        p.setColor(color);p.setStrokeWidth(1.8f);
        p.setStrokeCap(Paint.Cap.ROUND);p.setStrokeJoin(Paint.Join.ROUND);
        setBounds(0,0,size,size);
    }
    @Override public int getIntrinsicWidth(){return size;}
    @Override public int getIntrinsicHeight(){return size;}
    @Override public void setAlpha(int alpha){p.setAlpha(alpha);invalidateSelf();}
    @Override public void setColorFilter(ColorFilter filter){p.setColorFilter(filter);invalidateSelf();}
    @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}

    private void line(Canvas c,float x,float y,float xx,float yy){c.drawLine(x,y,xx,yy,p);}
    private void circle(Canvas c,float x,float y,float r){c.drawCircle(x,y,r,p);}
    private void shape(Canvas c,float... xy){
        path.rewind();path.moveTo(xy[0],xy[1]);
        for(int i=2;i<xy.length;i+=2)path.lineTo(xy[i],xy[i+1]);
        c.drawPath(path,p);
    }
    @Override public void draw(Canvas c){
        Rect b=getBounds();
        int save=c.save();c.translate(b.left,b.top);c.scale(b.width()/24f,b.height()/24f);
        switch(glyph) {
            case "office":
                shape(c,3,10,12,3,21,10,21,20,15,20,15,13,9,13,9,20,3,20,3,10);break;
            case "rooms":
                c.drawRoundRect(3,4,18,15,3,3,p);
                shape(c,7,15,7,19,12,15);shape(c,21,9,21,19,16,19,16,21,13,19);
                line(c,7,9,13,9);break;
            case "teams":
            case "studio":
                circle(c,12,5,2.7f);circle(c,5,17,2.7f);circle(c,19,17,2.7f);
                line(c,10.5f,7.6f,6.5f,14.4f);line(c,13.5f,7.6f,17.5f,14.4f);line(c,8,17,16,17);
                break;
            case "review":
                c.drawRoundRect(4,3,20,21,4,4,p);shape(c,8,12,11,15,16,9);break;
            case "theme":
                circle(c,12,12,9);
                p.setStyle(Paint.Style.FILL);
                c.drawArc(3,3,21,21,-90,180,true,p);
                p.setStyle(Paint.Style.STROKE);
                break;
            case "setup":
                line(c,3,7,7,7);line(c,13,7,21,7);circle(c,10,7,2.5f);
                line(c,3,17,12,17);line(c,18,17,21,17);circle(c,15,17,2.5f);break;
            case "director":
                circle(c,12,12,8.5f);shape(c,16,7,14,14,8,17,10,10,16,7);break;
            case "pair":
                shape(c,7,7,2,12,7,17);shape(c,17,7,22,12,17,17);line(c,14,5,10,19);break;
            case "research":
                circle(c,10,10,6.5f);line(c,15,15,21,21);break;
            case "launch":
                shape(c,3,10,8,10,20,4,20,18,8,14,3,14,3,10);
                shape(c,7,14,9,20,12,20,11,15);line(c,8,10,8,14);break;
            case "overnight":
                path.rewind();path.moveTo(12,3);path.cubicTo(-2,5,2,24,16,20);
                path.quadTo(20,19,21,14);path.cubicTo(12,18,7,8,12,3);c.drawPath(path,p);break;
            case "life":
                c.drawRoundRect(3,5,21,21,3,3,p);line(c,3,10,21,10);line(c,8,3,8,7);line(c,16,3,16,7);
                shape(c,8,15,11,18,16,13);break;
            case "inbox":
                c.drawRoundRect(2,5,22,19,3,3,p);shape(c,3,7,12,13,21,7);break;
            case "operations":
                c.drawRoundRect(3,7,21,20,3,3,p);shape(c,8,7,8,4,16,4,16,7);
                line(c,3,12,21,12);line(c,12,12,12,15);break;
            case "watch":
                shape(c,2,12,6,12,9,5,13,19,16,10,18,12,22,12);break;
            case "checkout":
                shape(c,2,4,5,4,8,15,19,15,22,7,6,7);circle(c,10,19,1.3f);circle(c,18,19,1.3f);break;
            case "phone":
                path.rewind();
                path.moveTo(5.1f,3);
                path.lineTo(8.7f,3);path.lineTo(11,8.3f);path.lineTo(8.5f,10.1f);
                path.cubicTo(9.5f,12.6f,11.4f,14.5f,13.9f,15.5f);
                path.lineTo(15.7f,13);path.lineTo(21,15.3f);path.lineTo(21,18.9f);
                path.quadTo(21,21.1f,18.5f,21);
                path.cubicTo(10.2f,20.6f,3.4f,13.8f,3,5.5f);
                path.quadTo(2.9f,3,5.1f,3);path.close();
                p.setStrokeWidth(2.15f);c.drawPath(path,p);break;
            case "sound":
                line(c,3,10,3,14);line(c,7.5f,6,7.5f,18);line(c,12,3,12,21);
                line(c,16.5f,7,16.5f,17);line(c,21,10,21,14);break;
            case "down":
                shape(c,6,9,12,15,18,9);break;
            case "arrow":
                line(c,4,12,20,12);shape(c,13,5,20,12,13,19);break;
            case "back":
                line(c,4,12,20,12);shape(c,11,5,4,12,11,19);break;
            case "time":
                circle(c,12,12,9);shape(c,12,7,12,12,16,15);break;
            case "close":
                line(c,6,6,18,18);line(c,6,18,18,6);break;
            case "info":
                circle(c,12,12,9);line(c,12,11,12,16);line(c,12,7.5f,12,7.7f);break;
            case "more":
                for(int x=5;x<=19;x+=7)circle(c,x,12,.8f);break;
            case "plus":
                line(c,12,4,12,20);line(c,4,12,20,12);break;
            default:
                c.drawRoundRect(3,3,10,10,2,2,p);c.drawRoundRect(14,3,21,10,2,2,p);
                c.drawRoundRect(3,14,10,21,2,2,p);c.drawRoundRect(14,14,21,21,2,2,p);
        }
        c.restoreToCount(save);
    }
}
