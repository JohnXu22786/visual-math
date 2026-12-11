#!/usr/bin/env bash
set -euo pipefail
adb shell dumpsys webviewupdate | head -25 || true
adb uninstall com.example.visual_math_example.pr402 || true
adb install /tmp/control.apk
adb shell dumpsys package com.example.visual_math_example.pr402 | grep -A8 'requested permissions:' || true
for run in 1 2 3; do
 adb shell am force-stop com.example.visual_math_example.pr402
 adb shell pm clear com.example.visual_math_example.pr402 >/dev/null
 adb logcat -c
 adb shell am start -n com.example.visual_math_example.pr402/com.example.visual_math_example.MainActivity
 sleep 15
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/no-internet-${run}-15.png"
 sleep 20
 adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/no-internet-${run}-35.png"
 adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/no-internet-${run}.log"
 echo "===== NO INTERNET $run ERRORS ====="
 grep -iE 'Permission denied - application missing INTERNET permission|SecurityException|callHandler is not a function|FATAL EXCEPTION' "$RUNNER_TEMP/android-evidence/no-internet-${run}.log" | tail -30 || true
 for sec in 15 35; do printf 'SCREEN_no-internet-%s-%s=' "$run" "$sec"; base64 -w0 "$RUNNER_TEMP/android-evidence/no-internet-${run}-${sec}.png"; printf '\n'; done
done
