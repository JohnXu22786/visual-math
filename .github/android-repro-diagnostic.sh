#!/usr/bin/env bash
set -euo pipefail
adb install -r example/build/app/outputs/flutter-apk/app-release.apk
adb shell dumpsys package com.example.visual_math_example | grep -A8 'requested permissions:' || true
adb shell dumpsys webviewupdate | head -25 || true
adb shell svc wifi disable
adb shell svc data disable
adb logcat -c
adb shell am start -n com.example.visual_math_example/.MainActivity
sleep 15
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/candidate-15.png"
sleep 20
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/candidate-35.png"
adb shell input tap 150 155
sleep 3
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/candidate-tap.png"
adb shell input tap 82 503
sleep 3
adb exec-out screencap -p > "$RUNNER_TEMP/android-evidence/candidate-input.png"
adb logcat -d -v threadtime > "$RUNNER_TEMP/android-evidence/candidate.log"
echo '===== CANDIDATE LOG ====='
grep -iE 'visual_math|flutter|chromium|inappwebview|webview|StroomMath|Console|AndroidRuntime|FATAL' "$RUNNER_TEMP/android-evidence/candidate.log" | tail -200 || true
for name in candidate-15 candidate-35 candidate-tap candidate-input; do printf 'IMAGE_%s=' "$name"; base64 -w0 "$RUNNER_TEMP/android-evidence/$name.png"; printf '\n'; done
