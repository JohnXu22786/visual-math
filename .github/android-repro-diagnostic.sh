#!/usr/bin/env bash
set -euo pipefail
mkdir -p "$RUNNER_TEMP/android-evidence"
echo 'Preparing permission-only control APK'
curl -fsSL --retry 3 -o /tmp/apktool.jar https://github.com/iBotPeaches/Apktool/releases/download/v2.11.1/apktool_2.11.1.jar
java -jar /tmp/apktool.jar d -f -s -r /tmp/visual-math.apk -o /tmp/vm-decoded
python3 - <<'PY'
from pathlib import Path
p=Path('/tmp/vm-decoded/AndroidManifest.xml')
s=p.read_text()
needle='<application '
assert 'android.permission.INTERNET' not in s and needle in s
p.write_text(s.replace(needle,'<uses-permission android:name="android.permission.INTERNET"/>'+needle,1))
PY
java -jar /tmp/apktool.jar b /tmp/vm-decoded -o /tmp/with-internet-unsigned.apk
buildtools=$(find "$ANDROID_HOME/build-tools" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort -V | tail -1)
"$ANDROID_HOME/build-tools/$buildtools/zipalign" -f -p 4 /tmp/with-internet-unsigned.apk /tmp/with-internet-aligned.apk
keytool -genkeypair -keystore /tmp/debug-control.keystore -storepass android -keypass android -alias diagnostic -dname 'CN=Diagnostic' -keyalg RSA -validity 1 > /dev/null 2>&1
"$ANDROID_HOME/build-tools/$buildtools/apksigner" sign --ks /tmp/debug-control.keystore --ks-pass pass:android --key-pass pass:android --out /tmp/with-internet.apk /tmp/with-internet-aligned.apk
adb install -r /tmp/visual-math.apk
adb shell am start -n com.example.visual_math_example/.MainActivity
sleep 15
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/baseline.png"
adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/baseline.log"
adb uninstall com.example.visual_math_example
adb install /tmp/with-internet.apk
adb shell dumpsys package com.example.visual_math_example | grep -A8 'requested permissions:' || true
adb logcat -c
adb shell am start -n com.example.visual_math_example/.MainActivity
sleep 35
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/control.png"
adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/control.log"
echo '===== CONTROL LOG ====='
grep -iE 'visual_math|flutter|chromium|inappwebview|webview|StroomMath|Console|AndroidRuntime|FATAL' "$RUNNER_TEMP/android-evidence/control.log" | tail -200 || true
for name in baseline control; do printf 'IMAGE_%s=' "$name"; base64 -w0 "$RUNNER_TEMP/android-evidence/$name.png"; printf '\n'; done
