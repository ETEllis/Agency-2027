package xyz.etellis.agency.studio;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.view.View;

/** Full-bleed office interior. The sailboat stays visible in a narrow window. */
final class Coast extends View {
    private final Paint veil = new Paint();
    private final RectF room = new RectF();
    private Drawable image;
    private boolean dark, panorama;
    private int limestone;
    private LinearGradient shade, horizon;

    Coast(Context context, boolean dark) {
        super(context);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        update(dark);
    }

    void update(boolean night) {
        dark = night;
        image = null;
        limestone = night ? 0xff151819 : 0xfff5efe4;
        compose(getWidth(), getHeight());
        invalidate();
    }

    void wide(boolean expanded) {
        if (panorama == expanded) return;
        panorama = expanded;
        compose(getWidth(), getHeight());
        invalidate();
    }

    @Override protected void onSizeChanged(int w, int h, int oldW, int oldH) {
        compose(w,h);
    }

    private void compose(int w, int h) {
        if(w<=0 || h<=0 || getVisibility()!=VISIBLE) return;
        if(image==null)image=((MainActivity)getContext()).palette.getDrawable(R.drawable.agency_coast);
        float ratio = (float)image.getIntrinsicWidth()/Math.max(1,image.getIntrinsicHeight());
        boolean portrait=ratio<1;
        if(portrait){
            float hArt=Math.max(h,w/ratio),wArt=hArt*ratio;
            float x=(w-wArt)*.5f, y=Math.min(0,h*.225f-hArt*.221f);
            room.set(x,y,x+wArt,y+hArt);
            image.setBounds(Math.round(room.left),Math.round(room.top),Math.round(room.right),Math.round(room.bottom));
            int transparent=limestone&0x00ffffff;
            shade=new LinearGradient(0,0,0,Math.max(1,h*.18f),
                new int[]{dark?0xc9131618:0xb8fff3da,transparent},null,Shader.TileMode.CLAMP);
            horizon=new LinearGradient(0,0,0,h,
                new int[]{transparent,transparent,dark?0xc5151819:0xd6fff5df,dark?0xe0151819:0xe2fbf1df},
                new float[]{0,.39f,.57f,1},Shader.TileMode.CLAMP);
            return;
        }
        float artHeight = panorama ? Math.max(h,w/ratio) : Math.max(w/ratio,Math.min(w*1.04f,h*.48f));
        float artWidth = artHeight*ratio;
        float x = Math.max(w-artWidth,Math.min(0,w*.79f-artWidth*.79f));
        float y = panorama ? Math.min(0,(h-artHeight)*.46f) : 0;
        room.set(x,y,x+artWidth,y+artHeight);
        image.setBounds(Math.round(room.left),Math.round(room.top),Math.round(room.right),Math.round(room.bottom));
        int transparent = limestone & 0x00ffffff;
        int left = dark ? 0xb0141719 : 0x8afff5e5;
        int middle = dark ? 0x54141719 : 0x37fff5e5;
        shade = new LinearGradient(0,0,w,0,
                new int[]{left,middle,transparent},new float[]{0,.46f,.72f},Shader.TileMode.CLAMP);
        horizon = new LinearGradient(0,0,0,Math.max(1,room.bottom),
                new int[]{transparent,transparent,limestone},
                new float[]{0,panorama?.67f:.58f,1f},Shader.TileMode.CLAMP);
    }

    @Override protected void onDraw(Canvas canvas) {
        canvas.drawColor(limestone);
        if(image==null)compose(getWidth(),getHeight());
        if (image==null || shade==null) return;
        image.draw(canvas);
        veil.setShader(shade);
        canvas.drawRect(room,veil);
        veil.setShader(horizon);
        canvas.drawRect(room,veil);
        veil.setShader(null);
    }
}
