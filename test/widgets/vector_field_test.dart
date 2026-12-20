import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    'canvas menus open dimension-specific fields and discard stale results on edit',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const MathDrawingPage(initialShowWebView: false),
        ),
      );
      await tester.pumpAndSettle();
      for (final space in [false, true]) {
        if (space) {
          await tester.tap(find.text('3D'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip(space ? '3D 视图设置' : '视图设置'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('向量场'));
        await tester.pumpAndSettle();
        expect(find.text('Vz'), space ? findsOneWidget : findsNothing);
        expect(find.textContaining('散度'), findsOneWidget);
        final plot = find.byKey(const ValueKey('vector-field-plot'));
        await tester.ensureVisible(plot);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(plot) + const Offset(70, 0));
        await tester.pump();
        expect(find.text('|V| = 0'), findsNothing);
        final first = find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .first;
        await tester.ensureVisible(first);
        await tester.enterText(first, '1/x');
        await tester.pump();
        expect(find.textContaining('散度'), findsNothing);
        await tester.tap(find.text('绘制与分析'));
        await tester.pumpAndSettle();
        expect(find.textContaining('无效采样'), findsOneWidget);
        expect(find.textContaining('= 定义域无效'), findsOneWidget);
        await tester.enterText(first, '(1e16+1)-1e16');
        await tester.tap(find.text('绘制与分析'));
        await tester.pumpAndSettle();
        expect(find.textContaining('= 数值无法确认'), findsOneWidget);
        expect(find.textContaining('精度不足'), findsOneWidget);
        expect(find.textContaining('无效采样'), findsNothing);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}
