package com.rozy.messenger;

import android.app.Application;
import android.util.Log;

import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseOptions;

/**
 * Minimal Rozygram process entry point.
 *
 * Deliberately does not initialize Telegram's ApplicationLoader, accounts,
 * networking stack, push service, or Telegram background workers.
 */
public final class RozygramApplication extends Application {
    @Override
    public void onCreate() {
        super.onCreate();
        // This Rozygram Firebase app is initialized explicitly so the existing
        // Telegram-derived build variants do not depend on Telegram's Firebase config.
        try {
            if (FirebaseApp.getApps(this).isEmpty()) {
                FirebaseOptions options = new FirebaseOptions.Builder()
                        .setApplicationId("1:1090246271366:android:81c192a718eba610708c07")
                        .setApiKey("AIzaSyBSricLV7GXlpgb4ulHVilvdaG5s746FiU")
                        .setProjectId("rozygram-b0506")
                        .setGcmSenderId("1090246271366")
                        .setStorageBucket("rozygram-b0506.firebasestorage.app")
                        .build();
                FirebaseApp.initializeApp(this, options);
            }
        } catch (Exception error) {
            Log.e("RozygramFirebase", "Firebase initialization failed; app startup will continue", error);
        }
    }
}
