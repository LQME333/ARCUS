# Arcus for Android

Install the signed test APK on Android 10 or later. Open Arcus on both devices on the same Wi-Fi network. Tap the arrow next to a device to send up to 30 files at once. Incoming files can be saved from the inbox or saved automatically to Download/Arcus or a folder selected in Settings. Android may restrict which folders the system picker offers.

Background reception uses a foreground service with an ongoing notification. It starts from Settings and stops when the duration expires, when you tap End now, or when Android stops the service. Always means there is no app-defined time limit. Clipboard sync is opt-in and reads the clipboard while the Arcus window has focus.

## Build

Open this directory in Android Studio with Android SDK 36, JDK 17 or later and Gradle 9.1. Build with `gradle assembleDebug`. The APK appears in `build/outputs/apk/debug/`. Use the same signing key for subsequent updates to an installed test APK.
