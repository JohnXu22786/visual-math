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
adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/online.log"
for name in settings-top settings-scroll settings-bottom; do printf 'ONLINE_%s=' "$name"; base64 -w0 "$RUNNER_TEMP/android-evidence/$name.png"; printf '\n'; done
