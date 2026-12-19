import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math/src/widgets/inequality_overlay.dart';

void main() {
  testWidgets('distinct large endpoints and retained self-comparison', (
    tester,
  ) async {
    final formulas = {
      'a': FormulaEntry(
        rawExpression: 'x-1000001',
        parsed: MathExpression.fromInput('x-1000001'),
      ),
    };
    String label(String s) => s;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InequalityOverlay(
            choice: (f: 'a', g: null, relation: '>', plane: false),
            formulas: formulas,
            bounds: (1000000.0, -1.0, 1000002.0, 1.0),
            label: label,
          ),
        ),
      ),
    );
    final context = tester.element(find.byType(InequalityOverlay));
    chooseInequality(context, formulas, (
      f: 'a',
      g: 'a',
      relation: '>',
      plane: false,
    ), label);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('有限采样'));
    await tester.pumpAndSettle();
    final details = tester.widget<Text>(find.textContaining('Δx')).data!;
    expect(details, contains('1000001.0, 1000002.0]'));
  });

  testWidgets('apply and remove inequality while panning narrow dark canvas', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: MathCanvas(initialExpression: 'x^2-1')),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('视图设置'));
    await tap(find.text('不等式区域'));
    await tap(find.text('绘制'));
    final summary = find.textContaining('有限采样');
    final before = tester.widget<Text>(summary).data;
    await tester.drag(find.byType(MathCanvas), const Offset(-90, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(summary).data, isNot(before));
    await tap(find.byTooltip('视图设置'));
    await tap(find.text('不等式区域'));
    await tap(find.text('f(x) > 0'));
    await tap(find.text('y > f(x)').last);
    await tap(find.text('绘制'));
    expect(find.textContaining('y > f(x)'), findsOneWidget);
    await tap(find.byTooltip('视图设置'));
    await tap(find.text('不等式区域'));
    await tap(find.text('≥'));
    await tap(find.text('绘制'));
    expect(find.textContaining('y ≥ f(x)'), findsOneWidget);
    await tap(summary);
    expect(find.textContaining('Δx'), findsOneWidget);
    await tap(find.text('完成'));
    await tap(find.byTooltip('视图设置'));
    await tap(find.text('不等式区域'));
    await tap(find.text('移除'));
    expect(summary, findsNothing);
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setFormulas(const [
      FormulaEntry(rawExpression: 'x', identity: ''),
      FormulaEntry(rawExpression: 'x^2', identity: ''),
    ]);
    await tester.pumpAndSettle();
    await tap(find.byTooltip('视图设置'));
    await tap(find.text('不等式区域'));
    await tap(find.text('f(x) > 0'));
    await tap(find.text('f(x) > g(x)').last);
    await tap(find.text('绘制'));
    expect(find.textContaining('f(x) > g(x)'), findsOneWidget);
    await tap(find.byTooltip('视图设置'));
    await tap(find.text('不等式区域'));
    await tap(find.text('f(x) > g(x)').last);
    await tap(find.text('f(x) > 0').last);
    await tap(find.text('绘制'));
    expect(summary, findsOneWidget);
    await canvas.setFormulas(const [
      FormulaEntry(rawExpression: 'x^2', identity: ''),
    ]);
    await tester.pumpAndSettle();
    expect(summary, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
