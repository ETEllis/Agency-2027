package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.json;

import android.content.Intent;
import android.net.Uri;
import android.text.InputType;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;

import org.json.JSONObject;

import java.net.URI;
import java.util.ArrayList;
import java.util.List;

/** Account setup is explicit. No credential validation call can place a call or deliver a message. */
final class ContactAccounts {
    private final ContactDesk desk;
    private final MainActivity a;
    private final FirstRun setup;
    ContactAccounts(ContactDesk desk){this.desk=desk;a=desk.a;setup=desk.setup;}

    void draw(LinearLayout panel,JSONObject state){
        a.heading(panel,"Delivery accounts");
        setup.hint(panel,"Use accounts and sender addresses you control. Check consent and provider pricing before going live.");
        account(panel,"Email · Resend",desk.configured("resend"),false);
        account(panel,"Texts & calls · Twilio",desk.configured("twilioSid")&&desk.configured("twilio"),true);
        a.divider(panel);
        setup.button(panel,desk.live()?"Review delivery settings":"Set up live delivery",!desk.live(),()->settings(state));
        if(desk.live())setup.button(panel,"Switch to sandbox",false,()->desk.confirm("Use the sandbox?",
                "Real delivery and incoming webhooks will stop. Live permissions stay separate.","Use sandbox",
                ()->desk.write(json("action","configure","live",false,"voiceCapture",false,"rate",state.optInt("rate",5),
                        "publicOrigin",state.optString("publicOrigin")),"Sandbox delivery enabled.",null)));
        else setup.hint(panel,"Sandbox is active. Saving credentials does not enable live delivery.");
        setup.button(panel,"Incoming webhooks",false,()->webhooks(state));
    }

    private void account(LinearLayout panel,String title,boolean configured,boolean phone){
        setup.button(panel,title,false,()->credentials(phone));
        setup.hint(panel,configured?"Credentials saved · Check sender verification with the provider.":
                phone&&(desk.configured("twilioSid")||desk.configured("twilio"))?"One Twilio credential is missing.":"No credentials saved.");
    }
    private void link(LinearLayout panel,String label,String target){
        // Call sites supply constants. No token or server-provided URL enters the browser.
        a.button(panel,label+"  ↗",false,()->{
            try{a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(target)).addCategory(Intent.CATEGORY_BROWSABLE));}
            catch(android.content.ActivityNotFoundException unavailable){a.toast("Open the provider’s site in a browser.");}
        });
    }
    private void credentials(boolean phone){
        LinearLayout body=a.vertical();
        setup.hint(body,phone?"Use the account that owns your Twilio number. Texts and calls need separate sender assignments.":
                "Use a Resend sending key for your verified email domain.");
        link(body,phone?"Create a Twilio account":"Create a Resend account",phone?"https://www.twilio.com/try-twilio":"https://resend.com/signup");
        link(body,phone?"Open Twilio console":"Open Resend API keys",phone?"https://www.twilio.com/login":"https://resend.com/api-keys");
        List<EditText> fields=new ArrayList<>();
        List<String> ids=new ArrayList<>();
        if(phone){fields.add(a.secret(body,"Twilio account SID"));ids.add("twilioSid");}
        fields.add(a.secret(body,phone?"Twilio auth token":"Resend API key"));ids.add(phone?"twilio":"resend");
        saveCredentials(body,ids,fields);
        desk.secureDialog(phone?"Twilio":"Resend",body,fields.toArray(new EditText[0]));
    }
    private void saveCredentials(LinearLayout body,List<String> ids,List<EditText> fields){
        setup.hint(body,"Keys go to this office’s credential store only when you save. This won’t send a test message.");
        a.button(body,"Save credentials",true,()->{
            List<JSONObject> changes=new ArrayList<>();
            for(int i=0;i<ids.size();i++){
                String id=ids.get(i);EditText field=fields.get(i);String key=a.value(field);
                if(key.isEmpty()&&desk.configured(id))continue;
                if(key.isEmpty()||key.length()>8192||key.contains("\n")||key.contains("\r")||key.contains("\0")){
                    field.setError("Enter one complete credential.");return;
                }
                if("twilioSid".equals(id)&&!key.matches("AC[a-fA-F0-9]{32}")){field.setError("Use the account SID starting with AC.");return;}
                if("inbound".equals(id)&&key.length()<32){field.setError("Use at least 32 random characters.");return;}
                changes.add(json("action","key","provider",id,"key",key));
            }
            if(changes.isEmpty()){a.toast("Enter a new credential to change the account.");return;}
            desk.write(changes.toArray(new JSONObject[0]),"Credentials saved. Verify your sender with the provider.",null);
        });
        for(int i=0;i<ids.size();i++){
            String id=ids.get(i);
            if(!desk.configured(id))continue;
            String label=fields.get(i).getHint().toString();
            a.button(body,"Remove "+label,false,()->desk.confirm("Remove "+label+"?",
                    "This may prevent deliveries using the account.","Remove",
                    ()->desk.write(json("action","key","provider",id,"key","","confirm",true),"Credential removal requested.",null)));
        }
    }
    private void webhooks(JSONObject state){
        LinearLayout body=a.vertical();
        String origin=state.optString("publicOrigin");
        if(origin.isEmpty())setup.hint(body,"Set a trusted public HTTPS address in delivery settings to receive messages.");
        else{
            setup.hint(body,"Use the matching address in each provider’s webhook settings. Keep credentials out of the URL.");
            for(String path:new String[]{"resend","twilio","inbound"})a.text(body,origin+"/api/contact/"+path,14,a.ink);
        }
        setup.hint(body,"Incoming text stays private for review. Twilio uses the same account credentials as outgoing calls.");
        for(String id:new String[]{"resendWebhook","inbound"}){
            String label="inbound".equals(id)?"Inbound bearer token":"Resend webhook secret";
            a.button(body,label+(desk.configured(id)?" · Saved":""),false,()->{
                LinearLayout box=a.vertical();EditText key=a.secret(box,label);
                saveCredentials(box,java.util.Collections.singletonList(id),java.util.Collections.singletonList(key));
                desk.secureDialog(label,box,key);
            });
        }
        desk.secureDialog("Incoming webhooks",body);
    }

    static boolean validOrigin(String raw){
        if(raw.isEmpty())return true;
        try{
            URI url=new URI(raw);
            return "https".equals(url.getScheme())&&url.getHost()!=null&&raw.equals("https://"+url.getHost());
        }catch(Exception invalid){return false;}
    }
    private void settings(JSONObject state){
        LinearLayout body=a.vertical();
        setup.hint(body,"Each message needs a recipient permission, approval of the exact text, then a separate send.");
        EditText rate=desk.edit(body,"Messages per minute",String.valueOf(state.optInt("rate",5)),false);
        rate.setInputType(InputType.TYPE_CLASS_NUMBER);
        EditText origin=desk.edit(body,"HTTPS address for incoming messages (optional)",state.optString("publicOrigin"),false);
        origin.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
        CheckBox capture=a.toggle(body,"Let Twilio transcribe incoming calls",state.optBoolean("voiceCapture"));
        setup.hint(body,"Twilio processes caller speech when transcription is on. Confirm consent and charges first.");
        a.button(body,"Review live delivery",true,()->{
            int limit;
            try{limit=Integer.parseInt(a.value(rate));}catch(NumberFormatException bad){limit=0;}
            if(limit<1||limit>60){rate.setError("Use a number from 1 to 60.");return;}
            String host=a.value(origin).replaceFirst("/$","");
            if(!validOrigin(host)||capture.isChecked()&&host.isEmpty()){
                origin.setError("Use a trusted HTTPS address without a path or port.");return;
            }
            boolean speech=capture.isChecked();
            JSONObject settings=json("action","configure","publicOrigin",host,"voiceCapture",speech,"live",true,"rate",limit);
            String warning="Approved messages can reach real recipients and incur charges. This step enables live delivery and webhooks. It sends nothing.";
            if(speech)warning+=" Twilio will also process caller speech. Confirm consent and billing.";
            desk.confirm(speech?"Enable live delivery and call transcription?":"Enable live delivery?",warning,"Enable live",
                ()->setup.withPolicy(false,()->desk.write(settings,"Live delivery enabled. Review every recipient before sending.",null)));
        });
        desk.secureDialog("Delivery settings",body);
    }
}
