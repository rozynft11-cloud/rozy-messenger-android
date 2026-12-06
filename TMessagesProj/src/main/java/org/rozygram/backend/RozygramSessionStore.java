package org.rozygram.backend;

import android.content.Context;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import org.json.JSONObject;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Encrypted local session storage backed by Android Keystore. */
public final class RozygramSessionStore {
    private static final String ALIAS = "rozygram.session.aes.v1";
    private static final String PREFS = "rozygram_secure_session";
    private static final String ENTRY = "encrypted_session";
    private RozygramSessionStore() {}

    public static synchronized void save(Context context, String access, String refresh, String userId) throws Exception {
        if (context == null || access == null || access.isEmpty()) throw new IllegalArgumentException("Invalid session");
        JSONObject session = new JSONObject();
        session.put("access_token", access);
        session.put("refresh_token", refresh == null ? "" : refresh);
        session.put("user_id", userId == null ? "" : userId);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key());
        byte[] ciphertext = cipher.doFinal(session.toString().getBytes(StandardCharsets.UTF_8));
        JSONObject envelope = new JSONObject();
        envelope.put("iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP));
        envelope.put("data", Base64.encodeToString(ciphertext, Base64.NO_WRAP));
        if (!context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString(ENTRY, envelope.toString()).commit()) {
            throw new IllegalStateException("Session storage failed");
        }
    }

    public static synchronized JSONObject load(Context context) throws Exception {
        if (context == null) return null;
        String raw = context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(ENTRY, null);
        if (raw == null) return null;
        JSONObject envelope = new JSONObject(raw);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(),
                new GCMParameterSpec(128, Base64.decode(envelope.getString("iv"), Base64.NO_WRAP)));
        byte[] plain = cipher.doFinal(Base64.decode(envelope.getString("data"), Base64.NO_WRAP));
        return new JSONObject(new String(plain, StandardCharsets.UTF_8));
    }

    public static synchronized void clear(Context context) {
        if (context != null) context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().remove(ENTRY).apply();
    }

    private static SecretKey key() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        java.security.Key existing = store.getKey(ALIAS, null);
        if (existing instanceof SecretKey) return (SecretKey) existing;
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true).build());
        return generator.generateKey();
    }
}
