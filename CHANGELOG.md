# Changelog

## [Unreleased]

## 0.3.1

- Enable bundled MathLive on Web and on Linux with optional WebKitGTK 4.1.
- Bundle JSXGraph for the separate canvas and report `mathCanvasWebViewRequiresNetwork` as false.

- Add optional host-owned `MathCanvasController` and `MathCanvas3DController` APIs for queued updates, immutable state reads, typed results, and change notifications; retain mounted `GlobalKey` State controls.
- Support host composition of the public math controls and canvases, including initial 3D scene/camera inputs and scene update callbacks.
- Keep `MathDrawingController` for complete-workspace commands, callbacks, and snapshots; preserve both `visual_math.dart` and the `dart_math.dart` compatibility entry point.
- Define callback sequencing: an initial valid 2D expression reports coordinates before `onReady` (an invalid one reports `onError` before `onReady`); on a 3D scene change `onSceneChanged` runs before `onSceneUpdated` when a scene snapshot is available.
- Add a standalone SDK consumer and dated validation records. The records apply only to their named commits and do not establish current release-candidate or device runtime verification.

## 0.2.3

- Improve drawing creation, startup, and named drawing save flows.
- Make drawing controls share one document and group example settings more clearly.
- Keep math keyboard actions accessible on narrow phone screens and improve fallback formula previews.
- Restrict Android release APKs to arm64-v8a.

## 0.2.2

- Improve editor startup and native bridge readiness, including offline Android WebView creation.
- Fix common 2D input shorthand and implicit coordinate-function product parsing.
- Improve math keyboard navigation and sizing.

## 0.2.1

- Add the responsive Files manager for app-local `.vm` drawings.
- Improve save, open, legacy migration, and partial file deletion recovery.
- Add startup and drawing safety audits to protect existing user work.

## 0.2.0

- Add workspace configuration, presentation customization, and host capability controls.
- Expose workspace state, snapshots, and host persistence APIs.
- Save and reopen `.vm` drawings.
- Improve math keyboard controls and formula clipboard handling.

## 0.1.2

- Add 2D graph view controls and formula domains with characteristic points.
- Expand workspace composition, state snapshots, persistence, and presentation controls.
- Improve math keyboard navigation, clipboard handling, and parameter controls.
- Update the example startup experience and integration documentation.

## 0.1.1

- Fix the bundled MathLive editor asset path for the `visual_math` package name.
- Move the add-formula action to the app bar and remove the duplicate view-reset action.

## 0.1.0

- Initial public release of the `visual_math` Flutter package.
