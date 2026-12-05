package org.telegram.messenger.rozygram;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.SecureRandom;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Stores a Supabase session encrypted with an AES key held by Android Keystore.
 *
 * The access and refresh tokens are never written to preferences in plaintext.
 * Call saveSession only after a successful Supabase sign-in or sign-up response.
 */
public final class SupabaseSessionStore {

    private static final String PREFERENCES = "rozygram_secure_session";
    private static final String SESSION_KEY = "encrypted_session";
    private static final String KEY_ALIAS = "rozygram_supabase_session_key";
    private static final String ANDROID_KEY_STORE = "AndroidKeyStore";
    private static final String TRANSFORMATION = "AES/GCM/NoPadding";
    private static final int GCM_TAG_LENGTH_BITS = 128;

    private SupabaseSessionStore() {
    }

    /**
     * Saves the complete Supabase auth response, including access_token and refresh_token.
     */
    public static synchronized void saveSession(Context context, JSONObject session)
            throws Exception {
        if (context == null || session == null) {
            throw new IllegalArgumentException("Context and session are required");
        }
        if (session.optString("access_token").isEmpty()
                || session.optString("refresh_token").isEmpty()) {
            throw new IllegalArgumentException("Supabase response does not contain a complete session");
        }

        Cipher cipher = Cipher.getInstance(TRANSFORMATION);
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey());
        byte[] encrypted = cipher.doFinal(session.toString().getBytes(StandardCharsets.UTF_8));

        JSONObject envelope = new JSONObject();
        envelope.put("iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP));
        envelope.put("ciphertext", Base64.encodeToString(encrypted, Base64.NO_WRAP));

        preferences(context).edit()
                .putString(SESSION_KEY, envelope.toString())
                .apply();
    }

    /**
     * Returns the decrypted Supabase session, or null when no session is stored.
     */
    public static synchronized JSONObject loadSession(Context context) throws Exception {
        if (context == null) {
            throw new IllegalArgumentException("Context is required");
        }

        String stored = preferences(context).getString(SESSION_KEY, null);
        if (stored == null || stored.isEmpty()) {
            return null;
        }

        JSONObject envelope = new JSONObject(stored);
        byte[] iv = Base64.decode(envelope.getString("iv"), Base64.NO_WRAP);
        byte[] encrypted = Base64.decode(envelope.getString("ciphertext"), Base64.NO_WRAP);

        Cipher cipher = Cipher.getInstance(TRANSFORMATION);
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateSecretKey(),
                new GCMParameterSpec(GCM_TAG_LENGTH_BITS, iv));
        byte[] plaintext = cipher.doFinal(encrypted);
        return new JSONObject(new String(plaintext, StandardCharsets.UTF_8));
    }

    public static synchronized void clearSession(Context context) {
        if (context == null) {
            return;
        }
        preferences(context).edit().remove(SESSION_KEY).apply();
    }

    private static SharedPreferences preferences(Context context) {
        return context.getApplicationContext()
                .getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE);
    }

    private static SecretKey getOrCreateSecretKey() throws Exception {
        KeyStore keyStore = KeyStore.getInstance(ANDROID_KEY_STORE);
        keyStore.load(null);

        java.security.Key existingKey = keyStore.getKey(KEY_ALIAS, null);
        if (existingKey instanceof SecretKey) {
            return (SecretKey) existingKey;
        }

        KeyGenerator keyGenerator = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEY_STORE);
        keyGenerator.init(new KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build());
        return keyGenerator.generateKey();
    }
}
