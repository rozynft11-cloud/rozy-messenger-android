package org.telegram.messenger.rozygram;

import android.app.Application;
import android.util.Log;

import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseOptions;

/** Rozygram process entry point with explicit Firebase initialization. */
public final class RozygramApplication extends Application {
    @Override
    public void onCreate() {
        super.onCreate();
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
