import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    '2D geometry dialog recomputes the frame and clears stale values',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: MathDrawingPage(
            initialExpression: '(cos(t),sin(t))',
            initialMathematicalMode: false,
            initialShowWebView: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('公式操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('参数曲线几何'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '0');
      await tester.tap(find.text('计算'));
      await tester.pumpAndSettle();
      expect(find.textContaining('3.14159'), findsOneWidget);
      expect(find.textContaining('单位切向量'), findsOneWidget);
      expect(find.textContaining('±'), findsNWidgets(5));
      await tester.enterText(field, '9');
      await tester.pump();
      expect(find.textContaining('单位切向量'), findsNothing);
      await tester.tap(find.text('计算'));
      await tester.pumpAndSettle();
      expect(find.textContaining('无效定义域'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('polar formulas retain domain actions without pair geometry', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'r(deg)=deg/90+sin(theta)',
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('公式操作'));
    await tester.pumpAndSettle();
    expect(find.text('设置定义域'), findsOneWidget);
    expect(find.text('参数曲线几何'), findsNothing);
  });
}
