// Keep the SDK's Material entry point for compatibility with Flutter 3.47.8.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_sdk_consumer/main.dart';

void main() {
  for (final size in [
    const Size(360, 640),
    const Size(1280, 800),
    const Size(640, 320),
    const Size(568, 320),
    const Size(480, 320),
    const Size(460, 320),
    const Size(400, 300),
    const Size(360, 280),
    const Size(320, 280),
    const Size(320, 320),
    const Size(320, 340),
  ]) {
    testWidgets('consumer interactions work at ${size.width}x${size.height}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const ConsumerApp());
      await tester.pumpAndSettle();
      expect(find.byType(MathCanvas), findsOneWidget);
      expect(
        tester.widget<MathCanvas>(find.byType(MathCanvas)).controller,
        isNull,
      );

      await _navigate(tester, size, 'Custom 2D');
      await tester.enterText(
        find.byKey(const Key('custom-formula-field')),
        'x^2',
      );
      await tester.ensureVisible(find.byKey(const Key('custom-plot-button')));
      await tester.tap(find.byKey(const Key('custom-plot-button')));
      await tester.pumpAndSettle();
      var customCanvas = tester.state<MathCanvasState>(
        find.byKey(const ValueKey('custom-2d-canvas')),
      );
      var points = customCanvas.curvePoints;
      expect(points, isNotEmpty);
      expect(
        points.every((p) => (p['y']! - p['x']! * p['x']!).abs() < 1e-8),
        isTrue,
      );
      final savedPoints = List<Map<String, double>>.from(points);
      expect(find.textContaining('Current: x^2'), findsOneWidget);

      // The host/controller state survives navigation; reacquire the new State.
      await _navigate(tester, size, 'Display only 2D');
      await _navigate(tester, size, 'Custom 2D');
      await tester.pumpAndSettle();
      customCanvas = tester.state<MathCanvasState>(
        find.byKey(const ValueKey('custom-2d-canvas')),
      );
      expect(customCanvas.curvePoints, equals(savedPoints));
      expect(find.byKey(const Key('custom-formula-field')), findsOneWidget);
      expect(find.byKey(const Key('custom-plot-status-error')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('custom-formula-field')),
        'sin(',
      );
      await tester.ensureVisible(find.byKey(const Key('custom-plot-button')));
      await tester.tap(find.byKey(const Key('custom-plot-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('custom-plot-status-error')), findsOneWidget);
      expect(find.textContaining('Current: x^2'), findsOneWidget);
      expect(customCanvas.curvePoints, equals(savedPoints));
      await tester.enterText(
        find.byKey(const Key('custom-formula-field')),
        'x',
      );
      await tester.ensureVisible(find.byKey(const Key('custom-plot-button')));
      await tester.tap(find.byKey(const Key('custom-plot-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('custom-plot-status-error')), findsNothing);
      await tester.enterText(find.byKey(const Key('custom-formula-field')), '');
      await tester.ensureVisible(find.byKey(const Key('custom-plot-button')));
      await tester.tap(find.byKey(const Key('custom-plot-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Current: Empty'), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await _navigate(tester, size, 'Display only 2D');
      await _navigate(tester, size, 'Custom 2D');
      await tester.pumpAndSettle();
      expect(find.text('Current: Empty  •  0 samples'), findsOneWidget);

      await _navigate(tester, size, '3D scene');
      await tester.pumpAndSettle();
      expect(find.textContaining('Objects: 2'), findsOneWidget);
      expect(
        tester.state<MathCanvas3DState>(find.byType(MathCanvas3D)).objects,
        hasLength(2),
      );
      await tester.tap(find.byTooltip('Choose tool'));
      await tester.pumpAndSettle();
      expect(find.text('Choose tool'), findsOneWidget);
      expect(find.text('Points'), findsOneWidget);
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Point').first);
      await tester.tap(find.text('Point').first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MathCanvas3D>(find.byType(MathCanvas3D)).currentTool,
        ConstructionTool.point,
      );
      expect(find.textContaining('Selected tool: Point'), findsOneWidget);
      final sceneState = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      final labelsWereVisible = sceneState.showLabels;
      await tester.tap(find.byTooltip('Choose tool'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ChoiceChip).first);
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Show or hide labels').first);
      await tester.tap(find.text('Show or hide labels').first);
      await tester.pumpAndSettle();
      expect(sceneState.showLabels, isNot(labelsWereVisible));
      expect(
        tester.widget<MathCanvas3D>(find.byType(MathCanvas3D)).currentTool,
        ConstructionTool.point,
      );
      final originalTheta = tester
          .state<MathCanvas3DState>(find.byType(MathCanvas3D))
          .camera
          .theta;
      await tester.ensureVisible(find.byKey(const Key('orbit-camera')));
      await tester.tap(find.byKey(const Key('orbit-camera')));
      await tester.pumpAndSettle();
      expect(
        tester.state<MathCanvas3DState>(find.byType(MathCanvas3D)).camera.theta,
        isNot(originalTheta),
      );
      final updatedTheta = tester
          .state<MathCanvas3DState>(find.byType(MathCanvas3D))
          .camera
          .theta;
      expect(
        find.textContaining('θ ${updatedTheta.toStringAsFixed(2)} rad'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byKey(const Key('replace-scene')));
      await tester.tap(find.byKey(const Key('replace-scene')));
      await tester.pumpAndSettle();
      final scene = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(scene.objects, hasLength(1));
      expect(scene.objects.single.label, 'Origin');
      expect(find.textContaining('Objects: 1'), findsOneWidget);
      await tester.tap(find.byTooltip('Choose tool'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ChoiceChip).at(2));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Regular polygon').first);
      await tester.tap(find.text('Regular polygon').first);
      await tester.pumpAndSettle();
      final sideCount = find.byType(DropdownButton<int>);
      await tester.ensureVisible(sideCount);
      await tester.tap(sideCount);
      await tester.pumpAndSettle();
      await tester.tap(find.text('8').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MathCanvas3D>(find.byType(MathCanvas3D)).polygonSides,
        8,
      );
      expect(
        tester.widget<MathCanvas3D>(find.byType(MathCanvas3D)).currentTool,
        ConstructionTool.regularPolygon,
      );
      await _navigate(tester, size, 'Display only 2D');
      await _navigate(tester, size, '3D scene');
      await tester.pumpAndSettle();
      final returnedScene = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      expect(returnedScene.objects, hasLength(1));
      expect(returnedScene.objects.single.label, 'Origin');

      await _navigate(tester, size, 'SDK controls');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sdk-formula-field')), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'a*sin(x)');
      await tester.ensureVisible(find.byKey(const Key('sdk-plot-button')));
      await tester.tap(find.byKey(const Key('sdk-plot-button')));
      await tester.pumpAndSettle();
      final sdkCanvas = tester.state<MathCanvasState>(
        find.byKey(const ValueKey('sdk-controls-canvas')),
      );
      final initialSdkCurve = List<Map<String, double>>.from(
        sdkCanvas.curvePoints,
      );
      expect(initialSdkCurve, isNotEmpty);
      await tester.ensureVisible(find.byTooltip('设置参数 a'));
      await tester.tap(find.byTooltip('设置参数 a'));
      await tester.pumpAndSettle();
      final parameterFields = find.byType(TextFormField);
      await tester.enterText(parameterFields.at(0), '5');
      await tester.enterText(parameterFields.at(1), '0');
      await tester.enterText(parameterFields.at(2), '10');
      await tester.enterText(parameterFields.at(3), '1');
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.text('a = 5'), findsOneWidget);
      expect(sdkCanvas.curvePoints, isNot(equals(initialSdkCurve)));
      final configuredSdkCurve = List<Map<String, double>>.from(
        sdkCanvas.curvePoints,
      );
      await tester.ensureVisible(find.byType(Slider));
      await tester.drag(find.byType(Slider), const Offset(55, 0));
      await tester.pumpAndSettle();
      expect(sdkCanvas.curvePoints, isNot(equals(configuredSdkCurve)));
      expect(find.textContaining('a = '), findsOneWidget);
      if (find.byKey(const Key('sdk-keyboard')).evaluate().isEmpty) {
        await tester.ensureVisible(
          find.byKey(const Key('toggle-sdk-keyboard')),
        );
        await tester.tap(find.byKey(const Key('toggle-sdk-keyboard')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('sdk-keyboard')), findsOneWidget);
      final beforeKeyboard = tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!
          .text;
      final xKey = find
          .descendant(
            of: find.byKey(const Key('sdk-keyboard')),
            matching: find.byTooltip('x'),
          )
          .first;
      await tester.ensureVisible(xKey);
      await tester.tap(xKey);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        isNot(beforeKeyboard),
      );
      final afterInsert = tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!
          .text;
      await tester.ensureVisible(find.byTooltip('Undo'));
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        beforeKeyboard,
      );
      final sdkTextController = tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!;
      sdkTextController.selection = const TextSelection.collapsed(offset: 0);
      final backspaceKey = find.descendant(
        of: find.byKey(const Key('sdk-keyboard')),
        matching: find.byIcon(Icons.backspace_outlined),
      );
      await tester.ensureVisible(backspaceKey);
      await tester.tap(backspaceKey);
      await tester.pumpAndSettle();
      expect(sdkTextController.text, beforeKeyboard);
      await tester.ensureVisible(find.byTooltip('Redo'));
      await tester.tap(find.byTooltip('Redo'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        afterInsert,
      );
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'x^2');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Redo'));
      await tester.tap(find.byTooltip('Redo'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        'x^2',
      );
      await tester.ensureVisible(find.byTooltip('Undo'));
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        'x^2',
      );
      expect(find.byTooltip('All symbol categories'), findsOneWidget);
      expect(find.byTooltip('Hide math keyboard'), findsOneWidget);

      await _navigate(tester, size, 'Two canvases');
      await tester.pumpAndSettle();
      expect(find.byType(MathCanvas), findsNWidgets(2));
      expect(find.byTooltip('Remove Right canvas'), findsNothing);
      if (size == const Size(320, 340)) {
        expect(
          tester
              .getSize(find.byKey(const ValueKey('Left canvas-canvas')))
              .height,
          greaterThan(40),
        );
      }
      var pair = tester
          .widgetList<MathCanvas>(find.byType(MathCanvas))
          .toList();
      expect(pair[0].controller, isNot(same(pair[1].controller)));
      final rightState = tester.state<MathCanvasState>(
        find.byKey(const ValueKey('Right canvas-canvas')),
      );
      await tester.ensureVisible(find.byKey(const Key('Left canvas-update')));
      await tester.tap(find.byKey(const Key('Left canvas-update')));
      await tester.pumpAndSettle();
      final leftState = tester.state<MathCanvasState>(
        find.byKey(const ValueKey('Left canvas-canvas')),
      );
      expect(leftState.curvePoints, isNotEmpty);
      final rightPoints = List<Map<String, double>>.from(
        rightState.curvePoints,
      );
      expect(rightPoints, isNotEmpty);
      await tester.ensureVisible(find.byTooltip('Remove Left canvas'));
      await tester.tap(find.byTooltip('Remove Left canvas'));
      await tester.pumpAndSettle();
      expect(find.byType(MathCanvas), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('Left canvas-update')));
      await tester.tap(find.byKey(const Key('Left canvas-update')));
      await tester.pumpAndSettle();
      expect(pair[1].controller!.expression, 'cos(x)');
      expect(rightState.curvePoints, equals(rightPoints));
      await tester.ensureVisible(find.byTooltip('Reattach Left canvas'));
      await tester.tap(find.byTooltip('Reattach Left canvas'));
      await tester.pumpAndSettle();
      final refreshedLeft = tester.state<MathCanvasState>(
        find.byKey(const ValueKey('Left canvas-canvas')),
      );
      expect(refreshedLeft.curvePoints, isNotEmpty);
      expect(tester.takeException(), isNull);
      pair = tester.widgetList<MathCanvas>(find.byType(MathCanvas)).toList();
      expect(pair[1].controller!.expression, 'cos(x)');
      expect(
        tester
            .state<MathCanvasState>(
              find.byKey(const ValueKey('Right canvas-canvas')),
            )
            .curvePoints,
        equals(rightPoints),
      );

      await _navigate(tester, size, 'Lifecycle');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'x^3');
      await tester.ensureVisible(find.text('Plot'));
      await tester.tap(find.text('Plot'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remove canvas'));
      await tester.tap(find.text('Remove canvas'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lifecycle-canvas')), findsNothing);
      await tester.ensureVisible(find.text('Reattach canvas'));
      await tester.tap(find.text('Reattach canvas'));
      await tester.pumpAndSettle();
      final refreshedLifecycle = tester.state<MathCanvasState>(
        find.byKey(const ValueKey('lifecycle-canvas')),
      );
      expect(refreshedLifecycle.curvePoints, isNotEmpty);
      expect(
        refreshedLifecycle.curvePoints.every(
          (p) => (p['y']! - p['x']! * p['x']! * p['x']!).abs() < 1e-8,
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _navigate(WidgetTester tester, Size size, String demo) async {
  if (size.width >= 800) {
    await tester.tap(find.text(demo).last);
  } else {
    await tester.tap(find.byTooltip('Choose demo'));
    await tester.pumpAndSettle();
    final target = find.text(demo).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
  }
  await tester.pumpAndSettle();
}
