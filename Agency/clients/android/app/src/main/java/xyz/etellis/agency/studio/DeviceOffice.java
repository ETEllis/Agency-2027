package xyz.etellis.agency.studio;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import org.json.JSONObject;
import java.io.File;
import java.io.IOException;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** An authenticated office inside the app, available before pairing a second device. */
final class DeviceOffice {
    interface Started { void accept(String baseURL, String token); }
    private static final String ALIAS="xyz.etellis.agency.studio.device-office";
    private static final Executor queue=Executors.newSingleThreadExecutor();
    private static native String openNative(String directory, String master);
    private DeviceOffice() {}

    static void start(Activity activity, Started callback) {
        if ("robolectric".equalsIgnoreCase(Build.FINGERPRINT)) {
            callback.accept("", "");
            return;
        }
        Context app = activity.getApplicationContext();
        queue.execute(() -> {
            String url="", token="";
            try {
                System.loadLibrary("agencyoffice");
                File root=new File(app.getNoBackupFilesDir(),"office");
                String result=openNative(root.getCanonicalPath(),master(app));
                JSONObject info=new JSONObject(result);
                String origin=info.getString("origin"), key=info.getString("token");
                if (origin.matches("http://127[.]0[.]0[.]1:[0-9]{1,5}") && key.length()>=32) {
                    url=origin; token=key;
                }
            } catch (Exception | LinkageError ignored) {
                // Leave device linking available if this ABI or secure storage is unavailable.
            }
            String host=url, access=token;
            activity.runOnUiThread(() -> {
                if (!activity.isFinishing() && !activity.isDestroyed()) callback.accept(host,access);
            });
        });
    }
    private static String master(Context context) throws Exception {
        KeyStore vault=KeyStore.getInstance("AndroidKeyStore");
        vault.load(null);
        SharedPreferences storage=context.getSharedPreferences("office-storage",Context.MODE_PRIVATE);
        String record=storage.getString("box",null);
        if (!vault.containsAlias(ALIAS)) {
            if (record!=null) throw new IOException("Keystore inaccessible");
            KeyGenerator generator=KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
            generator.generateKey();
        }
        SecretKey kek=(SecretKey)vault.getKey(ALIAS,null);
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        byte[] value;
        if (record==null) {
            value=new byte[32]; new SecureRandom().nextBytes(value);
            cipher.init(Cipher.ENCRYPT_MODE,kek);
            byte[] encrypted=cipher.doFinal(value);
            if (!storage.edit().putString("box", Base64.encodeToString(encrypted,Base64.NO_WRAP))
                .putString("iv",Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP)).commit()) {
                Arrays.fill(value,(byte)0);
                throw new IOException("Couldn’t initialize this phone’s key");
            }
        } else {
            byte[] iv=Base64.decode(storage.getString("iv",""),Base64.NO_WRAP);
            cipher.init(Cipher.DECRYPT_MODE,kek,new GCMParameterSpec(128,iv));
            value=cipher.doFinal(Base64.decode(record,Base64.NO_WRAP));
        }
        try { return Base64.encodeToString(value,Base64.NO_WRAP); }
        finally { Arrays.fill(value,(byte)0); }
    }
}
