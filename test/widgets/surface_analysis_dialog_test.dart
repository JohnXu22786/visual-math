import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    '3D analysis clears stale results and switches to implicit normals',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(body: MathCanvas3D()),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('3D 视图设置'));
      await tap(find.text('曲面微分'));
      await tester.enterText(find.byKey(const ValueKey('x')), '1.0000004');
      await tap(find.text('计算'));
      expect(find.textContaining(RegExp('切平面.*1\\.0000004')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('x')), '0');
      await tester.enterText(find.byType(TextField).first, 'x^2+y^2+z^2=1');
      await tester.pumpAndSettle();
      expect(find.textContaining('切平面'), findsNothing);
      await tap(find.text('隐式曲面'));
      await tap(find.text('计算'));
      expect(find.textContaining('法向量'), findsOneWidget);
      await tap(find.text('添加'));
      final ray = tester
          .state<MathCanvas3DState>(find.byType(MathCanvas3D))
          .objects
          .single;
      expect(ray.lineKind, Line3DKind.ray);
      expect(tester.takeException(), isNull);
    },
  );
}
