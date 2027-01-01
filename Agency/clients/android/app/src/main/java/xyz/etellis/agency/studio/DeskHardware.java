package xyz.etellis.agency.studio;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.RadialGradient;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.graphics.Typeface;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import java.util.function.IntConsumer;

/** Native buttons keep their labels, focus, click and screen-reader semantics. */
final class DeskHardware {
    static final String[] IDS={"director","pair","studio","research","launch","more"};
    static final String[] LABELS={"Director","Code","Studio","Research","Launch","More"};
    private static final int[] COLORS={0xff8cb0c5,0xff12c4db,0xffa777ff,0xff568ffe,0xffff7354};

    static int station(String id){
        for(int i=0;i<COLORS.length;i++)if(IDS[i].equals(id))return i;
        return 5;
    }
    static String name(String id,String source){
        switch(id){
            case "director":return "Personal Director";
            case "pair":return "Coding pair";
            case "studio":return "Ten-role studio";
            case "research":return "Research desk";
            case "launch":return "Launch agency";
            default:return source;
        }
    }
    static String prompt(String id){
        switch(id){
            case "director":return "What’s on your mind?";
            case "pair":return "What are we building?";
            case "studio":return "What needs the whole team?";
            case "research":return "What should we investigate?";
            case "launch":return "What are we launching?";
            default:return "Describe the outcome…";
        }
    }
    static Drawable display(MainActivity a,int index){
        Socket socket=new Socket(index,a.dark,false,true);
        socket.setBounds(0,0,a.dp(24),a.dp(24));
        return socket;
    }

    /** Fit full labels at the requested font scale. Large text reflows the whole bank. */
    static final class Bank extends ViewGroup {
        private final int minimum;
        private int columns=6,rowHeight;
        Bank(MainActivity a,int selected,IntConsumer choose){
            super(a);
            setClipToPadding(false);
            minimum=a.dp(48);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
            for(int i=0;i<IDS.length;i++){
                final int index=i;
                Button key=new Button(a.palette);
                key.setAllCaps(false);key.setStateListAnimator(null);
                key.setBackground(a.pressed(0,16,0x25639396));
                key.setPadding(0,a.dp(3),0,a.dp(5));
                key.setMinWidth(0);key.setMinimumWidth(0);
                key.setMinHeight(minimum);
                key.setText(LABELS[i]);key.setTextColor(i==selected?a.ink:a.muted);
                key.setTextSize(a.wide()?12:11.5f);
                key.setTypeface(Typeface.create(Typeface.DEFAULT,i==selected?700:540,false));
                key.setLetterSpacing(-.015f);
                key.setIncludeFontPadding(false);
                key.setGravity(Gravity.CENTER);
                key.setSelected(i==selected);
                key.setTooltipText(i==5?"Choose another team":name(IDS[i],LABELS[i]));
                key.setContentDescription(i==5?"More teams":name(IDS[i],LABELS[i]));
                Drawable socket=new Socket(i,a.dark,i==selected,false);
                int diameter=a.dp(a.wide()?52:46);
                socket.setBounds(0,0,diameter,diameter+a.dp(5));
                key.setCompoundDrawablePadding(a.dp(3));
                key.setCompoundDrawables(null,socket,null,null);
                key.setSoundEffectsEnabled(false);
                key.setOnClickListener(v->{
                    if(index==5||index==selected)a.tactile(v,false);
                    choose.accept(index);
                });
                a.touch(key,.94f);
                addView(key,new LayoutParams(LayoutParams.WRAP_CONTENT,LayoutParams.WRAP_CONTENT));
            }
        }
        @Override protected void onMeasure(int widthSpec,int heightSpec){
            int width=MeasureSpec.getSize(widthSpec);
            int min=minimum;
            for(int i=0;i<getChildCount();i++){
                Button b=(Button)getChildAt(i);
                int needed=(int)Math.ceil(b.getPaint().measureText(b.getText().toString()));
                min=Math.max(min,needed+Math.max(2,minimum/24));
            }
            columns=width>=min*6?6:width>=min*3?3:width>=min*2?2:1;
            rowHeight=0;
            for(int i=0;i<getChildCount();i++){
                View child=getChildAt(i);
                child.measure(MeasureSpec.makeMeasureSpec(width/columns,MeasureSpec.EXACTLY),
                        MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED));
                rowHeight=Math.max(rowHeight,child.getMeasuredHeight());
            }
            int rows=(getChildCount()+columns-1)/columns;
            setMeasuredDimension(width,resolveSize(rows*rowHeight,heightSpec));
        }
        @Override protected void onLayout(boolean changed,int l,int t,int r,int b){
            int width=r-l;
            for(int i=0;i<getChildCount();i++){
                int col=getLayoutDirection()==LAYOUT_DIRECTION_RTL?columns-1-i%columns:i%columns;
                int left=col*width/columns,top=i/columns*rowHeight;
                getChildAt(i).layout(left,top,left+width/columns,top+rowHeight);
            }
        }
    }

    private abstract static class Surface extends Drawable {
        final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.DITHER_FLAG);
        final boolean dark;
        boolean down,focus;
        Surface(boolean dark){this.dark=dark;}
        @Override public boolean isStateful(){return true;}
        @Override protected boolean onStateChange(int[] states){
            boolean next=false,keyboard=false;
            for(int state:states){
                if(state==android.R.attr.state_pressed)next=true;
                if(state==android.R.attr.state_focused)keyboard=true;
            }
            if(next==down&&keyboard==focus)return false;
            down=next;focus=keyboard;invalidateSelf();return true;
        }
        void stroke(int color,float width){
            p.setShader(null);p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(width);p.setColor(color);
            p.setStrokeCap(Paint.Cap.ROUND);
        }
        void fill(int color){
            p.setShader(null);p.setStyle(Paint.Style.FILL);p.setColor(color);
        }
        void polish(Shader shader){
            p.setColor(0xffffffff);p.setStyle(Paint.Style.FILL);p.setShader(shader);
        }
        @Override public void setAlpha(int a){p.setAlpha(a);invalidateSelf();}
        @Override public void setColorFilter(ColorFilter f){p.setColorFilter(f);invalidateSelf();}
        @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }

    static final class Socket extends Surface {
        private final boolean selected,mini;
        private final PairOptics optics;
        private final Shader surround,pearl,flare;
        Socket(int index,boolean dark,boolean selected,boolean mini){
            super(dark);this.selected=selected;this.mini=mini;
            optics=index<COLORS.length?new PairOptics(COLORS[index],index,true):null;
            surround=new LinearGradient(-7,-23,5,22,dark?
                    new int[]{0xff070a0b,0xff555b60,0xff222426,0xff767e82}:
                    new int[]{0xff938f87,0xffbab6ad,0xffdfded8,0xffffffff},
                    new float[]{0,.33f,.88f,1},Shader.TileMode.CLAMP);
            pearl=new LinearGradient(-10,-19,7,18,dark?
                    new int[]{0xff6d787b,0xff3a4143,0xff2a2f33}:
                    new int[]{0xffffffff,0xfff4f2eb,0xffc4c3be},null,Shader.TileMode.CLAMP);
            flare=new RadialGradient(-7,-10,22,new int[]{0x97ffffff,0x21ffffff,0},
                    new float[]{0,.53f,1},Shader.TileMode.CLAMP);
        }
        @Override public void draw(Canvas c){
            Rect bounds=getBounds();
            int save=c.save();c.translate(bounds.exactCenterX(),bounds.top+bounds.width()*.5f);
            float s=bounds.width()/(mini?44f:50f);c.scale(s,s);
            if(!mini){
                polish(surround);c.drawCircle(0,0,23.4f,p);
                stroke(selected?(dark?0xfff8f1e2:0xff1c2225):(dark?0x50ffffff:0x3833312c),selected?2.45f:.8f);
                c.drawCircle(0,0,23.2f,p);
            }
            c.translate(0,down?1.15f:-.35f);
            if(optics==null){
                polish(pearl);c.drawCircle(0,0,19.35f,p);
                stroke(dark?0xfff6f3e9:0xff252a29,1.7f);
                for(int j=0;j<4;j++){
                    float x=j%2==0?-8f:1.65f,y=j<2?-8f:1.65f;
                    c.drawRoundRect(x,y,x+6.5f,y+6.5f,1.25f,1.25f,p);
                }
            }else{
                optics.draw(c,0,0,17.25f,0,false);
                polish(flare);c.drawCircle(0,0,17.65f,p);
                stroke(0xd3ffffff,1.1f);c.drawArc(-16,-16,16,16,202,47,false,p);
                stroke(0x62ffffff,1);c.drawArc(-15,-15,15,15,42,43,false,p);
                stroke(0xe0fffffc,1.1f);c.drawCircle(0,0,18.8f,p);
            }
            if(selected&&!mini){
                stroke(0xff282420,5.3f);c.drawLine(-4.7f,24,4.7f,24,p);
                stroke(0xffffae42,3f);c.drawLine(-4.7f,24,4.7f,24,p);
            }
            c.restoreToCount(save);
        }
    }

    static final class Amber extends Surface {
        private final float d;
        private final RectF socket=new RectF(),face=new RectF();
        private Shader body,rim;
        Amber(MainActivity a){super(a.dark);d=a.getResources().getDisplayMetrics().density;}
        @Override protected void onBoundsChange(Rect bounds){
            if(bounds.isEmpty())return;
            socket.set(bounds);socket.inset(.7f*d,.7f*d);
            face.set(bounds);face.inset(3.7f*d,3.7f*d);
            body=new LinearGradient(face.left,face.top,face.centerX(),face.bottom,
                    new int[]{0xffffd988,0xffffb348,0xffff8823,0xfff9801b},
                    new float[]{0,.41f,.93f,1},Shader.TileMode.CLAMP);
            rim=new LinearGradient(0,socket.top,0,socket.bottom,
                    dark?0xff0f1317:0xffa6a49e,dark?0xff6e747b:0xfffdfbf6,Shader.TileMode.CLAMP);
        }
        @Override public void draw(Canvas c){
            if(body==null)return;
            polish(rim);c.drawRoundRect(socket,17*d,17*d,p);
            int save=c.save();
            if(down)c.translate(0,1.5f*d);
            fill(0xff8c410f);c.drawRoundRect(face.left,face.top+1.8f*d,face.right,face.bottom+1.8f*d,13*d,13*d,p);
            polish(body);c.drawRoundRect(face,13*d,13*d,p);
            stroke(0x9fffe6b0,1.15f*d);c.drawRoundRect(face,13*d,13*d,p);
            stroke(0xd7ffefca,1.15f*d);
            c.drawLine(face.left+12*d,face.top+d,face.right-12*d,face.top+d,p);
            c.restoreToCount(save);
            if(focus){
                stroke(dark?0xffbaf3ec:0xff124a55,2*d);
                c.drawRoundRect(socket,17*d,17*d,p);
            }
        }
    }

    static final class Grille extends View {
        private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float d;
        private final boolean dark;
        Grille(MainActivity a){
            super(a);d=a.getResources().getDisplayMetrics().density;dark=a.dark;
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        @Override protected void onDraw(Canvas c){
            if(getHeight()<17*d)return;
            for(int i=0;i<24;i++){
                float x=getWidth()*.5f+((i%6)-2.5f)*5.2f*d;
                float y=getHeight()*.5f+((i/6)-1.5f)*5.1f*d;
                p.setColor(dark?0x48ffffff:0xbaffffff);c.drawCircle(x,y+.9f*d,1.12f*d,p);
                p.setColor(dark?0xff0f1418:0xff84867f);c.drawCircle(x,y,1.12f*d,p);
            }
        }
    }
}
