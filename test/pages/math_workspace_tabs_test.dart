import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('workspace tabs expose formula, tools, table, and data panels', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'x^2',
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('公式'), findsOneWidget);
    expect(find.text('工具'), findsOneWidget);
    expect(find.text('表格'), findsOneWidget);
    expect(find.text('数据'), findsOneWidget);
    expect(find.byType(MathCanvas), findsOneWidget);

    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工具'));
    await tester.pumpAndSettle();
    expect(find.byType(Math3DToolbar), findsOneWidget);

    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('表格'));
    await tester.pumpAndSettle();
    expect(find.text('公式 / x'), findsOneWidget);
    expect(find.text('25.000'), findsNWidgets(2));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.vertical,
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('数据'));
    await tester.pumpAndSettle();
    expect(find.textContaining('统计'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('panel choice is retained per view and divider resizes it', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: MathDrawingPage(initialShowWebView: false)),
    );
    await tester.pump();
    await tester.tap(find.text('表格'));
    await tester.pumpAndSettle();
    final before = tester
        .getRect(find.byKey(const Key('workspace-panel-resize')))
        .top;
    await tester.drag(
      find.byKey(const Key('workspace-panel-resize')),
      const Offset(0, 70),
    );
    await tester.pumpAndSettle();
    final after = tester
        .getRect(find.byKey(const Key('workspace-panel-resize')))
        .top;
    expect(after, greaterThan(before));
    await tester.tap(find.text('数据'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('表格'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const Key('workspace-panel-resize'))).top,
      after,
    );
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(find.byType(MathFormulaField), findsOneWidget);
    await tester.tap(find.text('工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    expect(find.text('公式 / x'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow workspace keeps controls and canvas within bounds', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 320,
          height: 700,
          child: MathDrawingPage(initialShowWebView: false),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('公式'), findsOneWidget);
    expect(find.byType(MathCanvas), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '3D sampling labels the surface value and side by side tools work',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MathDrawingPage(
            initialExpression: 'x^2',
            initialShowWebView: false,
            options: MathWorkspaceOptions(
              initialView: ViewMode.mode3D,
              presentation: MathWorkspacePresentation(sideBySide3DTools: true),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('表格'));
      await tester.pumpAndSettle();
      expect(find.text('z (y=0)'), findsOneWidget);
      expect(find.text('25.000'), findsNWidgets(2));
      await tester.tap(find.text('工具'));
      await tester.pumpAndSettle();
      expect(find.byType(Math3DToolbar), findsOneWidget);
      expect(find.byType(MathCanvas3D), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('short viewports suppress panel chrome before overflow', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 320,
          height: 110,
          child: MathDrawingPage(
            initialShowWebView: false,
            options: MathWorkspaceOptions(showAppBar: false),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(MathCanvas), findsOneWidget);
    await tester.tap(find.text('工具'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('short embedded view keeps host selector builder reachable', (
    tester,
  ) async {
    var built = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: SizedBox(
            width: 320,
            height: 110,
            child: MathDrawingPage(
              initialShowWebView: false,
              options: MathWorkspaceOptions(
                showScaffold: false,
                showViewSelector: false,
                viewSelectorBuilder: (context, content, actions) {
                  built = true;
                  return SizedBox(height: 200, child: content);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(built, isTrue);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(MathCanvas), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('table and data stay available without a scaffold', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            showScaffold: false,
            showFormulaEditor: false,
            show3DTools: false,
            show2DCanvasActions: false,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('表格'), findsOneWidget);
    expect(find.text('数据'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hidden view selector option is respected by host builder', (
    tester,
  ) async {
    var built = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            showViewSelector: false,
            viewSelectorBuilder: (context, content, actions) {
              built = true;
              return content;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(built, isTrue);
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('公式'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('embedded host can keep tabs without a scaffold', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            showScaffold: false,
            showFormulaEditor: false,
            show3DTools: false,
            show2DCanvasActions: false,
            viewSelectorBuilder: (context, content, actions) => content,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('表格'), findsOneWidget);
    expect(find.text('数据'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom 2D actions are mounted once in the tools panel', (
    tester,
  ) async {
    final actionKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            canvas2DActionsBuilder: (context, content, actions) =>
                Text('Host canvas action', key: actionKey),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(actionKey), findsOneWidget);
    await tester.tap(find.text('工具'));
    await tester.pumpAndSettle();
    expect(find.byKey(actionKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('parameter-only formula tab stays disabled without parameters', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            showFormulaEditor: false,
            showParameterControls: true,
            show3DTools: false,
            show2DCanvasActions: false,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('公式'));
    await tester.pumpAndSettle();
    expect(find.byType(MathFormulaField), findsNothing);
    expect(find.text('表格'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled 3D tools do not open an empty panel', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            show2D: false,
            show3D: true,
            initialView: ViewMode.mode3D,
            show3DTools: false,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(MathFormulaField), findsOneWidget);
    await tester.tap(find.text('工具'));
    await tester.pumpAndSettle();
    expect(find.byType(MathFormulaField), findsOneWidget);
    expect(find.byType(Math3DToolbar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reserved formula row remains visible when keyboard opens', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          options: MathWorkspaceOptions(
            presentation: MathWorkspacePresentation(reserveFormulaRow: true),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('公式操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开数学键盘'));
    await tester.pumpAndSettle();
    expect(find.byType(MathFormulaField), findsOneWidget);
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('workspace panel can collapse and reopen', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: MathDrawingPage(initialShowWebView: false)),
    );
    await tester.pump();
    await tester.tap(find.text('公式'));
    await tester.pumpAndSettle();
    expect(find.byType(MathFormulaField), findsNothing);
    await tester.tap(find.text('公式'));
    await tester.pumpAndSettle();
    expect(find.byType(MathFormulaField), findsOneWidget);
  });
}
