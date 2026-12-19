import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  Future<MathCanvasState> plot(
    WidgetTester tester,
    List<String> formulas, {
    (double, double, double, double) bounds = (-4, -3, 4, 3),
  }) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 640, height: 480, child: MathCanvas(key: key)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await key.currentState!.setViewport(
      bounds.$1,
      bounds.$2,
      bounds.$3,
      bounds.$4,
    );
    await key.currentState!.setFormulas([
      for (final formula in formulas)
        FormulaEntry(
          rawExpression: formula,
          parsed: MathExpression.fromInput(formula),
          color: Colors.blue,
          identity: formula,
        ),
    ]);
    await tester.pumpAndSettle();
    return key.currentState!;
  }

  Future<void> inspect(WidgetTester tester, double x, double y) async {
    await tester.tapAt(
      tester.getCenter(find.byType(MathCanvas)) + Offset(x * 80, -y * 80),
    );
    await tester.pumpAndSettle();
  }

  Future<void> toggle(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('root switches between its radical and original decimal', (
    tester,
  ) async {
    await plot(tester, ['x^2-2']);
    await inspect(tester, 1.414, 0);
    final decimal = find.textContaining(
      RegExp(r'x = 1\.41\d{6}\ny = 0\.00000000'),
    );
    expect(decimal, findsOneWidget);
    await toggle(tester, '精确值');
    expect(find.text('x = √2\ny = 0'), findsOneWidget);
    await toggle(tester, '近似值');
    expect(decimal, findsOneWidget);
  });

  testWidgets('vertex and y-intercept retain rational coefficients', (
    tester,
  ) async {
    await plot(tester, ['3*x^2-2*x+0.5']);
    await inspect(tester, 1 / 3, 1 / 6);
    await toggle(tester, '精确值');
    expect(find.text('x = 1/3\ny = 1/6'), findsOneWidget);
    await toggle(tester, '关闭');
    await inspect(tester, 0, 0.5);
    await toggle(tester, '精确值');
    expect(find.text('x = 0\ny = 1/2'), findsOneWidget);
  });

  testWidgets('intersection selects the negative branch and evaluates y', (
    tester,
  ) async {
    await plot(tester, ['x^2-2', '2*x']);
    await inspect(tester, -0.732, -1.464);
    await toggle(tester, '精确值');
    expect(find.text('x = 1 - √3\ny = 2 - 2√3'), findsOneWidget);
  });

  testWidgets('unsupported formula keeps decimals with explicit fallback', (
    tester,
  ) async {
    await plot(tester, ['sin(x)']);
    await inspect(tester, 0, 0);
    expect(find.textContaining('x = '), findsOneWidget);
    expect(find.text('无法确定精确值，显示近似值'), findsOneWidget);
    expect(find.text('精确值'), findsNothing);
  });

  testWidgets('implicit circle solves the negative y-intercept', (
    tester,
  ) async {
    await plot(tester, ['x^2+y^2=2'], bounds: (-3.96, -3, 4.04, 3));
    await inspect(tester, -0.04, -1.414);
    await toggle(tester, '精确值');
    expect(find.text('x = 0\ny = -√2'), findsOneWidget);
  });
  testWidgets(
    'shallow vertex remains exact when nearby samples round to a tie',
    (tester) async {
      await plot(
        tester,
        ['(x-1)^2/1000000000+1'],
        bounds: (0.96, 0.97, 1.04, 1.03),
      );
      await inspect(tester, 0, 0);
      await toggle(tester, '精确值');
      expect(find.text('x = 1\ny = 1'), findsOneWidget);
    },
  );
  testWidgets(
    'intersection remains exact when a sample rounds to zero difference',
    (tester) async {
      await plot(tester, ['1', '1+(x-1.008001)/100000000000']);
      await inspect(tester, 1.008, 1);
      await toggle(tester, '精确值');
      expect(find.text('x = 1008001/1000000\ny = 1'), findsOneWidget);
    },
  );
  testWidgets('coincident pairs retain an exact solution after deduplication', (
    tester,
  ) async {
    const formulas = ['sin(x)+1', 'x+1', '2*x+1'];
    final state = await plot(tester, formulas);
    for (final formula in formulas) {
      state.setFormulaCharacteristicForTesting(formula, 'Y轴交点', false);
    }
    await tester.pumpAndSettle();
    await inspect(tester, 0, 1);
    await toggle(tester, '精确值');
    expect(find.text('x = 0\ny = 1'), findsOneWidget);
  });
  testWidgets('small quadratic root survives cancellation in marker matching', (
    tester,
  ) async {
    await plot(tester, ['x^2/1000000000000000000+x-1']);
    await inspect(tester, 1, 0);
    await toggle(tester, '精确值');
    expect(
      find.text(
        'x = -500000000000000000 + 1000000000√250000000000000001\ny = 0',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('\ny = 0'), findsOneWidget);
  });
  testWidgets('steep tangent resolves despite rounded heights', (tester) async {
    await plot(tester, ['100*x-99', '100*x-99+(x-1.001)^2']);
    await inspect(tester, 1.001, 1.1);
    await toggle(tester, '精确值');
    expect(find.text('x = 1001/1000\ny = 11/10'), findsOneWidget);
  });
}
