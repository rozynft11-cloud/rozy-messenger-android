package org.telegram.messenger.rozygram;

import android.app.Application;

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
    }
}
