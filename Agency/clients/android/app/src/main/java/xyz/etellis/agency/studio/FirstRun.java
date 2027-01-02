package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.item;
import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.net.Uri;
import android.speech.tts.TextToSpeech;
import android.speech.tts.Voice;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.UUID;
import java.util.function.Consumer;

/** Device-local setup UI. Provider credentials travel only to the paired office. */
final class FirstRun {
    private static final String ROUTE="onboarding";
    private static final String[] PROVIDERS={"responses","openai","anthropic","gemini","openrouter","compatible","ollama","lmstudio","mlx"};
    private static final String[] LABELS={"OpenAI Responses","OpenAI Chat","Anthropic","Google Gemini","OpenRouter","OpenAI-compatible","Ollama","LM Studio","MLX"};
    private static final String SAMPLE="Agency. Your intent, multiplied.";
    private static final String DEVICE="device";
    private enum Page { ACCOUNT, MODEL, CHECK, VOICE, AWAY, CONTACT }
    private final MainActivity a;
    private final SetupStart start;
    private final SetupAway away;
    private final ContactDesk contacts;
    private boolean contactFromSetup;
    private final DeviceSpeech dictation;
    private final Runnable voiceTimeout=this::voiceTimedOut;
    private final SetupLookup lookup;
    private JSONObject voiceCatalog;
    private boolean modelOptions,replaceModelKey,voiceChosen,launchBrowser;
    private boolean advanced,showConnections,chatInstalled;
    private Page page=Page.ACCOUNT;
    private String returnTo="office",busy="",error="";
    private boolean initial,hidden,waiting,requestedLogin;
    private int epoch;
    private final Runnable poll=()->status(null);
    private TextView codeView;
    private EditText credential;
    private JSONObject account,inventory,connection;
    private String sourceProfile="",connectorName="";
    private boolean libraryOnly,replaceVoiceKey;
    private String offlineIssue="",loginNote="";
    private String provider="",url="",manualID="",effort="auto",label="",pendingProfile="",tested="";
    private JSONObject catalog,selected;
    private boolean manual;
    private String fast="",voiceProvider=DEVICE,voiceModel="",query="",cursor="";
    private JSONObject speech,chosenVoice;
    private List<JSONObject> voices=new ArrayList<>();
    private TextToSpeech preview;
    private List<Voice> installed=new ArrayList<>();
    private String chosenDeviceVoice="";
    private boolean loadingVoice,previewReady,voiceChecked;
    private Intent installer;
    private long audioGeneration;

    // Rehearsals can supply a transport that never touches the network. The
    // only runtime implementation routes through the authenticated client.
    static class Transport {
        boolean hasVoiceEngine(MainActivity a){return SetupChoices.hasVoiceEngine(a);}
        boolean hasRecognizer(MainActivity a){return SetupChoices.dictation(a);}
        LocalUtterance.Source microphone()throws Exception{return LocalUtterance.microphone();}
        String localTranscript(OfficeClient client,byte[] pcm,OfficeClient.Stream request)throws Exception{
            return client.localTranscript(pcm,request);
        }
        Intent voiceInstaller(MainActivity a){return SetupChoices.voiceInstaller(a);}
        JSONObject call(OfficeClient client,String path,JSONObject body) throws Exception {
            if("state".equals(path))return client.state(true);
            if("action".equals(path))return client.action(body);
            return client.request(path,body);
        }
        JSONObject contact(OfficeClient client,JSONObject body,String requestID) throws Exception {
            return new JSONObject(new String(client.raw("contact/action",body,requestID),StandardCharsets.UTF_8));
        }
        byte[] preview(OfficeClient client,JSONObject body) throws Exception {
            return client.raw("voice/speak",body,null);
        }
        void turn(OfficeClient client,JSONObject body,OfficeClient.Stream socket,OfficeClient.VoiceHandler handler)throws Exception{
            client.voice(body,socket,handler);
        }
    }
    final Transport api;
    FirstRun(MainActivity host){this(host,new Transport());}
    FirstRun(MainActivity host,Transport transport){
        a=host;api=transport;
        start=new SetupStart(a,this);lookup=new SetupLookup(a,this);away=new SetupAway(a,this);
        contacts=new ContactDesk(a,this);
        dictation=new DeviceSpeech(a,()->{
            if(ready()&&(page==Page.ACCOUNT||page==Page.VOICE&&DEVICE.equals(voiceProvider)))redraw(true);
        });
    }
    String dictationLanguage(){return dictation.language();}
    boolean needsVoice(){
        return !voiceChosen&&!loadingVoice&&voiceChecked&&SetupChoices.preferredVoice(installed,chosenDeviceVoice,Locale.getDefault())==null;
    }
    boolean useOmniWhenReady(){return a.deviceOffice&&!voiceChosen&&(needsVoice()||loadingVoice&&chosenDeviceVoice.isEmpty());}
    void androidVoiceAction(LinearLayout panel){
        if(installer==null){
            hint(panel,"Android has no voice installer here. You can still type.");return;
        }
        boolean play=Intent.ACTION_VIEW.equals(installer.getAction());
        button(panel,play?"Get Android voices on Google Play":"Install Android voices",false,()->{
            try{a.startActivity(installer);}
            catch(RuntimeException unavailable){message("The voice installer isn’t available. You can still type.");}
        });
    }
    boolean canDictate(){return dictation.status()==DeviceSpeech.Availability.READY||dictation.status()==DeviceSpeech.Availability.UNKNOWN;}
    private void dictationStatus(LinearLayout panel,boolean detail){
        switch(dictation.status()){
            case UNAVAILABLE:hint(panel,"Offline dictation is unavailable. You can type instead.");break;
            case DOWNLOAD:
                button(panel,"Download offline dictation · "+Locale.forLanguageTag(dictation.language()).getDisplayLanguage(),false,dictation::download);
                break;
            case PENDING:
                hint(panel,"Android is preparing offline dictation. You can already type.");
                if(detail)button(panel,"Check dictation",false,dictation::check);
                break;
            case READY:
                if(detail)hint(panel,"Offline dictation · "+Locale.forLanguageTag(dictation.language()).getDisplayName());
                break;
            default:break;
        }
    }

    static String preferenceKey(String host,String device){
        return "agency.setup.2."+UUID.nameUUIDFromBytes((host+"\n"+device).getBytes(StandardCharsets.UTF_8));
    }
    String preferenceKey(){
        return preferenceKey(a.deviceOffice?"embedded":a.client.origin,a.me.optString("id","owner"));
    }
    private SharedPreferences prefs(){return a.getPreferences(Context.MODE_PRIVATE);}
    private String playbackKey(){
        String key=preferenceKey();
        return prefs().contains(key+".host")?key:key.replace("agency.setup.2.","agency.setup.1.");
    }
    String localVoice(){return a.client==null?"":prefs().getString(playbackKey()+".voice","");}
    boolean hostPlayback(){return a.client!=null&&a.owner()&&prefs().getBoolean(playbackKey()+".host",false);}
    static boolean contains(List<JSONObject> profiles,String id){
        for(JSONObject p:profiles)if(id.equals(p.optString("id")))return true;
        return false;
    }
    static String defaultProfile(List<JSONObject> profiles,String requested){
        for(JSONObject p:profiles)if(p.optBoolean("ready")&&requested.equals(p.optString("id")))return requested;
        for(JSONObject p:profiles)if(p.optBoolean("ready")&&p.optBoolean("local"))return p.optString("id");
        for(JSONObject p:profiles)if(p.optBoolean("ready"))return p.optString("id");
        if(contains(profiles,requested))return requested;
        return profiles.isEmpty()?"":profiles.get(0).optString("id");
    }
    static boolean verificationLink(String raw){
        try{
            URI url=new URI(raw);
            return "https".equals(url.getScheme())&&"auth.openai.com".equals(url.getRawAuthority())
                    &&"/codex/device".equals(url.getRawPath())&&url.getRawQuery()==null&&url.getRawFragment()==null;
        }catch(Exception bad){return false;}
    }
    static boolean browserLink(String raw){
        try{
            URI url=new URI(raw);
            if(!"https".equals(url.getScheme())||!"auth.openai.com".equals(url.getRawAuthority())||
                    !"/api/accounts/authorize".equals(url.getRawPath())||url.getRawFragment()!=null)return false;
            java.util.Set<String> fields=new java.util.HashSet<>();
            for(String pair:url.getRawQuery().split("&")){
                String field=pair.split("=",2)[0];
                if(!field.matches("[A-Za-z0-9._-]+")||!fields.add(field))return false;
            }
            Uri query=Uri.parse(raw);
            for(String field:new String[]{"redirect_uri","client_id","response_type","state","nonce","ext_agent_host_id","code_challenge","code_challenge_method"}){
                if(query.getQueryParameters(field).size()!=1||query.getQueryParameter(field).isEmpty())return false;
            }
            String client=query.getQueryParameter("client_id");
            if(!"dynamic_agent_client".equals(client)&&!client.matches("oaiapp_[A-Za-z0-9_-]+"))return false;
            if(!"code".equals(query.getQueryParameter("response_type"))||
                    !"S256".equals(query.getQueryParameter("code_challenge_method")))return false;
            URI target=new URI(query.getQueryParameter("redirect_uri"));
            return "http".equals(target.getScheme())&&target.getPort()>0&&target.getPort()<=65535&&
                    ("127.0.0.1:"+target.getPort()).equals(target.getRawAuthority())&&
                    "/auth/callback".equals(target.getRawPath())&&target.getRawQuery()==null&&target.getRawFragment()==null;
        }catch(Exception invalid){return false;}
    }
    static String[] levels(JSONObject info){
        List<String> values=new ArrayList<>();values.add("auto");
        JSONArray list=info==null?null:info.optJSONArray("efforts");
        for(int i=0;list!=null&&i<list.length();i++){
            String value=list.optString(i,"");
            if(!value.isEmpty()&&!"inherit".equals(value)&&!values.contains(value))values.add(value);
        }
        return values.toArray(new String[0]);
    }
    static String effortLabel(String provider,String[] levels,String id){
        if("auto".equals(id))return "Automatic";
        if("inherit".equals(id))return "Inherit";
        if("ollama".equals(provider)&&levels.length==3&&"none".equals(levels[1])&&"high".equals(levels[2]))
            return "none".equals(id)?"Off":"high".equals(id)?"On":id;
        return id;
    }
    static void pickLevel(MainActivity a,String provider,String[] choices,Consumer<String> result){
        String[] names=new String[choices.length];
        for(int i=0;i<choices.length;i++)names[i]=effortLabel(provider,choices,choices[i]);
        a.options("Reasoning",names,name->{
            for(int i=0;i<names.length;i++)if(names[i].equals(name)){result.accept(choices[i]);return;}
        });
    }
    static int contextLimit(String provider,String endpoint,String id,int available){
        if(localEndpoint(provider,endpoint,id))return available>0?Math.min(4096,available):4096;
        return available>0&&available<=4000000?available:0;
    }
    static String providerName(String id){
        if("codex".equals(id))return "ChatGPT";
        if("starter".equals(id))return "On this device";
        for(int i=0;i<PROVIDERS.length;i++)if(PROVIDERS[i].equals(id))return LABELS[i];
        return id;
    }
    static boolean localEndpoint(String provider,String endpoint,String model){
        String name=model.toLowerCase(Locale.ROOT);
        if(name.contains(":cloud")||name.contains("-cloud")||name.contains("@cloud"))return false;
        if(endpoint.isEmpty())return "starter".equals(provider)||"ollama".equals(provider)||"lmstudio".equals(provider)||"mlx".equals(provider);
        try{
            URI uri=new URI(endpoint);
            String host=uri.getHost();
            return ("http".equals(uri.getScheme())||"https".equals(uri.getScheme()))
                    &&("localhost".equalsIgnoreCase(host)||"127.0.0.1".equals(host)||"[::1]".equals(host))
                    &&uri.getRawUserInfo()==null&&uri.getRawQuery()==null&&uri.getRawFragment()==null;
        }catch(Exception bad){return false;}
    }
    boolean active(){return ROUTE.equals(a.route);}
    String destination(){return returnTo;}
    boolean offer(){
        if(!a.owner()||prefs().contains(preferenceKey()))return false;
        begin(true);return true;
    }
    void open(){begin(false);}
    void openModels(){begin(false);showConnections=true;}
    void openVoice(String id){
        if(active()||!a.owner()||a.client==null)return;
        reset();a.voice.close();hidden=false;returnTo=a.route;
        a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        page=Page.VOICE;chosenDeviceVoice=localVoice();
        dictation.check();deviceVoices(true);redraw(false);
        send("Finding voice services…","Couldn’t open this voice service. Try again.",c->api.call(c,"voice/settings",null),prefs->{
            speech=prefs;
            fast=prefs.optString("fast");
            if(!contains(a.models(),fast))fast=defaultProfile(a.models(),a.state.optString("defaultModel","local"));
            JSONObject row=item(speech,"providers",id);
            if(row==null||!row.optBoolean("tts")){message("Choose an available voice service.");return;}
            pickVoiceProvider(row);replaceVoiceKey=true;redraw(false);
        });
    }
    boolean inContacts(){return active()&&page==Page.CONTACT;}
    boolean canUseContacts(){return inContacts()&&a.owner()&&ready()&&!hidden&&busy.isEmpty()&&a.online;}
    String closeLabel(){return inContacts()?"Close":"Set up later";}
    void openContacts(){
        if(!a.owner()||a.client==null||!busy.isEmpty())return;
        boolean existingSetup=active();
        if(!existingSetup){
            reset();a.voice.close();hidden=false;returnTo=a.route;
            a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        }
        contactFromSetup=existingSetup;
        cancelRequests();clearDraft();stopPreview();dictation.stop();
        page=Page.CONTACT;initial=false;error="";redraw(false);contacts.load();
    }
    void openAway(){
        if(!a.owner()||a.client==null||!busy.isEmpty())return;
        if(!active()){
            reset();a.voice.close();hidden=false;returnTo=a.route;
            a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        }
        cancelRequests();clearDraft();stopPreview();
        page=Page.AWAY;initial=false;error="";redraw(false);away.load();
    }
    private void begin(boolean automatic){
        if(active()||a.client==null)return;
        reset();
        a.voice.close();
        hidden=false;initial=automatic;returnTo=a.route;
        a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        page=a.owner()?Page.ACCOUNT:Page.VOICE;
        chosenDeviceVoice=localVoice();
        dictation.check();
        chatInstalled=a.owner()&&SetupChoices.chatAppInstalled(a);
        if(!a.owner()){redraw(false);deviceVoices(true);return;}
        a.setupPage(ROUTE,false);
        deviceVoices(true);
        status(null);
    }
    private void exit(boolean completed){
        if(!active())return;
        prefs().edit().putBoolean(preferenceKey(),completed).apply();
        String destination=completed&&!initial&&("setup".equals(returnTo)||"models".equals(returnTo)||"voice".equals(returnTo))?"office":returnTo;
        reset();
        a.applyIncomingLink(false);
        if(completed&&"office".equals(destination))a.show(destination);
        else a.setupPage(destination,false);
    }
    boolean atStart(){return ready()&&a.online&&a.owner()&&!hidden&&page==Page.ACCOUNT&&!waiting&&busy.isEmpty();}
    void finishLocal(String id,boolean officeSpeech){
        JSONObject selected=a.find("profiles",id);
        if(selected==null||!selected.optBoolean("ready")||!selected.optBoolean("local")){
            message("The local model changed. Scan again.");return;
        }
        if(a.brief.trim().isEmpty()||a.find("profiles",a.model)==null||!a.find("profiles",a.model).optBoolean("ready"))a.model=id;
        if(!voiceChosen)prefs().edit().putString(preferenceKey()+".voice",chosenDeviceVoice).putBoolean(preferenceKey()+".host",officeSpeech).apply();
        exit(true);
    }
    void skip(){
        if(inContacts()){
            if(contactFromSetup)toAccount();
            else{String destination=returnTo;reset();a.setupPage(destination,false);}
            return;
        }
        exit(false);
    }
    void switchOffice(){a.links.paste();}
    void back(){
        if(inContacts()){if(!contacts.back())skip();return;}
        if(page==Page.ACCOUNT||!a.owner()){skip();return;}
        toAccount();
    }
    private void toAccount(){
        clearDraft();cancelRequests();stopPreview();
        page=Page.ACCOUNT;initial=false;error="";
        redraw(false);status(null);
    }
    void foreground(){
        hidden=false;
        if(!active())return;
        if(inContacts()){if(busy.isEmpty())contacts.load();return;}
        if(page==Page.ACCOUNT||page==Page.VOICE)dictation.check();
        redraw(true);
        if(page==Page.ACCOUNT&&busy.isEmpty())status(null);
        else if(page==Page.VOICE&&!previewReady&&!loadingVoice)deviceVoices(true);
    }
    void background(){
        hidden=true;a.ui.removeCallbacks(poll);start.pause();dictation.stop();contacts.background();
        if(credential!=null)clearKeyResults();
        clearSecret();hideCode();stopPreview();voiceChecked=false;
    }
    private void cancelRequests(){
        epoch++;busy="";waiting=false;start.reset();
        a.ui.removeCallbacks(poll);
    }
    private void hideCode(){
        if(codeView!=null)codeView.setText("");
        codeView=null;
        if(account!=null){account.remove("verificationUri");account.remove("userCode");}
    }
    private void clearSecret(){
        lookup.reset();
        EditText old=credential;
        credential=null;
        if(old!=null)old.setText("");
    }
    private void clearDraft(){
        contacts.clear();away.clear();clearSecret();hideCode();account=null;catalog=null;selected=null;
        provider=url=manualID=label=pendingProfile=tested="";effort="auto";manual=false;
        sourceProfile=connectorName="";connection=null;libraryOnly=false;replaceVoiceKey=false;
        speech=null;chosenVoice=null;voiceCatalog=null;voices.clear();modelOptions=false;replaceModelKey=false;
        fast=voiceModel=cursor=query="";voiceProvider=DEVICE;
    }
    void reset(){
        cancelRequests();clearDraft();stopPreview();dictation.stop();
        a.voice.silence();
        error="";initial=false;requestedLogin=false;chosenDeviceVoice="";inventory=null;offlineIssue="";loginNote="";voiceChecked=false;installer=null;
        advanced=false;showConnections=false;voiceChosen=false;launchBrowser=false;
        a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
    }
    void redraw(boolean keep){if(!hidden)a.setupPage(ROUTE,keep);}
    void message(String text){error=text;redraw(true);}
    private boolean ready(){return active()&&a.client!=null&&!a.isDestroyed()&&!a.isFinishing();}
    <T> void send(String progress,String failure,MainActivity.Request<T> task,Consumer<T> accept){
        if(!ready()||!busy.isEmpty())return;
        if(!a.online){message("Reconnect to your office to continue.");return;}
        final int generation=++epoch;
        OfficeClient office=a.client;
        busy=progress;error="";
        if(!progress.isEmpty())redraw(true);
        a.io.execute(()->{
            try{
                T result=task.send(office);
                a.ui.post(()->{
                    if(!ready()||generation!=epoch||a.client!=office)return;
                    busy="";
                    accept.accept(result);
                });
            }catch(Exception problem){
                a.ui.post(()->{
                    if(!ready()||generation!=epoch||a.client!=office)return;
                    busy="";waiting=false;
                    if(problem instanceof OfficeClient.Failure&&((OfficeClient.Failure)problem).status==401){
                        a.failed(problem);return;
                    }
                    String suffix=problem instanceof OfficeClient.Failure?" (HTTP "+((OfficeClient.Failure)problem).status+")":"";
                    message(failure+suffix);
                });
            }
        });
    }
    private void action(JSONObject payload,String progress,String failure,Consumer<JSONObject> result){
        send(progress,failure,c->{
            JSONObject response=api.call(c,"action",payload);
            return new JSONObject[]{response,api.call(c,"state",null)};
        },both->{a.apply(both[1],false);result.accept(both[0]);});
    }
    void withPolicy(boolean local,Runnable after){
        if(!ready()||hidden)return;
        if(local||!a.state.optBoolean("localOnly",true)){after.run();return;}
        final int generation=epoch;
        a.confirm("Allow hosted providers?","This changes routing for this office. A hosted model or voice can receive work you send and may incur charges.","Allow hosted",()->{
            if(!ready()||hidden||!a.owner()||generation!=epoch)return;
            action(json("action","localOnly","enabled",false),"Updating routing…","Couldn’t change office routing.",r->{
                if(a.state.optBoolean("localOnly",true))message("This office still allows only local providers.");
                else after.run();
            });
        });
    }
    void draw(){
        if(!active())return;
        LinearLayout support=a.split(.48f);
        a.brand();
        if(a.wide())a.placeWindow(support);
        a.gap(a.column,a.wide()?16:12);
        String stage=page==Page.CONTACT?"Email, texts and calls":page==Page.AWAY?"Optional":page==Page.ACCOUNT?(a.deviceOffice?"This device":"Your office"):page==Page.VOICE?"Voice":"Model";
        a.label(a.column,a.owner()?stage:"This device");
        String heading=page==Page.CONTACT?"Contact desk":page==Page.AWAY?"An always-on office":page==Page.ACCOUNT?"Set up Agency":page==Page.VOICE?"Give Director a voice":
                page==Page.CHECK?"Check your model":connectorName.isEmpty()?providerName(provider):connectorName;
        a.title(heading);
        a.gap(a.column,12);
        LinearLayout body=a.frosted(a.column);
        if(!a.owner())deviceVoice(body);
        else if(page==Page.ACCOUNT)account(body);
        else if(page==Page.AWAY)away.draw(body);
        else if(page==Page.CONTACT)contacts.draw(body);
        else if(page==Page.MODEL)model(body);
        else if(page==Page.CHECK)check(body);
        else voice(body);
        if(!error.isEmpty()||!busy.isEmpty()){
            TextView t=a.text(body,error.isEmpty()?busy:error,15,error.isEmpty()?a.muted:a.problem);
            t.setTextIsSelectable(false);t.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        }
        if(page!=Page.ACCOUNT&&a.owner()&&(!inContacts()||contactFromSetup))a.button(a.column,"Back to connections",false,this::toAccount);
        a.gap(a.column,8);
    }
    Button button(LinearLayout parent,String text,boolean primary,Runnable action){
        Button b=a.button(parent,text,primary,action);
        b.setEnabled(busy.isEmpty());
        if(!busy.isEmpty())b.setAlpha(.58f);
        if(!primary)b.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);
        return b;
    }
    void hint(LinearLayout panel,String text){
        a.text(panel,text,14,a.muted).setTextIsSelectable(false);
    }
    private void choice(LinearLayout panel,String text,Runnable task){
        Button b=button(panel,text,false,task);
        b.setTextColor(a.ink);
        b.setCompoundDrawablesRelative(null,null,a.glyph("down",a.muted,17),null);
    }
    private Button entry(LinearLayout panel,String name,String mark,Runnable task){
        Button row=button(panel,name,false,task);
        row.setCompoundDrawablesRelative(a.glyph(mark,a.relay,19),null,a.glyph("arrow",a.muted,16),null);
        row.setCompoundDrawablePadding(a.dp(11));
        row.setTextColor(a.ink);
        return row;
    }
    private void keyField(LinearLayout panel,String name){
        EditText old=credential;
        EditText field=a.secret(panel,name);
        credential=field;
        field.setTag("setup-key");
        field.setEnabled(busy.isEmpty());
        if(old!=null&&!hidden){
            field.setText(old.getText().toString());
            old.setText("");
        }
        lookup.bind(panel);
        a.observe(field,value->{
            if(credential!=field||hidden)return;
            clearKeyResults();
            boolean auto=automaticLookup();
            lookup.changed(auto&&!key().isEmpty());
            if(!auto&&!key().isEmpty())lookup.show("Confirm the address, then tap Find models.",false);
        });
    }
    private void clearKeyResults(){
        error="";
        if(page==Page.MODEL){
            catalog=null;selected=null;manual=false;manualID="";effort="auto";
        }else{
            voiceCatalog=null;voiceModel="";voices.clear();cursor="";query="";
            if(!libraryOnly)chosenVoice=null;
        }
    }
    private String key(){return credential==null?"":a.value(credential);}
    boolean keyActive(){return ready()&&!hidden&&a.owner()&&credential!=null&&!key().isEmpty()&&busy.isEmpty();}
    private boolean automaticLookup(){
        if(page==Page.VOICE)return "elevenlabs".equals(voiceProvider)||"fish".equals(voiceProvider)||"openai".equals(voiceProvider);
        return SetupChoices.automaticCatalog(connection==null?provider:connection.optString("id"),provider,url);
    }
    void readKey(boolean explicit){
        if(!keyActive()||!explicit&&!automaticLookup())return;
        String value=key();
        if(value.length()>8192||value.indexOf('\n')>=0||value.indexOf('\r')>=0||value.indexOf('\0')>=0){
            lookup.show("Check that you pasted one complete key.",true);return;
        }
        if(value.startsWith("abl_")&&(page!=Page.MODEL||!"compatible".equals(provider)||!"https://api.refuseless.com/v1".equals(url))){
            lookup.show("This looks like a Refuseless key. Choose Refuseless before pasting it.",true);return;
        }
        if(page==Page.VOICE){
            if(!automaticLookup()){lookup.show("Choose a supported voice service.",true);return;}
            lookup.approved(false,()->voiceCatalog(false));
            return;
        }
        if(!validEndpoint())return;
        if(connection!=null&&!automaticLookup()&&!connection.optString("id").startsWith("saved-")){
            lookup.show("This provider’s address changed. Verify it in Advanced before connecting.",true);return;
        }
        lookup.approved(localEndpoint(provider,url,""),()->{
            String service=provider;
            JSONObject body=json("provider",provider,"baseURL",url,"key",key(),"model","",
                    "profileID",sourceProfile.isEmpty()?null:sourceProfile);
            lookup.fetch("Finding models…","Couldn’t load models. Check the key and try again.",
                    c->api.call(c,"setup/catalog",body),result->{
                if(!service.equals(result.optString("provider"))){
                    lookup.show("The provider changed. Check your connection.",true);return;
                }
                List<JSONObject> models=items(result,"models");
                models.removeIf(model->model.optString("id").trim().isEmpty());
                if(models.isEmpty()){lookup.show("No models returned. Check access or enter a model ID in Advanced.",true);return;}
                catalog=result;
                lookup.show(models.size()+(models.size()==1?" model":" models")+" found. Nothing saved yet.",false);
                selectModel(models.get(0));
            });
        });
    }

    private void status(String operation){
        if(!ready()||hidden||page!=Page.ACCOUNT||!a.owner()||!busy.isEmpty())return;
        a.ui.removeCallbacks(poll);
        if(inventory!=null&&!waiting&&operation==null)dictation.check();
        start.pause();
        boolean polling=operation==null&&waiting;
        if(!loadingVoice&&!previewReady&&(!voiceChecked||operation==null&&!polling&&inventory!=null))deviceVoices(true);
        send(polling?"":operation==null?"Finding your models and voices…":"Updating sign-in…",
                "Couldn’t check ChatGPT. Try again or choose another connection.",
                c->{
                    if(operation!=null)return api.call(c,"setup/login",json("action",operation));
                    try{return api.call(c,"setup",null);}
                    catch(Exception unavailable){
                        if(unavailable instanceof OfficeClient.Failure&&((OfficeClient.Failure)unavailable).status==401)throw unavailable;
                        return json(); // Other providers can still work without ChatGPT.
                    }
                },response->{
            if(initial&&response.optBoolean("configured")&&!a.deviceOffice){
                exit(true);return;
            }
            initial=false;
            hideCode();account=response.optJSONObject("codex");
            String state=account==null?"":account.optString("state");
            if(operation!=null){
                loginNote="";
                if("logout".equals(operation)&&account!=null&&!account.optBoolean("signedIn"))
                    loginNote=account.optString("message").contains("revocation")?
                            "Signed out here. Check ChatGPT settings to confirm remote revocation.":"Signed out of ChatGPT.";
            }
            waiting="pending".equals(state)||"starting".equals(state);
            if(hidden){hideCode();return;}
            if(!waiting){requestedLogin=false;launchBrowser=false;}
            if(waiting){
                redraw(polling);
                a.ui.postDelayed(poll,2600);
                if(requestedLogin&&launchBrowser&&account.optBoolean("browser")&&
                        browserLink(account.optString("verificationUri"))){launchBrowser=false;verify();}
            }else scan();
        });
    }
    private void account(LinearLayout panel){
        if(waiting&&account!=null){
            String code=account.optString("userCode");
            if(account.optBoolean("browser")&&browserLink(account.optString("verificationUri"))){
                hint(panel,"Finish signing in with OpenAI in your browser, then come back here.");
                button(panel,"Open OpenAI sign-in",true,this::verify);
            }else if(code.matches("[A-Za-z0-9-]{4,32}")&&verificationLink(account.optString("verificationUri"))){
                hint(panel,"Enter this one-time code on OpenAI’s sign-in page.");
                codeView=a.text(panel,code,25,a.ink);
                codeView.setTypeface(Typeface.MONOSPACE);codeView.setGravity(Gravity.CENTER);
                codeView.setSaveEnabled(false);codeView.setTextIsSelectable(false);
                codeView.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
                codeView.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
                button(panel,"Open OpenAI sign-in",true,this::verify);
            }else hint(panel,"Waiting for OpenAI sign-in…");
            if(requestedLogin||!code.isEmpty()||account.optBoolean("browser"))
                button(panel,"Cancel sign-in",false,()->{waiting=false;hideCode();status("cancel");});
            if(!error.isEmpty())button(panel,"Check sign-in",false,()->status(null));
            return;
        }
        if(inventory==null&&error.isEmpty()){
            if(busy.isEmpty())hint(panel,"Checking what’s available…");
            return;
        }
        if(!loginNote.isEmpty())hint(panel,loginNote);
        if(voiceChosen)hint(panel,"Voice saved. Choose a model to get replies.");
        String sound="Text only";
        Voice device=SetupChoices.preferredVoice(installed,chosenDeviceVoice,Locale.getDefault());
        if(device!=null)sound=device.getLocale().getDisplayName()+" voice";
        else if(loadingVoice)sound="Checking device voices…";
        if(voiceChosen&&hostPlayback())sound="Your chosen voice";
        if(needsVoice()&&SetupChoices.omni(a))sound="Liquid voice · English";
        boolean local=start.draw(panel,items(inventory,"providers"),sound,!error.isEmpty());
        if(local){
            if(!SetupChoices.omni(a)&&!needsVoice())dictationStatus(panel,false);
            a.gap(panel,12);a.divider(panel);
        }
        if(account==null){
            hint(panel,"ChatGPT status unavailable. Other connections are still available.");
        }else if(account.optBoolean("signedIn")){
            hint(panel,account.optBoolean("browser")?"ChatGPT is connected.":"Signed in to ChatGPT on your computer.");
            button(panel,"Continue with ChatGPT",!local,()->useService(serviceFor("codex"),null));
        }else if("apikey".equals(account.optString("method"))||"other".equals(account.optString("method"))){
            hint(panel,"Codex on your computer uses another login. To use your ChatGPT plan, sign in there with ChatGPT.");
        }else if(!account.optBoolean("available")){
            hint(panel,chatInstalled?"ChatGPT is installed. To use your plan, link a computer signed in to Codex.":
                    "Use your ChatGPT plan through a computer signed in to Codex.");
            button(panel,"Connect a ChatGPT office",false,this::switchOffice);
        }else{
            if("failed".equals(account.optString("state")))hint(panel,"Sign-in didn’t finish. Please try again.");
            if(chatInstalled)hint(panel,"ChatGPT is installed. Agency needs its own sign-in.");
            button(panel,"Sign in with ChatGPT",!local,()->{
                Runnable signIn=()->{requestedLogin=true;launchBrowser=account.optBoolean("browser");status("start");};
                withPolicy(false,signIn);
            });
        }
        entry(panel,"Browse voices","sound",()->voices(""));
        entry(panel,showConnections?"Hide models and providers":"Models and providers","director",()->{
            showConnections=!showConnections;redraw(true);
        });
        if(showConnections)results(panel);
        if(!local&&!showConnections&&inventory!=null&&!connections().isEmpty())
            hint(panel,"Use an existing API key or choose a model you’ve connected.");
        entry(panel,"Contact desk","inbox",this::openContacts);
        entry(panel,"Keep working while I’m away","overnight",this::openAway);
        a.divider(panel);
        LinearLayout options=a.row(panel);
        if(busy.isEmpty())button(options,"Scan again",false,()->status(null));
        button(options,advanced?"Hide advanced options":"Advanced",false,()->{advanced=!advanced;redraw(true);});
        if(!advanced)return;
        a.divider(panel);
        if(a.deviceOffice&&serviceFor("responses")==null)button(panel,"Use an OpenAI API key",false,()->selectProvider("responses"));
        button(panel,"Advanced connection",false,this::chooseProvider);
        List<JSONObject> saved=new ArrayList<>();
        for(JSONObject model:a.models())
            if(!a.deviceOffice||model.optBoolean("ready")||!"ollama".equals(model.optString("provider")))saved.add(model);
        if(!saved.isEmpty())button(panel,"Use a saved profile",false,()->
            a.choose("Saved models",saved,m->{
                if(!active())return;
                cancelRequests();clearDraft();initial=false;
                pendingProfile=m.optString("id");page=Page.CHECK;redraw(false);
            }));
        button(panel,"Paste device link",false,this::switchOffice);
        button(panel,"Link my device",false,a.links::invite);
        if(account!=null&&account.optBoolean("browser")&&account.optBoolean("signedIn")){
            if(a.deviceOffice)button(panel,"Sign out of ChatGPT",false,()->a.confirm("Sign out of ChatGPT?",
                    "This removes the ChatGPT connection and pauses work that uses it.","Sign out",()->status("logout")));
            else hint(panel,"Manage this ChatGPT sign-in on the device running your office.");
        }
    }
    private void verify(){
        if(!active()||account==null||hidden)return;
        String destination=account.optString("verificationUri");
        if(!(account.optBoolean("browser")?browserLink(destination):verificationLink(destination))){message("Request a new sign-in code.");return;}
        try{
            a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(destination)).addCategory(Intent.CATEGORY_BROWSABLE));
        }catch(android.content.ActivityNotFoundException unavailable){message("OpenAI sign-in needs a browser on this device.");}
    }

    private void scan(){
        if(!ready()||hidden||!a.owner()||page!=Page.ACCOUNT||waiting)return;
        inventory=null;
        send("Finding your models and voices…","Scan unavailable. Retry or connect a provider manually.",
            c->api.call(c,"setup/scan",null),selection->{
                inventory=selection;
                start.update(selection.optJSONObject("starter"));
                redraw(false);
            });
    }
    private List<JSONObject> connections(){
        return SetupResults.providers(inventory,a.deviceOffice||inventory!=null&&inventory.optBoolean("onDevice"));
    }
    private JSONObject serviceFor(String type){
        for(JSONObject p:connections())if(type.equals(p.optString("provider")))return p;
        return null;
    }
    private void serviceShortcut(LinearLayout body,JSONObject p){
        if(p==null)return;
        String login=p.optString("loginURL"),host=SetupResults.accountHost(login);
        if(host.isEmpty())return;
        Button open=button(body,"Get a key · "+host,false,()->{
            if(!ready()||hidden)return;
            try{a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(login)).addCategory(Intent.CATEGORY_BROWSABLE));}
            catch(android.content.ActivityNotFoundException missing){message("Open this provider’s account page in a browser.");}
        });
        open.setCompoundDrawablesRelative(null,null,a.glyph("arrow",a.muted,16),null);
    }
    private void results(LinearLayout body){
        List<SetupResults.Entry> models=new ArrayList<>(),providers=new ArrayList<>();
        for(JSONObject p:connections()){
            String type=p.optString("provider"),group=p.optString("name",providerName(type));
            boolean chat="codex".equals(type);
            if(chat&&(account==null||!account.optBoolean("signedIn")))continue;
            for(JSONObject model:items(p,"models")){
                String id=model.optString("id");
                if(id.isEmpty())continue;
                String name=model.optString("name",id);
                String description=group+("local".equals(p.optString("method"))?" · Local":"");
                if(p.has("live")&&!p.optBoolean("live"))description+=" · Saved";
                if(model.optJSONArray("efforts")!=null&&model.optJSONArray("efforts").length()>0)
                    description+=" · Reasoning";
                models.add(new SetupResults.Entry(name,description,id,()->useService(p,model)));
            }
            if(!chat){
                String detail=p.optBoolean("live")?("local".equals(p.optString("method"))?"Available locally":"Connected · Browse models"):
                        p.optBoolean("configured")?"Saved connection · Check access":"Connect with an API key";
                providers.add(new SetupResults.Entry(group,detail,type,()->useService(p,null)));
            }
        }
        int count=installed.size();
        for(JSONObject p:items(inventory,"voices"))count+=items(p,"voices").size();
        if(inventory!=null){
            String totals=models.size()+" "+(models.size()==1?"model":"models")+"  ·  "+count+" "+(count==1?"voice":"voices");
            a.label(body,totals);
            SetupResults.draw(a,body,"Models",models,busy.isEmpty());
            if(!providers.isEmpty()){
                a.heading(body,"Connections");
                SetupResults.draw(a,body,"Providers",providers,busy.isEmpty());
            }
        }
    }
    private void useService(JSONObject row,JSONObject model){
        if(!ready()||!a.owner()||!busy.isEmpty())return;
        if(row==null){selectProvider("codex");return;}
        cancelRequests();clearDraft();initial=false;error="";
        connection=row;provider=row.optString("provider");url=row.optString("baseURL");
        sourceProfile=row.optString("profileID");
        connectorName=row.optString("name",providerName(provider));page=Page.MODEL;
        if(!items(row,"models").isEmpty())catalog=row;
        if(model==null&&catalog!=null&&row.optBoolean("live")&&"codex".equals(provider)){
            selectModel(items(row,"models").get(0));return;
        }
        if(model!=null){selectModel(model);return;}
        redraw(false);
        if(catalog==null&&(row.optBoolean("configured")||"codex".equals(provider)))discover("");
    }
    private void checkExisting(JSONObject profile){
        clearSecret();
        pendingProfile=profile.optString("id");page=Page.CHECK;tested="";redraw(false);
    }
    private JSONObject matchingProfile(){
        JSONObject saved=a.find("profiles",sourceProfile);
        if(saved==null||replaceModelKey||!key().isEmpty()||!provider.equals(saved.optString("provider"))||!url.equals(saved.optString("baseURL")))return null;
        return saved;
    }

    private void chooseProvider(){
        String[] options=a.deviceOffice?java.util.Arrays.copyOf(LABELS,6):LABELS;
        a.options("Connect a model",options,label->{
            for(int i=0;i<LABELS.length;i++)if(LABELS[i].equals(label))selectProvider(PROVIDERS[i]);
        });
    }
    private void selectProvider(String value){
        if(!active()||!a.owner())return;
        cancelRequests();clearDraft();initial=false;error="";
        provider=value;page=Page.MODEL;redraw(false);
        if("codex".equals(provider))discover("");
    }
    private void model(LinearLayout panel){
        if(!"codex".equals(provider)){
            if(connection==null)choice(panel,"Provider · "+providerName(provider),this::chooseProvider);
            else{
                if(!url.isEmpty()&&(!automaticLookup()||modelOptions))hint(panel,url);
                if(!connection.optBoolean("configured"))serviceShortcut(panel,connection);
            }
            if(connection==null&&("compatible".equals(provider)||"ollama".equals(provider)||"lmstudio".equals(provider)||"mlx".equals(provider))){
                String hint="compatible".equals(provider)?"Base URL · https://":"Base URL or provider default";
                EditText endpoint=a.edit(panel,hint,url,false);
                endpoint.setTag("setup-url");endpoint.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
                endpoint.setEnabled(busy.isEmpty());
                a.observe(endpoint,s->{
                    if(!s.trim().equals(url)){
                        if(credential!=null)credential.setText("");
                        url=s.trim();catalog=null;selected=null;effort="auto";manualID="";
                    }
                });
                hint(panel,a.deviceOffice?"A local address points to this device. Use HTTPS to reach another computer.":"A local address points to your paired computer.");
            }
            if(connection==null||replaceModelKey||!connection.optBoolean("configured")&&!"local".equals(connection.optString("method"))){
                hint(panel,automaticLookup()?"Your office checks the key with this provider. It’s saved only when you connect.":
                        "Verify the address before you send a key. It’s saved only when you connect.");
                keyField(panel,automaticLookup()?"Paste API key":"API key, if needed");
            }else{
                hint(panel,connection.optBoolean("live",true)?"Using your existing connection.":
                        "Saved connection. Refresh to check current model availability.");
                if(automaticLookup())button(panel,"Use a different key",false,()->{
                    replaceModelKey=true;clearKeyResults();redraw(true);
                });
            }
        }else hint(panel,"Model availability and reasoning levels come from your ChatGPT connection.");
        button(panel,catalog==null?"Find models":"Refresh models",false,()->{
            if(key().isEmpty())discover("");else readKey(true);
        });
        button(panel,modelOptions?"Hide advanced options":"Advanced",false,()->{modelOptions=!modelOptions;redraw(true);});
        modelFields(lookup.results(panel));
    }
    private void modelFields(LinearLayout panel){
        if(catalog!=null&&!items(catalog,"models").isEmpty()){
            choice(panel,selected==null?"Choose model":"Model · "+selected.optString("name",selected.optString("id")),this::chooseModel);
        }
        if(manual){
            EditText field=a.edit(panel,"Model ID",manualID,false);field.setTag("setup-model");
            field.setEnabled(busy.isEmpty());
            a.observe(field,s->{manualID=s.trim();});
            hint(panel,"Manual IDs use the provider’s default reasoning.");
        }else if(modelOptions){
            button(panel,"Enter a model ID",false,()->{
                selected=null;manual=true;effort="auto";manualID="";error="";redraw(true);
            });
        }
        if(selected!=null){
            String[] choices=levels(selected);
            if(choices.length>1){
                String auto=selected.optString("defaultEffort");
                choice(panel,"Reasoning · "+effortLabel(provider,choices,effort)+
                    ("auto".equals(effort)&&!auto.isEmpty()?" ("+effortLabel(provider,choices,auto)+")":""),
                    ()->pickLevel(a,provider,choices,value->{effort=value;redraw(true);}));
            }else hint(panel,"Reasoning · Provider default");
            String source=selected.optString("source","unknown");
            String detail="adapter".equals(source)?"Adapter estimate":"provider".equals(source)?"Provider catalog":
                    "model".equals(source)?"Model metadata":"No level information";
            int context=contextLimit(provider,url,selected.optString("id"),selected.optInt("context"));
            if(modelOptions)hint(panel,detail+(context>0?" · "+String.format(Locale.getDefault(),"%,d",context)+" token context":""));
        }
        if(selected!=null||manual){
            if(modelOptions){
                EditText title=a.edit(panel,"Profile name (optional)",label,false);
                title.setTag("setup-profile");title.setEnabled(busy.isEmpty());a.observe(title,s->label=s.trim());
            }
            a.gap(panel,7);
            if(selected!=null)button(panel,"Connect & start",true,this::connectNow);
            button(panel,"Save new profile",selected==null,()->saveProfile(false));
        }
        if(selected!=null)hint(panel,"Saving a profile alone won’t send a test request.");
    }
    private boolean validEndpoint(){
        if(url.isEmpty()&&!"compatible".equals(provider))return true;
        try{
            URI uri=new URI(url);
            if(uri.getHost()!=null&&!uri.getHost().isEmpty()&&uri.getRawUserInfo()==null
                    &&uri.getRawQuery()==null&&uri.getRawFragment()==null&&uri.getPort()!=0&&uri.getPort()<=65535
                    &&("https".equals(uri.getScheme())||localEndpoint(provider,url,"")))return true;
        }catch(Exception ignored){}
        message("Enter a provider URL without a password or query. Remote providers need HTTPS.");
        return false;
    }
    private void discover(String details){
        if(!validEndpoint())return;
        if(details.isEmpty()&&credential!=null&&key().isEmpty()&&automaticLookup()&&
                (connection==null||replaceModelKey||!connection.optBoolean("configured"))){
            lookup.show("Paste a key first.",true);return;
        }
        withPolicy(localEndpoint(provider,url,details),()->{
            JSONObject request=json("provider",provider,"baseURL",url,"model",details,
                    "key",key().isEmpty()?null:key(),"profileID",sourceProfile.isEmpty()?null:sourceProfile);
            send("Finding models…","Couldn’t load models. Check your connection or enter a model ID.",
                c->api.call(c,"setup/catalog",request),result->{
                    if(!provider.equals(result.optString("provider"))){message("Provider changed. Refresh the list.");return;}
                    if(!details.isEmpty()){
                        JSONObject rich=item(result,"models",details);
                        if(rich!=null&&selected!=null&&details.equals(selected.optString("id")))selected=rich;
                        redraw(true);return;
                    }
                    catalog=result;
                    List<JSONObject> list=items(catalog,"models");
                    if(list.isEmpty()){manual=true;selected=null;message("No models were returned. Enter one manually.");return;}
                    selectModel(list.get(0));
                });
        });
    }
    private void chooseModel(){
        List<JSONObject> options=items(catalog,"models");
        if(options.size()<24){a.choose("Choose model",options,this::selectModel);return;}
        LinearLayout box=a.vertical();
        AlertDialog dialog=a.dialog("Choose model",box);
        List<SetupResults.Entry> rows=new ArrayList<>();
        for(JSONObject model:options){
            String id=model.optString("id");
            if(id.isEmpty())continue;
            rows.add(new SetupResults.Entry(model.optString("name",id),id,"",()->{
                dialog.dismiss();selectModel(model);
            }));
        }
        SetupResults.draw(a,box,"Models",rows,true);
    }
    private void selectModel(JSONObject option){
        if(!active()||page!=Page.MODEL)return;
        selected=option;manual=false;effort="auto";error="";
        JSONObject saved=matchingProfile();
        if(saved!=null&&selected.optString("id").equals(saved.optString("model"))){
            checkExisting(saved);return;
        }
        redraw(false);
        if("ollama".equals(provider)&&!"model".equals(option.optString("source"))&&!selected.optString("id").isEmpty())discover(selected.optString("id"));
    }
    private void connectNow(){
        if(selected==null||!busy.isEmpty())return;
        JSONObject option=selected;
        boolean local=localEndpoint(provider,url,option.optString("id"));
        int current=epoch;
        Runnable confirmed=()->{
            if(!ready()||hidden||current!=epoch||page!=Page.MODEL||option!=selected)return;
            saveProfile(true);
        };
        if(local)confirmed.run();
        else a.confirm("Connect and check this model?",
                "Save this connection in your office and send one short test. This can use your plan or API balance. " +
                "No brief or files will be sent. If it works, use this model for new briefs and Director replies.",
                "Save and test",confirmed);
    }
    private void saveProfile(boolean startNow){
        if(!validEndpoint())return;
        if(replaceModelKey&&key().isEmpty()){message("Enter a new key first.");return;}
        if(key().startsWith("abl_")&&(!"compatible".equals(provider)||!"https://api.refuseless.com/v1".equals(url))){
            message("Choose Refuseless before saving this key.");return;
        }
        if(connection!=null&&!key().isEmpty()&&!automaticLookup()&&!connection.optString("id").startsWith("saved-")){
            message("Check the address in Advanced before saving a key.");return;
        }
        String id=selected==null?manualID:selected.optString("id");
        if(id.isEmpty()){message("Choose a model or enter its ID.");return;}
        int context=selected==null?0:selected.optInt("context");
        JSONObject saved=matchingProfile();
        boolean local=localEndpoint(provider,url,id);
        if(saved!=null&&id.equals(saved.optString("model"))&&
                ("auto".equals(effort)||effort.equals(saved.optString("effort")))){
            checkExisting(saved);
            if(startNow)startProfile(id,local);
            return;
        }
        String name=label.isEmpty()?(connectorName.isEmpty()?providerName(provider):connectorName)+" · "+id:label;
        String recordID="setup-"+UUID.randomUUID();
        JSONObject profile=json("id",recordID,"name",name,"provider",provider,"model",id,"baseURL",url,
                "effort",selected==null?"auto":effort,"context",contextLimit(provider,url,id,context),
                "maxOutput",0,"inputPrice",0,"outputPrice",0,"concurrency",1,"tools",false,
                "effectiveEffort","","ready",false,"local",false);
        withPolicy(localEndpoint(provider,url,id),()->{
            JSONObject request=json("action","profile","profile",profile,
                    "id",sourceProfile.isEmpty()?null:sourceProfile,"key",key().isEmpty()?null:key());
            clearSecret();
            action(request,"Saving connection…","Couldn’t verify the save. Check saved profiles before entering the key again.",reply->{
                pendingProfile=reply.optString("id");
                page=Page.CHECK;tested="";redraw(false);
                if(startNow&&pendingProfile.equals(recordID))startProfile(id,local);
            });
        });
    }
    private void startProfile(String requested,boolean local){
        if(!ready()||hidden||page!=Page.CHECK)return;
        JSONObject current=a.find("profiles",pendingProfile);
        if(current==null||!provider.equals(current.optString("provider"))||!requested.equals(current.optString("model"))||
                current.optBoolean("local")!=local||(!local&&a.state.optBoolean("localOnly",true))){
            message("Connection changed. Review the model before testing.");return;
        }
        if(current.optBoolean("ready")){activateProfile(current);return;}
        action(json("action","test","model",pendingProfile),"Checking the connection…",
                "The test didn’t pass. Check the key, model access and usage limits.",reply->{
            JSONObject checked=a.find("profiles",pendingProfile);
            if(checked==null||!checked.optBoolean("ready")||!requested.equals(checked.optString("model"))||
                    local!=checked.optBoolean("local")){message("Review the connection before using it.");return;}
            activateProfile(checked);
        });
    }
    private void activateProfile(JSONObject profile){
        String id=profile.optString("id");
        if(!ready()||hidden||page!=Page.CHECK||!profile.optBoolean("ready")||!id.equals(pendingProfile))return;
        withPolicy(profile.optBoolean("local"),()->action(json("action","defaultModel","model",id),
                "Selecting your model…","Couldn’t set this model as your default.",reply->{
            if(!id.equals(a.state.optString("defaultModel"))){message("The office default changed. Please try again.");return;}
            JSONObject prior=a.find("profiles",a.model);
            if(a.brief.trim().isEmpty()||prior==null||!prior.optBoolean("ready"))a.model=id;
            send("Preparing Director…","Model connected. Check the Director settings before your first call.",
                    c->api.call(c,"voice/settings",json("fast",id)),prefs->{
                if(!id.equals(prefs.optString("fast"))){message("This office couldn’t select the speaking model.");return;}
                if(!prefs().contains(preferenceKey()+".host"))
                    prefs().edit().putString(preferenceKey()+".voice",chosenDeviceVoice)
                            .putBoolean(preferenceKey()+".host",false).apply();
                exit(true);
            });
        }));
    }
    private void check(LinearLayout panel){
        JSONObject p=a.find("profiles",pendingProfile);
        if(p==null){hint(panel,"This profile is no longer available. Pick a different connection.");return;}
        a.heading(panel,p.optString("name"));
        hint(panel,p.optString("model")+" · "+providerName(p.optString("provider")));
        String result=p.optString("effectiveEffort","default");
        if(!tested.isEmpty())a.text(panel,tested,14,a.ok);
        if(p.optBoolean("ready")){
            hint(panel,"Reasoning · "+("default".equals(result)?"Provider default":effortLabel(p.optString("provider"),levels(selected),result)));
            button(panel,"Use now",true,()->activateProfile(p));
            button(panel,"Use for new briefs",false,()->{
                String id=p.optString("id");
                withPolicy(p.optBoolean("local"),()->action(json("action","defaultModel","model",id),
                        "Saving default…","Couldn’t set this profile as the default. Test it again.",reply->{
                    if(a.brief.trim().isEmpty())a.model=id;
                    voices(id);
                }));
            });
        }else hint(panel,"A connection test checks access with a short sample. It sends no brief.");
        button(panel,tested.isEmpty()?"Test model":"Test again",!p.optBoolean("ready"),()->{
            Runnable test=()->action(json("action","test","model",p.optString("id")),"Waiting for the model…",
                "The model didn’t pass. Check access, model ID and usage limits.",reply->{
                tested=reply.optString("text","Model responded.");redraw(true);
            });
            withPolicy(p.optBoolean("local"),()->{
                if(p.optBoolean("local"))test.run();
                else a.confirm("Test this model?","A short request will use your plan or API balance. No conversation or project files are sent.","Run test",test);
            });
        });
        if(selected!=null&&levels(selected).length>1&&matchingProfile()!=null&&pendingProfile.equals(sourceProfile)){
            button(panel,"Choose a different reasoning level",false,()->{
                page=Page.MODEL;pendingProfile="";tested="";redraw(false);
            });
        }
        if(!p.optBoolean("local"))hint(panel,"Hosted models require a tap to send voice turns.");
        button(panel,"Choose another connection",false,this::toAccount);
    }

    private void voices(String profile){
        cancelRequests();clearDraft();initial=false;error="";page=Page.VOICE;
        fast=profile;if(chosenDeviceVoice.isEmpty())chosenDeviceVoice=localVoice();
        if(!loadingVoice&&!previewReady)deviceVoices(true);
        if(!a.owner()){redraw(false);return;}
        redraw(false);loadSpeech();
    }
    private void loadSpeech(){
        send("Finding voice services…","Couldn’t read voice settings. Device playback is still available.",
            c->api.call(c,"voice/settings",null),prefs->{
            speech=prefs;
            if(fast.isEmpty())fast=prefs.optString("fast");
            if(!FirstRun.contains(a.models(),fast))fast=defaultProfile(a.models(),a.state.optString("defaultModel","local"));
            if(hostPlayback()){
                JSONObject assignments=prefs.optJSONObject("assignments");
                String voice=assignments==null?prefs.optString("voice"):assignments.optString("director.lead",prefs.optString("voice"));
                int colon=voice.indexOf(':');
                if(colon>0){
                    JSONObject provider=item(speech,"providers",voice.substring(0,colon));
                    if(provider!=null&&provider.optBoolean("ready")&&provider.optBoolean("tts")){
                        pickVoiceProvider(provider);
                        chosenVoice=json("id",voice,"name",voice.substring(colon+1));
                        for(JSONObject row:voices)if(voice.equals(row.optString("id"))){chosenVoice=row;break;}
                    }
                }
            }
            redraw(false);
        });
    }
    private void voiceResults(LinearLayout panel){
        List<SetupResults.Entry> entries=new ArrayList<>();
        for(Voice v:installed){
            String locale=v.getLocale().getDisplayName();
            entries.add(new SetupResults.Entry(locale,"Android · "+v.getName(),v.getName(),()->{
                if(!ready())return;
                if(!DEVICE.equals(voiceProvider))pickVoiceProvider(json("id",DEVICE));
                chosenDeviceVoice=v.getName();
                redraw(true);
            }));
        }
        if(a.owner()&&speech!=null){
            for(JSONObject group:items(inventory,"voices")){
                String id=group.optString("id");
                JSONObject source=item(speech,"providers",id);
                if(source==null||!source.optBoolean("tts"))continue;
                boolean library="library".equals(group.optString("source"));
                for(JSONObject voice:items(group,"voices")){
                    if(!voice.optString("id").startsWith(id+":"))continue;
                    String description=group.optString("name",id);
                    String language=voice.optString("language");
                    if(!language.isEmpty())description+=" · "+language;
                    if(library||!source.optBoolean("ready"))description+=" · Connect";
                    entries.add(new SetupResults.Entry(voice.optString("name"),description,
                            voice.optString("description"),()->{
                        if(!ready())return;
                        if(!voiceProvider.equals(id))pickVoiceProvider(source);
                        a.voice.silence();if(preview!=null)preview.stop();
                        chosenVoice=voice;libraryOnly=library;
                        redraw(true);
                    }));
                }
            }
        }
        if(entries.isEmpty())return;
        a.label(panel,"Voices · "+entries.size());
        SetupResults.draw(a,panel,"Voices",entries,busy.isEmpty());
    }
    private boolean keyControls(LinearLayout panel,JSONObject source){
        boolean configured=source.optBoolean("configured");
        if(configured&&!replaceVoiceKey){
            button(panel,"Change voice key",false,()->{replaceVoiceKey=true;redraw(true);});
            return false;
        }
        String id=source.optString("id");
        serviceShortcut(panel,item(inventory,"voices",id));
        hint(panel,"Paste your "+source.optString("name")+" key to see voices and versions. You choose when to save.");
        keyField(panel,configured?"Replace API key":"Voice API key");
        button(panel,"Find voices",false,()->{
            if(key().isEmpty()){lookup.show("Paste a voice key first.",true);return;}
            readKey(true);
        });
        LinearLayout choices=lookup.results(panel);
        if(voiceCatalog==null||voices.isEmpty()||chosenVoice==null||libraryOnly)return true;
        List<JSONObject> models=voiceModels(voiceCatalog);
        if(!models.isEmpty())choice(choices,"Voice model · "+voiceModel,
                ()->a.choose("Voice model",models,m->{voiceModel=m.optString("id");redraw(true);}));
        choice(choices,"Voice · "+chosenVoice.optString("name"),this::chooseVoice);
        if(!cursor.isEmpty())button(choices,"More voices",false,()->lookup.approved(false,()->voiceCatalog(true)));
        hint(choices,"You’ll approve each hosted voice turn before it’s sent. Usage charges may apply.");
        button(choices,"Connect & use this voice",true,()->{
            Runnable save=()->{
                if(!keyActive()||!id.equals(voiceProvider)||voiceCatalog==null||chosenVoice==null||libraryOnly)return;
                withPolicy(false,()->{
                    if(!keyActive()||voiceCatalog==null)return;
                    JSONObject request=json("provider",id,"key",key());
                    clearSecret();
                    send("Saving voice…","Couldn’t save this key. Paste it again to retry.",
                        c->api.call(c,"voice/key",request),prefs->{
                            speech=prefs;replaceVoiceKey=false;cursor="";query="";voiceCatalog=null;
                            JSONObject current=item(speech,"providers",id);
                            if(current==null||!current.optBoolean("configured")||!current.optBoolean("ready")){
                                message("The service isn’t ready. Check your key and connection.");return;
                            }
                            finish();
                        });
                });
            };
            if(configured)a.confirm("Replace this voice key?","Future "+source.optString("name")+" requests from this office will use the new key.","Replace",save);
            else save.run();
        });
        return true;
    }
    private void voiceCatalog(boolean append){
        if(!keyActive())return;
        String id=voiceProvider,from=append?cursor:"";
        JSONObject request=json("provider",id,"key",key(),"cursor",from.isEmpty()?null:from);
        lookup.fetch("Finding voices…","Couldn’t load voices. Check your key and access to this library.",
                c->readVoicePages(c,request),result->{
            if(!id.equals(result.optString("provider",id))){
                lookup.show("The voice service changed. Please try again.",true);return;
            }
            List<JSONObject> rows=new ArrayList<>();
            for(JSONObject v:items(result,"voices")){
                String value=v.optString("id");
                if(!value.startsWith(id+":")||value.length()<=id.length()+1||
                        !id.equals(v.optString("provider",id)))continue;
                rows.add(v);
            }
            if(rows.isEmpty()){lookup.show(append?"No more voices found.":"No voices found for this account. Check voice access.",true);return;}
            String desired=chosenVoice==null?"":chosenVoice.optString("id");
            if(!append)voices.clear();
            if(!append||!voiceModels(result).isEmpty())voiceCatalog=result;
            List<JSONObject> models=voiceModels(voiceCatalog);
            if(!contains(models,voiceModel))voiceModel=models.isEmpty()?"":models.get(0).optString("id");
            java.util.Set<String> names=new java.util.HashSet<>();
            for(JSONObject v:voices)names.add(v.optString("id"));
            for(JSONObject v:rows)if(names.add(v.optString("id")))voices.add(v);
            chosenVoice=voices.get(0);
            for(JSONObject v:voices)if(desired.equals(v.optString("id"))){chosenVoice=v;break;}
            libraryOnly=false;
            cursor=result.optString("next");
            if(from.equals(cursor))cursor="";
            String message=voices.size()+(voices.size()==1?" voice":" voices")+(cursor.isEmpty()?"":" so far");
            String note="openai".equals(id)?". Standard choices, key untested.":". Nothing saved yet.";
            if(result.optBoolean("knownModels"))note+=" Enable Models read in ElevenLabs to check the latest versions.";
            lookup.show(message+note,false);
            redraw(true);
        });
    }
    private JSONObject readVoicePages(OfficeClient office,JSONObject request)throws Exception{
        String id=request.getString("provider");
        java.util.Set<String> cursors=new java.util.HashSet<>(),seen=new java.util.HashSet<>();
        JSONArray all=new JSONArray();
        JSONObject combined=json("voices",all,"provider",id);
        String next=request.optString("cursor");
        // Bound the network walk. Keep the next cursor available for very large libraries.
        for(int page=0;page<12;page++){
            if(Thread.currentThread().isInterrupted())throw new InterruptedException();
            if(!cursors.add(next)){next="";break;}
            JSONObject response=api.call(office,"voice/catalog",request);
            if(!id.equals(response.optString("provider",id)))throw new java.io.IOException();
            if(!combined.has("models")&&response.optJSONArray("models")!=null)combined.put("models",response.getJSONArray("models"));
            if(response.optString("detail").contains("Models read"))combined.put("knownModels",true);
            for(JSONObject v:items(response,"voices")){
                String voice=v.optString("id");
                if(voice.startsWith(id+":")&&id.equals(v.optString("provider",id))&&seen.add(voice))all.put(v);
            }
            next=response.optString("next");
            if(next.isEmpty()||cursors.contains(next)){next="";break;}
            request.put("cursor",next);
        }
        return combined.put("next",next);
    }
    private void chooseVoice(){
        if(voices.size()<24){
            a.choose("Voice",voices,v->{a.voice.silence();chosenVoice=v;libraryOnly=false;redraw(true);});
            return;
        }
        LinearLayout box=a.vertical();
        AlertDialog dialog=a.dialog("Choose a voice",box);
        List<SetupResults.Entry> rows=new ArrayList<>();
        for(JSONObject v:voices)rows.add(new SetupResults.Entry(v.optString("name",v.optString("id")),
            v.optString("language")+"  "+v.optString("description"),v.optString("id"),()->{
                dialog.dismiss();a.voice.silence();chosenVoice=v;libraryOnly=false;redraw(true);
            }));
        SetupResults.draw(a,box,"Voices",rows,true);
    }
    private void refreshVoicesWhenReady(){
        JSONObject source=item(speech,"providers",voiceProvider);
        if(source!=null&&source.optBoolean("ready")&&!speech.optBoolean("localOnly")&&!a.state.optBoolean("localOnly",true))lookup(false);
        else redraw(true);
    }

    private void voice(LinearLayout panel){
        if(speech!=null){
            List<JSONObject> profiles=new ArrayList<>();
            for(JSONObject p:a.models())if(p.optBoolean("ready"))profiles.add(p);
            if(!profiles.isEmpty()){
                choice(panel,"Director · "+a.name("profiles",fast),()->a.choose("Speaking model",profiles,p->{
                    fast=p.optString("id");redraw(true);
                }));
                JSONObject answer=a.find("profiles",fast);
                JSONObject review=a.find("profiles",speech.optString("deep"));
                if(answer!=null&&(!answer.optBoolean("local")||review!=null&&!review.optBoolean("local")))
                    hint(panel,"You’ll review each turn before it leaves this device. Choose local models for hands-free use.");
            }else hint(panel,"Test a model to enable Director replies.");
            a.divider(panel);
            JSONObject selected=item(speech,"providers",voiceProvider);
            String name=selected==null?"Android offline":selected.optString("name");
            if("local".equals(voiceProvider)&&a.deviceOffice)name="Agency on this device";
            choice(panel,"Playback · "+name,()->{
                List<JSONObject> sources=new ArrayList<>();
                sources.add(json("id",DEVICE,"name","Android offline"));
                for(JSONObject p:items(speech,"providers")){
                    if(!p.optBoolean("tts"))continue;
                    if("local".equals(p.optString("id"))&&a.deviceOffice){
                        if(p.optBoolean("ready"))sources.add(json("id","local","name","Agency on this device"));
                    }else sources.add(p);
                }
                a.choose("Playback",sources,p->{
                    String id=p.optString("id");
                    JSONObject provider=DEVICE.equals(id)?p:item(speech,"providers",id);
                    if(provider==null)return;
                    pickVoiceProvider(provider);redraw(true);
                    if("local".equals(id)&&voices.isEmpty()&&provider.optBoolean("ready"))lookup(false);
                });
            });
        }else if(busy.isEmpty())button(panel,"Reload voice services",false,this::loadSpeech);
        if(DEVICE.equals(voiceProvider)){
            deviceVoice(panel);
            if(a.owner())voiceResults(panel);
            return;
        }
        JSONObject source=item(speech,"providers",voiceProvider);
        if(source==null){hint(panel,"This service is no longer available.");return;}
        if(chosenVoice!=null&&libraryOnly)
            hint(panel,"Selected "+chosenVoice.optString("name")+". Connect and verify this voice before playback.");
        else hint(panel,source.optString("detail"));
        List<String> abilities=new ArrayList<>();
        if(source.optBoolean("tts"))abilities.add("Playback");
        if(source.optBoolean("stt"))abilities.add("Transcription");
        if(source.optBoolean("streaming"))abilities.add("Streaming");
        if(source.optBoolean("design"))abilities.add("Voice design");
        if(!abilities.isEmpty())hint(panel,String.join(" · ",abilities));
        String provider=voiceProvider;
        if(!provider.equals("local")){
            if(keyControls(panel,source))return;
            if(a.state.optBoolean("localOnly",true)||speech.optBoolean("localOnly")){
                button(panel,"Allow hosted voice",false,()->withPolicy(false,this::loadVoiceStatus));
                return;
            }
            hint(panel,"Playing a hosted voice requires your approval on each turn.");
        }
        if(!source.optBoolean("ready")){
            hint(panel,provider.equals("local")?"No voice service on this host. Choose Android offline.":"Connect a voice key to browse available voices.");
            return;
        }
        List<JSONObject> supported=voiceModels(source);
        if(!supported.isEmpty()&&(!"local".equals(provider)||supported.size()>1))choice(panel,"Voice model · "+voiceModel,()->
                a.choose("Voice model",supported,m->{voiceModel=m.optString("id");redraw(true);}));
        if(!"local".equals(provider)||voices.size()>12||voices.isEmpty()){
            EditText search=a.edit(panel,"Search voices",query,false);search.setTag("setup-voice-query");
            search.setEnabled(busy.isEmpty());
            a.observe(search,s->{if(!query.equals(s.trim())){query=s.trim();cursor="";}});
            button(panel,"Find voices",false,()->lookup(false));
        }
        if(!voices.isEmpty())choice(panel,chosenVoice==null?"Choose a voice":"Voice · "+chosenVoice.optString("name"),
                this::chooseVoice);
        if(!cursor.isEmpty())button(panel,"More voices",false,()->lookup(true));
        if(chosenVoice!=null&&!libraryOnly){
            if(voices.isEmpty())hint(panel,"Current voice · "+chosenVoice.optString("name"));
            button(panel,"Preview voice",false,this::playOfficeSample);
            button(panel,"Save and open Agency",true,this::finish);
        }
    }
    private void loadVoiceStatus(){
        send("Checking voice services…","Couldn’t read voice settings.",c->api.call(c,"voice/settings",null),
            prefs->{speech=prefs;refreshVoicesWhenReady();});
    }
    private static List<JSONObject> voiceModels(JSONObject source){
        JSONArray ids=source.optJSONArray("models");List<JSONObject> list=new ArrayList<>();
        for(int i=0;ids!=null&&i<ids.length();i++){
            String value=ids.optString(i);
            if(!value.isEmpty())list.add(json("id",value,"name",value));
        }
        return list;
    }
    private void pickVoiceProvider(JSONObject provider){
        clearSecret();if(preview!=null)preview.stop();a.voice.silence();
        voiceProvider=provider.optString("id");voiceCatalog=null;chosenVoice=null;voices.clear();query="";cursor="";error="";
        libraryOnly=false;replaceVoiceKey=false;
        JSONObject group=item(inventory,"voices",voiceProvider);
        if(group!=null&&!"library".equals(group.optString("source"))&&provider.optBoolean("ready"))
            for(JSONObject v:items(group,"voices"))if(v.optString("id").startsWith(voiceProvider+":"))voices.add(v);
        JSONObject defaults=speech.optJSONObject("options");
        JSONObject options=defaults==null?null:defaults.optJSONObject(voiceProvider);
        voiceModel=options==null?"":options.optString("model");
        List<JSONObject> models=voiceModels(provider);
        if(!contains(models,voiceModel))voiceModel=models.isEmpty()?"":models.get(0).optString("id");
        if(!voices.isEmpty()&&provider.optBoolean("ready"))chosenVoice=voices.get(0);
    }
    private void lookup(boolean append){
        String id=voiceProvider;
        String path="voice/voices?provider="+Uri.encode(id)+"&q="+Uri.encode(query)+"&cursor="+Uri.encode(append?cursor:"");
        withPolicy("local".equals(id),()->send("Finding voices…","Couldn’t reach the voice library. Check your connection and key.",
                c->api.call(c,path,null),result->{
            String desired=chosenVoice==null?"":chosenVoice.optString("id");
            if(!append)voices.clear();
            for(JSONObject v:items(result,"voices")){
                if(!v.optString("id").startsWith(id+":"))continue;
                if(!contains(voices,v.optString("id")))voices.add(v);
                if(desired.equals(v.optString("id"))){chosenVoice=v;libraryOnly=false;}
            }
            cursor=result.optString("next");
            if(voices.isEmpty()){message("No matching voices. Try another search.");return;}
            if(libraryOnly){message("This voice wasn’t returned. Load more or choose a verified voice.");return;}
            if(chosenVoice==null||!contains(voices,desired))chosenVoice=voices.get(0);
            redraw(true);
        }));
    }
    private JSONObject speechOptions(){
        JSONObject options=speech.optJSONObject("options");
        JSONObject prior=options==null?null:options.optJSONObject(voiceProvider);
        JSONObject selected=json("model",voiceModel);
        if(prior!=null)for(String name:new String[]{"speed","temperature","topP","stability","similarity"}){
            if(!prior.isNull(name))try{selected.put(name,prior.get(name));}catch(org.json.JSONException impossible){throw new IllegalStateException(impossible);}
        }
        return selected;
    }
    private void playOfficeSample(){
        if(chosenVoice==null||libraryOnly)return;
        boolean local="local".equals(voiceProvider),sample=chosenVoice.optBoolean("preview")&&!local;
        JSONObject body=json("voice",chosenVoice.optString("id"),"text",SAMPLE,"preview",sample,"options",speechOptions());
        Runnable preview=()->send("Preparing a sample…","Couldn’t play this voice. Refresh the list or check your key.",
            c->api.preview(c,body),sound->{
                if(sound==null||sound.length==0){message("No preview audio was returned.");return;}
                redraw(true);if(!hidden)a.voice.play(sound);
            });
        withPolicy(local,()->{
            if(local||sample)preview.run();
            else a.confirm("Generate a voice sample?","This uses your voice API balance to speak a short sample. No conversation will be sent.","Generate sample",preview);
        });
    }
    private void deviceVoice(LinearLayout panel){
        if(!a.owner())voiceResults(panel);
        if(SetupChoices.omni(a)&&!canDictate())hint(panel,"Liquid can listen in English on this device.");
        else dictationStatus(panel,true);
        if(canDictate())hint(panel,"The phone button asks for microphone access on your first call.");
        if(installed.isEmpty()){
            if(loadingVoice)hint(panel,"Checking installed voices…");
            else if(!offlineIssue.isEmpty())hint(panel,offlineIssue);
            button(panel,"Find offline voices",false,()->deviceVoices(false)).setEnabled(!loadingVoice&&busy.isEmpty());
            if(!loadingVoice)androidVoiceAction(panel);
        }else{
            List<JSONObject> choices=new ArrayList<>();
            String name="";
            for(Voice v:installed){
                String title=v.getLocale().getDisplayName()+" · "+v.getName();
                if(v.getName().equals(chosenDeviceVoice))name=title;
                choices.add(json("id",v.getName(),"name",title));
            }
            choice(panel,name.isEmpty()?"Choose an offline voice":"Voice · "+name,()->a.choose("Offline voice",choices,v->{chosenDeviceVoice=v.optString("id");redraw(true);}));
            if(!chosenDeviceVoice.isEmpty())button(panel,"Preview voice",false,()->{
                for(Voice v:installed)if(chosenDeviceVoice.equals(v.getName())&&preview!=null&&previewReady){
                    a.feedback.quiet();
                    if(preview.setVoice(v)!=TextToSpeech.SUCCESS||preview.speak(SAMPLE,TextToSpeech.QUEUE_FLUSH,null,"agency-preview")==TextToSpeech.ERROR)
                        message("The selected voice couldn’t play. Try a different voice.");
                    return;
                }
            });
        }
        button(panel,"Save and open Agency",true,this::finish);
    }
    private void deviceVoices(boolean automatic){
        stopPreview();offlineIssue="";voiceChecked=false;
        installer=api.voiceInstaller(a);
        if(!api.hasVoiceEngine(a)){
            voiceChecked=true;offlineIssue="Android doesn’t have a speech engine installed.";
            if(!automatic)redraw(true);
            return;
        }
        loadingVoice=true;if(!automatic)redraw(true);
        long version=++audioGeneration;
        a.ui.postDelayed(voiceTimeout,2500);
        try{
            preview=new TextToSpeech(a,status->a.ui.post(()->{
                if(version!=audioGeneration||hidden||!ready()||preview==null)return;
                a.ui.removeCallbacks(voiceTimeout);
                loadingVoice=false;voiceChecked=true;
                try{
                    if(status==TextToSpeech.SUCCESS&&preview.getVoices()!=null){
                        installed=SetupChoices.offlineVoices(preview.getVoices(),Locale.getDefault());
                    }
                }catch(RuntimeException unavailable){installed.clear();}
                if(installed.isEmpty()){
                    offlineIssue="No offline voice found. Check Android text-to-speech settings or use text.";
                    if(page==Page.ACCOUNT||page==Page.VOICE&&DEVICE.equals(voiceProvider))redraw(true);
                    return;
                }
                Voice choice=SetupChoices.preferredVoice(installed,chosenDeviceVoice,Locale.getDefault());
                chosenDeviceVoice=choice==null?"":choice.getName();
                previewReady=true;
                if(page==Page.ACCOUNT||page==Page.VOICE&&DEVICE.equals(voiceProvider))redraw(true);
            }));
        }catch(RuntimeException unavailable){
            a.ui.removeCallbacks(voiceTimeout);loadingVoice=false;voiceChecked=true;offlineIssue="Android voice playback is unavailable.";
            if(!automatic)redraw(true);
        }
    }
    private void voiceTimedOut(){
        if(!loadingVoice)return;
        stopPreview();voiceChecked=true;
        offlineIssue="Android couldn’t find an offline voice. You can still use text.";
        if(ready()&&(page==Page.ACCOUNT||page==Page.VOICE&&DEVICE.equals(voiceProvider)))redraw(true);
    }
    private void stopPreview(){
        a.ui.removeCallbacks(voiceTimeout);
        audioGeneration++;
        if(preview!=null){preview.stop();preview.shutdown();preview=null;}
        installed.clear();loadingVoice=false;previewReady=false;
    }
    private void finish(){
        if(!ready()||!busy.isEmpty())return;
        boolean office=!DEVICE.equals(voiceProvider)&&a.owner();
        Runnable saveDevice=()->{
            prefs().edit().putString(preferenceKey()+".voice",chosenDeviceVoice).putBoolean(preferenceKey()+".host",office).apply();
            stopPreview();a.voice.silence();
            if(a.owner()&&a.models().stream().noneMatch(p->p.optBoolean("ready"))){
                voiceChosen=true;toAccount();
                return;
            }
            exit(true);
        };
        if(!a.owner()||speech==null){saveDevice.run();return;}
        JSONObject answer=a.find("profiles",fast);
        boolean useAnswer=answer!=null&&answer.optBoolean("ready")&&contains(a.models(),fast);
        if(!office&&!useAnswer){saveDevice.run();return;}
        JSONObject change=useAnswer?json("fast",fast):json();
        if(office){
            if(chosenVoice==null||libraryOnly){message("Choose a verified voice before saving.");return;}
            try{
                change.put("agent","director.lead");change.put("assigned",chosenVoice.optString("id"));
                change.put("options",json(voiceProvider,speechOptions()));
            }catch(org.json.JSONException invalid){message("Check the voice settings.");return;}
        }
        boolean local=(!office||"local".equals(voiceProvider))&&(!useAnswer||answer.optBoolean("local"));
        withPolicy(local,()->send("Saving voice settings…","Couldn’t save the voice. Check the office connection.",
                c->api.call(c,"voice/settings",change),prefs->saveDevice.run()));
    }
}
