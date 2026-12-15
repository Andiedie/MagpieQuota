package fun.ssoo.quotapace;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

final class Vault {
    private static final String KEY = "QuotaPace.v1";

    private static SharedPreferences prefs(Context c) { return c.getSharedPreferences("vault", 0); }

    private static SecretKey key() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        SecretKey key = (SecretKey) store.getKey(KEY, null);
        if (key != null) return key;
        KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        gen.init(new KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return gen.generateKey();
    }

    static Store read(Context c) {
        SharedPreferences p = prefs(c);
        if (!p.contains("data")) return new Store();
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            byte[] iv = Base64.decode(p.getString("iv", ""), Base64.NO_WRAP);
            cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, iv));
            byte[] data = cipher.doFinal(Base64.decode(p.getString("data", ""), Base64.NO_WRAP));
            return Quota.JSON.fromJson(new String(data, StandardCharsets.UTF_8), Store.class);
        } catch (Exception e) {
            Store empty = new Store();
            empty.message = "本机密钥不可用，请解锁设备或重新连接";
            return empty;
        }
    }

    static void write(Context c, Store state) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key());
        byte[] data = cipher.doFinal(Quota.JSON.toJson(state).getBytes(StandardCharsets.UTF_8));
        if (!prefs(c).edit().putString("iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP))
                .putString("data", Base64.encodeToString(data, Base64.NO_WRAP)).commit())
            throw new java.io.IOException();
    }

    // Serialize deletion with the next connection on the background queue.
    @android.annotation.SuppressLint("ApplySharedPref")
    static void clear(Context c) {
        prefs(c).edit().clear().commit();
        try {
            KeyStore store = KeyStore.getInstance("AndroidKeyStore");
            store.load(null);
            store.deleteEntry(KEY);
        } catch (Exception ignored) { /* The ciphertext has already been removed. */ }
    }
}
