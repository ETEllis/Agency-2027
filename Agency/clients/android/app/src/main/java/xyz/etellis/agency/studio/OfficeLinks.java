package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.json;

import android.Manifest;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.view.WindowManager;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;

import org.json.JSONObject;

import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.Base64;

/** One-use, owner-approved links. A pasted link never carries an existing session. */
final class OfficeLinks {
    static final int LAN=24;
    private static final String PREFIX="agency://connect#";
    private final MainActivity a;
    private Runnable permission;
    private boolean working;
    OfficeLinks(MainActivity owner){a=owner;}

    static final class Invitation {
        final String origin,pin,ticket;
        Invitation(String url,String fingerprint,String oneTime){
            origin=url;pin=fingerprint;ticket=oneTime;
        }
    }
    private static boolean localAddress(String host){
        if(host==null||!host.matches("[0-9]{1,3}([.][0-9]{1,3}){3}"))return false;
        String[] bytes=host.split("[.]");
        for(String part:bytes)if(part.length()>1&&part.startsWith("0")||Integer.parseInt(part)>255)return false;
        int first=Integer.parseInt(bytes[0]),second=Integer.parseInt(bytes[1]);
        return first==10||first==100&&second>=64&&second<=127||first==172&&second>=16&&second<=31||first==192&&second==168;
    }
    static Invitation parse(String input) throws IOException {
        try{
            String host=hostedHost(input);
            if(!host.isEmpty())return new Invitation("https://"+host,"",new URI(input).getRawFragment().substring(5));
            if(input==null||!input.startsWith(PREFIX)||input.length()>4096)throw new IllegalArgumentException();
            String encoded=input.substring(PREFIX.length());
            if(!encoded.matches("[a-zA-Z0-9_-]+"))throw new IllegalArgumentException();
            byte[] data=Base64.getUrlDecoder().decode(encoded);
            if(!Base64.getUrlEncoder().withoutPadding().encodeToString(data).equals(encoded))throw new IllegalArgumentException();
            JSONObject object=new JSONObject(new String(data,StandardCharsets.UTF_8));
            String origin=object.getString("origin"),pin=object.getString("pin"),ticket=object.getString("ticket");
            URI url=new URI(origin);
            if(!"https".equals(url.getScheme())||!localAddress(url.getHost())||url.getRawUserInfo()!=null
                    ||!url.getRawPath().isEmpty()||url.getRawQuery()!=null||url.getRawFragment()!=null
                    ||url.getPort()<=0||url.getPort()>65535||!pin.matches("[0-9a-fA-F]{64}")
                    ||!ticket.matches("[A-Za-z0-9_-]{43}"))throw new IllegalArgumentException();
            return new Invitation(origin,pin,ticket);
        }catch(Exception invalid){
            // Do not chain parse errors containing the pasted invitation.
            throw new IOException("Paste a complete Agency device link.");
        }
    }
    // Public tickets require ordinary HTTPS certificate verification and a
    // direct claim with the named domain. Only private invitations carry pins.
    static String hostedHost(String input){
        if(input==null||input.length()>2048)return "";
        try{
            URI target=new URI(input);
            String host=target.getHost();
            if(!"https".equals(target.getScheme())||host==null||!host.equals(target.getRawAuthority())||
                    host.length()>253||!host.matches("(?i)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?[.])+[a-z]{2,63}")||
                    host.toLowerCase(java.util.Locale.ROOT).matches(".*[.](localhost|local|lan|home[.]arpa)")||
                    !"/".equals(target.getRawPath())||target.getRawQuery()!=null||
                    target.getRawFragment()==null||!target.getRawFragment().matches("pair=[A-Za-z0-9_-]{43}"))return "";
            return host;
        }catch(Exception invalid){return "";}
    }
    private boolean allowed(){
        return Build.VERSION.SDK_INT<37||a.checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK)==PackageManager.PERMISSION_GRANTED;
    }
    private void network(Runnable action){
        if(permission!=null||working)return;
        if(allowed()){action.run();return;}
        permission=action;
        a.requestPermissions(new String[]{Manifest.permission.ACCESS_LOCAL_NETWORK},LAN);
    }
    void permission(boolean granted){
        Runnable next=permission;permission=null;
        if(next==null)return;
        if(granted&&allowed())next.run();
        else a.toast("Allow Nearby devices to link offices on Wi-Fi.");
    }
    void forget(){permission=null;}
    void invite(){
        if(!a.owner()||a.client==null||!a.online||working)return;
        OfficeClient current=a.client;
        String address=current.publicOnly?"The link connects directly to "+current.origin+".":
                "Keep Agency open and both devices on the same Wi-Fi or private VPN.";
        a.confirm("Link my device?","This gives the other device owner access to your office. "+address+
                " The link expires in five minutes.","Create link",()->{
            if(current.publicOnly)issue(current);
            else network(()->issue(current));
        });
    }
    private void issue(OfficeClient current){
        if(a.client!=current||!a.owner()||!a.online||working)return;
        working=true;
        a.io.execute(()->{
            try{
                JSONObject body=json("name","My device","network",current.publicOnly?"public":null);
                JSONObject response=a.setup.api.call(current,"setup/invite",body);
                String link=response.getString(current.publicOnly?"webLink":"link");
                Invitation invitation=parse(link);
                if(current.publicOnly?!current.origin.equalsIgnoreCase(invitation.origin):invitation.pin.isEmpty())
                    throw new IOException("Invitation origin changed.");
                Instant expiry=Instant.parse(response.getString("expires"));
                a.ui.post(()->{
                    working=false;
                    if(!a.isDestroyed()&&a.client==current&&a.owner())share(link,invitation,expiry);
                });
            }catch(Exception e){
                a.ui.post(()->{working=false;if(a.client==current)a.toast("Couldn’t create a link. Check the office connection.");});
            }
        });
    }
    private void share(String link,Invitation invitation,Instant expires){
        if(!expires.isAfter(Instant.now())){a.toast("The link expired. Create another one.");return;}
        LinearLayout body=a.vertical();
        a.text(body,invitation.origin,15,a.ink);
        a.text(body,"Owner access. Share only with your own device, then choose Paste device link there. Leave this office open.",15,a.muted);
        a.label(body,"Expires at "+DateTimeFormatter.ofPattern("HH:mm:ss").withZone(ZoneId.systemDefault()).format(expires));
        AlertDialog dialog=a.dialog("Link my device",body);
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        a.button(body,"Share one-use link",true,()->{
            if(!expires.isAfter(Instant.now())){dialog.dismiss();a.toast("Link expired. Create another one.");return;}
            Intent target=new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT,link);
            try{a.startActivity(Intent.createChooser(target,"Send to your device"));dialog.dismiss();}
            catch(android.content.ActivityNotFoundException e){a.toast("No sharing app is available.");}
        });
    }
    void paste(){
        if(working)return;
        LinearLayout body=a.vertical();
        a.text(body,"On the other device, open Settings → Devices and access → Link my device. Use the same Wi-Fi or private VPN, or paste a one-time HTTPS link from your own server.",15,a.muted);
        EditText entry=a.secret(body,"Paste device link");
        CheckBox save=a.toggle(body,"Remember this office on this device",true);
        AlertDialog dialog=a.dialog("Connect another office",body);
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        dialog.setOnDismissListener(d->entry.setText(""));
        a.button(body,"Check link",true,()->{
            String input=a.value(entry);
            Invitation invitation;
            try{invitation=parse(input);}
            catch(IOException invalid){entry.setError(invalid.getMessage());return;}
            boolean remember=save.isChecked();
            OfficeClient prior=a.client;
            entry.setText("");dialog.dismiss();
            String detail="Connect to "+invitation.origin+" with owner access? Check this address with the other device before continuing.";
            if(prior!=null)detail+=" This replaces your current pairing here. Save any unsent drafts first.";
            if(invitation.pin.isEmpty())detail+=" Agency sends only the single-use ticket to this domain to claim the link.";
            a.confirm("Use this device link?",detail,"Connect",()->{
                if(invitation.pin.isEmpty())claim(invitation,remember,prior);
                else network(()->claim(invitation,remember,prior));
            });
        });
        if(a.client!=null)a.button(body,"Enter address and device token",false,()->{
            dialog.dismiss();a.confirm("Switch offices?","Save your drafts first. This device will disconnect from the current office.","Continue",a::enterOfficeAddress);
        });
    }
    private void claim(Invitation link,boolean remember,OfficeClient prior){
        if(a.client!=prior||working)return;
        working=true;
        a.io.execute(()->{
            try{
                boolean hosted=link.pin.isEmpty();
                OfficeClient exchange=new OfficeClient(link.origin,link.ticket,link.pin,hosted);
                if(!hosted&&!allowed())throw new IOException();
                JSONObject response=a.setup.api.call(exchange,"setup/claim",json("ticket",link.ticket));
                OfficeClient authorized=new OfficeClient(link.origin,response.getString("token"),link.pin,hosted);
                a.ui.post(()->{
                    working=false;
                    if(a.client==prior&&!a.isDestroyed())a.linkOffice(authorized,remember);
                });
            }catch(Exception e){
                a.ui.post(()->{working=false;if(!a.isDestroyed())a.toast(link.pin.isEmpty()?"Hosted link unavailable. Check the domain or request a fresh link.":
                        "Link unavailable. Check Wi-Fi or VPN, or create another link.");});
            }
        });
    }
}
