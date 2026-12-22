# Arcus for Android

Install the signed test APK on Android 10 or later. Open Arcus on both devices on the same Wi-Fi network. Tap the arrow next to a device to send up to 30 files at once. Incoming files can be saved from the inbox or saved automatically to Download/Arcus or a folder selected in Settings. Android may restrict which folders the system picker offers.

Background reception uses a foreground service with an ongoing notification. It starts from Settings and stops when the duration expires, when you tap End now, or when Android stops the service. Always means there is no app-defined time limit. A transfer still running when you leave Arcus or lock the phone also shows a notification until it ends. Clipboard sync is opt-in and reads the clipboard while the Arcus window has focus.

## Build

Releases are built without Gradle by `zsh scripts/build-android.sh` (Android SDK build-tools and platform 36, JDK 17 or later): with no option it makes a debug APK in `build/manual/`, `--release` a release APK signed with the release key. `build.gradle` holds the version number the script reads, and also lets Android Studio with Gradle 9.1 open and build this directory (`gradle assembleDebug`, APK in `build/outputs/apk/debug/`). Use the same signing key for subsequent updates to an installed APK.

## Test

`zsh scripts/test-android.sh` runs the tests in `test/` on the computer in about half a minute, without a device; they are not part of the APK.
It needs the same SDK and JDK as the build and the org.json jar; set `ANDROID_HOME`, `JAVA_HOME` or `ORG_JSON_JAR` if one is not found.
