import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';

import 'startup_test_utils.dart';

void main() {
  testWidgets(
    'short phone retains both canvases and controls after maximum drag',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': 'en',
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        await buildTestExampleApp(const MathDrawingStorage()),
      );
      await pumpStartupToWorkspace(tester);
      for (final (mode, canvas) in [('2D', MathCanvas), ('3D', MathCanvas3D)]) {
        await tester.tap(find.text(mode));
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const Key('workspace-panel-resize')),
          const Offset(0, 500),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(canvas)).height,
          greaterThanOrEqualTo(120),
        );
        for (final label in ['Zoom in', 'Zoom out']) {
          expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        }
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets('English drawing bar follows scene history across panels', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'visual_math_app_language': 'en'});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 892);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      await buildTestExampleApp(const MathDrawingStorage()),
    );
    await pumpStartupToWorkspace(tester);
    final controller = tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    final undo = find.byTooltip('Undo scene edit');
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.undo_rounded),
          )
          .onPressed,
      isNull,
    );
    controller.setSceneRecord(MathSceneRecord(id: 'asset', kind: 'media'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table').first);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(controller.sceneRecords, isEmpty);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Redo scene edit'));
    await tester.pumpAndSettle();
    expect(controller.sceneRecords.single.id, 'asset');
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets(
    'three focused formulas keep a visible graph when landscape splits the shell',
    (tester) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        SharedPreferences.setMockInitialValues({
          'visual_math_app_theme': 'dark',
        });
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        tester.view.viewPadding = const FakeViewPadding(bottom: 24);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewPadding);

        await tester.pumpWidget(
          await buildTestExampleApp(
            const MathDrawingStorage(),
            runtimeAvailable: false,
            runtimePreference: LinuxWebKitPreference.automatic,
          ),
        );
        await pumpStartupToWorkspace(tester);
        final page = tester.state<MathDrawingPageState>(
          find.byType(MathDrawingPage),
        );
        for (var index = 0; index < 2; index++) {
          page.addAndFocusFormula();
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byType(MathFormulaField).last);
        await tester.pumpAndSettle();
        expect(find.byType(NavigationBar), findsNothing);

        tester.view.physicalSize = const Size(800, 360);
        await tester.pumpAndSettle();

        expect(
          find.text(
            'WebKitGTK 4.1 is missing. Source editing and preview remain available.',
          ),
          findsNothing,
        );
        final keyboard = tester.getRect(find.byType(MathKeyboard));
        final canvas = tester.getRect(find.byType(MathCanvas).first);
        expect(keyboard.height, greaterThanOrEqualTo(220));
        expect(keyboard.bottom, lessThanOrEqualTo(360));
        expect(find.byTooltip('⌫'), findsOneWidget);
        expect(
          tester.getRect(find.byTooltip('⌫')).bottom,
          lessThanOrEqualTo(keyboard.bottom - 36),
        );
        expect(canvas.width, greaterThan(300));
        expect(canvas.height, greaterThan(100));
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    },
  );

  testWidgets('phone navigation returns when the keyboard is dismissed', (
    tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      SharedPreferences.setMockInitialValues({'visual_math_app_theme': 'dark'});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        await buildTestExampleApp(const MathDrawingStorage()),
      );
      await pumpStartupToWorkspace(tester);
      final page = tester.state<MathDrawingPageState>(
        find.byType(MathDrawingPage),
      );
      await tester.tap(find.byType(MathFormulaField).first);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pumpAndSettle();
      page.dismissKeyboard();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = previousPlatform;
    }
  });
}
