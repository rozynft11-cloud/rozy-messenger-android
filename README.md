# Rozygram for Android

Rozygram is an unofficial Android client based on the open-source Telegram for Android codebase. For now, chats, messages, accounts, groups, channels, media, and synchronization use Telegram's own infrastructure and MTProto protocol. This project does not use a separate Supabase messaging backend.

Rozygram is not affiliated with Telegram. Keep the Rozygram name and a distinct app icon; do not present this app as the official Telegram app or use Telegram's standard logo.

## Telegram API setup

- Obtain and configure an API ID and API hash for this application: https://core.telegram.org/api/obtaining_api_id
- Set the values in `TMessagesProj/src/main/java/org/telegram/messenger/BuildVars.java`.
- Configure Firebase Cloud Messaging for the Android application if push notifications are required. Firebase is used for push delivery only; Telegram remains the messaging backend.
- Follow Telegram's security guidance: https://core.telegram.org/mtproto/security_guidelines
- Publish modifications in accordance with the source code license (GNU GPL v.2 or later).

## Build

The standalone Android APK workflow builds:

```bash
./gradlew :TMessagesProj_AppStandalone:assembleAfatStandalone --no-daemon
```

Build requirements are listed in the upstream Telegram Android compilation guide. The repository's GitHub Actions workflow can also build the APK and upload it as an artifact.
