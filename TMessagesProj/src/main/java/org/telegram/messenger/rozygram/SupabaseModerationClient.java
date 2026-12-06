package org.telegram.messenger.rozygram;

import android.os.Handler;
import android.os.Looper;

import org.json.JSONObject;
import org.json.JSONArray;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** User-controlled block list operations protected by Supabase RLS. */
public final class SupabaseModerationClient {
    private static final String SUPABASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final ExecutorService EXECUTOR = Executors.newSingleThreadExecutor();
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SupabaseModerationClient() { }

    public interface Callback {
        void onComplete(boolean success, String message, int statusCode);
    }

    public interface UsersCallback {
        void onSuccess(JSONArray users);
        void onError(String message, int statusCode);
    }

    public static void getBlockedUsers(String userId, String accessToken, UsersCallback callback) {
        if (!isUuid(userId) || !isToken(accessToken)) {
            deliverUsersError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        EXECUTOR.execute(() -> {
            HttpURLConnection connection = null;
            try {
                connection = (HttpURLConnection) new URL(SUPABASE_URL
                        + "/rest/v1/user_blocks?select=blocked_id,created_at&blocker_id=eq." + userId + "&order=created_at.desc").openConnection();
                connection.setRequestMethod("GET");
                connection.setConnectTimeout(15000);
                connection.setReadTimeout(20000);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                connection.setRequestProperty("Accept", "application/json");
                int status = connection.getResponseCode();
                InputStream stream = status >= 200 && status < 300
                        ? connection.getInputStream() : connection.getErrorStream();
                String response = readFully(stream);
                if (status >= 200 && status < 300) {
                    JSONArray users = response.isEmpty() ? new JSONArray() : new JSONArray(response);
                    if (callback != null) MAIN.post(() -> callback.onSuccess(users));
                } else {
                    JSONObject error = response.isEmpty() ? new JSONObject() : new JSONObject(response);
                    deliverUsersError(callback, error.optString("message", "Could not load block list"), status);
                }
            } catch (Exception e) {
                deliverUsersError(callback, e.getMessage() == null ? "Network request failed" : e.getMessage(), 0);
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    public static void blockUser(String blockerUserId, String blockedUserId, String accessToken, Callback callback) {
        if (!isUuid(blockerUserId) || !isUuid(blockedUserId) || blockerUserId.equals(blockedUserId) || !isToken(accessToken)) {
            deliver(callback, false, "Invalid user or session", 0);
            return;
        }
        JSONObject body = new JSONObject();
        try {
            body.put("blocker_id", blockerUserId);
            body.put("blocked_id", blockedUserId);
        } catch (Exception e) {
            deliver(callback, false, "Could not prepare block request", 0);
            return;
        }
        request("POST", "/rest/v1/user_blocks", body, accessToken, callback);
    }

    public static void unblockUser(String blockedUserId, String accessToken, Callback callback) {
        if (!isUuid(blockedUserId) || !isToken(accessToken)) {
            deliver(callback, false, "Invalid user or session", 0);
            return;
        }
        request("DELETE", "/rest/v1/user_blocks?blocked_id=eq." + blockedUserId,
                null, accessToken, callback);
    }

    private static void request(String method, String path, JSONObject body,
                                String accessToken, Callback callback) {
        EXECUTOR.execute(() -> {
            HttpURLConnection connection = null;
            try {
                connection = (HttpURLConnection) new URL(SUPABASE_URL + path).openConnection();
                connection.setRequestMethod(method);
                connection.setConnectTimeout(15000);
                connection.setReadTimeout(20000);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                connection.setRequestProperty("Accept", "application/json");
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                if ("POST".equals(method)) {
                    connection.setDoOutput(true);
                    connection.setRequestProperty("Prefer", "return=minimal");
                    try (OutputStream output = connection.getOutputStream()) {
                        output.write(body.toString().getBytes(StandardCharsets.UTF_8));
                    }
                }
                int status = connection.getResponseCode();
                InputStream stream = status >= 200 && status < 300
                        ? connection.getInputStream() : connection.getErrorStream();
                String response = readFully(stream);
                if (status >= 200 && status < 300) {
                    deliver(callback, true, "Готово", status);
                } else {
                    JSONObject error = response.isEmpty() ? new JSONObject() : new JSONObject(response);
                    deliver(callback, false,
                            error.optString("message", "Не удалось изменить список блокировки"), status);
                }
            } catch (Exception e) {
                deliver(callback, false,
                        e.getMessage() == null ? "Network request failed" : e.getMessage(), 0);
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    private static String readFully(InputStream stream) throws Exception {
        if (stream == null) return "";
        StringBuilder value = new StringBuilder();
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(stream, StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) value.append(line);
        }
        return value.toString();
    }

    private static boolean isUuid(String value) {
        return value != null && value.matches(
                "(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    }

    private static boolean isToken(String value) {
        return value != null && !value.trim().isEmpty();
    }

    private static void deliverUsersError(UsersCallback callback, String message, int status) {
        if (callback != null) MAIN.post(() -> callback.onError(message, status));
    }

    private static void deliver(Callback callback, boolean success, String message, int status) {
        if (callback != null) MAIN.post(() -> callback.onComplete(success, message, status));
    }
}
