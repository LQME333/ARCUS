#!/bin/zsh
# Builds a debug APK with the Android SDK command-line tools (no Gradle needed) and,
# with --install, updates the connected device while keeping its data.
set -euo pipefail
ROOT=${0:A:h:h}
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
if [[ -z "$SDK" || ! -d "$SDK/build-tools" ]]; then
  for candidate in "$HOME/Library/Android/sdk" /Applications/Unity/Hub/Editor/*/PlaybackEngines/AndroidPlayer/SDK(N); do
    [[ -d "$candidate/build-tools" ]] && SDK=$candidate && break
  done
fi
[[ -d "$SDK/build-tools" ]] || { echo "Android SDK not found; set ANDROID_HOME" >&2; exit 1; }
BT=$(ls -d "$SDK"/build-tools/*(/) | sort -V | tail -1)
JAR=$(ls "$SDK"/platforms/android-36*/android.jar | head -1)
SRC=$ROOT/android/src/main
OUT=$ROOT/android/build/manual
VERSION_CODE=$(sed -n 's/.*versionCode \([0-9]*\).*/\1/p' "$ROOT/android/build.gradle")
VERSION_NAME=$(sed -n "s/.*versionName '\(.*\)'.*/\1/p" "$ROOT/android/build.gradle")
rm -rf "$OUT"; mkdir -p "$OUT"/{gen,classes,dex}
sed 's|<manifest xmlns:android="http://schemas.android.com/apk/res/android">|<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="app.arcus.transfer">|' \
  "$SRC/AndroidManifest.xml" > "$OUT/AndroidManifest.xml"
"$BT/aapt2" compile --dir "$SRC/res" -o "$OUT/res.zip"
"$BT/aapt2" link -I "$JAR" --manifest "$OUT/AndroidManifest.xml" --min-sdk-version 29 --target-sdk-version 34 \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME" --compile-sdk-version-code 36 \
  --compile-sdk-version-name 16 --debug-mode --java "$OUT/gen" -o "$OUT/base.apk" "$OUT/res.zip"
javac -nowarn -Xlint:none -source 17 -target 17 -encoding UTF-8 -cp "$JAR" -d "$OUT/classes" \
  $(find "$SRC/java" "$OUT/gen" -name '*.java') 2>&1 | grep -v -e '^Note:' -e 'warning: \[options\]' || true
[[ -f "$OUT/classes/app/arcus/transfer/Home.class" ]] || { echo "Java compilation failed" >&2; exit 1; }
"$BT/d8" --min-api 29 --lib "$JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
cp "$OUT/base.apk" "$OUT/unsigned.apk"; (cd "$OUT/dex" && zip -q -j "$OUT/unsigned.apk" classes.dex)
"$BT/zipalign" -f -p 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"
# The standard Android debug keystore uses the well-known password "android".
"$BT/apksigner" sign --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --ks-key-alias androiddebugkey \
  --key-pass pass:android --out "$OUT/Arcus-Android-debug.apk" "$OUT/aligned.apk"
echo "$OUT/Arcus-Android-debug.apk"
if [[ "${1:-}" == "--install" ]]; then
  "$SDK/platform-tools/adb" install -r "$OUT/Arcus-Android-debug.apk"
  "$SDK/platform-tools/adb" shell am start -n app.arcus.transfer/.Home >/dev/null
fi
