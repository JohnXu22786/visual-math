import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    'workspace limits integral actions by view and drops stale results',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.pumpWidget(
        const MaterialApp(
          home: MathDrawingPage(
            initialMathematicalMode: false,
            initialShowWebView: false,
            options: MathWorkspaceOptions(showKeyboard: false),
          ),
        ),
      );
      await tester.pump();
      await tap(find.byTooltip('公式操作').first);
      expect(find.text('三重积分'), findsNothing);
      expect(find.text('参数曲面面积'), findsNothing);
      await tap(find.text('二重积分'));
      await tap(find.text('计算'));
      expect(find.textContaining('已收敛'), findsOneWidget);
      await tester.enterText(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .first,
        '1/x',
      );
      await tester.pump();
      expect(find.textContaining('已收敛'), findsNothing);
      await tap(find.text('计算'));
      expect(find.textContaining('无效定义域'), findsOneWidget);
      await tap(find.text('关闭'));
      await tap(find.text('3D'));
      await tap(find.byTooltip('公式操作').first);
      expect(find.text('二重积分'), findsNothing);
      expect(find.text('三重积分'), findsOneWidget);
      await tap(find.text('参数曲面面积'));
      await tap(find.text('计算'));
      expect(find.textContaining('已收敛'), findsOneWidget);
    },
  );
}
