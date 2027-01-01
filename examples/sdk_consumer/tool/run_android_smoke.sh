#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$repo_root/examples/sdk_consumer"
mkdir -p artifacts

test -r /dev/kvm && test -w /dev/kvm
adb shell dumpsys webviewupdate | tee artifacts/webview-package.txt
grep -Eiq 'Current WebView package.*com\.(google\.android|android)\.webview|com\.(google\.android|android)\.webview.*version' artifacts/webview-package.txt
adb shell cmd connectivity airplane-mode enable
adb shell svc wifi disable
test "$(adb shell settings get global airplane_mode_on | tr -d '\r')" = "1"

set -o pipefail
if ! flutter test --no-pub integration_test/sdk_runtime_test.dart -d emulator-5554 --reporter expanded 2>&1 | tee artifacts/android-runtime.log; then
  exit 1
fi

if [ "${STROOM_SMOKE_ENABLED:-false}" != true ]; then
  exit 0
fi

: > artifacts/stroom-runtime.log
expected_package="$(sed -n 's/^[[:space:]]*applicationId = "\([^"]*\)".*/\1/p' android/app/build.gradle.kts | head -n 1)"
test -n "$expected_package"
flutter test --no-pub integration_test/stroom_math_smoke_test.dart -d emulator-5554 --reporter expanded > >(tee artifacts/stroom-runtime.log) 2>&1 &
test_pid=$!

capture_marker() {
  marker="$1"
  output="$2"
  for attempt in $(seq 1 900); do
    if grep -Fq "$marker" artifacts/stroom-runtime.log; then
      focused="$(adb shell dumpsys window | tr -d '\r' | grep -m1 'mCurrentFocus' || true)"
      echo "$focused" | grep -Fq "$expected_package" || {
        echo "Unexpected foreground package before $output: $focused" >&2
        return 1
      }
      sleep 1
      adb exec-out screencap -p > "artifacts/$output"
      test -s "artifacts/$output"
      python3 -c 'import pathlib,sys; p=pathlib.Path(sys.argv[1]); assert p.stat().st_size <= 1048576, f"screenshot too large: {p.stat().st_size}"' "artifacts/$output"
      return 0
    fi
    if ! kill -0 "$test_pid" 2>/dev/null; then return 1; fi
    sleep 1
  done
  echo "Timed out waiting for screenshot marker $marker" >&2
  return 1
}
capture_marker 'STROOM_SMOKE_SCREENSHOT=loaded' stroom-loaded.png & loaded_capture=$!
capture_marker 'STROOM_SMOKE_SCREENSHOT=fraction' stroom-fraction.png & fraction_capture=$!
capture_marker 'STROOM_SMOKE_SCREENSHOT=sqrt' stroom-sqrt.png & sqrt_capture=$!
if wait "$test_pid"; then test_status=0; else test_status=$?; fi
wait "$loaded_capture" || test_status=1
wait "$fraction_capture" || test_status=1
wait "$sqrt_capture" || test_status=1

if [ "$test_status" -eq 0 ]; then
  python3 - <<'PYTHON'
import base64
from pathlib import Path

for name in ('stroom-loaded.png', 'stroom-fraction.png', 'stroom-sqrt.png'):
    data = Path('artifacts', name).read_bytes()
    if len(data) > 1048576:
        raise SystemExit(f'{name} exceeds the 1 MiB screenshot cap')
    encoded = base64.b64encode(data).decode('ascii')
    for offset in range(0, len(encoded), 2000):
        print(f'VM_SHOT:{name}:{offset}:{encoded[offset:offset + 2000]}')
PYTHON
fi
exit "$test_status"
