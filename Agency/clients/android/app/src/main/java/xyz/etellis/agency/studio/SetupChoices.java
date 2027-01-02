package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;

import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.content.pm.PackageManager;
import android.os.Build;
import android.speech.SpeechRecognizer;
import android.speech.tts.TextToSpeech;
import android.speech.tts.Voice;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;

/** Selection rules shared by setup and Director. No account or network access. */
final class SetupChoices {
    private SetupChoices() {}

    static boolean chatAppInstalled(Context context) {
        try {
            return context.getPackageManager().getApplicationInfo("com.openai.chatgpt",0).enabled;
        } catch(PackageManager.NameNotFoundException | RuntimeException unavailable) {return false;}
    }

    static boolean hasVoiceEngine(Context context){
        try{
            return !context.getPackageManager().queryIntentServices(
                    new Intent(TextToSpeech.Engine.INTENT_ACTION_TTS_SERVICE),0).isEmpty();
        }catch(RuntimeException unavailable){return false;}
    }
    static Intent voiceInstaller(Context context){
        try{
            PackageManager manager=context.getPackageManager();
            Intent install=new Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA);
            if(install.resolveActivity(manager)!=null)return install;
            Intent store=new Intent(Intent.ACTION_VIEW,Uri.parse("https://play.google.com/store/apps/details?id=com.google.android.tts"))
                    .addCategory(Intent.CATEGORY_BROWSABLE);
            if(store.resolveActivity(manager)!=null)return store;
        }catch(RuntimeException unavailable){}
        return null;
    }
    static boolean omni(MainActivity a){
        if(!a.owner()||!a.deviceOffice||a.client==null||!a.client.origin.startsWith("http://127.0.0.1:")||
                !"starter".equals(a.state.optString("defaultModel")))return false;
        JSONObject profile=a.find("profiles","starter");
        return profile!=null&&profile.optBoolean("ready")&&profile.optBoolean("local")&&
                "starter".equals(profile.optString("provider"))&&"lfm-omni".equals(profile.optString("model"));
    }
    static boolean dictation(Context context) {
        try {
            return Build.VERSION.SDK_INT>=31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context);
        } catch(RuntimeException unavailable) {return false;}
    }

    static List<Voice> offlineVoices(Iterable<Voice> voices,Locale locale) {
        List<Voice> result=new ArrayList<>();
        if(voices==null)return result;
        for(Voice v:voices){
            if(v==null||v.getLocale()==null||v.getName()==null||v.getName().isEmpty()||
                    v.isNetworkConnectionRequired()||v.getFeatures()!=null&&
                    v.getFeatures().contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED))continue;
            result.add(v);
        }
        result.sort(Comparator.comparing((Voice v)->!v.getLocale().getLanguage().equals(locale.getLanguage()))
                .thenComparing(v->!v.getLocale().getCountry().equals(locale.getCountry()))
                .thenComparing(v->!v.getLocale().getScript().equals(locale.getScript()))
                .thenComparing(Comparator.comparingInt(Voice::getQuality).reversed())
                .thenComparingInt(Voice::getLatency).thenComparing(Voice::getName));
        return result;
    }

    static Voice preferredVoice(List<Voice> voices,String requested,Locale locale) {
        for(Voice voice:voices)if(voice.getName().equals(requested))return voice;
        for(Voice voice:voices)if(voice.getLocale().getLanguage().equals(locale.getLanguage()))return voice;
        return null; // Offer other languages explicitly. Never pick an unrelated language silently.
    }

    static JSONObject readyLocal(JSONObject state,List<JSONObject> scans,JSONObject starter) {
        JSONObject first=null;
        for(JSONObject p:items(state,"profiles")){
            if(!p.optBoolean("local")||!p.optBoolean("ready")||p.optString("id").isEmpty())continue;
            String provider=p.optString("provider");
            if("starter".equals(provider)&&starter!=null&&!"ready".equals(starter.optString("state")))continue;
            boolean stale=false;
            for(JSONObject row:scans){
                if(!"local".equals(row.optString("method"))||!row.has("live"))continue;
                if(!p.optString("id").equals(row.optString("profileID"))&&
                        !(provider.equals(row.optString("provider"))&&p.optString("baseURL").equals(row.optString("baseURL"))))continue;
                stale=!row.optBoolean("live")||!FirstRun.contains(items(row,"models"),p.optString("model"));
                break;
            }
            if(stale)continue;
            if(p.optString("id").equals(state.optString("defaultModel","local")))return p;
            if(first==null||p.optInt("context")>first.optInt("context"))first=p;
        }
        return first;
    }

    static JSONObject installedModel(JSONObject row) {
        if(!"local".equals(row.optString("method"))||"starter".equals(row.optString("provider"))||
                !row.optBoolean("live",true))return null;
        for(JSONObject model:items(row,"models")){
            String id=model.optString("id");
            String name=id.toLowerCase(Locale.ROOT);
            if(id.isEmpty()||name.contains("embed")||name.contains("rerank"))continue;
            if(FirstRun.localEndpoint(row.optString("provider"),row.optString("baseURL"),id))return model;
        }
        return null;
    }

    static String size(long bytes) {
        if(bytes<=0)return "";
        if(bytes>=1_000_000_000L)return String.format(Locale.getDefault(),"%.1f GB",bytes/1_000_000_000d);
        if(bytes>=1_000_000L)return String.format(Locale.getDefault(),"%.0f MB",bytes/1_000_000d);
        return Math.max(1,bytes/1000)+" KB";
    }

    // Only an exact built-in id, adapter and destination may use automatic
    // credential lookup. A saved custom host is never treated as a preset.
    static boolean automaticCatalog(String id,String provider,String base) {
        String endpoint;
        switch(id){
            case "responses":case "openai":endpoint="https://api.openai.com/v1";break;
            case "anthropic":endpoint="https://api.anthropic.com/v1";break;
            case "gemini":endpoint="https://generativelanguage.googleapis.com/v1beta";break;
            case "openrouter":endpoint="https://openrouter.ai/api/v1";break;
            default:
                if(!"compatible".equals(provider))return false;
                switch(id){
                    case "refuseless":endpoint="https://api.refuseless.com/v1";break;
                    case "deepseek":endpoint="https://api.deepseek.com";break;
                    case "zai":endpoint="https://api.z.ai/api/paas/v4";break;
                    case "moonshot":endpoint="https://api.moonshot.ai/v1";break;
                    case "qwen":endpoint="https://dashscope-intl.aliyuncs.com/compatible-mode/v1";break;
                    case "minimax":endpoint="https://api.minimax.io/v1";break;
                    case "xai":endpoint="https://api.x.ai/v1";break;
                    case "mistral":endpoint="https://api.mistral.ai/v1";break;
                    case "groq":endpoint="https://api.groq.com/openai/v1";break;
                    case "together":endpoint="https://api.together.ai/v1";break;
                    case "fireworks":endpoint="https://api.fireworks.ai/inference/v1";break;
                    default:return false;
                }
                return endpoint.equals(base);
        }
        return id.equals(provider)&&(base.isEmpty()||endpoint.equals(base));
    }
}
