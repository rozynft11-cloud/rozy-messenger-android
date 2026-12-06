package com.rozy.messenger;

import android.content.Context;
import android.content.SharedPreferences;

import com.google.firebase.messaging.FirebaseMessaging;

import org.json.JSONObject;

/** Keeps the current installation's FCM token registered with the signed-in Rozygram account. */
public final class RozygramPushManager {
    private static final String PREFS = "rozygram_push";
    private static final String TOKEN_KEY = "fcm_token";

    private RozygramPushManager() {}

    public static void registerCurrentToken(Context context, String userId, String accessToken) {
        if (context == null || userId == null || accessToken == null
                || userId.isEmpty() || accessToken.isEmpty()) return;
        try {
            FirebaseMessaging.getInstance().getToken()
                    .addOnSuccessListener(token -> registerToken(context, userId, accessToken, token));
        } catch (Exception ignored) {
            // Push setup must never prevent the user from opening Rozygram.
        }
    }

    public static void onNewToken(Context context, String token) {
        if (context == null || token == null || token.trim().isEmpty()) return;
        saveToken(context, token);
        try {
            JSONObject session = SupabaseSessionStore.loadSession(context);
            if (session == null) return;
            JSONObject user = session.optJSONObject("user");
            String userId = user == null ? "" : user.optString("id", "");
            String accessToken = session.optString("access_token", "");
            if (!userId.isEmpty() && !accessToken.isEmpty()) {
                registerToken(context, userId, accessToken, token);
            }
        } catch (Exception ignored) {
            // The token is persisted and will be registered after the next sign-in.
        }
    }

    public static void unregisterCurrentToken(Context context, String accessToken) {
        if (context == null || accessToken == null || accessToken.isEmpty()) return;
        String token = getSavedToken(context);
        if (!token.isEmpty()) {
            removeToken(context, accessToken, token);
            return;
        }
        try {
            FirebaseMessaging.getInstance().getToken()
                    .addOnSuccessListener(value -> removeToken(context, accessToken, value));
        } catch (Exception ignored) {
            // Server-side token expiry and cleanup remain safe if this best-effort call fails.
        }
    }

    private static void registerToken(Context context, String userId, String accessToken, String token) {
        if (token == null || token.trim().isEmpty()) return;
        saveToken(context, token);
        SupabaseDeviceClient.registerAndroidToken(userId, accessToken, token,
                new SupabaseDeviceClient.Callback() {
                    @Override public void onSuccess() {}
                    @Override public void onError(String message, int statusCode) {
                        // Token registration is retried on the next app start/session restore.
                    }
                });
    }

    private static void removeToken(Context context, String accessToken, String token) {
        if (token == null || token.trim().isEmpty()) return;
        SupabaseDeviceClient.removeDeviceToken(accessToken, token,
                new SupabaseDeviceClient.Callback() {
                    @Override public void onSuccess() {
                        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                                .edit().remove(TOKEN_KEY).apply();
                    }
                    @Override public void onError(String message, int statusCode) {}
                });
    }

    private static void saveToken(Context context, String token) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString(TOKEN_KEY, token).apply();
    }

    private static String getSavedToken(Context context) {
        SharedPreferences preferences = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        return preferences.getString(TOKEN_KEY, "");
    }
}
