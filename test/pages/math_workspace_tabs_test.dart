import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  void expectLinkedFormulaColumn() {
    final header = find.descendant(
      of: find.byType(MathWorksheet),
      matching: find.text('f1'),
    );
    expect(header, findsOneWidget);
    expect(
      find.descendant(
        of: find.ancestor(of: header, matching: find.byType(Row)).first,
        matching: find.byIcon(Icons.link),
      ),
      findsOneWidget,
    );
  }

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
    expect(find.text('x'), findsOneWidget);
    expect(find.text('y'), findsOneWidget);
    expectLinkedFormulaColumn();
    expect(find.text('25.0000'), findsNWidgets(2));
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
    expect(find.text('x'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone formula panel fits stored rows and other panels expand', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 892);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialShowWebView: false,
          initialDocument: MathDrawingDocument(
            name: 'phone',
            drawing: MathDrawingSnapshot(
              formulas: const [],
              parameters: const {},
              activeView: ViewMode.mode2D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
              sceneRecords: [
                MathSceneRecord(
                  id: 'phone-a',
                  kind: 'point',
                  label: 'A',
                  parameters: const {'x': 2, 'y': -3},
                  payload: const {'mode': '2D'},
                ),
                MathSceneRecord(
                  id: 'phone-b',
                  kind: 'point',
                  label: 'B',
                  parameters: const {'x': 7, 'y': 8},
                  payload: const {'mode': '2D'},
                ),
                MathSceneRecord(
                  id: 'phone-value',
                  kind: 'measurement',
                  label: 'Length',
                  payload: const {'mode': '2D', 'value': '5'},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final formulaPanel = find.byKey(const Key('workspace-panel-content'));
    expect(tester.getSize(formulaPanel).height, lessThanOrEqualTo(284));
    for (final row in ['phone-a', 'phone-b', 'phone-value']) {
      final rowRect = tester.getRect(find.byKey(Key('scene-algebra-$row')));
      expect(
        rowRect.bottom,
        lessThanOrEqualTo(tester.getRect(formulaPanel).bottom),
      );
    }

    for (final (panel, height) in [('工具', 312), ('表格', 321), ('数据', 281)]) {
      await tester.tap(find.text(panel).first);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const Key('workspace-panel-content'))).height,
        height,
        reason:
            '$panel should use its phone panel height independent of formulas',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone resize starts from the visible panel height', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 892);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: MathDrawingPage(initialShowWebView: false)),
    );
    await tester.pumpAndSettle();

    final panel = find.byKey(const Key('workspace-panel-content'));
    expect(tester.getSize(panel).height, 72);
    final handle = find.byKey(const Key('workspace-panel-resize'));
    await tester.drag(handle, const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(tester.getSize(panel).height, closeTo(112, 6));
    for (final (mode, canvas) in [('2D', MathCanvas), ('3D', MathCanvas3D)]) {
      await tester.tap(find.text(mode));
      await tester.pumpAndSettle();
      await tester.tap(find.text('工具').first);
      await tester.pumpAndSettle();
      await tester.drag(handle, const Offset(0, 800));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel).height, greaterThan(410));
      expect(
        tester.getSize(find.byType(canvas)).height,
        greaterThanOrEqualTo(140),
      );
      final plot = tester.getRect(find.byType(canvas));
      for (final icon in [
        Icons.center_focus_strong_outlined,
        Icons.add_rounded,
        Icons.remove_rounded,
      ]) {
        final controls = find.byIcon(icon).hitTestable();
        expect(
          List.generate(
            controls.evaluate().length,
            (index) => tester.getCenter(controls.at(index)),
          ).any(plot.contains),
          isTrue,
        );
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow workspace keeps controls and canvas within bounds', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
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
      expect(find.text('x'), findsOneWidget);
      expect(find.text('y'), findsOneWidget);
      expectLinkedFormulaColumn();
      expect(find.text('25.0000'), findsNWidgets(2));
      await tester.tap(find.text('工具'));
      await tester.pumpAndSettle();
      expect(find.byType(Math3DToolbar), findsOneWidget);
      expect(find.byType(MathCanvas3D), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('editing a 3D worksheet source adds linked canvas points', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'a*x',
          initialShowWebView: false,
          options: const MathWorkspaceOptions(initialView: ViewMode.mode3D),
          controller: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('表格'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('3d:0:0:0')), '2');
    await tester.pump();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    expect(
      canvas.objects.any((object) => object.documentId == 'worksheet-p09:0'),
      isTrue,
    );
    expect(
      canvas.objects
          .firstWhere((object) => object.documentId == 'worksheet-p09:0')
          .point
          .x,
      2,
    );
    expect(
      canvas.objects
          .firstWhere((object) => object.documentId == 'worksheet-p09:0')
          .point
          .z,
      2,
    );
    controller.setParameters({'a': MathParameter(value: 2)});
    await tester.pumpAndSettle();
    expect(
      canvas.objects
          .firstWhere((object) => object.documentId == 'worksheet-p09:0')
          .point
          .z,
      4,
    );
  });

  testWidgets('worksheet undo history survives switching workspace modes', (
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
    await tester.pumpAndSettle();
    await tester.tap(find.text('表格'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('2d:0:0:0')), '2');
    await tester.pump();
    final history = tester
        .widget<MathWorksheet>(find.byType(MathWorksheet))
        .history!;
    expect(history.canUndo, isTrue);
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    expect(
      identical(
        history,
        tester.widget<MathWorksheet>(find.byType(MathWorksheet)).history,
      ),
      isTrue,
    );
    expect(history.canUndo, isTrue);
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(history.canRedo, isTrue);
    final cell = find.byKey(const ValueKey('2d:1:0:0'));
    final editable = tester.widget<EditableText>(
      find.descendant(of: cell, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, '-5');
  });

  testWidgets('removed formulas remove their linked worksheet columns', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialExpression: 'x^2',
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('表格'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('2d:0:0:0')), '2');
    await tester.pump();
    expectLinkedFormulaColumn();
    controller.setFormulas(const []);
    await tester.pumpAndSettle();
    expect(find.text('f1'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(MathWorksheet),
        matching: find.byIcon(Icons.link),
      ),
      findsNothing,
    );
  });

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
