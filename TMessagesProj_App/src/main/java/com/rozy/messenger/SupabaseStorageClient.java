package com.rozy.messenger;

import android.os.Handler;
import android.os.Looper;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Private conversation media storage. Every request is scoped by Supabase Storage RLS. */
public final class SupabaseStorageClient {
    private static final String SUPABASE_URL = "https://jdspifgirznhyhcxtkdi.supabase.co";
    private static final String PUBLISHABLE_KEY = "sb_publishable_9HGb5Fgwbaz5ttDjxiJ1ZA_tFzVD2jC";
    private static final String BUCKET = "rozygram-media";
    private static final long MAX_FILE_SIZE = 20L * 1024L * 1024L;
    private static final ExecutorService EXECUTOR = Executors.newFixedThreadPool(2);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private SupabaseStorageClient() {}

    public interface UploadCallback {
        void onSuccess(String storagePath);
        void onError(String message, int statusCode);
    }

    public interface DownloadCallback {
        void onSuccess(byte[] bytes, String contentType);
        void onError(String message, int statusCode);
    }

    public interface ActionCallback {
        void onComplete(boolean success, String message, int statusCode);
    }

    public static void uploadFile(String conversationId, String userId, File file,
                                  String contentType, String accessToken, UploadCallback callback) {
        if (!isUuid(conversationId) || !isUuid(userId) || !validToken(accessToken)
                || file == null || !file.isFile() || !file.canRead()) {
            uploadError(callback, "Проверьте файл и сессию Rozygram", 0);
            return;
        }
        if (file.length() <= 0 || file.length() > MAX_FILE_SIZE) {
            uploadError(callback, "Размер файла должен быть от 1 байта до 20 МБ", 0);
            return;
        }
        String extension = extensionFor(contentType);
        if (extension == null) {
            uploadError(callback, "Этот формат файла пока не поддерживается", 0);
            return;
        }
        String path = conversationId + "/" + userId + "/" + UUID.randomUUID() + "." + extension;
        EXECUTOR.execute(() -> {
            HttpURLConnection connection = null;
            try (InputStream input = new FileInputStream(file)) {
                URL url = new URL(SUPABASE_URL + "/storage/v1/object/" + BUCKET + "/" + path);
                connection = (HttpURLConnection) url.openConnection();
                connection.setRequestMethod("POST");
                connection.setConnectTimeout(20000);
                connection.setReadTimeout(60000);
                connection.setDoOutput(true);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                connection.setRequestProperty("Content-Type", contentType);
                connection.setRequestProperty("x-upsert", "false");
                try (OutputStream output = connection.getOutputStream()) {
                    byte[] buffer = new byte[16384];
                    int count;
                    while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
                }
                int code = connection.getResponseCode();
                if (code >= 200 && code < 300) {
                    MAIN.post(() -> { if (callback != null) callback.onSuccess(path); });
                } else {
                    String error = readText(connection.getErrorStream());
                    uploadError(callback, error.isEmpty() ? "Не удалось загрузить файл" : error, code);
                }
            } catch (Exception e) {
                uploadError(callback, e.getMessage() == null ? "Ошибка загрузки файла" : e.getMessage(), 0);
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    public static void downloadFile(String storagePath, String accessToken, DownloadCallback callback) {
        if (!validPath(storagePath) || !validToken(accessToken)) {
            downloadError(callback, "Недопустимый путь к файлу или сессия", 0);
            return;
        }
        EXECUTOR.execute(() -> {
            HttpURLConnection connection = null;
            try {
                URL url = new URL(SUPABASE_URL + "/storage/v1/object/authenticated/" + BUCKET + "/" + storagePath);
                connection = (HttpURLConnection) url.openConnection();
                connection.setRequestMethod("GET");
                connection.setConnectTimeout(15000);
                connection.setReadTimeout(60000);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                int code = connection.getResponseCode();
                if (code >= 200 && code < 300) {
                    byte[] data;
                    try (InputStream in = connection.getInputStream();
                         ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                        byte[] buffer = new byte[16384];
                        int count;
                        while ((count = in.read(buffer)) != -1) out.write(buffer, 0, count);
                        data = out.toByteArray();
                    }
                    String type = connection.getContentType();
                    MAIN.post(() -> { if (callback != null) callback.onSuccess(data, type); });
                } else {
                    downloadError(callback, readText(connection.getErrorStream()), code);
                }
            } catch (Exception e) {
                downloadError(callback, e.getMessage() == null ? "Ошибка скачивания файла" : e.getMessage(), 0);
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    public static void deleteFile(String storagePath, String accessToken, ActionCallback callback) {
        if (!validPath(storagePath) || !validToken(accessToken)) {
            actionResult(callback, false, "Недопустимый путь к файлу или сессия", 0);
            return;
        }
        EXECUTOR.execute(() -> {
            HttpURLConnection connection = null;
            try {
                URL url = new URL(SUPABASE_URL + "/storage/v1/object/" + BUCKET);
                connection = (HttpURLConnection) url.openConnection();
                connection.setRequestMethod("DELETE");
                connection.setConnectTimeout(15000);
                connection.setReadTimeout(30000);
                connection.setDoOutput(true);
                connection.setRequestProperty("apikey", PUBLISHABLE_KEY);
                connection.setRequestProperty("Authorization", "Bearer " + accessToken);
                connection.setRequestProperty("Content-Type", "application/json");
                String json = "{\"prefixes\":[\"" + storagePath + "\"]}";
                try (OutputStream out = connection.getOutputStream()) {
                    out.write(json.getBytes(StandardCharsets.UTF_8));
                }
                int code = connection.getResponseCode();
                actionResult(callback, code >= 200 && code < 300,
                        code >= 200 && code < 300 ? "Файл удалён" : readText(connection.getErrorStream()), code);
            } catch (Exception e) {
                actionResult(callback, false, e.getMessage() == null ? "Ошибка удаления файла" : e.getMessage(), 0);
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    private static String extensionFor(String type) {
        if ("image/jpeg".equals(type)) return "jpg";
        if ("image/png".equals(type)) return "png";
        if ("image/webp".equals(type)) return "webp";
        if ("image/gif".equals(type)) return "gif";
        if ("video/mp4".equals(type)) return "mp4";
        if ("video/webm".equals(type)) return "webm";
        if ("audio/mp4".equals(type)) return "m4a";
        if ("audio/mpeg".equals(type)) return "mp3";
        if ("audio/ogg".equals(type)) return "ogg";
        if ("audio/webm".equals(type)) return "webm";
        if ("application/pdf".equals(type)) return "pdf";
        if ("text/plain".equals(type)) return "txt";
        if ("application/zip".equals(type) || "application/x-zip-compressed".equals(type)) return "zip";
        if ("application/octet-stream".equals(type)) return "bin";
        if ("application/msword".equals(type)) return "doc";
        if ("application/vnd.openxmlformats-officedocument.wordprocessingml.document".equals(type)) return "docx";
        if ("application/vnd.ms-excel".equals(type)) return "xls";
        if ("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".equals(type)) return "xlsx";
        if ("application/vnd.openxmlformats-officedocument.presentationml.presentation".equals(type)) return "pptx";
        return null;
    }

    private static boolean validPath(String path) {
        return path != null && path.matches(
                "[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}/[0-9a-fA-F-]{36}\\.(jpg|png|webp|gif|mp4|m4a|mp3|ogg|webm|pdf|txt|zip|bin|doc|docx|xls|xlsx|pptx)");
    }
    private static boolean isUuid(String value) {
        return value != null && value.matches("(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    }
    private static boolean validToken(String token) { return token != null && !token.trim().isEmpty(); }
    private static String readText(InputStream stream) {
        if (stream == null) return "";
        try (InputStream in = stream; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] b = new byte[4096]; int n;
            while ((n = in.read(b)) != -1) out.write(b, 0, n);
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        } catch (Exception ignored) { return ""; }
    }
    private static void uploadError(UploadCallback cb, String msg, int code) {
        MAIN.post(() -> { if (cb != null) cb.onError(msg, code); });
    }
    private static void downloadError(DownloadCallback cb, String msg, int code) {
        MAIN.post(() -> { if (cb != null) cb.onError(msg, code); });
    }
    private static void actionResult(ActionCallback cb, boolean ok, String msg, int code) {
        MAIN.post(() -> { if (cb != null) cb.onComplete(ok, msg, code); });
    }
}
