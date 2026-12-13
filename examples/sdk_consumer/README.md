# Standalone Visual Math consumer

This independent Material 3 Flutter host imports only the public
`package:visual_math/visual_math.dart` entry point. It demonstrates three ways
to consume Visual Math:

1. **Display only:** mount `MathCanvas` or `MathCanvas3D` with an initial formula
   or scene and let the SDK render it and handle canvas gestures.
2. **Build your own UI:** own a `MathCanvasController` or
   `MathCanvas3DController`, attach it to one canvas, and update it in response
   to app-owned formula fields, sliders, buttons, or other host controls.
3. **Compose SDK controls:** embed `MathFormulaField`, `MathKeyboard`,
   `MathParameterControls`, or `Math3DToolbar` beside an SDK canvas and connect
   their callbacks to the host-owned controller.

The named **2D**, **3D**, and **Integration** groups demonstrate a display-only
2D plot, a host-controlled 2D plot with inline parse recovery, a 3D scene with
the real construction toolbar and camera/scene controller actions, SDK formula
entry and math keyboard composition, two independent live 2D canvases, and
canvas removal and reattachment. Both controllers and text editing resources
belong to the host `State`; it disposes them when the host is removed. Each
controller attaches to one canvas at a time. A detached canvas releases its
attachment so the same undisposed controller can be attached again. After
navigation or reattachment, get a fresh `GlobalKey.currentState` before calling
state methods.

## Run it

The local path dependency expects the Visual Math checkout two levels above
this directory. From this directory run:

```sh
flutter pub get
flutter analyze --fatal-warnings --fatal-infos
flutter test
# This checkout has no platform runner; scaffold the target platform once.
flutter create .
flutter run -d <device>
```

For a published app, replace `path: ../..` in `pubspec.yaml` with the selected
package source and resolve dependencies. The sample uses Flutter 3.47.8 or
newer and Dart satisfying the pubspec constraints. The Flutter canvases render
without the full editor or its WebView; platform support can still vary with
the host app's Flutter plugins and target configuration.

## Manual walkthrough

1. Open **Display only 2D** and pan or zoom the graph.
2. Open **Custom 2D**. Enter `x^2` and choose **Plot**. Try `sin(` to see the
   inline error while the previous curve stays visible, then enter `x` to
   recover and clear the error.
3. Open **3D scene**. Select an English-labeled construction tool in the SDK
   toolbar, drag the scene to orbit it, and use **Orbit camera** and
   **Replace scene** to update its controller-backed view and objects. The
   selected tool and camera angles stay visible beside the actions.
4. Open **SDK controls**. Edit the formula with the SDK formula field, show the
   SDK math keyboard and insert a symbol, then move the SDK parameter slider.
5. Open **Two canvases**. Update the left and right formulas independently;
   remove and reattach the left canvas and confirm the right plot remains.
6. Open **Lifecycle**, change and plot a formula, then remove and reattach its
   canvas to see the controller retain the latest successful curve.

Below 800 logical pixels, navigation uses a compact menu and 2D controls stack
below the graph in a scrollable viewport. Wider windows show grouped navigation
and place 2D controls beside the canvas; the 3D toolbar spans the scene width.
The math canvas samples curves at
finite numerical resolution. See the [SDK contract](../../docs/roadmap/v0.3-sdk-contract.md)
and [package README](../../README.md) for capability and platform details.
