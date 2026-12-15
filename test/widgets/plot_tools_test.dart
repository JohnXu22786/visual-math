import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    '2D tools stay open for consecutive changes and close with Escape',
    (tester) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MathCanvas(key: key)),
        ),
      );
      await tester.tap(find.byIcon(Icons.auto_awesome));
      await tester.pumpAndSettle();
      expect(find.text('分析与测量'), findsOneWidget);
      expect(find.text('视图与显示'), findsOneWidget);
      expect(find.text('定积分与面积'), findsNothing);
      for (final label in ['坐标轴', '网格']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Switch>(
                find.descendant(
                  of: find.widgetWithText(ListTile, label),
                  matching: find.byType(Switch),
                ),
              )
              .value,
          isFalse,
        );
      }
      expect(key.currentState!.showAxes, isFalse);
      expect(key.currentState!.showGrid, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('视图与显示'), findsNothing);
    },
  );
  testWidgets('3D phone sheet scrolls to the last view and dismisses', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: MathCanvas3D()),
      ),
    );
    await tester.tap(find.byTooltip('3D 绘图工具'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('显示与投影'), findsOneWidget);
    await tester.ensureVisible(find.text('侧视 yOz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('侧视 yOz'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });
}
