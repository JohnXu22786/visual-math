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
    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(find.text('x+2'), findsOneWidget);
    expect(error, findsNothing);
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
  });
}
