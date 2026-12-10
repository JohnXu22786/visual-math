#!/usr/bin/env bash
set -euo pipefail
adb install -r /tmp/control.apk
adb shell dumpsys webviewupdate | head -25 || true
adb shell dumpsys package com.example.visual_math_example.latest | grep -A8 'requested permissions:' || true
for run in 1 2 3; do
 adb shell am force-stop com.example.visual_math_example.latest
 adb shell pm clear com.example.visual_math_example.latest
 adb logcat -c
 adb shell am start -n com.example.visual_math_example.latest/com.example.visual_math_example.MainActivity
 sleep 16
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/repeat-${run}-initial.png"
 adb shell input tap 150 155
 sleep 2
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/repeat-${run}-keyboard.png"
 adb shell input tap 82 503
 sleep 2
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/repeat-${run}-input.png"
 adb shell input tap 30 503
 sleep 2
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/repeat-${run}-fraction.png"
 adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/repeat-${run}.log"
 echo "===== REPEAT ${run} ERRORS ====="
 grep -iE 'Permission denied - application missing INTERNET permission|callHandler is not a function|AndroidRuntime|FATAL' "$RUNNER_TEMP/android-evidence/repeat-${run}.log" | tail -30 || true
 for phase in initial keyboard input fraction; do printf 'SCREEN_repeat-%s-%s=' "$run" "$phase"; base64 -w0 "$RUNNER_TEMP/android-evidence/repeat-${run}-${phase}.png"; printf '\n'; done
done
