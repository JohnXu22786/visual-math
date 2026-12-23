import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';

void main() {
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
