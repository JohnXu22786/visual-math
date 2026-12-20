import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    '3D section preview invalidates edits and preserves disconnected paths',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: MathCanvas3D(key: key)),
        ),
      );
      Future<void> tap(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('3D 视图设置'));
      await tester.pumpAndSettle();
      await tap('截面与交线');
      await tap('计算');
      expect(find.text('添加到 3D'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'x^2+z^2=1');
      await tester.pumpAndSettle();
      expect(find.text('添加到 3D'), findsNothing);
      expect(key.currentState!.objects, isEmpty);
      await tap('计算');
      await tap('添加到 3D');
      final curve = key.currentState!.objects.single;
      expect(curve.label, 'x^2+z^2=1 ∩ z=0');
      expect(curve.curveStarts.length, 1);
      expect(curve.vertices.every((p) => p.z == 0 && p.x.abs() == 1), isTrue);
    },
  );
}
