import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/widgets/math_tool_picker_grid.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('collapsed tools are searchable and group jumps reopen them', (
    tester,
  ) async {
    Math2DToolId? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 412,
            height: 300,
            child: Math2DToolCatalogPicker(
              selected: Math2DToolId.move,
              onSelected: (tool) => selected = tool,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextButton), findsNWidgets(72));
    await tester.tap(find.text('基本工具'));
    await tester.pumpAndSettle();
    expect(find.text('移动'), findsNothing);
    await tester.enterText(find.byType(TextField), 'xyzzy');
    await tester.pumpAndSettle();
    expect(find.text('未找到工具'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '移动');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '移动'), findsOneWidget);
    await tester.tap(find.byTooltip('分组'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('基本工具').last);
    await tester.pumpAndSettle();
    expect(find.byType(TextButton), findsNWidgets(72));
    await tester.tap(find.text('移动'));
    expect(selected, Math2DToolId.move);
  });

  testWidgets('search keeps keyboard focus when the panel shrinks', (
    tester,
  ) async {
    Widget panel(double height) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 412,
          height: height,
          child: Math2DToolCatalogPicker(
            selected: Math2DToolId.move,
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpWidget(panel(200));
    await tester.enterText(find.byType(TextField), '交');
    await tester.pumpWidget(panel(100));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    tester.testTextInput.enterText('交点');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '交点'), findsOneWidget);
    await tester.pumpWidget(panel(200));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
  });

  testWidgets(
    'compact density keeps copy style below the phone fold and reachable',
    (tester) async {
      Math2DToolId? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(visualDensity: VisualDensity.compact),
          home: Scaffold(
            body: SizedBox(
              width: 412,
              height: 312,
              child: Math2DToolCatalogPicker(
                selected: Math2DToolId.move,
                onSelected: (id) => selected = id,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final copy = find.widgetWithText(TextButton, '复制样式');
      final viewport = tester.getRect(find.byType(SingleChildScrollView));
      expect(tester.getRect(copy).top, greaterThanOrEqualTo(viewport.bottom));
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      await tester.tap(copy);
      expect(selected, Math2DToolId.copyStyle);
    },
  );
}
