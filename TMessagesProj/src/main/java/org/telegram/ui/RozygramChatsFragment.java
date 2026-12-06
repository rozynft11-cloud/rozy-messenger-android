package org.telegram.ui;

import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;
import org.telegram.messenger.rozygram.SupabaseMessagingClient;
import org.telegram.messenger.rozygram.SupabaseProfileClient;
import org.telegram.messenger.rozygram.SupabaseSessionManager;
import org.telegram.messenger.rozygram.SupabaseSessionStore;
import org.telegram.messenger.rozygram.SupabaseStorageClient;
import org.telegram.messenger.rozygram.SupabaseRealtimeClient;
import org.telegram.ui.ActionBar.BaseFragment;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;

public final class RozygramChatsFragment extends BaseFragment {

    private Context context;
    private LinearLayout root;
    private LinearLayout content;
    private TextView status;
    private JSONObject session;
    private String userId;
    private String accessToken;
    private String activeConversationId;
    private static final int REQUEST_ROZYGRAM_MEDIA = 7412;
    private TextView activeMessagesView;
    private SupabaseRealtimeClient realtimeSubscription;

    @Override
    protected View createView(Context context) {
        this.context = context;
        root = new LinearLayout(context);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.rgb(246, 247, 250));
        root.setPadding(dp(16), dp(12), dp(16), dp(12));

        TextView heading = new TextView(context);
        heading.setText("rozygram");
        heading.setTextColor(Color.rgb(25, 30, 45));
        heading.setTextSize(27);
        heading.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        root.addView(heading, new LinearLayout.LayoutParams(-1, -2));

        status = new TextView(context);
        status.setText("Подключаем Rozygram…");
        status.setTextColor(Color.rgb(100, 110, 125));
        status.setTextSize(14);
        status.setPadding(0, dp(6), 0, dp(10));
        root.addView(status, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout actions = new LinearLayout(context);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        Button refresh = new Button(context);
        refresh.setText("Обновить");
        refresh.setOnClickListener(v -> loadConversations());
        actions.addView(refresh, new LinearLayout.LayoutParams(0, dp(48), 1));
        Button create = new Button(context);
        create.setText("Новый чат");
        create.setOnClickListener(v -> showCreateConversation());
        actions.addView(create, new LinearLayout.LayoutParams(0, dp(48), 1));
        Button blocked = new Button(context);
        blocked.setText("Блокировки");
        blocked.setOnClickListener(v -> showBlockedUsers());
        actions.addView(blocked, new LinearLayout.LayoutParams(0, dp(48), 1));
        root.addView(actions, new LinearLayout.LayoutParams(-1, -2));

        ScrollView scroll = new ScrollView(context);
        content = new LinearLayout(context);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setPadding(0, dp(8), 0, dp(24));
        scroll.addView(content, new ScrollView.LayoutParams(-1, -2));
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));

        restoreSession();
        return root;
    }

    @Override
    public void onFragmentDestroy() {
        if (realtimeSubscription != null) {
            realtimeSubscription.close();
            realtimeSubscription = null;
        }
        super.onFragmentDestroy();
    }

    private int dp(float value) {
        return (int) (value * context.getResources().getDisplayMetrics().density + 0.5f);
    }

    private void restoreSession() {
        status.setText("Проверяем защищённую сессию…");
        SupabaseSessionManager.restoreSession(context, new SupabaseSessionManager.Callback() {
            @Override
            public void onSuccess(JSONObject response) {
                session = response;
                JSONObject user = response.optJSONObject("user");
                userId = user == null ? "" : user.optString("id");
                accessToken = response.optString("access_token");
                if (userId.isEmpty() || accessToken.isEmpty()) {
                    status.setText("Не удалось прочитать аккаунт Rozygram");
                    return;
                }
                checkProfileSetup();
            }

            @Override
            public void onError(String message, int statusCode) {
                status.setText("Сессия не найдена или истекла: " + message);
                content.removeAllViews();
                addMessage("Войдите в Rozygram по номеру телефона, чтобы открыть свои чаты.");
            }
        });
    }

    private void checkProfileSetup() {
        SupabaseProfileClient.getMyProfile(userId, accessToken,
                new SupabaseProfileClient.Callback() {
                    @Override
                    public void onSuccess(JSONArray profiles) {
                        JSONObject profile = profiles.length() > 0 ? profiles.optJSONObject(0) : null;
                        if (profile != null && !profile.optString("username").isEmpty()) {
                            loadConversations();
                            return;
                        }
                        showProfileSetup();
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        status.setText("Не удалось загрузить профиль: " + message);
                        addMessage("Проверьте подключение и нажмите «Обновить».");
                    }
                });
    }

    private void showProfileSetup() {
        LinearLayout fields = new LinearLayout(context);
        fields.setOrientation(LinearLayout.VERTICAL);
        fields.setPadding(dp(16), dp(8), dp(16), 0);
        EditText name = new EditText(context);
        name.setHint("Ваше имя");
        name.setSingleLine(true);
        name.setText("Новый пользователь");
        fields.addView(name, new LinearLayout.LayoutParams(-1, -2));
        EditText username = new EditText(context);
        username.setHint("Username (например, rozy_user)");
        username.setSingleLine(true);
        username.setInputType(InputType.TYPE_CLASS_TEXT
                | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        fields.addView(username, new LinearLayout.LayoutParams(-1, -2));
        new AlertDialog.Builder(context)
                .setTitle("Настройте профиль Rozygram")
                .setMessage("Придумайте username, чтобы друзья могли найти вас")
                .setView(fields)
                .setCancelable(false)
                .setPositiveButton("Сохранить", (dialog, which) -> {
                    String displayName = name.getText().toString().trim();
                    String handle = username.getText().toString().trim();
                    if (handle.length() < 3 || !handle.matches("(?i)[a-z0-9_]{3,30}")) {
                        status.setText("Username: 3–30 символов, латинские буквы, цифры и _");
                        showProfileSetup();
                        return;
                    }
                    SupabaseProfileClient.saveMyProfile(userId, accessToken, handle,
                            displayName.isEmpty() ? "Пользователь" : displayName, "",
                            new SupabaseProfileClient.Callback() {
                                @Override
                                public void onSuccess(JSONArray saved) {
                                    loadConversations();
                                }

                                @Override
                                public void onError(String message, int statusCode) {
                                    status.setText("Не удалось сохранить профиль: " + message);
                                    showProfileSetup();
                                }
                            });
                }).show();
    }

    private void loadConversations() {
        if (realtimeSubscription != null) {
            realtimeSubscription.close();
            realtimeSubscription = null;
        }
        activeConversationId = null;
        activeMessagesView = null;
        if (userId == null || accessToken == null) {
            restoreSession();
            return;
        }
        status.setText("Загружаем чаты…");
        SupabaseMessagingClient.getMyConversations(userId, accessToken,
                new SupabaseMessagingClient.Callback() {
                    @Override
                    public void onSuccess(JSONArray data) {
                        content.removeAllViews();
                        status.setText("Ваши чаты: " + data.length());
                        if (data.length() == 0) {
                            addMessage("Пока чатов нет. Нажмите «Новый чат», чтобы начать.");
                            return;
                        }
                        for (int i = 0; i < data.length(); i++) {
                            JSONObject membership = data.optJSONObject(i);
                            JSONObject conversation = membership == null ? null
                                    : membership.optJSONObject("conversation");
                            if (conversation == null) {
                                continue;
                            }
                            final String id = conversation.optString("id");
                            String title = conversation.optString("title");
                            if (title.isEmpty()) {
                                title = "Личный чат";
                            }
                            addConversation(title, conversation.optString("kind"), id);
                        }
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        status.setText("Ошибка загрузки чатов");
                        addMessage(message);
                    }
                });
    }

    private void addConversation(String title, String kind, String id) {
        TextView item = new TextView(context);
        item.setText(title + "\n" + kind + "  ·  " + id);
        item.setTextColor(Color.rgb(35, 42, 58));
        item.setTextSize(16);
        item.setPadding(dp(16), dp(14), dp(16), dp(14));
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.WHITE);
        bg.setCornerRadius(dp(14));
        item.setBackground(bg);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.bottomMargin = dp(8);
        content.addView(item, lp);
        item.setOnClickListener(v -> openConversation(id, title));
    }

    private void addMessage(String text) {
        TextView item = new TextView(context);
        item.setText(text);
        item.setTextColor(Color.rgb(85, 95, 110));
        item.setTextSize(15);
        item.setPadding(dp(12), dp(14), dp(12), dp(14));
        content.addView(item, new LinearLayout.LayoutParams(-1, -2));
    }

    private void showBlockedUsers() {
        if (accessToken == null || accessToken.isEmpty()) {
            status.setText("Сначала войдите в Rozygram");
            return;
        }
        status.setText("Загружаем список блокировок…");
        SupabaseSessionManager.getBlockedUsers(context,
                new SupabaseSessionManager.BlockListCallback() {
                    @Override
                    public void onSuccess(JSONArray users) {
                        if (users.length() == 0) {
                            new AlertDialog.Builder(context)
                                    .setTitle("Блокировки")
                                    .setMessage("В вашем списке пока никого нет")
                                    .setPositiveButton("Закрыть", null)
                                    .show();
                            return;
                        }
                        String[] entries = new String[users.length()];
                        for (int i = 0; i < users.length(); i++) {
                            JSONObject item = users.optJSONObject(i);
                            entries[i] = item == null ? "Пользователь"
                                    : item.optString("blocked_id");
                        }
                        new AlertDialog.Builder(context)
                                .setTitle("Заблокированные пользователи")
                                .setItems(entries, (dialog, index) -> {
                                    JSONObject item = users.optJSONObject(index);
                                    if (item == null) return;
                                    String blockedId = item.optString("blocked_id");
                                    new AlertDialog.Builder(context)
                                            .setTitle("Разблокировать пользователя?")
                                            .setMessage(blockedId)
                                            .setNegativeButton("Отмена", null)
                                            .setPositiveButton("Разблокировать", (confirm, which) ->
                                                    SupabaseSessionManager.unblockUser(context, blockedId,
                                                            new SupabaseSessionManager.BlockListCallback() {
                                                                @Override
                                                                public void onSuccess(JSONArray result) {
                                                                    status.setText("Пользователь разблокирован");
                                                                    showBlockedUsers();
                                                                }

                                                                @Override
                                                                public void onError(String message, int statusCode) {
                                                                    status.setText("Ошибка: " + message);
                                                                }
                                                            }))
                                            .show();
                                }).show();
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        status.setText("Не удалось загрузить блокировки: " + message);
                    }
                });
    }

    private void showCreateConversation() {
        if (userId == null || userId.isEmpty() || accessToken == null) {
            addMessage("Сначала войдите в аккаунт Rozygram.");
            return;
        }
        EditText searchField = new EditText(context);
        searchField.setHint("Имя пользователя (username)");
        searchField.setSingleLine(true);
        new AlertDialog.Builder(context)
                .setTitle("Найти пользователя")
                .setMessage("Введите начало username, чтобы найти человека в Rozygram")
                .setView(searchField)
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Найти", (dialog, which) -> {
                    String query = searchField.getText().toString().trim();
                    SupabaseProfileClient.searchProfiles(query, accessToken,
                            new SupabaseProfileClient.Callback() {
                                @Override
                                public void onSuccess(JSONArray profiles) {
                                    JSONArray found = new JSONArray();
                                    java.util.ArrayList<String> labels = new java.util.ArrayList<>();
                                    for (int i = 0; i < profiles.length(); i++) {
                                        JSONObject profile = profiles.optJSONObject(i);
                                        if (profile == null || userId.equals(profile.optString("id"))) {
                                            continue;
                                        }
                                        found.put(profile);
                                        String name = profile.optString("display_name");
                                        String username = profile.optString("username");
                                        labels.add((name.isEmpty() ? "Пользователь" : name)
                                                + (username.isEmpty() ? "" : "  @" + username));
                                    }
                                    if (found.length() == 0) {
                                        status.setText("Пользователи не найдены");
                                        return;
                                    }
                                    String[] items = labels.toArray(new String[0]);
                                    new AlertDialog.Builder(context)
                                            .setTitle("Выберите пользователя")
                                            .setItems(items, (choiceDialog, index) -> {
                                                JSONObject selected = found.optJSONObject(index);
                                                if (selected == null) return;
                                                String peerId = selected.optString("id");
                                                String peerName = selected.optString("display_name");
                                                String[] actions = {"Открыть чат", "Заблокировать пользователя"};
                                                new AlertDialog.Builder(context)
                                                        .setTitle(peerName.isEmpty() ? "Пользователь Rozygram" : peerName)
                                                        .setItems(actions, (actionDialog, actionIndex) -> {
                                                            if (actionIndex == 1) {
                                                                new AlertDialog.Builder(context)
                                                                        .setTitle("Заблокировать пользователя?")
                                                                        .setMessage("Этот пользователь будет добавлен в ваш список блокировки.")
                                                                        .setNegativeButton("Отмена", null)
                                                                        .setPositiveButton("Заблокировать", (confirmDialog, which) ->
                                                                                SupabaseSessionManager.blockUser(context, peerId,
                                                                                        new SupabaseSessionManager.BlockListCallback() {
                                                                                            @Override
                                                                                            public void onSuccess(JSONArray result) {
                                                                                                status.setText("Пользователь заблокирован");
                                                                                            }

                                                                                            @Override
                                                                                            public void onError(String message, int statusCode) {
                                                                                                status.setText("Ошибка блокировки: " + message);
                                                                                            }
                                                                                        })).show();
                                                                return;
                                                            }
                                                            SupabaseMessagingClient.createConversation("direct", "",
                                                                    new String[]{userId, peerId}, accessToken,
                                                                    new SupabaseMessagingClient.IdCallback() {
                                                                        @Override
                                                                        public void onSuccess(String conversationId) {
                                                                            openConversation(conversationId,
                                                                                    peerName.isEmpty() ? "Личный чат" : peerName);
                                                                        }

                                                                        @Override
                                                                        public void onError(String message, int statusCode) {
                                                                            status.setText("Не удалось создать чат: " + message);
                                                                        }
                                                                    });
                                                        }).show();
                                            }).show();
                                }

                                @Override
                                public void onError(String message, int statusCode) {
                                    status.setText("Поиск не выполнен: " + message);
                                }
                            });
                }).show();
    }

    private void openConversation(String conversationId, String title) {
        if (realtimeSubscription != null) {
            realtimeSubscription.close();
            realtimeSubscription = null;
        }
        activeConversationId = conversationId;
        content.removeAllViews();
        status.setText(title);
        Button back = new Button(context);
        back.setText("← Все чаты");
        back.setOnClickListener(v -> loadConversations());
        content.addView(back, new LinearLayout.LayoutParams(-1, -2));
        Button refresh = new Button(context);
        refresh.setText("Обновить сообщения");
        content.addView(refresh, new LinearLayout.LayoutParams(-1, -2));
        TextView messages = new TextView(context);
        messages.setText("Загружаем сообщения…");
        messages.setTextColor(Color.rgb(45, 55, 70));
        messages.setTextSize(15);
        messages.setPadding(0, dp(10), 0, dp(10));
        content.addView(messages, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout composer = new LinearLayout(context);
        composer.setGravity(Gravity.CENTER_VERTICAL);
        EditText input = new EditText(context);
        input.setHint("Сообщение");
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        composer.addView(input, new LinearLayout.LayoutParams(0, -2, 1));
        Button attach = new Button(context);
        attach.setText("＋");
        attach.setContentDescription("Прикрепить фото, видео или файл");
        composer.addView(attach, new LinearLayout.LayoutParams(-2, dp(52)));
        Button send = new Button(context);
        send.setText("Отправить");
        composer.addView(send, new LinearLayout.LayoutParams(-2, dp(52)));
        content.addView(composer, new LinearLayout.LayoutParams(-1, -2));
        activeMessagesView = messages;
        attach.setOnClickListener(v -> {
            Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            picker.addCategory(Intent.CATEGORY_OPENABLE);
            picker.setType("*/*");
            startActivityForResult(picker, REQUEST_ROZYGRAM_MEDIA);
        });

        send.setOnClickListener(v -> {
            String body = input.getText().toString().trim();
            if (body.isEmpty()) return;
            send.setEnabled(false);
            SupabaseMessagingClient.sendTextMessage(conversationId, userId, body,
                    accessToken, new SupabaseMessagingClient.Callback() {
                        @Override
                        public void onSuccess(JSONArray result) {
                            input.setText("");
                            send.setEnabled(true);
                            refreshMessages(conversationId, messages);
                        }

                        @Override
                        public void onError(String message, int statusCode) {
                            send.setEnabled(true);
                            status.setText("Не удалось отправить: " + message);
                        }
                    });
        });
        refresh.setOnClickListener(v -> refreshMessages(conversationId, messages));
        refreshMessages(conversationId, messages);
        realtimeSubscription = new SupabaseRealtimeClient();
        realtimeSubscription.subscribe(conversationId, accessToken, new SupabaseRealtimeClient.Callback() {
                    @Override
                    public void onConnected() {
                        status.setText(title + " · онлайн-обновления включены");
                    }
                    @Override
                    public void onChange(JSONObject event) {
                        refreshMessages(conversationId, messages);
                    }
                    @Override
                    public void onError(String message) {
                        status.setText(title + " · " + message + " (можно обновить вручную)");
                    }
                    @Override
                    public void onClosed() {
                        // The subscription is closed when the user leaves this conversation.
                    }
                });
    }


    @Override
    public void onActivityResultFragment(int requestCode, int resultCode, Intent data) {
        if (requestCode != REQUEST_ROZYGRAM_MEDIA || resultCode != android.app.Activity.RESULT_OK
                || data == null || data.getData() == null) return;
        uploadSelectedMedia(data.getData());
    }

    private void uploadSelectedMedia(Uri uri) {
        if (activeConversationId == null || userId == null || accessToken == null) {
            status.setText("Сначала откройте чат");
            return;
        }
        try {
            android.app.Activity activity = getParentActivity();
            if (activity == null) return;
            String mime = activity.getContentResolver().getType(uri);
            if (mime == null) mime = "application/octet-stream";
            final String contentType = mime;
            status.setText("Подготавливаем файл…");
            File temp = File.createTempFile("rozygram_media_", ".upload", activity.getCacheDir());
            long total = 0;
            try (InputStream input = activity.getContentResolver().openInputStream(uri);
                 FileOutputStream output = new FileOutputStream(temp)) {
                if (input == null) throw new IllegalStateException("Не удалось открыть выбранный файл");
                byte[] buffer = new byte[16384];
                int count;
                while ((count = input.read(buffer)) != -1) {
                    total += count;
                    if (total > 20L * 1024L * 1024L) {
                        throw new IllegalArgumentException("Максимальный размер файла — 20 МБ");
                    }
                    output.write(buffer, 0, count);
                }
            } catch (Exception e) {
                temp.delete();
                throw e;
            }
            final File upload = temp;
            final String type = contentType.startsWith("image/") ? "image"
                    : contentType.startsWith("video/") ? "video" : "file";
            SupabaseStorageClient.uploadFile(activeConversationId, userId, upload,
                    contentType, accessToken, new SupabaseStorageClient.UploadCallback() {
                        @Override
                        public void onSuccess(String storagePath) {
                            upload.delete();
                            status.setText("Файл загружен, отправляем сообщение…");
                            SupabaseMessagingClient.sendMediaMessage(activeConversationId, userId,
                                    storagePath, type, "", accessToken,
                                    new SupabaseMessagingClient.Callback() {
                                        @Override
                                        public void onSuccess(JSONArray result) {
                                            status.setText("Файл отправлен");
                                            if (activeMessagesView != null) {
                                                refreshMessages(activeConversationId, activeMessagesView);
                                            }
                                        }
                                        @Override
                                        public void onError(String message, int statusCode) {
                                            SupabaseStorageClient.deleteFile(storagePath, accessToken, null);
                                            status.setText("Файл не отправлен: " + message);
                                        }
                                    });
                        }
                        @Override
                        public void onError(String message, int statusCode) {
                            upload.delete();
                            status.setText("Не удалось загрузить файл: " + message);
                        }
                    });
        } catch (Exception e) {
            status.setText(e.getMessage() == null ? "Не удалось подготовить файл" : e.getMessage());
        }
    }

    private void refreshMessages(String conversationId, TextView target) {
        SupabaseMessagingClient.getMessages(conversationId, accessToken, 80,
                new SupabaseMessagingClient.Callback() {
                    @Override
                    public void onSuccess(JSONArray data) {
                        if (!conversationId.equals(activeConversationId)) return;
                        StringBuilder text = new StringBuilder();
                        for (int i = data.length() - 1; i >= 0; i--) {
                            JSONObject item = data.optJSONObject(i);
                            if (item == null) continue;
                            String sender = item.optString("sender_id");
                            text.append(sender.equals(userId) ? "Вы: " : "Пользователь: ")
                                    .append(item.optString("body")).append("\n\n");
                        }
                        target.setText(text.length() == 0 ? "Сообщений пока нет" : text.toString());
                        SupabaseMessagingClient.markConversationRead(
                                conversationId, userId, accessToken, null);
                    }

                    @Override
                    public void onError(String message, int statusCode) {
                        target.setText("Не удалось загрузить сообщения: " + message);
                    }
                });
    }
}
