# Linux WebKitGTK runtime validation

Engineering handoff for Linux packaging. This records executed evidence and
remaining validation; it is not a user installation guide or a claim that
AppImage/Flatpak releases already work.

## Reusable smoke check

Run `python3 tools/linux/check_webkit_runtime.py <runtime-root>`. It checks for
WebKitGTK 4.1, its `WebKitWebProcess` and `WebKitNetworkProcess` helpers, and a
`MiniBrowser` smoke launcher in one install tree. It opens a generated local
HTML file under `xvfb-run -a`, verifies the unique page title appears in a
successful `xwininfo` result (searching the full output stream while retaining
only a bounded diagnostic prefix), checks
that MiniBrowser mapped that exact library, and requires both helpers from
that tree to start. Runtime component symlinks must resolve within the supplied
root; links to host WebKit libraries or helpers do not count as bundled files.
Timeout values must be finite and positive; one deadline covers runtime discovery,
launcher startup and page/helper probes. Timeout cleanup has its own bounded
grace period and adopts/terminates probe and launcher descendants, including
children that detach into separate sessions. Inside Flatpak, run the script with `--no-xvfb` from a test
app that includes MiniBrowser and `xwininfo`; `flatpak run` provides the sandbox
display; an accessible X11/XWayland display and Flatpak socket permission are
required. The smoke launcher forces GTK onto X11 because the title check uses
`xwininfo`. The script makes no system changes and downloads no page content. It exits
nonzero if runtime files are missing or the local launch fails.

MiniBrowser and xwininfo are only test dependencies; do not add them to a
user release to run this check. A package pipeline can supply a compatible
launcher in a temporary test root. Probe stdout and launcher diagnostics are
drained continuously with a 64 KiB memory cap; unused probe stderr is discarded. This validates WebKitGTK library loading, helper lookup and an
offline local-file launch. It does not exercise Flutter overlay alignment,
focus, the JS bridge or the packaged app editor; retain the SDK consumer
integration test for those behaviors.

## Executed evidence

The smoke check passed on the task host's temporary relocated Debian 13
WebKitGTK 4.1 runtime:

```sh
source /workspace/.cloud-profile-state/math.dveQI1/apt/env
python3 tools/linux/check_webkit_runtime.py \
  /workspace/.cloud-profile-state/math.dveQI1/apt/root/usr
```

It found `libwebkit2gtk-4.1.so.0` and launched the runtime's Web and Network
processes for the generated local page. The relocated libraries are outside
the repository and must not be copied into a release. The existing SDK
consumer integration test exercises the actual Flutter plugin and offline
editor/canvas on a normal Linux runner. Match the CI setup first, then run it:

```sh
cd examples/sdk_consumer
flutter create --platforms=linux .
flutter pub get
xvfb-run -a flutter test --no-pub integration_test/sdk_runtime_test.dart \
  -d linux --reporter expanded
```

No AppImage or Flatpak runtime is installed in this environment, so their
layouts and app launch paths were not executed. Mark those cases unverified
until package CI runs the check inside the extracted artifact or sandbox.

## Distribution and packaging findings

| Delivery | Evidence and constraints | Status |
| --- | --- | --- |
| Debian 13 / Ubuntu 24.04 system dependency | Both publish `libwebkit2gtk-4.1-0`. Ubuntu Noble lists it in `main`; amd64 installed size is about 93 MB (25 MB download). The package also needs the GTK, JavaScriptCore, libsoup 3, GStreamer and graphics stack. | Available package. The README's Ubuntu install command is valid. |
| AppImage | It can carry libraries, but a working WebKitGTK app also needs both helper executables, matching data/resources, GStreamer and graphics dependencies, and correct library/helper search paths. This plugin deliberately rejects the libsoup 2/3 collision. Bundling one library is insufficient. | Technically feasible; not validated here. Test extracted output on the oldest target glibc. |
| Flatpak | Host libraries are sandboxed and cannot be assumed visible. GNOME runtime branches change; inspect the exact branch's manifest/content. If it lacks WebKitGTK 4.1 and its helper processes, include a compatible build module or another verified runtime. | Not validated; do not infer support from the runtime name. |

References: [Debian WebKitGTK tracker](https://tracker.debian.org/pkg/webkit2gtk)
lists `libwebkit2gtk-4.1-0` for stable (Trixie); [Ubuntu Noble package
details](https://packages.ubuntu.com/noble/libwebkit2gtk-4.1-0) list it in
`main` and show its runtime dependencies. Flatpak's [available runtime
documentation](https://docs.flatpak.org/en/latest/available-runtimes.html)
describes GNOME Platform and recommends checking the exact runtime manifest or
contents for available software.

## Alternatives assessment

| Option | Inline view, focus and bridge | Security / operations | Decision |
| --- | --- | --- | --- |
| WebKitGTK 4.1 (current) | Native GTK widget remains in the app window; current plugin handles focus, local offline content and a narrow registered script-message handler. | Depends on system/package ABI and helper files; rejects a libsoup 2 collision. | Keep as the supported embedded Linux view and validate packaging. |
| Installed system browser (Chromium/Firefox) | An ordinary external browser cannot be embedded in Flutter's GTK widget hierarchy. Launching it separately loses inline geometry/focus and gives the app no controlled JavaScript bridge. | Remote-debugging ports or extension bridges add a privileged cross-process surface and are not a safe drop-in. | Not a valid switch option for the current inline editor/canvas contract. |
| CEF | Can embed Chromium and provide browser-to-host messaging; technically can fit the integration shape. | Requires a versioned CEF framework, subprocess executable, resources, sandbox configuration and bridge security policy. No CEF integration or proof-of-concept exists in this repo. | Possible separate project, but not a verified option to present or select now. |

CEF references: [general usage](https://chromiumembedded.github.io/cef/general_usage.html)
describes CEF's renderer/browser processes, optional separate subprocess
executable, and asynchronous JS/message routing. Its [sandbox guide](https://chromiumembedded.github.io/cef/sandbox_setup.html)
describes the per-process security controls that an integration must configure.

## Packaging handoff

For AppImage or Flatpak candidates, record the exact base/runtime version and
run this check within that same extracted tree or sandbox (use `--no-xvfb`
inside Flatpak and include MiniBrowser plus xwininfo in the temporary test app).
Then run the SDK
consumer Linux integration test against the package and verify the plugin's
unavailable path when ABI detection fails. A host-only smoke check or Flutter
build does not prove that a distributed artifact contains its runtime files.
