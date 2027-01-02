package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.AlertDialog;
import android.app.TimePickerDialog;
import android.view.View;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;

import org.json.JSONObject;

import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.time.format.FormatStyle;
import java.util.function.Consumer;

/** A recurring assignment stays bound to the office, team and model that completed the original. */
final class RepeatWork {
    interface Submit {void send(JSONObject body,Consumer<JSONObject> success);}
    private static final String[] LABELS={"Every day","Every week","On a new room message","When room context changes",
            "When another assignment finishes","Only when I ask"};
    private static final String[] TRIGGERS={"time","time","message","context","complete","manual"};
    private final MainActivity a;
    private final Submit submit;

    RepeatWork(MainActivity a){this(a,a::action);}
    RepeatWork(MainActivity a,Submit submit){this.a=a;this.submit=submit;}

    static boolean eligible(boolean owner,JSONObject state,JSONObject job){
        if(!owner||job==null||!"done".equals(job.optString("status"))||job.optInt("revision")<=0||
                job.optString("id").isEmpty()||job.optBoolean("guestOnly")||job.optBoolean("competing")||
                !job.optString("transferTo").isEmpty()||!job.optString("transferID").isEmpty()||
                job.optString("source").startsWith("schedule/"))return false;
        String author=job.optString("owner");
        if(!author.isEmpty()&&!"owner".equals(author)){
            JSONObject device=OfficeClient.item(state,"devices",author);
            if(device==null||device.optBoolean("revoked")||!device.optBoolean("owner"))return false;
        }
        String home=job.optString("home"),node=state.optString("node");
        JSONObject conflicts=state.optJSONObject("competing");
        return (home.isEmpty()||node.isEmpty()||home.equals(node))&&(conflicts==null||!conflicts.has(job.optString("id")));
    }

    static boolean linked(JSONObject schedule){return schedule!=null&&!schedule.optString("sourceJob").isEmpty();}

    private JSONObject existing(String source){
        for(JSONObject s:items(a.state,"schedules"))if(source.equals(s.optString("sourceJob")))return s;
        return null;
    }

    void draw(LinearLayout parent,JSONObject job){
        if(!eligible(a.owner(),a.state,job))return;
        String id=job.optString("id");
        Button button=a.button(parent,existing(id)==null?"Keep doing this":"Manage repeats",false,()->{
            JSONObject latest=a.find("jobs",id);
            if(!eligible(a.owner(),a.state,latest)||job.optInt("revision")!=latest.optInt("revision")){
                a.toast("The original assignment changed. Reopen it to continue.");return;
            }
            JSONObject linked=existing(id);
            if(linked!=null){edit(linked);return;}
            edit(json("sourceJob",id,"sourceVersion",latest.optInt("revision"),
                    "name",latest.optString("title"),"brief",latest.optString("brief"),
                    "room",latest.optString("room"),"model",latest.optString("model"),
                    "preset",latest.optString("preset"),"budget",latest.optInt("budget"),
                    "zone",ZoneId.systemDefault().getId(),"trigger","time","interval",86400));
        });
        button.setCompoundDrawablesRelative(a.glyph("time",a.relay,19),null,null,null);
        button.setGravity(android.view.Gravity.CENTER);
        button.setBackground(a.pressed(a.tint,17,0x46369a9a));
    }

    static String cadence(String trigger,int interval){
        if(trigger.isEmpty()||"time".equals(trigger)){
            if(interval==86400)return LABELS[0];
            if(interval==604800)return LABELS[1];
            return interval>0?"Every "+interval+" seconds":"Once";
        }
        for(int i=2;i<TRIGGERS.length;i++)if(TRIGGERS[i].equals(trigger))return LABELS[i];
        return "On "+trigger;
    }

    private String scope(JSONObject s){
        String team=a.name("presets",s.optString("preset")),room=a.name("rooms",s.optString("room"));
        String model=a.name("profiles",s.optString("model"));
        int budget=s.optInt("budget");
        return room+" · "+team+"\n"+model+" · "+(budget>0?budget+" tokens per run":"Office token limit");
    }

    private String consent(JSONObject schedule){
        String text=cadence(schedule.optString("trigger"),schedule.optInt("interval"));
        if(!schedule.optString("at").isEmpty())text+="\n"+displayTime(schedule);
        return text+"\n"+scope(schedule)+"\n\nThis office may run the assignment without asking again. "+
                "Hosted calls may incur charges each time. Pause it in Settings → Schedules and triggers.";
    }

    static String displayTime(JSONObject s){
        try{
            ZoneId zone=ZoneId.of(s.getString("zone"));
            ZonedDateTime at=parseTime(s.getString("at"),zone);
            return at.format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM,FormatStyle.SHORT))+" · "+zone;
        }catch(Exception invalid){return s.optString("at");}
    }

    private static ZonedDateTime parseTime(String value,ZoneId zone){
        try{return ZonedDateTime.parse(value).withZoneSameInstant(zone);}
        catch(java.time.format.DateTimeParseException local){return LocalDateTime.parse(value).atZone(zone);}
    }

    void edit(JSONObject original){
        if(!a.owner()||!linked(original))return;
        ZoneId zone;
        try{zone=ZoneId.of(original.optString("zone",ZoneId.systemDefault().getId()));}
        catch(java.time.DateTimeException invalid){a.toast("This schedule has an invalid time zone.");return;}
        String source=original.optString("sourceJob"),id=original.optString("id");
        OfficeClient office=a.client;
        boolean creating=id.isEmpty();
        String[] trigger={original.optString("trigger")};
        int[] interval={original.optInt("interval")};
        ZonedDateTime[] next={ZonedDateTime.now(zone).plusDays(1).withHour(9).withMinute(0).withSecond(0).withNano(0)};
        if(!original.optString("at").isEmpty()){
            try{next[0]=parseTime(original.optString("at"),zone);}
            catch(java.time.DateTimeException invalid){a.toast("Check the original start time before editing.");return;}
        }

        LinearLayout body=a.vertical();
        a.text(body,scope(original),15,a.ink).setTextIsSelectable(false);
        a.text(body,"Each run keeps the original team, room, model, permissions and token limit.",14,a.muted).setTextIsSelectable(false);
        EditText name=a.edit(body,"Name",original.optString("name"),false);
        EditText brief=a.edit(body,"What to do each time",original.optString("brief"),true);
        Button when=a.button(body,"",false,()->{});
        Button time=a.button(body,"",false,()->{});
        Runnable refresh=()->{
            when.setText(cadence(trigger[0],interval[0]));
            boolean clock=trigger[0].isEmpty()||"time".equals(trigger[0]);
            time.setVisibility(clock?View.VISIBLE:View.GONE);
            time.setText("Next · "+next[0].format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM,FormatStyle.SHORT)));
        };
        when.setCompoundDrawablesRelative(a.glyph("time",a.relay,19),null,a.glyph("down",a.muted,17),null);
        when.setOnClickListener(v->a.options("When to run",LABELS,label->{
            for(int i=0;i<LABELS.length;i++)if(LABELS[i].equals(label)){
                trigger[0]=TRIGGERS[i];interval[0]=i==0?86400:i==1?604800:0;
                refresh.run();return;
            }
        }));
        time.setOnClickListener(v->new TimePickerDialog(a.palette,(picker,h,m)->{
            ZonedDateTime candidate=ZonedDateTime.now(zone).withHour(h).withMinute(m).withSecond(0).withNano(0);
            next[0]=candidate.isAfter(ZonedDateTime.now(zone))?candidate:candidate.plusDays(1);
            refresh.run();
        },next[0].getHour(),next[0].getMinute(),android.text.format.DateFormat.is24HourFormat(a)).show());
        refresh.run();
        a.text(body,"Schedule time zone · "+zone,14,a.muted);
        CheckBox paused=a.toggle(body,"Save paused",original.optBoolean("paused"));
        if(a.deviceOffice)a.text(body,"This device must be running Agency for automatic work. For work while it sleeps, connect an always-on office.",14,a.muted);
        AlertDialog dialog=a.dialog(creating?"Keep doing this":"Manage repeats",body);
        a.button(body,"Save",true,()->{
            if(a.value(brief).isEmpty()){brief.setError("Describe what to do each time.");return;}
            boolean automatic=!paused.isChecked()&&!"manual".equals(trigger[0]);
            boolean clock=trigger[0].isEmpty()||"time".equals(trigger[0]);
            JSONObject schedule=json("id",id,"sourceJob",source,"sourceVersion",original.optInt("sourceVersion"),
                    "name",a.value(name),"brief",a.value(brief),"room",original.optString("room"),
                    "preset",original.optString("preset"),"model",original.optString("model"),"budget",original.optInt("budget"),
                    "zone",zone.getId(),"at",clock?next[0].format(DateTimeFormatter.ISO_OFFSET_DATE_TIME):"",
                    "interval",clock?interval[0]:0,"trigger",trigger[0],"paused",paused.isChecked(),
                    "parent",original.optString("parent"),"quietStart",original.optString("quietStart"),
                    "quietEnd",original.optString("quietEnd"),"notify",original.optString("notify"));
            Runnable save=()->{
                if(!dialog.isShowing()||a.client!=office||!a.owner())return;
                JSONObject job=a.find("jobs",source),live=existing(source);
                if(!eligible(true,a.state,job)||job.optInt("revision")!=original.optInt("sourceVersion")||
                        (creating?live!=null:live==null||!id.equals(live.optString("id"))||!original.toString().equals(live.toString()))){
                    a.toast("This assignment changed. Reopen it before saving.");return;
                }
                submit.send(json("action","schedule","approve",automatic?true:null,"schedule",schedule),reply->{
                    dialog.dismiss();
                    if(!"schedules".equals(a.route))a.open("schedules");
                });
            };
            if(automatic)a.confirm("Allow automatic runs?",consent(schedule),"Allow repeats",save);
            else save.run();
        });
    }

    void toggle(JSONObject schedule){
        String id=schedule.optString("id");
        boolean resume=schedule.optBoolean("paused");
        boolean approve=resume&&linked(schedule)&&!"manual".equals(schedule.optString("trigger"));
        OfficeClient office=a.client;
        Runnable update=()->{
            JSONObject live=a.find("schedules",id);
            if(!a.owner()||a.client!=office||live==null||live.optBoolean("paused")!=resume||
                    !schedule.toString().equals(live.toString())){
                a.toast("This schedule changed. Review it again.");return;
            }
            submit.send(json("action","toggleSchedule","id",id,"approve",approve?true:null),null);
        };
        if(approve)a.confirm("Resume automatic runs?",consent(schedule),"Resume",update);
        else update.run();
    }
}
