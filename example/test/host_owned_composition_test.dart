import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';

void main() {
  testWidgets('discard restores the last plot and clears draft errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HostOwnedCompositionPage()),
    );
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    final discard = find.byTooltip('丢弃未提交更改');
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    final original = canvas.formulaIdentitiesForTesting;
    await tester.enterText(field, 'x*x');
    await tester.pumpAndSettle();
    expect(canvas.formulaIdentitiesForTesting, isNot(original));
    expect(find.text('b = 0'), findsNothing);

    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(find.text('a*x + b'), findsOneWidget);
    expect(find.text('b = 0'), findsOneWidget);
    expect(canvas.formulaIdentitiesForTesting, original);

    await tester.enterText(field, 'x+2');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绘图'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'x+');
    await tester.pumpAndSettle();
    final error = find.text(MathExpression.fromInput('x+').parseError!);
    expect(error, findsOneWidget);
    expect(canvas.formulaIdentitiesForTesting.single, contains(':x+2:'));
    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(find.text('x+2'), findsOneWidget);
    expect(error, findsNothing);
    expect(canvas.formulaIdentitiesForTesting.single, contains(':x+2:'));
  });

  testWidgets('Enter accepts a formula and slider changes survive discard', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HostOwnedCompositionPage()),
    );
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(MathFormulaField),
      matching: find.byType(TextField),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    final controls = find.byType(MathParameterControls);
    MathParameter parameter() =>
        tester.widget<MathParameterControls>(controls).parameters['a']!;

    const accepted = 'a*x+2';
    await tester.enterText(field, accepted);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(canvas.formulaIdentitiesForTesting.single, contains(':$accepted:'));
    final before = parameter();
    final slider = find.byType(Slider);
    expect(slider.hitTestable(), findsOneWidget);
    final bounds = tester.getRect(slider);
    await tester.tapAt(
      Offset(bounds.left + .88 * bounds.width, bounds.center.dy),
    );
    await tester.pumpAndSettle();
    final changed = parameter();
    expect(changed.value, isNot(before.value));
    expect(changed.min, before.min);
    expect(changed.max, before.max);
    expect(changed.step, before.step);

    void expectAcceptedCurve() {
      expect(
        canvas.formulaIdentitiesForTesting.single,
        contains(':$accepted:'),
      );
      final point = canvas.curvePoints.firstWhere(
        (point) => point['x']!.abs() > .1,
      );
      expect(point['y'], closeTo(changed.value * point['x']! + 2, 1e-9));
    }

    expectAcceptedCurve();
    await tester.enterText(field, 'x*x');
    await tester.pumpAndSettle();
    expect(canvas.formulaIdentitiesForTesting.single, contains(':x*x:'));
    expect(find.byType(Slider), findsNothing);
    await tester.tap(find.byTooltip('丢弃未提交更改'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, accepted);
    expect(parameter(), same(changed));
    expectAcceptedCurve();
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens the host-owned formula and parameter composition', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: HostOwnedCompositionPage()),
    );
    await tester.pumpAndSettle();

    expect(find.text('宿主控件组合'), findsOneWidget);
    expect(find.byType(MathFormulaField), findsOneWidget);
    expect(find.byType(MathParameterControls), findsOneWidget);
    expect(find.byType(MathCanvas), findsOneWidget);
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(find.text('a = 1'), findsOneWidget);
    final field = find.byType(MathFormulaField);
    final source = find.descendant(of: field, matching: find.byType(TextField));
    final canvas = find.byType(MathCanvas);
    final expand = find.byTooltip('展开数学键盘');
    expect(tester.widget<MathFormulaField>(field).allowModeSwitch, isFalse);
    expect(find.byIcon(Icons.calculate_outlined), findsNothing);
    expect(expand, findsNothing);

    const expression = 'a*x + b + 1';
    await tester.enterText(source, expression);
    await tester.pumpAndSettle();
    final canvasState = tester.state<MathCanvasState>(canvas);
    final plotted = List<String>.of(canvasState.formulaIdentitiesForTesting);
    expect(plotted.single, contains(':$expression:'));
    final openHeight = tester.getSize(canvas).height;

    await tester.tap(find.byIcon(Icons.keyboard_hide));
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);
    expect(expand.hitTestable(), findsOneWidget);
    expect(tester.getSize(canvas).height, greaterThan(openHeight));
    expect(tester.state<MathCanvasState>(canvas), same(canvasState));
    expect(canvasState.formulaIdentitiesForTesting, plotted);
    expect(tester.widget<TextField>(source).controller!.text, expression);
    expect(find.text('a = 1').hitTestable(), findsOneWidget);
    expect(find.text('b = 0').hitTestable(), findsOneWidget);

    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(expand, findsNothing);
    expect(tester.getSize(canvas).height, openHeight);
    expect(tester.state<MathCanvasState>(canvas), same(canvasState));
    expect(canvasState.formulaIdentitiesForTesting, plotted);
    expect(tester.widget<TextField>(source).controller!.text, expression);
    expect(find.text('a = 1'), findsOneWidget);
    expect(find.text('b = 0'), findsOneWidget);

    await tester.tap(find.byTooltip('丢弃未提交更改'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(source).controller!.text, 'a*x + b');
    expect(
      canvasState.formulaIdentitiesForTesting.single,
      contains(':a*x + b:'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('host-owned composition follows the selected English language', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HostOwnedCompositionPage(isEnglish: true)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Host-owned controls'), findsOneWidget);
    expect(find.text('Formula'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_hide));
    await tester.pumpAndSettle();
    final expand = find.byTooltip('Expand math keyboard');
    expect(expand.hitTestable(), findsOneWidget);
    expect(find.byTooltip('展开数学键盘'), findsNothing);
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(expand, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
