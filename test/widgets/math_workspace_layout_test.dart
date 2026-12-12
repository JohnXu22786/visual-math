import 'package:flutter/material.dart';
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
    await setViewport(tester, const Size(840, 1280));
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
    expect(lastFormula.top, greaterThanOrEqualTo(formulaViewport.top));
    expect(lastFormula.bottom, lessThanOrEqualTo(keyboard.top));

    controller.setActiveView(ViewMode.mode3D);
    await tester.pumpAndSettle();
    expect(find.byType(MathCanvas3D), findsOneWidget);
    tester.view.physicalSize = const Size(800, 360);
    await tester.pumpAndSettle();
    expect(find.byType(MathCanvas3D), findsOneWidget);
    expect(tester.takeException(), isNull);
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
    expect(canvas.height, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide canvas uses full width when formula controls are hidden', (
    tester,
  ) async {
    await setViewport(tester, const Size(840, 1280));
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            showFormulaEditor: false,
            showParameterControls: false,
          ),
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
