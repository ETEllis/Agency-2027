package xyz.etellis.agency.studio;

import android.content.Intent;
import android.os.Build;
import android.speech.RecognitionSupport;
import android.speech.RecognitionSupportCallback;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;

import java.util.List;
import java.util.Locale;

/** Checks offline language packs without recording or asking for a microphone. */
final class DeviceSpeech {
    enum Availability { UNAVAILABLE, UNKNOWN, READY, DOWNLOAD, PENDING }
    private final MainActivity a;
    private final Runnable changed;
    private final Runnable timeout=this::stop;
    private SpeechRecognizer active;
    private String language="";
    private Availability status=Availability.UNKNOWN;

    DeviceSpeech(MainActivity a,Runnable changed){this.a=a;this.changed=changed;}
    Availability status(){return status;}
    String language(){
        if(!language.isEmpty()&&Locale.forLanguageTag(language).getLanguage().equals(Locale.getDefault().getLanguage()))
            return language;
        return Locale.getDefault().toLanguageTag();
    }

    static String matchingLanguage(List<String> choices,Locale preferred){
        String found="";
        for(String choice:choices){
            if(choice==null||choice.isEmpty())continue;
            Locale locale=Locale.forLanguageTag(choice.replace('_','-'));
            if(locale.equals(preferred))return locale.toLanguageTag();
            if(found.isEmpty()&&locale.getLanguage().equals(preferred.getLanguage())&&
                    (preferred.getScript().isEmpty()||locale.getScript().isEmpty()||preferred.getScript().equals(locale.getScript())))
                found=locale.toLanguageTag();
        }
        return found;
    }

    static Intent intent(String language){
        return new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE,language)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE,true)
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS,true);
    }

    void stop(){
        a.ui.removeCallbacks(timeout);
        SpeechRecognizer prior=active;
        active=null;
        if(prior!=null)try{prior.destroy();}catch(RuntimeException ignored){}
    }

    void check(){
        stop();language="";
        status=SetupChoices.dictation(a)?Availability.UNKNOWN:Availability.UNAVAILABLE;
        if(status==Availability.UNAVAILABLE||Build.VERSION.SDK_INT<33)return;
        try{
            active=SpeechRecognizer.createOnDeviceSpeechRecognizer(a);
            a.ui.postDelayed(timeout,4500);
            Api33.check(this,active);
        }catch(RuntimeException unavailable){stop();}
    }

    void download(){
        if(Build.VERSION.SDK_INT<33||status!=Availability.DOWNLOAD)return;
        stop();
        try{
            active=SpeechRecognizer.createOnDeviceSpeechRecognizer(a);
            active.triggerModelDownload(intent(language()));
            status=Availability.PENDING;
            a.ui.postDelayed(timeout,4500);
            changed.run();
        }catch(RuntimeException unavailable){
            stop();a.toast("Android couldn’t start this language download. You can still type.");
        }
    }

    private static final class Api33 {
        static void check(DeviceSpeech owner,SpeechRecognizer recognizer){
            recognizer.checkRecognitionSupport(intent(owner.language()),owner.a.getMainExecutor(),new RecognitionSupportCallback(){
                @Override public void onSupportResult(RecognitionSupport support){
                    if(owner.active!=recognizer)return;
                    owner.stop();
                    Locale local=Locale.getDefault();
                    String installed=matchingLanguage(support.getInstalledOnDeviceLanguages(),local);
                    String pending=matchingLanguage(support.getPendingOnDeviceLanguages(),local);
                    String available=matchingLanguage(support.getSupportedOnDeviceLanguages(),local);
                    if(!installed.isEmpty()){owner.language=installed;owner.status=Availability.READY;}
                    else if(!pending.isEmpty()){owner.language=pending;owner.status=Availability.PENDING;}
                    else if(!available.isEmpty()){owner.language=available;owner.status=Availability.DOWNLOAD;}
                    else owner.status=Availability.UNAVAILABLE;
                    owner.changed.run();
                }
                @Override public void onError(int error){
                    if(owner.active==recognizer)owner.stop();
                }
            });
        }
    }
}
