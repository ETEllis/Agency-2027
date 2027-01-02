package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.item;
import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.content.res.ColorStateList;
import android.app.AlertDialog;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

import org.json.JSONObject;

import java.util.List;
import java.util.UUID;

/** A single local choice. The office downloads, verifies and owns the model. */
final class SetupStart {
    private final MainActivity a;
    private final FirstRun setup;
    private final Runnable poll=()->request(false);
    private JSONObject starter;
    private String picked="",targetModel="";
    private boolean opening;
    private boolean refreshing;
    private TextView progressText;
    private ProgressBar progress;

    SetupStart(MainActivity a,FirstRun setup){this.a=a;this.setup=setup;}

    void pause(){a.ui.removeCallbacks(poll);refreshing=false;progressText=null;progress=null;}

    void reset(){
        pause();
        starter=null;
        opening=false;picked="";targetModel="";
    }

    void update(JSONObject result){
        pause();
        starter=result;
        if(!setup.atStart())return;
        if("installing".equals(state()))a.ui.postDelayed(poll,1200);
        else if("ready".equals(state())&&opening){
            if(!targetModel.isEmpty()&&!targetModel.equals(starter.optString("id"))){
                opening=false;setup.message("The model changed. Choose which one to use.");return;
            }
            useStarter();
        }
        else opening=false;
    }

    private String state(){return starter==null?"":starter.optString("state");}

    private void request(boolean install){
        if(!setup.atStart()||refreshing)return;
        a.ui.removeCallbacks(poll);
        JSONObject request=null;
        if(install){
            opening=true;
            targetModel=picked.isEmpty()?starter.optString("id"):picked;
            request=targetModel.isEmpty()?json():json("id",targetModel);
            picked="";
        }
        JSONObject payload=request;
        refreshing=true;
        setup.send(install?"Starting the download…":"","Couldn’t check the download. Check your connection and try again.",
                c->setup.api.call(c,"setup/starter",payload),
                result->{
                    refreshing=false;
                    if("installing".equals(state())&&"installing".equals(result.optString("state"))&&progressText!=null){
                        starter=result;
                        showProgress();
                        if(setup.atStart())a.ui.postDelayed(poll,1200);
                        return;
                    }
                    update(result);
                    if(setup.atStart())setup.redraw(true);
                });
    }

    private void install(){
        refreshing=false;
        String id=picked.isEmpty()?starter.optString("id"):picked;
        JSONObject active=a.find("profiles","starter");
        boolean replacing=active!=null&&active.optBoolean("ready")&&!id.equals(active.optString("model"));
        if(replacing&&items(a.state,"jobs").stream().anyMatch(j->j.optString("status").matches("queued|running"))){
            a.confirm("Switch the on-device model?","Any active work using the previous download will pause. Review it before resuming.",
                    "Switch model",()->{if(setup.atStart()&&id.equals(picked.isEmpty()?starter.optString("id"):picked))request(true);});
        }else request(true);
    }

    private void pauseDownload(){
        if(!setup.atStart())return;
        pause();opening=false;
        setup.send("Pausing download…","Couldn’t pause the download. Check its status.",
                c->setup.api.call(c,"setup/starter",json("action","cancel")),
                result->{update(result);setup.redraw(true);});
    }

    private void showProgress(){
        long total=starter.optLong("bytes"),got=Math.max(0,starter.optLong("received"));
        progress.setIndeterminate(total<=0);
        int percent=total>0?(int)Math.min(100,100d*got/total):0;
        progress.setProgress(percent);
        String text=total>0?percent+"%  ·  "+(got==0?"0 MB":SetupChoices.size(got))+" of "+SetupChoices.size(total):"Downloading…";
        if(total>0&&got>=total)text="Checking the download…";
        progressText.setText(text);
        progress.setContentDescription(text);
    }

    private void useStarter(){
        opening=false;
        String id=starter.optString("profileID","starter");
        if(id.isEmpty()){setup.message("Scan again to check the installed model.");return;}
        select(id,null,null);
    }

    private void chooseModel(LinearLayout panel,List<JSONObject> connections){
        List<JSONObject> choices=items(starter,"choices");
        if(choices.isEmpty()||"installing".equals(state()))return;
        if(choices.size()==1&&SetupChoices.readyLocal(a.state,connections,starter)==null)return;
        setup.button(panel,"Choose another local model",false,()->{
            LinearLayout options=a.vertical();
            AlertDialog dialog=a.dialog("Local models",options);
            for(JSONObject row:choices){
                String id=row.optString("id");
                if(id.isEmpty())continue;
                String name=row.optString("name",id);
                String state=row.optString("state");
                boolean installed="installed".equals(state)||"ready".equals(state);
                String size=SetupChoices.size(row.optLong("bytes"));
                String label=installed?"Installed":"unavailable".equals(state)?"Unavailable":size;
                if(id.equals(starter.optString("id"))&&!installed)label+=" · Suggested";
                a.button(options,label.isEmpty()?name:name+" · "+label,false,()->{
                    dialog.dismiss();picked=id;setup.redraw(false);
                }).setEnabled(installed||"available".equals(state));
                if(!row.optString("detail").isEmpty())setup.hint(options,row.optString("detail"));
            }
        });
    }

    boolean draw(LinearLayout panel,List<JSONObject> connections,String voice,boolean failed){
        boolean shown=drawRecommendation(panel,connections,voice,failed);
        if(setup.needsVoice()&&!"installing".equals(state())&&!SetupChoices.omni(a)){
            JSONObject omni=item(starter,"choices","lfm-omni");
            if(a.deviceOffice&&omni!=null&&!"unavailable".equals(omni.optString("state"))){
                boolean installed="installed".equals(omni.optString("state"))||"ready".equals(omni.optString("state"));
                setup.hint(panel,"No offline Android voice found. Liquid Omni can listen and speak in English on this device.");
                String label=installed?"Use Liquid Omni for voice":"Download Liquid for voice · "+SetupChoices.size(omni.optLong("bytes"));
                if(!"lfm-omni".equals(picked))setup.button(panel,label,false,()->{picked="lfm-omni";install();});
            }else setup.hint(panel,"No offline Android voice found. You can type a brief or install a voice for spoken replies.");
            setup.androidVoiceAction(panel);
        }
        chooseModel(panel,connections);
        return shown;
    }

    private boolean drawRecommendation(LinearLayout panel,List<JSONObject> connections,String voice,boolean failed){
        JSONObject alternative=item(starter,"choices",picked);
        boolean useCurrent=alternative==null&&!"installing".equals(state());
        JSONObject ready=SetupChoices.readyLocal(a.state,connections,starter);
        boolean device=a.deviceOffice;
        if(useCurrent&&ready!=null){
            a.heading(panel,device?"Ready on this device":"Ready on your computer");
            setup.hint(panel,ready.optString("name",ready.optString("model"))+"  ·  "+voice);
            if(setup.canDictate())setup.hint(panel,"Use the phone button to talk, or type your first request.");
            a.gap(panel,8);
            setup.button(panel,"Start with this model",true,()->select(ready.optString("id"),null,null));
            return true;
        }
        if(useCurrent)for(JSONObject row:connections){
            JSONObject model=SetupChoices.installedModel(row);
            if(model==null)continue;
            a.heading(panel,device?"Found on this device":"Found on your computer");
            setup.hint(panel,model.optString("name",model.optString("id"))+"  ·  "+voice);
            setup.hint(panel,"Agency will check the model with a short local test.");
            setup.button(panel,"Start with this model",true,()->select("",row,model));
            return true;
        }
        if(starter==null)return false;
        JSONObject display=alternative==null?starter:alternative;
        String name=display.optString("name");
        String size=SetupChoices.size(display.optLong("bytes"));
        switch(display.optString("state")){
            case "installed":
                a.heading(panel,"Already downloaded");
                setup.hint(panel,name+"  ·  "+voice);
                setup.button(panel,"Start with this model",true,this::install);
                return true;
            case "ready":
                a.heading(panel,"Ready to use");
                setup.hint(panel,name+"  ·  "+voice);
                setup.button(panel,"Start with this model",true,()->{
                    if(alternative==null)useStarter();
                    else if(!alternative.optString("profileID").isEmpty())select(alternative.optString("profileID"),null,null);
                    else install();
                });
                return true;
            case "installing":
                a.heading(panel,"Getting "+name+" ready");
                progressText=a.text(panel,"",15,a.ink);
                progressText.setTextIsSelectable(false);
                progressText.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
                progress=new ProgressBar(a.palette,null,android.R.attr.progressBarStyleHorizontal);
                progress.setProgressTintList(ColorStateList.valueOf(a.relay));
                panel.addView(progress,-1,a.dp(16));
                showProgress();
                setup.hint(panel,"Keep Agency open while the model downloads.");
                if(failed)setup.button(panel,"Check download",false,()->{refreshing=false;request(false);});
                setup.button(panel,"Pause download",false,this::pauseDownload);
                return true;
            case "failed":
            case "available":
                boolean retry="failed".equals(state());
                boolean paused=retry&&display.optString("detail").startsWith("Download paused");
                a.heading(panel,paused?"Download paused":retry?"Download interrupted":"Start for free");
                if(retry)setup.hint(panel,display.optString("detail","The download didn’t finish."));
                setup.hint(panel,(device?"Download once to this device":"Download once to your computer")+
                        " and work offline. No account needed.");
                setup.hint(panel,name+(size.isEmpty()?"":"  ·  "+size)+"  ·  "+voice);
                a.gap(panel,8);
                setup.button(panel,paused?"Resume download":retry?"Retry download":"Download & start",true,this::install);
                return true;
            case "unavailable":
                String reason=display.optString("detail");
                if(!reason.isEmpty())setup.hint(panel,reason);
                break;
        }
        return false;
    }

    private void select(String id,JSONObject row,JSONObject model){
        if(!setup.atStart())return;
        pause();
        boolean preferOmni=setup.useOmniWhenReady();
        setup.send("Preparing your office…","Couldn’t start this model. Scan again or choose another one.",c->{
            JSONObject state=setup.api.call(c,"state",null);
            String target=id;
            if(row!=null){
                String provider=row.optString("provider"),base=row.optString("baseURL"),name=model.optString("id");
                if(!FirstRun.localEndpoint(provider,base,name))throw new IllegalStateException();
                JSONObject saved=item(state,"profiles",row.optString("profileID"));
                if(saved!=null&&saved.optBoolean("local")&&provider.equals(saved.optString("provider"))&&
                        base.equals(saved.optString("baseURL"))&&name.equals(saved.optString("model"))){
                    target=saved.getString("id");
                }else{
                    JSONObject profile=json("id","setup-"+UUID.randomUUID(),"provider",provider,"baseURL",base,
                        "name",row.optString("name")+" · "+name,"model",name,"effort","auto","concurrency",1,
                        "context",FirstRun.contextLimit(provider,base,name,model.optInt("context")));
                    target=setup.api.call(c,"action",json("action","profile","profile",profile)).getString("id");
                    state=setup.api.call(c,"state",null);
                }
                JSONObject pending=item(state,"profiles",target);
                if(pending==null||!pending.optBoolean("local"))throw new IllegalStateException();
                if(!pending.optBoolean("ready")){
                    setup.api.call(c,"action",json("action","test","model",target));
                    state=setup.api.call(c,"state",null);
                }
            }
            JSONObject live=item(state,"profiles",target);
            if(live==null||!live.optBoolean("local")||!live.optBoolean("ready"))throw new IllegalStateException();
            if(!target.equals(state.optString("defaultModel"))){
                setup.api.call(c,"action",json("action","defaultModel","model",target));
                state=setup.api.call(c,"state",null);
                if(!target.equals(state.optString("defaultModel")))throw new IllegalStateException();
            }
            // A hosted review profile would turn an otherwise local voice turn
            // into a paid one. Keep an existing, working local reviewer.
            JSONObject speech=setup.api.call(c,"voice/settings",null);
            String deep=speech.optString("deep");
            JSONObject review=item(state,"profiles",deep);
            if(review==null||!review.optBoolean("local")||!review.optBoolean("ready"))deep="";
            JSONObject local=item(speech,"providers","local");
            boolean omni=preferOmni&&"starter".equals(target)&&"lfm-omni".equals(live.optString("model"))&&
                    local!=null&&local.optBoolean("tts")&&local.optBoolean("ready");
            JSONObject settings=json("fast",target,"deep",deep);
            if(omni){
                JSONObject assignments=speech.optJSONObject("assignments");
                String voice=assignments==null?"":assignments.optString("director.lead");
                if(!"local:agency-male".equals(voice))voice="local:agency-female";
                settings.put("agent","director.lead").put("assigned",voice);
            }
            if(omni||!target.equals(speech.optString("fast"))||!deep.equals(speech.optString("deep")))
                setup.api.call(c,"voice/settings",settings);
            return json("state",state,"officeSpeech",omni);
        },result->{
            JSONObject state=result.optJSONObject("state");
            a.apply(state,false);
            setup.finishLocal(state.optString("defaultModel"),result.optBoolean("officeSpeech"));
        });
    }
}
