import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    '3D menu discards stale results and adds only the approved mesh',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: MathCanvas3D(
              key: key,
              errorBuilder: (_, message) => Text('Host: ' + message),
            ),
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('3D 视图设置'));
      await tap(find.text('隐式曲面'));
      await tap(find.text('计算'));
      expect(find.text('添加'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'x=');
      await tester.pumpAndSettle();
      expect(find.text('添加'), findsNothing);
      await tap(find.text('计算'));
      expect(key.currentState!.objects, isEmpty);
      expect(find.textContaining('Host: '), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'sqrt(x-9999.15)-z');
      await tester.enterText(find.byType(TextField).at(1), '9999.1');
      await tester.enterText(find.byType(TextField).at(2), '9999.2');
      await tap(find.text('计算'));
      expect(find.textContaining('(9999.103'), findsWidgets);
      await tester.enterText(find.byType(TextField).first, 'z=0');
      await tester.pumpAndSettle();
      await tap(find.text('计算'));
      await tap(find.text('添加'));
      expect(
        key.currentState!.objects.single.vertices.every((p) => p.z == 0),
        isTrue,
      );
      expect(key.currentState!.objects.single.indices, isNotEmpty);
    },
  );
}
