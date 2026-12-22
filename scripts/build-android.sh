#!/bin/zsh
# Builds the APK with the Android SDK command-line tools (no Gradle needed).
#   (no option)  debug APK signed with the standard debug key
#   --install    debug APK, then updates the connected device while keeping its data
#   --release    release APK (not debuggable) signed with the release key in $ARCUS_KEYSTORE
#                (default ~/.android/arcus-release.jks, alias "arcus"). apksigner asks for the
#                password in the terminal; it is never stored in this repository or passed on the command line.
#   --transition release APK for a device that has a test (debug-signed) Arcus: it is signed so that Android lets it
#                replace that copy and keep its data, and from then on the published releases install normally.
#                Only for your own devices: do not publish it. Asks for the release password twice.
set -euo pipefail
ROOT=${0:A:h:h}
MODE=${1:-}
KEYSTORE=${ARCUS_KEYSTORE:-$HOME/.android/arcus-release.jks}
[[ "$MODE" == (|--install|--release|--transition) ]] || { echo "Unknown option: $MODE" >&2; exit 1; }
if [[ "$MODE" == (--release|--transition) && ! -f "$KEYSTORE" ]]; then echo "Release keystore not found: $KEYSTORE" >&2; exit 1; fi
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
# build.gradle is the one place for the version and the SDK levels, so this build and Android Studio's always agree.
MIN_SDK=$(sed -n 's/.*minSdk \([0-9]*\).*/\1/p' "$ROOT/android/build.gradle")
TARGET_SDK=$(sed -n 's/.*targetSdk \([0-9]*\).*/\1/p' "$ROOT/android/build.gradle")
[[ -n "$VERSION_CODE" && -n "$VERSION_NAME" && -n "$MIN_SDK" && -n "$TARGET_SDK" ]] || { echo "Cannot read the version or SDK levels from android/build.gradle" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"/{gen,classes,dex}
sed 's|<manifest xmlns:android="http://schemas.android.com/apk/res/android">|<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="app.arcus.transfer">|' \
  "$SRC/AndroidManifest.xml" > "$OUT/AndroidManifest.xml"
"$BT/aapt2" compile --dir "$SRC/res" -o "$OUT/res.zip"
"$BT/aapt2" link -I "$JAR" --manifest "$OUT/AndroidManifest.xml" --min-sdk-version "$MIN_SDK" --target-sdk-version "$TARGET_SDK" \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME" --compile-sdk-version-code 36 \
  --compile-sdk-version-name 16 $([[ "$MODE" == (--release|--transition) ]] || echo --debug-mode) --java "$OUT/gen" -o "$OUT/base.apk" "$OUT/res.zip"
javac -nowarn -Xlint:none -source 17 -target 17 -encoding UTF-8 -cp "$JAR" -d "$OUT/classes" \
  $(find "$SRC/java" "$OUT/gen" -name '*.java') 2>&1 | grep -v -e '^Note:' -e 'warning: \[options\]' || true
[[ -f "$OUT/classes/app/arcus/transfer/Home.class" ]] || { echo "Java compilation failed" >&2; exit 1; }
"$BT/d8" --min-api "$MIN_SDK" --lib "$JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
cp "$OUT/base.apk" "$OUT/unsigned.apk"; (cd "$OUT/dex" && zip -q -j "$OUT/unsigned.apk" classes.dex)
"$BT/zipalign" -f -p 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"
if [[ "$MODE" == "--release" ]]; then
  "$BT/apksigner" sign --ks "$KEYSTORE" --ks-key-alias arcus --out "$OUT/Arcus-Android.apk" "$OUT/aligned.apk"
  "$BT/apksigner" verify --print-certs "$OUT/Arcus-Android.apk" | grep -E 'DN|SHA-256'
  echo "$OUT/Arcus-Android.apk"
  exit 0
fi
DEBUG=(--ks "$HOME/.android/debug.keystore" --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android)
if [[ "$MODE" == "--transition" ]]; then
  # The lineage is the test key's signed statement that the release key takes over (Android 9 and later).
  "$BT/apksigner" rotate --out "$OUT/lineage" --old-signer $DEBUG --new-signer --ks "$KEYSTORE" --ks-key-alias arcus
  "$BT/apksigner" sign --rotation-min-sdk-version 28 --lineage "$OUT/lineage" $DEBUG \
    --next-signer --ks "$KEYSTORE" --ks-key-alias arcus --out "$OUT/Arcus-Android-transition.apk" "$OUT/aligned.apk"
  "$BT/apksigner" verify --print-certs --min-sdk-version 28 "$OUT/Arcus-Android-transition.apk" | grep -E 'DN|SHA-256'
  echo "$OUT/Arcus-Android-transition.apk"
  exit 0
fi
# The standard Android debug keystore uses the well-known password "android".
"$BT/apksigner" sign $DEBUG --out "$OUT/Arcus-Android-debug.apk" "$OUT/aligned.apk"
echo "$OUT/Arcus-Android-debug.apk"
if [[ "$MODE" == "--install" ]]; then
  "$SDK/platform-tools/adb" install -r "$OUT/Arcus-Android-debug.apk"
  "$SDK/platform-tools/adb" shell am start -n app.arcus.transfer/.Home >/dev/null
fi
