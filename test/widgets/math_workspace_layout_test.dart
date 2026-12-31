import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }

  Future<void> pumpWorkspace(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'x^2',
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> expectStacked(WidgetTester tester, Size size) async {
    await setViewport(tester, size);
    await pumpWorkspace(tester);
    final formula = tester.getRect(find.byType(MathFormulaField).first);
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(formula.bottom, lessThanOrEqualTo(canvas.top));
    expect(formula.left, greaterThanOrEqualTo(canvas.left));
    expect(tester.takeException(), isNull);
  }

  Future<void> expectSplit(WidgetTester tester, Size size) async {
    await setViewport(tester, size);
    await pumpWorkspace(tester);
    final formula = tester.getRect(find.byType(MathFormulaField).first);
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(formula.right, lessThanOrEqualTo(canvas.left));
    expect(canvas.width, greaterThan(300));
    expect(tester.takeException(), isNull);
  }

  testWidgets('stable viewport aspect selects stacked and split layouts', (
    tester,
  ) async {
    await expectStacked(tester, const Size(840, 1280));
    await expectStacked(tester, const Size(800, 800));
    await expectSplit(tester, const Size(800, 360));
    await expectSplit(tester, const Size(1280, 840));
  });

  testWidgets('software math keyboard does not change orientation', (
    tester,
  ) async {
    await setViewport(tester, const Size(840, 1280));
    await pumpWorkspace(tester);
    final formula = tester.getRect(find.byType(MathFormulaField).first);
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(formula.bottom, lessThanOrEqualTo(canvas.top));
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();
    final keyboardFormula = tester.getRect(find.byType(MathFormulaField).first);
    final keyboardCanvas = tester.getRect(find.byType(MathCanvas).first);
    expect(keyboardFormula.bottom, lessThanOrEqualTo(keyboardCanvas.top));
    expect(find.byType(MathKeyboard), findsOneWidget);
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);
    final hiddenFormula = tester.getRect(find.byType(MathFormulaField).first);
    final hiddenCanvas = tester.getRect(find.byType(MathCanvas).first);
    expect(hiddenFormula.bottom, lessThanOrEqualTo(hiddenCanvas.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'one row and compact 3D tools release unused space to the graph',
    (tester) async {
      await setViewport(tester, const Size(360, 800));
      await pumpWorkspace(tester);
      expect(tester.getSize(find.byType(ListView).first).height, lessThan(80));
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      final graph = tester.getRect(find.byType(MathCanvas3D));
      expect(graph.bottom, greaterThan(760));
      expect(graph.height, greaterThan(500));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('stacked formulas and parameters remain scrollable on phones', (
    tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    final pageKey = GlobalKey<MathDrawingPageState>();
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          key: pageKey,
          controller: controller,
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.setParameters({
      for (final name in ['A', 'B', 'C', 'D']) name: MathParameter(),
    });
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      pageKey.currentState!.addAndFocusFormula();
      await tester.pumpAndSettle();
    }
    final panel = tester.getRect(find.byType(ListView).first);
    final available =
        tester.view.physicalSize.height -
        tester.getRect(find.byType(MathCanvas).first).height;
    expect(panel.height, lessThan(available * .5));
    final active = tester.getRect(find.byType(MathFormulaField).last);
    expect(active.top, greaterThanOrEqualTo(panel.top));
    expect(active.bottom, lessThanOrEqualTo(panel.bottom));

    final list = find.byType(ListView).first;
    for (var i = 0; i < 12 && find.byType(Slider).evaluate().isEmpty; i++) {
      await tester.drag(list, const Offset(0, -160));
      await tester.pumpAndSettle();
    }
    final lastSlider = find.byType(Slider).last;
    await tester.ensureVisible(lastSlider);
    await tester.pumpAndSettle();
    expect(tester.getRect(lastSlider).overlaps(panel), isTrue);
    expect(
      tester.hitTestOnBinding(tester.getCenter(lastSlider)).path,
      isNotEmpty,
    );
    await tester.ensureVisible(find.byTooltip('设置参数 D'));
    await tester.tap(find.byTooltip('设置参数 D'));
    await tester.pumpAndSettle();
    expect(find.text('设置参数 D'), findsOneWidget);
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(canvas.height, greaterThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'short narrow stacked workspace keeps the last control reachable',
    (tester) async {
      await setViewport(tester, const Size(320, 600));
      final pageKey = GlobalKey<MathDrawingPageState>();
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            key: pageKey,
            controller: controller,
            initialShowWebView: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.setParameters({
        for (final name in ['A', 'B', 'C']) name: MathParameter(),
      });
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        pageKey.currentState!.addAndFocusFormula();
        await tester.pumpAndSettle();
      }
      final panel = tester.getRect(find.byType(ListView).first);
      expect(panel.height, lessThan(220));
      final active = tester.getRect(find.byType(MathFormulaField).last);
      expect(active.top, greaterThanOrEqualTo(panel.top));
      expect(active.bottom, lessThanOrEqualTo(panel.bottom));
      await tester.drag(find.byType(ListView).first, const Offset(0, -240));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('设置参数 C'));
      await tester.pumpAndSettle();
      expect(find.text('设置参数 C'), findsOneWidget);
      expect(
        tester.getRect(find.byType(MathCanvas).first).height,
        greaterThan(50),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone keeps the canvas and all keyboard rows in the viewport', (
    tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetViewPadding);
    await pumpWorkspace(tester);
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();

    final keyboard = tester.getRect(find.byType(MathKeyboard));
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(keyboard.bottom, lessThanOrEqualTo(800));
    expect(canvas.height, greaterThan(160));
    expect(find.byTooltip('⌫'), findsOneWidget);
    expect(
      tester.getRect(find.byTooltip('⌫')).bottom,
      lessThanOrEqualTo(keyboard.bottom - 36),
    );
    expect(tester.getRect(find.byTooltip('⌫')).bottom, lessThanOrEqualTo(776));
    expect(tester.takeException(), isNull);
  });

  testWidgets('tablet docks formulas and keyboard beside the graph', (
    tester,
  ) async {
    await setViewport(tester, const Size(1280, 840));
    final pageKey = GlobalKey<MathDrawingPageState>();
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          key: pageKey,
          controller: controller,
          initialExpression: 'x^2',
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final formula = tester.getRect(find.byType(MathFormulaField).first);
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(formula.right, lessThan(canvas.left));

    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();
    final keyboard = tester.getRect(find.byType(MathKeyboard));
    expect(keyboard.left, lessThan(canvas.left));
    expect(keyboard.right, lessThanOrEqualTo(canvas.left));
    expect(keyboard.height, lessThanOrEqualTo(340));
    expect(canvas.width, greaterThan(400));

    for (var i = 0; i < 7; i++) {
      pageKey.currentState!.addAndFocusFormula();
      await tester.pumpAndSettle();
    }
    final lastFormula = tester.getRect(find.byType(MathFormulaField).last);
    final formulaViewport = tester.getRect(find.byType(Scrollable).first);
    final currentKeyboard = tester.getRect(find.byType(MathKeyboard));
    expect(lastFormula.top, greaterThanOrEqualTo(formulaViewport.top));
    expect(lastFormula.bottom, lessThanOrEqualTo(currentKeyboard.top));

    controller.setActiveView(ViewMode.mode3D);
    await tester.pumpAndSettle();
    expect(find.byType(MathCanvas3D), findsOneWidget);
    tester.view.physicalSize = const Size(800, 360);
    await tester.pumpAndSettle();
    expect(find.byType(MathCanvas3D), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a distant formula stays mounted across keyboard and split changes',
    (tester) async {
      await setViewport(tester, const Size(360, 800));
      await pumpWorkspace(tester);
      final page = tester.state<MathDrawingPageState>(
        find.byType(MathDrawingPage),
      );
      for (var i = 0; i < 18; i++) {
        page.addAndFocusFormula();
        await tester.pumpAndSettle();
      }
      final field = tester.widget<MathFormulaField>(
        find.byType(MathFormulaField).last,
      );
      final target = find.byKey(field.key!);
      await tester.tap(find.byTooltip('收起数学键盘'));
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      for (final size in [
        const Size(360, 800),
        const Size(800, 360),
        const Size(800, 600),
        const Size(600, 600),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        expect(find.byType(MathKeyboard), findsOneWidget);
      }
    },
  );

  testWidgets(
    'app bar reveals the new last formula before a long parameter panel',
    (tester) async {
      await setViewport(tester, const Size(360, 800));
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: controller,
            initialShowWebView: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.setParameters({
        for (final name in 'ABCDEFGHIJKLM'.split('')) name: MathParameter(),
      });
      final add = find.byTooltip('添加公式');
      for (var i = 0; i < 17; i++) {
        await tester.tap(add);
        await tester.pumpAndSettle();
      }
      tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(controller.formulas.length, 19);
      expect(
        find
            .byWidgetPredicate(
              (w) => w is MathFormulaField && w.label == '公式 19',
            )
            .hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Enter plots pending web input before the new frame loads', (
    tester,
  ) async {
    final controller = MathDrawingController();
    final plots = <MathDrawingSnapshot>[];
    controller.onPlotted = plots.add;
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialMathematicalMode: true,
        ),
      ),
    );
    await tester.pump();
    final page = tester.state<MathDrawingPageState>(
      find.byType(MathDrawingPage),
    );
    page.addAndFocusFormula();
    await tester.idle();
    plots.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX, character: 'x');
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.equal, character: '+');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3, character: '3');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(plots.single.formulas.last.rawExpression, 'x+3');
    expect(plots.single.formulas.last.parsed, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !kIsWeb);

  testWidgets('app bar add redirects an open keyboard to the visible new row', (
    tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    await pumpWorkspace(tester);
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('添加公式'));
      await tester.pumpAndSettle();
    }
    await tester
        .widget<MathKeyboard>(find.byType(MathKeyboard))
        .onCommand('insert', '7');
    await tester.pumpAndSettle();
    final last = find.byType(MathFormulaField).last;
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.widget<MathFormulaField>(last).controller.text, '7');
  });

  testWidgets('short landscape retains accessible keyboard and canvas', (
    tester,
  ) async {
    await setViewport(tester, const Size(800, 360));
    await pumpWorkspace(tester);
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();
    final keyboard = tester.getRect(find.byType(MathKeyboard));
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    final row = tester.getRect(find.byType(MathFormulaField).first);
    final list = tester.getRect(find.byType(ListView).first);
    expect(row.top, greaterThanOrEqualTo(list.top));
    expect(row.bottom, lessThanOrEqualTo(list.bottom));
    expect(keyboard.height, greaterThanOrEqualTo(220));
    expect(keyboard.right, lessThanOrEqualTo(800));
    expect(find.byTooltip('⌫'), findsOneWidget);
    expect(
      tester.getRect(find.byTooltip('⌫')).bottom,
      lessThanOrEqualTo(keyboard.bottom),
    );
    expect(canvas.height, greaterThan(60));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact density stays compact at a wide viewport', (
    tester,
  ) async {
    await setViewport(tester, const Size(840, 1280));
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            presentation: MathWorkspacePresentation(
              density: MathWorkspaceDensity.compact,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final formula = tester.getRect(find.byType(MathFormulaField).first);
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(formula.top, lessThan(canvas.top));
    expect(formula.right, greaterThan(canvas.left));
    expect(tester.takeException(), isNull);
  });

  testWidgets('small custom breakpoint still fits a narrow host', (
    tester,
  ) async {
    await setViewport(tester, const Size(280, 600));
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            presentation: MathWorkspacePresentation(responsiveBreakpoint: 250),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final formula = tester.getRect(find.byType(MathFormulaField).first);
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(formula.right, lessThanOrEqualTo(280));
    expect(canvas.right, lessThanOrEqualTo(280));
    expect(canvas.height, greaterThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('very short phone bounds the keyboard without negative height', (
    tester,
  ) async {
    await setViewport(tester, const Size(360, 250));
    await pumpWorkspace(tester);
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();

    final keyboard = tester.getRect(find.byType(MathKeyboard));
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(keyboard.height, greaterThan(0));
    expect(keyboard.bottom, lessThanOrEqualTo(250));
    final settings = find.byTooltip('绘图工具');
    final zoom = find.byTooltip('缩小');
    expect(settings.hitTestable(), findsOneWidget);
    expect(zoom.hitTestable(), findsOneWidget);
    expect(tester.getRect(zoom).overlaps(tester.getRect(settings)), isFalse);
    expect(canvas.height, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('very short 3D canvas keeps settings and menu zoom accessible', (
    tester,
  ) async {
    await setViewport(tester, const Size(360, 250));
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialShowWebView: false,
          options: const MathWorkspaceOptions(initialView: ViewMode.mode3D),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);
    final settings = find.byTooltip('3D 绘图工具');
    expect(settings.hitTestable(), findsOneWidget);
    final before = controller.snapshot!.camera3D.distance;
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.tap(find.text('放大'));
    await tester.pumpAndSettle();
    expect(controller.snapshot!.camera3D.distance, lessThan(before));
  });

  testWidgets('3D settings and zoom remain reachable on short phones', (
    tester,
  ) async {
    await setViewport(tester, const Size(320, 600));
    await pumpWorkspace(tester);
    final page = tester.state<MathDrawingPageState>(
      find.byType(MathDrawingPage),
    );
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      page.addAndFocusFormula();
      await tester.pumpAndSettle();
    }
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(find.byTooltip('⌫').hitTestable(), findsOneWidget);
    final settings = find.byTooltip('3D 绘图工具');
    expect(settings.hitTestable(), findsOneWidget);
    for (final name in ['缩放至适合', '放大', '缩小']) {
      final control = find.byTooltip(name);
      expect(control.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(control).overlaps(tester.getRect(settings)),
        isFalse,
      );
    }
  });

  testWidgets('a wrapped editor remains usable above many parameters', (
    tester,
  ) async {
    await setViewport(tester, const Size(800, 800));
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            formulaEditorBuilder: (_, editor, _) =>
                Padding(padding: const EdgeInsets.all(2), child: editor),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.setParameters({
      for (final name in ['A', 'B', 'C', 'D', 'E', 'F']) name: MathParameter(),
    });
    await tester.pumpAndSettle();
    final last = find.byTooltip('设置参数 F');
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    expect(find.byType(MathFormulaField).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide canvas uses full width when formula controls are hidden', (
    tester,
  ) async {
    await setViewport(tester, const Size(840, 600));
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(showFormulaEditor: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final canvas = tester.getRect(find.byType(MathCanvas).first);
    expect(canvas.left, lessThan(24));
    expect(canvas.width, greaterThan(780));
    expect(tester.takeException(), isNull);
  });
}
