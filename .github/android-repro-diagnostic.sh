#!/usr/bin/env bash
set -euo pipefail
adb shell dumpsys webviewupdate | head -25 || true
for kind in pr402 bridge-only; do
 adb uninstall com.example.visual_math_example.pr402 || true
 adb install "/tmp/${kind}.apk"
 for run in 1 2 3; do
  adb shell am force-stop com.example.visual_math_example.pr402
  adb shell pm clear com.example.visual_math_example.pr402 >/dev/null
  adb logcat -c
  adb shell am start -n com.example.visual_math_example.pr402/com.example.visual_math_example.MainActivity
  sleep 16
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/${kind}-${run}-initial.png"
  adb shell input tap 150 155
  sleep 2
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/${kind}-${run}-keyboard.png"
  adb shell input tap 82 503
  sleep 2
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/${kind}-${run}-input.png"
  adb shell input tap 30 503
  sleep 2
  adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/${kind}-${run}-fraction.png"
  adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/${kind}-${run}.log"
  echo "===== ${kind} ${run} ERRORS ====="
  grep -iE 'callHandler is not a function|Permission denied - application missing INTERNET permission|FATAL EXCEPTION|Renderer process .*crash' "$RUNNER_TEMP/android-evidence/${kind}-${run}.log" | tail -20 || true
  for phase in initial keyboard input fraction; do printf 'SCREEN_%s-%s-%s=' "$kind" "$run" "$phase"; base64 -w0 "$RUNNER_TEMP/android-evidence/${kind}-${run}-${phase}.png"; printf '\n'; done
 done
done
