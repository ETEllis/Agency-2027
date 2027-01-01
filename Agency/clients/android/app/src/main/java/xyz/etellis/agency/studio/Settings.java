package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.joined;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.AlertDialog;
import android.content.Context;
import android.net.Uri;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;

import org.json.JSONArray;
import org.json.JSONObject;

import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;

final class Settings {
    final static String[] providers={"ollama","lmstudio","mlx","compatible","openai","responses","anthropic","gemini","openrouter","codex"};
    final static String[] triggers={"time","message","received","inbound","context","approval","complete","failed","evidence","manual"};
    private final MainActivity a;
    private JSONObject speech, hosting;
    private boolean waiting;
    Settings(MainActivity activity){a=activity;}
    void clear(){speech=null;hosting=null;waiting=false;}
    void display(String route){
        if(a.wide()){
            LinearLayout detail=a.split(.39f);
            hub();a.column=detail;
            if("setup".equals(route))route="models";
        }
        switch(route) {
            case "models": models();break;
            case "devices": devices();break;
            case "schedules": schedules();break;
            case "voice": voices();break;
            case "hosts": hosts();break;
            default: hub();
        }
    }
    private void entry(String title,String icon,String key,Runnable open){
        Button option=a.button(a.column,title,false,open);
        option.setCompoundDrawablesRelative(a.glyph(icon,a.relay,21),null,a.glyph("arrow",a.muted,16),null);
        option.setGravity(android.view.Gravity.START|android.view.Gravity.CENTER_VERTICAL);
        option.setTextColor(a.ink);option.setMinHeight(a.dp(53));
        boolean chosen=a.route.equals(key)||a.wide()&&key.equals("models")&&a.route.equals("setup");
        option.setSelected(chosen);
        if(chosen)option.setBackground(a.pressed(a.tint,17,0x46539d99));
    }
    private OfficeFinish sample(int index){
        OfficeFinish swatch=new OfficeFinish(a,index,9);
        swatch.setBounds(0,0,a.dp(38),a.dp(28));
        return swatch;
    }
    private void appearance(){
        int selected=OfficeFinish.current(a);
        Button row=a.button(a.column,"Appearance · "+OfficeFinish.NAMES[selected],false,()->{
            android.widget.ArrayAdapter<String> choices=new android.widget.ArrayAdapter<String>(a.palette,
                    android.R.layout.select_dialog_singlechoice,OfficeFinish.NAMES){
                @Override public android.view.View getView(int position,android.view.View recycled,android.view.ViewGroup parent){
                    android.view.View view=super.getView(position,recycled,parent);
                    if(view instanceof android.widget.TextView){
                        android.widget.TextView label=(android.widget.TextView)view;
                        label.setCompoundDrawablesRelative(sample(position),null,null,null);
                        label.setCompoundDrawablePadding(a.dp(14));
                        label.setMinHeight(a.dp(56));
                    }
                    return view;
                }
            };
            new AlertDialog.Builder(a.palette).setTitle("Office finish")
                .setSingleChoiceItems(choices,selected,(dialog,index)->{
                    dialog.dismiss();
                    if(index==selected)return;
                    OfficeFinish.select(a,index);
                    a.feedback.emit(StudioFeedback.Cue.SWITCH,a.column);
                    a.redraw();
                })
                .setNegativeButton("Cancel",null).show();
        });
        row.setGravity(android.view.Gravity.START|android.view.Gravity.CENTER_VERTICAL);
        row.setTextColor(a.ink);row.setMinHeight(a.dp(53));
        row.setCompoundDrawablesRelative(sample(selected),null,a.glyph("down",a.muted,17),null);
        row.setContentDescription("Office appearance, "+OfficeFinish.NAMES[selected]+". Change finish on this device.");
    }
    private void themeChoice(){
        int selected=a.themeChoice();
        Button option=a.button(a.column,"Theme · "+MainActivity.THEMES[selected],false,()->
            new AlertDialog.Builder(a.palette).setTitle("Theme")
                .setSingleChoiceItems(MainActivity.THEMES,selected,(dialog,index)->{
                    dialog.dismiss();
                    if(index!=selected){
                        a.feedback.emit(StudioFeedback.Cue.SWITCH,a.column);
                        a.chooseTheme(index);
                    }
                }).setNegativeButton("Cancel",null).show());
        option.setCompoundDrawablesRelative(a.glyph("theme",a.relay,22),null,a.glyph("down",a.muted,17),null);
        option.setGravity(android.view.Gravity.START|android.view.Gravity.CENTER_VERTICAL);
        option.setTextColor(a.ink);option.setMinHeight(a.dp(53));
        option.setContentDescription("Theme, "+MainActivity.THEMES[selected]+". Choose System, Light or Dark.");
    }
    private void windowChoice(){
        boolean orbit=Observatory.selected(a);
        String[] names={"Observatory","Coast"};
        Button option=a.button(a.column,"Window · "+names[orbit?0:1],false,()->
            new AlertDialog.Builder(a.palette).setTitle("Office window")
                .setSingleChoiceItems(names,orbit?0:1,(dialog,index)->{
                    dialog.dismiss();
                    if(orbit==(index==0))return;
                    Observatory.choose(a,index==0);
                    a.feedback.emit(StudioFeedback.Cue.SWITCH,a.column);
                    a.redraw();
                }).setNegativeButton("Cancel",null).show());
        option.setCompoundDrawablesRelative(a.glyph(orbit?"director":"office",a.relay,22),null,a.glyph("down",a.muted,17),null);
        option.setGravity(android.view.Gravity.START|android.view.Gravity.CENTER_VERTICAL);
        option.setTextColor(a.ink);option.setMinHeight(a.dp(53));
        option.setContentDescription("Office window, "+names[orbit?0:1]+". Change window on this device.");
    }
    private void feedback(){
        LinearLayout body=a.vertical();
        CheckBox sounds=a.toggle(body,"Sounds",a.feedback.sounds());
        CheckBox haptics=a.toggle(body,"Haptics",a.feedback.haptics());
        a.text(body,"Only on this device. System mute and touch preferences apply. During a call, the handset lifts silently.",14,a.muted);
        a.gap(body,12);
        StudioFeedback.Cue[] cues=StudioFeedback.Cue.values();
        String[] names=new String[cues.length];
        for(int i=0;i<cues.length;i++)names[i]=cues[i].title;
        int[] choice={StudioFeedback.Cue.SEND.ordinal()};
        Button select=a.button(body,names[choice[0]],false,()->{});
        select.setCompoundDrawablesRelative(null,null,a.glyph("down",a.muted,18),null);
        select.setOnClickListener(v->a.options("Choose a preview",names,label->{
            int index=java.util.Arrays.asList(names).indexOf(label);
            if(index<0)return;
            choice[0]=index;
            select.setText(label);
        }));
        Button preview=a.button(body,"Preview",false,()->a.feedback.preview(cues[choice[0]],body));
        preview.setEnabled(sounds.isChecked()||haptics.isChecked());
        sounds.setOnCheckedChangeListener((v,on)->{
            a.feedback.sounds(on);preview.setEnabled(on||haptics.isChecked());
        });
        haptics.setOnCheckedChangeListener((v,on)->{
            a.feedback.haptics(on);preview.setEnabled(on||sounds.isChecked());
        });
        a.dialog("Sounds and haptics",body);
    }
    private void about(){
        LinearLayout body=a.vertical();
        android.widget.TextView word=a.text(body,"Agency",27,a.dark?0xffffffff:0xff101114);
        word.setTextIsSelectable(false);
        word.setTypeface(a.getResources().getFont(R.font.agency_signature));
        word.setPadding(0,0,0,0);word.setLetterSpacing(0);word.setLineSpacing(0,1);
        word.setTextDirection(android.view.View.TEXT_DIRECTION_LTR);word.setContentDescription("Agency");
        a.gap(body,8);a.text(body,a.getString(R.string.tagline),15,a.muted);
        a.heading(body,"Agency Signature");
        a.text(body,"Adapted from Instrument Sans by the Agency contributors. Licensed under the SIL Open Font License 1.1.",15,a.ink);
        android.widget.TextView license=a.text(body,"",13,a.muted);
        AlertDialog window=a.dialog("About",body);
        a.io.execute(()->{
            StringBuilder full=new StringBuilder();
            try(java.io.BufferedReader in=new java.io.BufferedReader(new java.io.InputStreamReader(
                    a.getAssets().open("OFL.txt"),java.nio.charset.StandardCharsets.UTF_8))){
                String line;
                while((line=in.readLine())!=null)full.append(line).append('\n');
            }catch(java.io.IOException error){
                full.append("The complete license is available with the Agency source in brand/OFL.txt.");
            }
            a.ui.post(()->{if(!a.isDestroyed()&&window.isShowing())license.setText(full.toString());});
        });
    }
    private void hub(){
        a.title("Settings");
        a.label(a.column,a.state.optString("host"));
        a.text(a.column,(a.deviceOffice?"On this device":a.client.origin)+"\n"+a.me.optString("name")+" · "+(a.owner()?"Owner":"Selected rooms"),15,a.muted);
        a.gap(a.column,9);a.divider(a.column);
        entry(a.owner()?"Set up Agency":"Device voice","director","onboarding",a.setup::open);
        themeChoice();
        windowChoice();
        appearance();
        entry("Sounds and haptics","sound","feedback",this::feedback);
        entry("Models and routing","setup","models",()->a.open("models"));
        if(a.owner()){
            entry("Voices and playback","sound","voice",()->{speech=null;waiting=false;a.open("voice");});
            entry("Schedules and triggers","time","schedules",()->a.open("schedules"));
            entry("Devices and access","review","devices",()->a.open("devices"));
            entry("Host options","office","hosts",()->{waiting=false;a.open("hosts");});
        }else entry("Paste device link","review","devices",a.links::paste);
        a.divider(a.column);
        if(a.owner()){
            boolean local=a.state.optBoolean("localOnly");
            a.heading(a.column,local?"Local inference only":"Hosted profiles allowed");
            a.button(a.column,local?"Allow hosted profiles":"Limit inference to this host",false,()->a.confirm("Change office routing?",
                    local?"Hosted models may receive selected context and incur charges.":"In-flight jobs using hosted profiles may pause.",
                    "Change routing",()->a.action(json("action","localOnly","enabled",!local),reply->speech=null)));
        }
        CheckBox alerts=a.toggle(a.column,"Notify me when a review arrives",a.getPreferences(Context.MODE_PRIVATE).getBoolean("notifications",false));
        alerts.setOnCheckedChangeListener((v,on)->a.alerts(on));
        a.text(a.column,"Alerts are generated on this device while connected. Review updates when you return.",14,a.muted);
        entry("About","director","about",this::about);
        if(a.deviceOffice)a.button(a.column,"Connect another office",false,a.setup::switchOffice);
        else a.button(a.column,"Disconnect device",false,()->a.confirm("Disconnect?","This removes the saved pairing from this device. Revoke the token on the host to invalidate access.","Disconnect",()->a.disconnect("")));
    }
    private void hosts(){
        a.title("Host options");
        a.text(a.column,"Review regions, costs, capacity and removal steps before choosing a server. The app does not purchase or deploy resources.",15,a.muted);
        if(hosting==null){
            if(!waiting){
                waiting=true;
                a.read(c->c.request("hosting",null),r->{hosting=r;waiting=false;a.redraw();});
            }
            a.button(a.column,"Refresh options",false,()->{waiting=false;a.redraw();});
            return;
        }
        a.text(a.column,"Reviewed "+hosting.optString("verified")+" · "+hosting.optString("currency"),14,a.muted);
        for(JSONObject plan:items(hosting,"plans")){
            LinearLayout panel=a.panel(a.column);
            a.heading(panel,plan.optString("name"));
            a.text(panel,plan.optString("shape")+"\n"+plan.optString("estimate")+"\n"+plan.optString("terms"),15,a.ink);
            a.button(panel,"Inspect setup and cleanup",false,()->{
                LinearLayout detail=a.vertical();
                a.label(detail,"REGIONS");
                a.text(detail,joined(plan.optJSONArray("regions")),14,a.muted);
                a.heading(detail,"Limits");
                a.text(detail,joined(plan.optJSONArray("limits")),15,a.ink);
                JSONArray steps=plan.optJSONArray("steps");
                a.heading(detail,"On the office host");
                for(int i=0;steps!=null&&i<steps.length();i++)a.text(detail,(i+1)+". "+steps.optString(i),15,a.ink);
                a.text(detail,"deploy/studio/agency-host plan "+plan.optString("id"),14,a.muted);
                a.heading(detail,"Remove resources");
                a.text(detail,plan.optString("cleanup"),15,a.ink);
                a.text(detail,plan.optString("source"),14,a.relay);
                a.dialog(plan.optString("name"),detail);
            });
        }
    }
    private void models(){
        a.title("Models");
        if(a.owner())a.button(a.column,"Add profile",true,a.setup::open);
        for(JSONObject model:a.owner()?items(a.state,"profiles"):a.models()){
            String id=model.optString("id");
            LinearLayout body=a.panel(a.column);
            a.heading(body,model.optString("name"));
            a.label(body,model.optBoolean("local")?"HOST":"HOSTED");
            a.text(body,model.optString("model")+" · "+model.optString("provider")+"\n"+
                    "Context "+model.optInt("context")+" · Parallel "+model.optInt("concurrency")+"\n"+
                    "Effort "+model.optString("effort")+" → "+model.optString("effectiveEffort")+"\n"+
                    "Tools "+(model.optBoolean("tools")?"enabled":"off"),14,a.muted);
            if(id.equals(a.state.optString("defaultModel","local")))a.label(body,"BRIEF DEFAULT");
            if(!a.owner())continue;
            if(model.optBoolean("ready")&&!id.equals(a.state.optString("defaultModel","local"))&&FirstRun.contains(a.models(),id))
                a.button(body,"Use for new briefs",false,()->a.action(json("action","defaultModel","model",id),reply->{if(a.brief.trim().isEmpty())a.model=id;}));
            LinearLayout actions=a.row(body);
            a.button(actions,"Edit",false,()->profile(model));
            a.button(actions,"Test",false,()->a.providerConsent(id,()->a.action(json("action","test","model",id),r->a.toast(r.optString("text","Profile responded")))));
            a.button(actions,"Discover",false,()->a.providerConsent(id,()->a.action(json("action","discover","model",id),r->{
                LinearLayout values=a.vertical();
                JSONArray list=r.optJSONArray("models");
                if(list==null||list.length()==0)a.text(values,"No models returned.",15,a.muted);
                for(int i=0;list!=null&&i<Math.min(250,list.length());i++){
                    String name=list.optString(i);
                    a.button(values,name,false,()->{
                        try {profile(new JSONObject(model.toString()).put("model",name).put("name",name).put("id","profile-"+java.util.UUID.randomUUID()).put("effort","auto"));}
                        catch(Exception e){a.toast("Unable to prepare profile.");}
                    });
                }
                a.dialog("Models",values);
            })));
        }
    }
    static void reasoning(MainActivity a,String id,String provider,String url,String model,String key,
                          boolean agent,Consumer<String> pick){
        if(model.isEmpty()){a.toast("Choose a model first.");return;}
        boolean local=FirstRun.localEndpoint(provider,url,model);
        if(!local&&a.state.optBoolean("localOnly",true)){a.toast("Allow hosted profiles to discover reasoning levels.");return;}
        JSONObject profile=a.find("profiles",id);
        String saved=profile!=null&&provider.equals(profile.optString("provider"))&&url.equals(profile.optString("baseURL"))?id:"";
        Runnable load=()->a.read(c->c.request("setup/catalog",json("provider",provider,"baseURL",url,"model",model,"key",key,"profileID",saved)),result->{
            JSONObject info=OfficeClient.item(result,"models",model);
            String[] choices=FirstRun.levels(info);
            if(agent)choices[0]="inherit";
            FirstRun.pickLevel(a,provider,choices,pick);
        });
        if(local)load.run();
        else a.confirm("Read reasoning levels?","Check available options for this model with the selected provider.","Read options",load);
    }
    private void profile(JSONObject old){
        LinearLayout body=a.vertical();
        String[] provider={old.optString("provider")},effort={old.optString("effort","auto")};
        if(effort[0].isEmpty())effort[0]="auto";
        EditText name=a.edit(body,"Profile name",old.optString("name"),false);
        Button type=a.button(body,"Provider · "+provider[0],false,()->{});
        EditText url=a.edit(body,"Base URL or provider default",old.optString("baseURL"),false);
        EditText model=a.edit(body,"Model ID",old.optString("model"),false);
        EditText key=a.secret(body,"New API key if required");
        a.text(body,"Codex uses an eligible ChatGPT login on the office host. Other keys are stored on the host. Check the endpoint before entering a key.",14,a.muted);
        Button level=a.button(body,"Reasoning · "+effort[0],false,()->{});
        Consumer<String> display=p->{
            int visibility="codex".equals(p)?android.view.View.GONE:android.view.View.VISIBLE;
            key.setVisibility(visibility);url.setVisibility(visibility);
        };
        display.accept(provider[0]);
        Consumer<String> setEffort=s->{effort[0]=s;level.setText("Reasoning · "+s);};
        a.observe(model,s->setEffort.accept("auto"));
        a.observe(url,s->{key.setText("");setEffort.accept("auto");});
        type.setOnClickListener(v->a.options("Provider",providers,p->{
            if(!provider[0].equals(p)){key.setText("");url.setText("");setEffort.accept("auto");}
            provider[0]=p;type.setText("Provider · "+p);display.accept(p);
        }));
        level.setOnClickListener(v->reasoning(a,old.optString("id"),provider[0],a.value(url),a.value(model),a.value(key),false,setEffort));
        EditText context=a.edit(body,"Context limit",String.valueOf(old.optInt("context",8192)),false);
        EditText limit=a.edit(body,"Maximum parallel requests",String.valueOf(old.optInt("concurrency",1)),false);
        EditText in=a.edit(body,"Input price per million",String.valueOf(old.optDouble("inputPrice",0)),false);
        EditText out=a.edit(body,"Output price per million",String.valueOf(old.optDouble("outputPrice",0)),false);
        CheckBox tools=a.toggle(body,"Enable supported tools",old.optBoolean("tools"));
        AlertDialog dialog=a.dialog("Model profile",body);
        dialog.getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE);
        dialog.setOnDismissListener(d->key.setText(""));
        a.button(body,"Save profile",true,()->{
            try{
                JSONObject record=json("id",old.optString("id"),"name",a.value(name),"provider",provider[0],"model",a.value(model),
                        "baseURL",a.value(url),"context",Integer.parseInt(a.value(context)),"concurrency",Integer.parseInt(a.value(limit)),
                        "inputPrice",Double.parseDouble(a.value(in)),"outputPrice",Double.parseDouble(a.value(out)),
                        "tools",tools.isChecked(),"effort",effort[0].equals("inherit")?"":effort[0]);
                a.confirm("Save connection?","Verify the endpoint. Jobs using a changed connection may pause.","Save",()->
                    a.action(json("action","profile","profile",record,"key",provider[0].equals("codex")?null:a.value(key)),r->{key.setText("");dialog.dismiss();}));
            }catch(IllegalArgumentException e){a.toast("Check prices, context and concurrency.");}
        });
    }
    private void devices(){
        a.title("Devices");
        if(a.owner()){
            a.button(a.column,"Link my device",true,a.links::invite);
            a.button(a.column,"Pair another device",false,this::pair);
        }
        a.button(a.column,"Paste device link",false,a.links::paste);
        for(JSONObject d:items(a.state,"devices")){
            LinearLayout card=a.panel(a.column);
            a.heading(card,d.optString("name"));
            a.text(card,d.optBoolean("owner")?"Owner":joined(d.optJSONArray("rooms")),14,a.muted);
            if(d.optBoolean("revoked"))a.text(card,"Revoked",14,a.problem);
            else if(a.owner()&&!"owner".equals(d.optString("id")))a.button(card,"Revoke",false,()->a.confirm("Revoke this token?",
                    "Access will end and its ongoing work may pause.","Revoke",()->a.action(json("action","revoke","id",d.optString("id")),null)));
        }
    }
    private void pair(){
        LinearLayout body=a.vertical();
        EditText name=a.edit(body,"Device name","",false);
        CheckBox owner=a.toggle(body,"Full owner access",false);
        a.text(body,"Owners can approve decisions, change settings and pair more devices. For limited access select specific rooms below.",14,a.muted);
        JSONArray rooms=new JSONArray();
        for(JSONObject room:items(a.state,"rooms")){
            CheckBox active=a.toggle(body,room.optString("name"),false);
            active.setOnCheckedChangeListener((v,on)->{
                if(on)rooms.put(room.optString("id"));
                else for(int i=0;i<rooms.length();i++)if(room.optString("id").equals(rooms.optString(i)))rooms.remove(i);
            });
        }
        AlertDialog d=a.dialog("Pair device",body);
        a.button(body,"Generate token",true,()->{
            if(!owner.isChecked()&&rooms.length()==0){a.toast("Pick at least one room.");return;}
            a.confirm("Grant access to "+a.value(name)+"?",owner.isChecked()?"All rooms and settings":"Selected rooms","Generate",
                    ()->a.action(json("action","pair","name",a.value(name),"owner",owner.isChecked(),"rooms",rooms),r->{
                        d.dismiss();LinearLayout result=a.vertical();
                        a.text(result,"Copy this private token into the new device. You will not see it again.",15,a.ink);
                        a.text(result,r.optString("token","An earlier token exists. Revoke and reissue if lost."),14,a.relay);
                        AlertDialog modal=a.dialog("Device credential",result);
                        modal.getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE);
                    }));
        });
    }
    private void schedules(){
        a.title("Schedules");
        if(a.owner())a.button(a.column,"Schedule work",true,()->schedule(json("model",FirstRun.defaultProfile(a.models(),a.state.optString("defaultModel","local")),"preset",a.team)));
        for(JSONObject s:items(a.state,"schedules")){
            LinearLayout panel=a.panel(a.column);
            String id=s.optString("id");
            a.heading(panel,s.optString("name"));
            a.label(panel,s.optBoolean("paused")?"PAUSED":"ACTIVE");
            a.text(panel,s.optString("brief"),16,a.ink);
            a.text(panel,s.optString("zone")+" · "+s.optString("trigger")+"\nNext "+s.optString("at")+"\nLast "+s.optString("last","—"),14,a.muted);
            if(a.owner()){
                LinearLayout controls=a.row(panel);
                a.button(controls,s.optBoolean("paused")?"Resume":"Pause",false,()->a.action(json("action","toggleSchedule","id",id),null));
                a.button(controls,"Wake",false,()->a.providerConsent(s.optString("model"),()->a.action(json("action","wake","id",id),reply->a.open("run/"+reply.optString("id")))));
                a.button(controls,"Edit",false,()->schedule(s));
            }
            for(JSONObject job:a.recent)if(("schedule/"+id).equals(job.optString("source")))a.button(panel,job.optString("title"),false,()->a.open("run/"+job.optString("id")));
        }
    }
    private void schedule(JSONObject s){
        LinearLayout body=a.vertical();
        EditText name=a.edit(body,"Schedule",s.optString("name"),false);
        EditText brief=a.edit(body,"Assignment",s.optString("brief"),true);
        String[] room={s.optString("room")},team={s.optString("preset")},model={s.optString("model")},trigger={s.optString("trigger")},parent={s.optString("parent")};
        if(trigger[0].isEmpty())trigger[0]="time";
        List<JSONObject> rooms=items(a.state,"rooms");rooms.add(0,json("id","","name","New project"));
        choice(body,"Room",rooms,room);
        choice(body,"Team",items(a.state,"presets"),team);
        choice(body,"Model",a.models(),model);
        List<JSONObject> parents=items(a.state,"schedules");parents.remove(s);parents.add(0,json("id","","name","None"));
        choice(body,"After",parents,parent);
        Button event=a.button(body,"Trigger · "+trigger[0],false,()->{});
        event.setOnClickListener(v->a.options("Wake on",triggers,x->{trigger[0]=x;event.setText("Trigger · "+x);}));
        EditText zone=a.edit(body,"IANA time zone",s.optString("zone",ZoneId.systemDefault().getId()),false);
        EditText at=a.edit(body,"Next wake, yyyy-MM-ddTHH:mm",s.optString("at",ZonedDateTime.now().plusHours(1).format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)),false);
        EditText repeat=a.edit(body,"Interval in seconds, 0 for once",String.valueOf(s.optInt("interval")),false);
        EditText from=a.edit(body,"Quiet from HH:mm",s.optString("quietStart"),false);
        EditText until=a.edit(body,"Quiet until HH:mm",s.optString("quietEnd"),false);
        EditText budget=a.edit(body,"Token budget, 0 for default",String.valueOf(s.optInt("budget")),false);
        CheckBox paused=a.toggle(body,"Start paused",s.optBoolean("paused"));
        AlertDialog dialog=a.dialog("Schedule work",body);
        a.button(body,"Save",true,()->{
            try{
                JSONObject schedule=json("id",s.optString("id"),"name",a.value(name),"preset",team[0],"model",model[0],"room",room[0],
                        "brief",a.value(brief),"zone",a.value(zone),"at",a.value(at),"trigger",trigger[0],"parent",parent[0],
                        "interval",Integer.parseInt(a.value(repeat)),"budget",Integer.parseInt(a.value(budget)),"quietStart",a.value(from),
                        "quietEnd",a.value(until),"paused",paused.isChecked());
                a.confirm("Save this schedule?","Future wakes may start work using these profiles. Hosted calls may incur charges.","Save",
                        ()->a.action(json("action","schedule","schedule",schedule),r->dialog.dismiss()));
            }catch(IllegalArgumentException e){a.toast("Use whole numbers for the interval and budget.");}
        });
    }
    private void choice(LinearLayout body,String name,List<JSONObject> values,String[] selected){
        String current=selected[0];
        for(JSONObject x:values)if(current.equals(x.optString("id"))){current=x.optString("name");break;}
        Button b=a.button(body,name+" · "+current,false,()->{});
        b.setOnClickListener(v->a.choose(name,values,selection->{selected[0]=selection.optString("id");b.setText(name+" · "+selection.optString("name"));}));
    }
    private void voices(){
        a.title("Voices");
        a.text(a.column,"Android dictation and playback use on-device services. Office voice choices are separate and apply when you explicitly select host playback.",14,a.muted);
        if(speech==null){
            if(!waiting){waiting=true;a.read(c->c.request("voice/settings",null),r->{speech=r;waiting=false;a.redraw();});}
            a.button(a.column,"Refresh libraries",false,()->{waiting=false;a.redraw();});return;
        }
        a.text(a.column,"Office voice · "+speech.optString("voice"),15,a.ink);
        if(a.owner()){
            String[] fast={speech.optString("fast")},deep={speech.optString("deep")};
            List<JSONObject> profiles=a.models();profiles.add(0,json("id","","name","Office default"));
            choice(a.column,"Spoken answer",profiles,fast);
            List<JSONObject> review=a.models();review.add(0,json("id","","name","Off"));
            choice(a.column,"Review",review,deep);
            a.button(a.column,"Save conversation defaults",true,()->speechUpdate(json("fast",fast[0],"deep",deep[0])));
        }
        for(JSONObject provider:items(speech,"providers")){
            if(!a.owner()&&!"local".equals(provider.optString("id")))continue;
            LinearLayout card=a.panel(a.column);
            String id=provider.optString("id");
            a.heading(card,provider.optString("name"));
            a.text(card,provider.optString("detail"),14,a.muted);
            if(!provider.optBoolean("ready"))a.label(card,provider.optBoolean("configured")?"LOCAL POLICY":"NOT CONFIGURED");
            if(!"local".equals(id)&&a.owner())a.button(card,"Manage key",false,()->{
                LinearLayout body=a.vertical();EditText key=a.secret(body,"Host API key");
                AlertDialog window=a.dialog(provider.optString("name"),body);
                window.getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE);
                window.setOnDismissListener(d->key.setText(""));
                a.button(body,"Save key on host",true,()->{
                    if(a.value(key).isEmpty())return;
                    saveKey(id,a.value(key));key.setText("");window.dismiss();
                });
                a.button(body,"Remove saved key",false,()->a.confirm("Remove key?","Future requests using this key may fail.","Remove",()->{saveKey(id,"");window.dismiss();}));
            });
            if(provider.optBoolean("ready")&&provider.optBoolean("tts")){
                a.button(card,"Browse voices",false,()->catalog(id));
                if(a.owner()){
                    a.button(card,"Voice controls",false,()->tune(provider));
                    if(provider.optBoolean("design"))a.button(card,"Design a voice",false,()->design(id));
                }
            }
        }
    }
    private void saveKey(String id,String key){
        a.read(c->c.request("voice/key",json("provider",id,"key",key)),prefs->{speech=prefs;a.redraw();});
    }
    private void speechUpdate(JSONObject fields){
        a.read(c->c.request("voice/settings",fields),prefs->{speech=prefs;a.toast("Voice settings saved");a.redraw();});
    }
    private void catalog(String id){
        LinearLayout panel=a.vertical();
        EditText query=a.edit(panel,"Search by name","",false);
        CheckBox favorites=a.toggle(panel,"Favorites only",false);
        CheckBox global=id.equals("fish")?a.toggle(panel,"Search public library",false):null;
        Button next=a.button(panel,"Load voices from provider",true,()->{});
        LinearLayout results=a.vertical();panel.addView(results,-1,-2);
        String[] cursor={""},last={""};
        AlertDialog dialog=a.dialog("Voice library",panel);
        next.setOnClickListener(v->{
            String base="voice/voices?provider="+id+"&q="+Uri.encode(a.value(query))+"&public="+(global!=null&&global.isChecked());
            if(!base.equals(last[0])){cursor[0]="";last[0]=base;}
            String path=base+"&cursor="+Uri.encode(cursor[0]);
            a.read(c->c.request(path,null),page->{
                if(!dialog.isShowing())return;
                if(cursor[0].isEmpty())results.removeAllViews();
                cursor[0]=page.optString("next");
                next.setText(cursor[0].isEmpty()?"Search again":"Load more");
                for(JSONObject voice:items(page,"voices")){
                    String key=voice.optString("id");
                    JSONArray saved=speech.optJSONArray("favorites");
                    boolean starred=false;
                    for(int i=0;saved!=null&&i<saved.length();i++)if(key.equals(saved.optString(i)))starred=true;
                    if(favorites.isChecked()&&!starred)continue;
                    a.heading(results,voice.optString("name"));
                    a.text(results,voice.optString("language")+" · "+voice.optString("description"),13,a.muted);
                    LinearLayout actions=a.row(results);
                    if(voice.optBoolean("preview")||id.equals("local")){
                        a.button(actions,"Preview",false,()->a.read(c->c.raw("voice/speak",json("voice",key,"text","Agency. Your intent, multiplied.","preview",!id.equals("local")),null),data->{if(dialog.isShowing())a.voice.play(data);}));
                    }
                    if(a.owner()){
                        a.button(actions,starred?"Unstar":"Star",false,()->{speechUpdate(json("favorite",key));dialog.dismiss();});
                        a.button(actions,"Assign",false,()->{
                            List<JSONObject> candidates=a.members();candidates.add(0,json("id","","name","Office default"));
                            a.choose("Assign voice",candidates,x->{
                                String actor=x.optString("id");
                                speechUpdate(actor.isEmpty()?json("voice",key):json("agent",actor,"assigned",key));
                                dialog.dismiss();
                            });
                        });
                    }
                }
                if(results.getChildCount()==0)a.text(results,"No matching voices.",14,a.muted);
            });
        });
        dialog.setOnDismissListener(x->a.voice.silence());
    }
    private void tune(JSONObject provider){
        String id=provider.optString("id");JSONObject all=speech.optJSONObject("options");
        JSONObject source=all==null?null:all.optJSONObject(id);final JSONObject values=source!=null?source:json();
        LinearLayout box=a.vertical();
        String[] model={values.optString("model")};
        JSONArray names=provider.optJSONArray("models");List<JSONObject> options=new ArrayList<>();
        for(int i=0;names!=null&&i<names.length();i++)options.add(json("id",names.optString(i),"name",names.optString(i)));
        choice(box,"Model",options,model);
        List<String> ids=new ArrayList<>();List<EditText> edits=new ArrayList<>();
        if(!"openai".equals(id))ids.add("speed");
        if("fish".equals(id)){ids.add("temperature");ids.add("topP");}
        if("elevenlabs".equals(id)){ids.add("stability");ids.add("similarity");}
        for(String key:ids){a.label(box,key);edits.add(a.edit(box,"Use provider default",values.optString(key),false));}
        AlertDialog d=a.dialog("Speech controls",box);
        a.button(box,"Save",true,()->{
            try{
                JSONObject result=json("model",model[0]);
                for(int i=0;i<ids.size();i++)if(!a.value(edits.get(i)).isEmpty())result.put(ids.get(i),Double.parseDouble(a.value(edits.get(i))));
                speechUpdate(json("options",json(id,result)));d.dismiss();
            }catch(Exception e){a.toast("Check numerical settings.");}
        });
    }
    private void design(String provider){
        LinearLayout form=a.vertical();EditText direction=a.edit(form,"Describe an original voice","",true);
        EditText script=a.edit(form,"Optional sample script","",true);
        a.text(form,provider.equals("fish")?"Up to 150 script characters.":"A 20–1,000 character description and an optional 100–1,000 character script.",14,a.muted);
        AlertDialog dialog=a.dialog("Design voice",form);
        a.button(form,"Generate previews",true,()->a.confirm("Use hosted voice design?","Your direction and script go to the provider and can incur charges. No account voice will be created.","Generate",()->{
            JSONObject body=json("provider",provider,"description",a.value(direction),"text",a.value(script));
            a.read(c->c.request("voice/design",body),r->{
                if(!dialog.isShowing())return;
                int count=0;
                for(JSONObject choice:items(r,"previews"))a.button(form,"Play "+(++count),false,()->{
                    try{a.voice.play(android.util.Base64.decode(choice.optString("audio"),android.util.Base64.DEFAULT));}
                    catch(IllegalArgumentException e){a.toast("Invalid voice preview.");}
                });
            });
        }));
        dialog.setOnDismissListener(x->a.voice.silence());
    }
}
