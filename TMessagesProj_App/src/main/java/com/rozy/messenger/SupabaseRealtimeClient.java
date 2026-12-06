package com.rozy.messenger;

import android.os.Handler;
import android.os.Looper;

import com.neovisionaries.ws.client.WebSocket;
import com.neovisionaries.ws.client.WebSocketAdapter;
import com.neovisionaries.ws.client.WebSocketException;
import com.neovisionaries.ws.client.WebSocketFactory;
import com.neovisionaries.ws.client.WebSocketFrame;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Supabase Realtime subscription for a single Rozygram conversation.
 *
 * Uses the project's authenticated user JWT for the channel join. Database RLS
 * remains the authority for message visibility. No Telegram MTProto connection
 * is used by this class.
 */
public final class SupabaseRealtimeClient {

    private static final String SUPABASE_HOST = "jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final int CONNECT_TIMEOUT_MS = 15000;
    private static final long HEARTBEAT_SECONDS = 25;

    private final Handler main = new Handler(Looper.getMainLooper());
    private ScheduledExecutorService scheduler;
    private final AtomicInteger refs = new AtomicInteger(1);
    private WebSocket socket;
    private ScheduledFuture<?> heartbeat;
    private ScheduledFuture<?> reconnectTask;
    private int reconnectAttempt;
    private Callback callback;
    private String conversationId;
    private String accessToken;
    private volatile boolean closed;

    public interface Callback {
        void onConnected();
        void onChange(JSONObject change);
        void onError(String message);
        void onClosed();
    }

    /**
     * Connects to the authenticated Postgres Changes stream for one conversation.
     * The caller should close this subscription when leaving the chat screen.
     */
    public synchronized void subscribe(String conversationId, String accessToken, Callback callback) {
        close();
        this.closed = false;
        this.callback = callback;
        if (conversationId == null || !conversationId.matches(
                "(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
                || accessToken == null || accessToken.trim().isEmpty()) {
            notifyError("A valid conversation and Rozygram session are required");
            return;
        }
        this.conversationId = conversationId;
        this.accessToken = accessToken;

        connectSocket();
    }

    private synchronized void connectSocket() {
        if (closed || conversationId == null || accessToken == null || callback == null) return;
        try {
            String encodedKey = URLEncoder.encode(PUBLISHABLE_KEY, "UTF-8");
            String endpoint = "wss://" + SUPABASE_HOST
                    + "/realtime/v1/websocket?apikey=" + encodedKey + "&vsn=1.0.0";
            WebSocket nextSocket = new WebSocketFactory()
                    .setConnectionTimeout(CONNECT_TIMEOUT_MS)
                    .createSocket(endpoint);
            nextSocket.addListener(new WebSocketAdapter() {
                @Override
                public void onConnected(WebSocket webSocket, Map<String, List<String>> headers) {
                    if (webSocket != socket) return;
                    sendJoin(webSocket);
                    startHeartbeat(webSocket);
                }

                @Override
                public void onTextMessage(WebSocket webSocket, String message) {
                    if (webSocket == socket) handleMessage(message);
                }

                @Override
                public void onConnectError(WebSocket webSocket, WebSocketException exception) {
                    if (webSocket != socket || closed) return;
                    notifyError(exception == null ? "Could not connect to Rozygram Realtime"
                            : exception.getMessage());
                    scheduleReconnect();
                }

                @Override
                public void onDisconnected(WebSocket webSocket, WebSocketFrame serverCloseFrame,
                                           WebSocketFrame clientCloseFrame, boolean closedByServer) {
                    if (webSocket != socket) return;
                    stopHeartbeat();
                    if (!closed) {
                        main.post(() -> {
                            if (callback != null) callback.onClosed();
                        });
                        scheduleReconnect();
                    }
                }
            });
            socket = nextSocket;
            nextSocket.connectAsynchronously();
        } catch (Exception e) {
            notifyError(e.getMessage() == null ? "Could not start Realtime connection" : e.getMessage());
            scheduleReconnect();
        }
    }

    private synchronized void scheduleReconnect() {
        if (closed || callback == null || conversationId == null || accessToken == null) return;
        if (reconnectTask != null && !reconnectTask.isDone()) return;
        if (scheduler != null) scheduler.shutdownNow();
        scheduler = Executors.newSingleThreadScheduledExecutor();
        long delaySeconds = Math.min(30L, 1L << Math.min(reconnectAttempt, 5));
        reconnectAttempt = Math.min(reconnectAttempt + 1, 5);
        reconnectTask = scheduler.schedule(() -> {
            synchronized (SupabaseRealtimeClient.this) {
                reconnectTask = null;
                if (closed) return;
                connectSocket();
            }
        }, delaySeconds, TimeUnit.SECONDS);
    }

    private void sendJoin(WebSocket webSocket) {
        try {
            JSONObject filter = new JSONObject();
            filter.put("event", "*");
            filter.put("schema", "public");
            filter.put("table", "messages");
            filter.put("filter", "conversation_id=eq." + conversationId);

            JSONArray changes = new JSONArray();
            changes.put(filter);

            JSONObject config = new JSONObject();
            config.put("broadcast", new JSONObject().put("ack", false).put("self", false));
            config.put("presence", new JSONObject().put("key", ""));
            config.put("postgres_changes", changes);

            JSONObject payload = new JSONObject();
            payload.put("config", config);
            payload.put("access_token", accessToken);

            JSONObject frame = new JSONObject();
            frame.put("topic", "realtime:public:messages");
            frame.put("event", "phx_join");
            frame.put("payload", payload);
            frame.put("ref", String.valueOf(refs.getAndIncrement()));
            webSocket.sendText(frame.toString());
        } catch (JSONException e) {
            notifyError("Could not prepare Rozygram Realtime subscription");
        }
    }

    private void handleMessage(String message) {
        try {
            JSONObject frame = new JSONObject(message);
            String event = frame.optString("event");
            JSONObject payload = frame.optJSONObject("payload");
            if ("phx_reply".equals(event) && payload != null) {
                String status = payload.optString("status");
                if ("ok".equals(status)) {
                    reconnectAttempt = 0;
                    main.post(() -> {
                        if (!closed && callback != null) callback.onConnected();
                    });
                } else if ("error".equals(status)) {
                    JSONObject response = payload.optJSONObject("response");
                    notifyError(response == null ? "Rozygram Realtime subscription was rejected"
                            : response.optString("reason", "Rozygram Realtime subscription was rejected"));
                }
                return;
            }

            if ("postgres_changes".equals(event) && payload != null) {
                JSONObject data = payload.optJSONObject("data");
                if (data != null) {
                    JSONObject record = data.optJSONObject("record");
                    JSONObject oldRecord = data.optJSONObject("old_record");
                    JSONObject change = new JSONObject();
                    change.put("type", data.optString("type"));
                    change.put("table", data.optString("table"));
                    change.put("schema", data.optString("schema"));
                    if (record != null) change.put("record", record);
                    if (oldRecord != null) change.put("old_record", oldRecord);
                    main.post(() -> {
                        if (!closed && callback != null) callback.onChange(change);
                    });
                }
            }
        } catch (Exception e) {
            notifyError("Could not read a Rozygram Realtime event");
        }
    }

    private void startHeartbeat(WebSocket webSocket) {
        stopHeartbeat();
        scheduler = Executors.newSingleThreadScheduledExecutor();
        heartbeat = scheduler.scheduleAtFixedRate(() -> {
            if (closed || !webSocket.isOpen()) return;
            try {
                JSONObject frame = new JSONObject();
                frame.put("topic", "phoenix");
                frame.put("event", "heartbeat");
                frame.put("payload", new JSONObject());
                frame.put("ref", String.valueOf(refs.getAndIncrement()));
                webSocket.sendText(frame.toString());
            } catch (JSONException ignored) {
                // A heartbeat is best-effort; the socket will report connection loss.
            }
        }, HEARTBEAT_SECONDS, HEARTBEAT_SECONDS, TimeUnit.SECONDS);
    }

    private synchronized void stopHeartbeat() {
        if (heartbeat != null) {
            heartbeat.cancel(true);
            heartbeat = null;
        }
        if (scheduler != null) {
            scheduler.shutdownNow();
            scheduler = null;
        }
        reconnectTask = null;
    }

    private void notifyError(String message) {
        main.post(() -> {
            if (!closed && callback != null) {
                callback.onError(message == null ? "Rozygram Realtime error" : message);
            }
        });
    }

    public synchronized void close() {
        closed = true;
        stopHeartbeat();
        if (socket != null) {
            try {
                socket.disconnect();
            } catch (Exception ignored) {
            }
            socket = null;
        }
        callback = null;
        conversationId = null;
        accessToken = null;
        reconnectAttempt = 0;
    }
}
