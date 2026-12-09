#!/usr/bin/env bash
set -euo pipefail
adb install -r /tmp/control.apk
adb logcat -c
adb shell am start -n com.example.visual_math_example/.MainActivity
sleep 12
adb shell input tap 267 605
sleep 3
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/settings-top.png"
adb shell input swipe 150 540 150 180 450
sleep 2
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/settings-scroll.png"
adb shell input swipe 150 540 150 180 450
sleep 2
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/settings-bottom.png"
adb shell input swipe 150 540 150 120 400
sleep 2
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/settings-final.png"
adb shell input tap 130 190
sleep 3
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/settings-feedback.png"
sleep 10
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/settings-update.png"
adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/online.log"
for name in settings-top settings-scroll settings-bottom settings-final settings-feedback settings-update; do printf 'ONLINE_%s=' "$name"; base64 -w0 "$RUNNER_TEMP/android-evidence/$name.png"; printf '\n'; done

echo "===== UPDATE CHECK LOG ====="
grep -iE "update check|handshake|socketexception|UnknownHost|permission denied|CLEARTEXT" "$RUNNER_TEMP/android-evidence/online.log" | tail -40 || true
