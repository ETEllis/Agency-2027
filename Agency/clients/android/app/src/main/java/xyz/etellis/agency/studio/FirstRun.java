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
import java.util.Comparator;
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
    private enum Page { ACCOUNT, MODEL, CHECK, VOICE }
    private final MainActivity a;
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
    private String offlineIssue="";
    private String provider="",url="",manualID="",effort="auto",label="",pendingProfile="",tested="";
    private JSONObject catalog,selected;
    private boolean manual;
    private String fast="",voiceProvider=DEVICE,voiceModel="",query="",cursor="";
    private JSONObject speech,chosenVoice;
    private List<JSONObject> voices=new ArrayList<>();
    private TextToSpeech preview;
    private List<Voice> installed=new ArrayList<>();
    private String chosenDeviceVoice="";
    private boolean loadingVoice,previewReady;
    private long audioGeneration;

    // Rehearsals can supply a transport that never touches the network. The
    // only runtime implementation routes through the authenticated client.
    static class Transport {
        JSONObject call(OfficeClient client,String path,JSONObject body) throws Exception {
            if("state".equals(path))return client.state(true);
            if("action".equals(path))return client.action(body);
            return client.request(path,body);
        }
        byte[] preview(OfficeClient client,JSONObject body) throws Exception {
            return client.raw("voice/speak",body,null);
        }
    }
    private final Transport api;
    FirstRun(MainActivity host){this(host,new Transport());}
    FirstRun(MainActivity host,Transport transport){a=host;api=transport;}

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
        if(contains(profiles,requested))return requested;
        for(JSONObject p:profiles)if(p.optBoolean("ready"))return p.optString("id");
        return profiles.isEmpty()?"":profiles.get(0).optString("id");
    }
    static boolean verificationLink(String raw){
        try{
            URI url=new URI(raw);
            return "https".equals(url.getScheme())&&"auth.openai.com".equals(url.getRawAuthority())
                    &&"/codex/device".equals(url.getRawPath())&&url.getRawQuery()==null&&url.getRawFragment()==null;
        }catch(Exception bad){return false;}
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
        for(int i=0;i<PROVIDERS.length;i++)if(PROVIDERS[i].equals(id))return LABELS[i];
        return id;
    }
    static boolean localEndpoint(String provider,String endpoint,String model){
        String name=model.toLowerCase(Locale.ROOT);
        if(name.contains(":cloud")||name.contains("-cloud")||name.contains("@cloud"))return false;
        if(endpoint.isEmpty())return "ollama".equals(provider)||"lmstudio".equals(provider)||"mlx".equals(provider);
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
    private void begin(boolean automatic){
        if(active()||a.client==null)return;
        reset();
        a.voice.close();
        hidden=false;initial=automatic;returnTo=a.route;
        a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        page=a.owner()?Page.ACCOUNT:Page.VOICE;
        chosenDeviceVoice=localVoice();
        if(!a.owner()){redraw(false);deviceVoices(true);return;}
        a.setupPage(ROUTE,false);
        status(null);
    }
    private void exit(boolean completed){
        if(!active())return;
        prefs().edit().putBoolean(preferenceKey(),completed).apply();
        String destination=completed&&!initial&&"setup".equals(returnTo)?"office":returnTo;
        reset();
        if(completed&&"office".equals(destination))a.show(destination);
        else a.setupPage(destination,false);
    }
    void skip(){exit(false);}
    void switchOffice(){a.links.paste();}
    void back(){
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
        redraw(true);
        if(page==Page.ACCOUNT&&busy.isEmpty())status(null);
        else if(page==Page.VOICE&&!previewReady&&!loadingVoice)deviceVoices(true);
    }
    void background(){
        hidden=true;a.ui.removeCallbacks(poll);
        clearSecret();hideCode();stopPreview();
    }
    private void cancelRequests(){
        epoch++;busy="";waiting=false;
        a.ui.removeCallbacks(poll);
    }
    private void hideCode(){
        if(codeView!=null)codeView.setText("");
        codeView=null;
        if(account!=null){account.remove("verificationUri");account.remove("userCode");}
    }
    private void clearSecret(){
        if(credential!=null)credential.setText("");
        credential=null;
    }
    private void clearDraft(){
        clearSecret();hideCode();account=null;catalog=null;selected=null;
        provider=url=manualID=label=pendingProfile=tested="";effort="auto";manual=false;
        sourceProfile=connectorName="";connection=null;libraryOnly=false;replaceVoiceKey=false;
        speech=null;chosenVoice=null;voices.clear();
        fast=voiceModel=cursor=query="";voiceProvider=DEVICE;
    }
    void reset(){
        cancelRequests();clearDraft();stopPreview();
        a.voice.silence();
        error="";initial=false;requestedLogin=false;chosenDeviceVoice="";inventory=null;offlineIssue="";
        a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
    }
    private void redraw(boolean keep){if(!hidden)a.setupPage(ROUTE,keep);}
    private void message(String text){error=text;redraw(true);}
    private boolean ready(){return active()&&a.client!=null&&!a.isDestroyed()&&!a.isFinishing();}
    private <T> void send(String progress,String failure,MainActivity.Request<T> task,Consumer<T> accept){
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
    private void withPolicy(boolean local,Runnable after){
        if(local||!a.state.optBoolean("localOnly",true)){after.run();return;}
        a.confirm("Allow hosted providers?","This changes routing for this office. A hosted model or voice can receive work you send and may incur charges.","Allow hosted",()->{
            if(!ready()||!a.owner())return;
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
        String stage=page==Page.ACCOUNT?"Account":page==Page.VOICE?"Voice":"Model";
        String count=page==Page.ACCOUNT?"1":page==Page.VOICE?"3":"2";
        a.label(a.column,a.owner()?stage+"   "+count+" / 3":"This device");
        String heading=page==Page.ACCOUNT?"Set up Agency":page==Page.VOICE?"Give Director a voice":
                page==Page.CHECK?"Check your model":connectorName.isEmpty()?providerName(provider):connectorName;
        a.title(heading);
        a.gap(a.column,12);
        LinearLayout body=a.frosted(a.column);
        if(!a.owner())deviceVoice(body);
        else if(page==Page.ACCOUNT)account(body);
        else if(page==Page.MODEL)model(body);
        else if(page==Page.CHECK)check(body);
        else voice(body);
        if(!error.isEmpty()||!busy.isEmpty()){
            TextView t=a.text(body,error.isEmpty()?busy:error,15,error.isEmpty()?a.muted:a.problem);
            t.setTextIsSelectable(false);t.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        }
        if(page!=Page.ACCOUNT&&a.owner())a.button(a.column,"Back to connections",false,this::toAccount);
        a.gap(a.column,8);
    }
    private Button button(LinearLayout parent,String text,boolean primary,Runnable action){
        Button b=a.button(parent,text,primary,action);
        b.setEnabled(busy.isEmpty());
        if(!busy.isEmpty())b.setAlpha(.58f);
        if(!primary)b.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);
        return b;
    }
    private void hint(LinearLayout panel,String text){
        a.text(panel,text,14,a.muted).setTextIsSelectable(false);
    }
    private void choice(LinearLayout panel,String text,Runnable task){
        Button b=button(panel,text,false,task);
        b.setTextColor(a.ink);
        b.setCompoundDrawablesRelative(null,null,a.glyph("down",a.muted,17),null);
    }
    private void keyField(LinearLayout panel,String name){
        EditText old=credential;
        credential=a.secret(panel,name);credential.setTag("setup-key");
        if(old!=null&&!hidden){credential.setText(old.getText().toString());old.setText("");}
    }
    private String key(){return credential==null?"":a.value(credential);}

    private void status(String operation){
        if(!ready()||hidden||page!=Page.ACCOUNT||!a.owner()||!busy.isEmpty())return;
        a.ui.removeCallbacks(poll);
        boolean polling=operation==null&&waiting;
        send(polling?"":operation==null?"Checking sign-in…":"Updating sign-in…",
                "Couldn’t check ChatGPT. Try again or choose another connection.",
                c->api.call(c,operation==null?"setup":"setup/login",operation==null?null:json("action",operation)),response->{
            if(initial&&response.optBoolean("configured")){
                exit(true);return;
            }
            initial=false;
            hideCode();account=response.optJSONObject("codex");
            if(account==null){message("Update your office host to set up ChatGPT.");return;}
            String state=account.optString("state");
            waiting="pending".equals(state)||"starting".equals(state);
            if(hidden){hideCode();return;}
            if(!waiting)requestedLogin=false;
            redraw(polling);
            if(waiting)a.ui.postDelayed(poll,2600);
            else scan();
        });
    }
    private void account(LinearLayout panel){
        if(account==null){
            hint(panel,"Start with ChatGPT, use your own API key or choose a local model.");
            if(busy.isEmpty())button(panel,"Check ChatGPT",true,()->status(null));
        }else if(waiting){
            String code=account.optString("userCode");
            if(code.matches("[A-Za-z0-9-]{4,32}")&&verificationLink(account.optString("verificationUri"))){
                hint(panel,"Enter this one-time code on OpenAI’s sign-in page.");
                codeView=a.text(panel,code,25,a.ink);
                codeView.setTypeface(Typeface.MONOSPACE);codeView.setGravity(Gravity.CENTER);
                codeView.setSaveEnabled(false);codeView.setTextIsSelectable(false);
                codeView.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
                codeView.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
                button(panel,"Open OpenAI sign-in",true,this::verify);
            }else hint(panel,"Waiting for sign-in on the office host…");
            if(requestedLogin||!code.isEmpty())
                button(panel,"Cancel sign-in",false,()->{waiting=false;hideCode();status("cancel");});
            if(!error.isEmpty())button(panel,"Check sign-in",false,()->status(null));
        }else if(account.optBoolean("signedIn")){
            hint(panel,"Signed in on your office host. Test a model to check plan access.");
            button(panel,"Continue with ChatGPT",true,()->useService(serviceFor("codex"),null));
        }else if("apikey".equals(account.optString("method"))||"other".equals(account.optString("method"))){
            hint(panel,"Codex already uses another sign-in method. You can keep it or switch to ChatGPT in Codex on your computer.");
            button(panel,"Check sign-in again",false,()->status(null));
        }else if(!account.optBoolean("available")){
            hint(panel,"Use ChatGPT through an office signed in on your computer, or connect an API directly here.");
            button(panel,"Connect a ChatGPT office",true,this::switchOffice);
            if(!a.deviceOffice)button(panel,"Check again",false,()->status(null));
        }else{
            if("failed".equals(account.optString("state")))hint(panel,"Sign-in didn’t finish. Try again or use a different connection.");
            hint(panel,"Use your ChatGPT plan through Codex. OpenAI API and voice keys are separate.");
            button(panel,"Sign in with ChatGPT",true,()->{requestedLogin=true;status("start");});
        }
        a.gap(panel,10);a.divider(panel);
        if(!waiting)results(panel);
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
        if(inventory==null||items(inventory,"voices").stream().allMatch(x->items(x,"voices").isEmpty())&&installed.isEmpty())
            button(panel,"Set up voice only",false,()->voices(""));
        if(account==null||account.optBoolean("available")||"apikey".equals(account.optString("method")))
            button(panel,"Paste device link",false,this::switchOffice);
        button(panel,"Link my device",false,a.links::invite);
    }
    private void verify(){
        if(!active()||account==null||hidden)return;
        String destination=account.optString("verificationUri");
        if(!verificationLink(destination)){message("Request a new sign-in code.");return;}
        try{
            a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(destination)).addCategory(Intent.CATEGORY_BROWSABLE));
        }catch(android.content.ActivityNotFoundException unavailable){message("OpenAI sign-in needs a browser on this device.");}
    }

    private void scan(){
        if(!ready()||hidden||!a.owner()||page!=Page.ACCOUNT||waiting)return;
        if(!loadingVoice&&!previewReady)deviceVoices(true);
        send("Finding your models and voices…","Scan unavailable. Retry or connect a provider manually.",
            c->api.call(c,"setup/scan",null),selection->{
                inventory=selection;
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
                if(model.optJSONArray("efforts")!=null&&model.optJSONArray("efforts").length()>0)
                    description+=" · Reasoning";
                models.add(new SetupResults.Entry(name,description,id,()->useService(p,model)));
            }
            if(!chat){
                String detail="local".equals(p.optString("method"))?"Local server":
                        p.optBoolean("configured")?"Connected · Browse models":"Connect with an API key";
                providers.add(new SetupResults.Entry(group,detail,type,()->useService(p,null)));
            }
        }
        int count=installed.size();
        for(JSONObject p:items(inventory,"voices"))count+=items(p,"voices").size();
        if(inventory!=null){
            String totals=models.size()+" "+(models.size()==1?"model":"models")+"  ·  "+count+" "+(count==1?"voice":"voices");
            a.label(body,totals);
            SetupResults.draw(a,body,"Models",models,busy.isEmpty());
            if(count>0)button(body,"Browse voices",false,()->voices(""));
            if(!providers.isEmpty()){
                a.heading(body,"Connections");
                SetupResults.draw(a,body,"Providers",providers,busy.isEmpty());
            }
        }
        if(busy.isEmpty()&&!waiting)button(body,"Scan again",false,()->status(null));
    }
    private void useService(JSONObject row,JSONObject model){
        if(!ready()||!a.owner()||!busy.isEmpty())return;
        if(row==null){selectProvider("codex");return;}
        cancelRequests();clearDraft();initial=false;error="";
        connection=row;provider=row.optString("provider");url=row.optString("baseURL");
        sourceProfile=row.optString("profileID");
        connectorName=row.optString("name",providerName(provider));page=Page.MODEL;
        if(!items(row,"models").isEmpty())catalog=row;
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
        if(saved==null||!key().isEmpty()||!provider.equals(saved.optString("provider"))||!url.equals(saved.optString("baseURL")))return null;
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
                if(!url.isEmpty())hint(panel,url);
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
            if(connection==null||!connection.optBoolean("configured")&&!"local".equals(connection.optString("method"))){
                keyField(panel,"API key, if needed");credential.setEnabled(busy.isEmpty());
                hint(panel,"Verify the destination. The office stores a key only when you save the profile.");
            }else hint(panel,"Using your existing connection.");
        }else hint(panel,"Model availability and reasoning levels come from your ChatGPT connection.");
        button(panel,catalog==null?"Find models":"Refresh models",false,()->discover(""));
        if(catalog!=null&&!items(catalog,"models").isEmpty()){
            choice(panel,selected==null?"Choose model":"Model · "+selected.optString("name",selected.optString("id")),this::chooseModel);
        }
        if(manual){
            EditText field=a.edit(panel,"Model ID",manualID,false);field.setTag("setup-model");
            field.setEnabled(busy.isEmpty());
            a.observe(field,s->{manualID=s.trim();});
            hint(panel,"Manual IDs use the provider’s default reasoning.");
        }else{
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
            hint(panel,detail+(context>0?" · "+String.format(Locale.getDefault(),"%,d",context)+" token context":""));
        }
        if(selected!=null||manual){
            EditText title=a.edit(panel,"Profile name (optional)",label,false);
            title.setTag("setup-profile");title.setEnabled(busy.isEmpty());a.observe(title,s->label=s.trim());
            a.gap(panel,7);
            button(panel,"Save new profile",true,this::saveProfile);
        }
        if(!"codex".equals(provider)&&selected!=null)hint(panel,"Saving a new profile keeps existing work unchanged.");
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
        EditText filter=a.edit(box,"Find by model name or ID","",false);
        LinearLayout rows=a.vertical();box.addView(rows,-1,-2);
        AlertDialog dialog=a.dialog("Choose model",box);
        Consumer<String> display=q->{
            rows.removeAllViews();int count=0;
            for(JSONObject m:options){
                String name=m.optString("name",m.optString("id"));
                if(!(name+" "+m.optString("id")).toLowerCase(Locale.ROOT).contains(q.toLowerCase(Locale.ROOT)))continue;
                if(++count>32){hint(rows,"Narrow the search to see more models.");break;}
                button(rows,name,false,()->{dialog.dismiss();selectModel(m);});
            }
            if(count==0)hint(rows,"No models match.");
        };
        a.observe(filter,display);display.accept("");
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
    private void saveProfile(){
        if(!validEndpoint())return;
        String id=selected==null?manualID:selected.optString("id");
        if(id.isEmpty()){message("Choose a model or enter its ID.");return;}
        int context=selected==null?0:selected.optInt("context");
        JSONObject saved=matchingProfile();
        if(saved!=null&&id.equals(saved.optString("model"))&&
                ("auto".equals(effort)||effort.equals(saved.optString("effort")))){checkExisting(saved);return;}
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
            });
        });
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
            button(panel,"Use for new briefs",true,()->{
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
        fast=profile;chosenDeviceVoice=localVoice();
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
    private void keyControls(LinearLayout panel,JSONObject source){
        boolean configured=source.optBoolean("configured");
        if(configured&&!replaceVoiceKey){
            button(panel,"Change voice key",false,()->{replaceVoiceKey=true;redraw(true);});
            return;
        }
        String id=source.optString("id");
        serviceShortcut(panel,item(inventory,"voices",id));
        hint(panel,"Voice API access is separate from ChatGPT. This key stays with your office.");
        keyField(panel,configured?"Replace API key":"Voice API key");
        credential.setEnabled(busy.isEmpty());
        button(panel,configured?"Update voice key":"Save voice key",false,()->{
            if(key().isEmpty()){message("Enter a voice API key.");return;}
            Runnable save=()->{
                JSONObject request=json("provider",id,"key",key());clearSecret();
                send("Saving voice key…","Couldn’t save the key. Check the office credential store.",
                    c->api.call(c,"voice/key",request),prefs->{
                        speech=prefs;replaceVoiceKey=false;cursor="";query="";
                        if(chosenVoice!=null)libraryOnly=true;
                        refreshVoicesWhenReady();
                    });
            };
            if(configured)a.confirm("Replace this voice key?","The office will use the new key for all "+source.optString("name")+" requests.","Replace",save);
            else save.run();
        });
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
            voiceResults(panel);
            JSONObject selected=item(speech,"providers",voiceProvider);
            String name=selected==null?"Android offline":selected.optString("name");
            choice(panel,"Playback · "+name,()->{
                List<JSONObject> sources=new ArrayList<>();
                sources.add(json("id",DEVICE,"name","Android offline"));
                for(JSONObject p:items(speech,"providers"))if(p.optBoolean("tts")&&
                        (!a.deviceOffice||!"local".equals(p.optString("id"))||p.optBoolean("ready")))sources.add(p);
                a.choose("Playback",sources,p->{pickVoiceProvider(p);redraw(true);});
            });
        }else if(busy.isEmpty())button(panel,"Reload voice services",false,this::loadSpeech);
        if(DEVICE.equals(voiceProvider)){deviceVoice(panel);return;}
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
            keyControls(panel,source);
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
        if(!supported.isEmpty())choice(panel,"Voice model · "+voiceModel,()->
                a.choose("Voice model",supported,m->{voiceModel=m.optString("id");redraw(true);}));
        EditText search=a.edit(panel,"Search voices",query,false);search.setTag("setup-voice-query");
        search.setEnabled(busy.isEmpty());
        a.observe(search,s->{if(!query.equals(s.trim())){query=s.trim();cursor="";}});
        button(panel,"Find voices",false,()->lookup(false));
        if(!voices.isEmpty())choice(panel,chosenVoice==null?"Choose a voice":"Voice · "+chosenVoice.optString("name"),
                ()->a.choose("Voice",voices,v->{a.voice.silence();chosenVoice=v;libraryOnly=false;redraw(true);}));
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
        voiceProvider=provider.optString("id");chosenVoice=null;voices.clear();query="";cursor="";error="";
        libraryOnly=false;replaceVoiceKey=false;
        JSONObject group=item(inventory,"voices",voiceProvider);
        if(group!=null&&!"library".equals(group.optString("source"))&&provider.optBoolean("ready"))
            for(JSONObject v:items(group,"voices"))if(v.optString("id").startsWith(voiceProvider+":"))voices.add(v);
        JSONObject defaults=speech.optJSONObject("options");
        JSONObject options=defaults==null?null:defaults.optJSONObject(voiceProvider);
        voiceModel=options==null?"":options.optString("model");
        List<JSONObject> models=voiceModels(provider);
        if(!contains(models,voiceModel))voiceModel=models.isEmpty()?"":models.get(0).optString("id");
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
            c->api.preview(c,body),sound->{redraw(true);if(!hidden)a.voice.play(sound);});
        withPolicy(local,()->{
            if(local||sample)preview.run();
            else a.confirm("Generate a voice sample?","This uses your voice API balance to speak a short sample. No conversation will be sent.","Generate sample",preview);
        });
    }
    private void deviceVoice(LinearLayout panel){
        if(!a.owner())voiceResults(panel);
        hint(panel,"The phone button asks for microphone access when you use it.");
        if(installed.isEmpty()){
            if(loadingVoice)hint(panel,"Checking installed voices…");
            else if(!offlineIssue.isEmpty())hint(panel,offlineIssue);
            button(panel,"Find offline voices",false,()->deviceVoices(false)).setEnabled(!loadingVoice&&busy.isEmpty());
        }else{
            List<JSONObject> choices=new ArrayList<>();
            String name="";
            for(Voice v:installed){
                String title=v.getLocale().getDisplayName()+" · "+v.getName();
                if(v.getName().equals(chosenDeviceVoice))name=title;
                choices.add(json("id",v.getName(),"name",title));
            }
            choice(panel,"Voice · "+name,()->a.choose("Offline voice",choices,v->{chosenDeviceVoice=v.optString("id");redraw(true);}));
            button(panel,"Preview voice",false,()->{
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
        stopPreview();offlineIssue="";
        loadingVoice=true;if(!automatic)redraw(true);
        long version=++audioGeneration;
        try{
            preview=new TextToSpeech(a,status->a.ui.post(()->{
                if(version!=audioGeneration||hidden||!ready()||preview==null)return;
                loadingVoice=false;
                try{
                    if(status==TextToSpeech.SUCCESS&&preview.getVoices()!=null){
                        for(Voice v:preview.getVoices())if(!v.isNetworkConnectionRequired()&&
                            !v.getFeatures().contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED))installed.add(v);
                    }
                }catch(RuntimeException unavailable){installed.clear();}
                if(installed.isEmpty()){
                    offlineIssue="No offline voice found. Check Android text-to-speech settings or use text.";
                    if(page==Page.VOICE&&DEVICE.equals(voiceProvider))redraw(true);
                    return;
                }
                Locale locale=Locale.getDefault();
                installed.sort(Comparator.comparing((Voice v)->!v.getLocale().getLanguage().equals(locale.getLanguage()))
                        .thenComparing(v->v.getLocale().getDisplayName()).thenComparing(Voice::getName));
                if(installed.stream().noneMatch(v->v.getName().equals(chosenDeviceVoice)))chosenDeviceVoice=installed.get(0).getName();
                previewReady=true;
                if(page==Page.ACCOUNT||page==Page.VOICE&&DEVICE.equals(voiceProvider))redraw(true);
            }));
        }catch(RuntimeException unavailable){
            loadingVoice=false;offlineIssue="Android voice playback is unavailable.";
            if(!automatic)redraw(true);
        }
    }
    private void stopPreview(){
        audioGeneration++;
        if(preview!=null){preview.stop();preview.shutdown();preview=null;}
        installed.clear();loadingVoice=false;previewReady=false;
    }
    private void finish(){
        if(!ready()||!busy.isEmpty())return;
        boolean office=!DEVICE.equals(voiceProvider)&&a.owner();
        Runnable saveDevice=()->{
            prefs().edit().putString(preferenceKey()+".voice",chosenDeviceVoice).putBoolean(preferenceKey()+".host",office).apply();
            stopPreview();a.voice.silence();exit(true);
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
