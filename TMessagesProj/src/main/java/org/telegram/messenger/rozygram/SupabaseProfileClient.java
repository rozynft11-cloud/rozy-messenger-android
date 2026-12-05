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
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * REST access to the Rozygram public profile table.
 *
 * Every request uses the signed-in user's access token. Row Level Security remains
 * the authority for which profile rows can be read or changed.
 */
public final class SupabaseProfileClient {

    private static final String SUPABASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final int CONNECT_TIMEOUT_MS = 15000;
    private static final int READ_TIMEOUT_MS = 20000;

    private static final ExecutorService EXECUTOR = Executors.newFixedThreadPool(2);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SupabaseProfileClient() {
    }

    public interface Callback {
        void onSuccess(JSONArray profiles);
        void onError(String message, int statusCode);
    }

    public static void getMyProfile(String userId, String accessToken, Callback callback) {
        if (!isValidCredential(userId, accessToken)) {
            deliverError(callback, "A valid signed-in user session is required", 0);
            return;
        }
        request("GET", "/rest/v1/profiles?id=eq." + userId + "&select=id,username,display_name,avatar_url,bio,created_at,updated_at",
                null, accessToken, callback);
    }

    /**
     * Searches public profiles by username prefix.
     * Usernames are restricted to the same safe alphabet as the database constraint.
     */
    public static void searchProfiles(String usernamePrefix, String accessToken, Callback callback) {
        String query = usernamePrefix == null ? "" : usernamePrefix.trim();
        if (accessToken == null || accessToken.trim().isEmpty()) {
            deliverError(callback, "A valid signed-in user session is required", 0);
            return;
        }
        if (!query.matches("(?i)[a-z0-9_]{1,30}")) {
            deliverError(callback, "Enter 1 to 30 letters, numbers or underscores", 0);
            return;
        }
        try {
            String encoded = URLEncoder.encode(query + "%", "UTF-8");
            String path = "/rest/v1/profiles?select=id,username,display_name,avatar_url,bio"
                    + "&username=ilike." + encoded
                    + "&order=username.asc&limit=20";
            request("GET", path, null, accessToken, callback);
        } catch (Exception e) {
            deliverError(callback, "Could not prepare profile search", 0);
        }
    }

    public static void saveMyProfile(String userId, String accessToken, String username,
                                     String displayName, String bio, Callback callback) {
        if (!isValidCredential(userId, accessToken)) {
            deliverError(callback, "A valid signed-in user session is required", 0);
            return;
        }
        if (username != null && !username.trim().isEmpty()
                && !username.trim().matches("(?i)[a-z0-9_]{3,30}")) {
            deliverError(callback, "Username must be 3 to 30 letters, numbers or underscores", 0);
            return;
        }
        String safeDisplayName = displayName == null ? "" : displayName.trim();
        String safeBio = bio == null ? "" : bio.trim();
        if (safeDisplayName.length() > 64 || safeBio.length() > 160) {
            deliverError(callback, "Display name is limited to 64 characters and bio to 160", 0);
            return;
        }

        JSONObject body = new JSONObject();
        try {
            body.put("id", userId);
            body.put("username", username == null || username.trim().isEmpty()
                    ? JSONObject.NULL : username.trim());
            body.put("display_name", safeDisplayName);
            body.put("bio", safeBio);
        } catch (Exception e) {
            deliverError(callback, "Could not prepare profile data", 0);
            return;
        }

        request("POST", "/rest/v1/profiles?on_conflict=id", body, accessToken, callback);
    }

    private static boolean isValidCredential(String userId, String accessToken) {
        return userId != null && !userId.trim().isEmpty()
                && accessToken != null && !accessToken.trim().isEmpty();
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
                    connection.setRequestProperty("Prefer", "resolution=merge-duplicates,return=representation");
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
                    JSONArray result = responseText.isEmpty()
                            ? new JSONArray() : new JSONArray(responseText);
                    if (callback != null) {
                        MAIN.post(() -> callback.onSuccess(result));
                    }
                } else {
                    JSONObject error = responseText.isEmpty()
                            ? new JSONObject() : new JSONObject(responseText);
                    String message = error.optString("message",
                            error.optString("details", "Rozygram profile request failed"));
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
