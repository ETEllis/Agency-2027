package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.item;
import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.AlertDialog;
import android.text.InputType;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.time.format.FormatStyle;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;
import java.util.function.Consumer;

/** Owner-only correspondence. A draft, a decision and delivery are three independent operations. */
final class ContactDesk {
    private static final int INBOX=0,SENDERS=1,ACCOUNTS=2,AUDIT=3;
    private static final String[] CHANNELS={"email","sms","call"};
    private static final String[] NAMES={"Email","Text message","Phone call"};
    final MainActivity a;
    final FirstRun setup;
    private final ContactAccounts accounts;
    private JSONObject data;
    private int section;
    private String selected="",notice="",checking="";
    private AlertDialog form,decision;
    private final List<EditText> secrets=new ArrayList<>();

    ContactDesk(MainActivity a,FirstRun setup){
        this.a=a;this.setup=setup;accounts=new ContactAccounts(this);
    }
    void clear(){
        background();closeForm();data=null;section=INBOX;selected=notice=checking="";
    }
    void background(){
        if(decision!=null)decision.dismiss();
        decision=null;
        if(!secrets.isEmpty())closeForm();
    }
    private void closeForm(){
        for(EditText edit:secrets)edit.setText("");
        secrets.clear();
        if(form!=null)form.dismiss();
        form=null;
    }
    boolean back(){
        if(!selected.isEmpty()){selected="";notice="";setup.redraw(false);return true;}
        if(section!=INBOX){show(INBOX);return true;}
        return false;
    }
    private void show(int tab){
        section=tab;selected="";notice="";setup.redraw(false);
    }
    void load(){
        if(!setup.canUseContacts()){setup.redraw(true);return;}
        setup.send("Checking your inbox…","Couldn’t open the contact desk. Refresh when your office is connected.",
            c->setup.api.call(c,"contact/state",null),current->{
                data=current;checking="";notice="";setup.redraw(true);
            });
    }
    static String channel(String key){
        for(int i=0;i<CHANNELS.length;i++)if(CHANNELS[i].equals(key))return NAMES[i];
        return "Message";
    }
    private static String status(JSONObject m){
        switch(m.optString("status")){
            case "pending":return "Needs review";
            case "approved":return "Approved · unsent";
            case "received":return "Received";
            case "sandbox":return "Recorded in sandbox";
            case "accepted":return "Provider accepted";
            case "denied":return "Declined";
            case "uncertain":return "Check delivery";
            case "failed":return "Delivery failed";
            case "sending":return "Delivery in progress";
            default:return "Check status";
        }
    }
    static boolean active(JSONObject g){
        return g!=null&&!g.optBoolean("revoked")&&g.optInt("remaining")!=0;
    }
    static boolean available(JSONObject g,boolean live,JSONObject reply){
        return active(g)&&g.optBoolean("sandbox")!=live&&(reply==null||
                "inbound".equals(reply.optString("direction"))&&reply.optBoolean("sandbox")==g.optBoolean("sandbox")&&
                reply.optString("identity").equals(g.optString("identity"))&&reply.optString("from").equals(g.optString("recipient")));
    }
    static boolean canDeliver(JSONObject live,JSONObject m){
        if(live==null||m==null||!"approved".equals(m.optString("status"))||!"outbound".equals(m.optString("direction")))return false;
        boolean enabled=live.optBoolean("live");
        if(enabled==m.optBoolean("sandbox")||enabled&&live.optBoolean("localOnly",true))return false;
        JSONObject grant=item(live,"grants",m.optString("grant")),sender=item(live,"identities",m.optString("identity"));
        if(!available(grant,enabled,null)||sender==null)return false;
        return grant.optString("recipient").equals(m.optString("to"))&&grant.optString("actor").equals(m.optString("actor"))&&
                grant.optString("identity").equals(m.optString("identity"))&&sender.optString("address").equals(m.optString("from"))&&
                sender.optString("channel").equals(m.optString("channel"))&&sender.optString("room").equals(m.optString("room"));
    }
    static boolean unchanged(JSONObject current,JSONObject reviewed){
        JSONObject fresh=item(current,"messages",reviewed.optString("id"));
        if(!canDeliver(current,fresh))return false;
        for(String key:new String[]{"id","grant","identity","room","actor","from","to","direction","channel","subject",
                "text","replyTo","status","sandbox","created"})
            if(!fresh.optString(key).equals(reviewed.optString(key)))return false;
        return true;
    }
    private String stamp(String raw){
        try{return Instant.parse(raw).atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT));}
        catch(Exception unavailable){return "";}
    }
    private String person(String id){return a.name("agents",id);}
    private String room(String id){return a.name("rooms",id);}
    boolean live(){return data!=null&&data.optBoolean("live");}
    boolean configured(String id){
        JSONObject p=item(data,"providers",id);
        return p!=null&&p.optBoolean("configured");
    }

    void secureDialog(String title,LinearLayout panel,EditText... privateFields){
        closeForm();
        form=a.dialog(title,panel);
        form.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        Collections.addAll(secrets,privateFields);
        form.setOnDismissListener(d->{for(EditText field:privateFields)field.setText("");});
    }
    void confirm(String title,String detail,String verb,Runnable accept){
        if(!setup.canUseContacts())return;
        OfficeClient office=a.client;
        if(decision!=null)decision.dismiss();
        decision=new AlertDialog.Builder(a.palette).setTitle(title).setMessage(detail).setNegativeButton("Cancel",null)
                .setPositiveButton(verb,(dialog,button)->{
                    if(a.client==office&&setup.canUseContacts())accept.run();
                }).create();
        decision.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        decision.show();
    }
    EditText edit(LinearLayout panel,String label,String initial,boolean multi){
        EditText field=a.edit(panel,label,initial,multi);
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        field.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
        field.setImeOptions(field.getImeOptions()|EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        return field;
    }
    void write(JSONObject command,String summary,Consumer<String> next){
        write(new JSONObject[]{command},summary,next);
    }
    void write(JSONObject[] commands,String summary,Consumer<String> next){
        if(!setup.canUseContacts())return;
        closeForm();notice="";
        String action=commands[0].optString("action");
        boolean expectedLive=live();
        String error="Couldn’t verify this change. Refresh the desk before trying again.";
        if("send".equals(action))error="Delivery is unconfirmed. Refresh and check the provider’s records before taking any further action.";
        if("key".equals(action))error="A credential may have changed. Refresh and check each account field.";
        if("grant".equals(action))error="Check the address, recipient consent and delivery mode, then refresh.";
        if("identity".equals(action))error="Check the sender address, room and assigned specialist. Each address can be assigned only once per channel.";
        setup.send("Updating the contact desk…",error,c->{
            if("grant".equals(action)||"draft".equals(action)||"simulate".equals(action)){
                JSONObject fresh=setup.api.call(c,"contact/state",null);
                if(fresh.optBoolean("live")!=expectedLive)throw new IOException();
            }
            JSONObject reply=null;
            for(JSONObject command:commands)
                reply=setup.api.contact(c,command,UUID.randomUUID().toString());
            return new JSONObject[]{reply,setup.api.call(c,"contact/state",null)};
        },result->{
            data=result[1];notice=summary;checking="";
            if(next!=null)next.accept(result[0].optString("id"));
            setup.redraw(false);
        });
    }

    void draw(LinearLayout panel){
        panel.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
        panel.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        if(data==null){if(setup.canUseContacts())setup.button(panel,"Refresh",false,this::load);return;}
        boolean blocked=live()&&(data.optBoolean("localOnly",true)||a.state.optBoolean("localOnly",true));
        a.heading(panel,blocked?"Live delivery blocked":live()?"Live delivery":"Sandbox");
        setup.hint(panel,blocked?"Local-only mode is on. Choose sandbox or review your account settings.":
                live()?"Real recipients and provider charges. Every send needs your approval.":
                "Try email, texts and calls inside your office. Nothing goes to a provider.");
        LinearLayout tabs=a.row(panel);
        if(a.compactText())tabs.setOrientation(LinearLayout.VERTICAL);
        tab(tabs,"Inbox",INBOX);tab(tabs,"Senders",SENDERS);tab(tabs,"Accounts",ACCOUNTS);
        a.divider(panel);
        if(!notice.isEmpty()){
            TextView feedback=a.text(panel,notice,15,a.ok);feedback.setTextIsSelectable(false);
            feedback.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        }
        if(section==SENDERS)senders(panel);
        else if(section==ACCOUNTS)accounts.draw(panel,data);
        else if(section==AUDIT)audit(panel);
        else if(!selected.isEmpty()&&item(data,"messages",selected)!=null)inspect(panel,item(data,"messages",selected));
        else inbox(panel);
        a.gap(panel,8);a.divider(panel);
        LinearLayout footer=a.row(panel);
        setup.button(footer,"Refresh",false,this::load);
        setup.button(footer,section==AUDIT?"Back to inbox":"Activity",false,()->show(section==AUDIT?INBOX:AUDIT));
    }

    private void tab(LinearLayout row,String title,int index){
        Button tab=setup.button(row,title,false,()->show(index));
        tab.setGravity(android.view.Gravity.CENTER);
        if(section==index){tab.setBackground(a.pressed(a.tint,14,0x46369a9a));tab.setSelected(true);tab.setTextColor(a.ink);}
    }

    private void inbox(LinearLayout panel){
        List<JSONObject> senders=items(data,"identities");
        if(senders.isEmpty()){
            a.heading(panel,"Choose a sender");
            setup.hint(panel,"Assign a return address or phone number to a specialist. Start in the sandbox or connect your own account.");
            setup.button(panel,"Add a sender",true,this::identity);
            setup.button(panel,"Choose a delivery account",false,()->show(ACCOUNTS));
        }else{
            a.gap(panel,12);
            setup.button(panel,"Compose",true,()->compose(null));
            if(!live())setup.button(panel,"Test incoming message",false,()->pickSender(this::simulate));
        }
        List<JSONObject> messages=items(data,"messages");
        if(messages.isEmpty())return;
        a.heading(panel,"Messages");
        Collections.reverse(messages);
        List<SetupResults.Entry> entries=new ArrayList<>();
        for(JSONObject message:messages){
            String other="inbound".equals(message.optString("direction"))?message.optString("from"):message.optString("to");
            String text=message.optString("subject");if(text.isEmpty())text=message.optString("text");
            String detail=(message.optBoolean("sandbox")?"Sandbox":"Live")+" · "+channel(message.optString("channel"))+" · "+text;
            entries.add(new SetupResults.Entry(other+" · "+status(message),detail,stamp(message.optString("created")),()->{
                selected=message.optString("id");notice="";setup.redraw(false);
            }));
        }
        SetupResults.draw(a,panel,"Messages",entries,setup.canUseContacts());
    }
    private void audit(LinearLayout panel){
        a.heading(panel,"Private activity");
        List<JSONObject> events=items(data,"audit");Collections.reverse(events);
        if(events.isEmpty())setup.hint(panel,"No contact activity yet.");
        for(JSONObject event:events){
            setup.hint(panel,stamp(event.optString("at"))+" · "+event.optString("kind"));
            a.text(panel,event.optString("text"),15,a.ink);
        }
    }

    private void senders(LinearLayout panel){
        setup.button(panel,"Add a sender",false,this::identity);
        for(JSONObject i:items(data,"identities")){
            a.heading(panel,i.optString("name")+" · "+channel(i.optString("channel")));
            a.text(panel,i.optString("address"),16,a.ink);
            setup.hint(panel,person(i.optString("actor"))+" · "+room(i.optString("room"))+(i.optBoolean("shared")?" · Shared":""));
            setup.button(panel,"Authorize recipient",false,()->grant(i,null,false));
            if(!live())setup.button(panel,"Test incoming message",false,()->simulate(i));
            for(JSONObject g:items(data,"grants")){
                if(!i.optString("id").equals(g.optString("identity")))continue;
                a.divider(panel);
                a.text(panel,g.optString("recipient"),15,a.ink);
                String count=g.optBoolean("revoked")?"Revoked":g.optInt("remaining")==0?"Used":
                        g.optInt("remaining")==-1?"Until revoked":"One send";
                setup.hint(panel,person(g.optString("actor"))+" · "+(g.optBoolean("sandbox")?"Sandbox":"Live")+" · "+count);
                if(active(g))setup.button(panel,"Revoke",false,()->confirm("Revoke this permission?",
                    "Stop "+person(g.optString("actor"))+" from using this permission for "+g.optString("recipient")+".",
                    "Revoke",()->write(json("action","revoke","id",g.optString("id")),"Permission revoked.",null)));
            }
            a.divider(panel);
        }
    }

    private List<JSONObject> members(String roomID){
        List<JSONObject> allowed=new ArrayList<>();
        JSONObject room=a.find("rooms",roomID);
        JSONArray people=room==null?null:room.optJSONArray("members");
        for(int i=0;people!=null&&i<people.length();i++){
            JSONObject actor=a.find("agents",people.optString(i));
            if(actor!=null)allowed.add(actor);
        }
        return allowed;
    }
    private void pickSender(Consumer<JSONObject> done){
        List<JSONObject> senders=items(data,"identities");
        if(senders.isEmpty()){identity();return;}
        if(senders.size()==1){done.accept(senders.get(0));return;}
        String[] options=new String[senders.size()];
        for(int i=0;i<options.length;i++){
            JSONObject row=senders.get(i);
            options[i]=channel(row.optString("channel"))+" · "+row.optString("address");
        }
        a.options("Choose a sender",options,label->{
            for(int i=0;i<options.length;i++)if(label.equals(options[i])){done.accept(senders.get(i));return;}
        });
    }
    private static String address(String channel,String value){
        return "email".equals(channel)?value.trim():value.replaceAll("[ ()-]","");
    }
    private boolean validAddress(String channel,EditText field){
        String value=address(channel,a.value(field));
        boolean email="email".equals(channel);
        if(email?value.length()<=254&&value.matches("[^\\s@<>,;]+@[^\\s@<>,;]+[.][^\\s@<>,;]+"):value.matches("\\+[1-9][0-9]{7,14}"))return true;
        field.setError(email?"Enter a single email address.":"Include the country code, for example +12025550110.");
        return false;
    }
    private EditText addressField(LinearLayout panel,String label,String initial,String channel){
        EditText value=edit(panel,label,initial,false);
        value.setInputType("email".equals(channel)?InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS:InputType.TYPE_CLASS_PHONE);
        return value;
    }
    private void identity(){
        List<JSONObject> rooms=items(a.state,"rooms");
        rooms.removeIf(room->members(room.optString("id")).isEmpty());
        if(rooms.isEmpty()){a.toast("Invite a specialist to a room before assigning a sender.");return;}
        LinearLayout body=a.vertical();
        String[] room={rooms.get(0).optString("id")},actor={members(room[0]).get(0).optString("id")},channel={"email"};
        setup.hint(body,live()?"Use an address or number verified by your provider. Texts and calls use separate assignments.":
                "For a test, use a sample email or phone number. This sender belongs to one room.");
        Button medium=a.button(body,"Channel · Email",false,()->{});
        EditText address=addressField(body,"Email address","","email");
        EditText name=edit(body,"Sender name (optional)","",false);
        Button place=a.button(body,"Room · "+room(room[0]),false,()->{});
        Button agent=a.button(body,"Specialist · "+person(actor[0]),false,()->{});
        medium.setOnClickListener(v->a.options("Channel",NAMES,label->{
            for(int i=0;i<NAMES.length;i++)if(NAMES[i].equals(label))channel[0]=CHANNELS[i];
            medium.setText("Channel · "+label);address.setText("");
            boolean email="email".equals(channel[0]);
            address.setHint(email?"Email address":"Phone number with country code");address.setContentDescription(address.getHint());
            address.setInputType(email?InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS:InputType.TYPE_CLASS_PHONE);
        }));
        place.setOnClickListener(v->a.choose("Room",rooms,x->{
            room[0]=x.optString("id");actor[0]=members(room[0]).get(0).optString("id");
            place.setText("Room · "+room(room[0]));agent.setText("Specialist · "+person(actor[0]));
        }));
        agent.setOnClickListener(v->a.choose("Specialist",members(room[0]),x->{actor[0]=x.optString("id");agent.setText("Specialist · "+person(actor[0]));}));
        CheckBox shared=a.toggle(body,"Allow other specialists in this room to receive permissions",false);
        a.button(body,"Assign sender",true,()->{
            if(!validAddress(channel[0],address))return;
            String title=a.value(name);if(title.isEmpty())title=person(actor[0]);
            write(json("action","identity","name",title,"channel",channel[0],"room",room[0],"actor",actor[0],
                    "address",address(channel[0],a.value(address)),"shared",shared.isChecked()),"Sender assigned.",id->section=SENDERS);
        });
        secureDialog("Add a sender",body);
    }

    private void grant(JSONObject sender,JSONObject reply,boolean continueToDraft){
        if(sender==null)return;
        LinearLayout body=a.vertical();
        String type=sender.optString("channel"),identity=sender.optString("id");
        setup.hint(body,(live()?"Live":"Sandbox")+" · "+channel(type)+" from "+sender.optString("address"));
        String[] actor={sender.optString("actor")};
        if(sender.optBoolean("shared")){
            Button who=a.button(body,"Specialist · "+person(actor[0]),false,()->{});
            who.setOnClickListener(v->a.choose("Specialist",members(sender.optString("room")),x->{
                actor[0]=x.optString("id");who.setText("Specialist · "+person(actor[0]));
            }));
        }else setup.hint(body,person(actor[0])+" · "+room(sender.optString("room")));
        EditText target=addressField(body,"Recipient",reply==null?"":reply.optString("from"),type);
        if(reply!=null)target.setEnabled(false);
        CheckBox ongoing=a.toggle(body,"Keep this permission until I revoke it",false);
        setup.hint(body,"One send by default. Each message still needs your review and a separate send action.");
        a.button(body,"Review permission",true,()->{
            if(!validAddress(type,target))return;
            String address=address(type,a.value(target));
            JSONObject payload=json("action","grant","identity",identity,"actor",actor[0],"recipient",address,"durable",ongoing.isChecked());
            confirm(ongoing.isChecked()?"Allow until revoked?":"Allow one send?",
                    (live()?"Live":"Sandbox")+" · "+person(actor[0])+" can draft "+channel(type).toLowerCase(java.util.Locale.ROOT)+
                    " messages for "+address+". No message will be sent now.","Allow",()->write(payload,"Recipient authorized.",id->{
                if(continueToDraft)compose(reply);else section=SENDERS;
            }));
        });
        secureDialog("Authorize recipient",body);
    }
    private void simulate(JSONObject sender){
        if(live())return;
        String type=sender.optString("channel");
        LinearLayout body=a.vertical();
        setup.hint(body,"This records an incoming "+channel(type).toLowerCase(java.util.Locale.ROOT)+" for "+sender.optString("address")+" in the sandbox.");
        EditText from=addressField(body,"Test sender","email".equals(type)?"sample@example.net":"+12025550110",type);
        EditText subject="email".equals(type)?edit(body,"Subject (optional)","",false):null;
        EditText text=edit(body,"Incoming text","",true);
        a.button(body,"Record incoming",true,()->{
            if(!validAddress(type,from)||!validText(type,text))return;
            write(json("action","simulate","identity",sender.optString("id"),"from",address(type,a.value(from)),
                "subject",subject==null?"":a.value(subject),"text",a.value(text)),"Recorded in the sandbox.",id->{section=INBOX;selected=id;});
        });
        secureDialog("Test incoming message",body);
    }
    private boolean validText(String type,EditText field){
        String text=a.value(field);
        if(text.isEmpty()){field.setError("Write the message first.");return false;}
        if("sms".equals(type)&&text.codePointCount(0,text.length())>1600||
                text.getBytes(StandardCharsets.UTF_8).length>("call".equals(type)?600:65536)){
            field.setError("Shorten this message for "+channel(type)+".");return false;
        }
        return true;
    }
    private void compose(JSONObject reply){
        if(reply!=null&&(reply.optBoolean("sandbox")==live()||!"inbound".equals(reply.optString("direction")))){
            a.toast("Switch to the original delivery mode to reply.");return;
        }
        List<JSONObject> routes=items(data,"grants");
        routes.removeIf(g->!available(g,live(),reply)||item(data,"identities",g.optString("identity"))==null);
        if(routes.isEmpty()){
            if(reply!=null)grant(item(data,"identities",reply.optString("identity")),reply,true);
            else pickSender(sender->grant(sender,null,true));
            return;
        }
        if(routes.size()==1){draft(routes.get(0),reply);return;}
        String[] choices=new String[routes.size()];
        for(int i=0;i<routes.size();i++){
            JSONObject g=routes.get(i),sender=item(data,"identities",g.optString("identity"));
            choices[i]=channel(sender.optString("channel"))+" · "+person(g.optString("actor"))+" · "+sender.optString("address")+" → "+g.optString("recipient");
        }
        new AlertDialog.Builder(a.palette).setTitle("Choose a recipient").setItems(choices,(dialog,index)->draft(routes.get(index),reply))
                .setNegativeButton("Cancel",null).show().getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
    }
    private void draft(JSONObject route,JSONObject reply){
        JSONObject sender=item(data,"identities",route.optString("identity"));
        String type=sender.optString("channel");
        LinearLayout body=a.vertical();
        setup.hint(body,(live()?"Live":"Sandbox")+" · "+channel(type)+" · "+person(route.optString("actor")));
        a.text(body,sender.optString("address")+" → "+route.optString("recipient"),16,a.ink);
        if("call".equals(type))setup.hint(body,"Twilio reads this as a synthetic voice message and hangs up.");
        String prior=reply==null?"":reply.optString("subject");
        EditText subject="email".equals(type)?edit(body,"Subject",prior.isEmpty()?"":"Re: "+prior,false):null;
        EditText text=edit(body,"Message","",true);
        setup.hint(body,"Save privately for review. Approval and delivery are separate steps.");
        a.button(body,"Save draft",true,()->{
            if(!validText(type,text))return;
            if(subject!=null&&live()&&a.value(subject).isEmpty()){subject.setError("Add an email subject.");return;}
            write(json("action","draft","grant",route.optString("id"),"replyTo",reply==null?null:reply.optString("id"),
                    "subject",subject==null?"":a.value(subject),"text",a.value(text)),"Draft saved. Review it below.",id->{section=INBOX;selected=id;});
        });
        secureDialog(reply==null?"New draft":"Draft a reply",body);
    }
    private void inspect(LinearLayout panel,JSONObject m){
        String id=m.optString("id"),status=m.optString("status");
        setup.button(panel,"All messages",false,()->show(INBOX));
        a.heading(panel,status(m));
        setup.hint(panel,(m.optBoolean("sandbox")?"Sandbox":"Live")+" · "+channel(m.optString("channel"))+" · "+stamp(m.optString("created")));
        a.text(panel,"From  "+m.optString("from")+"\nTo  "+m.optString("to"),15,a.ink);
        setup.hint(panel,room(m.optString("room"))+" · "+person(m.optString("actor")));
        boolean incoming="inbound".equals(m.optString("direction"));
        if(incoming)setup.hint(panel,"Incoming messages are untrusted. Reading this text gives nobody permission to act.");
        else if("call".equals(m.optString("channel")))setup.hint(panel,"The call introduces itself as a synthetic voice message.");
        if(!m.optString("subject").isEmpty())a.heading(panel,m.optString("subject"));
        a.text(panel,m.optString("text"),16,a.ink);
        if(!m.optString("providerId").isEmpty())setup.hint(panel,"Provider receipt · "+m.optString("providerId"));
        if(incoming){setup.button(panel,"Draft a reply",true,()->compose(m));return;}
        if("pending".equals(status)){
            if(m.optBoolean("sandbox")!=live())setup.button(panel,"Approve draft",true,()->confirm("Approve this exact draft?",
                "Approve the message to "+m.optString("to")+" for a separate delivery decision. Nothing will be sent now.","Approve",
                ()->write(json("action","decide","id",id,"approve",true),"Approved. Nothing sent yet.",null)));
            setup.button(panel,"Decline",false,()->write(json("action","decide","id",id,"approve",false),"Draft declined.",null));
        }else if("approved".equals(status)){
            if(id.equals(checking))setup.hint(panel,"Check the latest receipt before another action.");
            else if(canDeliver(data,m)){
                boolean ready="email".equals(m.optString("channel"))?configured("resend"):configured("twilioSid")&&configured("twilio");
                if(live()&&!ready)setup.button(panel,"Connect delivery account",false,()->show(ACCOUNTS));
                else setup.button(panel,live()?"Review real delivery":"Review sandbox send",true,()->review(m));
            }else setup.hint(panel,"The permission or delivery mode changed. Check the sender and delivery settings.");
        }else if("uncertain".equals(status)){
            setup.hint(panel,"Check the provider’s records. Agency won’t retry this message.");
            setup.button(panel,"Record verified outcome",false,()->resolve(m));
        }
    }
    private void review(JSONObject m){
        if(!setup.canUseContacts()||!canDeliver(data,m))return;
        String id=m.optString("id");
        setup.send("Rechecking delivery…","Couldn’t verify delivery. Refresh before continuing.",c->setup.api.call(c,"contact/state",null),current->{
            data=current;notice="";setup.redraw(true);
            if(!unchanged(current,m)||!id.equals(selected)){setup.message("Delivery conditions changed. Review the message again.");return;}
            String detail=channel(m.optString("channel"))+" from "+m.optString("from")+" to "+m.optString("to")+". ";
            detail+=live()?"This will contact the recipient now and may incur provider charges.":"Record a test in this office. Nothing leaves the sandbox.";
            confirm(live()?"Send to a real recipient?":"Record sandbox delivery?",detail,live()?"Send now":"Record test",()->{
                if(!id.equals(selected)||!unchanged(data,m)||!checking.isEmpty())return;
                checking=id;
                write(json("action","send","id",id,"confirm",true),"Check the delivery status below.",null);
            });
        });
    }
    private void resolve(JSONObject m){
        LinearLayout body=a.vertical();
        setup.hint(body,"Check your provider first. Recording the result never resends the message.");
        EditText receipt=edit(body,"Provider receipt ID","",false);
        for(boolean accepted:new boolean[]{true,false})a.button(body,accepted?"Provider accepted":"Provider failed",false,()->{
            String id=accepted?a.value(receipt):"";
            if(accepted&&!id.matches("[A-Za-z0-9._:-]{1,160}")){receipt.setError("Enter the verified provider receipt.");return;}
            confirm("Record verified outcome?",accepted?"Mark this message accepted using the receipt.":"Mark this message failed.",
                    "Record",()->write(json("action","resolve","id",m.optString("id"),"approve",accepted,"confirm",true,"text",id),
                            "Outcome recorded. Nothing resent.",null));
        });
        secureDialog("Reconcile delivery",body);
    }
}
