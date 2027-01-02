package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;
import static xyz.etellis.agency.studio.OfficeClient.json;

import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.graphics.Typeface;
import android.net.Uri;
import android.text.InputType;
import android.view.WindowManager;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.net.URI;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/** Optional always-on office setup. Preparing instructions never creates a VM. */
final class SetupAway {
    private static final List<String> PROVIDERS=Arrays.asList("aws","gcp","oracle","vps");
    private static final List<String> HOSTS=Arrays.asList("tailscale.com","www.wireguard.com","aws.amazon.com",
            "lightsail.aws.amazon.com","console.aws.amazon.com","console.cloud.google.com","cloud.google.com",
            "docs.cloud.google.com","docs.aws.amazon.com","docs.oracle.com","cloud.oracle.com","www.oracle.com",
            "caddyserver.com","github.com");
    private final MainActivity a;
    private final FirstRun setup;
    private JSONObject network,hosting,plan,instructions;
    private String domain="",arch="amd64";
    private boolean advanced,showNetwork;

    SetupAway(MainActivity a,FirstRun setup){this.a=a;this.setup=setup;}

    void clear(){
        network=hosting=plan=instructions=null;
        advanced=showNetwork=false;
        domain="";arch="amd64";
    }

    static boolean safeLink(String raw){
        try{
            URI uri=new URI(raw);
            return "https".equals(uri.getScheme())&&HOSTS.contains(uri.getRawAuthority())&&
                    uri.getRawUserInfo()==null&&!uri.getRawPath().startsWith("//");
        }catch(Exception invalid){return false;}
    }

    private void link(LinearLayout panel,String name,String url){
        if(!safeLink(url))return;
        setup.button(panel,name+"  ↗",false,()->{
            try{a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE));}
            catch(android.content.ActivityNotFoundException noBrowser){setup.message("A browser is needed to open this link.");}
        });
    }

    void load(){
        setup.send("Checking your office…","Couldn’t read hosting options. You can still connect an existing office.",c->{
            JSONObject network=null,plans=null;
            try{network=setup.api.call(c,"setup/network",null);}
            catch(OfficeClient.Failure failure){if(failure.status==401)throw failure;}
            catch(java.io.IOException unavailable){ /* Existing offices can lack VPN discovery. */ }
            try{plans=setup.api.call(c,"hosting",null);}
            catch(OfficeClient.Failure failure){if(failure.status==401)throw failure;}
            catch(java.io.IOException unavailable){ /* Keep offline pairing accessible. */ }
            return new JSONObject[]{network,plans};
        },results->{network=results[0];hosting=results[1];setup.redraw(false);});
    }

    void draw(LinearLayout panel){
        if(plan!=null){selected(panel);return;}
        setup.hint(panel,"For work that continues while this device sleeps, use one office on a computer or server you leave running.");
        setup.button(panel,"Connect an existing office",true,a.links::paste);
        a.gap(panel,10);
        a.divider(panel);
        a.heading(panel,"Private access");
        if(network!=null){
            String type=network.optString("privateNetwork");
            String status=network.optBoolean("connected")?(type.isEmpty()?"Private network detected":type+" detected"):
                    "No private network detected";
            setup.hint(panel,status);
            if(!network.optString("detail").isEmpty())setup.hint(panel,network.optString("detail"));
        }else setup.hint(panel,"VPN status unavailable. Connect both devices to the same Wi-Fi or private VPN.");
        setup.button(panel,showNetwork?"Hide network options":"Set up a VPN",false,()->{
            showNetwork=!showNetwork;setup.redraw(true);
        });
        if(showNetwork){
            setup.hint(panel,"Join both devices to the same private network. Create a one-use link on the always-on computer, then paste it here.");
            for(JSONObject option:items(network,"links"))link(panel,option.optString("name"),option.optString("url"));
            setup.button(panel,"Check again",false,this::load);
        }
        a.divider(panel);
        a.heading(panel,"Set up a server");
        setup.hint(panel,"Choose a host to review costs and prepare instructions. Agency won’t buy or deploy anything.");
        for(JSONObject row:items(hosting,"plans")){
            String id=row.optString("id");
            if(!PROVIDERS.contains(id))continue;
            setup.button(panel,row.optString("name",id),false,()->{
                plan=row;arch="oracle".equals(id)?"arm64":"amd64";instructions=null;
                advanced=false;domain="";setup.redraw(false);
            });
        }
        if(items(hosting,"plans").isEmpty())setup.button(panel,"Refresh host options",false,this::load);
    }

    private void instructions(LinearLayout panel,JSONArray steps){
        for(int i=0;steps!=null&&i<steps.length();i++)
            setup.hint(panel,(i+1)+". "+steps.optString(i));
    }

    private void selected(LinearLayout panel){
        String id=plan.optString("id");
        setup.button(panel,"All host options",false,()->{plan=null;instructions=null;setup.redraw(false);});
        a.heading(panel,plan.optString("name"));
        if(instructions==null){
            setup.hint(panel,plan.optString("shape"));
            setup.hint(panel,plan.optString("estimate"));
            setup.hint(panel,plan.optString("terms"));
            link(panel,"Check provider terms",plan.optString("source"));
            setup.hint(panel,"Use your private network by default. You can add a domain in Advanced.");
            setup.button(panel,advanced?"Hide advanced options":"Advanced",false,()->{advanced=!advanced;setup.redraw(true);});
            if(advanced){
                setup.button(panel,"Processor · "+arch,false,()->a.options("Processor",new String[]{"amd64","arm64"},
                        value->{arch=value;setup.redraw(true);}));
                EditText name=a.edit(panel,"Domain (optional)",domain,false);name.setTag("setup-domain");
                name.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);
                a.observe(name,s->domain=s.trim().toLowerCase(Locale.ROOT));
                String regions=OfficeClient.joined(plan.optJSONArray("regions"));
                if(!regions.isEmpty())setup.hint(panel,regions);
                JSONArray limits=plan.optJSONArray("limits");
                for(int i=0;limits!=null&&i<limits.length();i++)setup.hint(panel,"• "+limits.optString(i));
                instructions(panel,plan.optJSONArray("steps"));
            }
            setup.button(panel,"Prepare setup instructions",true,()->{
                if(!domain.isEmpty()&&(domain.length()>253||domain.endsWith(".local")||domain.endsWith(".localhost")||!domain.matches("(?i)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}"))){
                    setup.message("Use a domain like office.example.com, or leave it blank for private access.");return;
                }
                JSONObject body=json("provider",id,"arch",arch,"domain",domain);
                setup.send("Preparing instructions…","Couldn’t prepare this host. Check your choices and try again.",
                        c->setup.api.call(c,"setup/host",body),result->{
                            if(result.optString("script").trim().isEmpty()){setup.message("The office returned no install script.");return;}
                            instructions=result;setup.redraw(false);
                        });
            });
        }else{
            setup.hint(panel,"Instructions prepared for "+arch+". Review the script and the price in your provider’s account before installing.");
            instructions(panel,instructions.optJSONArray("steps"));
            setup.button(panel,"Review install script",true,this::review);
            link(panel,"vps".equals(id)?"Open installation guide":"Open provider console",instructions.optString("consoleURL",plan.optString("consoleURL")));
            setup.button(panel,"Connect an existing office",false,a.links::paste);
            setup.button(panel,"Change host settings",false,()->{instructions=null;setup.redraw(false);});
        }
        a.heading(panel,"When you’re done");
        setup.hint(panel,instructions==null?plan.optString("cleanup"):instructions.optString("cleanup",plan.optString("cleanup")));
    }

    private void review(){
        String script=instructions.optString("script");
        LinearLayout content=a.vertical();
        setup.hint(content,"Review before running on a server you control. Copying the script won’t run it.");
        setup.button(content,"Copy script",true,()->{
            ClipboardManager clipboard=a.getSystemService(ClipboardManager.class);
            if(clipboard==null){a.toast("Select the script to copy it.");return;}
            clipboard.setPrimaryClip(ClipData.newPlainText("Agency install script",script));
            a.toast("Script copied.");
        });
        TextView code=a.text(content,script,13,a.ink);
        code.setTypeface(Typeface.MONOSPACE);code.setTextIsSelectable(true);code.setSaveEnabled(false);
        AlertDialog dialog=a.dialog("Install script",content);
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
    }
}
