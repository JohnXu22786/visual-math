import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

Future<void> _pumpWorkspace(WidgetTester tester) async {
  // Keep pumping deterministic frames for the canvas' active animation ticker.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets(
    '2D local analysis invalidates results when bounds change on narrow screens',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: controller,
            initialMathematicalMode: false,
            initialShowWebView: false,
            options: const MathWorkspaceOptions(
              show3D: false,
              showFormulaEditor: false,
              showKeyboard: false,
            ),
            initialDocument: MathDrawingDocument(
              name: 'Linear',
              drawing: MathDrawingSnapshot(
                formulas: [FormulaEntry(rawExpression: 'x-1')],
                parameters: const {},
                activeView: ViewMode.mode2D,
                activeTool: ConstructionTool.move,
                viewport2D: Viewport.defaultViewport(),
                camera3D: const Camera3D(),
                projection3D: ProjectionType.parallel,
                scene3D: const [],
              ),
            ),
          ),
        ),
      );
      await _pumpWorkspace(tester);

      await tester.tap(find.byTooltip('视图设置'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('局部分析'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('数值求根'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('查找'));
      await _pumpWorkspace(tester);
      expect(find.textContaining('已收敛'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '3');
      await tester.pump();
      expect(find.textContaining('已收敛'), findsNothing);
      await tester.tap(find.text('查找'));
      await _pumpWorkspace(tester);
      expect(find.textContaining('未找到候选'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
