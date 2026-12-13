import 'dart:math' as math;

// Keep the 3.47-compatible Material entry point for the declared minimum SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

const runtime2DCanvasKey = ValueKey<String>('runtime-2d-canvas');
const runtime3DCanvasKey = ValueKey<String>('runtime-3d-canvas');

class SdkRuntimeHost extends StatefulWidget {
  const SdkRuntimeHost({super.key});

  @override
  State<SdkRuntimeHost> createState() => _SdkRuntimeHostState();
}

class _SdkRuntimeHostState extends State<SdkRuntimeHost> {
  final graph = MathCanvasController();
  final scene = MathCanvas3DController();
  bool graphAttached = true;

  @override
  void dispose() {
    graph.dispose();
    scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        Wrap(
          children: [
            TextButton(
              key: const ValueKey('remove-runtime-2d'),
              onPressed: () => setState(() => graphAttached = false),
              child: const Text('Remove 2D'),
            ),
            TextButton(
              key: const ValueKey('attach-runtime-2d'),
              onPressed: () => setState(() => graphAttached = true),
              child: const Text('Attach 2D'),
            ),
          ],
        ),
        Expanded(
          child: Column(
            children: [
              if (graphAttached)
                Expanded(
                  child: MathCanvas(
                    key: runtime2DCanvasKey,
                    controller: graph,
                    initialExpression: graph.hasExpression ? null : 'x',
                  ),
                )
              else
                const Expanded(child: Center(child: Text('2D detached'))),
              Expanded(
                child: MathCanvas3D(key: runtime3DCanvasKey, controller: scene),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

Future<void> exerciseSdkRuntime(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(const MaterialApp(home: SdkRuntimeHost()));
  await tester.pumpAndSettle();
  final host = tester.state<_SdkRuntimeHostState>(find.byType(SdkRuntimeHost));

  // The core canvases render and update without mounting a WebView/editor.
  expect(find.byType(MathCanvasWebView), findsNothing);
  var graphState = tester.state<MathCanvasState>(
    find.byKey(runtime2DCanvasKey),
  );
  expect(graphState.curvePoints, isNotEmpty);
  final initialViewport = host.graph.viewport!;
  final validUpdate = await host.graph.setExpression('sin(x)');
  expect(validUpdate.isSuccess, isTrue);
  await tester.pumpAndSettle();
  expect(host.graph.expression, 'sin(x)');
  final sampledCurve = graphState.curvePoints;
  expect(sampledCurve, isNotEmpty);

  final invalidUpdate = await host.graph.setExpression('sin(');
  expect(invalidUpdate.isSuccess, isFalse);
  expect(invalidUpdate.error?.category, MathCanvasErrorCategory.invalidInput);
  expect(host.graph.expression, 'sin(x)');
  expect(graphState.curvePoints, sampledCurve);

  final recoveredUpdate = await host.graph.setExpression('x^2');
  expect(recoveredUpdate.isSuccess, isTrue);
  await tester.pumpAndSettle();
  expect(host.graph.expression, 'x^2');
  expect(graphState.curvePoints, isNotEmpty);

  await tester.drag(find.byType(MathCanvas), const Offset(38, 24));
  await tester.pumpAndSettle();
  expect(host.graph.viewport!.visibleXMin, isNot(initialViewport.visibleXMin));

  // A scene replacement and camera update pass through the public controller.
  var sceneState = tester.state<MathCanvas3DState>(
    find.byKey(runtime3DCanvasKey),
  );
  await tester.drag(find.byType(MathCanvas3D), const Offset(34, 18));
  await tester.pumpAndSettle();
  final cameraAfterGesture = host.scene.camera;
  expect(cameraAfterGesture.theta, isNot(const Camera3D().theta));
  final sceneUpdate = await host.scene.setObjects(const [
    Object3D.point(Point3D(1, 2, 3), label: 'P'),
  ]);
  expect(sceneUpdate.isSuccess, isTrue);
  await tester.pumpAndSettle();
  expect(sceneState.objects.single.label, 'P');
  final cameraUpdate = await host.scene.setCamera(
    host.scene.camera.copyWith(theta: host.scene.camera.theta + 0.2),
  );
  expect(cameraUpdate.isSuccess, isTrue);
  await tester.pumpAndSettle();

  // The host may update a detached controller and reuse it after remount.
  await tester.tap(find.byKey(const ValueKey('remove-runtime-2d')));
  await tester.pumpAndSettle();
  expect(find.byKey(runtime2DCanvasKey), findsNothing);
  final detachedUpdate = await host.graph.setExpression('cos(x)');
  expect(detachedUpdate.isSuccess, isTrue);
  await tester.tap(find.byKey(const ValueKey('attach-runtime-2d')));
  await tester.pumpAndSettle();
  graphState = tester.state<MathCanvasState>(find.byKey(runtime2DCanvasKey));
  expect(host.graph.expression, 'cos(x)');
  expect(graphState.curvePoints, isNotEmpty);
  expect(
    graphState.curvePoints.every(
      (point) => (point['y']! - math.cos(point['x']!)).abs() < 1e-6,
    ),
    isTrue,
  );
  expect(tester.takeException(), isNull);
}

Future<void> exerciseLinuxWebKit(WidgetTester tester) async {
  expect(MathFormulaField.supported, isTrue);
  final editor = GlobalKey<MathFormulaFieldState>();
  final canvas = GlobalKey<MathCanvasWebViewState>();
  final source = TextEditingController(text: 'x');
  var loaded = false;
  var plotted = false;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            MathFormulaField(
              key: editor,
              controller: source,
              mathematical: true,
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'test',
            ),
            Expanded(
              child: MathCanvasWebView(
                key: canvas,
                initialExpression: 'x',
                onReady: () => loaded = true,
                onError: fail,
                onCoordinateUpdate: (points) {
                  plotted = points.any(
                    (p) => p['x'] != 0 && p['y'] == 2 * p['x'],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Future<void> waitFor(bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done(), isTrue);
  }

  await waitFor(() => loaded && editor.currentState!.hasLoadedNativeEditor);
  await canvas.currentState!.setExpression('2*x', {});
  await editor.currentState!.command('insert', '2');
  await waitFor(() => plotted && source.text.contains('2'));
  await tester.pumpWidget(const SizedBox.shrink());
  source.dispose();
}
