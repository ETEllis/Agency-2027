package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.component;
import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.joined;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.AlertDialog;
import android.graphics.Typeface;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.HashSet;

final class Work {
    private final MainActivity a;
    private final Map<String,JSONObject> snapshots=new HashMap<>();
    private final Map<String,String> notes=new HashMap<>();
    private final Map<String,String> selectedRoles=new HashMap<>();
    private String roomDraft="", draftRoom="", cursorRun="", eventID="";
    private boolean time, playing,showProcess;
    private Runnable step;

    Work(MainActivity activity){a=activity;}
    void stop(){if(step!=null)a.ui.removeCallbacks(step);step=null;playing=false;}
    void clear(){stop();notes.clear();selectedRoles.clear();snapshots.clear();roomDraft="";draftRoom="";cursorRun="";eventID="";}
    void jobRow(LinearLayout parent,JSONObject job){
        a.divider(parent);
        String status=job.optString("status");
        int color=status.equals("done")?a.ok:status.equals("failed")?a.problem:a.muted;
        String title=job.optString("title"),name=a.name("presets",job.optString("preset"));
        String progress=status+" · "+job.optInt("progress")+"%";
        LinearLayout row=a.row(parent);
        row.setPadding(a.dp(3),a.dp(8),a.dp(4),a.dp(8));
        row.setMinimumHeight(a.dp(68));row.setGravity(android.view.Gravity.CENTER_VERTICAL);
        row.setFocusable(true);row.setClickable(true);
        row.setContentDescription(title+". "+name+", "+progress+". Open assignment");
        row.setBackground(a.pressed(0,14,0x2863aaa8));
        row.setSoundEffectsEnabled(false);
        row.setOnClickListener(v->{a.tactile(v,false);a.open("run/"+job.optString("id"));});
        LinearLayout labels=a.vertical();row.addView(labels);a.flexible(labels);
        labels.setImportantForAccessibility(android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        TextView subject=a.text(labels,title,16,a.ink);
        subject.setTextIsSelectable(false);subject.setMaxLines(2);
        subject.setTypeface(Typeface.create(Typeface.DEFAULT,580,false));
        subject.setEllipsize(android.text.TextUtils.TruncateAt.END);
        subject.setPadding(0,0,a.dp(6),a.dp(3));
        TextView state=a.text(labels,name+"  ·  "+progress,13,color);
        state.setTextIsSelectable(false);state.setPadding(0,0,0,0);
        android.widget.ImageView arrow=new android.widget.ImageView(a);arrow.setImageDrawable(a.glyph("arrow",a.muted,20));
        row.addView(arrow,a.dp(22),a.dp(22));
    }
    private List<JSONObject> events(String job){
        List<JSONObject> result=new ArrayList<>();
        for(JSONObject e:items(a.state,"events"))if(job.equals(e.optString("job")))result.add(e);
        return result;
    }
    private static String readable(String value){
        if(value.isEmpty())return "";
        StringBuilder result=new StringBuilder();
        for(String word:value.split("[._ -]+")){
            if(word.isEmpty())continue;
            if(result.length()>0)result.append(' ');
            result.append(Character.toUpperCase(word.charAt(0))).append(word.substring(1));
        }
        return result.toString();
    }
    private static String eventName(String kind){
        switch(kind){
            case "failed":return "Check failed";
            case "return":return "Returned for review";
            case "complete":return "Completed";
            case "route":return "Handoff";
            default:return readable(kind);
        }
    }
    private String person(JSONObject team,String id){
        if(id.isEmpty())return "";
        if("user".equals(id)||"owner".equals(id))return "You";
        if("system".equals(id))return "System";
        if(team!=null){
            for(JSONObject role:items(team,"roles")){
                if(id.equals(role.optString("id")))return readable(role.optString("name"));
                for(JSONObject member:items(role,"partners")){
                    if(!id.equals(member.optString("id")))continue;
                    String roleName=readable(role.optString("name"));
                    String partner=readable(member.optString("name"));
                    if(partner.equals(roleName)||roleName.isEmpty())return partner;
                    return roleName+" · "+partner;
                }
            }
        }
        JSONObject agent=a.find("agents",id);
        if(agent!=null){
            String role=readable(agent.optString("role")),name=readable(agent.optString("name"));
            return role.isEmpty()||role.equals(name)?name:role+" · "+name;
        }
        int separator=id.indexOf('.');
        if(separator>0)return readable(id.substring(0,separator))+" · "+readable(id.substring(separator+1));
        return readable(id);
    }
    void run(String id){
        JSONObject job=a.find("jobs",id);
        if(job==null){missing();return;}
        if(!cursorRun.equals(id)){cursorRun=id;eventID="";showProcess=false;}
        JSONObject team=snapshots.get(id);
        if(team==null){
            team=a.find("presets",job.optString("preset"));
            a.read(c->c.request("jobs/"+component(id)+"/team",null),snapshot->{
                snapshots.put(id,snapshot);
                if(a.route.equals("run/"+id))a.redraw();
            });
        }
        String status=job.optString("status");
        boolean terminal=status.matches("done|failed|cancelled");
        boolean solo=solo(team);
        String result=job.optString("result");
        boolean answered=solo&&"done".equals(status)&&!result.trim().isEmpty();
        List<JSONObject> stream=events(id);
        String statusLabel=status.equals("done")?"Run complete":"Run "+status;
        a.label(a.column,solo?a.name("profiles",job.optString("model"))+"  ·  "+a.state.optString("host"):
                statusLabel+" · "+job.optInt("progress")+"% · Revision "+job.optInt("revision"));
        a.title(job.optString("title"));
        if(answered)answer(job,result);
        else if(solo&&!terminal)progress(job,stream);
        else a.text(a.column,a.name("profiles",job.optString("model"))+"  ·  "+a.state.optString("host"),14,a.muted);
        LinearLayout controls=a.row(a.column);
        if(a.compactText())controls.setOrientation(LinearLayout.VERTICAL);
        if(status.equals("running")||status.equals("queued"))a.button(controls,"Pause",false,()->control(job,"pause"));
        if(status.equals("paused"))a.button(controls,"Resume",false,()->control(job,"resume"));
        if(status.equals("failed")||status.equals("cancelled"))a.button(controls,"Retry",false,()->control(job,"retry"));
        if(!answered)a.button(controls,"Director",false,()->a.voice.open(job.optString("room"),id,""));
        a.button(controls,"Actions",false,()->runActions(job,terminal));
        if(!answered)a.repeats.draw(a.column,job);
        for(JSONObject d:items(a.state,"decisions")) if(id.equals(d.optString("job"))&&"pending".equals(d.optString("status"))) decision(d,false);
        if(solo){
            if(!answered&&!result.isEmpty()){a.heading(a.column,"Result");a.text(a.column,result,16,a.ink);}
            a.button(a.column,showProcess?"Hide details":"How it happened",false,()->{
                showProcess=!showProcess;if(!showProcess)stop();a.redraw();
            }).setCompoundDrawablesRelative(a.glyph("time",a.relay,17),null,a.glyph("down",a.muted,17),null);
            if(!showProcess)return;
            if(answered)stream=withoutRepeatedAnswer(stream,result);
        }
        LinearLayout detail=a.wide()&&!solo?a.split(.43f):a.column;
        if(team!=null){
            a.gap(detail,9);
            trace(detail,team,stream,true);
        }
        if(!solo&&!job.optString("result").isEmpty()){
            a.heading(a.column,"Result");
            a.text(a.column,job.optString("result"),16,a.ink);
        }
        for(JSONObject file:items(job,"artifacts"))a.button(a.column,"Open "+file.optString("name"),false,()->artifact(file));
        a.heading(a.column,"Ledger");
        String owner=person(team,job.optString("owner"));
        int tokens=job.optInt("spent");
        a.text(a.column,"Owner · "+owner+(tokens>0?"   "+tokens+" tokens":""),14,a.muted);
        for(int i=stream.size()-1;i>=0;i--){
            JSONObject e=stream.get(i);
            String title="#"+e.optLong("seq")+"  "+eventName(e.optString("kind"))+" · "+e.optInt("progress")+"%";
            a.divider(a.column);
            Button entry=a.button(a.column,title,false,()->detail(e,job));
            entry.setGravity(android.view.Gravity.START|android.view.Gravity.CENTER_VERTICAL);
            a.text(a.column,e.optString("text"),14,a.ink).setMaxLines(2);
        }
    }
    static boolean solo(JSONObject team){
        if(team==null||!"solo".equals(team.optString("kind")))return false;
        List<JSONObject> roles=items(team,"roles");
        return roles.size()==1&&items(roles.get(0),"partners").size()==1;
    }

    private void answer(JSONObject job,String text){
        a.gap(a.column,12);
        LinearLayout card=a.frosted(a.column);
        TextView result=a.text(card,text,20,a.ink);
        result.setTag("solo-answer");result.setLineSpacing(a.dp(3),1);result.setTextIsSelectable(true);
        LinearLayout row=a.row(card);
        a.button(row,"Copy",false,()->{
            android.content.ClipboardManager clipboard=a.getSystemService(android.content.ClipboardManager.class);
            if(clipboard==null){a.toast("Select the answer to copy it.");return;}
            clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Agency answer",text));
            a.toast("Answer copied.");
        });
        a.button(row,"Share",false,()->{
            android.content.Intent share=new android.content.Intent(android.content.Intent.ACTION_SEND)
                    .setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT,text);
            try{a.startActivity(android.content.Intent.createChooser(share,"Share answer"));}
            catch(android.content.ActivityNotFoundException unavailable){a.toast("No sharing app is available.");}
        });
        a.button(card,"Ask a follow-up",true,()->a.voice.open(job.optString("room"),job.optString("id"),""));
        a.gap(a.column,10);
        a.repeats.draw(a.column,job);
    }

    private void progress(JSONObject job,List<JSONObject> stream){
        int percent=Math.min(100,Math.max(0,job.optInt("progress")));
        String state=job.optString("status");
        String status="running".equals(state)?"Working":readable(state);
        a.gap(a.column,10);
        LinearLayout card=a.frosted(a.column);
        TextView label=a.text(card,status+" · "+percent+"%",17,a.ink);
        label.setAccessibilityLiveRegion(android.view.View.ACCESSIBILITY_LIVE_REGION_POLITE);
        android.widget.ProgressBar bar=new android.widget.ProgressBar(a.palette,null,android.R.attr.progressBarStyleHorizontal);
        bar.setTag("solo-progress");bar.setProgressTintList(android.content.res.ColorStateList.valueOf(a.relay));
        bar.setIndeterminate(percent==0&&"running".equals(state));bar.setProgress(percent);
        card.addView(bar,-1,a.dp(18));
        if(!stream.isEmpty()){
            JSONObject latest=stream.get(stream.size()-1);
            String note=latest.optString("text");
            if(!note.isEmpty()&&!note.equals(job.optString("brief")))a.text(card,note,15,a.muted).setMaxLines(3);
        }
    }

    private static List<JSONObject> withoutRepeatedAnswer(List<JSONObject> source,String result){
        List<JSONObject> rows=new ArrayList<>();
        for(JSONObject event:source){
            String text=event.optString("text");
            if(("complete".equals(event.optString("kind"))||"artifact".equals(event.optString("kind")))&&
                    (!text.isEmpty()&&(result.equals(text)||result.startsWith(text.replaceAll("…$",""))))){
                try{event=new JSONObject(event.toString()).put("text","Answer shown above.");}
                catch(org.json.JSONException ignored){}
            }
            rows.add(event);
        }
        return rows;
    }

    private Button stageAction(LinearLayout controls,String name,boolean selected,Runnable press){
        Button b=a.button(controls,name,false,press);
        b.setTextSize(14);b.setTextColor(selected?0xff0c1e22:0xffe5edee);
        b.setPadding(a.dp(6),a.dp(6),a.dp(6),a.dp(6));
        b.setBackground(a.pressed(selected?0xffb9e9e6:0,23,0x5084dce7));
        if(selected)b.setSelected(true);
        return b;
    }
    private void trace(LinearLayout parent,JSONObject team,List<JSONObject> stream,boolean recorded){
        int initial=stream.size()-1;
        for(int i=0;i<stream.size();i++) if(stream.get(i).optString("id").equals(eventID))initial=i;
        boolean linear="pair".equals(team.optString("kind"))||"desk".equals(team.optString("kind"))||"solo".equals(team.optString("kind"));
        int rows=items(team,"roles").size();
        int partners=1;
        for(JSONObject role:items(team,"roles"))partners=Math.max(partners,items(role,"partners").size());
        LinearLayout stage=a.vertical();
        stage.setBackground(a.surface(TeamTrace.STAGE,22));
        stage.setPadding(a.dp(10),a.dp(12),a.dp(10),a.dp(9));
        parent.addView(stage,-1,-2);
        if(recorded){
            LinearLayout modes=a.row(stage);
            modes.setBackground(a.surface(0xff20242d,26));
            modes.setPadding(a.dp(3),a.dp(3),a.dp(3),a.dp(3));
            Button map=stageAction(modes,"Team",!time,()->{
                if(time){time=false;a.feedback.emit(StudioFeedback.Cue.SWITCH,modes);a.redraw();}
            });
            Button track=stageAction(modes,"Time",time,()->{
                if(!time){time=true;a.feedback.emit(StudioFeedback.Cue.SWITCH,modes);a.redraw();}
            });
            map.setCompoundDrawablesRelative(a.glyph("teams",map.getCurrentTextColor(),20),null,null,null);
            track.setCompoundDrawablesRelative(a.glyph("time",track.getCurrentTextColor(),20),null,null,null);
        }
        SeekBar slider=new SeekBar(a.palette);
        slider.setSoundEffectsEnabled(false);
        slider.setMax(Math.max(0,stream.size()-1));
        slider.setThumbTintList(android.content.res.ColorStateList.valueOf(0xffffc58f));
        slider.setProgressTintList(android.content.res.ColorStateList.valueOf(0xffffc58f));
        slider.setProgressBackgroundTintList(android.content.res.ColorStateList.valueOf(0xff495057));
        boolean chart=recorded&&time;
        String scope=recorded?"run/"+cursorRun:"team/"+team.optString("id");
        TeamTrace graph=new TeamTrace(a,team,stream,chart,initial,new TeamTrace.Listener(){
            public void role(JSONObject role){showRole(role,stream);}
            public void event(int index){stop();slider.setProgress(index);}
            public void highlighted(String roleID){selectedRoles.put(scope,roleID);}
        });
        graph.selectRole(selectedRoles.get(scope));
        int graphHeight=chart?Math.max(142,Math.max(40,14+5*partners)*rows+16):linear?156:rows>=9?(a.compactText()?540:514):324;
        stage.addView(graph,-1,a.dp(graphHeight));
        LinearLayout zoom=a.row(stage);
        stageAction(zoom,"−",false,()->graph.zoom(-.5f)).setContentDescription("Zoom out");
        stageAction(zoom,"Fit",false,()->graph.zoom(0));
        stageAction(zoom,"+",false,()->graph.zoom(.5f)).setContentDescription("Zoom in");
        if(!stream.isEmpty()){
            TextView event=a.text(stage,"",14,0xfff7f3eb);
            event.setPadding(a.dp(9),a.dp(7),a.dp(9),a.dp(5));
            event.setMaxLines(a.compactText()?10:6);event.setEllipsize(android.text.TextUtils.TruncateAt.END);
            event.setAccessibilityLiveRegion(android.view.View.ACCESSIBILITY_LIVE_REGION_POLITE);
            slider.setContentDescription("Select event");
            stage.addView(slider,-1,a.dp(48));
            LinearLayout playback=a.row(stage);
            if(a.compactText())playback.setOrientation(LinearLayout.VERTICAL);
            Button play=stageAction(playback,"Replay",false,()->{});
            stageAction(playback,"Latest",false,()->{stop();play.setText("Replay");slider.setProgress(stream.size()-1);eventID="";});
            stageAction(playback,"Inspect",false,()->detail(stream.get(slider.getProgress()),a.find("jobs",cursorRun)));
            Runnable update=()->{
                int i=slider.getProgress();JSONObject e=stream.get(i);
                graph.setFocus(i);
                String sender=person(team,e.optString("actor"));
                String recipient=person(team,e.optString("target"));
                String route=sender+(recipient.isEmpty()?"":" → "+recipient);
                String when="Event "+(i+1)+" of "+stream.size()+" · "+eventName(e.optString("kind"))+" · "+e.optInt("progress")+"% at this step";
                event.setText(when+"\n"+route+"\n"+e.optString("text"));
                if(android.os.Build.VERSION.SDK_INT>=30)slider.setStateDescription("Event "+(i+1)+" of "+stream.size()+", "+e.optString("kind"));
            };
            slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
                public void onStartTrackingTouch(SeekBar s){stop();play.setText("Replay");}
                public void onStopTrackingTouch(SeekBar s){}
                public void onProgressChanged(SeekBar s,int i,boolean from){
                    if(!playing)play.setText("Replay");
                    if(from)a.feedback.emit(StudioFeedback.Cue.STEP,s);
                    eventID=stream.get(i).optString("id");update.run();
                }
            });
            slider.setProgress(Math.max(0,initial));update.run();
            if(initial==stream.size()-1)eventID="";
            play.setOnClickListener(v->{
                if(playing){stop();play.setText("Replay");return;}
                if(slider.getProgress()==slider.getMax())slider.setProgress(0);
                playing=true;
                play.setText("Pause replay");
                step=new Runnable(){public void run(){
                    if(!playing)return;
                    if(slider.getProgress()==slider.getMax()){stop();play.setText("Replay");return;}
                    slider.setProgress(slider.getProgress()+1);a.ui.postDelayed(this,850);
                }};
                a.ui.postDelayed(step,850);
            });
        }
        if(chart)a.text(parent,"Drag through the recorded events. Bright strokes send, lines connect people and crosses mark setbacks.",13,a.muted).setTextIsSelectable(false);
        a.button(parent,"People and permissions",false,()->a.choose("People",items(team,"roles"),role->{
            graph.selectRole(role.optString("id"));showRole(role,stream);
        }));
    }
    private void showRole(JSONObject role,List<JSONObject> events){
        LinearLayout body=a.vertical();
        for(JSONObject x:items(role,"partners")){
            a.heading(body,x.optString("name"));
            a.text(body,x.optString("mission"),15,a.ink);
            a.text(body,"Tools · "+joined(x.optJSONArray("tools"))+"\nMemory · "+x.optString("memory")+
                "\nData · "+joined(x.optJSONArray("data"))+"\nSkills · "+joined(x.optJSONArray("skills"))+
                "\nMCP · "+joined(x.optJSONArray("mcp"))+"\nPlugins · "+joined(x.optJSONArray("plugins"))+
                "\nModel · "+x.optString("model")+"\nVoice · "+x.optString("voice")+"\nEffort · "+x.optString("effort"),14,a.muted);
            String id=x.optString("id");double cost=0;int tokens=0;JSONObject latest=null;
            for(JSONObject e:events)if(id.equals(e.optString("actor"))){cost+=e.optDouble("cost",0);tokens+=e.optInt("tokens");latest=e;}
            if(latest!=null) {
                String next=person(null,latest.optString("target"));
                a.text(body,latest.optString("text")+(next.isEmpty()?"":"\nNext · "+next),14,a.ink);
                if(tokens>0||cost>0)a.text(body,tokens+" tokens"+(cost>0?" · "+cost+" estimated cost":""),13,a.muted);
            }
            JSONObject live=a.find("agents",id);
            if(live!=null&&a.owner())a.button(body,"Edit future assignments",false,()->editAgent(live));
        }
        a.dialog(role.optString("name"),body);
    }
    private void editAgent(JSONObject member){
        LinearLayout body=a.vertical();
        EditText mission=a.edit(body,"Mission",member.optString("mission"),true);
        EditText prompt=a.edit(body,"System instructions",member.optString("prompt"),true);
        String[] model={member.optString("model")}, scope={member.optString("memory")},effort={member.optString("effort")};
        Button profile=a.button(body,"Model · "+model[0],false,()->{});
        Button level=a.button(body,"Effort · "+effort[0],false,()->{});
        profile.setOnClickListener(v->{
            List<JSONObject> choices=a.models();choices.add(0,json("id","","name","Inherit"));
            a.choose("Model",choices,selected->{model[0]=selected.optString("id");profile.setText(selected.optString("name"));effort[0]="inherit";level.setText("Effort · inherit");});
        });
        Button remember=a.button(body,"Memory · "+scope[0],false,()->{});
        remember.setOnClickListener(v->a.options("Memory",new String[]{"none","job","room","project","office"},s->{scope[0]=s;remember.setText("Memory · "+s);}));
        level.setOnClickListener(v->{
            JSONObject p=a.find("profiles",model[0]);
            if(p==null){a.toast("Choose a specific model to override inherited reasoning.");return;}
            Settings.reasoning(a,p.optString("id"),p.optString("provider"),p.optString("baseURL"),p.optString("model"),"",true,
                s->{effort[0]=s;level.setText("Effort · "+s);});
        });
        a.text(body,"Removed tools cannot be added back here. Changes apply to future assignments.",14,a.muted);
        List<android.widget.CheckBox> tools=new ArrayList<>();
        JSONArray permissions=member.optJSONArray("tools");
        for(int i=0;permissions!=null&&i<permissions.length();i++)tools.add(a.toggle(body,permissions.optString(i),true));
        AlertDialog dialog=a.dialog("Edit "+member.optString("name"),body);
        a.button(body,"Save settings",true,()->{
            JSONArray allowed=new JSONArray();
            for(android.widget.CheckBox tool:tools)if(tool.isChecked())allowed.put(tool.getText().toString());
            JSONObject fields=json("id",member.optString("id"),"model",model[0],"voice",member.optString("voice"),"memory",scope[0],
                    "effort",effort[0],"mission",a.value(mission),"prompt",a.value(prompt),"tools",allowed);
            a.confirm("Update this identity?","Every future assignment using this teammate will see the new settings.","Apply",
                    ()->a.action(json("action","agent","agent",fields),r->dialog.dismiss()));
        });
    }
    private void control(JSONObject job,String key){
        a.action(json("action",key,"job",job.optString("id"),"version",job.optInt("revision")),null);
    }
    private void runActions(JSONObject job,boolean terminal){
        LinearLayout menu=a.vertical();String id=job.optString("id");
        AlertDialog window=a.dialog("Run actions",menu);
        a.text(menu,job.optString("brief"),15,a.ink);
        a.button(menu,"Open room",false,()->{window.dismiss();a.open("room/"+job.optString("room"));});
        if(!terminal){
            a.button(menu,"Switch model",false,()->a.choose("Switch model",a.models(),model->{
                String profile=model.optString("id");
                a.providerConsent(profile,()->a.action(json("action","switch","job",id,"version",job.optInt("revision"),"model",profile),r->window.dismiss()));
            }));
            a.button(menu,"Revise brief",false,()->revise(job,false));
            if(a.owner()&&!"waiting".equals(job.optString("status")))a.button(menu,"Challenge the goal",false,()->revise(job,true));
            a.button(menu,"Cancel assignment",false,()->a.confirm("Cancel assignment?","The ledger is retained.","Cancel assignment",()->{window.dismiss();control(job,"cancel");}));
        }
        if(a.owner())a.button(menu,"Use this team",false,()->{
            LinearLayout body=a.vertical();EditText name=a.edit(body,"Name the new preset",a.name("presets",job.optString("preset"))+" copy",false);
            a.text(body,"Your new team starts with a blank brief, fresh roles and no personal history.",14,a.muted);
            AlertDialog dlg=a.dialog("Save team",body);
            a.button(body,"Save and use",true,()->a.action(json("action","saveTeam","job",id,"name",a.value(name)),reply->{
                dlg.dismiss();a.team=reply.optString("id");a.brief="";a.show("office");
            }));
        });
        a.button(menu,"Branch from selected event",false,()->branch(job,eventID));
        List<JSONObject> others=new ArrayList<>(a.recent);others.remove(job);
        if(!others.isEmpty())a.button(menu,"Compare runs",false,()->a.choose("Compare with",others,other->compare(job,other)));
    }
    private void revise(JSONObject job,boolean challenge){
        LinearLayout body=a.vertical();String initial=job.optString("brief");
        EditText text=a.edit(body,"Revised goal",initial,true);
        EditText evidence=challenge?a.edit(body,"Contrary evidence","",true):null;
        AlertDialog window=a.dialog(challenge?"Challenge the goal":"Revise brief",body);
        a.button(body,challenge?"Request decision":"Revise",true,()->{
            if(a.value(text).isEmpty()||initial.equals(a.value(text))){text.setError("Describe the change.");return;}
            a.providerConsent(job.optString("model"),()->a.action(json("action",challenge?"challenge":"revise","job",job.optString("id"),
                    "version",job.optInt("revision"),"text",evidence==null?null:a.value(evidence),"brief",a.value(text)),reply->window.dismiss()));
        });
    }
    private void branch(JSONObject job,String cause){
        LinearLayout body=a.vertical();
        EditText text=a.edit(body,"Branch brief",job.optString("brief"),true);
        String[] team={job.optString("preset")},model={job.optString("model")};
        Button shape=a.button(body,a.name("presets",team[0]),false,()->{});
        shape.setOnClickListener(v->a.choose("Branch team",items(a.state,"presets"),x->{team[0]=x.optString("id");shape.setText(x.optString("name"));}));
        Button profile=a.button(body,a.name("profiles",model[0]),false,()->{});
        profile.setOnClickListener(v->a.choose("Branch model",a.models(),x->{model[0]=x.optString("id");profile.setText(x.optString("name"));}));
        AlertDialog window=a.dialog("Branch assignment",body);
        a.button(body,"Start branch",true,()->a.providerConsent(model[0],()->a.action(json("action","branch","job",job.optString("id"),
                "version",job.optInt("revision"),"model",model[0],"preset",team[0],"cause",cause,"brief",a.value(text)),reply->{
            window.dismiss();a.open("run/"+reply.optString("id"));
        })));
    }
    private void compare(JSONObject first,JSONObject second){
        LinearLayout body=a.vertical();
        for(JSONObject job:new JSONObject[]{first,second}){
            String id=job.optString("id");
            a.heading(body,job.optString("title"));a.text(body,job.optString("model")+" · "+job.optInt("spent")+" tokens · "+job.optInt("progress")+"%",14,a.muted);
            JSONObject team=snapshots.getOrDefault(id,a.find("presets",job.optString("preset")));
            List<JSONObject> events=events(id);
            if(team!=null)body.addView(new TeamTrace(a,team,events,true,events.size()-1,new TeamTrace.Listener(){
                public void event(int i){if(i>=0&&i<events.size())detail(events.get(i),job);}
                public void role(JSONObject role){showRole(role,events);}
            }),-1,a.dp(Math.max(110,32*items(team,"roles").size()+35)));
            a.text(body,job.optString("result"),15,a.ink);
        }
        a.dialog("Compare runs",body);
    }
    private void detail(JSONObject event,JSONObject job){
        LinearLayout body=a.vertical();a.label(body,eventName(event.optString("kind"))+" · "+event.optInt("progress")+"% at this step");
        a.text(body,event.optString("at"),13,a.muted);a.text(body,event.optString("text"),16,a.ink);
        for(String key:new String[]{"actor","target","model","tokens","cost","latencyMs","revision","origin"}) if(event.has(key)&&!event.optString(key).isEmpty()){
            String value=event.optString(key);
            if(key.equals("actor")||key.equals("target"))value=person(job==null?null:snapshots.get(job.optString("id")),value);
            a.text(body,readable(key)+" · "+value,14,a.muted);
        }
        JSONObject cause=a.find("events",event.optString("cause"));
        if(cause!=null)a.button(body,"Follow evidence",false,()->detail(cause,job));
        if(job!=null){
            JSONObject file=OfficeClient.item(job,"artifacts",event.optString("artifact"));
            if(file!=null)a.button(body,"Open file",false,()->artifact(file));
            a.button(body,"Branch here",false,()->branch(job,event.optString("id")));
        }
        a.dialog("Event "+event.optLong("seq"),body);
    }
    private void artifact(JSONObject file){
        a.read(c->c.artifact(file),bytes->{
            LinearLayout body=a.vertical();a.text(body,"Verified · "+bytes.length+" bytes",14,a.ok);
            TextView checksum=a.text(body,file.optString("sha256"),11,a.muted);
            checksum.setTypeface(Typeface.MONOSPACE);
            if(file.optString("type").matches("(text/.*|.*(json|xml|javascript|markdown).*)")){
                a.text(body,new String(bytes,0,Math.min(65536,bytes.length),StandardCharsets.UTF_8),15,a.ink);
                if(bytes.length>65536)a.text(body,"Showing the first 64 KiB.",13,a.muted);
            }
            a.button(body,"Save file",true,()->a.save(file.optString("name"),file.optString("type"),bytes));
            a.dialog(file.optString("name"),body);
        });
    }
    void review(){
        a.title("Review");
        int open=0;
        for(JSONObject item:items(a.state,"decisions"))if(item.optString("status").equals("pending")){decision(item,true);open++;}
        if(open==0)a.text(a.column,"All caught up. New decisions appear here.",16,a.muted);
        for(JSONObject item:items(a.state,"decisions"))if(!"pending".equals(item.optString("status"))){
            a.button(a.column,item.optString("status")+" · "+item.optString("title"),false,()->a.open("run/"+item.optString("job")));
        }
    }
    private void decision(JSONObject d,boolean link){
        LinearLayout body=a.panel(a.column);a.label(body,"NEEDS YOU");a.heading(body,d.optString("title"));
        a.text(body,d.optString("detail"),15,a.ink);
        if(!d.optString("before").isEmpty())a.text(body,"Before · "+d.optString("before"),15,a.problem);
        if(!d.optString("after").isEmpty())a.text(body,"Proposed · "+d.optString("after"),15,a.ok);
        if(link)a.button(body,"Inspect assignment",false,()->a.open("run/"+d.optString("job")));
        JSONObject reason=a.find("events",d.optString("cause"));
        if(reason!=null)a.button(body,"Evidence",false,()->detail(reason,a.find("jobs",d.optString("job"))));
        if(!a.owner()){a.text(body,"An office owner must decide.",14,a.muted);return;}
        String noteID=d.optString("id");
        EditText note=a.edit(body,"Optional note",notes.getOrDefault(noteID,""),false);
        note.setTag("review-note/"+noteID);
        a.observe(note,text->notes.put(noteID,text));
        LinearLayout row=a.row(body);
        for(boolean approve:new boolean[]{false,true}){
            String verb=approve?"Approve":"Decline";
            a.button(row,verb,approve,()->a.confirm(verb+" this change?",d.optString("title"),verb,()->{
                note.clearFocus();
                a.action(json("action","decide","id",d.optString("id"),"approve",approve,"text",a.value(note)),reply->notes.remove(noteID));
            }));
        }
    }
    void teams(){
        if(a.wide()){
            List<JSONObject> teams=items(a.state,"presets");
            String selected=a.find("presets",a.team)!=null?a.team:teams.isEmpty()?"":teams.get(0).optString("id");
            team(selected);
        }else teamList("");
    }
    private void teamList(String selected){
        a.title("Teams");
        if(a.owner()){
            LinearLayout actions=a.row(a.column);
            if(a.compactText())actions.setOrientation(LinearLayout.VERTICAL);
            a.button(actions,"New team",false,this::makeTeam);
            a.button(actions,"Import JSON",false,()->manualTeam(null));
        }
        for(JSONObject team:items(a.state,"presets")){
            String id=team.optString("id"),name=team.optString("name");
            LinearLayout box=a.panel(a.column);
            Button inspect=a.button(box,name,false,()->a.open("team/"+id));
            inspect.setGravity(android.view.Gravity.START|android.view.Gravity.CENTER_VERTICAL);
            inspect.setTextSize(17);inspect.setTextColor(a.ink);
            inspect.setCompoundDrawablesRelative(a.glyph(id,a.relay,23),null,a.glyph("arrow",a.relay,17),null);
            inspect.setSelected(selected.equals(id));
            if(selected.equals(id))inspect.setBackground(a.pressed(a.tint,14,0x4454a9a5));
            if(!a.wide()){
                a.text(box,team.optString("summary"),15,a.ink);
                a.text(box,"Access · "+joined(team.optJSONArray("access")),13,a.muted);
                LinearLayout row=a.row(box);
                a.button(row,"Inspect",false,()->a.open("team/"+id));
                a.button(row,"Use team",true,()->use(id));
            }
        }
    }
    private void use(String id){
        if(!id.equals(a.team))a.feedback.emit(StudioFeedback.Cue.SELECT,a.frame);
        a.team=id;a.show("office");
    }
    void team(String id){
        if(a.wide()){
            LinearLayout right=a.split(.37f);
            teamList(id);a.column=right;
        }
        JSONObject team=a.find("presets",id);
        if(team==null){missing();return;}
        a.title(team.optString("name"));
        a.text(a.column,team.optString("summary"),16,a.ink);
        a.label(a.column,"Version "+team.optInt("version")+" · "+items(team,"roles").size()+" roles");
        a.text(a.column,"Access · "+joined(team.optJSONArray("access")),13,a.muted);
        a.button(a.column,"Use this team",true,()->use(id));
        a.gap(a.column,14);
        trace(a.column,team,Collections.emptyList(),false);
        if(a.owner()){
            a.button(a.column,"Duplicate",false,()->a.read(c->c.request("teams/"+component(id),null),safe->manualTeam(safe)));
            if(team.optBoolean("custom"))a.button(a.column,"Edit draft definition",false,()->manualTeam(team));
            a.button(a.column,"Export sanitized preset",false,()->a.read(c->c.request("teams/"+component(id),null),safe->
                    a.save("office-team.json","application/json",safe.toString().getBytes(StandardCharsets.UTF_8))));
        }
    }
    private void makeTeam(){
        LinearLayout body=a.vertical();EditText name=a.edit(body,"Name","",false);
        EditText brief=a.edit(body,"Describe the roles and responsibilities","",true);
        AlertDialog dialog=a.dialog("New team",body);
        a.button(body,"Create",true,()->a.action(json("action","createTeam","text",a.value(brief),"name",a.value(name)),r->{
            dialog.dismiss();a.open("team/"+r.optString("id"));
        }));
    }
    // Only visible structure and mission descriptions survive import.
    private static JSONObject portable(JSONObject raw)throws Exception{
        JSONArray roles=new JSONArray();int index=0;
        for(JSONObject r:items(raw,"roles")){
            JSONArray people=new JSONArray();index++;
            for(JSONObject member:items(r,"partners")){
                people.put(json("id","r"+index+".p"+people.length(),"name",member.getString("name"),"mission",member.getString("mission")));
            }
            roles.put(json("id","r"+index,"name",r.getString("name"),"partners",people,"x",r.getDouble("x"),"y",r.getDouble("y")));
        }
        return json("id","","version",1,"custom",true,"name",raw.optString("name"),"kind","custom",
                "summary",raw.optString("summary"),"roles",roles,"edges",raw.optJSONArray("edges"));
    }
    private void manualTeam(JSONObject initial){
        LinearLayout body=a.vertical();JSONObject existing=initial==null?null:a.find("presets",initial.optString("id"));
        boolean revise=existing!=null&&existing.optBoolean("custom");
        String raw="";
        try{if(initial!=null)raw=portable(initial).toString(2);}catch(Exception e){a.toast("Unable to read team");return;}
        a.text(body,"Review the team name, missions and routes. Tool permissions, prompts and room history are excluded.",14,a.muted);
        EditText draft=a.edit(body,"Team JSON",raw,true);
        draft.setTypeface(Typeface.MONOSPACE);draft.setTextSize(13);
        AlertDialog window=a.dialog(revise?"Edit team":"Import team",body);
        a.button(body,revise?"Save version":"Create team",true,()->{
            try{
                JSONObject clean=portable(new JSONObject(a.value(draft)));
                if(revise){clean.put("version",existing.optInt("version"));clean.put("id",existing.optString("id"));}
                a.action(json("action","preset","definition",clean),reply->{window.dismiss();a.open("team/"+reply.optString("id"));});
            }catch(Exception e){draft.setError("Use a valid Agency team definition.");}
        });
    }
    void rooms(){
        List<JSONObject> all=items(a.state,"rooms");
        if(a.wide()&&!all.isEmpty()){
            String first=all.get(0).optString("id");
            room(a.find("rooms",a.allowedRoom)!=null?a.allowedRoom:first);
        }else roomList("");
    }
    private void roomList(String selected){
        a.title("Rooms");
        if(a.owner())a.button(a.column,"New room",true,()->{
            LinearLayout body=a.vertical();EditText name=a.edit(body,"Room name","",false);
            String[] type={"private"};Button kind=a.button(body,"Private",false,()->{});
            kind.setOnClickListener(v->a.options("Room type",new String[]{"private","shared","project","office"},choice->{type[0]=choice;kind.setText(choice);}));
            a.text(body,"No other device receives access until an owner pairs it for this room.",14,a.muted);
            AlertDialog dialog=a.dialog("Open room",body);
            a.button(body,"Create",true,()->a.action(json("action","room","kind",type[0],"name",a.value(name),"preset",a.team),
                    reply->{dialog.dismiss();a.open("room/"+reply.optString("id"));}));
        });
        for(JSONObject room:items(a.state,"rooms")){
            LinearLayout entry=a.panel(a.column);
            a.label(entry,room.optString("kind")+" · "+a.name("presets",room.optString("preset")));
            String id=room.optString("id");
            Button open=a.button(entry,room.optString("name"),false,()->a.open("room/"+id));
            open.setGravity(android.view.Gravity.START|android.view.Gravity.CENTER_VERTICAL);
            open.setTextSize(17);open.setTextColor(a.ink);
            open.setCompoundDrawablesRelative(a.glyph("rooms",a.relay,21),null,a.glyph("arrow",a.relay,17),null);
            open.setSelected(selected.equals(id));
            if(selected.equals(id))open.setBackground(a.pressed(a.tint,14,0x4454a9a5));
        }
    }
    void room(String id){
        if(a.wide()){
            LinearLayout right=a.split(.35f);
            roomList(id);a.column=right;
        }
        JSONObject room=a.find("rooms",id);
        if(room==null){missing();return;}
        if(!id.equals(draftRoom)){draftRoom=id;roomDraft="";}
        a.title(room.optString("name"));
        Set<String> present=new HashSet<>();
        JSONArray people=room.optJSONArray("members");
        for(int i=0;people!=null&&i<people.length();i++)present.add(people.optString(i));
        List<String> labels=new ArrayList<>();
        for(int i=0;people!=null&&i<people.length();i++)labels.add(person(null,people.optString(i)));
        a.text(a.column,"Members · "+String.join(", ",labels),14,a.muted);
        List<JSONObject> inside=new ArrayList<>(),outside=new ArrayList<>();
        for(JSONObject member:a.members())(present.contains(member.optString("id"))?inside:outside).add(member);
        LinearLayout tools=a.row(a.column);
        if(a.compactText())tools.setOrientation(LinearLayout.VERTICAL);
        if(a.owner()){
            a.button(tools,"Invite",false,()->a.choose("Invite to this room",outside,person->
                    a.action(json("action","invite","room",id,"actor",person.optString("id")),null)));
            a.button(tools,"Remove",false,()->a.choose("Remove from room",inside,person->
                    a.action(json("action","leave","room",id,"actor",person.optString("id")),null)));
        }
        a.button(tools,"Director",false,()->a.voice.open(id,"",roomDraft));
        LinearLayout editor=a.panel(a.column);
        EditText words=a.edit(editor,"New message or brief",roomDraft,true);
        words.setTag("room-draft/"+id);
        a.observe(words,s->roomDraft=s);
        LinearLayout controls=a.row(editor);
        if(a.compactText())controls.setOrientation(LinearLayout.VERTICAL);
        a.button(controls,"Send",true,()->post(id,words,null));
        a.button(controls,"Delegate",false,()->a.choose("Choose a specialist",inside,person->post(id,words,person.optString("id"))));
        a.button(controls,"Handoff",false,()->{
            List<JSONObject> others=items(a.state,"rooms");others.remove(room);
            a.choose("Share with another room",others,other->a.confirm("Only this text will cross rooms",a.value(words),"Share with "+other.optString("name"),
                ()->{words.clearFocus();a.action(json("action","handoff","room",id,"target",other.optString("id"),"text",a.value(words)),r->roomDraft="");}));
        });
        a.button(editor,"Assign to team",false,()->a.choose("Choose team",items(a.state,"presets"),team->{
            words.clearFocus();
            a.providerConsent(a.model,()->a.action(json("action","run","room",id,"preset",team.optString("id"),"brief",a.value(words),"model",a.model),
                    r->{roomDraft="";a.open("run/"+r.optString("id"));}));
        }));
        for(JSONObject job:a.recent)if(id.equals(job.optString("room")))jobRow(a.column,job);
        List<JSONObject> events=items(a.state,"events");
        Collections.reverse(events);
        for(JSONObject e:events) if(id.equals(e.optString("room"))&&e.optString("kind").matches("message|handoff|received|invite|leave|inbound|voice.*")){
            LinearLayout bubble=a.panel(a.column);
            a.label(bubble,person(null,e.optString("actor"))+" · "+eventName(e.optString("kind")));
            a.text(bubble,e.optString("text"),16,a.ink);
            a.button(bubble,"Quote in draft",false,()->words.setText(e.optString("text")));
        }
    }
    private void post(String room,EditText text,String recipient){
        String words=a.value(text);if(words.isEmpty()){text.setError("Enter a message");return;}
        text.clearFocus();
        Runnable send=()->a.action(json("action","message","room",room,"target",recipient,"text",words),reply->{
            if(a.value(text).equals(words))roomDraft="";
            if(recipient!=null)a.open("run/"+reply.optString("id"));
        });
        if(recipient==null)send.run();else a.providerConsent(a.model,send);
    }
    private void missing(){a.text(a.column,"This item isn’t available to the current device.",16,a.muted);}
}
