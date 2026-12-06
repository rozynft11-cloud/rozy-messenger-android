package org.telegram.messenger.rozygram;

import android.os.Handler;
import android.os.Looper;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.TimeZone;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Authenticated device registration and presence requests for Rozygram.
 *
 * The caller supplies the current Supabase user ID and access token. Database
 * RLS policies remain authoritative; this class never uses a service-role key.
 */
public final class SupabaseDeviceClient {

    private static final String SUPABASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final int CONNECT_TIMEOUT_MS = 15000;
    private static final int READ_TIMEOUT_MS = 20000;

    private static final ExecutorService EXECUTOR = Executors.newFixedThreadPool(2);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SupabaseDeviceClient() {
    }

    public interface Callback {
        void onSuccess();
        void onError(String message, int statusCode);
    }

    /** Registers or refreshes the current Android push token for this account. */
    public static void registerAndroidToken(String userId, String accessToken,
                                            String fcmToken, Callback callback) {
        if (!isUuid(userId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        String token = fcmToken == null ? "" : fcmToken.trim();
        if (token.isEmpty() || token.length() > 4096) {
            deliverError(callback, "The push notification token is invalid", 0);
            return;
        }

        JSONObject body = new JSONObject();
        try {
            body.put("user_id", userId);
            body.put("token", token);
            body.put("platform", "android");
        } catch (Exception e) {
            deliverError(callback, "Could not prepare device registration", 0);
            return;
        }

        request("POST", "/rest/v1/device_tokens?on_conflict=token", body,
                accessToken, true, callback);
    }

    /** Removes this device token on sign-out; the server enforces ownership through RLS. */
    public static void removeDeviceToken(String accessToken, String fcmToken,
                                         Callback callback) {
        if (!isValidToken(accessToken)) {
            deliverError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        String token = fcmToken == null ? "" : fcmToken.trim();
        if (token.isEmpty() || token.length() > 4096) {
            deliverError(callback, "The push notification token is invalid", 0);
            return;
        }
        try {
            String encoded = URLEncoder.encode(token, "UTF-8");
            request("DELETE", "/rest/v1/device_tokens?token=eq." + encoded,
                    null, accessToken, false, callback);
        } catch (Exception e) {
            deliverError(callback, "Could not prepare device removal", 0);
        }
    }

    /** Updates the signed-in profile's last-seen timestamp using server time. */
    public static void updateLastSeen(String userId, String accessToken, Callback callback) {
        if (!isUuid(userId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        JSONObject body = new JSONObject();
        try {
            SimpleDateFormat format = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US);
            format.setTimeZone(TimeZone.getTimeZone("UTC"));
            body.put("last_seen_at", format.format(new Date()));
        } catch (Exception e) {
            deliverError(callback, "Could not prepare presence update", 0);
            return;
        }
        request("PATCH", "/rest/v1/profiles?id=eq." + userId,
                body, accessToken, false, callback);
    }

    private static boolean isUuid(String value) {
        return value != null && value.matches(
                "(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$");
    }

    private static boolean isValidToken(String value) {
        return value != null && !value.trim().isEmpty();
    }

    private static void request(String method, String path, JSONObject body,
                                String accessToken, boolean upsert, Callback callback) {
        EXECUTOR.execute(() -> {
            HttpURLConnection connection = null;
            try {
                URL url = new URL(SUPABASE_URL + path);
                connection = (HttpURLConnection) url.openConnection();
                connection.setRequestMethod(method);
                connection.setConnectTimeout(CONNECT_TIMEOUT_MS);
                connection.setReadTimeout(READ_TIMEOUT_MS);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                connection.setRequestProperty("Accept", "application/json");
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                if (upsert) {
                    connection.setRequestProperty("Prefer", "resolution=merge-duplicates,return=minimal");
                }
                if (body != null) {
                    connection.setDoOutput(true);
                    byte[] bytes = body.toString().getBytes(StandardCharsets.UTF_8);
                    try (OutputStream output = connection.getOutputStream()) {
                        output.write(bytes);
                    }
                }

                int status = connection.getResponseCode();
                InputStream stream = status >= 200 && status < 300
                        ? connection.getInputStream() : connection.getErrorStream();
                String responseText = readFully(stream);
                if (status >= 200 && status < 300) {
                    if (callback != null) {
                        MAIN.post(callback::onSuccess);
                    }
                } else {
                    JSONObject error = responseText.isEmpty()
                            ? new JSONObject() : new JSONObject(responseText);
                    String message = error.optString("message",
                            error.optString("details", "Rozygram device request failed"));
                    deliverError(callback, message, status);
                }
            } catch (Exception e) {
                deliverError(callback, e.getMessage() == null
                        ? "Network request failed" : e.getMessage(), 0);
            } finally {
                if (connection != null) {
                    connection.disconnect();
                }
            }
        });
    }

    private static String readFully(InputStream stream) throws Exception {
        if (stream == null) {
            return "";
        }
        StringBuilder result = new StringBuilder();
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(stream, StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                result.append(line);
            }
        }
        return result.toString();
    }

    private static void deliverError(Callback callback, String message, int statusCode) {
        if (callback != null) {
            String safeMessage = message == null ? "Unknown error" : message;
            MAIN.post(() -> callback.onError(safeMessage, statusCode));
        }
    }
}
