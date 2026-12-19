import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math/src/widgets/implicit_region_overlay.dart';

void main() {
  testWidgets(
    'combine curves, query a strict boundary, then remove the region',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(body: MathCanvas()),
        ),
      );
      final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
      await canvas.setFormulas(const [
        FormulaEntry(rawExpression: 'x^2+y^2=1'),
        FormulaEntry(rawExpression: 'y=0'),
      ]);
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> open() async {
        await tap(find.byTooltip('视图设置'));
        await tap(find.text('复合区域'));
      }

      await open();
      await tap(find.text('OR'));
      await tap(find.text('绘制'));
      await tap(find.textContaining('网格近似'));
      await tester.enterText(find.byType(TextField).first, '1');
      await tester.enterText(find.byType(TextField).last, '0');
      await tap(find.text('检查点'));
      expect(find.text('不属于区域'), findsOneWidget);
      await tap(find.text('完成'));
      await open();
      await tap(find.text('≤').first);
      await tap(find.text('绘制'));
      await tap(find.textContaining('网格近似'));
      await tester.enterText(find.byType(TextField).first, '1');
      await tester.enterText(find.byType(TextField).last, '0');
      await tap(find.text('检查点'));
      expect(find.text('属于区域'), findsOneWidget);
      await tap(find.text('完成'));
      await open();
      await tap(find.text('移除'));
      expect(find.textContaining('网格近似'), findsNothing);
      await canvas.setFormulas(const [
        FormulaEntry(rawExpression: 'y', parameterValues: {'y': -2}),
        FormulaEntry(rawExpression: 'x=pi', parameterValues: {'pi': 1}),
      ]);
      await tester.pumpAndSettle();
      await open();
      expect(find.text('y < (-2.0)'), findsOneWidget);
      expect(find.text('x < (1.0)'), findsOneWidget);
      await tap(find.text('取消'));
      await canvas.setFormulas(const [
        FormulaEntry(rawExpression: 'y=1/(1/0)'),
      ]);
      await tester.pumpAndSettle();
      await open();
      await tap(find.text('绘制'));
      GraphPainter graph() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<GraphPainter>()
          .single;
      expect(graph().curves, isEmpty);
      await canvas.setFormulas(const [FormulaEntry(rawExpression: 'cos(x)=0')]);
      await tester.pumpAndSettle();
      for (final op in ['<', '≤']) {
        await open();
        await tap(find.text(op));
        await tap(find.text('绘制'));
        expect(graph().curves, isNotEmpty);
        expect(graph().dashedCurves, op == '<' ? isNotEmpty : isEmpty);
      }
      expect(tester.takeException(), isNull);
    },
  );

  test('dash clipping skips offscreen length and bounds stroke count', () {
    final branches = <Offset?>[];
    for (double x = 0; x < 60; x += 6) {
      for (double y = 1; y <= 5; y++)
        branches.addAll([Offset(x, y), Offset(x + 6, y), null]);
    }
    final lengths = <int, double>{};
    for (final metric in regionDashes(
      branches,
      const Size(60, 60),
    ).computeMetrics()) {
      final y = metric.getTangentForOffset(0)!.position.dy.round();
      lengths[y] = (lengths[y] ?? 0) + metric.length;
    }
    expect(lengths, hasLength(5));
    expect(lengths.values, everyElement(closeTo(36, 0.01)));
    final path = <Offset?>[];
    for (var x = 0; x < 600; x++) {
      path.add(Offset(x.toDouble(), -10000));
      path.add(Offset(x.toDouble(), 10000));
      path.add(null);
    }
    final dashed = regionDashes(path, const Size(600, 600));
    final metrics = dashed.computeMetrics().toList();
    expect(metrics.length, inInclusiveRange(1, 5000));
    expect(dashed.getBounds().top, greaterThanOrEqualTo(-1));
    expect(dashed.getBounds().bottom, lessThanOrEqualTo(601));
  });
}
