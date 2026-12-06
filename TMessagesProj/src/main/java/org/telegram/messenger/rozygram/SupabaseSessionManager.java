package org.telegram.messenger.rozygram;

import android.content.Context;

import org.json.JSONObject;

/**
 * Coordinates Supabase Auth requests with encrypted local session persistence.
 *
 * This class is the app-facing entry point for Rozygram email/password auth.
 * UI code should call these methods rather than handling tokens directly.
 */
public final class SupabaseSessionManager {

    private SupabaseSessionManager() {
    }

    public interface Callback {
        void onSuccess(JSONObject response);
        void onError(String message, int statusCode);
    }

    /**
     * Starts phone-based registration/login by requesting a one-time SMS code.
     */
    public static void requestPhoneCode(String phoneE164, Callback callback) {
        SupabaseAuthClient.requestPhoneCode(phoneE164, new SupabaseAuthClient.Callback() {
            @Override
            public void onSuccess(JSONObject response) {
                deliverSuccess(callback, response);
            }

            @Override
            public void onError(String message, int statusCode) {
                deliverError(callback, message, statusCode);
            }
        });
    }

    /**
     * Verifies the SMS code and securely stores the resulting session.
     */
    public static void verifyPhoneCode(Context context, String phoneE164, String code,
                                       Callback callback) {
        SupabaseAuthClient.verifyPhoneCode(phoneE164, code, new SupabaseAuthClient.Callback() {
            @Override
            public void onSuccess(JSONObject response) {
                try {
                    SupabaseSessionStore.saveSession(context, response);
                    deliverSuccess(callback, response);
                } catch (Exception e) {
                    deliverError(callback, "Could not securely save the Rozygram session", 0);
                }
            }

            @Override
            public void onError(String message, int statusCode) {
                deliverError(callback, message, statusCode);
            }
        });
    }

    public static void signUp(Context context, String email, String password,
                              String displayName, Callback callback) {
        SupabaseAuthClient.signUp(email, password, displayName,
                new SupabaseAuthClient.Callback() {
                    @Override
                    public void onSuccess(JSONObject response) {
                        persistSessionIfPresent(context, response, callback);
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        deliverError(callback, message, statusCode);
                    }
                });
    }

    public static void signIn(Context context, String email, String password,
                              Callback callback) {
        SupabaseAuthClient.signIn(email, password,
                new SupabaseAuthClient.Callback() {
                    @Override
                    public void onSuccess(JSONObject response) {
                        try {
                            SupabaseSessionStore.saveSession(context, response);
                            deliverSuccess(callback, response);
                        } catch (Exception e) {
                            deliverError(callback, "Could not securely save the session", 0);
                        }
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        deliverError(callback, message, statusCode);
                    }
                });
    }

    /**
     * Restores a saved session by rotating its refresh token.
     * The rotated token pair replaces the previous encrypted session.
     */
    public static void restoreSession(Context context, Callback callback) {
        final JSONObject savedSession;
        try {
            savedSession = SupabaseSessionStore.loadSession(context);
        } catch (Exception e) {
            SupabaseSessionStore.clearSession(context);
            deliverError(callback, "Saved session could not be opened. Please sign in again.", 0);
            return;
        }

        if (savedSession == null) {
            deliverError(callback, "No saved Rozygram session", 0);
            return;
        }

        String refreshToken = savedSession.optString("refresh_token");
        if (refreshToken.isEmpty()) {
            SupabaseSessionStore.clearSession(context);
            deliverError(callback, "Saved session is incomplete. Please sign in again.", 0);
            return;
        }

        SupabaseAuthClient.refreshSession(refreshToken,
                new SupabaseAuthClient.Callback() {
                    @Override
                    public void onSuccess(JSONObject response) {
                        try {
                            SupabaseSessionStore.saveSession(context, response);
                            deliverSuccess(callback, response);
                        } catch (Exception e) {
                            SupabaseSessionStore.clearSession(context);
                            deliverError(callback, "Could not securely update the session", 0);
                        }
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        if (statusCode == 400 || statusCode == 401) {
                            SupabaseSessionStore.clearSession(context);
                        }
                        deliverError(callback, message, statusCode);
                    }
                });
    }

    /**
     * Clears this device's local session immediately, then best-effort revokes it remotely.
     */
    public static void signOut(Context context, Callback callback) {
        JSONObject session;
        try {
            session = SupabaseSessionStore.loadSession(context);
        } catch (Exception e) {
            SupabaseSessionStore.clearSession(context);
            deliverError(callback, "Local session was cleared; remote sign-out could not be completed", 0);
            return;
        }

        SupabaseSessionStore.clearSession(context);
        if (session == null || session.optString("access_token").isEmpty()) {
            deliverSuccess(callback, new JSONObject());
            return;
        }

        SupabaseAuthClient.signOut(session.optString("access_token"),
                new SupabaseAuthClient.Callback() {
                    @Override
                    public void onSuccess(JSONObject response) {
                        deliverSuccess(callback, response);
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        // The user is already signed out locally. The server-side revoke is best effort.
                        deliverError(callback, message, statusCode);
                    }
                });
    }

    /** Callback used by the app-facing block-list methods. */
    public interface BlockListCallback {
        void onSuccess(org.json.JSONArray data);
        void onError(String message, int statusCode);
    }

    /** Loads the encrypted local session and fetches this user's server-side block list. */
    public static void getBlockedUsers(Context context, BlockListCallback callback) {
        withBlockSession(context, callback, (userId, token) ->
                SupabaseBlockClient.getBlockedUsers(userId, token, asBlockCallback(callback)));
    }

    /** Creates a server-side block for another Rozygram account. */
    public static void blockUser(Context context, String blockedUserId,
                                 BlockListCallback callback) {
        withBlockSession(context, callback, (userId, token) ->
                SupabaseBlockClient.blockUser(userId, blockedUserId, token,
                        asBlockCallback(callback)));
    }

    /** Removes a block created by the signed-in account. */
    public static void unblockUser(Context context, String blockedUserId,
                                   BlockListCallback callback) {
        withBlockSession(context, callback, (userId, token) ->
                SupabaseBlockClient.unblockUser(userId, blockedUserId, token,
                        asBlockCallback(callback)));
    }

    private interface BlockSessionAction {
        void run(String userId, String accessToken);
    }

    private static void withBlockSession(Context context, BlockListCallback callback,
                                         BlockSessionAction action) {
        try {
            JSONObject session = SupabaseSessionStore.loadSession(context);
            if (session == null) {
                deliverBlockError(callback, "Sign in to Rozygram to manage blocked users", 0);
                return;
            }
            JSONObject user = session.optJSONObject("user");
            String userId = user == null ? "" : user.optString("id", "");
            String accessToken = session.optString("access_token", "");
            if (userId.isEmpty() || accessToken.isEmpty()) {
                deliverBlockError(callback, "The Rozygram session is incomplete. Sign in again.", 0);
                return;
            }
            action.run(userId, accessToken);
        } catch (Exception e) {
            deliverBlockError(callback, "Could not read the secure Rozygram session", 0);
        }
    }

    private static SupabaseBlockClient.Callback asBlockCallback(BlockListCallback callback) {
        return new SupabaseBlockClient.Callback() {
            @Override
            public void onSuccess(org.json.JSONArray data) {
                if (callback != null) callback.onSuccess(data);
            }

            @Override
            public void onError(String message, int statusCode) {
                deliverBlockError(callback, message, statusCode);
            }
        };
    }

    private static void deliverBlockError(BlockListCallback callback,
                                          String message, int statusCode) {
        if (callback != null) callback.onError(
                message == null ? "Unknown error" : message, statusCode);
    }

    private static void persistSessionIfPresent(Context context, JSONObject response,
                                                Callback callback) {
        if (response.has("access_token") && response.has("refresh_token")) {
            try {
                SupabaseSessionStore.saveSession(context, response);
            } catch (Exception e) {
                deliverError(callback, "Account was created, but the session could not be saved securely", 0);
                return;
            }
        }
        // With email confirmation enabled, signup may succeed without issuing a session.
        deliverSuccess(callback, response);
    }

    private static void deliverSuccess(Callback callback, JSONObject response) {
        if (callback != null) {
            callback.onSuccess(response);
        }
    }

    private static void deliverError(Callback callback, String message, int statusCode) {
        if (callback != null) {
            callback.onError(message == null ? "Unknown error" : message, statusCode);
        }
    }
}
