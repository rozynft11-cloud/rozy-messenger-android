package org.rozygram.backend;

import org.json.JSONArray;
import org.telegram.messenger.ApplicationLoader;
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
 * First-party Rozygram backend transport.
 *
 * This class deliberately talks only to the Rozygram Supabase project.
 * It does not call Telegram APIs. Callers must supply the current Supabase
 * access token for authenticated operations and persist sessions securely.
 */
public final class RozygramBackend {
    private static final String BASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final ExecutorService IO = Executors.newFixedThreadPool(3);

    private RozygramBackend() {}

    public interface Callback {
        void onSuccess(JSONObject result);
        void onError(Exception error);
    }

    public static void sendPhoneCode(String e164Phone, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("phone", e164Phone);
            body.put("channel", "sms");
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/auth/v1/otp", null, body, callback);
    }

    public static void verifyPhoneCode(String e164Phone, String code, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("phone", e164Phone);
            body.put("token", code);
            body.put("type", "sms");
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/auth/v1/verify", null, body, new Callback() {
            @Override
            public void onSuccess(JSONObject result) {
                try {
                    JSONObject session = result.optJSONObject("data");
                    if (session != null) {
                        JSONObject user = session.optJSONObject("user");
                        RozygramSessionStore.save(ApplicationLoader.applicationContext,
                                session.optString("access_token", ""),
                                session.optString("refresh_token", ""),
                                user == null ? "" : user.optString("id", ""));
                    }
                    callback.onSuccess(result);
                } catch (Exception e) {
                    callback.onError(e);
                }
            }

            @Override
            public void onError(Exception error) {
                callback.onError(error);
            }
        });
    }

    public static JSONObject loadSavedSession() throws Exception {
        return RozygramSessionStore.load(ApplicationLoader.applicationContext);
    }

    public static void signOut(String accessToken, Callback callback) {
        requestAsync("POST", "/auth/v1/logout", accessToken, new JSONObject(), new Callback() {
            @Override
            public void onSuccess(JSONObject result) {
                RozygramSessionStore.clear(ApplicationLoader.applicationContext);
                callback.onSuccess(result);
            }

            @Override
            public void onError(Exception error) {
                callback.onError(error);
            }
        });
    }

    public static void refreshSession(String refreshToken, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("refresh_token", refreshToken);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/auth/v1/token?grant_type=refresh_token", null, body, new Callback() {
            @Override
            public void onSuccess(JSONObject result) {
                try {
                    JSONObject session = result.optJSONObject("data");
                    if (session != null) {
                        JSONObject user = session.optJSONObject("user");
                        RozygramSessionStore.save(ApplicationLoader.applicationContext,
                                session.optString("access_token", ""),
                                session.optString("refresh_token", ""),
                                user == null ? "" : user.optString("id", ""));
                    }
                    callback.onSuccess(result);
                } catch (Exception e) {
                    callback.onError(e);
                }
            }

            @Override
            public void onError(Exception error) {
                callback.onError(error);
            }
        });
    }

    public static void loadConversations(String accessToken, Callback callback) {
        requestAsync("GET", "/rest/v1/conversations?select=*,conversation_members(user_id,role,last_read_at)&order=updated_at.desc",
                accessToken, null, callback);
    }

    public static void loadMessages(String accessToken, String conversationId, Callback callback) {
        String path = "/rest/v1/messages?select=*&conversation_id=eq." + encode(conversationId)
                + "&order=created_at.asc&limit=100";
        requestAsync("GET", path, accessToken, null, callback);
    }

    public static void sendTextMessage(String accessToken, String conversationId,
                                       String senderId, String text, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("conversation_id", conversationId);
            body.put("sender_id", senderId);
            body.put("body", text);
            body.put("message_type", "text");
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/messages", accessToken, body, callback);
    }

    public static void uploadConversationMedia(String accessToken, String conversationId,
                                               String userId, String fileName, String contentType,
                                               byte[] fileBytes, Callback callback) {
        IO.execute(() -> {
            HttpURLConnection connection = null;
            try {
                String safeName = fileName == null ? "upload.bin"
                        : fileName.replaceAll("[^A-Za-z0-9._-]", "_");
                String objectPath = encode(conversationId) + "/" + encode(userId) + "/" + safeName;
                URL url = new URL(BASE_URL + "/storage/v1/object/rozygram-media/" + objectPath);
                connection = (HttpURLConnection) url.openConnection();
                connection.setRequestMethod("POST");
                connection.setConnectTimeout(20000);
                connection.setReadTimeout(30000);
                connection.setDoOutput(true);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                connection.setRequestProperty("Content-Type",
                        contentType == null ? "application/octet-stream" : contentType);
                connection.setRequestProperty("x-upsert", "false");
                try (OutputStream output = connection.getOutputStream()) {
                    output.write(fileBytes);
                }
                int status = connection.getResponseCode();
                InputStream stream = status >= 200 && status < 300
                        ? connection.getInputStream() : connection.getErrorStream();
                String response = readFully(stream);
                if (status < 200 || status >= 300) {
                    throw new IllegalStateException("Rozygram storage HTTP " + status + ": " + response);
                }
                JSONObject result = response.isEmpty() ? new JSONObject() : new JSONObject(response);
                result.put("object_path", conversationId + "/" + userId + "/" + safeName);
                callback.onSuccess(result);
            } catch (Exception e) {
                callback.onError(e);
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    public static void searchUsers(String accessToken, String query, Callback callback) {
        String safeQuery = query == null ? "" : query.trim();
        if (safeQuery.length() < 2) {
            callback.onError(new IllegalArgumentException("Enter at least 2 characters"));
            return;
        }
        String path = "/rest/v1/profiles?select=id,username,display_name,avatar_url,bio"
                + "&or=(username.ilike.*" + encode(safeQuery) + "*,display_name.ilike.*"
                + encode(safeQuery) + "*)&limit=20";
        requestAsync("GET", path, accessToken, null, callback);
    }

    public static void loadProfileByUsername(String accessToken, String username, Callback callback) {
        requestAsync("GET", "/rest/v1/profiles?select=id,username,display_name,avatar_url,bio"
                + "&username=eq." + encode(username) + "&limit=1",
                accessToken, null, callback);
    }

    public static void loadOwnProfile(String accessToken, String userId, Callback callback) {
        requestAsync("GET", "/rest/v1/profiles?select=*&id=eq." + encode(userId) + "&limit=1",
                accessToken, null, callback);
    }

    public static void createGroupConversation(String accessToken, String title,
                                               String[] memberUserIds, Callback callback) {
        JSONObject body = new JSONObject();
        JSONArray members = new JSONArray();
        try {
            body.put("group_title", title);
            if (memberUserIds != null) {
                for (String memberId : memberUserIds) {
                    if (memberId != null && !memberId.isEmpty()) members.put(memberId);
                }
            }
            body.put("member_ids", members);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/rpc/create_group_conversation",
                accessToken, body, callback);
    }

    public static void createDirectConversation(String accessToken, String peerUserId,
                                                Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("peer_id", peerUserId);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/rpc/create_direct_conversation",
                accessToken, body, callback);
    }

    public static void createConversation(String accessToken, String creatorId,
                                          String kind, String title, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("created_by", creatorId);
            body.put("kind", kind);
            if (title != null && !title.isEmpty()) body.put("title", title);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/conversations?select=*", accessToken, body, callback);
    }

    public static void addConversationMember(String accessToken, String conversationId,
                                             String userId, String role, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("conversation_id", conversationId);
            body.put("user_id", userId);
            body.put("role", role == null ? "member" : role);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/conversation_members", accessToken, body, callback);
    }

    public static void updateOwnProfile(String accessToken, String userId,
                                        String username, String displayName,
                                        String bio, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("new_username", username);
            body.put("new_display_name", displayName);
            body.put("new_bio", bio);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/rpc/update_my_profile", accessToken, body, callback);
    }

    public static void markConversationRead(String accessToken, String conversationId,
                                            String userId, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("p_conversation_id", conversationId);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/rpc/mark_conversation_read", accessToken, body, callback);
    }

    public static void editOwnMessage(String accessToken, String messageId,
                                      String newText, Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("p_message_id", messageId);
            body.put("p_body", newText);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/rpc/edit_own_message", accessToken, body, callback);
    }

    public static void softDeleteOwnMessage(String accessToken, String messageId,
                                            Callback callback) {
        JSONObject body = new JSONObject();
        try {
            body.put("p_message_id", messageId);
        } catch (Exception e) {
            callback.onError(e);
            return;
        }
        requestAsync("POST", "/rest/v1/rpc/soft_delete_own_message", accessToken, body, callback);
    }

    private static void requestAsync(String method, String path, String accessToken,
                                     JSONObject body, Callback callback) {
        IO.execute(() -> {
            HttpURLConnection connection = null;
            try {
                URL url = new URL(BASE_URL + path);
                connection = (HttpURLConnection) url.openConnection();
                connection.setRequestMethod(method);
                connection.setConnectTimeout(15000);
                connection.setReadTimeout(20000);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Accept", "application/json");
                connection.setRequestProperty("Content-Type", "application/json");
                connection.setRequestProperty("Prefer", "return=representation");
                if (accessToken != null && !accessToken.isEmpty()) {
                    connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                } else {
                    connection.setRequestProperty("Authorization", "Bearer " + PUBLISHABLE_KEY);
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
                String response = readFully(stream);
                if (status < 200 || status >= 300) {
                    throw new IllegalStateException("Rozygram backend HTTP " + status + ": " + response);
                }
                JSONObject result = new JSONObject();
                result.put("status", status);
                if (response != null && !response.isEmpty()) {
                    String trimmed = response.trim();
                    if (trimmed.startsWith("{")) result.put("data", new JSONObject(trimmed));
                    else if (trimmed.startsWith("[")) result.put("data", new JSONArray(trimmed));
                    else result.put("data", trimmed);
                }
                callback.onSuccess(result);
            } catch (Exception e) {
                callback.onError(e);
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    private static String readFully(InputStream stream) throws Exception {
        if (stream == null) return "";
        StringBuilder result = new StringBuilder();
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(stream, StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) result.append(line);
        }
        return result.toString();
    }

    private static String encode(String value) {
        try {
            return java.net.URLEncoder.encode(value, "UTF-8");
        } catch (Exception e) {
            throw new IllegalArgumentException(e);
        }
    }
}
