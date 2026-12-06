package org.telegram.messenger.rozygram;

import android.app.Activity;
import android.Manifest;
import android.content.pm.PackageManager;
import android.os.Build;
import android.app.AlertDialog;
import android.os.Bundle;
import android.content.Intent;
import android.net.Uri;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.widget.ImageView;
import android.graphics.BitmapFactory;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.UUID;
import java.util.ArrayList;

/**
 * First-party Rozygram entry screen. Uses Supabase Auth and Rozygram's own
 * conversations/messages tables; it does not open Telegram's login or dialogs.
 */
public class RozygramHomeActivity extends Activity {
    private static final int PICK_ATTACHMENT = 701;
    private LinearLayout root;
    private TextView status;
    private JSONObject session;
    private String userId;
    private String accessToken;
    private String activeConversationId;
    private String activeConversationTitle;
    private EditText activeMessageInput;
    private SupabaseRealtimeClient realtimeClient;
    private JSONArray loadedMessages = new JSONArray();
    private Button loadOlderButton;
    private boolean loadingOlderMessages;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().setStatusBarColor(0xFF111827);
        getWindow().setNavigationBarColor(0xFF111827);
        buildBase();
        status.setText("Подключаем Rozygram…");
        restoreSession();
    }

    private void buildBase() {
        root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(16), dp(14), dp(16), dp(12));
        root.setBackgroundColor(0xFF101827);
        setContentView(root);
        TextView title = new TextView(this);
        title.setText("rozygram");
        title.setTextColor(0xFFFFFFFF);
        title.setTextSize(28);
        title.setGravity(Gravity.CENTER_VERTICAL);
        root.addView(title, matchWrap());
        status = new TextView(this);
        status.setTextColor(0xFFCBD5E1);
        status.setTextSize(14);
        status.setPadding(0, dp(8), 0, dp(8));
        root.addView(status, matchWrap());
    }

    private void restoreSession() {
        SupabaseSessionManager.restoreSession(this, new SupabaseSessionManager.Callback() {
            @Override public void onSuccess(JSONObject response) {
                try {
                    session = SupabaseSessionStore.loadSession(RozygramHomeActivity.this);
                    if (session == null) { showLogin(); return; }
                    JSONObject user = session.optJSONObject("user");
                    userId = user == null ? "" : user.optString("id", "");
                    accessToken = session.optString("access_token", "");
                    if (userId.isEmpty() || accessToken.isEmpty()) { showLogin(); return; }
                    showChats();
                } catch (Exception e) { showLogin(); }
            }
            @Override public void onError(String message, int code) {
                try {
                    session = SupabaseSessionStore.loadSession(RozygramHomeActivity.this);
                    if (session != null && !session.optString("access_token").isEmpty()
                            && code != 400 && code != 401) {
                        JSONObject user = session.optJSONObject("user");
                        userId = user == null ? "" : user.optString("id", "");
                        accessToken = session.optString("access_token", "");
                        if (!userId.isEmpty() && !accessToken.isEmpty()) { showChats(); return; }
                    }
                } catch (Exception ignored) {}
                showLogin();
            }
        });
    }

    private void showLogin() {
        closeRealtime();
        root.removeViews(2, Math.max(0, root.getChildCount() - 2));
        status.setText("Вход по номеру телефона");
        EditText phone = new EditText(this);
        phone.setSingleLine(true);
        phone.setInputType(InputType.TYPE_CLASS_PHONE);
        phone.setHint("+31612345678");
        styleInput(phone);
        root.addView(phone, matchWrap());
        Button sendCode = button("Получить SMS-код");
        root.addView(sendCode, matchWrap());
        EditText code = new EditText(this);
        code.setSingleLine(true);
        code.setInputType(InputType.TYPE_CLASS_NUMBER);
        code.setHint("Код из SMS");
        styleInput(code);
        code.setVisibility(View.GONE);
        root.addView(code, matchWrap());
        Button verify = button("Подтвердить номер");
        verify.setVisibility(View.GONE);
        root.addView(verify, matchWrap());

        sendCode.setOnClickListener(v -> {
            String number = phone.getText().toString().trim();
            status.setText("Отправляем SMS…");
            sendCode.setEnabled(false);
            SupabaseSessionManager.requestPhoneCode(number, new SupabaseSessionManager.Callback() {
                @Override public void onSuccess(JSONObject response) {
                    status.setText("Код отправлен на " + number);
                    code.setVisibility(View.VISIBLE);
                    verify.setVisibility(View.VISIBLE);
                    sendCode.setEnabled(true);
                    code.requestFocus();
                }
                @Override public void onError(String message, int codeStatus) {
                    status.setText("Не удалось отправить SMS");
                    sendCode.setEnabled(true);
                    toast(message);
                }
            });
        });

        verify.setOnClickListener(v -> {
            String number = phone.getText().toString().trim();
            String sms = code.getText().toString().trim();
            status.setText("Проверяем код…");
            verify.setEnabled(false);
            SupabaseSessionManager.verifyPhoneCode(this, number, sms,
                    new SupabaseSessionManager.Callback() {
                @Override public void onSuccess(JSONObject response) {
                    verify.setEnabled(true);
                    try {
                        session = SupabaseSessionStore.loadSession(RozygramHomeActivity.this);
                        JSONObject user = session == null ? null : session.optJSONObject("user");
                        userId = user == null ? "" : user.optString("id", "");
                        accessToken = session == null ? "" : session.optString("access_token", "");
                        if (userId.isEmpty() || accessToken.isEmpty()) {
                            status.setText("Сессия не получена");
                            return;
                        }
                        showChats();
                    } catch (Exception e) {
                        status.setText("Не удалось открыть сессию");
                    }
                }
                @Override public void onError(String message, int codeStatus) {
                    verify.setEnabled(true);
                    status.setText("Проверка не прошла");
                    toast(message);
                }
            });
        });
    }

    private void requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 703);
        }
    }

    private void showChats() {
        closeRealtime();
        RozygramPushManager.registerCurrentToken(this, userId, accessToken);
        requestNotificationPermissionIfNeeded();
        activeConversationId = null;
        loadOlderButton = null;
        loadedMessages = new JSONArray();
        root.removeViews(2, Math.max(0, root.getChildCount() - 2));
        status.setText("Ваши чаты Rozygram");
        LinearLayout actions = new LinearLayout(this);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        Button refresh = button("Обновить");
        Button group = button("Группа");
        Button profile = button("Профиль");
        Button signOut = button("Выйти");
        actions.addView(refresh, new LinearLayout.LayoutParams(0, dp(46), 1));
        actions.addView(group, new LinearLayout.LayoutParams(0, dp(46), 1));
        actions.addView(profile, new LinearLayout.LayoutParams(0, dp(46), 1));
        actions.addView(signOut, new LinearLayout.LayoutParams(0, dp(46), 1));
        root.addView(actions, matchWrap());
        EditText search = new EditText(this);
        search.setSingleLine(true);
        search.setHint("Найти пользователя по имени или @username");
        styleInput(search);
        root.addView(search, matchWrap());
        Button find = button("Найти пользователя");
        root.addView(find, matchWrap());
        ScrollView scroll = new ScrollView(this);
        LinearLayout list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        scroll.addView(list);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        refresh.setOnClickListener(v -> loadChats(list));
        group.setOnClickListener(v -> showCreateGroupDialog());
        profile.setOnClickListener(v -> editProfile());
        signOut.setOnClickListener(v -> {
            RozygramPushManager.unregisterCurrentToken(this, accessToken);
            SupabaseSessionManager.signOut(this, new SupabaseSessionManager.Callback() {
                @Override public void onSuccess(JSONObject response) { showLogin(); }
                @Override public void onError(String message, int code) { showLogin(); }
            });
        });
        find.setOnClickListener(v -> {
            status.setText("Ищем пользователей…");
            SupabaseMessagingClient.searchUsers(search.getText().toString(), accessToken,
                    new SupabaseMessagingClient.Callback() {
                @Override public void onSuccess(JSONArray data) {
                    list.removeAllViews();
                    status.setText("Результаты поиска: " + data.length());
                    for (int i = 0; i < data.length(); i++) {
                        JSONObject person = data.optJSONObject(i);
                        if (person == null) continue;
                        String peerId = person.optString("id");
                        String name = person.optString("display_name", person.optString("username", "Пользователь"));
                        String username = person.optString("username", "");
                        Button row = button(name + (username.isEmpty() ? "" : "  @" + username));
                        list.addView(row, matchWrap());
                        row.setOnClickListener(view -> createDirect(peerId, name));
                    }
                }
                @Override public void onError(String message, int code) {
                    status.setText("Поиск не выполнен");
                    toast(message);
                }
            });
        });
        loadChats(list);
    }

    private void showCreateGroupDialog() {
        LinearLayout form = new LinearLayout(this);
        form.setOrientation(LinearLayout.VERTICAL);
        form.setPadding(dp(18), dp(8), dp(18), 0);
        EditText title = new EditText(this);
        title.setSingleLine(true);
        title.setHint("Название группы");
        EditText members = new EditText(this);
        members.setHint("username участников через запятую");
        form.addView(title, matchWrap());
        form.addView(members, matchWrap());
        new AlertDialog.Builder(this)
                .setTitle("Новая группа")
                .setMessage("Участники должны иметь аккаунт Rozygram. Свой username можно посмотреть в профиле.")
                .setView(form)
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Создать", (dialog, which) -> {
                    String groupTitle = title.getText().toString().trim();
                    String rawMembers = members.getText().toString().trim();
                    if (groupTitle.isEmpty() || rawMembers.isEmpty()) {
                        toast("Укажите название и хотя бы одного участника");
                        return;
                    }
                    String[] names = rawMembers.split(",");
                    ArrayList<String> ids = new ArrayList<>();
                    ids.add(userId);
                    resolveGroupMembers(names, 0, ids, groupTitle);
                }).show();
    }

    private void resolveGroupMembers(String[] names, int index, ArrayList<String> ids, String groupTitle) {
        if (index >= names.length) {
            if (ids.size() < 2) { toast("Добавьте хотя бы одного другого пользователя"); return; }
            if (ids.size() > 100) { toast("В группе может быть не более 100 участников"); return; }
            String[] memberIds = ids.toArray(new String[0]);
            status.setText("Создаём группу…");
            SupabaseMessagingClient.createConversation("group", groupTitle, memberIds, accessToken,
                    new SupabaseMessagingClient.IdCallback() {
                @Override public void onSuccess(String id) { openConversation(id, groupTitle); }
                @Override public void onError(String message, int code) { toast(message); }
            });
            return;
        }
        String username = names[index].trim().replaceFirst("^@", "");
        if (username.isEmpty()) {
            resolveGroupMembers(names, index + 1, ids, groupTitle);
            return;
        }
        SupabaseMessagingClient.searchUsers(username, accessToken,
                new SupabaseMessagingClient.Callback() {
            @Override public void onSuccess(JSONArray results) {
                String foundId = null;
                for (int i = 0; i < results.length(); i++) {
                    JSONObject profile = results.optJSONObject(i);
                    if (profile != null && username.equalsIgnoreCase(profile.optString("username"))) {
                        foundId = profile.optString("id");
                        break;
                    }
                }
                if (foundId == null) {
                    toast("Не найден пользователь @" + username);
                    return;
                }
                if (!ids.contains(foundId)) ids.add(foundId);
                resolveGroupMembers(names, index + 1, ids, groupTitle);
            }
            @Override public void onError(String message, int code) { toast(message); }
        });
    }

    private void editProfile() {
        SupabaseMessagingClient.getMyProfile(userId, accessToken,
                new SupabaseMessagingClient.Callback() {
            @Override public void onSuccess(JSONArray data) {
                JSONObject current = data.optJSONObject(0);
                if (current == null) { toast("Профиль не найден"); return; }
                LinearLayout form = new LinearLayout(RozygramHomeActivity.this);
                form.setOrientation(LinearLayout.VERTICAL);
                form.setPadding(dp(18), dp(8), dp(18), 0);
                EditText username = new EditText(RozygramHomeActivity.this);
                username.setSingleLine(true);
                username.setHint("username");
                username.setText(current.optString("username", ""));
                EditText displayName = new EditText(RozygramHomeActivity.this);
                displayName.setSingleLine(true);
                displayName.setHint("Имя");
                displayName.setText(current.optString("display_name", ""));
                EditText bio = new EditText(RozygramHomeActivity.this);
                bio.setHint("О себе");
                bio.setText(current.optString("bio", ""));
                form.addView(username, matchWrap());
                form.addView(displayName, matchWrap());
                form.addView(bio, matchWrap());
                new AlertDialog.Builder(RozygramHomeActivity.this)
                        .setTitle("Профиль Rozygram")
                        .setView(form)
                        .setNegativeButton("Отмена", null)
                        .setPositiveButton("Сохранить", (dialog, which) -> {
                            SupabaseMessagingClient.updateMyProfile(
                                    username.getText().toString().trim(),
                                    displayName.getText().toString().trim(),
                                    bio.getText().toString().trim(),
                                    accessToken,
                                    new SupabaseMessagingClient.Callback() {
                                @Override public void onSuccess(JSONArray ignored) {
                                    status.setText("Профиль обновлён");
                                    toast("Сохранено");
                                }
                                @Override public void onError(String message, int code) { toast(message); }
                            });
                        }).show();
            }
            @Override public void onError(String message, int code) { toast(message); }
        });
    }

    private void loadChats(LinearLayout list) {
        status.setText("Загружаем чаты…");
        SupabaseMessagingClient.getMyConversations(userId, accessToken,
                new SupabaseMessagingClient.Callback() {
            @Override public void onSuccess(JSONArray data) {
                list.removeAllViews();
                status.setText("Чатов: " + data.length());
                for (int i = 0; i < data.length(); i++) {
                    JSONObject rowData = data.optJSONObject(i);
                    if (rowData == null) continue;
                    JSONObject conversation = rowData.optJSONObject("conversation");
                    if (conversation == null) continue;
                    String id = conversation.optString("id");
                    String kind = conversation.optString("kind", "direct");
                    String title = conversation.optString("title");
                    final String chatTitle = title.isEmpty() ? "Личный чат" : title;
                    Button row = button((kind.equals("group") ? "Группа · " : "") + chatTitle);
                    list.addView(row, matchWrap());
                    row.setOnClickListener(v -> openConversation(id, chatTitle));
                }
            }
            @Override public void onError(String message, int code) {
                status.setText("Не удалось загрузить чаты");
                toast(message);
            }
        });
    }

    private void createDirect(String peerId, String name) {
        status.setText("Создаём личный чат…");
        SupabaseMessagingClient.createDirectConversation(peerId, accessToken,
                new SupabaseMessagingClient.IdCallback() {
            @Override public void onSuccess(String id) { openConversation(id, name); }
            @Override public void onError(String message, int code) { toast(message); }
        });
    }

    private void openConversation(String id, String title) {
        closeRealtime();
        activeConversationId = id;
        activeConversationTitle = title;
        root.removeViews(2, Math.max(0, root.getChildCount() - 2));
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        Button back = button("← Чаты");
        TextView heading = new TextView(this);
        heading.setText(title);
        heading.setTextColor(0xFFFFFFFF);
        heading.setTextSize(18);
        heading.setGravity(Gravity.CENTER_VERTICAL);
        header.addView(back, new LinearLayout.LayoutParams(dp(110), dp(48)));
        header.addView(heading, new LinearLayout.LayoutParams(0, dp(48), 1));
        root.addView(header, matchWrap());
        back.setOnClickListener(v -> showChats());
        loadedMessages = new JSONArray();
        loadingOlderMessages = false;
        loadOlderButton = button("Загрузить предыдущие сообщения");
        loadOlderButton.setEnabled(false);
        root.addView(loadOlderButton, matchWrap());
        ScrollView scroll = new ScrollView(this);
        LinearLayout messages = new LinearLayout(this);
        messages.setOrientation(LinearLayout.VERTICAL);
        scroll.addView(messages);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        loadOlderButton.setOnClickListener(v -> loadOlderMessages(id, messages, scroll));
        LinearLayout composer = new LinearLayout(this);
        composer.setOrientation(LinearLayout.HORIZONTAL);
        EditText input = new EditText(this);
        input.setSingleLine(true);
        input.setHint("Сообщение…");
        styleInput(input);
        activeMessageInput = input;
        Button attach = button("📎");
        Button send = button("➤");
        composer.addView(input, new LinearLayout.LayoutParams(0, dp(52), 1));
        composer.addView(attach, new LinearLayout.LayoutParams(dp(54), dp(52)));
        composer.addView(send, new LinearLayout.LayoutParams(dp(58), dp(52)));
        root.addView(composer, matchWrap());
        loadMessages(id, messages);
        realtimeClient = new SupabaseRealtimeClient();
        realtimeClient.subscribe(id, accessToken, new SupabaseRealtimeClient.Callback() {
            @Override public void onConnected() {
                status.setText(activeConversationTitle + " · онлайн");
            }
            @Override public void onChange(JSONObject change) {
                loadMessages(id, messages);
            }
            @Override public void onError(String message) {
                status.setText(activeConversationTitle + " · переподключение");
            }
            @Override public void onClosed() {}
        });
        attach.setOnClickListener(v -> {
            Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            picker.addCategory(Intent.CATEGORY_OPENABLE);
            picker.setType("*/*");
            startActivityForResult(picker, PICK_ATTACHMENT);
        });
        send.setOnClickListener(v -> {
            String text = input.getText().toString().trim();
            if (text.isEmpty()) return;
            send.setEnabled(false);
            SupabaseMessagingClient.sendTextMessage(id, userId, text, accessToken,
                    new SupabaseMessagingClient.Callback() {
                @Override public void onSuccess(JSONArray data) {
                    input.setText("");
                    send.setEnabled(true);
                    loadMessages(id, messages);
                }
                @Override public void onError(String message, int code) {
                    send.setEnabled(true);
                    toast(message);
                }
            });
        });
    }

    private void loadMessages(String id, LinearLayout messages) {
        status.setText(activeConversationTitle);
        SupabaseMessagingClient.getMessages(id, accessToken, 100,
                new SupabaseMessagingClient.Callback() {
            @Override public void onSuccess(JSONArray data) {
                loadedMessages = data;
                renderMessages(id, messages, data, true);
                if (loadOlderButton != null) {
                    boolean hasOlder = data.length() >= 100;
                    loadOlderButton.setEnabled(hasOlder);
                    loadOlderButton.setText(hasOlder
                            ? "Загрузить предыдущие сообщения" : "Больше предыдущих сообщений нет");
                }
            }
            @Override public void onError(String message, int code) { toast(message); }
        });
    }

    private void loadOlderMessages(String id, LinearLayout messages, ScrollView scroll) {
        if (loadingOlderMessages || loadedMessages.length() == 0) return;
        JSONObject oldest = loadedMessages.optJSONObject(loadedMessages.length() - 1);
        if (oldest == null) return;
        String cursorCreatedAt = oldest.optString("created_at", "");
        String cursorMessageId = oldest.optString("id", "");
        if (cursorCreatedAt.isEmpty() || cursorMessageId.isEmpty()) {
            toast("Не удалось определить начало истории сообщений");
            return;
        }

        loadingOlderMessages = true;
        int previousScrollY = scroll.getScrollY();
        int previousContentHeight = messages.getHeight();
        if (loadOlderButton != null) {
            loadOlderButton.setEnabled(false);
            loadOlderButton.setText("Загружаем…");
        }

        SupabaseMessagingClient.getMessagesBefore(id, cursorCreatedAt, cursorMessageId,
                accessToken, 100, new SupabaseMessagingClient.Callback() {
            @Override public void onSuccess(JSONArray older) {
                loadingOlderMessages = false;
                if (older.length() == 0) {
                    if (loadOlderButton != null) {
                        loadOlderButton.setText("Больше предыдущих сообщений нет");
                        loadOlderButton.setEnabled(false);
                    }
                    return;
                }

                JSONArray combined = new JSONArray();
                for (int i = 0; i < loadedMessages.length(); i++) {
                    combined.put(loadedMessages.optJSONObject(i));
                }
                for (int i = 0; i < older.length(); i++) {
                    combined.put(older.optJSONObject(i));
                }
                loadedMessages = combined;
                renderMessages(id, messages, combined, false);

                scroll.post(() -> {
                    int addedHeight = Math.max(0, messages.getHeight() - previousContentHeight);
                    scroll.scrollTo(0, previousScrollY + addedHeight);
                });
                if (loadOlderButton != null) {
                    boolean hasMore = older.length() >= 100;
                    loadOlderButton.setEnabled(hasMore);
                    loadOlderButton.setText(hasMore
                            ? "Загрузить предыдущие сообщения" : "Больше предыдущих сообщений нет");
                }
            }
            @Override public void onError(String message, int code) {
                loadingOlderMessages = false;
                if (loadOlderButton != null) {
                    loadOlderButton.setEnabled(true);
                    loadOlderButton.setText("Загрузить предыдущие сообщения");
                }
                toast(message);
            }
        });
    }

    private void renderMessages(String id, LinearLayout messages, JSONArray data, boolean markRead) {
        messages.removeAllViews();
        for (int i = data.length() - 1; i >= 0; i--) {
            JSONObject message = data.optJSONObject(i);
            if (message == null) continue;
            String sender = message.optString("sender_id");
            String body = message.optString("body");
            String type = message.optString("message_type", "text");
            String mediaPath = message.optString("media_path", "");
            if (body.isEmpty() && !"text".equals(type)) body = "Вложение: " + type;
            TextView bubble = new TextView(RozygramHomeActivity.this);
            bubble.setText((sender.equals(userId) ? "Вы: " : "") + body);
            bubble.setTextColor(0xFFFFFFFF);
            bubble.setTextSize(15);
            bubble.setPadding(dp(12), dp(10), dp(12), dp(10));
            bubble.setBackgroundColor(sender.equals(userId) ? 0xFF245B80 : 0xFF263449);
            LinearLayout.LayoutParams lp = matchWrap();
            lp.setMargins(0, dp(3), 0, dp(3));
            messages.addView(bubble, lp);
            if (sender.equals(userId) && "text".equals(type)) {
                final String messageId = message.optString("id");
                final String originalText = message.optString("body");
                bubble.setOnLongClickListener(view -> {
                    new AlertDialog.Builder(RozygramHomeActivity.this)
                            .setTitle("Сообщение")
                            .setItems(new String[]{"Изменить", "Удалить"}, (dialog, choice) -> {
                                if (choice == 0) {
                                    EditText edit = new EditText(RozygramHomeActivity.this);
                                    edit.setText(originalText);
                                    new AlertDialog.Builder(RozygramHomeActivity.this)
                                            .setTitle("Изменить сообщение")
                                            .setView(edit)
                                            .setNegativeButton("Отмена", null)
                                            .setPositiveButton("Сохранить", (d, w) ->
                                                    SupabaseMessagingClient.editTextMessage(
                                                            messageId, edit.getText().toString(),
                                                            accessToken, new SupabaseMessagingClient.Callback() {
                                                        @Override public void onSuccess(JSONArray ignored) {
                                                            loadMessages(id, messages);
                                                        }
                                                        @Override public void onError(String error, int code) { toast(error); }
                                                    })).show();
                                } else {
                                    new AlertDialog.Builder(RozygramHomeActivity.this)
                                            .setMessage("Удалить это сообщение?")
                                            .setNegativeButton("Отмена", null)
                                            .setPositiveButton("Удалить", (d, w) ->
                                                    SupabaseMessagingClient.deleteMessage(
                                                            messageId, accessToken, new SupabaseMessagingClient.Callback() {
                                                        @Override public void onSuccess(JSONArray ignored) {
                                                            loadMessages(id, messages);
                                                        }
                                                        @Override public void onError(String error, int code) { toast(error); }
                                                    })).show();
                                }
                            }).show();
                    return true;
                });
            }
            if ("image".equals(type) && !mediaPath.isEmpty()) {
                ImageView preview = new ImageView(RozygramHomeActivity.this);
                preview.setAdjustViewBounds(true);
                preview.setMaxHeight(dp(260));
                preview.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
                preview.setBackgroundColor(0xFF1E293B);
                LinearLayout.LayoutParams imageLp = new LinearLayout.LayoutParams(-1, dp(180));
                imageLp.setMargins(0, 0, 0, dp(8));
                messages.addView(preview, imageLp);
                SupabaseStorageClient.downloadFile(mediaPath, accessToken,
                        new SupabaseStorageClient.DownloadCallback() {
                    @Override public void onSuccess(byte[] bytes, String contentType) {
                        preview.setImageBitmap(BitmapFactory.decodeByteArray(bytes, 0, bytes.length));
                    }
                    @Override public void onError(String error, int code) {
                        preview.setContentDescription("Не удалось загрузить изображение");
                    }
                });
            }
        }
        if (markRead) {
            SupabaseMessagingClient.markConversationRead(id, userId, accessToken,
                    new SupabaseMessagingClient.Callback() {
                @Override public void onSuccess(JSONArray ignored) {}
                @Override public void onError(String message, int code) {}
            });
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != PICK_ATTACHMENT || resultCode != RESULT_OK || data == null || data.getData() == null) {
            return;
        }
        uploadSelectedFile(data.getData());
    }

    private void closeRealtime() {
        if (realtimeClient != null) {
            realtimeClient.close();
            realtimeClient = null;
        }
    }

    @Override
    protected void onDestroy() {
        closeRealtime();
        super.onDestroy();
    }

    private void uploadSelectedFile(Uri uri) {
        if (activeConversationId == null || userId == null || accessToken == null) {
            toast("Сначала откройте чат");
            return;
        }
        String mime = getContentResolver().getType(uri);
        if (mime == null) mime = "application/pdf";
        String messageType = mime.startsWith("image/") ? "image"
                : mime.startsWith("video/") ? "video" : "file";
        File temp = new File(getCacheDir(), "rozy_upload_" + UUID.randomUUID());
        try (InputStream input = getContentResolver().openInputStream(uri);
             FileOutputStream output = new FileOutputStream(temp)) {
            if (input == null) throw new IllegalStateException("Не удалось открыть файл");
            byte[] buffer = new byte[16384];
            int count;
            while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
        } catch (Exception e) {
            toast(e.getMessage());
            return;
        }
        status.setText("Загружаем вложение…");
        final String contentType = mime;
        SupabaseStorageClient.uploadFile(activeConversationId, userId, temp, contentType, accessToken,
                new SupabaseStorageClient.UploadCallback() {
            @Override public void onSuccess(String storagePath) {
                temp.delete();
                String caption = activeMessageInput == null ? "" : activeMessageInput.getText().toString().trim();
                SupabaseMessagingClient.sendMediaMessage(activeConversationId, userId, storagePath,
                        messageType, caption, accessToken, new SupabaseMessagingClient.Callback() {
                    @Override public void onSuccess(JSONArray data) {
                        status.setText(activeConversationTitle);
                        if (activeMessageInput != null) activeMessageInput.setText("");
                        openConversation(activeConversationId, activeConversationTitle);
                    }
                    @Override public void onError(String message, int code) { toast(message); }
                });
            }
            @Override public void onError(String message, int code) {
                temp.delete();
                status.setText(activeConversationTitle);
                toast(message);
            }
        });
    }

    private Button button(String text) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(0xFFFFFFFF);
        b.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0xFF25638A));
        return b;
    }

    private void styleInput(EditText input) {
        input.setTextColor(0xFFFFFFFF);
        input.setHintTextColor(0xFF94A3B8);
        input.setPadding(dp(12), dp(8), dp(12), dp(8));
        input.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0xFF5C718A));
    }

    private LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(-1, -2);
    }

    private int dp(int value) {
        return (int) (value * getResources().getDisplayMetrics().density + 0.5f);
    }

    private void toast(String message) {
        Toast.makeText(this, message == null ? "Ошибка" : message, Toast.LENGTH_LONG).show();
    }
}
