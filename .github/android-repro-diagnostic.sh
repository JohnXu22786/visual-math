#!/usr/bin/env bash
set -eu
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb install -r /tmp/visual-math.apk
adb shell dumpsys webviewupdate > "$RUNNER_TEMP/android-evidence/webview-provider.txt" || true
cat "$RUNNER_TEMP/android-evidence/webview-provider.txt"
for run in 1 2 3; do
  adb shell am force-stop com.example.visual_math_example
  adb shell pm clear com.example.visual_math_example
  adb logcat -c
  adb shell am start -n com.example.visual_math_example/.MainActivity
  sleep 15
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/run-${run}-15.png"
  sleep 20
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/run-${run}-35.png"
  adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/run-${run}-logcat.txt"
  adb shell uiautomator dump /sdcard/window.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/window.xml > "$RUNNER_TEMP/android-evidence/run-${run}-ui.xml" || true
  echo "===== RUN ${run}: application logs ====="
  grep -iE 'visual_math|flutter|chromium|inappwebview|webview|StroomMath|Console|AndroidRuntime|FATAL' "$RUNNER_TEMP/android-evidence/run-${run}-logcat.txt" | tail -180 || true
  for seconds in 15 35; do
    printf 'SCREENSHOT_%s_%s=' "$run" "$seconds"
    base64 -w0 "$RUNNER_TEMP/android-evidence/run-${run}-${seconds}.png"
    printf '\n'
  done
done
