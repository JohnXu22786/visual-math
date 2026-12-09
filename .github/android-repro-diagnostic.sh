#!/usr/bin/env bash
set -euo pipefail
adb install -r /tmp/control.apk
adb shell dumpsys package com.example.visual_math_example | grep -A8 'requested permissions:' || true
adb shell dumpsys webviewupdate | head -25 || true
adb shell svc wifi disable
adb shell svc data disable
for run in 1 2 3; do
  adb shell am force-stop com.example.visual_math_example
  adb shell pm clear com.example.visual_math_example
  adb logcat -c
  adb shell am start -n com.example.visual_math_example/.MainActivity
  sleep 16
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/repeat-${run}-initial.png"
  adb shell input tap 150 155
  sleep 2
  adb shell input tap 82 503
  sleep 2
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/repeat-${run}-input.png"
  adb shell input tap 30 503
  sleep 2
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/repeat-${run}-fraction.png"
  adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/repeat-${run}.log"
  echo "===== REPEAT ${run} LOG ====="
  grep -iE 'visual_math|flutter|chromium|inappwebview|webview|StroomMath|Console|AndroidRuntime|FATAL' "$RUNNER_TEMP/android-evidence/repeat-${run}.log" | tail -120 || true
  if grep -qE 'Permission denied - application missing INTERNET permission|callHandler is not a function' "$RUNNER_TEMP/android-evidence/repeat-${run}.log"; then echo 'Regression detected' >&2; exit 1; fi
  for phase in initial input fraction; do printf 'IMAGE_repeat-%s-%s=' "$run" "$phase"; base64 -w0 "$RUNNER_TEMP/android-evidence/repeat-${run}-${phase}.png"; printf '\n'; done
done
