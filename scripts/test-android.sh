#!/bin/zsh
# Runs the Android tests in android/test on this computer: no device or emulator, and nothing is installed.
# Prints one line per suite, plus what failed, and exits with an error if anything did.
# Needs the Android SDK (ANDROID_HOME), a JDK 17 or later (JAVA_HOME) and the org.json jar (ORG_JSON_JAR).
set -euo pipefail
ROOT=${0:A:h:h}
SRC=$ROOT/android/src/main
TEST=$ROOT/android/test
fail() { echo "$1" >&2; exit 1; }

SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
if [[ -z "$SDK" || ! -d "$SDK/build-tools" ]]; then
  for candidate in "$HOME/Library/Android/sdk" /Applications/Unity/Hub/Editor/*/PlaybackEngines/AndroidPlayer/SDK(N); do
    [[ -d "$candidate/build-tools" ]] && SDK=$candidate && break
  done
fi
[[ -d "$SDK/build-tools" ]] || fail "Android SDK not found; set ANDROID_HOME"
JARS=("$SDK"/platforms/android-36*/android.jar(N))
(( $#JARS )) || fail "Android platform 36 not found in $SDK; install it or set ANDROID_HOME to another SDK"
ANDROID_JAR=$JARS[1]
BT=$(ls -d "$SDK"/build-tools/*(/) | sort -V | tail -1)

BIN=${JAVA_HOME:+$JAVA_HOME/bin/}
VERSION=$("${BIN}javac" -version 2>&1 | sed -n 's/^javac \([0-9]*\).*/\1/p') || true
[[ -n "$VERSION" ]] && (( VERSION >= 17 )) || fail "JDK 17 or later not found; set JAVA_HOME"

# Android has org.json built in; any published release of the same library does here.
JSON=${ORG_JSON_JAR:-}
if [[ -z "$JSON" ]]; then
  FOUND=(/Applications/DevEco-Studio.app/Contents/plugins/openharmony/lib/json-*.jar(N) \
    "$HOME"/.m2/repository/org/json/json/*/json-*[0-9].jar(N) "$HOME"/.gradle/caches/modules-2/files-2.1/org.json/json/*/*/json-*[0-9].jar(N))
  (( $#FOUND )) && JSON=$FOUND[1]
fi
[[ -f "$JSON" ]] || fail "org.json jar not found (Maven: org.json:json); set ORG_JSON_JAR to the file"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/arcus-test.XXXXXX")
trap 'rm -rf "${TMP:?}"' EXIT
trap 'exit 130' INT TERM
mkdir -p "$TMP"/{gen,app,tools,tmp,app-fakes,app-tests,network,network-src}
compile() { # <output> <class path> <files…>
  local out=$1 cp=$2; shift 2
  "${BIN}javac" -nowarn -Xlint:none -encoding UTF-8 -cp "$cp" -d "$out" "$@" > "$TMP/javac.log" 2>&1 || { cat "$TMP/javac.log" >&2; fail "Compilation failed"; }
}

# 1. Everything in src/main as it is.
"$BT/aapt2" compile --dir "$SRC/res" -o "$TMP/res.zip"
sed 's|<manifest |<manifest package="app.arcus.transfer" |' "$SRC/AndroidManifest.xml" > "$TMP/AndroidManifest.xml"
"$BT/aapt2" link -I "$ANDROID_JAR" --manifest "$TMP/AndroidManifest.xml" --java "$TMP/gen" -o "$TMP/base.apk" "$TMP/res.zip"
compile "$TMP/app" "$ANDROID_JAR" "$SRC"/java/**/*.java "$TMP"/gen/**/*.java
compile "$TMP/tools" "$TMP" "$TEST"/tools/*.java
"${BIN}java" -cp "$TMP/tools" StubJar "$ANDROID_JAR" "$TMP/stub.jar"
compile "$TMP/app-fakes" "$TMP/stub.jar" "$TEST"/app/fakes/**/*.java
compile "$TMP/app-tests" "$TMP/app-fakes:$TMP/stub.jar:$JSON:$TMP/app" "$TEST"/app/app/arcus/transfer/*.java

# 2. The network classes, with small stand-ins for the rest. These copies use other ports, another multicast group and
#    the loopback card, so the tests neither reach nor disturb an Arcus or LocalSend on this computer or nearby.
NET=$TMP/network-src
for name in Link Clipboard Chunked LanTls Storage Unsent; do
  sed -e 's/5331\([789]\)/4531\1/g' -e 's/53339/45339/g' -e 's/224\.0\.0\.167/239.77.77.77/g' -e 's/||n\.isLoopback()/||!n.isLoopback()/' \
    "$SRC/java/app/arcus/transfer/$name.java" > "$NET/$name.java"
done
if grep -qE '533[0-9]{2}|224\.0\.0\.' "$NET"/*.java || ! grep -q '||!n\.isLoopback()' "$NET/Link.java" ||
  ! grep -q ' PORT = 45317;' "$NET/Link.java" || ! grep -q ' PORT = 45318;' "$NET/Clipboard.java"; then
  fail "The network tests would not be isolated: adapt the replacements above to the current sources"
fi
compile "$TMP/network" "$JSON:$ANDROID_JAR" "$TEST"/network/**/*.java "$NET"/*.java

STATUS=0
run() { # <suite> <class path> [java options…]
  local suite=$1 cp=$2 code=0 start=$SECONDS result; shift 2
  "${BIN}java" "$@" -Djava.io.tmpdir="$TMP/tmp" -cp "$TMP/tools:$cp" Suite "$suite" > "$TMP/$suite.log" 2>&1 || code=$?
  result=$(grep -E '^[0-9]+ checks, [0-9]+ failures$' "$TMP/$suite.log" | tail -1) || true
  if (( code == 0 )) && [[ "$result" == [1-9]*" checks, 0 failures" ]]; then
    printf '%-14s ok    %s, %d s\n' "$suite" "$result" $((SECONDS - start))
  else
    printf '%-14s FAIL  %s\n' "$suite" "${result:-did not finish}"
    if grep -q '^FAIL' "$TMP/$suite.log"; then grep -A3 '^FAIL' "$TMP/$suite.log" | sed 's/^/  /'; else tail -20 "$TMP/$suite.log"; fi
    STATUS=1
  fi
}
APP=$TMP/app-tests:$TMP/app-fakes:$JSON:$TMP/app:$TMP/stub.jar
for suite in LogicTest ShownTest RealTest; do run $suite "$APP" -XX:+UnlockDiagnosticVMOptions -XX:-BytecodeVerificationRemote; done
for suite in ChunkedTest LinkTest LocalSendTest ReceiveTest; do run $suite "$TMP/network:$JSON"; done
exit $STATUS
