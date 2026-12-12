# Changelog

## 0.3.0

- Support host-owned composition of the public math controls and canvases.
- Add initial 3D scene and camera inputs plus scene update callbacks for external hosts.
- Preserve canvas `GlobalKey` controls; use `MathDrawingController` for complete workspace commands and snapshots.
- Document the embedded 2D and 3D SDK contract, host integration, platform behavior, and limitations; retain existing exports and the `dart_math.dart` compatibility entry point.
- Add a standalone SDK consumer and validation record for package, consumer, and example builds.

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
