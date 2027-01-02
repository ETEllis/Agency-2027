package xyz.etellis.agency.studio;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509TrustManager;

/** Single-origin Studio adapter with no automatic mutation retries. */
final class OfficeClient {
    static class Failure extends IOException {
        final int status;
        Failure(int status, String message) { super(message); this.status = status; }
    }

    final String origin;
    final boolean publicOnly;
    private final String token, pin;
    private final SSLSocketFactory tls;
    private String etag;
    private final LinkedHashMap<String,String> uncertain = new LinkedHashMap<>();

    OfficeClient(String raw, String secret, String fingerprint) throws Exception {
        this(raw,secret,fingerprint,false);
    }
    OfficeClient(String raw, String secret, String fingerprint, boolean publicOnly) throws Exception {
        URI address = new URI(raw.trim());
        this.publicOnly=publicOnly;
        String host = address.getHost();
        if (host == null || host.isEmpty() || address.getUserInfo() != null || address.getQuery() != null
                || address.getFragment() != null || (!address.getPath().isEmpty() && !address.getPath().equals("/"))
                || address.getPort() == 0 || address.getPort() > 65535) {
            throw new IOException("Enter the office origin without a path, credentials or query.");
        }
        boolean secure = "https".equals(address.getScheme());
        if (!secure && !("http".equals(address.getScheme()) && ("127.0.0.1".equals(host) || "localhost".equals(host)))) {
            throw new IOException("Remote offices require HTTPS.");
        }
        token = secret.trim();
        if (!token.matches("[!-~]{32,2048}")) throw new IOException("Enter the device token supplied by the host.");
        origin = address.getScheme()+"://"+address.getRawAuthority();
        pin = fingerprint.replaceAll("[:\\s]", "").toLowerCase(Locale.ROOT);
        if (!pin.isEmpty() && (!secure || !pin.matches("[0-9a-f]{64}"))) {
            throw new IOException("For private HTTPS, verify the host’s SHA-256 certificate fingerprint.");
        }
        if(publicOnly&&(!secure||!pin.isEmpty()||!host.equals(address.getRawAuthority())))
            throw new IOException("Hosted links require a trusted HTTPS domain.");
        tls = pin.isEmpty() ? null : pinned(pin);
    }

    // A public one-use link grants no permission to connect to a private host.
    // Recheck on every request and after a remembered office is restored.
    static boolean publicAddress(InetAddress address){
        if(address.isLoopbackAddress()||address.isAnyLocalAddress()||address.isSiteLocalAddress()||
                address.isLinkLocalAddress()||address.isMulticastAddress())return false;
        byte[] bytes=address.getAddress();
        if(bytes.length==16)return (bytes[0]&0xfe)!=0xfc;
        if(bytes.length!=4)return false;
        int first=bytes[0]&255,second=bytes[1]&255;
        return first>0&&first<224&&!(first==100&&second>=64&&second<=127);
    }
    private void verifyPublicOffice()throws IOException{
        String host=URI.create(origin).getHost().toLowerCase(Locale.ROOT);
        if(!host.contains(".")||host.endsWith(".local")||host.endsWith(".lan")||host.endsWith(".home.arpa")||host.endsWith(".localhost"))
            throw new IOException("Use a pinned invitation for a private office.");
        InetAddress[] addresses=InetAddress.getAllByName(host);
        if(addresses.length==0)throw new IOException("Office address unavailable.");
        for(InetAddress address:addresses)if(!publicAddress(address))
            throw new IOException("Use a pinned invitation for a private office.");
    }
    static String digest(byte[] bytes) throws Exception {
        byte[] hash = MessageDigest.getInstance("SHA-256").digest(bytes);
        StringBuilder out = new StringBuilder();
        for (byte b : hash) out.append(String.format(Locale.ROOT,"%02x",b & 255));
        return out.toString();
    }

    private static SSLSocketFactory pinned(String expected) throws Exception {
        // The fingerprint comes from the owner's separate pairing channel.
        // Preserve HTTPS hostname verification. No process-wide trust changes.
        SSLContext context = SSLContext.getInstance("TLS");
        X509TrustManager policy = new X509TrustManager() {
            @Override public void checkServerTrusted(X509Certificate[] chain,String authType) throws CertificateException {
                if (chain == null || chain.length == 0) throw new CertificateException("No office certificate.");
                X509Certificate leaf = chain[0];
                try {
                    leaf.checkValidity();
                    if (!digest(leaf.getEncoded()).equals(expected)) throw new CertificateException("The office fingerprint changed.");
                    KeyStore anchor = KeyStore.getInstance(KeyStore.getDefaultType());
                    anchor.load(null,null);
                    anchor.setCertificateEntry("office",leaf);
                    TrustManagerFactory checks = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
                    checks.init(anchor);
                    for (TrustManager check: checks.getTrustManagers()) {
                        if (check instanceof X509TrustManager) {
                            ((X509TrustManager) check).checkServerTrusted(chain,authType);
                            return;
                        }
                    }
                    throw new CertificateException("No certificate validator available.");
                } catch (Exception e) { throw new CertificateException("Unable to verify the pinned office certificate.",e); }
            }
            @Override public void checkClientTrusted(X509Certificate[] chain,String authType) throws CertificateException {
                throw new CertificateException("Unexpected client certificate.");
            }
            @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
        };
        context.init(null,new TrustManager[]{policy},new SecureRandom());
        return context.getSocketFactory();
    }

    private static final String ALIAS = "xyz.etellis.agency.studio.device";
    private static SharedPreferences prefs(Context ctx) {
        return ctx.getSharedPreferences("pairing",Context.MODE_PRIVATE);
    }
    private static SecretKey key(boolean create) throws Exception {
        KeyStore storage = KeyStore.getInstance("AndroidKeyStore");
        storage.load(null);
        if (storage.containsAlias(ALIAS)) return (SecretKey)storage.getKey(ALIAS,null);
        if (!create) throw new IOException("Pair this device again.");
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
        return generator.generateKey();
    }
    void remember(Context ctx) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE,key(true));
        String value = json("origin",origin,"pin",pin,"token",token,"publicOnly",publicOnly).toString();
        String iv = Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP);
        String encrypted = Base64.encodeToString(cipher.doFinal(value.getBytes(StandardCharsets.UTF_8)),Base64.NO_WRAP);
        if (!prefs(ctx).edit().putString("iv",iv).putString("office",encrypted).commit()) {
            throw new IOException("Device pairing could not be saved.");
        }
    }
    static OfficeClient restore(Context ctx) throws Exception {
        String iv = prefs(ctx).getString("iv",null);
        String record = prefs(ctx).getString("office",null);
        if (iv == null || record == null) return null;
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE,key(false),new GCMParameterSpec(128,Base64.decode(iv,Base64.DEFAULT)));
        JSONObject value = new JSONObject(new String(cipher.doFinal(Base64.decode(record,Base64.DEFAULT)),StandardCharsets.UTF_8));
        return new OfficeClient(value.getString("origin"),value.getString("token"),value.getString("pin"),value.optBoolean("publicOnly"));
    }
    static void forget(Context ctx) { prefs(ctx).edit().clear().apply(); }

    static JSONObject json(Object... pairs) {
        JSONObject o = new JSONObject();
        try { for (int i=0;i<pairs.length;i+=2) o.put((String)pairs[i],pairs[i+1]); }
        catch (JSONException e) { throw new IllegalArgumentException("Invalid field value."); }
        return o;
    }
    static List<JSONObject> items(JSONObject object,String field) {
        ArrayList<JSONObject> values = new ArrayList<>();
        JSONArray array = object==null ? null : object.optJSONArray(field);
        if (array != null) for (int i=0;i<array.length();i++) {
            JSONObject x = array.optJSONObject(i);
            if (x != null) values.add(x);
        }
        return values;
    }
    static JSONObject item(JSONObject object,String field,String id) {
        for (JSONObject x:items(object,field)) if (x.optString("id").equals(id)) return x;
        return null;
    }
    static String joined(JSONArray array) {
        List<String> values = new ArrayList<>();
        if (array != null) for (int i=0;i<array.length();i++) values.add(array.optString(i));
        return String.join(" · ",values);
    }
    static String component(String id) throws IOException {
        if (!id.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,191}")) throw new IOException("Invalid office identifier.");
        return id;
    }
    interface AccessCheck { void verify() throws IOException; }
    private volatile AccessCheck access;
    void checkBeforeConnecting(AccessCheck check) { access=check; }

    private HttpURLConnection open(String path,JSONObject body,String id) throws IOException {
        AccessCheck check=access;
        if(check!=null)check.verify();
        if (path.startsWith("/") || path.contains("..")) throw new IOException("Invalid endpoint.");
        if (path.equals("setup/understand") && !origin.startsWith("http://127.0.0.1:"))
            throw new IOException("Field notes require this device’s office.");
        if(publicOnly)verifyPublicOffice();
        URL target=new URL(origin+"/api/"+path);
        boolean direct=publicOnly||origin.startsWith("http://127.0.0.1:");
        HttpURLConnection c = (HttpURLConnection)(direct?target.openConnection(java.net.Proxy.NO_PROXY):target.openConnection());
        if (tls != null) ((HttpsURLConnection)c).setSSLSocketFactory(tls);
        c.setConnectTimeout(10000);
        c.setReadTimeout(path.equals("voice/turn") || path.equals("setup/understand") || path.equals("voice/speak") ? 190000 : 35000);
        c.setUseCaches(false);
        c.setInstanceFollowRedirects(false);
        c.setRequestProperty("Authorization","Bearer "+token);
        c.setRequestProperty("Accept",path.equals("voice/turn") ? "text/event-stream" : "*/*");
        if (id != null) c.setRequestProperty("Idempotency-Key",id);
        if (body != null) {
            c.setDoOutput(true);
            c.setRequestMethod("POST");
            c.setRequestProperty("Content-Type","application/json");
            byte[] bytes = body.toString().getBytes(StandardCharsets.UTF_8);
            c.setFixedLengthStreamingMode(bytes.length);
            try (OutputStream out = c.getOutputStream()) { out.write(bytes); }
            catch (IOException e) { c.disconnect();throw e; }
        }
        return c;
    }
    private static byte[] bytes(InputStream input,int maximum) throws IOException {
        if (input == null) return new byte[0];
        try (InputStream stream = input; ByteArrayOutputStream buffer = new ByteArrayOutputStream()) {
            byte[] packet = new byte[8192];
            int size;
            while ((size=stream.read(packet)) != -1) {
                if (buffer.size()+size > maximum) throw new IOException("This file is too large for a mobile preview.");
                buffer.write(packet,0,size);
            }
            return buffer.toByteArray();
        }
    }
    private static void requireOK(HttpURLConnection c) throws IOException {
        int code = c.getResponseCode();
        if (code == 200) return;
        String message = "Office returned HTTP "+code;
        try {
            message = new JSONObject(new String(bytes(c.getErrorStream(),65536),StandardCharsets.UTF_8)).optString("error",message);
        } catch (JSONException ignored) {}
        throw new Failure(code,message);
    }
    byte[] raw(String path,JSONObject body,String key) throws Exception {
        HttpURLConnection c = open(path,body,key);
        try { requireOK(c);return bytes(c.getInputStream(),16*1024*1024); }
        finally { c.disconnect(); }
    }
    JSONObject request(String path,JSONObject body) throws Exception {
        return new JSONObject(new String(raw(path,body,null),StandardCharsets.UTF_8));
    }
    synchronized JSONObject state(boolean force) throws Exception {
        HttpURLConnection c = open("state",null,null);
        try {
            if (etag != null && !force) c.setRequestProperty("If-None-Match",etag);
            if(c.getResponseCode()==304) return null;
            requireOK(c);
            JSONObject next = new JSONObject(new String(bytes(c.getInputStream(),32*1024*1024),StandardCharsets.UTF_8));
            if(next.getInt("version")!=1) throw new IOException("This client requires Studio protocol 1.");
            etag = c.getHeaderField("ETag");
            return next;
        } finally { c.disconnect(); }
    }
    JSONObject action(JSONObject body) throws Exception {
        String signature = digest(body.toString().getBytes(StandardCharsets.UTF_8));
        String id = uncertain.get(signature);
        if (id==null) id = UUID.randomUUID().toString();
        try {
            JSONObject reply = new JSONObject(new String(raw("action",body,id),StandardCharsets.UTF_8));
            uncertain.remove(signature);
            return reply;
        } catch (Failure e) { throw e; }
        catch (IOException | JSONException e) {
            uncertain.put(signature,id);
            throw new IOException("Confirmation interrupted. Check the ledger before resubmitting. No automatic retry was sent.");
        }
    }
    byte[] artifact(JSONObject file) throws Exception {
        byte[] bytes = raw("artifacts/"+component(file.getString("id")),null,null);
        if (bytes.length!=file.getLong("size") || !digest(bytes).equalsIgnoreCase(file.getString("sha256"))) {
            throw new IOException("File digest or size does not match the ledger.");
        }
        return bytes;
    }

    interface VoiceHandler { void receive(JSONObject input); }
    static final class Stream {
        private final AtomicReference<HttpURLConnection> socket = new AtomicReference<>();
        private final AtomicBoolean stopped = new AtomicBoolean();
        void interrupt() {
            stopped.set(true);
            HttpURLConnection c = socket.getAndSet(null);
            if(c!=null) c.disconnect();
        }
    }
    String localTranscript(byte[] pcm,Stream stream)throws Exception{
        if(!origin.startsWith("http://127.0.0.1:")||publicOnly||pcm.length<320||pcm.length>960000||pcm.length%2!=0)
            throw new IOException("The local microphone route is unavailable.");
        if(stream.stopped.get())return "";
        HttpURLConnection connection=open("voice/transcribe?provider=local",null,null);
        stream.socket.set(connection);
        try{
            if(stream.stopped.get())return "";
            connection.setReadTimeout(190000);
            connection.setDoOutput(true);
            connection.setRequestMethod("POST");
            connection.setRequestProperty("Content-Type","audio/pcm");
            connection.setFixedLengthStreamingMode(pcm.length);
            try(OutputStream bytes=connection.getOutputStream()){bytes.write(pcm);}
            requireOK(connection);
            return new JSONObject(new String(bytes(connection.getInputStream(),1<<20),StandardCharsets.UTF_8)).optString("text").trim();
        }finally{stream.socket.set(null);connection.disconnect();}
    }

    void voice(JSONObject body,Stream stream,VoiceHandler handler) throws Exception {
        if(stream.stopped.get()) return;
        HttpURLConnection c = open("voice/turn",body,null);
        stream.socket.set(c);
        try {
            if(stream.stopped.get()) return;
            requireOK(c);
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(c.getInputStream(),StandardCharsets.UTF_8))) {
                String line;
                while(!stream.stopped.get() && (line=reader.readLine())!=null) {
                    if(!line.startsWith("data:")) continue;
                    JSONObject event = new JSONObject(line.substring(5));
                    if(!event.optString("room").equals(body.optString("room"))
                            || !event.optString("session").equals(body.optString("session"))
                            || !event.optString("job").equals(body.optString("job"))) {
                        throw new IOException("Director reply context changed.");
                    }
                    handler.receive(event);
                    String kind=event.optString("kind");
                    if(kind.equals("stale")||kind.equals("done")) return;
                }
                if(!stream.stopped.get()) throw new IOException("Response interrupted. Review the transcript.");
            }
        } finally { stream.socket.compareAndSet(c,null);c.disconnect(); }
    }
}
