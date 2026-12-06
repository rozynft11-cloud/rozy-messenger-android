package org.telegram.messenger.rozygram;

import android.os.Handler;
import android.os.Looper;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.TimeZone;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * REST client for Rozygram conversations and text messages.
 *
 * All access is authenticated with the user's Supabase access token.
 * Database RLS policies remain responsible for membership and sender checks.
 */
public final class SupabaseMessagingClient {

    private static final String SUPABASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final int CONNECT_TIMEOUT_MS = 15000;
    private static final int READ_TIMEOUT_MS = 20000;
    private static final int MAX_MESSAGE_LENGTH = 10000;

    private static final ExecutorService EXECUTOR = Executors.newFixedThreadPool(3);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SupabaseMessagingClient() {
    }

    public interface Callback {
        void onSuccess(JSONArray data);
        void onError(String message, int statusCode);
    }

    public interface IdCallback {
        void onSuccess(String conversationId);
        void onError(String message, int statusCode);
    }

    /** Loads the signed-in user's public profile. */
    public static void getMyProfile(String userId, String accessToken, Callback callback) {
        if (!isUuid(userId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        requestArray("GET", "/rest/v1/profiles?select=id,username,display_name,bio,avatar_url"
                + "&id=eq." + userId + "&limit=1", null, accessToken, callback);
    }

    /** Updates only the current user's own profile through a security-invoker RPC. */
    public static void updateMyProfile(String username, String displayName, String bio,
                                       String accessToken, Callback callback) {
        if (!isValidToken(accessToken)) {
            deliverError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        JSONObject payload = new JSONObject();
        try {
            payload.put("new_username", username);
            payload.put("new_display_name", displayName);
            payload.put("new_bio", bio);
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare profile update", 0);
            return;
        }
        requestArray("POST", "/rest/v1/rpc/update_my_profile", payload, accessToken, callback);
    }

    /** Searches public Rozygram profiles by username or display name. */
    public static void searchUsers(String query, String accessToken, Callback callback) {
        if (query == null || query.trim().length() < 2 || !isValidToken(accessToken)) {
            deliverError(callback, "Enter at least 2 characters and sign in", 0);
            return;
        }
        String term;
        try {
            term = java.net.URLEncoder.encode(query.trim(), "UTF-8");
        } catch (Exception e) {
            deliverError(callback, "Could not prepare search", 0);
            return;
        }
        String path = "/rest/v1/profiles?select=id,username,display_name,avatar_url"
                + "&or=(username.ilike.*" + term + "*,display_name.ilike.*" + term + "*)&limit=20";
        requestArray("GET", path, null, accessToken, callback);
    }

    /**
     * Returns the signed-in user's memberships with their related conversations.
     */
    public static void getMyConversations(String userId, String accessToken, Callback callback) {
        if (!isUuid(userId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid Rozygram session is required", 0);
            return;
        }

        String path = "/rest/v1/conversation_members"
                + "?select=conversation_id,role,joined_at,last_read_at,"
                + "conversation:conversations(id,kind,title,created_by,created_at,updated_at)"
                + "&user_id=eq." + userId
                + "&order=joined_at.desc";
        requestArray("GET", path, null, accessToken, callback);
    }

    /**
     * Creates a conversation and its initial memberships in one database transaction.
     * The server verifies that the current user is included and assigns the owner role.
     */
    public static void createConversation(String kind, String title, String[] memberIds,
                                          String accessToken, IdCallback callback) {
        if (!isValidToken(accessToken)) {
            deliverIdError(callback, "A valid Rozygram session is required", 0);
            return;
        }
        if (!("direct".equals(kind) || "group".equals(kind) || "channel".equals(kind))) {
            deliverIdError(callback, "Unsupported conversation type", 0);
            return;
        }
        if (memberIds == null || memberIds.length == 0 || memberIds.length > 100) {
            deliverIdError(callback, "Choose between 1 and 100 conversation members", 0);
            return;
        }

        JSONArray members = new JSONArray();
        for (String memberId : memberIds) {
            if (!isUuid(memberId)) {
                deliverIdError(callback, "A member identifier is invalid", 0);
                return;
            }
            members.put(memberId);
        }

        JSONObject body = new JSONObject();
        try {
            body.put("p_kind", kind);
            body.put("p_title", title == null ? "" : title.trim());
            body.put("p_member_ids", members);
        } catch (JSONException e) {
            deliverIdError(callback, "Could not prepare conversation", 0);
            return;
        }

        request("POST", "/rest/v1/rpc/create_conversation", body, accessToken,
                new ResponseCallback() {
                    @Override
                    public void onSuccess(String response) {
                        try {
                            Object value = new JSONTokener(response).nextValue();
                            String id = value instanceof String ? (String) value : String.valueOf(value);
                            if (!isUuid(id)) {
                                deliverIdError(callback, "The server returned an invalid conversation ID", 0);
                                return;
                            }
                            if (callback != null) {
                                callback.onSuccess(id);
                            }
                        } catch (Exception e) {
                            deliverIdError(callback, "Could not read the new conversation", 0);
                        }
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        deliverIdError(callback, message, statusCode);
                    }
                });
    }

    /** Creates or reuses a direct chat after checking block relationships server-side. */
    public static void createDirectConversation(String peerUserId, String accessToken,
                                                IdCallback callback) {
        if (!isUuid(peerUserId) || !isValidToken(accessToken)) {
            deliverIdError(callback, "A valid user and Rozygram session are required", 0);
            return;
        }
        JSONObject body = new JSONObject();
        try {
            body.put("peer_id", peerUserId);
        } catch (JSONException e) {
            deliverIdError(callback, "Could not prepare direct conversation", 0);
            return;
        }
        request("POST", "/rest/v1/rpc/create_direct_conversation", body, accessToken,
                new ResponseCallback() {
                    @Override public void onSuccess(String response) {
                        try {
                            Object value = new JSONTokener(response).nextValue();
                            String id = value instanceof String ? (String) value : String.valueOf(value);
                            if (!isUuid(id)) {
                                deliverIdError(callback, "The server returned an invalid conversation ID", 0);
                                return;
                            }
                            if (callback != null) callback.onSuccess(id);
                        } catch (Exception e) {
                            deliverIdError(callback, "Could not read the conversation ID", 0);
                        }
                    }
                    @Override public void onError(String message, int statusCode) {
                        deliverIdError(callback, message, statusCode);
                    }
                });
    }

    /**
     * Loads the newest messages visible to the current user in a conversation.
     */
    public static void getMessages(String conversationId, String accessToken,
                                   int requestedLimit, Callback callback) {
        if (!isUuid(conversationId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid conversation and session are required", 0);
            return;
        }
        int limit = Math.max(1, Math.min(requestedLimit, 100));
        String path = "/rest/v1/messages"
                + "?select=id,conversation_id,sender_id,body,message_type,media_path,"
                + "reply_to,created_at,edited_at,deleted_at"
                + "&conversation_id=eq." + conversationId
                + "&deleted_at=is.null"
                + "&order=created_at.desc"
                + "&limit=" + limit;
        requestArray("GET", path, null, accessToken, callback);
    }

    /**
     * Loads the next page of older messages using a stable (created_at, id) cursor.
     * Pass the created_at and id of the oldest message currently displayed.
     * Results are returned newest-to-oldest, matching getMessages().
     */
    public static void getMessagesBefore(String conversationId, String cursorCreatedAt,
                                         String cursorMessageId, String accessToken,
                                         int requestedLimit, Callback callback) {
        if (!isUuid(conversationId) || !isUuid(cursorMessageId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid conversation, message cursor and session are required", 0);
            return;
        }
        if (cursorCreatedAt == null || !cursorCreatedAt.matches(
                "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(\\.\\d{1,6})?(Z|[+-]\\d{2}:\\d{2})$")) {
            deliverError(callback, "The message cursor timestamp is invalid", 0);
            return;
        }

        int limit = Math.max(1, Math.min(requestedLimit, 100));
        try {
            String cursorFilter = "(created_at.lt." + cursorCreatedAt
                    + ",and(created_at.eq." + cursorCreatedAt
                    + ",id.lt." + cursorMessageId + "))";
            String path = "/rest/v1/messages"
                    + "?select=id,conversation_id,sender_id,body,message_type,media_path,"
                    + "reply_to,created_at,edited_at,deleted_at"
                    + "&conversation_id=eq." + conversationId
                    + "&deleted_at=is.null"
                    + "&or=" + URLEncoder.encode(cursorFilter, "UTF-8")
                    + "&order=created_at.desc,id.desc"
                    + "&limit=" + limit;
            requestArray("GET", path, null, accessToken, callback);
        } catch (Exception e) {
            deliverError(callback, "Could not prepare the message history cursor", 0);
        }
    }

    /**
     * Sends a text message. RLS verifies sender_id against auth.uid() and membership.
     */
    public static void sendTextMessage(String conversationId, String senderId, String body,
                                       String accessToken, Callback callback) {
        if (!isUuid(conversationId) || !isUuid(senderId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid conversation and session are required", 0);
            return;
        }
        String safeBody = body == null ? "" : body.trim();
        if (safeBody.isEmpty() || safeBody.length() > MAX_MESSAGE_LENGTH) {
            deliverError(callback, "Message must contain 1 to 10000 characters", 0);
            return;
        }

        JSONObject payload = new JSONObject();
        try {
            payload.put("conversation_id", conversationId);
            payload.put("sender_id", senderId);
            payload.put("body", safeBody);
            payload.put("message_type", "text");
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare message", 0);
            return;
        }

        String path = "/rest/v1/messages"
                + "?select=id,conversation_id,sender_id,body,message_type,created_at";
        requestArray("POST", path, payload, accessToken, callback);
    }

    /** Sends a media attachment after it has been uploaded to the private Rozygram bucket. */
    public static void sendMediaMessage(String conversationId, String senderId, String storagePath,
                                        String messageType, String caption, String accessToken,
                                        Callback callback) {
        if (!isUuid(conversationId) || !isUuid(senderId) || !isValidToken(accessToken)
                || storagePath == null || storagePath.isEmpty()
                || !("image".equals(messageType) || "video".equals(messageType) || "file".equals(messageType))) {
            deliverError(callback, "Invalid media message", 0);
            return;
        }
        String safeCaption = caption == null ? "" : caption.trim();
        if (safeCaption.length() > MAX_MESSAGE_LENGTH) {
            deliverError(callback, "Caption is too long", 0);
            return;
        }
        JSONObject payload = new JSONObject();
        try {
            payload.put("conversation_id", conversationId);
            payload.put("sender_id", senderId);
            payload.put("body", safeCaption);
            payload.put("message_type", messageType);
            payload.put("media_path", storagePath);
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare media message", 0);
            return;
        }
        requestArray("POST", "/rest/v1/messages?select=id,conversation_id,sender_id,body,message_type,media_path,created_at",
                payload, accessToken, callback);
    }

    /**
     * Edits the text of a message owned by the current user.
     */
    public static void editTextMessage(String messageId, String newBody,
                                       String accessToken, Callback callback) {
        if (!isUuid(messageId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid message and session are required", 0);
            return;
        }
        String safeBody = newBody == null ? "" : newBody.trim();
        if (safeBody.isEmpty() || safeBody.length() > MAX_MESSAGE_LENGTH) {
            deliverError(callback, "Message must contain 1 to 10000 characters", 0);
            return;
        }
        JSONObject payload = new JSONObject();
        try {
            payload.put("p_message_id", messageId);
            payload.put("p_body", safeBody);
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare message update", 0);
            return;
        }
        requestArray("POST", "/rest/v1/rpc/edit_own_message", payload, accessToken, callback);
    }

    /**
     * Soft-deletes a message. The database policy only allows its sender to do this.
     */
    public static void deleteMessage(String messageId, String accessToken, Callback callback) {
        if (!isUuid(messageId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid message and session are required", 0);
            return;
        }
        JSONObject payload = new JSONObject();
        try {
            payload.put("p_message_id", messageId);
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare message deletion", 0);
            return;
        }
        requestArray("POST", "/rest/v1/rpc/soft_delete_own_message", payload, accessToken, callback);
    }

    /**
     * Updates the signed-in user's read cursor for a conversation.
     */
    public static void markConversationRead(String conversationId, String userId,
                                            String accessToken, Callback callback) {
        if (!isUuid(conversationId) || !isUuid(userId) || !isValidToken(accessToken)) {
            deliverError(callback, "A valid conversation and session are required", 0);
            return;
        }
        JSONObject payload = new JSONObject();
        try {
            payload.put("p_conversation_id", conversationId);
        } catch (JSONException e) {
            deliverError(callback, "Could not prepare read position", 0);
            return;
        }
        requestArray("POST", "/rest/v1/rpc/mark_conversation_read", payload, accessToken, callback);
    }

    private static String utcNow() {
        SimpleDateFormat format = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US);
        format.setTimeZone(TimeZone.getTimeZone("UTC"));
        return format.format(new Date());
    }

    private interface ResponseCallback {
        void onSuccess(String response);
        void onError(String message, int statusCode);
    }

    private static void requestArray(String method, String path, JSONObject body,
                                     String accessToken, Callback callback) {
        request(method, path, body, accessToken, new ResponseCallback() {
            @Override
            public void onSuccess(String response) {
                try {
                    JSONArray data = response == null || response.trim().isEmpty()
                            ? new JSONArray() : new JSONArray(response);
                    if (callback != null) {
                        callback.onSuccess(data);
                    }
                } catch (JSONException e) {
                    deliverError(callback, "The server returned an unreadable response", 0);
                }
            }

            @Override
            public void onError(String message, int statusCode) {
                deliverError(callback, message, statusCode);
            }
        });
    }

    private static void request(String method, String path, JSONObject body,
                                String accessToken, ResponseCallback callback) {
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
                if ("POST".equals(method) || "PATCH".equals(method)) {
                    connection.setRequestProperty("Prefer", "return=representation");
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
                        String result = responseText;
                        MAIN.post(() -> callback.onSuccess(result));
                    }
                } else {
                    JSONObject error = responseText.isEmpty()
                            ? new JSONObject() : new JSONObject(responseText);
                    String message = error.optString("message",
                            error.optString("details",
                                    error.optString("hint", "Rozygram messaging request failed")));
                    deliverResponseError(callback, message, status);
                }
            } catch (Exception e) {
                deliverResponseError(callback, e.getMessage() == null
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

    private static void deliverIdError(IdCallback callback, String message, int statusCode) {
        if (callback != null) {
            String safeMessage = message == null ? "Unknown error" : message;
            MAIN.post(() -> callback.onError(safeMessage, statusCode));
        }
    }

    private static void deliverResponseError(ResponseCallback callback,
                                             String message, int statusCode) {
        if (callback != null) {
            String safeMessage = message == null ? "Unknown error" : message;
            MAIN.post(() -> callback.onError(safeMessage, statusCode));
        }
    }
}
