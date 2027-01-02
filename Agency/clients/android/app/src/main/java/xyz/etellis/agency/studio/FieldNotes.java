package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.ImageDecoder;
import android.net.Uri;
import android.util.Base64;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.concurrent.Future;

/** A selected local file becomes an editable observation, never an automatic brief. */
final class FieldNotes {
    static final int PICK=41;
    private static final int LIMIT=5*1024*1024;
    private final MainActivity a;
    private String kind="",model="";
    private OfficeClient office;
    private volatile int generation;
    private Future<?> reading;

    FieldNotes(MainActivity activity){a=activity;}

    private String supportedModel(){
        if(!a.deviceOffice||!a.owner()||!a.online||a.client==null||!"office".equals(a.route)||
                !a.client.origin.matches("http://127[.]0[.]0[.]1:[0-9]{1,5}")||
                !"starter".equals(a.model)||!a.model.equals(a.state.optString("defaultModel")))return "";
        JSONObject p=a.find("profiles","starter");
        if(p==null||!p.optBoolean("ready")||!p.optBoolean("local")||!"starter".equals(p.optString("provider")))return "";
        String id=p.optString("model");
        return "qwen-light".equals(id)||"lfm-omni".equals(id)?id:"";
    }

    void draw(LinearLayout controls){
        if(supportedModel().isEmpty())return;
        Button add=a.button(controls,"",false,this::open);
        add.setLayoutParams(new LinearLayout.LayoutParams(a.dp(48),a.dp(48)));
        add.setPadding(a.dp(13),a.dp(13),a.dp(13),a.dp(13));
        add.setCompoundDrawablesRelative(a.glyph("plus",a.relay,22),null,null,null);
        add.setContentDescription("Add a field note on this device");
        add.setTooltipText("Add a field note on this device");
    }

    private void open(){
        String id=supportedModel();
        if(id.isEmpty()){a.toast("Select an installed photo model on this device.");return;}
        LinearLayout panel=a.vertical();
        AlertDialog choice=a.dialog("Field notes",panel);
        a.text(panel,"Agency reads the selected file on this device. Review the observation before adding it to your brief.",15,a.ink);
        a.text(panel,"JPEG or PNG · Up to 5 MB",14,a.muted);
        a.button(panel,"Describe a photo",true,()->{choice.dismiss();pick("image");});
        if("lfm-omni".equals(id)){
            a.gap(panel,10);
            a.text(panel,"16-bit PCM · Up to 30 seconds and 5 MB",14,a.muted);
            a.button(panel,"Transcribe a WAV",false,()->{choice.dismiss();pick("audio");});
        }
    }

    private void pick(String type){
        cancel();
        model=supportedModel();
        if(model.isEmpty()||"audio".equals(type)&&!"lfm-omni".equals(model))return;
        kind=type;office=a.client;
        boolean image="image".equals(type);
        Intent picker=new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                .setType(image?"image/*":"audio/*")
                .putExtra(Intent.EXTRA_MIME_TYPES,image?new String[]{"image/jpeg","image/png"}:
                        new String[]{"audio/wav","audio/x-wav","audio/wave","audio/vnd.wave"});
        try{a.startActivityForResult(picker,PICK);}
        catch(android.content.ActivityNotFoundException unavailable){cancel();a.toast("No file picker is available.");}
    }

    void cancel(){
        generation++;
        if(reading!=null)reading.cancel(true);
        reading=null;office=null;kind=model="";
    }

    private boolean current(int version){
        return version==generation&&!a.isDestroyed()&&!a.isFinishing()&&a.client==office&&
                !model.isEmpty()&&model.equals(supportedModel());
    }

    void result(int resultCode,Intent intent){
        Uri source=intent==null?null:intent.getData();
        if(resultCode!=Activity.RESULT_OK||source==null||!"content".equals(source.getScheme())){cancel();return;}
        int version=++generation;
        if(!current(version)){cancel();a.toast("Return to the same on-device model to add a field note.");return;}
        String type=kind;
        boolean photo="image".equals(type);
        LinearLayout progress=a.vertical();
        a.text(progress,"The file stays on this device. Your brief is unchanged.",15,a.muted);
        AlertDialog waiting=a.dialog(photo?"Reading photo…":"Listening to recording…",progress);
        waiting.setOnDismissListener(d->{if(version==generation)cancel();});
        OfficeClient office=this.office;
        reading=a.io.submit(()->{
            try{
                byte[] data;
                try(InputStream stream=a.getContentResolver().openInputStream(source)){
                    byte[] bytes=bounded(stream);
                    data=photo?jpeg(bytes):wav(bytes);
                }
                if(version!=generation||Thread.currentThread().isInterrupted())return;
                String prompt=photo?"Describe what is visible in this photo in a few concise sentences. Report uncertainty.":
                        "Transcribe the words in this recording. Mark unclear words.";
                JSONObject request=json("kind",type,"prompt",prompt,"data",Base64.encodeToString(data,Base64.NO_WRAP));
                if(version!=generation||Thread.currentThread().isInterrupted())return;
                String observation=a.setup.api.call(office,"setup/understand",request).optString("text").trim();
                if(observation.isEmpty())throw new IOException();
                a.ui.post(()->finish(version,waiting,observation,""));
            }catch(Exception failure){
                String note=failure instanceof BadFile?failure.getMessage():"The local model couldn’t read that file. Try a different file.";
                a.ui.post(()->finish(version,waiting,"",note));
            }
        });
    }

    private void finish(int version,AlertDialog waiting,String text,String error){
        if(version!=generation||a.isDestroyed())return;
        waiting.setOnDismissListener(null);
        waiting.dismiss();
        reading=null;
        if(!current(version)){cancel();return;}
        if(!error.isEmpty()){cancel();a.toast(error);return;}
        LinearLayout panel=a.vertical();
        a.text(panel,"Check the wording. Only the text you accept will be added.",15,a.muted);
        EditText note=a.edit(panel,"Observation",text,true);
        note.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        note.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
        note.setImeOptions(note.getImeOptions()|android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        AlertDialog dialog=a.dialog("Review field note",panel);
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        dialog.setOnDismissListener(d->{if(generation==version)cancel();note.setText("");});
        a.button(panel,"Add to brief",true,()->{
            if(!current(version)){dialog.dismiss();return;}
            String lines=a.value(note);
            if(lines.isEmpty()){note.setError("Enter an observation.");return;}
            EditText prompt=a.frame.findViewWithTag("office-brief");
            if(prompt==null){dialog.dismiss();return;}
            String separator=a.brief.isEmpty()?"":a.brief.endsWith("\n")?"\n":"\n\n";
            prompt.setText(a.brief+separator+("image".equals(kind)?"Photo observation":"Recording transcript")+"\n"+lines);
            prompt.setSelection(prompt.length());
            dialog.dismiss();
        });
    }

    private static final class BadFile extends IOException {
        BadFile(String reason){super(reason);}
    }

    static byte[] bounded(InputStream source)throws IOException{
        if(source==null)throw new BadFile("Choose a local file you can open.");
        ByteArrayOutputStream data=new ByteArrayOutputStream();
        byte[] block=new byte[16384];
        for(int count;(count=source.read(block))!=-1;){
            if(data.size()+count>LIMIT)throw new BadFile("Choose a file up to 5 MB.");
            data.write(block,0,count);
        }
        return data.toByteArray();
    }

    static byte[] jpeg(byte[] bytes)throws IOException{
        if(bytes.length<8||bytes.length>LIMIT)throw new BadFile("Choose a JPEG or PNG up to 5 MB.");
        // Decode with EXIF orientation, cap decoded pixels, and discard original metadata.
        ImageDecoder.Source source=ImageDecoder.createSource(ByteBuffer.wrap(bytes));
        Bitmap image=ImageDecoder.decodeBitmap(source,(decoder,info,src)->{
            if(!"image/jpeg".equals(info.getMimeType())&&!"image/png".equals(info.getMimeType()))
                throw new IllegalArgumentException("Choose a JPEG or PNG.");
            int w=info.getSize().getWidth(),h=info.getSize().getHeight();
            double scale=Math.min(1d,1280d/Math.max(w,h));
            decoder.setTargetSize(Math.max(1,(int)Math.round(w*scale)),Math.max(1,(int)Math.round(h*scale)));
            decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
        });
        try{
            ByteArrayOutputStream out=new ByteArrayOutputStream();
            if(!image.compress(Bitmap.CompressFormat.JPEG,87,out)||out.size()>LIMIT)
                throw new BadFile("Choose a smaller photo.");
            return out.toByteArray();
        }finally{image.recycle();}
    }

    static byte[] wav(byte[] bytes)throws IOException{
        BadFile invalid=new BadFile("Choose a 16-bit PCM WAV, mono or stereo, from 8 to 48 kHz.");
        if(bytes.length<44||bytes.length>LIMIT)throw invalid;
        ByteBuffer input=ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        if(input.getInt(0)!=0x46464952||input.getInt(4)!=bytes.length-8||input.getInt(8)!=0x45564157)throw invalid;
        int format=-1,audio=-1,length=0;
        for(int offset=12;offset<bytes.length;){
            if(offset>bytes.length-8)throw invalid;
            int type=input.getInt(offset),size=input.getInt(offset+4);
            offset+=8;
            if(size<0||size>bytes.length-offset)throw invalid;
            if(type==0x20746d66){
                if(format>=0||size<16)throw invalid;
                format=offset;
            }
            if(type==0x61746164){
                if(audio>=0||size==0)throw invalid;
                audio=offset;length=size;
            }
            offset+=size+(size&1);
            if(offset>bytes.length)throw invalid;
        }
        if(audio<0||format<0||input.getShort(format)!=1||input.getShort(format+14)!=16)throw invalid;
        int channels=input.getShort(format+2),hz=input.getInt(format+4);
        if(channels<1||channels>2||hz<8000||hz>48000||input.getShort(format+12)!=channels*2||
                input.getInt(format+8)!=hz*channels*2||length%(channels*2)!=0)throw invalid;
        if(length>30*hz*channels*2)throw new BadFile("Choose a recording up to 30 seconds.");
        // Keep only canonical PCM audio, stripping optional recorder metadata.
        return ByteBuffer.allocate(44+length).order(ByteOrder.LITTLE_ENDIAN)
                .putInt(0x46464952).putInt(36+length).putInt(0x45564157).putInt(0x20746d66).putInt(16)
                .put(bytes,format,16).putInt(0x61746164).putInt(length).put(bytes,audio,length).array();
    }
}
