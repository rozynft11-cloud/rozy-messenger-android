package org.telegram.messenger.rozygram;

import android.os.Handler;
import android.os.Looper;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * REST client for the user's Rozygram block list.
 *
 * The database's RLS policies enforce that a user can only manage rows where
 * blocker_id equals auth.uid(). No service-role credential is used here.
 */
public final class SupabaseBlockClient {

    private static final String SUPABASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final int CONNECT_TIMEOUT_MS = 15000;
    private static final int READ_TIMEOUT_MS = 20000;

    private static final ExecutorService EXECUTOR = Executors.newFixedThreadPool(2);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SupabaseBlockClient() {
    }

    public interface Callback {
        void onSuccess(JSONArray data);
        void onError(String message, int statusCode);
    }

    /** Returns the current user's blocked user IDs and block timestamps. */
    public static void getBlockedUsers(String userId, String accessToken, Callback callback) {
        if (!isUuid(userId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        String path = "/rest/v1/user_blocks"
                + "?select=blocker_id,blocked_id,created_at"
                + "&blocker_id=eq." + userId
                + "&order=created_at.desc";
        request("GET", path, null, accessToken, callback);
    }

    /** Blocks another user. Blocking oneself is rejected locally. */
    public static void blockUser(String userId, String blockedUserId,
                                 String accessToken, Callback callback) {
        if (!isUuid(userId) || !isUuid(blockedUserId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid user and Rozygram session are required", 0);
            return;
        }
        if (userId.equalsIgnoreCase(blockedUserId)) {
            deliverError(callback, "You cannot block your own account", 0);
            return;
        }

        JSONObject body = new JSONObject();
        try {
            body.put("blocker_id", userId);
            body.put("blocked_id", blockedUserId);
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare block request", 0);
            return;
        }
        request("POST", "/rest/v1/user_blocks?on_conflict=blocker_id,blocked_id",
                body, accessToken, callback);
    }

    /** Removes a block created by the current user. */
    public static void unblockUser(String userId, String blockedUserId,
                                   String accessToken, Callback callback) {
        if (!isUuid(userId) || !isUuid(blockedUserId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid user and Rozygram session are required", 0);
            return;
        }
        if (userId.equalsIgnoreCase(blockedUserId)) {
            deliverError(callback, "Invalid blocked user", 0);
            return;
        }
        String path = "/rest/v1/user_blocks?blocker_id=eq." + userId
                + "&blocked_id=eq." + blockedUserId;
        request("DELETE", path, null, accessToken, callback);
    }

    private static void request(String method, String path, JSONObject body,
                                String accessToken, Callback callback) {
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

                if ("POST".equals(method)) {
                    connection.setRequestProperty("Prefer", "resolution=ignore-duplicates,return=representation");
                } else if ("DELETE".equals(method)) {
                    connection.setRequestProperty("Prefer", "return=representation");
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
                    JSONArray result = responseText == null || responseText.trim().isEmpty()
                            ? new JSONArray() : new JSONArray(responseText);
                    if (callback != null) {
                        MAIN.post(() -> callback.onSuccess(result));
                    }
                } else {
                    JSONObject error = responseText == null || responseText.trim().isEmpty()
                            ? new JSONObject() : new JSONObject(responseText);
                    String message = error.optString("message",
                            error.optString("details", "Rozygram block-list request failed"));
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

    private static boolean isUuid(String value) {
        return value != null && value.matches(
                "(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    }

    private static boolean isValidToken(String token) {
        return token != null && !token.trim().isEmpty();
    }

    private static void deliverError(Callback callback, String message, int statusCode) {
        if (callback != null) {
            String safeMessage = message == null ? "Unknown error" : message;
            MAIN.post(() -> callback.onError(safeMessage, statusCode));
        }
    }
}
