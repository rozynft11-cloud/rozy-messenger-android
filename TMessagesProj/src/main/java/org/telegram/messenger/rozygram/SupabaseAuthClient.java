package org.telegram.messenger.rozygram;

import android.os.Handler;
import android.os.Looper;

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
 * Minimal Supabase Auth REST client for Rozygram.
 *
 * This class performs network requests only and never persists tokens.
 * SupabaseSessionManager coordinates authentication with the encrypted,
 * Android Keystore-backed SupabaseSessionStore.
 */
public final class SupabaseAuthClient {

    private static final String SUPABASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final int CONNECT_TIMEOUT_MS = 15000;
    private static final int READ_TIMEOUT_MS = 20000;

    private static final ExecutorService EXECUTOR = Executors.newFixedThreadPool(2);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SupabaseAuthClient() {
    }

    public interface Callback {
        void onSuccess(JSONObject response);
        void onError(String message, int statusCode);
    }

    public static void signUp(String email, String password, String displayName, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("email", email);
            body.put("password", password);
            JSONObject data = new JSONObject();
            if (displayName != null && !displayName.trim().isEmpty()) {
                data.put("display_name", displayName.trim());
            }
            body.put("data", data);
        } catch (JSONException e) {
            deliverError(callback, e.getMessage(), 0);
            return;
        }
        request("POST", "/auth/v1/signup", body, null, callback);
    }

    public static void signIn(String email, String password, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("email", email);
            body.put("password", password);
        } catch (JSONException e) {
            deliverError(callback, e.getMessage(), 0);
            return;
        }
        request("POST", "/auth/v1/token?grant_type=password", body, null, callback);
    }

    /**
     * Requests a one-time SMS code. Phone numbers must use E.164 format.
     * Supabase Auth sends the SMS through the SMS provider configured in the project.
     */
    public static void requestPhoneCode(String phoneE164, Callback callback) {
        if (phoneE164 == null || !phoneE164.matches("^\\+[1-9][0-9]{7,14}$")) {
            deliverError(callback, "Enter a valid phone number in international format", 0);
            return;
        }
        JSONObject body = new JSONObject();
        try {
            body.put("phone", phoneE164);
            body.put("create_user", true);
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare phone verification", 0);
            return;
        }
        request("POST", "/auth/v1/otp", body, null, callback);
    }

    /**
     * Verifies an SMS code and returns a normal Supabase session.
     */
    public static void verifyPhoneCode(String phoneE164, String code, Callback callback) {
        if (phoneE164 == null || !phoneE164.matches("^\\+[1-9][0-9]{7,14}$")) {
            deliverError(callback, "Enter a valid phone number in international format", 0);
            return;
        }
        if (code == null || !code.matches("^[0-9]{4,8}$")) {
            deliverError(callback, "Enter the SMS verification code", 0);
            return;
        }
        JSONObject body = new JSONObject();
        try {
            body.put("phone", phoneE164);
            body.put("token", code);
            body.put("type", "sms");
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare SMS verification", 0);
            return;
        }
        request("POST", "/auth/v1/verify", body, null, callback);
    }

    public static void refreshSession(String refreshToken, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("refresh_token", refreshToken);
        } catch (JSONException e) {
            deliverError(callback, e.getMessage(), 0);
            return;
        }
        request("POST", "/auth/v1/token?grant_type=refresh_token", body, null, callback);
    }

    public static void signOut(String accessToken, Callback callback) {
        request("POST", "/auth/v1/logout", new JSONObject(), accessToken, callback);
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
                connection.setRequestProperty("Accept", "application/json");
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                if (accessToken != null && !accessToken.isEmpty()) {
                    connection.setRequestProperty("Authorization", "Bearer " + accessToken);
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
                JSONObject response = responseText.isEmpty()
                        ? new JSONObject() : new JSONObject(responseText);

                if (status >= 200 && status < 300) {
                    if (callback != null) {
                        MAIN.post(() -> callback.onSuccess(response));
                    }
                } else {
                    String message = response.optString("msg",
                            response.optString("message",
                                    response.optString("error_description",
                                            response.optString("error", "Supabase request failed"))));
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
