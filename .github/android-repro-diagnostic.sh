#!/usr/bin/env bash
set -euo pipefail
adb install -r /tmp/control.apk
adb shell dumpsys webviewupdate | head -40
adb shell dumpsys package com.example.visual_math_example.pr402 | grep -A2 android.permission.INTERNET
for i in 1 2 3; do
 adb shell am force-stop com.example.visual_math_example.pr402
 adb logcat -c
 adb shell am start -n com.example.visual_math_example.pr402/com.example.visual_math_example.MainActivity
 sleep 35
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/start-$i.png"
 adb shell input tap 160 130
 sleep 2
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/tap-$i.png"
 adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/log-$i.txt"
 grep -iE 'permission denied|callHandler is not a function|chromium.*error' "$RUNNER_TEMP/android-evidence/log-$i.txt" | tail -20 || true
done
for f in "$RUNNER_TEMP"/android-evidence/*.png; do printf "SCREEN_%s=" "$(basename "$f")"; base64 -w0 "$f"; printf "\n"; done
