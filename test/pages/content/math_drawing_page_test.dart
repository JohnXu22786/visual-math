import 'dart:async';

import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

Widget _buildTestApp({
  String? initialExpression,
  MathDrawingController? controller,
  bool initialMathematicalMode = false,
  MathWorkspaceOptions options = const MathWorkspaceOptions(),
}) {
  return MaterialApp(
    home: MathDrawingPage(
      initialExpression: initialExpression,
      controller: controller,
      initialMathematicalMode: initialMathematicalMode,
      initialShowWebView: false,
      options: options,
    ),
    localizationsDelegates: const [
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
  );
}

Finder _rowColorButton(String label) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == label,
);

Finder _hiddenEye(Finder button) =>
    find.descendant(of: button, matching: find.byIcon(Icons.visibility_off));

void _expectColorSemantics(
  WidgetTester tester,
  Finder button,
  String label, {
  String value = '',
}) {
  final node = tester.getSemantics(button);
  var root = node;
  while (root.parent != null) {
    root = root.parent!;
  }
  final matches = <SemanticsNode>[];
  void visit(SemanticsNode current) {
    if (current.isMergedIntoParent) return;
    final data = current.getSemanticsData();
    if (data.tooltip == label || data.label == label) matches.add(current);
    current.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root);
  expect(matches, hasLength(1));
  final data = matches.single.getSemanticsData();
  expect(data.tooltip, label);
  expect(data.label, isEmpty);
  expect(data.value, value);
  expect(data.hasAction(SemanticsAction.tap), isTrue);
}

Future<void> _chooseFormulaAction(
  WidgetTester tester,
  int rowIndex,
  String action,
) async {
  if (find.byTooltip('公式操作').evaluate().isEmpty &&
      find.text('公式').evaluate().isNotEmpty) {
    await tester.tap(find.text('公式').first);
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(find.byTooltip('公式操作').at(rowIndex));
  await tester.tap(find.byTooltip('公式操作').at(rowIndex));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action).last);
  await tester.pumpAndSettle();
}

Future<void> _switchToSourceMode(
  WidgetTester tester, {
  int rowIndex = 0,
}) async {
  final toggle = find.byTooltip('切换到系统键盘 / LaTeX 源码');
  if (toggle.evaluate().isNotEmpty) {
    await tester.tap(toggle.at(rowIndex));
  } else {
    await _chooseFormulaAction(tester, rowIndex, '切换到 LaTeX 输入');
  }
  await tester.pumpAndSettle();
}

Future<void> _plotWithKeyboard(WidgetTester tester, int rowIndex) async {
  final apply = find.byTooltip('绘制');
  if (apply.evaluate().isEmpty) {
    await tester.ensureVisible(find.byTooltip('公式操作').at(rowIndex));
    await tester.tap(find.byTooltip('公式操作').at(rowIndex));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开数学键盘'));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(apply);
  await tester.tap(apply);
  await tester.pumpAndSettle();
  final hide = find.byTooltip('收起数学键盘');
  if (hide.evaluate().isNotEmpty) {
    await tester.tap(hide);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byTooltip('公式操作').at(rowIndex));
  await tester.pumpAndSettle();
  final sourceMode = find.text('切换到 LaTeX 输入');
  if (sourceMode.evaluate().isNotEmpty) {
    await tester.tap(sourceMode);
    await tester.pumpAndSettle();
  }
}

Widget _testDeleteActions(
  BuildContext context,
  Widget defaultContent,
  MathWorkspaceRegionActions actions,
) => SizedBox(
  width: MediaQuery.sizeOf(context).width,
  child: Stack(
    children: [
      defaultContent,
      Positioned(
        top: 0,
        right: 0,
        child: Wrap(
          children: [
            for (var index = 0; index < actions.formulaCount; index++)
              IconButton(
                tooltip: '测试删除公式 ${index + 1}',
                onPressed: () => actions.removeFormula(index),
                icon: const Icon(Icons.delete),
              ),
          ],
        ),
      ),
    ],
  ),
);

void main() {
  testWidgets('2D tool actions expose a typed current identifier', (
    tester,
  ) async {
    late MathWorkspaceRegionActions actions;
    await tester.pumpWidget(
      _buildTestApp(
        options: MathWorkspaceOptions(
          show3D: false,
          initialView: ViewMode.mode2D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
          canvas2DActionsBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(actions.active2DTool, isNull);
    actions.select2DAction(Math2DWorkspaceAction.zoomIn);
    await tester.pumpAndSettle();
    expect(actions.active2DAction, Math2DWorkspaceAction.zoomIn);
    // The original enum members and callback remain usable by embedding hosts.
    actions.select2DTool(Math2DToolId.zoomIn);
    await tester.pumpAndSettle();
    expect(actions.active2DTool, Math2DToolId.zoomIn);
    expect(actions.active2DAction, Math2DWorkspaceAction.zoomIn);
    actions.cancel2DTool(MathToolCancellationReason.user);
    await tester.pumpAndSettle();
    expect(actions.active2DTool, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2D action selection cancels when the view tab changes', (
    tester,
  ) async {
    late MathWorkspaceRegionActions actions;
    await tester.pumpWidget(
      _buildTestApp(
        options: MathWorkspaceOptions(
          initialView: ViewMode.mode2D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
          viewSelectorBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    actions.select2DAction(Math2DWorkspaceAction.zoomIn);
    await tester.pumpAndSettle();
    expect(actions.active2DAction, Math2DWorkspaceAction.zoomIn);
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(actions.active2DTool, isNull);
    expect(tester.takeException(), isNull);
  });

  for (final english in [false, true]) {
    testWidgets(
      'integral pickers keep long expressions reachable in ${english ? 'English' : 'Chinese'}',
      (tester) async {
        const translated = {
          '绘图工具': 'Drawing tools',
          '定积分与面积': 'Definite integral and area',
          '计算类型': 'Calculation type',
          '定积分（带符号）': 'Signed definite integral',
          '曲线与 x 轴围成的面积': 'Area enclosed by the curve and the horizontal axis',
          '两曲线之间的面积': 'Area enclosed between the two selected curves',
          '函数': 'Function',
          '第二个函数': 'Second function',
          '下限': 'Lower bound',
          '上限': 'Upper bound',
          '计算': 'Calculate',
          '取消': 'Cancel',
          '结果：{value}\n估计绝对误差：{error}':
              'Result: {value}\nEstimated absolute error: {error}',
        };
        String label(String source) =>
            english ? translated[source] ?? source : source;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final controller = MathDrawingController();
        final first = List.filled(18, '1*x').join('+');
        final second = List.filled(18, '2*x').join('+');
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(english ? 2 : 1)),
              child: child!,
            ),
            home: MathDrawingPage(
              controller: controller,
              initialMathematicalMode: false,
              initialShowWebView: false,
              options: MathWorkspaceOptions(
                show3D: false,
                showFormulaEditor: false,
                showKeyboard: false,
                presentation: MathWorkspacePresentation(
                  labels: MathWorkspaceLabels(translate: label),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        controller.setFormulas([
          FormulaEntry(rawExpression: first),
          FormulaEntry(rawExpression: second),
        ]);
        await controller.plot();
        await tester.pumpAndSettle();
        expect(controller.formulas.map((entry) => entry.rawExpression), [
          first,
          second,
        ]);

        final tools = find.byTooltip(label('绘图工具'));
        expect(tools.hitTestable(), findsOneWidget);
        await tester.tap(tools);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label('定积分与面积')));
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        expect(tester.takeException(), isNull);

        Finder field<T>(String source) => find.ancestor(
          of: find.descendant(of: dialog, matching: find.text(label(source))),
          matching: find.byType(DropdownButtonFormField<T>),
        );
        Finder button<T>(String source) => find.descendant(
          of: field<T>(source),
          matching: find.byType(DropdownButton<T>),
        );
        Future<void> selected<T>(String source, T value, String text) async {
          // The dialog content scrolls at large text scales. Reveal the real
          // field before requiring its selected label and arrow to be usable.
          expect(field<T>(source), findsOneWidget);
          await tester.ensureVisible(field<T>(source));
          await tester.pumpAndSettle();
          final dropdown = tester.widget<DropdownButton<T>>(button<T>(source));
          expect(dropdown.value, value);
          expect(dropdown.isExpanded, isTrue);
          expect(dropdown.itemHeight, isNull);
          final visible = find
              .descendant(
                of: button<T>(source),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Text &&
                      w.data == text &&
                      w.maxLines == 1 &&
                      w.overflow == TextOverflow.ellipsis,
                ),
              )
              .hitTestable();
          expect(visible, findsOneWidget);
          expect(button<T>(source).hitTestable(), findsOneWidget);
        }

        Future<void> choose<T>(
          String source,
          String text, {
          required bool multiline,
        }) async {
          await tester.ensureVisible(field<T>(source));
          await tester.pumpAndSettle();
          expect(button<T>(source).hitTestable(), findsOneWidget);
          await tester.tap(button<T>(source));
          await tester.pumpAndSettle();
          final choice = find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.data == text &&
                w.maxLines == null &&
                w.overflow != TextOverflow.ellipsis,
          );
          // The popup is its own scrollable list. With variable-height
          // options, an item can initially be unmounted or clipped.
          final popup = find.byType(ListView).hitTestable();
          expect(popup, findsOneWidget);
          final scrollable = find.descendant(
            of: popup,
            matching: find.byType(Scrollable),
          );
          expect(scrollable, findsOneWidget);
          if (choice.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              choice,
              160,
              scrollable: scrollable,
              maxScrolls: 20,
            );
          }
          expect(choice, findsOneWidget);
          expect(find.descendant(of: popup, matching: choice), findsOneWidget);
          final position = tester.state<ScrollableState>(scrollable).position;
          final initialOffset = position.pixels;
          final initialBounds = tester.getRect(choice);
          final viewport = tester.getRect(popup);
          expect(initialBounds.height, lessThanOrEqualTo(viewport.height));
          final clipped =
              initialBounds.top < viewport.top ||
              initialBounds.bottom > viewport.bottom;
          await tester.ensureVisible(choice);
          await tester.pumpAndSettle();
          if (clipped) expect(position.pixels, isNot(initialOffset));
          expect(choice.hitTestable(), findsOneWidget);
          final bounds = tester.getRect(choice);
          final visible = tester.getRect(popup);
          expect(bounds.left, greaterThanOrEqualTo(visible.left));
          expect(bounds.right, lessThanOrEqualTo(visible.right));
          expect(bounds.top, greaterThanOrEqualTo(visible.top));
          expect(bounds.bottom, lessThanOrEqualTo(visible.bottom));
          if (multiline) {
            expect(bounds.height, greaterThan(kMinInteractiveDimension));
          }
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(360));
          expect(bounds.top, greaterThanOrEqualTo(0));
          expect(bounds.bottom, lessThanOrEqualTo(800));
          await tester.tap(choice.hitTestable());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await selected<int>('函数', 0, first);
        await selected<DefiniteIntegralKind>(
          '计算类型',
          DefiniteIntegralKind.signedIntegral,
          label('定积分（带符号）'),
        );
        await choose<int>('函数', second, multiline: true);
        await selected<int>('函数', 1, second);
        await tester.tap(find.text(label('计算')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            english ? 'Result: 18.00000000' : '结果：18.00000000',
          ),
          findsOneWidget,
        );

        await choose<DefiniteIntegralKind>(
          '计算类型',
          label('两曲线之间的面积'),
          multiline: english,
        );
        await selected<DefiniteIntegralKind>(
          '计算类型',
          DefiniteIntegralKind.areaBetweenCurves,
          label('两曲线之间的面积'),
        );
        await tester.ensureVisible(field<int>('第二个函数'));
        await tester.pumpAndSettle();
        await selected<int>('第二个函数', 1, second);
        await choose<int>('第二个函数', first, multiline: true);
        await selected<int>('第二个函数', 0, first);
        await tester.ensureVisible(field<int>('函数'));
        await tester.pumpAndSettle();
        await selected<int>('函数', 1, second);
        await tester.tap(find.text(label('计算')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            english ? 'Result: 9.000000000' : '结果：9.000000000',
          ),
          findsOneWidget,
        );
        await choose<DefiniteIntegralKind>(
          '计算类型',
          label('定积分（带符号）'),
          multiline: false,
        );
        expect(field<int>('第二个函数'), findsNothing);
        await choose<DefiniteIntegralKind>(
          '计算类型',
          label('两曲线之间的面积'),
          multiline: english,
        );
        await tester.ensureVisible(field<int>('第二个函数'));
        await tester.pumpAndSettle();
        await selected<int>('第二个函数', 0, first);
        await tester.tap(find.text(label('取消')).last);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('integral keyboard actions advance, validate and calculate', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(
        initialExpression: 'x',
        controller: controller,
        options: const MathWorkspaceOptions(
          show3D: false,
          showFormulaEditor: false,
          showKeyboard: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await controller.plot();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绘图工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('定积分与面积'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final fields = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, '0');
    expect(
      tester.testTextInput.setClientArgs!['inputAction'],
      'TextInputAction.next',
    );
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    final upper = find.descendant(
      of: fields.last,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(upper).focusNode.hasFocus, isTrue);
    tester.testTextInput.enterText('-1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('请输入有限数值，且下限必须小于上限。'), findsOneWidget);
    await tester.enterText(fields.last, '2');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('结果：2.000000000'), findsOneWidget);
  });

  testWidgets('short integral choices stay compact in a wide dialog', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(
        initialExpression: 'x',
        controller: controller,
        options: const MathWorkspaceOptions(
          show3D: false,
          showFormulaEditor: false,
          showKeyboard: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await controller.plot();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绘图工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('定积分与面积'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final picker = find.descendant(
      of: dialog,
      matching: find.byType(DropdownButton<int>),
    );
    final label = find
        .descendant(
          of: picker,
          matching: find.byWidgetPredicate(
            (w) => w is Text && w.data == 'x' && w.maxLines == 1,
          ),
        )
        .hitTestable();
    expect(label, findsOneWidget);
    expect(tester.getSize(label).height, lessThan(kMinInteractiveDimension));
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final option = find
        .byWidgetPredicate(
          (w) => w is Text && w.data == 'x' && w.maxLines == null,
        )
        .hitTestable();
    expect(option, findsOneWidget);
    expect(
      tester.getSize(option).height,
      lessThanOrEqualTo(kMinInteractiveDimension),
    );
    await tester.tap(option);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('local analysis follows the visible viewport', (tester) async {
    final callbacks = <MathDrawingSnapshot>[];
    final controller = MathDrawingController()
      ..onViewportChanged = callbacks.add;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      _buildTestApp(
        initialExpression: 'x^2',
        controller: controller,
        options: const MathWorkspaceOptions(
          show3D: false,
          showFormulaEditor: false,
          showKeyboard: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await controller.plot();
    await tester.pumpAndSettle();

    Future<void> toggle() async {
      await tester.tap(find.byTooltip('绘图工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('局部分析'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
    }

    await toggle();
    final minimum = find.textContaining('局部极小值');
    final canvas = find.byType(MathCanvas);
    final canvasState = tester.state<MathCanvasState>(canvas);
    expect(minimum, findsOneWidget);
    expect(controller.formulas.single.rawExpression, 'x^2');

    Future<void> viewport(Viewport value, {required bool visible}) async {
      callbacks.clear();
      controller.setViewport2D(value);
      await tester.pumpAndSettle();
      expect(callbacks, hasLength(1));
      expect(callbacks.single.viewport2D.xMin, value.xMin);
      expect(callbacks.single.viewport2D.xMax, value.xMax);
      expect(controller.viewport2D.xMin, value.xMin);
      expect(controller.viewport2D.xMax, value.xMax);
      expect(minimum, visible ? findsOneWidget : findsNothing);
      expect(tester.state<MathCanvasState>(canvas), same(canvasState));
      expect(controller.formulas.single.rawExpression, 'x^2');
      expect(tester.takeException(), isNull);
    }

    await viewport(
      const Viewport(xMin: 1, yMin: -2, xMax: 5, yMax: 2),
      visible: false,
    );
    expect(canvasState.visibleBounds.$1, greaterThan(0));
    await viewport(Viewport.defaultViewport(), visible: true);

    await viewport(
      const Viewport(xMin: -10, yMin: 95, xMax: 10, yMax: 105),
      visible: false,
    );
    expect(canvasState.visibleBounds.$1, lessThan(0));
    expect(canvasState.visibleBounds.$3, greaterThan(0));
    expect(canvasState.visibleBounds.$2, greaterThan(0));
    await viewport(Viewport.defaultViewport(), visible: true);

    // The lower region of the canvas is outside the top-left analysis panel.
    final rect = tester.getRect(canvas);
    final start = Offset(
      rect.left + rect.width * 0.75,
      rect.top + rect.height * 0.75,
    );
    final beforePan = canvasState.visibleBounds;
    await tester.dragFrom(start, Offset(-rect.width * 0.62, 0));
    await tester.pumpAndSettle();
    expect(canvasState.visibleBounds.$1, greaterThan(beforePan.$1));
    expect(canvasState.visibleBounds.$1, greaterThan(0));
    expect(minimum, findsNothing);
    await viewport(Viewport.defaultViewport(), visible: true);

    // Zoom around the center moves a near-edge minimum outside the view.
    await viewport(
      const Viewport(xMin: -0.25, yMin: -2, xMax: 5.75, yMax: 2),
      visible: true,
    );
    expect(find.byTooltip('放大').hitTestable(), findsOneWidget);
    final beforeZoom = canvasState.visibleBounds;
    await tester.tap(find.byTooltip('放大'));
    await tester.pumpAndSettle();
    expect(canvasState.visibleBounds.$1, greaterThan(beforeZoom.$1));
    expect(canvasState.visibleBounds.$1, greaterThan(0));
    expect(minimum, findsNothing);
    await viewport(Viewport.defaultViewport(), visible: true);

    await toggle();
    expect(minimum, findsNothing);
    controller.setViewport2D(
      const Viewport(xMin: 1, yMin: -2, xMax: 5, yMax: 2),
    );
    await tester.pumpAndSettle();
    await toggle();
    expect(minimum, findsNothing);
    controller.setViewport2D(Viewport.defaultViewport());
    await tester.pumpAndSettle();
    expect(minimum, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact embedded canvas keeps the built-in view selector', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 100,
            child: MathDrawingPage(
              controller: controller,
              initialShowWebView: false,
              options: const MathWorkspaceOptions(
                showScaffold: false,
                show3DTools: false,
                showFormulaEditor: false,
                showParameterControls: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(controller.activeView, ViewMode.mode3D);
  });
  testWidgets('Escape returns an active 3D tool to Move', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    late MathWorkspaceRegionActions actions;
    await tester.pumpWidget(
      _buildTestApp(
        initialMathematicalMode: true,
        options: MathWorkspaceOptions(
          show2D: false,
          initialView: ViewMode.mode3D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
          threeDToolsBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    // Escape should work on the focused 3D region without requiring a prior
    // canvas click.
    actions.select3DTool(ConstructionTool.segment);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(canvas.activeTool, ConstructionTool.move);

    actions.select3DTool(ConstructionTool.segment);
    await tester.pumpAndSettle();
    expect(find.byType(Math3DToolbar), findsOneWidget);
    expect(find.text('直线与多边形 / 线段'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(canvas.activeTool, ConstructionTool.move);
    expect(tester.takeException(), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Escape returns to Move from a keyboard-focused view tab', (
    tester,
  ) async {
    late MathWorkspaceRegionActions actions;
    await tester.pumpWidget(
      _buildTestApp(
        options: MathWorkspaceOptions(
          initialView: ViewMode.mode3D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
          threeDToolsBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('工具').first);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    actions.select3DTool(ConstructionTool.segment);
    await tester.pumpAndSettle();

    final tab = find.text('3D');
    final selectorFocus = Focus.of(tester.element(tab));
    selectorFocus.requestFocus();
    await tester.pump();
    expect(selectorFocus.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(canvas.activeTool, ConstructionTool.move);
    expect(tester.takeException(), isNull);
  });

  testWidgets('host label command refreshes the built-in picker state', (
    tester,
  ) async {
    late MathWorkspaceRegionActions actions;
    await tester.pumpWidget(
      _buildTestApp(
        options: MathWorkspaceOptions(
          show2D: false,
          initialView: ViewMode.mode3D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
          threeDToolsBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    expect(canvas.showLabels, isTrue);
    await tester.pumpAndSettle();
    actions.select3DTool(ConstructionTool.showHideLabels);
    await tester.pumpAndSettle();
    expect(canvas.showLabels, isFalse);
    await tester.ensureVisible(find.text('显示标签'));
    await tester.pumpAndSettle();
    expect(find.text('显示标签'), findsOneWidget);
    await tester.tap(find.text('显示标签'));
    await tester.pumpAndSettle();
    expect(canvas.showLabels, isTrue);
    expect(find.text('命令：标签已隐藏'), findsNothing);
  });

  testWidgets(
    'host-built controls remain bounded on a short large-text 3D workspace',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 180);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      late MathWorkspaceRegionActions actions;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(3)),
          child: _buildTestApp(
            options: MathWorkspaceOptions(
              show2D: false,
              initialView: ViewMode.mode3D,
              showScaffold: false,
              showFormulaEditor: false,
              showParameterControls: false,
              threeDToolsBuilder: (_, content, regionActions) {
                actions = regionActions;
                return content;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      actions.select3DTool(ConstructionTool.regularPolygon);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(Math3DToolbar)).height,
        lessThanOrEqualTo(81),
      );
      final canvasRect = tester.getRect(find.byType(MathCanvas3D));
      expect(canvasRect.height, greaterThan(0));
      expect(canvasRect.bottom, lessThanOrEqualTo(180));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('side-by-side toolbar fits a wide embedded workspace', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      _buildTestApp(
        options: const MathWorkspaceOptions(
          show2D: false,
          initialView: ViewMode.mode3D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
          presentation: MathWorkspacePresentation(sideBySide3DTools: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(Math3DToolbar)).width, lessThan(300));
    expect(tester.getRect(find.byType(Math3DToolbar)).width, greaterThan(120));
    expect(find.byType(Math3DToolbar), findsOneWidget);
    expect(tester.getRect(find.byType(MathCanvas3D)).width, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow embedded workspaces keep panel controls tappable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      _buildTestApp(
        options: const MathWorkspaceOptions(
          show2D: false,
          initialView: ViewMode.mode3D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
          presentation: MathWorkspacePresentation(sideBySide3DTools: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(Math3DToolbar)).width, greaterThan(280));
    expect(find.text('工具').hitTestable(), findsOneWidget);
    expect(tester.getRect(find.byType(MathCanvas3D)).width, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('restored object visibility action has a safe Move fallback', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(
        controller: controller,
        options: const MathWorkspaceOptions(
          show2D: false,
          initialView: ViewMode.mode3D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));

    controller.setActiveTool(ConstructionTool.segment);
    controller.setActiveTool(ConstructionTool.showHideObject);
    controller.restore(
      MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.showHideObject,
        viewport2D: const Viewport(xMin: -10, yMin: -10, xMax: 10, yMax: 10),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: [Object3D.point(Point3D.origin)],
      ),
    );
    await tester.pumpAndSettle();
    expect(canvas.activeTool, ConstructionTool.showHideObject);

    await tester.tapAt(tester.getRect(find.byType(MathCanvas3D)).center);
    await tester.pumpAndSettle();
    expect(canvas.objects.single.visible, isFalse);
    expect(canvas.activeTool, ConstructionTool.move);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'object visibility returns to the previous tool only after a hit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(
          controller: controller,
          options: const MathWorkspaceOptions(
            show2D: false,
            initialView: ViewMode.mode3D,
            showScaffold: false,
            showFormulaEditor: false,
            showParameterControls: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      controller.setScene3D([Object3D.point(Point3D.origin)]);
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.text(ToolInfo.all[ConstructionTool.point]!.name).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(ToolInfo.all[ConstructionTool.point]!.name).last,
      );
      await tester.pumpAndSettle();
      expect(canvas.activeTool, ConstructionTool.point);
      await tester.pumpAndSettle();
      await tester.tap(find.text('工具').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.text(ToolInfo.all[ConstructionTool.showHideObject]!.name),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(ToolInfo.all[ConstructionTool.showHideObject]!.name),
      );
      await tester.pumpAndSettle();
      expect(canvas.activeTool, ConstructionTool.showHideObject);

      final canvasRect = tester.getRect(find.byType(MathCanvas3D));
      await tester.tapAt(canvasRect.topLeft + const Offset(12, 12));
      await tester.pumpAndSettle();
      expect(canvas.activeTool, ConstructionTool.showHideObject);
      expect(canvas.objects.single.visible, isTrue);

      await tester.tapAt(canvasRect.center);
      await tester.pumpAndSettle();
      expect(canvas.objects.single.visible, isFalse);
      expect(canvas.activeTool, ConstructionTool.point);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('3D picker selection survives rotation across page layouts', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      _buildTestApp(
        options: const MathWorkspaceOptions(
          show2D: false,
          initialView: ViewMode.mode3D,
          showScaffold: false,
          showFormulaEditor: false,
          showParameterControls: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(800, 360);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 600);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.text(ToolInfo.all[ConstructionTool.deleteObject]!.name),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(ToolInfo.all[ConstructionTool.deleteObject]!.name),
    );
    await tester.pumpAndSettle();

    expect(
      tester.state<MathCanvas3DState>(find.byType(MathCanvas3D)).activeTool,
      ConstructionTool.deleteObject,
    );
    await tester.tap(find.text('工具').first);
    await tester.pumpAndSettle();
    expect(find.byType(Math3DToolbar), findsOneWidget);
    expect(
      find.text(ToolInfo.all[ConstructionTool.deleteObject]!.name),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('returning to a formula blurs the newest retained editor', (
    tester,
  ) async {
    final platform = await _delayedEditors(tester, rows: 3);
    final first = platform.activeEditors.first.controller;
    final newest = platform.activeEditors.last.controller;
    final blurred = <String>[];
    first.beforeBlurSnapshot = (_) => blurred.add('first');
    newest.beforeBlurSnapshot = (_) => blurred.add('newest');
    newest.emit({'type': 'focus', 'revision': 0});
    await tester.pump();
    first.emit({'type': 'tap', 'revision': 0});
    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    expect(blurred, ['newest']);
    // A rapid switch back can arrive before the queued blur runs.
    newest.emit({'type': 'tap', 'revision': 0});
    first.emit({'type': 'tap', 'revision': 0});
    await tester.pumpAndSettle();
    expect(blurred, ['newest', 'newest']);
    expect(find.byType(MathKeyboard), findsOneWidget);
    tester
        .state<MathDrawingPageState>(find.byType(MathDrawingPage))
        .dismissKeyboard();
    await tester.pumpAndSettle();
    expect(blurred, ['newest', 'newest', 'first']);
    expect(find.byType(MathKeyboard), findsNothing);
  });

  testWidgets('a tap supersedes an added row before layout', (tester) async {
    final platform = await _delayedEditors(tester, rows: 1);
    tester
        .state<MathDrawingPageState>(find.byType(MathDrawingPage))
        .addAndFocusFormula();
    platform.activeEditors.first.controller.emit({
      'type': 'tap',
      'revision': 0,
    });
    await tester.pump();
    await tester.pump();
    final row = platform.editors.last;
    final bridge = row.controllerFromPlatform<InAppWebViewController>(
      row.controller,
    );
    row.params.onWebViewCreated!(bridge);
    _completeEditorLoad(row, bridge);
    await tester.pumpAndSettle();
    expect(row.controller.activationCount, 0);
    expect(find.byType(MathKeyboard), findsOneWidget);
  });

  testWidgets('leaving before layout cancels pending formula activation', (
    tester,
  ) async {
    await _delayedEditors(tester, rows: 1);
    final page = tester.state<MathDrawingPageState>(
      find.byType(MathDrawingPage),
    );
    page.addAndFocusFormula();
    page.dismissKeyboard();
    await tester.pump();
    await tester.pump();
    expect(find.byType(MathKeyboard), findsNothing);
  });
  for (final dismiss in [false, true]) {
    testWidgets(
      'added formula gets delayed native focus unless dismissed=$dismiss',
      (tester) async {
        final platform = await _delayedEditors(tester, rows: 1);
        final page = tester.state<MathDrawingPageState>(
          find.byType(MathDrawingPage),
        );
        page.addAndFocusFormula();
        await tester.pump();
        await tester.pump();
        final row = platform.editors.last;
        if (dismiss) page.dismissKeyboard();
        final bridge = row.controllerFromPlatform<InAppWebViewController>(
          row.controller,
        );
        row.params.onWebViewCreated!(bridge);
        _completeEditorLoad(row, bridge);
        await tester.pumpAndSettle();
        expect(row.controller.activationCount, dismiss ? 0 : 1);
      },
    );
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  editorInteractionTests();

  group('MathDrawingPage - toolbar controls', () {
    testWidgets('add action moves to app bar and keeps graph fit control', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      final addButton = find.byTooltip('添加公式');
      expect(addButton, findsOneWidget);
      expect(
        find.ancestor(of: addButton, matching: find.byType(AppBar)),
        findsOneWidget,
      );
      expect(find.byTooltip('重置视图'), findsNothing);
      expect(find.byTooltip('缩放至适合'), findsOneWidget);

      await tester.tap(addButton);
      await tester.pump();
      expect(find.byType(TextField), findsNWidgets(2));
    });

    testWidgets('canvas settings menu identifies its area action', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'x^2');
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();

      final menu = find.byTooltip('绘图工具');
      expect(menu, findsOneWidget);
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('定积分与面积'), findsOneWidget);
      await tester.tap(find.text('定积分与面积'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    for (final english in [false, true]) {
      testWidgets(
        'changing either integral function clears stale validation in ${english ? 'English' : 'Chinese'}',
        (tester) async {
          const translated = {
            '绘图工具': 'Drawing tools',
            '定积分与面积': 'Definite integral and area',
            '计算类型': 'Calculation type',
            '定积分（带符号）': 'Signed definite integral',
            '两曲线之间的面积': 'Area between curves',
            '函数': 'Function',
            '第二个函数': 'Second function',
            '下限': 'Lower bound',
            '上限': 'Upper bound',
            '计算': 'Calculate',
            '取消': 'Cancel',
            '积分区间超出函数 {formula} 的定义域。':
                'Integral interval is outside the domain of {formula}.',
            '请输入有限数值，且下限必须小于上限。': 'Enter finite bounds with the lower bound below the upper bound.',
            '结果：{value}\n估计绝对误差：{error}':
                'Result: {value}\nEstimated absolute error: {error}',
          };
          String label(String source) =>
              english ? translated[source] ?? source : source;
          final controller = MathDrawingController();
          await tester.pumpWidget(
            _buildTestApp(
              controller: controller,
              options: MathWorkspaceOptions(
                show3D: false,
                showFormulaEditor: false,
                showKeyboard: false,
                presentation: MathWorkspacePresentation(
                  labels: MathWorkspaceLabels(translate: label),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          controller.setFormulas(const [
            FormulaEntry(
              rawExpression: 'x',
              domainMin: 2,
              domainMinExpression: '2',
            ),
            FormulaEntry(rawExpression: 'x^2'),
            FormulaEntry(rawExpression: '2*x^2'),
          ]);
          await controller.plot();
          await tester.pumpAndSettle();
          expect(controller.formulas.map((f) => f.rawExpression), [
            'x',
            'x^2',
            '2*x^2',
          ]);
          expect(controller.formulas.first.domainMinExpression, '2');

          Future<void> tap(Finder target) async {
            expect(target, findsOneWidget);
            await tester.ensureVisible(target);
            await tester.pumpAndSettle();
            expect(target.hitTestable(), findsOneWidget);
            await tester.tap(target);
            await tester.pumpAndSettle();
          }

          await tap(find.byTooltip(label('绘图工具')));
          await tap(find.text(label('定积分与面积')));
          final dialog = find.byType(AlertDialog);
          expect(dialog, findsOneWidget);
          Finder picker<T>(String source) => find.descendant(
            of: find.ancestor(
              of: find.descendant(
                of: dialog,
                matching: find.text(label(source)),
              ),
              matching: find.byType(DropdownButtonFormField<T>),
            ),
            matching: find.byType(DropdownButton<T>),
          );
          Future<void> choose<T>(String source, T value, String text) async {
            await tap(picker<T>(source));
            final popup = find.byType(ListView).hitTestable();
            expect(popup, findsOneWidget);
            final choice = find.descendant(
              of: popup,
              matching: find.byWidgetPredicate(
                (w) => w is Text && w.data == text && w.maxLines == null,
              ),
            );
            await tap(choice);
            expect(
              tester.widget<DropdownButton<T>>(picker<T>(source)).value,
              value,
            );
          }

          await choose<DefiniteIntegralKind>(
            '计算类型',
            DefiniteIntegralKind.areaBetweenCurves,
            label('两曲线之间的面积'),
          );

          final domainError = find.descendant(
            of: dialog,
            matching: find.text(
              label('积分区间超出函数 {formula} 的定义域。').replaceAll('{formula}', 'x'),
            ),
          );
          final boundsError = find.descendant(
            of: dialog,
            matching: find.text(label('请输入有限数值，且下限必须小于上限。')),
          );
          final prefix = english ? 'Result: ' : '结果：';
          final result = find.descendant(
            of: dialog,
            matching: find.byWidgetPredicate(
              (w) => w is Text && (w.data?.startsWith(prefix) ?? false),
            ),
          );
          Future<void> calculate() => tap(
            find.descendant(of: dialog, matching: find.text(label('计算'))),
          );
          Future<void> expectResult(double expected) async {
            expect(result, findsOneWidget);
            await tester.ensureVisible(result);
            await tester.pumpAndSettle();
            expect(result.hitTestable(), findsOneWidget);
            final text = tester.widget<Text>(result).data!;
            final value = double.parse(
              text.split('\n').first.substring(prefix.length),
            );
            expect(value, closeTo(expected, 1e-8));
            expect(domainError, findsNothing);
            expect(boundsError, findsNothing);
          }

          await calculate();
          expect(domainError, findsOneWidget);
          expect(result, findsNothing);
          await choose<int>('函数', 1, 'x^2');
          expect(domainError, findsNothing);
          expect(result, findsNothing);
          await calculate();
          await expectResult(0);

          await choose<int>('第二个函数', 0, 'x');
          expect(result, findsNothing);
          expect(domainError, findsNothing);
          await calculate();
          expect(domainError, findsOneWidget);
          expect(result, findsNothing);
          await choose<int>('第二个函数', 1, 'x^2');
          expect(domainError, findsNothing);
          expect(result, findsNothing);
          await calculate();
          await expectResult(0);

          await choose<int>('第二个函数', 2, '2*x^2');
          expect(result, findsNothing);
          await calculate();
          await expectResult(1 / 3);

          final lower = find.descendant(
            of: dialog,
            matching: find.byWidgetPredicate(
              (w) => w is TextField && w.decoration?.labelText == label('下限'),
            ),
          );
          expect(lower, findsOneWidget);
          await tester.ensureVisible(lower);
          await tester.enterText(lower, '2');
          await tester.pumpAndSettle();
          expect(result, findsNothing);
          await calculate();
          expect(boundsError, findsOneWidget);
          await choose<int>('第二个函数', 1, 'x^2');
          expect(boundsError, findsNothing);
          expect(result, findsNothing);
          await calculate();
          expect(boundsError, findsOneWidget);
          expect(result, findsNothing);
          await tester.ensureVisible(lower);
          await tester.enterText(lower, '0');
          await tester.pumpAndSettle();
          await calculate();
          await expectResult(0);
          final lowerEditor = find.descendant(
            of: lower,
            matching: find.byType(EditableText),
          );
          await tap(lower);
          expect(
            tester.widget<EditableText>(lowerEditor).focusNode.hasFocus,
            isTrue,
          );
          final oldLowerController = tester
              .widget<TextField>(lower)
              .controller!;
          await tap(
            find.descendant(of: dialog, matching: find.text(label('取消'))),
          );
          expect(dialog, findsNothing);
          expect(tester.takeException(), isNull);

          // Reopen through the same toolbar after the focused route has
          // closed. Each dialog owns its own bounds and selection state.
          await tap(find.byTooltip(label('绘图工具')));
          await tap(find.text(label('定积分与面积')));
          expect(dialog, findsOneWidget);
          expect(
            tester.widget<TextField>(lower).controller,
            isNot(same(oldLowerController)),
          );
          expect(tester.widget<TextField>(lower).controller!.text, '0');
          final upper = find.descendant(
            of: dialog,
            matching: find.byWidgetPredicate(
              (w) => w is TextField && w.decoration?.labelText == label('上限'),
            ),
          );
          expect(tester.widget<TextField>(upper).controller!.text, '1');
          expect(
            tester
                .widget<DropdownButton<DefiniteIntegralKind>>(
                  picker<DefiniteIntegralKind>('计算类型'),
                )
                .value,
            DefiniteIntegralKind.signedIntegral,
          );
          expect(result, findsNothing);
          expect(domainError, findsNothing);
          await calculate();
          expect(domainError, findsOneWidget);
          await choose<int>('函数', 1, 'x^2');
          expect(domainError, findsNothing);
          await calculate();
          await expectResult(1 / 3);
          final upperEditor = find.descendant(
            of: upper,
            matching: find.byType(EditableText),
          );
          await tap(upper);
          expect(
            tester.widget<EditableText>(upperEditor).focusNode.hasFocus,
            isTrue,
          );
          await tap(
            find.descendant(of: dialog, matching: find.text(label('取消'))),
          );
          expect(dialog, findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('formula action menu resolves labels in English', (
      tester,
    ) async {
      const translated = {
        '公式操作': 'Formula actions',
        '打开数学键盘': 'Open math keyboard',
        '切换到 LaTeX 输入': 'Switch to LaTeX input',
        '设置定义域': 'Set domain',
      };
      await tester.pumpWidget(
        _buildTestApp(
          options: MathWorkspaceOptions(
            showKeyboard: true,
            presentation: MathWorkspacePresentation(
              labels: MathWorkspaceLabels(
                translate: (source) => translated[source] ?? source,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menu = find.byTooltip('Formula actions');
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Open math keyboard'), findsOneWidget);
      expect(find.text('Set domain'), findsOneWidget);
    });

    testWidgets('point on object shows a missed target until a valid tap', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        _buildTestApp(
          options: const MathWorkspaceOptions(initialView: ViewMode.mode3D),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('工具').first);
      await tester.pumpAndSettle();
      final canvas = find.byType(MathCanvas3D);
      final state = tester.state<MathCanvas3DState>(canvas);
      state.setObjects([Object3D.sphere(center: Point3D.origin, radius: 1)]);
      await tester.pumpAndSettle();
      final toolbar = find.byType(Math3DToolbar);
      final pointsGroup = find.descendant(
        of: toolbar,
        matching: find.text(ToolGroup.points.label),
      );
      await tester.ensureVisible(pointsGroup);
      expect(pointsGroup, findsOneWidget);
      await tester.pumpAndSettle();
      final pointOnObject = find.descendant(
        of: toolbar,
        matching: find.text('对象上的点'),
      );
      await tester.ensureVisible(pointOnObject);
      await tester.tap(pointOnObject);
      await tester.pumpAndSettle();

      await tester.tapAt(tester.getCenter(canvas) + const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(state.objects, hasLength(1));
      await tester.tap(find.text('工具').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('请点击现有对象上的位置'), findsOneWidget);

      await tester.tapAt(tester.getCenter(canvas));
      await tester.pumpAndSettle();
      expect(state.documentPointAttachments, hasLength(1));
      expect(find.textContaining('请点击现有对象上的位置'), findsNothing);
      expect(find.textContaining('点击对象上的位置'), findsOneWidget);
    });

    testWidgets(
      'active construction instruction follows host language changes',
      (tester) async {
        var english = true;
        late StateSetter update;
        String translate(String source) => english && source == '选择底面第一个顶点'
            ? 'Select the first base vertex'
            : source;
        Widget app() => MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return MathDrawingPage(
                initialMathematicalMode: false,
                initialShowWebView: false,
                options: MathWorkspaceOptions(
                  presentation: MathWorkspacePresentation(
                    labels: MathWorkspaceLabels(translate: translate),
                  ),
                ),
              );
            },
          ),
          localizationsDelegates: const [
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
        );

        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        await tester.tap(find.text('3D').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('工具').first);
        await tester.pumpAndSettle();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(ToolGroup.solids.label));
        await tester.ensureVisible(find.text('棱锥').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('棱锥').last);
        await tester.pumpAndSettle();
        expect(
          tester.state<MathCanvas3DState>(find.byType(MathCanvas3D)).activeTool,
          ConstructionTool.pyramid,
        );
        expect(
          find.textContaining('Select the first base vertex'),
          findsOneWidget,
        );

        english = false;
        update(() {});
        await tester.pumpAndSettle();
        expect(find.textContaining('选择底面第一个顶点'), findsOneWidget);
      },
    );

    testWidgets(
      'object-action instruction uses English fallback without validation error',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(
            options: MathWorkspaceOptions(
              presentation: MathWorkspacePresentation(
                labels: MathWorkspaceLabels(
                  translate: (source) => source,
                  fallbackToEnglish: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('3D').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('工具').first);
        await tester.pumpAndSettle();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('其它'));
        await tester.pumpAndSettle();
        expect(find.text('其它'), findsOneWidget);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('复制样式'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('复制样式'));
        await tester.pumpAndSettle();

        final canvasWidget = tester.widget<MathCanvas3D>(
          find.byType(MathCanvas3D),
        );
        expect(
          tester.state<MathCanvas3DState>(find.byType(MathCanvas3D)).activeTool,
          ConstructionTool.copyStyle,
        );
        expect(
          tester
              .state<MathCanvas3DState>(find.byType(MathCanvas3D))
              .constructionState,
          isNull,
        );
        canvasWidget.onToolInstruction?.call('再点击目标对象');
        await tester.pumpAndSettle();

        expect(find.byType(Math3DToolbar), findsNothing);
        expect(find.textContaining('Tap the target object'), findsOneWidget);
        expect(find.textContaining('再点击目标对象'), findsNothing);
      },
    );
  });

  group('MathDrawingPage - adjustable parameters', () {
    MathCanvasState canvas(WidgetTester tester) =>
        tester.state<MathCanvasState>(find.byType(MathCanvas));
    MathParameterControls controls(WidgetTester tester) => tester
        .widget<MathParameterControls>(find.byType(MathParameterControls));

    testWidgets('local scene undo refreshes slider driven curves', (
      tester,
    ) async {
      final expression = MathExpression.fromInput('A*x');
      final document = MathDrawingDocument(
        name: 'Slider drawing',
        drawing: MathDrawingSnapshot(
          formulas: [FormulaEntry(rawExpression: 'A*x', parsed: expression)],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
          sceneRecords: [
            MathSceneRecord(
              id: 'slider-a',
              kind: 'slider',
              label: 'A',
              parameters: const {
                'value': 1.0,
                'min': -5.0,
                'max': 5.0,
                'step': 0.1,
              },
              payload: const {'mode': '2D', 'geometry': 'slider'},
            ),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathDrawingPage(
              initialDocument: document,
              initialShowWebView: false,
              options: const MathWorkspaceOptions(showScaffold: false),
            ),
          ),
          localizationsDelegates: const [
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('对象操作：A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名对象'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'renamed-A');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
      final before = canvas.curvePoints;
      final controls = tester.widget<MathParameterControls>(
        find.byType(MathParameterControls),
      );
      controls.onChanged('A', controls.parameters['A']!.withValue(3));
      await tester.pumpAndSettle();
      final changed = canvas.curvePoints;
      expect(changed.first['y'], closeTo(before.first['y']! * 3, 1e-6));
      await tester.tap(find.byTooltip('撤销场景操作'));
      await tester.pumpAndSettle();
      final restored = canvas.curvePoints;
      expect(restored.first['y'], closeTo(before.first['y']!, 1e-6));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'shared sliders update committed curves without submitting drafts',
      (tester) async {
        await tester.pumpWidget(_buildTestApp(initialExpression: 'A*x'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('添加公式'));
        await tester.pump();
        await tester.enterText(find.byType(TextField).at(1), '2*A*x');
        await _plotWithKeyboard(tester, 1);
        await tester.pumpAndSettle();
        expect(controls(tester).parameters.keys, ['A']);
        final original = canvas(tester).curvePoints;
        expect(original, isNotEmpty);

        await tester.enterText(find.byType(TextField).first, 'A*x+100');
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(3));
        await tester.pump();
        final updated = canvas(tester).curvePoints;
        expect(updated.length, original.length);
        for (var i = 0; i < updated.length; i += 37) {
          expect(updated[i]['y'], closeTo(original[i]['y']! * 3, 1e-9));
        }
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'A*x+100',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'undoing slider deletion refreshes a changed formula parameter',
      (tester) async {
        final document = MathDrawingDocument(
          name: 'Deleted slider drawing',
          drawing: MathDrawingSnapshot(
            formulas: [
              FormulaEntry(
                rawExpression: 'A*x',
                parsed: MathExpression.fromInput('A*x'),
              ),
            ],
            parameters: const {},
            activeView: ViewMode.mode2D,
            activeTool: ConstructionTool.move,
            viewport2D: Viewport.defaultViewport(),
            camera3D: const Camera3D(),
            projection3D: ProjectionType.parallel,
            scene3D: const [],
            sceneRecords: [
              MathSceneRecord(
                id: 'slider-a',
                kind: 'slider',
                label: 'A',
                parameters: const {
                  'value': 1.0,
                  'min': -5.0,
                  'max': 5.0,
                  'step': 0.1,
                },
                payload: const {'mode': '2D', 'geometry': 'slider'},
              ),
            ],
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MathDrawingPage(
                initialDocument: document,
                initialShowWebView: false,
                options: const MathWorkspaceOptions(showScaffold: false),
              ),
            ),
            localizationsDelegates: const [
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
          ),
        );
        await tester.pumpAndSettle();
        final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
        final before = canvas.curvePoints;
        await tester.tap(find.byTooltip('对象操作：A'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除对象').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除对象').last);
        await tester.pumpAndSettle();
        final controls = tester.widget<MathParameterControls>(
          find.byType(MathParameterControls),
        );
        controls.onChanged('A', controls.parameters['A']!.withValue(3));
        await tester.pumpAndSettle();
        expect(
          canvas.curvePoints.first['y'],
          closeTo(before.first['y']! * 3, 1e-6),
        );
        await tester.tap(find.byTooltip('撤销场景操作'));
        await tester.pumpAndSettle();
        expect(
          canvas.curvePoints.first['y'],
          closeTo(before.first['y']!, 1e-6),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('implicit slider drag previews then settles the contour', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'x^2+y^2=a^2+1'),
      );
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();

      final graph = canvas(tester);
      final initialCount = graph.curveSamplingCountForTesting;
      final slider = find.byType(Slider).first;
      await tester.ensureVisible(slider);
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(32, 0));
      await tester.pump();
      final previewCount = graph.curveSamplingCountForTesting;
      expect(previewCount, greaterThan(initialCount));

      await gesture.up();
      await tester.pump();
      expect(graph.curveSamplingCountForTesting, previewCount + 1);

      final secondGesture = await tester.startGesture(tester.getCenter(slider));
      await secondGesture.moveBy(const Offset(-28, 0));
      await tester.pump();
      final cancelPreviewCount = graph.curveSamplingCountForTesting;
      await secondGesture.cancel();
      await tester.pump();
      expect(graph.curveSamplingCountForTesting, cancelPreviewCount + 1);
    });

    testWidgets(
      'replacing formulas during a slider drag does not settle stale state',
      (tester) async {
        final controller = MathDrawingController();
        await tester.pumpWidget(
          _buildTestApp(
            initialExpression: '(x-k)^2+y^2=4',
            controller: controller,
          ),
        );
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();

        final slider = find.byType(Slider).first;
        await tester.ensureVisible(slider);
        final rect = tester.getRect(slider);
        final gesture = await tester.startGesture(rect.center);
        await gesture.moveBy(Offset(rect.width * 0.088, 0));
        await tester.pump(const Duration(milliseconds: 20));

        controller.setFormulas(const [
          FormulaEntry(rawExpression: 'x^2+y^2=1'),
        ]);
        await controller.plot();
        await tester.pumpAndSettle();
        await gesture.cancel();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(Slider), findsNothing);
      },
    );

    testWidgets('implicit omitted products plot and follow the u slider', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(
          initialExpression: 'xycos(u)+ysin(u)=0',
          controller: controller,
        ),
      );
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();

      expect(controller.formulas.single.rawExpression, 'xycos(u)+ysin(u)=0');
      expect(controls(tester).parameters.keys, ['u']);
      final original = canvas(tester).curvePoints;
      expect(original, isNotEmpty);

      controls(tester).onChanged(
        'u',
        controls(tester).parameters['u']!.withValue(1.5707963267948966),
      );
      await tester.pump();
      final updated = canvas(tester).curvePoints;
      expect(updated, isNotEmpty);
      expect(updated, isNot(equals(original)));
      expect(controls(tester).parameters.keys, ['u']);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '3D plots use and follow shared parameters without plotting drafts',
      (tester) async {
        final controller = MathDrawingController();
        await tester.pumpWidget(
          _buildTestApp(initialExpression: 'A*x', controller: controller),
        );
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(2));
        await tester.pump();
        await tester.tap(find.text('3D'));
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        final canvas3d = tester.state<MathCanvas3DState>(
          find.byType(MathCanvas3D),
        );
        Object3D plot() =>
            canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
        final id = plot().documentId;
        expect(
          plot().vertices.first.z,
          closeTo(2 * plot().vertices.first.x, 1e-8),
        );
        await tester.enterText(find.byType(TextField), 'A*x+100');
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(3));
        await tester.pump();
        expect(plot().documentId, id);
        expect(plot().label, 'A*x');
        expect(
          plot().vertices.first.z,
          closeTo(3 * plot().vertices.first.x, 1e-8),
        );
        final reopened = MathDrawingDocument.decode(
          MathDrawingDocument(
            name: 'plot',
            drawing: controller.snapshot!,
          ).encode(),
        );
        expect(
          reopened.drawing.scene3D
              .singleWhere((o) => o.documentId == id)
              .vertices
              .first
              .z,
          closeTo(plot().vertices.first.z, 1e-8),
        );
      },
    );

    testWidgets('3D-only parametric curves follow their parameter', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '(1/(A-1), t, 0)');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      Object3D plot() =>
          canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      expect(controls(tester).parameters.keys, contains('A'));
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(2));
      await tester.pump();
      expect(plot().vertices.last.x, closeTo(1, 1e-8));
      await tester.enterText(find.byType(TextField), '(1/A, t, 0)');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      final id = plot().documentId;
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(0));
      await tester.pump();
      expect(plot().documentId, id);
      expect(plot().vertices, isEmpty);
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(1));
      await tester.pump();
      expect(plot().vertices, isNotEmpty);
      expect(plot().vertices.first.x, closeTo(1, 1e-8));
    });

    testWidgets('parameter refresh preserves attached round constructions', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'A*x', controller: controller),
      );
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      final plot = canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      const center = Point3D(1, 0, 1);
      const rim = Point3D(2, 0, 1);
      canvas3d.setObjects([
        ...canvas3d.objects,
        Object3D.point(center).copyWith(documentId: 'center'),
        Object3D.point(rim).copyWith(documentId: 'rim'),
        Object3D.curve(points: const [center, rim])
            .copyWith(documentId: 'circle'),
      ]);
      canvas3d.restoreDocumentRelationships(
        pointAttachments: [
          PointAttachment(pointId: 'center', targetId: plot.documentId),
        ],
        constructionDependencies: [
          ConstructionDependency(
            objectId: 'circle',
            tool: ConstructionTool.circle,
            inputPoints: [center, rim],
            sourcePointIds: ['center', 'rim'],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 3,
          ),
        ],
      );
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(2));
      await tester.pumpAndSettle();
      final movedCenter = canvas3d.objects
          .singleWhere((o) => o.documentId == 'center')
          .point;
      expect(movedCenter, isNot(center));
      final circle = canvas3d.objects.singleWhere(
        (o) => o.documentId == 'circle',
      );
      expect(circle.vertices.length, greaterThan(2));
      expect(
        circle.vertices.every(
          (p) => p.x.isFinite && p.y.isFinite && p.z.isFinite,
        ),
        isTrue,
      );
      expect(
        canvas3d.documentPointAttachments.single.targetId,
        plot.documentId,
      );
      expect(canvas3d.documentConstructionDependencies.single.sourcePointIds, [
        'center',
        'rim',
      ]);
      final restored = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'round',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      expect(restored.pointAttachments3D.single.targetId, plot.documentId);
      expect(restored.constructionDependencies3D.single.sourcePointIds, [
        'center',
        'rim',
      ]);
      expect(
        restored.scene3D
            .singleWhere((o) => o.documentId == 'circle')
            .vertices
            .length,
        circle.vertices.length,
      );
    });

    testWidgets(
      'partial parameter replacement retains controls required by 3D plots',
      (tester) async {
        final controller = MathDrawingController();
        await tester.pumpWidget(_buildTestApp(controller: controller));
        await tester.pumpAndSettle();
        await tester.tap(find.text('3D'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'A*x+B');
        await tester.pump();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        controller.setParameters({'A': MathParameter(value: 2)});
        await tester.pumpAndSettle();
        expect(controls(tester).parameters.keys, containsAll(['A', 'B']));
        controls(tester)
            .onChanged('B', controls(tester).parameters['B']!.withValue(3));
        await tester.pump();
        final canvas3d = tester.state<MathCanvas3DState>(
          find.byType(MathCanvas3D),
        );
        final p = canvas3d.objects
            .singleWhere((o) => o.formulaRowId != null)
            .vertices
            .first;
        expect(p.z, closeTo(2 * p.x + 3, 1e-8));
      },
    );

    testWidgets('uppercase and lowercase parameters drive 3D surfaces', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'X*x+a');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      Object3D plot() =>
          canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      expect(controls(tester).parameters.keys, containsAll(['X', 'a']));
      controls(tester)
          .onChanged('X', controls(tester).parameters['X']!.withValue(2));
      await tester.pump();
      controls(tester)
          .onChanged('a', controls(tester).parameters['a']!.withValue(3));
      await tester.pump();
      final p = plot().vertices.first;
      expect(p.z, closeTo(2 * p.x + 3, 1e-8));
      final restored = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'case',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      expect(restored.parameters['X']!.value, 2);
      expect(restored.parameters['a']!.value, 3);
      expect(
        restored.scene3D
            .singleWhere((o) => o.formulaRowId != null)
            .vertices
            .first
            .z,
        closeTo(p.z, 1e-8),
      );
    });

    testWidgets('uppercase and lowercase parameters drive 3D curves', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '(T*t, a*t, 0)');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      Object3D plot() =>
          canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      expect(controls(tester).parameters.keys, containsAll(['T', 'a']));
      controls(tester)
          .onChanged('T', controls(tester).parameters['T']!.withValue(2));
      await tester.pump();
      controls(tester)
          .onChanged('a', controls(tester).parameters['a']!.withValue(4));
      await tester.pump();
      final p = plot().vertices.last;
      expect(p.y, closeTo(2 * p.x, 1e-8));
      expect(p.x, closeTo(4 * 3.141592653589793, 1e-8));
    });

    testWidgets(
      'plotting in 3D does not expose the y coordinate as a parameter',
      (tester) async {
        await tester.pumpWidget(_buildTestApp(initialExpression: 'x+y'));
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        await tester.tap(find.text('3D'));
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        expect(find.byType(MathParameterControls), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'parameter settings survive replot and visibility reconciliation',
      (tester) async {
        await tester.pumpWidget(_buildTestApp(initialExpression: 'A*x'));
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        controls(tester).onChanged(
          'A',
          controls(tester).parameters['A']!
              .reconfigure(min: 0, max: 3, step: 0.25, value: 2.5),
        );
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'A*x+2');
        await tester.pump();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        final parameter = controls(tester).parameters['A']!;
        expect(
          [parameter.value, parameter.min, parameter.max, parameter.step],
          [2.5, 0, 3, 0.25],
        );
        final point = canvas(tester).curvePoints.first;
        expect(point['y'], closeTo(2.5 * point['x']! + 2, 1e-9));

        await _chooseFormulaAction(tester, 0, '隐藏公式');
        await tester.pumpAndSettle();
        expect(find.byType(MathParameterControls), findsNothing);
        expect(canvas(tester).curvePoints, isEmpty);
        await _chooseFormulaAction(tester, 0, '显示公式');
        await tester.pumpAndSettle();
        expect(controls(tester).parameters['A']!.value, 2.5);
        expect(controls(tester).parameters['A']!.step, 0.25);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'implicit curves use shared parameters excluding coordinates and constants',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(initialExpression: r'x^2+y^2=A+0*e+0*\pi'),
        );
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        await tester.pumpAndSettle();
        expect(controls(tester).parameters.keys, ['A']);
        final before = canvas(tester).curvePoints
            .map((point) => point['x']!.abs())
            .reduce((a, b) => a > b ? a : b);
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(4));
        await tester.pump();
        final after = canvas(tester).curvePoints
            .map((point) => point['x']!.abs())
            .reduce((a, b) => a > b ? a : b);
        expect(before, closeTo(1, 0.08));
        expect(after, closeTo(2, 0.08));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('MathDrawingPage - formula input', () {
    testWidgets('built-in keyboard uses the shared viewport height', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _buildTestApp(options: const MathWorkspaceOptions(showKeyboard: true)),
      );
      await tester.pumpAndSettle();
      await _chooseFormulaAction(tester, 0, '打开数学键盘');

      final keyboard = tester.getSize(find.byType(MathKeyboard));
      final viewportHeight = MediaQuery.sizeOf(
        tester.element(find.byType(MathKeyboard)),
      ).height;
      expect(
        keyboard.height,
        closeTo(mathKeyboardHeightForViewport(viewportHeight), 1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('math mode switch is present only while its keyboard is open', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MathDrawingPage(
            initialShowWebView: false,
            initialMathematicalMode: true,
          ),
        ),
      );
      expect(find.byTooltip('切换到 LaTeX 源码输入'), findsNothing);

      await tester.tap(find.byType(MathFormulaField).first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换到 LaTeX 源码输入'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('收起数学键盘'));
      await tester.tap(find.byTooltip('收起数学键盘'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换到 LaTeX 源码输入'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('source mode can reopen the math keyboard from row actions', (
      tester,
    ) async {
      var systemKeyboardDismissed = false;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.textInput, (
        call,
      ) async {
        if (call.method == 'TextInput.hide') systemKeyboardDismissed = true;
        return null;
      });
      addTearDown(
        () =>
            messenger.setMockMethodCallHandler(SystemChannels.textInput, null),
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: MathDrawingPage(
            initialShowWebView: false,
            initialMathematicalMode: false,
          ),
        ),
      );
      await tester.pump();

      expect(find.byTooltip('切换到数学键盘'), findsNothing);
      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开数学键盘'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('切换到 LaTeX 源码输入'), findsOneWidget);
      expect(systemKeyboardDismissed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('math mode without a keyboard can switch back to source', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MathDrawingPage(
            initialShowWebView: false,
            initialMathematicalMode: true,
            options: MathWorkspaceOptions(showKeyboard: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(TextField), findsNothing);
      expect(find.byTooltip('切换到 LaTeX 源码输入'), findsNothing);
      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换到 LaTeX 输入'));
      await tester.pumpAndSettle();

      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      expect(find.text('打开数学键盘'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keyboard cancel reverts draft and hide preserves it', (
      tester,
    ) async {
      final controller = MathDrawingController();
      final editedExpressions = <String>[];
      controller.onFormulaEdited = (_, expression) =>
          editedExpressions.add(expression);
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'x^2');
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'x^3');
      await tester.pump();
      expect(controller.formulas.single.rawExpression, 'x^3');
      await _chooseFormulaAction(tester, 0, '打开数学键盘');

      final sourceField = find.byType(TextField, skipOffstage: false).first;
      expect(tester.widget<TextField>(sourceField).controller!.text, 'x^3');
      await tester.tap(find.byTooltip('收起数学键盘'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(sourceField).controller!.text, 'x^3');

      await tester.tap(find.byType(MathFormulaField).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('丢弃未提交更改'));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(sourceField).controller!.text, 'x^2');
      expect(controller.formulas.single.rawExpression, 'x^2');
      expect(editedExpressions.last, 'x^2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('checkmark button plots formulas', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();

      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('MathDrawingPage - multi formula', () {
    testWidgets('add button adds another row', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      expect(find.byType(TextField), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();

      expect(find.byType(TextField), findsNWidgets(2));
    });

    for (final english in [false, true]) {
      testWidgets(
        'formula domain menu follows 2D and 3D views in ${english ? 'English' : 'Chinese'}',
        (tester) async {
          const translated = {
            '公式操作': 'Formula actions',
            '设置定义域': 'Set domain',
            '隐藏公式': 'Hide formula',
            '显示公式': 'Show formula',
            '删除公式': 'Delete formula',
            '公式 {index} 定义域': 'Formula {index} domain',
            '应用': 'Apply',
            '取消': 'Cancel',
          };
          String label(String source) =>
              english ? translated[source] ?? source : source;
          final controller = MathDrawingController();
          await tester.pumpWidget(
            _buildTestApp(
              initialExpression: 'x^2',
              controller: controller,
              options: MathWorkspaceOptions(
                presentation: MathWorkspacePresentation(
                  labels: MathWorkspaceLabels(translate: label),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await controller.plot();
          await tester.pumpAndSettle();

          Future<void> menu() async {
            final button = find.byTooltip(label('公式操作')).first;
            await tester.ensureVisible(button);
            await tester.tap(button);
            await tester.pumpAndSettle();
          }

          Future<void> choose(String source) async {
            final item = find.text(label(source));
            expect(item, findsOneWidget);
            await tester.ensureVisible(item);
            await tester.pumpAndSettle();
            expect(item.hitTestable(), findsOneWidget);
            await tester.tap(item);
            await tester.pumpAndSettle();
          }

          final dialog = find.byType(Dialog);
          Finder endpoints() =>
              find.descendant(of: dialog, matching: find.byType(TextField));
          await menu();
          expect(find.text(label('设置定义域')), findsOneWidget);
          await choose('设置定义域');
          expect(
            find.text(english ? 'Formula 1 domain' : '公式 1 定义域'),
            findsOneWidget,
          );
          expect(endpoints(), findsNWidgets(2));
          await tester.enterText(endpoints().first, '-1');
          await tester.enterText(endpoints().last, '2');
          await tester.ensureVisible(find.text(label('应用')));
          await tester.tap(find.text(label('应用')));
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          expect(controller.formulas.single.domainMinExpression, '-1');
          expect(controller.formulas.single.domainMaxExpression, '2');

          void expect2DPlot() {
            final canvas = tester.state<MathCanvasState>(
              find.byType(MathCanvas),
            );
            final points = canvas.curvePoints;
            expect(points, isNotEmpty);
            expect(
              points.every(
                (p) => p['x']! >= -1.0000001 && p['x']! <= 2.0000001,
              ),
              isTrue,
            );
          }

          expect2DPlot();
          await tester.tap(find.text('3D'));
          await tester.pumpAndSettle();
          expect(controller.activeView, ViewMode.mode3D);
          await controller.plot();
          await tester.pumpAndSettle();
          final canvas3D = tester.state<MathCanvas3DState>(
            find.byType(MathCanvas3D),
          );
          Object3D plot() =>
              canvas3D.objects.singleWhere((o) => o.formulaRowId != null);
          final vertices = plot().vertices;
          expect(vertices, isNotEmpty);
          expect(vertices.any((p) => p.x < -1), isTrue);
          expect(vertices.any((p) => p.x > 2), isTrue);
          expect(vertices.any((p) => (p.x + 5).abs() < 1e-8), isTrue);
          expect(vertices.any((p) => (p.x - 5).abs() < 1e-8), isTrue);
          expect(vertices.any((p) => (p.y + 5).abs() < 1e-8), isTrue);
          expect(vertices.any((p) => (p.y - 5).abs() < 1e-8), isTrue);
          expect(vertices.every((p) => (p.z - p.x * p.x).abs() < 1e-8), isTrue);

          await menu();
          expect(find.text(label('设置定义域')), findsNothing);
          expect(find.text(label('隐藏公式')), findsOneWidget);
          expect(find.text(label('删除公式')), findsOneWidget);
          await choose('隐藏公式');
          expect(controller.formulas.single.visible, isFalse);
          expect(
            canvas3D.objects.where((o) => o.formulaRowId != null),
            isEmpty,
          );
          await menu();
          expect(find.text(label('设置定义域')), findsNothing);
          await choose('显示公式');
          expect(controller.formulas.single.visible, isTrue);
          expect(
            plot().vertices.map((p) => (p.x, p.y, p.z)),
            vertices.map((p) => (p.x, p.y, p.z)),
          );
          expect(controller.formulas.single.domainMinExpression, '-1');
          expect(controller.formulas.single.domainMaxExpression, '2');

          await tester.tap(find.text('2D'));
          await tester.pumpAndSettle();
          expect(controller.activeView, ViewMode.mode2D);
          await controller.plot();
          await tester.pumpAndSettle();
          expect2DPlot();
          await menu();
          expect(find.text(label('隐藏公式')), findsOneWidget);
          expect(find.text(label('删除公式')), findsOneWidget);
          await choose('设置定义域');
          expect(endpoints(), findsNWidgets(2));
          expect(
            tester.widget<TextField>(endpoints().first).controller!.text,
            '-1',
          );
          expect(
            tester.widget<TextField>(endpoints().last).controller!.text,
            '2',
          );
          await tester.tap(find.text(label('取消')));
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          expect2DPlot();
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('formula menu keeps row controls and adds delete at bottom', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.text('设置定义域'), findsOneWidget);
      expect(find.text('隐藏公式'), findsOneWidget);
      expect(find.text('绘制'), findsNothing);
      expect(find.text('删除公式'), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    });

    testWidgets('domain keyboard pastes, copies and cuts the active endpoint', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = MathDrawingController();
      final writes = <String>[];
      var clipboardText = '42';
      var failRead = false;
      var failWrite = false;
      await tester.pumpWidget(
        _buildTestApp(
          initialExpression: 'x',
          controller: controller,
          options: MathWorkspaceOptions(
            clipboardReader: () async {
              if (failRead) throw StateError('读取失败');
              return clipboardText;
            },
            clipboardWriter: (text) async {
              if (failWrite) throw StateError('写入失败');
              writes.add(text);
            },
            presentation: MathWorkspacePresentation(
              labels: MathWorkspaceLabels(
                fallbackToEnglish: true,
                translate: (source) => source == '剪贴板操作失败：{error}'
                    ? 'Clipboard operation failed: {error}'
                    : source,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _chooseFormulaAction(tester, 0, '设置定义域');

      Future<void> tap(Finder target) async {
        expect(target, findsOneWidget);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> choose(String action) async {
        await tap(find.byTooltip('全选、复制、剪切与粘贴'));
        await tap(find.text(action));
      }

      await tap(find.text('数学键盘输入'));
      await tap(find.text('打开端点数学键盘'));
      final dialog = find.byType(Dialog);
      final endpoints = find.descendant(
        of: dialog,
        matching: find.byType(MathFormulaField),
      );
      final lower = tester.widget<MathFormulaField>(endpoints.first).controller;
      final upper = tester.widget<MathFormulaField>(endpoints.last).controller;
      await tap(endpoints.last);
      await tap(find.byTooltip('收起数学键盘'));
      await tap(find.text('打开端点数学键盘'));
      expect(
        tester.widget<MathKeyboard>(find.byType(MathKeyboard)).activeLabel,
        '右端点',
      );
      await choose('粘贴公式');
      expect(lower.text, isEmpty);
      expect(upper.text, '42');
      await choose('全选');
      expect(
        upper.selection,
        const TextSelection(baseOffset: 0, extentOffset: 2),
      );
      await choose('复制 LaTeX');
      expect(writes, ['42']);
      expect(upper.text, '42');

      final message = find.text(
        'Clipboard operation failed: Clipboard details unavailable.',
      );
      Future<void> clearMessage() async {
        expect(message, findsOneWidget);
        ScaffoldMessenger.of(tester.element(find.byType(MathDrawingPage)))
            .removeCurrentSnackBar();
        await tester.pumpAndSettle();
        expect(message, findsNothing);
      }

      failWrite = true;
      await choose('剪切');
      expect(writes, ['42']);
      expect(upper.text, '42');
      expect(lower.text, isEmpty);
      await clearMessage();
      failWrite = false;
      await choose('全选');
      await choose('剪切');
      expect(writes, ['42', '42']);
      expect(upper.text, isEmpty);
      expect(lower.text, isEmpty);

      failRead = true;
      await choose('粘贴公式');
      expect(upper.text, isEmpty);
      expect(lower.text, isEmpty);
      await clearMessage();
      failRead = false;
      clipboardText = '2';
      await choose('粘贴公式');
      expect(upper.text, '2');
      await tap(endpoints.first);
      expect(
        tester.widget<MathKeyboard>(find.byType(MathKeyboard)).activeLabel,
        '左端点',
      );
      await tap(find.byTooltip('1'));
      expect(lower.text, '1');
      expect(upper.text, '2');
      await tap(find.text('应用'));
      expect(dialog, findsNothing);
      expect(controller.formulas.single.domainMinExpression, '1');
      expect(controller.formulas.single.domainMaxExpression, '2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('domain clipboard rejects obsolete endpoint activations', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = MathDrawingController();
      final reads = <Completer<String?>>[];
      final writes = <String>[];
      final writeGates = <Completer<void>>[];
      await tester.pumpWidget(
        _buildTestApp(
          initialExpression: 'x',
          controller: controller,
          options: MathWorkspaceOptions(
            clipboardReader: () {
              final gate = Completer<String?>();
              reads.add(gate);
              return gate.future;
            },
            clipboardWriter: (text) {
              writes.add(text);
              final gate = Completer<void>();
              writeGates.add(gate);
              return gate.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _chooseFormulaAction(tester, 0, '设置定义域');
      Future<void> tap(Finder target) async {
        expect(target, findsOneWidget);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> choose(String action) async {
        await tap(find.byTooltip('全选、复制、剪切与粘贴'));
        await tap(find.text(action));
      }

      await tap(find.text('数学键盘输入'));
      await tap(find.text('打开端点数学键盘'));
      final dialog = find.byType(Dialog);
      final endpoints = find.descendant(
        of: dialog,
        matching: find.byType(MathFormulaField),
      );
      final lower = tester.widget<MathFormulaField>(endpoints.first).controller;
      final upper = tester.widget<MathFormulaField>(endpoints.last).controller;
      await tap(endpoints.last);
      await choose('全选');
      await choose('粘贴公式');
      expect(reads, hasLength(1));
      final firstCapture = upper.value;
      await tap(endpoints.first);
      await tap(endpoints.last);
      await choose('全选');
      expect(
        tester.widget<MathFormulaField>(endpoints.last).controller,
        same(upper),
      );
      expect(upper.value, firstCapture);
      reads[0].complete('stale');
      await tester.pumpAndSettle();
      expect(upper.value, firstCapture);
      expect(lower.text, isEmpty);

      await choose('粘贴公式');
      expect(reads, hasLength(2));
      final hiddenCapture = upper.value;
      await tap(find.byTooltip('收起数学键盘'));
      await tap(find.text('打开端点数学键盘'));
      expect(
        tester.widget<MathKeyboard>(find.byType(MathKeyboard)).activeLabel,
        '右端点',
      );
      await choose('全选');
      expect(upper.value, hiddenCapture);
      reads[1].complete('stale hidden');
      await tester.pumpAndSettle();
      expect(upper.value, hiddenCapture);
      expect(lower.text, isEmpty);

      await choose('粘贴公式');
      expect(reads, hasLength(3));
      await tap(endpoints.first);
      await tap(endpoints.last);
      reads[2].completeError(StateError('obsolete read'));
      await tester.pumpAndSettle();
      expect(find.textContaining('obsolete read'), findsNothing);
      expect(upper.text, isEmpty);
      expect(lower.text, isEmpty);
      await choose('粘贴公式');
      expect(reads, hasLength(4));
      reads[3].complete('42');
      await tester.pumpAndSettle();
      expect(upper.text, '42');
      expect(lower.text, isEmpty);

      await choose('全选');
      await choose('剪切');
      expect(writes, ['42']);
      expect(writeGates, hasLength(1));
      final cutCapture = upper.value;
      await tap(endpoints.first);
      await tap(endpoints.last);
      await choose('全选');
      expect(upper.value, cutCapture);
      writeGates.single.complete();
      await tester.pumpAndSettle();
      expect(upper.value, cutCapture);
      expect(lower.text, isEmpty);

      await choose('全选');
      await choose('剪切');
      expect(writes, ['42', '42']);
      writeGates[1].complete();
      await tester.pumpAndSettle();
      expect(upper.text, isEmpty);
      expect(lower.text, isEmpty);

      await choose('粘贴公式');
      expect(reads, hasLength(5));
      // System Back can pop the route before its reverse animation unmounts
      // the fields. Complete a pending read during that transition.
      await tester.binding.handlePopRoute();
      await tester.pump();
      reads[4].complete('late route value');
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(controller.formulas.single.domainMinExpression, isEmpty);
      expect(controller.formulas.single.domainMaxExpression, isEmpty);
      expect(find.textContaining('late route value'), findsNothing);
      expect(tester.takeException(), isNull);

      await _chooseFormulaAction(tester, 0, '设置定义域');
      await tap(find.text('数学键盘输入'));
      await tap(find.text('打开端点数学键盘'));
      final reopened = find.descendant(
        of: dialog,
        matching: find.byType(MathFormulaField),
      );
      expect(
        tester.widget<MathFormulaField>(reopened.first).controller.text,
        isEmpty,
      );
      expect(
        tester.widget<MathFormulaField>(reopened.last).controller.text,
        isEmpty,
      );
      await tap(find.text('取消').last);
      expect(dialog, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('delete menu confirms and deleting the last row resets it', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp(initialExpression: 'x^2'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'y+1');
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除公式').last);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.text('x^2'), findsOneWidget);
      expect(find.text('y+1'), findsOneWidget);

      await tester.tap(find.byTooltip('公式操作').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除公式').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'x^2',
      );

      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除公式').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
    });

    testWidgets('add button only on first row', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();

      // There should be exactly 1 add button (only on first row)
      expect(find.byIcon(Icons.add), findsOneWidget);
    });

    testWidgets('showing a formula in 3D restores only committed 2D curves', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp(initialExpression: 'x+1'));
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
      final committed = canvas.curvePoints;
      expect(committed, isNotEmpty);

      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await _chooseFormulaAction(tester, 0, '隐藏公式');
      expect(canvas.curvePoints, isEmpty);
      await _chooseFormulaAction(tester, 0, '显示公式');
      await tester.tap(find.byTooltip('添加公式'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), 'x+3');
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();

      expect(find.text('x+3'), findsOneWidget);
      expect(canvas.curvePoints, committed);
    });

    testWidgets(
      'region view changes restore the 2D curve under a blank draft',
      (tester) async {
        late MathWorkspaceRegionActions actions;
        await tester.pumpWidget(
          _buildTestApp(
            initialExpression: 'x^2',
            options: MathWorkspaceOptions(
              formulaEditorBuilder: (_, content, regionActions) {
                actions = regionActions;
                return content;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _plotWithKeyboard(tester, 0);
        final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
        final committed = canvas.curvePoints;
        expect(committed, isNotEmpty);

        await actions.setActiveView(ViewMode.mode3D);
        await tester.pumpAndSettle();
        await _chooseFormulaAction(tester, 0, '隐藏公式');
        await _chooseFormulaAction(tester, 0, '显示公式');
        await tester.enterText(find.byType(TextField).first, '');
        await actions.setActiveView(ViewMode.mode2D);
        await tester.pumpAndSettle();
        await _chooseFormulaAction(tester, 0, '打开数学键盘');
        await tester.tap(find.byTooltip('丢弃未提交更改'));
        await tester.pumpAndSettle();

        expect(canvas.curvePoints, committed);
      },
    );

    testWidgets('eye toggle hides formula', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();

      await tester.pump();
      final color = _rowColorButton('公式颜色 1');
      expect(_hiddenEye(color), findsNothing);
      _expectColorSemantics(tester, color, '公式颜色 1');

      await _chooseFormulaAction(tester, 0, '隐藏公式');
      expect(_hiddenEye(color), findsOneWidget);
      _expectColorSemantics(tester, color, '公式颜色 1', value: '公式已隐藏');
      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      expect(find.text('显示公式'), findsOneWidget);
      await tester.tap(find.text('显示公式'));
      await tester.pumpAndSettle();
      expect(_hiddenEye(color), findsNothing);
      _expectColorSemantics(tester, color, '公式颜色 1');
    });

    testWidgets(
      'hide and delete remove committed plots with an invalid draft',
      (tester) async {
        for (final is3D in [false, true]) {
          for (final delete in [false, true]) {
            await tester.pumpWidget(
              _buildTestApp(
                initialExpression: 'x',
                options: MathWorkspaceOptions(
                  formulaEditorBuilder: _testDeleteActions,
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('添加公式'));
            await tester.pump();
            await tester.enterText(find.byType(TextField).at(1), 'x+2');
            if (is3D) {
              await tester.tap(find.text('3D'));
              await tester.pumpAndSettle();
            }
            await _plotWithKeyboard(tester, 1);
            await tester.pumpAndSettle();
            final canvas2D = tester.state<MathCanvasState>(
              find.byType(MathCanvas, skipOffstage: false),
            );
            final canvas3D = tester.state<MathCanvas3DState>(
              find.byType(MathCanvas3D, skipOffstage: false),
            );
            if (is3D) {
              expect(
                canvas3D.objects.where((o) => o.formulaRowId != null),
                hasLength(2),
              );
            } else {
              expect(
                canvas2D.curvePoints.any(
                  (p) => (p['y']! - p['x']! - 2).abs() < 0.01,
                ),
                isTrue,
              );
            }
            await tester.enterText(find.byType(TextField).first, 'x+');
            if (delete) {
              await tester.tap(find.byTooltip('测试删除公式 2'));
              await tester.pumpAndSettle();
              await tester.tap(find.text('删除').last);
            } else {
              await _chooseFormulaAction(tester, 1, '隐藏公式');
            }
            await tester.pumpAndSettle();
            if (is3D) {
              expect(
                canvas3D.objects
                    .where((o) => o.formulaRowId != null)
                    .map((o) => o.label),
                ['x'],
              );
            } else {
              expect(canvas2D.curvePoints, isNotEmpty);
              expect(
                canvas2D.curvePoints.every(
                  (p) => (p['y']! - p['x']!).abs() < 0.01,
                ),
                isTrue,
              );
            }
            expect(
              tester
                  .widget<TextField>(find.byType(TextField).first)
                  .controller!
                  .text,
              'x+',
            );
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets('each view tracks its own plotted expression', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pumpAndSettle();
      final canvas2D = tester.state<MathCanvasState>(
        find.byType(MathCanvas, skipOffstage: false),
      );
      final canvas3D = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D, skipOffstage: false),
      );

      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      expect(
        canvas2D.curvePoints.any(
          (point) => (point['y']! - point['x']! * point['x']!).abs() < 1e-6,
        ),
        isTrue,
      );
      expect(
        canvas3D.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );

      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      expect(
        canvas3D.objects
            .singleWhere((object) => object.formulaRowId != null)
            .label,
        'x^2',
      );

      await tester.enterText(find.byType(TextField), 'x+y');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      expect(
        canvas3D.objects
            .singleWhere((object) => object.formulaRowId != null)
            .label,
        'x+y',
      );
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      expect(
        canvas2D.curvePoints.any(
          (point) => (point['y']! - point['x']! * point['x']!).abs() < 1e-6,
        ),
        isTrue,
      );
      await tester.enterText(find.byType(TextField), 'x+1');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      expect(
        canvas2D.curvePoints.any(
          (point) => (point['y']! - point['x']! - 1).abs() < 1e-6,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('plotting across tabs keeps formulas alive', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      // Enter formula
      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();

      // Plot it
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();

      // Switch to 3D tab
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();

      // Switch back to 2D tab
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();

      // Text field should still have the formula
      final tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.controller?.text, equals('x^2'));

      // Canvas should still be present
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('3D display toggles immediately publish their snapshot', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));

    for (var i = 0; i < 2; i++) {
      canvas.toggleAxes();
      expect(controller.snapshot!.showAxes3D, canvas.showAxes);
      canvas.toggleGrid();
      expect(controller.snapshot!.showGrid3D, canvas.showGrid);
      canvas.togglePlane();
      expect(controller.snapshot!.showPlane3D, canvas.showPlane);
    }
  });

  testWidgets('3D replot retains object style through document round trip', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final original = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([
      original.copyWith(
        color: 0xff123456,
        edgeWidth: 4.5,
        showEdges: false,
        opacity: 0.4,
        visible: false,
        transformOrigin: true,
      ),
    ]);
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();

    void check(Object3D plot) {
      expect(plot.documentId, original.documentId);
      expect(plot.formulaRowId, original.formulaRowId);
      expect(plot.label, 'x-y');
      expect(
        plot.vertices.first.z,
        closeTo(plot.vertices.first.x - plot.vertices.first.y, 1e-8),
      );
      expect(plot.color, 0xff123456);
      expect(plot.edgeWidth, 4.5);
      expect(plot.showEdges, isFalse);
      expect(plot.opacity, 0.4);
      expect(plot.visible, isFalse);
      expect(plot.transformOrigin, isTrue);
    }

    check(canvas.objects.singleWhere((o) => o.formulaRowId != null));
    final reopened = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'plot', drawing: controller.snapshot!).encode(),
    );
    check(reopened.drawing.scene3D.singleWhere((o) => o.formulaRowId != null));
  });

  testWidgets('clearing a 3D formula does not restore its cached plot', (
    tester,
  ) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      hasLength(1),
    );

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      isEmpty,
    );

    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      isEmpty,
    );
  });

  testWidgets('formula color button opens the picker with Enter', (
    tester,
  ) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    final button = find.byTooltip('公式颜色 1');
    expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
    final swatch = find.descendant(
      of: button,
      matching: find.byType(Container),
    );
    Focus.of(tester.element(swatch.last)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('选择颜色'), findsOneWidget);
  });

  testWidgets('numbered color targets follow a retained row after deletion', (
    tester,
  ) async {
    const translated = {
      '公式颜色 {index}': 'Formula color {index}',
      '选择颜色': 'Select color',
      '公式已隐藏': 'Formula hidden',
    };
    await tester.pumpWidget(
      _buildTestApp(
        initialExpression: 'x^2',
        options: MathWorkspaceOptions(
          presentation: MathWorkspacePresentation(
            labels: MathWorkspaceLabels(
              translate: (source) => translated[source] ?? source,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final add = find.byIcon(Icons.add);
    await tester.tap(add);
    await tester.pumpAndSettle();

    final editors = find.byType(MathFormulaField);
    final second = tester.state<MathFormulaFieldState>(editors.at(1));
    final source = find.descendant(
      of: editors.at(1),
      matching: find.byType(TextField),
    );
    await tester.enterText(source, 'cos(x)');
    await tester.pumpAndSettle();

    Finder colorButton(int index) => find.byWidgetPredicate(
      (widget) =>
          widget is IconButton && widget.tooltip == 'Formula color $index',
    );
    BoxDecoration dot(int index) {
      final icon = tester.widget<IconButton>(colorButton(index)).icon;
      return (icon as Container).decoration! as BoxDecoration;
    }

    expect(tester.getSize(colorButton(1)).shortestSide, 48);
    expect(tester.getSize(colorButton(2)).shortestSide, 48);
    final draft = dot(2);
    expect(draft.border, isNotNull);
    expect(_hiddenEye(colorButton(1)), findsNothing);
    expect(_hiddenEye(colorButton(2)), findsNothing);
    _expectColorSemantics(tester, colorButton(1), 'Formula color 1');
    _expectColorSemantics(tester, colorButton(2), 'Formula color 2');

    // Visibility changes replot and commit the existing formula.
    await _chooseFormulaAction(tester, 1, '隐藏公式');
    final committed = dot(2);
    expect(committed.color, draft.color);
    expect(committed.border, isNull);
    expect(_hiddenEye(colorButton(1)), findsNothing);
    expect(_hiddenEye(colorButton(2)), findsOneWidget);
    _expectColorSemantics(tester, colorButton(1), 'Formula color 1');
    _expectColorSemantics(
      tester,
      colorButton(2),
      'Formula color 2',
      value: 'Formula hidden',
    );

    await _chooseFormulaAction(tester, 0, '删除公式');
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(colorButton(2), findsNothing);
    expect(editors, findsOneWidget);
    expect(tester.state<MathFormulaFieldState>(editors), same(second));
    expect(tester.widget<MathFormulaField>(editors).controller.text, 'cos(x)');
    expect(dot(1).color, draft.color);
    expect(dot(1).border, committed.border);
    expect(_hiddenEye(colorButton(1)), findsOneWidget);
    _expectColorSemantics(
      tester,
      colorButton(1),
      'Formula color 1',
      value: 'Formula hidden',
    );

    // Editing the retained row must still draw the same draft outline.
    final retainedSource = find.descendant(
      of: editors,
      matching: find.byType(TextField),
    );
    await tester.enterText(retainedSource, 'cos(x)+1');
    await tester.pumpAndSettle();
    expect(dot(1).border, draft.border);
    expect(dot(1).color, draft.color);
    expect(_hiddenEye(colorButton(1)), findsOneWidget);
    expect(tester.widget<Icon>(_hiddenEye(colorButton(1))).size, 16);

    Future<void> chooseColor(Color color) async {
      final swatch = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate((widget) {
          if (widget is! Container) return false;
          final decoration = widget.decoration;
          return decoration is BoxDecoration &&
              decoration.shape == BoxShape.circle &&
              decoration.color == color;
        }),
      );
      expect(swatch, findsOneWidget);
      await tester.tap(swatch);
      await tester.pumpAndSettle();
      expect(dot(1).color, color);
      expect(_hiddenEye(colorButton(1)), findsOneWidget);
      _expectColorSemantics(
        tester,
        colorButton(1),
        'Formula color 1',
        value: 'Formula hidden',
      );
    }

    // Touch the hidden target outside the 22dp dot, then recolor it.
    final hiddenTarget = tester.getRect(colorButton(1));
    await tester.tapAt(Offset(hiddenTarget.left + 6, hiddenTarget.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('Select color'), findsOneWidget);
    await chooseColor(const Color(0xFFFF9800));
    expect(tester.widget<Icon>(_hiddenEye(colorButton(1))).color, Colors.black);

    final icon = tester.widget<IconButton>(colorButton(1)).icon;
    Focus.of(tester.element(find.byWidget(icon))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Select color'), findsOneWidget);
    await chooseColor(const Color(0xFF3F51B5));
    expect(tester.widget<Icon>(_hiddenEye(colorButton(1))).color, Colors.white);

    // The remaining row is still hidden, so its menu offers Show.
    await _chooseFormulaAction(tester, 0, '显示公式');
    expect(_hiddenEye(colorButton(1)), findsNothing);
    _expectColorSemantics(tester, colorButton(1), 'Formula color 1');

    final target = tester.getRect(colorButton(1));
    await tester.tapAt(Offset(target.left + 6, target.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('Select color'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hidden color button keeps its narrow touch target', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_buildTestApp(initialExpression: 'x'));
    await tester.pumpAndSettle();
    final button = _rowColorButton('公式颜色 1');
    await _chooseFormulaAction(tester, 0, '隐藏公式');

    expect(tester.getSize(button), const Size(48, 48));
    expect(button.hitTestable(), findsOneWidget);
    expect(_hiddenEye(button), findsOneWidget);
    _expectColorSemantics(tester, button, '公式颜色 1', value: '公式已隐藏');
    final rect = tester.getRect(button);
    await tester.tapAt(Offset(rect.left + 6, rect.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('选择颜色'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'formula color picker keeps the committed 2D curve in sync across views',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'x^2', controller: controller),
      );
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      GraphPainter graph() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GraphPainter>()
          .single;
      expect(graph().curveColors, [formulaPalette.first]);
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x+100');
      await tester.pump();
      var plots = 0;
      controller.onPlotted = (_) => plots++;

      for (final index in [1, 2]) {
        await tester.tap(_rowColorButton('公式颜色 1'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('公式颜色 ${index + 1}'));
        await tester.pumpAndSettle();
        if (index == 1) {
          await tester.tap(find.text('2D'));
          await tester.pumpAndSettle();
        }
        expect(controller.formulas.single.color, formulaPalette[index]);
        expect(graph().curveColors, [formulaPalette[index]]);
        expect(controller.formulas.single.rawExpression, 'x+100');
        expect(plots, 0);
      }
    },
  );

  testWidgets(
    'formula color picker updates existing 3D plot from either view',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pump();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x+y');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      var sceneChanges = 0;
      controller.onSceneChanged = (_) => sceneChanges++;
      for (final view in ['3D', '2D']) {
        if (view == '2D') {
          await tester.tap(find.text('2D'));
          await tester.pumpAndSettle();
        }
        final row = find
            .ancestor(
              of: find.byType(TextField).first,
              matching: find.byType(Row),
            )
            .first;
        final colorButton = find
            .descendant(of: row, matching: find.byType(GestureDetector))
            .first;
        final previousChanges = sceneChanges;
        await tester.tap(colorButton);
        await tester.pumpAndSettle();
        await tester.tap(
          find.bySemanticsLabel(view == '3D' ? '公式颜色 2' : '公式颜色 3'),
        );
        await tester.pumpAndSettle();
        final plot = canvas.objects.singleWhere((o) => o.formulaRowId != null);
        expect(plot.color, controller.formulas.first.color.toARGB32());
        expect(sceneChanges, previousChanges + 1);
      }
    },
  );

  testWidgets('3D plot style survives hiding and showing a formula', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final old = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([
      old.copyWith(
        color: 0xff123456,
        opacity: 0.4,
        edgeWidth: 4.5,
        showEdges: false,
        visible: false,
        transformOrigin: true,
      ),
    ]);
    await _chooseFormulaAction(tester, 0, '隐藏公式');
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);
    final hiddenDocument = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'hidden',
        drawing: controller.snapshot!,
      ).encode(),
    );
    controller.restore(hiddenDocument.drawing);
    await tester.pumpAndSettle();
    await _chooseFormulaAction(tester, 0, '显示公式');
    final plot = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(plot.documentId, old.documentId);
    expect(plot.color, 0xff123456);
    expect(plot.opacity, 0.4);
    expect(plot.edgeWidth, 4.5);
    expect(plot.showEdges, isFalse);
    expect(plot.visible, isFalse);
    expect(plot.transformOrigin, isTrue);
    final restored = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'plot', drawing: controller.snapshot!).encode(),
    );
    final saved = restored.drawing.scene3D.singleWhere(
      (o) => o.formulaRowId != null,
    );
    expect(saved.color, plot.color);
    expect(saved.opacity, plot.opacity);
    expect(saved.edgeWidth, plot.edgeWidth);
    expect(saved.showEdges, plot.showEdges);
    expect(saved.visible, plot.visible);
    expect(saved.transformOrigin, plot.transformOrigin);

    await _chooseFormulaAction(tester, 0, '隐藏公式');
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await _chooseFormulaAction(tester, 0, '显示公式');
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    final replotted = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(replotted.color, plot.color);
    expect(replotted.edgeWidth, plot.edgeWidth);
    expect(replotted.showEdges, plot.showEdges);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    final formulaRow = find
        .ancestor(of: find.byType(TextField).first, matching: find.byType(Row))
        .first;
    final colorButton = find
        .descendant(of: formulaRow, matching: find.byType(GestureDetector))
        .first;
    await tester.tap(colorButton);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('公式颜色 2'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    final recreated = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(recreated.color, controller.formulas.first.color.toARGB32());
    expect(recreated.color, isNot(plot.color));
    expect(recreated.edgeWidth, plot.edgeWidth);
    expect(recreated.showEdges, plot.showEdges);
  });

  testWidgets('showing a 3D formula in 2D restores it when returning to 3D', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final original = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([original.copyWith(color: 0xff123456, opacity: 0.4)]);

    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await _chooseFormulaAction(tester, 0, '隐藏公式');
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);

    await _chooseFormulaAction(tester, 0, '显示公式');
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);

    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final restored = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(restored.documentId, original.documentId);
    expect(restored.color, 0xff123456);
    expect(restored.opacity, 0.4);
  });

  testWidgets('restored 3D formulas use current shared parameters', (
    tester,
  ) async {
    await tester.pumpWidget(_buildTestApp(initialExpression: 'A*x'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final original = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([original.copyWith(color: 0xff123456, opacity: 0.4)]);

    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await _chooseFormulaAction(tester, 0, '隐藏公式');
    await _chooseFormulaAction(tester, 0, '显示公式');

    final controls = tester.widget<MathParameterControls>(
      find.byType(MathParameterControls),
    );
    controls.onChanged('A', controls.parameters['A']!.withValue(2));
    await tester.pump();
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);

    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final restored = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    final nonzeroVertex = restored.vertices.firstWhere((p) => p.x.abs() > 1e-6);
    expect(nonzeroVertex.z, closeTo(2 * nonzeroVertex.x, 1e-8));
    expect(restored.documentId, original.documentId);
    expect(restored.color, 0xff123456);
    expect(restored.opacity, 0.4);
  });

  testWidgets('restoring invalid formula keeps a linked unlabeled 3D object', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pumpAndSettle();

    final current = controller.snapshot!;
    final formula = current.formulas.single.copyWith(
      rawExpression: 'x +',
      clearParsed: true,
    );
    final document = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'unlabeled saved plot',
        drawing: MathDrawingSnapshot(
          formulas: [formula],
          parameters: {},
          activeView: ViewMode.mode3D,
          activeTool: ConstructionTool.move,
          viewport2D: current.viewport2D,
          camera3D: current.camera3D,
          projection3D: current.projection3D,
          scene3D: [
            Object3D.point(const Point3D(1, 2, 3)).copyWith(
              documentId: 'saved-invalid-plot',
              formulaRowId: formula.id,
            ),
          ],
        ),
      ).encode(),
    );

    controller.restore(document.drawing);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(controller.snapshot!.scene3D, hasLength(1));
    expect(
      controller.snapshot!.scene3D.single.documentId,
      'saved-invalid-plot',
    );
    expect(controller.snapshot!.scene3D.single.formulaRowId, formula.id);
    expect(controller.snapshot!.scene3D.single.label, isNull);
  });

  testWidgets('3D replots preserve constructed objects and relationships', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    canvas.setObjects([
      Object3D.point(const Point3D(1, 2, 3)).copyWith(documentId: 'p'),
      Object3D.sphere().copyWith(documentId: 's'),
    ]);
    canvas.restoreDocumentRelationships(
      pointAttachments: const [PointAttachment(pointId: 'p', targetId: 's')],
      constructionDependencies: const [],
    );
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    expect(canvas.objects.map((o) => o.documentId), containsAll(['p', 's']));
    expect(
      canvas.objects.where((o) => o.type == Object3DType.surface),
      hasLength(1),
    );
    expect(canvas.documentPointAttachments.single.targetId, 's');
    final reopened = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'plot', drawing: controller.snapshot!).encode(),
    );
    expect(
      reopened.drawing.scene3D
          .singleWhere((o) => o.type == Object3DType.surface)
          .formulaRowId,
      controller.formulas.first.id,
    );
    final plotId = canvas.objects
        .singleWhere((o) => o.type == Object3DType.surface)
        .documentId;
    canvas.restoreDocumentRelationships(
      pointAttachments: [PointAttachment(pointId: 'p', targetId: plotId)],
      constructionDependencies: const [],
    );
    final observed = <MathDrawingSnapshot>[];
    controller.onSceneChanged = (_) => observed.add(controller.snapshot!);
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((o) => o.type == Object3DType.surface),
      hasLength(1),
    );
    expect(canvas.documentPointAttachments.single.targetId, plotId);
    final moved = canvas.objects.first.point;
    expect(moved.z, closeTo(moved.x - moved.y, 1e-8));
    expect(observed, hasLength(1));
    expect(observed.single.pointAttachments3D.single.targetId, plotId);
    expect(
      observed.single.scene3D.where((o) => o.type == Object3DType.surface),
      hasLength(1),
    );
    canvas.restoreDocumentRelationships(
      pointAttachments: const [PointAttachment(pointId: 'p', targetId: 's')],
      constructionDependencies: const [],
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    expect(canvas.objects.map((o) => o.documentId), ['p', 's']);
    expect(canvas.documentPointAttachments.single.targetId, 's');
  });

  testWidgets('restoring from 2D refreshes the 3D formula on tab change', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(initialExpression: 'x+y', controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();

    final saved = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'draft',
        drawing: controller.snapshot!,
      ).encode(),
    ).drawing;
    expect(saved.activeView, ViewMode.mode2D);
    controller.restore(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final plot = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    expect(plot.label, 'x-y');
    expect(
      plot.vertices.first.z,
      closeTo(plot.vertices.first.x - plot.vertices.first.y, 1e-8),
    );
  });

  testWidgets('2D restore retains incomplete 3D surface attachments', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(initialExpression: 'x+y', controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final surface = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    canvas.setObjects([
      ...canvas.objects,
      Object3D.point(const Point3D(1, 2, 3))
          .copyWith(documentId: 'attached-point'),
    ]);
    canvas.restoreDocumentRelationships(
      pointAttachments: [
        PointAttachment(
          pointId: 'attached-point',
          targetId: surface.documentId,
        ),
      ],
      constructionDependencies: const [],
    );
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+');
    await tester.pump();

    final saved = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'incomplete-2d',
        drawing: controller.snapshot!,
      ).encode(),
    ).drawing;
    expect(saved.activeView, ViewMode.mode2D);
    controller.restore(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    expect(
      canvas.objects.any((object) => object.documentId == surface.documentId),
      isTrue,
    );
    expect(canvas.documentPointAttachments, hasLength(1));
    expect(canvas.documentPointAttachments.single.pointId, 'attached-point');
    expect(canvas.documentPointAttachments.single.targetId, surface.documentId);
  });

  testWidgets(
    'restoring an empty 3D draft retains its saved surface attachment',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'x+y', controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();

      final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      final surface = canvas.objects.singleWhere(
        (object) => object.formulaRowId != null,
      );
      canvas.setObjects([
        ...canvas.objects,
        Object3D.point(const Point3D(1, 2, 3))
            .copyWith(documentId: 'attached-point'),
      ]);
      canvas.restoreDocumentRelationships(
        pointAttachments: [
          PointAttachment(
            pointId: 'attached-point',
            targetId: surface.documentId,
          ),
        ],
        constructionDependencies: const [],
      );

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      final saved = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'empty-draft',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      controller.restore(saved);
      await tester.pumpAndSettle();

      expect(
        canvas.objects.any((object) => object.documentId == surface.documentId),
        isTrue,
      );
      expect(canvas.documentPointAttachments, hasLength(1));
      expect(canvas.documentPointAttachments.single.pointId, 'attached-point');
      expect(
        canvas.documentPointAttachments.single.targetId,
        surface.documentId,
      );
    },
  );

  testWidgets('2D restore retains saved 3D mesh for a 2D-only formula', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(initialExpression: 'x+y', controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final savedPlot = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x=1');
    await tester.pump();

    final saved = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: '2d-only',
        drawing: controller.snapshot!,
      ).encode(),
    ).drawing;
    expect(saved.activeView, ViewMode.mode2D);
    controller.restore(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    final restoredPlot = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    expect(restoredPlot.documentId, savedPlot.documentId);
  });

  testWidgets(
    'restoring an incomplete 3D formula retains its surface attachment',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'x+y', controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();
      final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      final surface = canvas.objects.singleWhere(
        (object) => object.formulaRowId != null,
      );
      canvas.setObjects([
        ...canvas.objects,
        Object3D.point(const Point3D(1, 2, 3))
            .copyWith(documentId: 'attached-point'),
      ]);
      canvas.restoreDocumentRelationships(
        pointAttachments: [
          PointAttachment(
            pointId: 'attached-point',
            targetId: surface.documentId,
          ),
        ],
        constructionDependencies: const [],
      );
      await tester.enterText(find.byType(TextField), 'x+');
      await tester.pump();

      final saved = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'incomplete',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      controller.restore(saved);
      await tester.pumpAndSettle();

      expect(
        canvas.objects.any((object) => object.documentId == surface.documentId),
        isTrue,
      );
      expect(canvas.documentPointAttachments, hasLength(1));
      expect(canvas.documentPointAttachments.single.pointId, 'attached-point');
      expect(
        canvas.documentPointAttachments.single.targetId,
        surface.documentId,
      );
    },
  );

  testWidgets('3D drawing sends a disconnected pole mesh to the canvas', (
    tester,
  ) async {
    const pole = 0.1;
    const expression = '1/(x-0.1)';
    await tester.pumpWidget(_buildTestApp(initialExpression: expression));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await _plotWithKeyboard(tester, 0);

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final surface = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    expect(surface.type, Object3DType.surface);
    expect(surface.vertices, hasLength(31 * 31));
    expect(surface.indices, hasLength(29 * 30 * 6));
    var leftTriangles = 0;
    var rightTriangles = 0;
    for (var i = 0; i < surface.indices.length; i += 3) {
      final a = surface.vertices[surface.indices[i]].x < pole;
      final b = surface.vertices[surface.indices[i + 1]].x < pole;
      final c = surface.vertices[surface.indices[i + 2]].x < pole;
      expect(b, a);
      expect(c, a);
      if (a) {
        leftTriangles++;
      } else {
        rightTriangles++;
      }
    }
    expect(leftTriangles, 15 * 30 * 2);
    expect(rightTriangles, 14 * 30 * 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy unmarked objects and attachments survive plotting', (
    tester,
  ) async {
    final mesh = Expression3D.surface('x+y').sampleSurfaceGrid(
      xMin: -5,
      xMax: 5,
      yMin: -5,
      yMax: 5,
      gridX: 30,
      gridY: 30,
    );
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pump();
    final snapshot = controller.snapshot!;
    final color = snapshot.formulas.first.color;
    controller.restore(
      MathDrawingSnapshot(
        formulas: [snapshot.formulas.first.copyWith(rawExpression: 'x+y')],
        parameters: {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: snapshot.viewport2D,
        camera3D: snapshot.camera3D,
        projection3D: snapshot.projection3D,
        scene3D: [
          Object3D.point(const Point3D(1, 2, 3)).copyWith(
            documentId: 'formula-plot-3d:${snapshot.formulas.first.id}',
          ),
          Object3D.surface(
            vertices: mesh.vertices,
            indices: mesh.indices,
            normals: mesh.normals,
            color: color.toARGB32(),
            opacity: 0.85,
            label: 'x+y',
          ).copyWith(documentId: 'object-1'),
        ],
        pointAttachments3D: [
          PointAttachment(
            pointId: 'formula-plot-3d:${snapshot.formulas.first.id}',
            targetId: 'object-1',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final targetId = canvas.documentPointAttachments.single.targetId;
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((o) => o.type == Object3DType.surface),
      hasLength(2),
    );
    expect(
      canvas.objects.singleWhere((o) => o.documentId == 'object-1').label,
      'x+y',
    );
    expect(canvas.documentPointAttachments.single.targetId, targetId);
    await tester.enterText(find.byType(TextField), 'x+2*y');
    await tester.pump();
    await _plotWithKeyboard(tester, 0);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((o) => o.type == Object3DType.point),
      hasLength(1),
    );
    expect(canvas.documentPointAttachments.single.targetId, targetId);
  });

  group('MathDrawingPage - error handling', () {
    testWidgets('English clipboard errors omit untranslated detail', (
      tester,
    ) async {
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        clipboardReader: () async => throw StateError('读取剪贴板失败'),
        presentation: MathWorkspacePresentation(
          labels: MathWorkspaceLabels(
            translate: (source) => source == '剪贴板操作失败：{error}'
                ? 'Clipboard operation failed: {error}'
                : source,
            fallbackToEnglish: true,
          ),
        ),
      );
      editor.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();
      tester
          .widget<MathKeyboard>(find.byType(MathKeyboard))
          .onCommand('clipboard', 'paste');
      await tester.pumpAndSettle();

      expect(
        find.text('Clipboard operation failed: Clipboard details unavailable.'),
        findsOneWidget,
      );
      expect(find.textContaining('读取剪贴板失败'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3D expression error translates before inserting formula', (
      tester,
    ) async {
      final errors = <String>[];
      final controller = MathDrawingController()..onError = errors.add;
      await tester.pumpWidget(
        _buildTestApp(
          controller: controller,
          options: MathWorkspaceOptions(
            presentation: MathWorkspacePresentation(
              labels: MathWorkspaceLabels(
                translate: (source) => source == '无法解析为3D表达式: {text}'
                    ? 'Could not parse as a 3D expression: {text}'
                    : source,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x ^^ 2');
      await tester.pump();
      await _plotWithKeyboard(tester, 0);
      await tester.pumpAndSettle();

      expect(errors, contains('Could not parse as a 3D expression: x ^^ 2'));
      expect(errors, isNot(contains(matches(RegExp(r'[\u4e00-\u9fff]')))));
      expect(tester.takeException(), isNull);
    });

    testWidgets('invalid draft keeps its curve while another row plots', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(controller: controller, initialExpression: 'x'),
      );
      await tester.pumpAndSettle();
      await _plotWithKeyboard(tester, 0);
      await tester.tap(find.byTooltip('添加公式'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'x+');
      await tester.enterText(find.byType(TextField).at(1), 'x+2');
      final errors = <String>[];
      var plots = 0;
      controller.onError = errors.add;
      controller.onPlotted = (_) => plots++;
      await _plotWithKeyboard(tester, 1);

      final points = tester
          .state<MathCanvasState>(find.byType(MathCanvas))
          .curvePoints;
      for (final offset in [0, 2]) {
        expect(
          points.any((p) => (p['y']! - p['x']! - offset).abs() < 0.01),
          isTrue,
          reason: 'Missing y=x+$offset',
        );
      }
      expect(controller.formulas.first.rawExpression, 'x+');
      expect(errors, hasLength(1));
      expect(plots, 0);
    });

    testWidgets('plot error lets the host replace formula rows', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();
      controller.setFormulas(const [
        FormulaEntry(id: 'bad', rawExpression: 'x+'),
        FormulaEntry(id: 'valid', rawExpression: 'x+2'),
      ]);
      await tester.pump();
      controller.onError = (_) => controller.setFormulas(const [
        FormulaEntry(id: 'host', rawExpression: 'x+3'),
      ]);
      await controller.plot();
      await tester.pumpAndSettle();
      expect(controller.formulas.single.id, 'host');
    });

    testWidgets('a valid formula edit clears the stale plot warning', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'x+');
      await tester.pump();
      await controller.plot();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);

      await controller.plot();
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'x-');
      await tester.pumpAndSettle();
      expect(find.textContaining('此公式暂不能绘图'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'x^2');
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('clearing a plot warning preserves a host snackbar', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'x+');
      await tester.pump();
      await controller.plot();
      await tester.pumpAndSettle();

      ScaffoldMessenger.of(tester.element(find.byType(MathDrawingPage)))
          .showSnackBar(const SnackBar(content: Text('host notice')));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'x^2');
      await tester.pumpAndSettle();

      expect(find.text('host notice'), findsOneWidget);
      expect(find.textContaining('此公式暂不能绘图'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('editing after a plot warning expires stays safe', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'x+');
      await tester.pump();
      await controller.plot();
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'x^2');
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows error for invalid expression', (tester) async {
      tester.view.physicalSize = const Size(1050, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final errors = <String>[];
      final controller = MathDrawingController()..onError = errors.add;
      var noticeTapped = false;
      await tester.pumpWidget(
        _buildTestApp(
          controller: controller,
          options: MathWorkspaceOptions(
            presentation: MathWorkspacePresentation(
              errorBuilder: (_, message) => GestureDetector(
                onTap: () => noticeTapped = true,
                child: Text(message),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'y=x=');
      await tester.pump();
      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开数学键盘'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final notice = find.textContaining('此公式暂不能绘图');
      expect(
        tester
            .getRect(notice)
            .overlaps(tester.getRect(find.byType(MathKeyboard))),
        isFalse,
      );
      expect(errors.single, contains('请检查公式语法'));
      expect(errors.single, isNot(contains('FormatException')));
      expect(find.text(errors.single), findsOneWidget);
      await tester.tap(notice);
      expect(noticeTapped, isTrue);
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      expect(controller.formulas.single.rawExpression, 'y=x');
      await tester.pump(const Duration(seconds: 3));
      expect(notice, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('English fallback keeps the parser error detail', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildTestApp(
          options: MathWorkspaceOptions(
            presentation: MathWorkspacePresentation(
              labels: MathWorkspaceLabels(
                translate: (source) => source == '此公式暂不能绘图，编辑内容已保留。{error}'
                    ? 'This formula cannot be plotted yet; the edits were kept. {error}'
                    : source,
                fallbackToEnglish: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'y=');
      await tester.pump();
      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开数学键盘'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.textContaining('Check the formula syntax.'), findsOneWidget);
      expect(find.textContaining('表达式为空'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('MathDrawingPage - UI spacing', () {
    testWidgets(
      'formula row keeps one overflow action and gives the field room',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(_buildTestApp());
        await tester.pump();

        final action = find.byTooltip('公式操作');
        expect(action, findsOneWidget);
        expect(tester.getSize(find.byType(TextField)).width, greaterThan(180));
        expect(
          find.descendant(
            of: find
                .ancestor(
                  of: find.byType(TextField),
                  matching: find.byType(Row),
                )
                .first,
            matching: find.byTooltip('公式操作'),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('MathDrawingPage - initial expression', () {
    testWidgets('pre-populates expression when provided', (tester) async {
      await tester.pumpWidget(_buildTestApp(initialExpression: 'sin(x)'));
      await tester.pump();

      final tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.controller?.text, equals('sin(x)'));
    });
  });

  test('delayed editor cleanup does not replace a null original platform', () {
    final original = InAppWebViewPlatform.instance;
    final platform = _DelayedEditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(() => InAppWebViewPlatform.instance = original ?? platform);

    _delayedEditorPlatformRestoration(null)();

    expect(InAppWebViewPlatform.instance, same(platform));
  });
}

// Editing snapshots are asynchronous on native WebViews. Exercise the page
// with the bridge boundary rather than constructing a platform view in tests.
void editorInteractionTests() {
  testWidgets('a clean native-editor workspace allows iOS swipe Back', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(tester);
    expect(route.popGestureEnabled, isTrue);

    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    expect(route.popGestureEnabled, isFalse);
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.pumpAndSettle();
    expect(route.popGestureEnabled, isTrue);

    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    await _switchToSourceMode(tester);
    expect(route.popGestureEnabled, isTrue);

    await tester.dragFrom(const Offset(1, 300), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsOneWidget);
  });

  testWidgets('switching source mode from another row preserves iOS swipe', (
    tester,
  ) async {
    final (route, first) = await _pushNativeWorkspace(
      tester,
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
    );
    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    first.emit({'type': 'blur', 'revision': 0});
    await tester.pumpAndSettle();
    await _switchToSourceMode(tester, rowIndex: 1);

    expect(find.byType(TextField), findsNWidgets(2));
    expect(route.popGestureEnabled, isTrue);
  });

  testWidgets('a native editor without a keypad permits iOS swipe after blur', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(
      tester,
      showKeyboard: false,
    );
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);
    expect(route.popGestureEnabled, isFalse);

    editor.emit({'type': 'blur', 'revision': 0});
    await tester.pumpAndSettle();
    expect(route.popGestureEnabled, isTrue);
  });

  testWidgets('Back reads the final edit when a keypad-free editor blurs', (
    tester,
  ) async {
    final (_, editor) = await _pushNativeWorkspace(tester, showKeyboard: false);
    editor.emit({'type': 'focus', 'revision': 0});
    editor.blurSnapshot = {'revision': 0, 'edited': true, 'latex': 'x+100'};
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(find.byType(MathDrawingPage), findsOneWidget);
  });

  testWidgets('Save keeps its request while another dialog covers the editor', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(tester);
    final snapshotGate = Completer<void>();
    editor.snapshotGate = snapshotGate.future;
    await tester.tap(find.byTooltip('保存绘图'));
    await tester.pumpAndSettle();
    expect(editor.snapshotStarted.isCompleted, isTrue);

    unawaited(
      showDialog<void>(
        context: route.navigator!.context,
        builder: (context) => AlertDialog(
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close covering dialog'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    snapshotGate.complete();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '名称'), findsNothing);
    await tester.tap(find.text('Close covering dialog'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '名称'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('Back pauses when the native editor reopens during a flush', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(tester);
    await tester.tap(find.byTooltip('放大').first);
    await tester.pumpAndSettle();
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    final snapshotGate = Completer<void>();
    editor.snapshotGate = snapshotGate.future;

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(editor.snapshotStarted.isCompleted, isTrue);
    expect(find.byType(MathKeyboard), findsNothing);
    expect(await route.navigator!.maybePop(), isTrue);
    await tester.pump();
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);

    snapshotGate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(MathDrawingPage), findsOneWidget);
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(find.text('有未保存的更改'), findsNothing);
  });

  testWidgets('Back requires explicit discard when the native snapshot fails', (
    tester,
  ) async {
    final (_, editor) = await _pushNativeWorkspace(tester);
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    editor.snapshotFailure = StateError('MathLive snapshot failed');

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await _switchToSourceMode(tester);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsOneWidget);
  });

  for (final afterLoad in [false, true]) {
    testWidgets('Open reads delayed edits from the focused row '
        '${afterLoad ? 'after' : 'before'} loading', (tester) async {
      final storage = _PendingDrawingOpen();
      final controller = MathDrawingController();
      late MathWorkspaceRegionActions actions;
      final (_, first) = await _pushNativeWorkspace(
        tester,
        controller: controller,
        documentStorage: storage,
        formulaEditorBuilder: (_, content, regionActions) {
          actions = regionActions;
          return content;
        },
        formulas: const [
          FormulaEntry(id: 'a', rawExpression: 'x^2'),
          FormulaEntry(id: 'b', rawExpression: 'x^3'),
        ],
      );
      final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
      final second = platform.editors[1].controller;
      first.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      if (afterLoad) {
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        first.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
      }
      expect(storage.loadStarted, afterLoad);

      final firstCount = first.snapshotCount;
      final secondCount = second.snapshotCount;
      final gate = Completer<void>();
      second.snapshotGate = gate.future;
      if (afterLoad) {
        storage.loadResult.complete(storage.target);
      } else {
        await tester.tap(find.text('Target'));
      }
      await tester.pumpAndSettle();
      expect(first.snapshotCount, greaterThan(firstCount));
      expect(second.snapshotCount, greaterThan(secondCount));

      // MathLive has changed, but its deferred input message has not arrived.
      first.nativeSnapshot = {
        'revision': 0,
        'sequence': 2,
        'edited': true,
        'latex': 'x+100',
      };
      expect(controller.formulas.first.rawExpression, 'x^2');
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(controller.formulas.first.rawExpression, 'x+100');
      expect(first.inputPaused, isTrue);
      expect(actions.editorReady, isFalse);
      if (afterLoad) {
        await tester.tap(find.text('放弃'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(controller.formulas.single.rawExpression, '100');

        first.emit({
          'type': 'input',
          ...first.nativeSnapshot!,
          'sequence': 3,
          'latex': 'x+101',
        });
        await tester.pump();
        expect(controller.formulas.single.rawExpression, '100');
      } else {
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(storage.loadStarted, isFalse);
        expect(controller.formulas.first.rawExpression, 'x+100');
        expect(first.inputPaused, isFalse);
        expect(actions.editorReady, isTrue);
      }
    });
  }

  for (final scenario in ['new draft', 'clean after discard', 'failed retry']) {
    final afterDiscard = scenario != 'new draft';
    final failedRetry = scenario == 'failed retry';
    testWidgets(
      switch (scenario) {
        'clean after discard' =>
          'Open keeps unread discard when a clean editor mounts',
        'failed retry' =>
          'Open rechecks an editable row after its pause failed',
        _ => 'Open reads an editor mounted during the final snapshot pass',
      },
      (tester) async {
        final storage = _PendingDrawingOpen();
        final controller = MathDrawingController();
        await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          controller: controller,
          formulas: [
            for (var index = 0; index < 45; index++)
              FormulaEntry(id: 'row-$index', rawExpression: 'x+$index'),
          ],
        );
        final platform =
            InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
        final scroll = tester
            .widget<ListView>(find.byType(ListView).first)
            .controller!;

        Future<List<_DelayedEditor>> scrollTo(double offset) async {
          final previousCount = platform.editors.length;
          scroll.jumpTo(offset);
          await tester.pump();
          final created = platform.editors.sublist(previousCount);
          for (final editor in created) {
            final bridge = editor
                .controllerFromPlatform<InAppWebViewController>(
                  editor.controller,
                );
            editor.params.onWebViewCreated!(bridge);
            _completeEditorLoad(editor, bridge);
          }
          await tester.pumpAndSettle();
          return created;
        }

        final extent = scroll.position.maxScrollExtent;
        final lastEditors = await scrollTo(extent);
        expect(lastEditors, isNotEmpty);
        final gate = Completer<Map<String, Object>>();
        final finalEditor = lastEditors.last.controller;
        if (afterDiscard) {
          finalEditor.pauseFailure = StateError('MathLive pause failed');
          finalEditor.pauseFailsBeforeCapture = true;
        } else {
          finalEditor.nextPause = gate.future;
        }

        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        if (afterDiscard) {
          expect(find.text('有未保存的更改'), findsOneWidget);
          await tester.tap(find.text('放弃'));
          await tester.pumpAndSettle();
          expect(storage.loadStarted, isTrue);
          final newlyVisible = await scrollTo(extent / 2);
          final middleEditor = newlyVisible.singleWhere(
            (editor) =>
                editor.controller.lastSourceImport?.contains('"x+22"') ?? false,
          );
          final firstRead = Completer<Map<String, Object>>();
          if (failedRetry) {
            middleEditor.controller.nextPause = firstRead.future;
          } else {
            middleEditor.controller.nextSnapshot = firstRead.future;
          }
          storage.loadResult.complete(storage.target);
          await tester.pumpAndSettle();
          expect(middleEditor.controller.nextSnapshot, isNull);
          expect(middleEditor.controller.nextPause, isNull);
          expect(find.text('有未保存的更改'), findsOneWidget);
          expect(finalEditor.inputPaused, isFalse);

          if (failedRetry) {
            final secondRead = Completer<Map<String, Object>>();
            middleEditor.controller.nextSnapshot = secondRead.future;
            firstRead.complete({'revision': 1, 'edited': false});
            await tester.pumpAndSettle();
            expect(middleEditor.controller.nextSnapshot, isNull);
            finalEditor.nativeSnapshot = {
              'revision': 0,
              'sequence': 3,
              'edited': true,
              'latex': 'x+999',
            };
            finalEditor.emit({'type': 'input', ...finalEditor.nativeSnapshot!});
            finalEditor.pauseFailure = null;
            secondRead.complete({'revision': 0, 'edited': false});
            for (var frame = 0; frame < 8; frame++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            expect(find.text('有未保存的更改'), findsOneWidget);
            expect(
              controller.formulas.map((formula) => formula.rawExpression),
              contains('x+999'),
            );
            return;
          }
          middleEditor.controller.emit({'type': 'focus', 'revision': 0});
          firstRead.complete({'revision': 0, 'edited': false});
          for (var frame = 0; frame < 8; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.text('有未保存的更改'), findsNothing);
          expect(controller.formulas.single.rawExpression, '100');
          return;
        }
        expect(finalEditor.nextPause, isNull);

        final newlyVisible = await scrollTo(extent / 2);
        final middleEditor = newlyVisible.singleWhere(
          (editor) =>
              editor.controller.lastSourceImport?.contains('"x+22"') ?? false,
        );
        middleEditor.controller.nativeSnapshot = {
          'revision': 0,
          'sequence': 2,
          'edited': true,
          'latex': 'x+200',
        };
        gate.complete({'revision': 0, 'edited': false});
        await tester.pumpAndSettle();

        expect(storage.loadStarted, isFalse);
        expect(find.text('有未保存的更改'), findsOneWidget);
        expect(
          controller.formulas.map((formula) => formula.rawExpression),
          contains('x+200'),
        );
      },
    );
  }

  for (final activatedRow in [0, 1]) {
    testWidgets(
      'Open retains unread discard after the host selects paused row $activatedRow',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final controller = MathDrawingController();
        late MathWorkspaceRegionActions actions;
        final (_, first) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          controller: controller,
          formulas: const [
            FormulaEntry(id: 'a', rawExpression: 'x^2'),
            FormulaEntry(id: 'b', rawExpression: 'x^3'),
          ],
          formulaEditorBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        );
        first.emit({'type': 'focus', 'revision': 0});
        first.pauseFailure = StateError('MathLive final snapshot failed');
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        expect(find.text('有未保存的更改'), findsOneWidget);
        await tester.tap(find.text('放弃'));
        await tester.pumpAndSettle();
        expect(storage.loadStarted, isTrue);

        actions.activateFormula(activatedRow);
        storage.loadResult.complete(storage.target);
        for (var frame = 0; frame < 8; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(find.text('有未保存的更改'), findsNothing);
        expect(controller.formulas.single.rawExpression, '100');
      },
    );
  }

  testWidgets('Open reads a native editor that finishes loading mid-check', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      controller: controller,
      firstEditorLoading: true,
      formulas: const [
        FormulaEntry(id: 'a', rawExpression: 'x^2'),
        FormulaEntry(id: 'b', rawExpression: 'x^3'),
      ],
    );
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors[1].controller;
    final gate = Completer<Map<String, Object>>();
    second.nextPause = gate.future;

    Future<void> tick() async {
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.byTooltip('打开绘图'));
    await tick();
    await tester.tap(find.text('Target'));
    await tick();
    expect(second.nextPause, isNull);

    final firstEditor = platform.editors.first;
    final bridge = firstEditor.controllerFromPlatform<InAppWebViewController>(
      firstEditor.controller,
    );
    first.pauseFailure = StateError('Initial native pause failed');
    firstEditor.params.onWebViewCreated!(bridge);
    _completeEditorLoad(firstEditor, bridge);
    await tester.pumpAndSettle();
    first.pauseFailure = null;
    first.nativeSnapshot = {
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x+200',
    };
    gate.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();

    expect(storage.loadStarted, isFalse);
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(controller.formulas.first.rawExpression, 'x+200');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      tester
          .state<MathFormulaFieldState>(find.byType(MathFormulaField).first)
          .ready,
      isTrue,
    );
  });

  for (final pauseStalls in [false, true]) {
    testWidgets(
      pauseStalls
          ? 'canceling Open restores an editor with a stalled initial pause'
          : 'Open waits for a loading native editor to import its source',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final (_, first) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          firstEditorLoading: true,
          formulas: const [
            FormulaEntry(rawExpression: 'x^2'),
            FormulaEntry(rawExpression: 'x^3'),
          ],
        );
        final platform =
            InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
        final second = platform.editors[1].controller;
        final secondPause = Completer<Map<String, Object>>();
        second.nextPause = secondPause.future;

        Future<void> tick() async {
          for (var frame = 0; frame < 6; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await tester.tap(find.byTooltip('打开绘图'));
        await tick();
        await tester.tap(find.text('Target'));
        await tick();
        expect(second.nextPause, isNull);

        final firstPause = Completer<Map<String, Object>>();
        final sourceImport = Completer<void>();
        first.nextPause = firstPause.future;
        if (!pauseStalls) first.sourceImportGate = sourceImport.future;
        first.nativeSnapshot = {'revision': -1, 'edited': false};
        final firstEditor = platform.editors.first;
        final bridge = firstEditor
            .controllerFromPlatform<InAppWebViewController>(first);
        firstEditor.params.onWebViewCreated!(bridge);
        _completeEditorLoad(firstEditor, bridge);
        await tester.pump();
        expect(first.nextPause, isNull);

        if (pauseStalls) {
          await tester.tap(find.byTooltip('打开绘图'));
          await tester.pump();
          final field = tester.state<MathFormulaFieldState>(
            find.byType(MathFormulaField).first,
          );
          expect(field.ready, isFalse);
          expect(first.lastSourceImport, isNull);
          await tester.pump(const Duration(milliseconds: 1200));
          await tick();
          expect(first.lastSourceImport, isNotNull);
          expect(field.ready, isTrue);
          expect(first.inputPaused, isFalse);
          expect(storage.loadStarted, isFalse);
          firstPause.complete({'revision': -1, 'edited': false});
          secondPause.complete({'revision': 0, 'edited': false});
          return;
        }

        secondPause.complete({'revision': 0, 'edited': false});
        await tick();
        firstPause.complete({'revision': -1, 'edited': false});
        await tick();
        expect(first.lastSourceImport, isNotNull);
        expect(first.snapshotCount, 0);
        expect(find.text('有未保存的更改'), findsNothing);
        expect(storage.loadStarted, isFalse);

        first.nativeSnapshot = {'revision': 0, 'edited': false};
        sourceImport.complete();
        await tester.pumpAndSettle();
        expect(storage.loadStarted, isTrue);
      },
    );
  }

  for (final scenario in ['snapshot', 'superseded', 'failed probe']) {
    final superseded = scenario != 'snapshot';
    final failedProbe = scenario == 'failed probe';
    testWidgets(
      switch (scenario) {
        'failed probe' =>
          'a late native reply restores readiness after a stalled import',
        'superseded' =>
          'a superseded Open restores readiness after a stalled import',
        _ => 'a native snapshot restores readiness after a stalled import',
      },
      (tester) async {
        final storage = _PendingDrawingOpen();
        final (route, first) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          firstEditorLoading: true,
          formulas: const [
            FormulaEntry(rawExpression: 'x^2'),
            FormulaEntry(rawExpression: 'x'),
          ],
        );
        final platform =
            InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
        final second = platform.editors[1].controller;
        final blocked = Completer<Map<String, Object>>();
        second.nextPause = blocked.future;
        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Target'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(second.nextPause, isNull);

        final sourceImport = Completer<void>();
        first.sourceImportGate = sourceImport.future;
        if (failedProbe) {
          first.snapshotFailure = StateError('Native recovery read failed');
          first.sourceImportResult = {'revision': 0, 'edited': false};
        }
        final native = platform.editors.first;
        final bridge = native.controllerFromPlatform<InAppWebViewController>(
          first,
        );
        native.params.onWebViewCreated!(bridge);
        _completeEditorLoad(native, bridge);
        first.nativeSnapshot = {
          'revision': 0,
          'sequence': 2,
          'edited': true,
          'latex': 'x+100',
        };
        await tester.pump();
        expect(first.lastSourceImport, isNotNull);
        blocked.complete({'revision': 0, 'edited': false});
        await tester.pump();
        if (superseded) {
          await tester.tap(find.byTooltip('打开绘图'));
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.text('Target'), findsOneWidget);
          route.navigator!.pop();
          await tester.pump(const Duration(milliseconds: 500));
        }
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        if (!superseded) {
          expect(find.text('有未保存的更改'), findsOneWidget);
          await tester.tap(find.text('取消'));
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
        }
        if (failedProbe) {
          sourceImport.complete();
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          tester
              .state<MathFormulaFieldState>(find.byType(MathFormulaField).first)
              .ready,
          isTrue,
        );
        expect(storage.loadStarted, isFalse);
        if (!sourceImport.isCompleted) sourceImport.complete();
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('Open has no unread draft when native source import failed', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      firstEditorLoading: true,
    );
    editor.sourceImportFailure = StateError('MathLive source import failed');
    editor.nativeSnapshot = {
      'revision': -1,
      'edited': false,
      'pendingInput': false,
    };
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final first = platform.editors.first;
    final bridge = first.controllerFromPlatform<InAppWebViewController>(editor);
    first.params.onWebViewCreated!(bridge);
    _completeEditorLoad(first, bridge);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();

    expect(find.text('有未保存的更改'), findsNothing);
    expect(storage.loadStarted, isTrue);
  });

  testWidgets('Open protects a failed reread after focus changes rows', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      formulas: const [
        FormulaEntry(id: 'a', rawExpression: 'x^2'),
        FormulaEntry(id: 'b', rawExpression: 'x^3'),
      ],
    );
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors[1].controller;
    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();

    final sampled = Completer<Map<String, Object>>();
    first.nextSnapshot = sampled.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(first.nextSnapshot, isNull);

    second.emit({'type': 'focus', 'revision': 0});
    first.snapshotFailure = StateError('MathLive reread failed');
    sampled.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();

    expect(storage.loadStarted, isFalse);
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('a newer Open releases editors paused by a superseded read', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      formulas: const [
        FormulaEntry(id: 'a', rawExpression: 'x^2'),
        FormulaEntry(id: 'b', rawExpression: 'x^3'),
      ],
    );
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors[1].controller;
    final stalled = Completer<Map<String, Object>>();
    second.nextPause = stalled.future;

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(first.inputPaused, isTrue);
    expect(second.nextPause, isNull);

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(first.inputPaused, isFalse);
    expect(second.inputPaused, isFalse);
    expect(storage.loadStarted, isFalse);

    stalled.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();
    expect(second.inputPaused, isFalse);
    expect(storage.loadStarted, isFalse);
  });

  testWidgets('an obsolete Open blur does not hold later keypad edits', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    final blur = Completer<Map<String, Object>>();
    editor.nextBlur = blur.future;

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(editor.nextBlur, isNull);

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    editor.nextCommand = Future.value({
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x^2+100',
    });
    tester
        .widget<MathKeyboard>(find.byType(MathKeyboard))
        .onCommand('insert', '+100');
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x^2+100');
    expect(storage.loadStarted, isFalse);

    blur.complete({'revision': 0, 'sequence': 1, 'edited': false});
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x^2+100');
  });

  testWidgets('a delayed native submission cannot plot the opened drawing', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    storage.loadResult.complete(storage.target);
    final controller = MathDrawingController();
    final plots = <MathDrawingSnapshot>[];
    controller.onPlotted = plots.add;
    final (_, oldEditor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    final gate = Completer<Map<String, Object>>();
    oldEditor.nextSnapshot = gate.future;
    oldEditor.emit({'type': 'submit', 'revision': 0});
    await tester.pumpAndSettle();
    expect(oldEditor.nextSnapshot, isNull);

    controller.setFormulas(const [
      FormulaEntry(id: 'host', rawExpression: 'x+200'),
    ]);
    await tester.pump();
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final currentEditor = platform.editors.last;
    final bridge = currentEditor.controllerFromPlatform<InAppWebViewController>(
      currentEditor.controller,
    );
    currentEditor.params.onWebViewCreated!(bridge);
    _completeEditorLoad(currentEditor, bridge);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(controller.formulas.single.rawExpression, '100');

    final reportsBeforeOldRead = plots.length;
    gate.complete({'revision': 0, 'edited': false});
    await tester.pump();
    expect(plots.length, reportsBeforeOldRead);
  });

  testWidgets('Open waits for the native notation rewrite before confirming', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    final original = {
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': '1 e3',
    };
    editor.emit({'type': 'focus', 'revision': 0});
    editor.nativeSnapshot = original;
    await tester.pumpAndSettle();

    final firstPause = Completer<Map<String, Object>>();
    editor.nextPause = firstPause.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(editor.nextPause, isNull);
    const converted = r'1\times10^{3}';
    editor.nativeSnapshot = {...original, 'sequence': 3, 'latex': converted};
    firstPause.complete({...original, 'formattingDelay': 120});
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('有未保存的更改'), findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(controller.formulas.single.rawExpression, converted);
  });

  testWidgets('a retired native mode toggle cannot change the opened drawing', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
    );
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors[1].controller;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(storage.loadStarted, isTrue);

    final finalPause = Completer<Map<String, Object>>();
    second.nextPause = finalPause.future;
    storage.loadResult.complete(storage.target);
    await tester.pumpAndSettle();
    expect(first.inputPaused, isTrue);
    expect(second.nextPause, isNull);

    final obsoleteBlur = Completer<Map<String, Object>>();
    first.nextBlur = obsoleteBlur.future;
    await _switchToSourceMode(tester);
    expect(first.nextBlur, isNull);
    finalPause.complete({'revision': 0, 'edited': false});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(controller.formulas.single.rawExpression, '100');
    expect(
      tester
          .widget<MathFormulaField>(find.byType(MathFormulaField))
          .mathematical,
      isTrue,
    );
    obsoleteBlur.complete({'revision': 0, 'edited': false});
    final opened = platform.editors.last;
    final bridge = opened.controllerFromPlatform<InAppWebViewController>(
      opened.controller,
    );
    opened.params.onWebViewCreated!(bridge);
    _completeEditorLoad(opened, bridge);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MathFormulaField>(find.byType(MathFormulaField))
          .mathematical,
      isTrue,
    );
  });

  testWidgets('Open waits for a keypad edit queued behind the final snapshot', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();

    final blur = Completer<Map<String, Object>>();
    editor.nextBlur = blur.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(editor.nextBlur, isNull);

    final command = Completer<Map<String, Object>>();
    editor.nextCommand = command.future;
    tester
        .widget<MathKeyboard>(find.byType(MathKeyboard))
        .onCommand('insert', '+100');
    blur.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();

    expect(storage.loadStarted, isFalse);
    final updated = {
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x^2+100',
    };
    editor.nativeSnapshot = updated;
    command.complete(updated);
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x^2+100');
    expect(find.text('有未保存的更改'), findsOneWidget);
  });

  testWidgets('Open lets the user cancel a stalled native pause snapshot', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    final stalled = Completer<Map<String, Object>>();
    editor.nextPause = stalled.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(editor.inputPaused, isTrue);
    expect(storage.loadStarted, isFalse);

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(editor.inputPaused, isFalse);
    expect(storage.loadStarted, isFalse);
    stalled.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x^2');
  });

  testWidgets('canceling Open releases a stalled reply in the editor queue', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    late MathWorkspaceRegionActions actions;
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      formulaEditorBuilder: (_, content, regionActions) {
        actions = regionActions;
        return content;
      },
    );
    final stalled = Completer<void>();
    editor.sourceImportGate = stalled.future;
    actions.setFormulaExpression(0, 'x+100');
    editor.nativeSnapshot = {'revision': 1, 'edited': false};
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(storage.loadStarted, isFalse);

    await _switchToSourceMode(tester);
    expect(find.byType(TextField), findsOneWidget);
    stalled.complete();
    await tester.pumpAndSettle();
  });

  for (final nativeEdited in [false, true]) {
    testWidgets(
      nativeEdited
          ? 'Open preserves a native edit when a completed import reply stalls'
          : 'Open reconciles a retired import for a previously loaded row',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final controller = MathDrawingController();
        late MathWorkspaceRegionActions actions;
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          controller: controller,
          documentStorage: storage,
          formulaEditorBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        );
        final stalled = Completer<void>();
        final recovery = Completer<void>();
        editor.sourceImportGate = stalled.future;
        actions.setFormulaExpression(0, 'x+100');
        if (nativeEdited) {
          editor.nativeSnapshot = {
            'revision': 1,
            'sequence': 2,
            'edited': true,
            'latex': 'x+200',
          };
          editor.snapshotFailure = StateError(
            'Cannot confirm import by reading',
          );
        } else {
          editor.nativeSnapshot = {'revision': 0, 'edited': false};
        }
        await tester.pumpAndSettle();
        expect(editor.sourceImportCount, 2);
        editor.sourceImportGate = recovery.future;

        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 4));
        await tester.pump();
        expect(editor.sourceImportCount, 3);
        expect(editor.lastSourceImport, contains(', 1, true)'));
        final field = tester.state<MathFormulaFieldState>(
          find.byType(MathFormulaField),
        );
        expect(field.hasLoadedNativeEditor, isTrue);
        expect(field.inputPausedForOpen, isTrue);
        expect(editor.inputPaused, isTrue);

        if (nativeEdited) {
          editor.snapshotFailure = null;
          editor.sourceImportResult = editor.nativeSnapshot;
        } else {
          editor.nativeSnapshot = {'revision': 1, 'edited': false};
          editor.sourceImportResult = editor.nativeSnapshot;
        }
        recovery.complete();
        await tester.pumpAndSettle();
        expect(find.text('有未保存的更改'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          tester
              .state<MathFormulaFieldState>(find.byType(MathFormulaField))
              .ready,
          isTrue,
        );
        expect(editor.inputPaused, isFalse);
        expect(
          controller.formulas.single.rawExpression,
          nativeEdited ? 'x+200' : 'x+100',
        );
        expect(storage.loadStarted, isFalse);
        if (nativeEdited) {
          stalled.complete();
        } else {
          stalled.completeError(
            StateError('The earlier import never reached MathLive'),
          );
        }
        await tester.pumpAndSettle();
      },
    );
  }

  for (final recoveryFailed in [false, true]) {
    testWidgets(
      recoveryFailed
          ? 'a replacement source restores input after Open import recovery fails'
          : 'a replacement source resumes a released Open pause',
      (tester) async {
        late MathWorkspaceRegionActions actions;
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          formulaEditorBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        );
        final field = tester.state<MathFormulaFieldState>(
          find.byType(MathFormulaField),
        );
        final owner = Object();
        expect(await field.pauseInputForOpen(owner), isTrue);
        expect(editor.inputPaused, isTrue);

        final stalledImport = Completer<void>();
        final recovery = Completer<void>();
        editor.sourceImportGate = stalledImport.future;
        actions.setFormulaExpression(0, 'x+100');
        await tester.pumpAndSettle();
        editor.sourceImportGate = recovery.future;
        final read = field.flushSnapshot(canReadForOpen: () => true);
        await tester.pump(const Duration(seconds: 4));
        await tester.pump();
        expect(await read, isFalse);
        expect(editor.lastSourceImport, contains(', 1, true)'));
        expect(field.hasLoadedNativeEditor, isTrue);
        expect(field.inputPausedForOpen, isTrue);
        expect(editor.inputPaused, isTrue);

        field.resumeInputAfterOpen(owner);
        expect(editor.inputPaused, isTrue);
        final failure = find.text('公式编辑器加载失败，可切换到源码继续编辑。');
        if (recoveryFailed) {
          await tester.pump(const Duration(seconds: 4));
          await tester.pumpAndSettle();
          expect(field.failed, isTrue);
          expect(field.hasLoadedNativeEditor, isFalse);
        }
        actions.setFormulaExpression(0, 'x+200');
        editor.sourceImportGate = null;
        editor.nativeSnapshot = {'revision': 2, 'edited': false};
        editor.sourceImportResult = editor.nativeSnapshot;
        recovery.complete();
        stalledImport.complete();
        await tester.pumpAndSettle();

        expect(field.ready, isTrue);
        expect(field.failed, isFalse);
        expect(failure, findsNothing);
        expect(
          editor.lastSourceImport,
          contains(recoveryFailed ? '"x+200", 2, true)' : '"x+200", 2)'),
        );
        expect(field.inputPausedForOpen, isFalse);
        expect(editor.inputPaused, isFalse);
      },
    );
  }

  testWidgets('Open requires explicit discard for an unread native draft', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (route, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    editor.emit({'type': 'focus', 'revision': 0});
    editor.nativeSnapshot = {
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x+100',
    };
    editor.snapshotFailure = StateError('MathLive snapshot failed');
    await tester.pumpAndSettle();

    Future<void> selectTarget() async {
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
    }

    await selectTarget();
    expect(storage.loadStarted, isFalse);
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x^2');

    await selectTarget();
    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(storage.loadStarted, isTrue);

    unawaited(
      showDialog<void>(
        context: route.navigator!.context,
        builder: (context) => AlertDialog(
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close covering dialog'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    editor.emit({'type': 'tap', ...editor.nativeSnapshot!});
    editor.emit({'type': 'input', ...editor.nativeSnapshot!});
    storage.loadResult.complete(storage.target);
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x+100');
    await tester.tap(find.text('Close covering dialog'));
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('有未保存的更改'), findsNothing);
    expect(controller.formulas.single.rawExpression, '100');
  });

  testWidgets('Open reports a failed target load without another discard', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    late MathWorkspaceRegionActions actions;
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
      formulaEditorBuilder: (_, content, regionActions) {
        actions = regionActions;
        return content;
      },
    );
    editor.pauseFailure = StateError('MathLive could not read the draft');
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(storage.loadStarted, isTrue);

    actions.setFormulaExpression(0, 'x+200');
    editor.nativeSnapshot = {'revision': 1, 'edited': false};
    storage.loadResult.completeError(StateError('Target unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsNothing);
    expect(find.text('无法打开绘图。'), findsOneWidget);
    expect(controller.formulas.single.rawExpression, 'x+200');
  });

  for (final failure in [
    'none',
    'pause',
    'resume',
    'repeated resume',
    'resume returns null',
    'resume stalls',
  ]) {
    testWidgets(
      'canceling Open preserves a pending native paste (failure: $failure)',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final controller = MathDrawingController();
        final clipboard = Completer<String?>();
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          controller: controller,
          documentStorage: storage,
          clipboardReader: () => clipboard.future,
        );
        editor.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
        tester
            .widget<MathKeyboard>(find.byType(MathKeyboard))
            .onCommand('clipboard', 'paste');
        await tester.pumpAndSettle();

        if (failure == 'pause') {
          editor.pauseFailure = StateError('MathLive pause failed');
        }
        if (failure == 'resume') editor.resumeFailures = 1;
        if (failure == 'repeated resume') editor.resumeFailures = 2;
        if (failure == 'resume returns null') editor.resumeReturnsNull = true;
        final stalledResume = Completer<void>();
        if (failure == 'resume stalls')
          editor.nextResumeWait = stalledResume.future;

        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        expect(find.text('有未保存的更改'), findsOneWidget);
        expect(editor.inputPaused, isTrue);

        clipboard.complete('+123');
        await tester.pumpAndSettle();
        expect(controller.formulas.single.rawExpression, 'x^2');
        editor.pauseFailure = null;
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        if (failure == 'repeated resume') {
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pumpAndSettle();
        }
        if (failure == 'resume stalls') {
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
        }
        expect(storage.loadStarted, isFalse);
        expect(controller.formulas.single.rawExpression, 'x^2+123');
        stalledResume.complete();
      },
    );
  }

  for (final sourceReplaced in [false, true]) {
    testWidgets(
      sourceReplaced
          ? 'Open revalidates when a host edit replaces a pending keypad draft'
          : 'Open revalidates after a pending keypad paste returns no text',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final clipboard = Completer<String?>();
        late MathWorkspaceRegionActions actions;
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          clipboardReader: () => clipboard.future,
          formulaEditorBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
        );
        editor.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
        tester
            .widget<MathKeyboard>(find.byType(MathKeyboard))
            .onCommand('clipboard', 'paste');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        expect(find.text('有未保存的更改'), findsOneWidget);
        expect(storage.loadStarted, isFalse);

        if (sourceReplaced) {
          clipboard.complete('+123');
          await tester.pumpAndSettle();
          actions.setFormulaExpression(0, 'x+100');
          editor.nativeSnapshot = {'revision': 1, 'edited': false};
          await tester.pumpAndSettle();
          expect(storage.loadStarted, isFalse);
          expect(
            tester
                .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
                .onPressed,
            isNotNull,
          );
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
        } else {
          clipboard.complete(null);
          await tester.pumpAndSettle();
          expect(find.text('有未保存的更改'), findsNothing);
          expect(storage.loadStarted, isTrue);
        }
      },
    );
  }

  testWidgets('a delayed cut loses its target across row and mode changes', (
    tester,
  ) async {
    final clipboard = Completer<void>();
    late MathWorkspaceRegionActions actions;
    final copies = <String>[];
    final (_, first) = await _pushNativeWorkspace(
      tester,
      clipboardWriter: (text) {
        copies.add(text);
        return clipboard.future;
      },
      formulaEditorBuilder: (_, content, regionActions) {
        actions = regionActions;
        return content;
      },
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
    );
    first.cutSelectionCapture = '{"latex":"x","selection":"[[0,1]]"}';
    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    tester
        .widget<MathKeyboard>(find.byType(MathKeyboard))
        .onCommand('clipboard', 'cut');
    await tester.pumpAndSettle();
    expect(copies, ['x']);
    actions.activateFormula(1);
    await tester.pumpAndSettle();
    actions.dismissKeyboard();
    await tester.pumpAndSettle();
    await _switchToSourceMode(tester);
    clipboard.complete();
    await tester.pumpAndSettle();
    expect(first.cutDispatchCount, 0);
  });

  testWidgets('a command during source switch cannot leave a second caret', (
    tester,
  ) async {
    final (_, first) = await _pushNativeWorkspace(
      tester,
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
    );
    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    final blur = Completer<Map<String, Object>>();
    first.nextBlur = blur.future;
    await _switchToSourceMode(tester);
    tester
        .widget<MathKeyboard>(find.byType(MathKeyboard))
        .onCommand('insert', 'x');
    await tester.pump();
    blur.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();
    await _chooseFormulaAction(tester, 1, '打开数学键盘');
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(first.commandFocused, isFalse);
  });

  for (final sourceMode in [false, true]) {
    testWidgets(
      'a late paste cannot refocus a closed keypad (source mode: $sourceMode)',
      (tester) async {
        final clipboard = Completer<String?>();
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          clipboardReader: () => clipboard.future,
        );
        editor.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
        tester
            .widget<MathKeyboard>(find.byType(MathKeyboard))
            .onCommand('clipboard', 'paste');
        await tester.pumpAndSettle();
        if (sourceMode) {
          await _switchToSourceMode(tester);
        } else {
          tester
              .state<MathDrawingPageState>(find.byType(MathDrawingPage))
              .dismissKeyboard();
        }
        await tester.pumpAndSettle();
        clipboard.complete('+123');
        await tester.pumpAndSettle();
        expect(editor.nativeSnapshot?['latex'], isNot('x^2+123'));
        expect(find.byType(MathKeyboard), findsNothing);
      },
    );
  }

  for (final clipboardFirst in [false, true]) {
    testWidgets('Open drops a pending keypad paste targeting an inactive row '
        '(clipboard resolved first: $clipboardFirst)', (tester) async {
      final storage = _PendingDrawingOpen();
      final clipboard = Completer<String?>();
      late MathWorkspaceRegionActions actions;
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
        clipboardReader: () => clipboard.future,
        formulaEditorBuilder: (_, content, regionActions) {
          actions = regionActions;
          return content;
        },
        formulas: const [
          FormulaEntry(rawExpression: 'x^2'),
          FormulaEntry(rawExpression: 'x'),
        ],
      );
      editor.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();
      tester
          .widget<MathKeyboard>(find.byType(MathKeyboard))
          .onCommand('clipboard', 'paste');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      expect(find.text('有未保存的更改'), findsOneWidget);

      if (clipboardFirst) {
        clipboard.complete('+123');
        await tester.pumpAndSettle();
      }
      actions.activateFormula(1);
      await tester.pumpAndSettle();
      expect(storage.loadStarted, isTrue);
      if (!clipboardFirst) {
        clipboard.complete('+123');
        await tester.pumpAndSettle();
      }
      expect(find.text('有未保存的更改'), findsNothing);
      expect(storage.loadStarted, isTrue);
    });
  }

  for (final sourceChanged in [false, true]) {
    testWidgets(
      sourceChanged
          ? 'Open saves a native draft after a prior paste capture becomes stale'
          : 'Open starts clean when a keypad paste already lost its target',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final clipboard = Completer<String?>();
        late MathWorkspaceRegionActions actions;
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          clipboardReader: () => clipboard.future,
          formulaEditorBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
          formulas: const [
            FormulaEntry(rawExpression: 'x^2'),
            FormulaEntry(rawExpression: 'x'),
          ],
        );
        editor.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
        tester
            .widget<MathKeyboard>(find.byType(MathKeyboard))
            .onCommand('clipboard', 'paste');
        await tester.pumpAndSettle();
        if (sourceChanged) {
          editor.nativeSnapshot = {
            'revision': 0,
            'sequence': 2,
            'edited': true,
            'latex': 'x+100',
          };
        } else {
          actions.activateFormula(1);
          await tester.pumpAndSettle();
        }

        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        if (sourceChanged) {
          expect(storage.loadStarted, isFalse);
          expect(
            tester
                .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
                .onPressed,
            isNotNull,
          );
          clipboard.complete('+123');
          await tester.pumpAndSettle();
          await tester.tap(find.text('取消'));
        } else {
          expect(storage.loadStarted, isTrue);
          expect(find.text('有未保存的更改'), findsNothing);
          clipboard.complete('+123');
        }
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'canceling Open preserves a paste with a stalled native capture',
    (tester) async {
      final storage = _PendingDrawingOpen();
      final controller = MathDrawingController();
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        controller: controller,
        documentStorage: storage,
        clipboardReader: () async => '+123',
      );
      final stalled = Completer<String>();
      editor.pasteCaptureGate = stalled.future;
      editor.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();
      tester
          .widget<MathKeyboard>(find.byType(MathKeyboard))
          .onCommand('clipboard', 'paste');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(storage.loadStarted, isFalse);
      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNull,
      );

      await tester.tap(find.text('取消'));
      stalled.complete(
        '{"revision":0,"sequence":0,"latex":"x^2","selection":"[]"}',
      );
      await tester.pumpAndSettle();
      expect(controller.formulas.single.rawExpression, 'x^2+123');
    },
  );

  for (final lateCapture in [false, true]) {
    testWidgets('Open retires a pending cut whose native selection changed '
        '(late capture: $lateCapture)', (tester) async {
      final storage = _PendingDrawingOpen();
      final clipboard = Completer<void>();
      final copies = <String>[];
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
        clipboardWriter: (text) {
          copies.add(text);
          return clipboard.future;
        },
      );
      const oldSelection = '{"latex":"x","selection":"[[0,1]]"}';
      final capture = Completer<String>();
      if (lateCapture) {
        editor.cutCaptureGate = capture.future;
      } else {
        editor.cutSelectionCapture = oldSelection;
      }
      editor.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();
      tester
          .widget<MathKeyboard>(find.byType(MathKeyboard))
          .onCommand('clipboard', 'cut');
      await tester.pumpAndSettle();
      expect(copies, lateCapture ? isEmpty : ['x']);
      editor.nativeSnapshot = {
        'revision': 0,
        'edited': false,
        'sequence': 2,
        'cutSelection': {'latex': '', 'selection': '[]'},
      };

      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      if (lateCapture) {
        expect(find.text('有未保存的更改'), findsOneWidget);
        expect(storage.loadStarted, isFalse);
        capture.complete(oldSelection);
        await tester.pumpAndSettle();
      }
      expect(find.text('有未保存的更改'), findsNothing);
      expect(storage.loadStarted, isTrue);
      expect(copies, ['x']);
      clipboard.complete();
      await tester.pumpAndSettle();
      expect(editor.cutDispatchCount, 0);
    });
  }

  for (final command in ['paste', 'cut']) {
    testWidgets(
      'Open ignores a pending $command on a read-only native source',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final read = Completer<String?>();
        final write = Completer<void>();
        final copied = <String>[];
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          clipboardReader: () => read.future,
          clipboardWriter: (text) {
            copied.add(text);
            return write.future;
          },
        );
        editor.cutSelectionCapture = '{"latex":"x","selection":"[[0,1]]"}';
        editor.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
        tester
            .widget<MathKeyboard>(find.byType(MathKeyboard))
            .onCommand('clipboard', command);
        await tester.pumpAndSettle();
        editor.nativeSnapshot = {
          'revision': 0,
          'edited': false,
          'sourceReadOnly': true,
          'cutSelection': {'latex': 'x', 'selection': '[[0,1]]'},
        };

        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        expect(find.text('有未保存的更改'), findsNothing);
        expect(storage.loadStarted, isTrue);
        expect(copied, command == 'cut' ? ['x'] : isEmpty);

        read.complete('+123');
        write.complete();
        await tester.pumpAndSettle();
        expect(editor.cutDispatchCount, 0);
      },
    );
  }

  testWidgets('Save from Open refuses a failed native read after naming', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
    );
    // A first save needs an untitled workspace, including the second row.
    await tester.tap(find.byTooltip('添加公式'));
    await tester.pump();
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final row = platform.editors.last;
    final second = row.controller;
    final bridge = row.controllerFromPlatform<InAppWebViewController>(second);
    row.params.onWebViewCreated!(bridge);
    _completeEditorLoad(row, bridge);
    await tester.pumpAndSettle();
    first.nativeSnapshot = {
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x+100',
    };
    first.emit({'type': 'input', ...first.nativeSnapshot!});
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '名称'), 'Save draft');

    second.snapshotFailure = StateError('Native snapshot failed after naming');
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();

    expect(storage.saved, isEmpty);
    expect(storage.loadStarted, isFalse);
    expect(find.text('无法读取公式编辑器中的更改，请重试。'), findsOneWidget);
  });

  testWidgets('a new Open Save can replace a stalled pre-write read', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
    );
    editor.nativeSnapshot = {
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x+100',
    };
    editor.emit({'type': 'input', ...editor.nativeSnapshot!});
    await tester.pumpAndSettle();

    Future<void> requestSave(String name) async {
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '保存'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '名称'), name);
    }

    await requestSave('Obsolete save');
    final stalled = Completer<Map<String, Object>>();
    editor.nextPause = stalled.future;
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(editor.nextPause, isNull);
    expect(storage.saved, isEmpty);

    await requestSave('Current save');
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(storage.saved.map((drawing) => drawing.name), ['Current save']);
    expect(storage.loadStarted, isTrue);

    stalled.complete(editor.nativeSnapshot!);
    await tester.pumpAndSettle();
    expect(storage.saved.map((drawing) => drawing.name), ['Current save']);
  });

  for (final scenario in ['pause', 'source import', 'source import chain']) {
    final stalledSource = scenario != 'pause';
    final queuedSource = scenario == 'source import chain';
    testWidgets('Back can cancel an Open Save stalled before writing '
        '($scenario)', (tester) async {
      final storage = _PendingDrawingOpen();
      late MathWorkspaceRegionActions actions;
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        showKeyboard: false,
        documentStorage: storage,
        formulaEditorBuilder: (_, content, regionActions) {
          actions = regionActions;
          return content;
        },
      );
      editor.nativeSnapshot = {
        'revision': 0,
        'sequence': 2,
        'edited': true,
        'latex': 'x+100',
      };
      editor.emit({'type': 'input', ...editor.nativeSnapshot!});
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '保存'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '名称'),
        'Obsolete save',
      );
      final stalled = Completer<Map<String, Object>>();
      final sourceImport = Completer<void>();
      final priorImport = Completer<void>();
      if (stalledSource) {
        editor.sourceImportGate = queuedSource
            ? priorImport.future
            : sourceImport.future;
        actions.setFormulaExpression(0, 'x+200');
        if (queuedSource) {
          await tester.pumpAndSettle();
          actions.setFormulaExpression(0, 'x+300');
          editor.sourceImportGate = sourceImport.future;
        }
        editor.nativeSnapshot = {
          'revision': queuedSource ? 2 : 1,
          'edited': false,
        };
      } else {
        editor.nextPause = stalled.future;
      }
      await tester.tap(find.text('继续'));
      await tester.pumpAndSettle();
      expect(editor.nextPause, isNull);
      if (queuedSource) {
        priorImport.complete();
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      if (stalledSource) {
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
      }
      expect(find.text('离开绘图前，如何处理当前更改？'), findsOneWidget);
      expect(storage.saved, isEmpty);
      await tester.tap(find.text('取消'));
      sourceImport.complete();
      stalled.complete(editor.nativeSnapshot!);
      await tester.pumpAndSettle();
      expect(find.byType(MathDrawingPage), findsOneWidget);
      expect(storage.saved, isEmpty);
      expect(storage.loadStarted, isFalse);
    });
  }

  testWidgets('Open can save a source that superseded a pending keypad paste', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final clipboard = Completer<String?>();
    late MathWorkspaceRegionActions actions;
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      clipboardReader: () => clipboard.future,
      formulaEditorBuilder: (_, content, regionActions) {
        actions = regionActions;
        return content;
      },
    );
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    tester
        .widget<MathKeyboard>(find.byType(MathKeyboard))
        .onCommand('clipboard', 'paste');
    await tester.pumpAndSettle();

    actions.setFormulaExpression(0, 'x+200');
    editor.nativeSnapshot = {'revision': 1, 'edited': false};
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();

    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('取消'));
    clipboard.complete(null);
    await tester.pumpAndSettle();
  });

  testWidgets('an Open-triggered blur read failure leaves MathLive usable', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      showKeyboard: false,
      documentStorage: storage,
    );
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    editor.blurSnapshot = {'revision': 0, 'edited': false};
    editor.beforeBlurSnapshot = (type) {
      editor.emit({'type': type, 'revision': 0, 'edited': false});
      editor.snapshotFailure = StateError('MathLive snapshot failed');
    };

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);

    editor.snapshotFailure = null;
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      tester.state<MathFormulaFieldState>(find.byType(MathFormulaField)).ready,
      isTrue,
    );
    expect(storage.loadStarted, isFalse);
  });

  testWidgets('a delayed Open blur cannot disable a still-active native row', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      showKeyboard: false,
      documentStorage: storage,
      formulas: const [
        FormulaEntry(id: 'a', rawExpression: 'x^2'),
        FormulaEntry(id: 'b', rawExpression: 'x^3'),
      ],
    );
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors[1].controller;
    second.emit({'type': 'focus', 'revision': 0});
    second.blurSnapshot = {'revision': 1, 'edited': false};
    late String blurType;
    second.beforeBlurSnapshot = (type) => blurType = type;
    await tester.pumpAndSettle();

    final gate = Completer<Map<String, Object>>();
    first.nextPause = gate.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(first.nextPause, isNull);

    second.snapshotFailure = StateError('MathLive snapshot failed');
    second.emit({'type': blurType, 'revision': 0, 'edited': false});
    gate.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);

    second.snapshotFailure = null;
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      tester
          .state<MathFormulaFieldState>(find.byType(MathFormulaField).last)
          .ready,
      isTrue,
    );
    expect(storage.loadStarted, isFalse);
  });

  testWidgets('Open protects a failed pause across a switch to source mode', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
    );
    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    final pause = Completer<void>();
    first.nextPauseBeforeCapture = pause.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(first.nextPauseBeforeCapture, isNull);
    expect(first.inputPaused, isFalse);

    first.emit({'type': 'focus', 'revision': 0});
    first.nativeSnapshot = {
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x+100',
    };
    await _switchToSourceMode(tester, rowIndex: 1);
    first.pauseFailsBeforeCapture = true;
    first.pauseFailure = StateError('MathLive pause failed');
    first.snapshotFailure = StateError('MathLive snapshot failed');
    pause.complete();
    await tester.pumpAndSettle();

    expect(storage.loadStarted, isFalse);
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
  });

  for (final pauseFails in [false, true]) {
    testWidgets('Open protects pending native input in source mode when '
        'the pause read ${pauseFails ? 'fails' : 'succeeds'}', (tester) async {
      final storage = _PendingDrawingOpen();
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
        formulas: const [
          FormulaEntry(rawExpression: 'x^2'),
          FormulaEntry(rawExpression: 'x'),
        ],
      );
      editor.nativeSnapshot = {
        'revision': 0,
        'edited': false,
        'pendingInput': true,
      };
      if (pauseFails) {
        editor.pauseFailure = StateError('MathLive pause snapshot failed');
      }
      await _switchToSourceMode(tester, rowIndex: 1);
      expect(find.byType(TextField), findsNWidgets(2));

      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();

      expect(storage.loadStarted, isFalse);
      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNull,
      );

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      editor.nativeSnapshot = {'revision': 0, 'edited': false};
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();

      expect(find.text('有未保存的更改'), findsNothing);
      expect(storage.loadStarted, isTrue);
    });
  }

  for (final sourceReplaced in [false, true]) {
    testWidgets(
      sourceReplaced
          ? 'Open rechecks earlier native input superseded during another read'
          : 'Open rechecks native input that settled during a paused read',
      (tester) async {
        final storage = _PendingDrawingOpen();
        late MathWorkspaceRegionActions actions;
        final (_, first) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          formulaEditorBuilder: (_, content, regionActions) {
            actions = regionActions;
            return content;
          },
          formulas: const [
            FormulaEntry(rawExpression: 'x^2'),
            FormulaEntry(rawExpression: 'x'),
          ],
        );
        final platform =
            InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
        final second = platform.editors[1].controller;
        first.nativeSnapshot = {
          'revision': 0,
          'edited': false,
          'pendingInput': true,
        };
        final stalled = Completer<Map<String, Object>>();
        second.nextPause = stalled.future;

        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        expect(second.nextPause, isNull);
        expect(storage.loadStarted, isFalse);

        if (sourceReplaced) actions.setFormulaExpression(0, 'x+100');
        first.nativeSnapshot = {
          'revision': sourceReplaced ? 1 : 0,
          'edited': false,
        };
        stalled.complete({'revision': 0, 'edited': false});
        await tester.pumpAndSettle();
        if (sourceReplaced) {
          expect(storage.loadStarted, isFalse);
          expect(find.text('有未保存的更改'), findsOneWidget);
          expect(
            tester
                .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
                .onPressed,
            isNotNull,
          );
        } else {
          expect(find.text('有未保存的更改'), findsNothing);
          expect(storage.loadStarted, isTrue);
        }
      },
    );
  }

  testWidgets('Open notices earlier native input settling during a retry', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, first) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
    );
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors[1].controller;
    const pending = {
      'revision': 0,
      'edited': false,
      'pendingInput': true,
      'inputVersion': 1,
    };
    const clear = {
      'revision': 0,
      'edited': false,
      'pendingInput': false,
      'inputVersion': 2,
    };
    first.nativeSnapshot = pending;
    second.nativeSnapshot = pending;
    final secondRead = Completer<Map<String, Object>>();
    second.nextPause = secondRead.future;

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(second.nextPause, isNull);

    final secondRetry = Completer<Map<String, Object>>();
    second.nextPause = secondRetry.future;
    secondRead.complete(pending);
    await tester.pumpAndSettle();
    expect(second.nextPause, isNull);
    first.nativeSnapshot = clear;
    first.emit({'type': 'native-input-settled', ...clear});
    first.emit({'type': 'selection', ...pending});
    second.nativeSnapshot = clear;
    secondRetry.complete(clear);
    await tester.pumpAndSettle();

    expect(find.text('有未保存的更改'), findsNothing);
    expect(storage.loadStarted, isTrue);
  });

  testWidgets('Open keeps a paused snapshot when the paste retry fails', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
    );
    final firstPause = Completer<Map<String, Object>>();
    editor.nextPause = firstPause.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(editor.nextPause, isNull);
    editor.pauseFailure = StateError('Native follow-up read failed');
    editor.nativeSnapshot = {
      'revision': 0,
      'edited': false,
      'inputVersion': 1,
      'pendingInput': true,
    };
    firstPause.complete(editor.nativeSnapshot!);
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(editor.inputPaused, isTrue);

    editor.nativeSnapshot = {
      'revision': 0,
      'edited': false,
      'inputVersion': 2,
      'pendingInput': false,
    };
    editor.emit({'type': 'native-input-settled', ...editor.nativeSnapshot!});
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsNothing);
    expect(storage.loadStarted, isTrue);
  });

  testWidgets('Open treats native composition as a deferred pause', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    editor.nativeSnapshot = {
      'revision': 0,
      'edited': false,
      'inputVersion': 1,
      'pendingInput': true,
      'openPaused': false,
    };
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    final state = tester.state<MathFormulaFieldState>(
      find.byType(MathFormulaField),
    );
    expect(state.hasConfirmedInputPause, isFalse);

    editor.nativeSnapshot = {
      'revision': 0,
      'sequence': 3,
      'edited': true,
      'latex': 'x+100',
      'inputVersion': 2,
      'pendingInput': false,
      'openPaused': true,
    };
    editor.emit({'type': 'native-input-settled', ...editor.nativeSnapshot!});
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x+100');
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(storage.loadStarted, isFalse);
  });

  testWidgets(
    'Open rereads a deferred pause after native composition settles',
    (tester) async {
      final storage = _PendingDrawingOpen();
      final controller = MathDrawingController();
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        controller: controller,
        documentStorage: storage,
      );
      final deferred = Completer<Map<String, Object>>();
      editor.nextPause = deferred.future;
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      expect(editor.nextPause, isNull);

      editor.nativeSnapshot = {
        'revision': 0,
        'sequence': 3,
        'edited': true,
        'latex': 'x+100',
        'inputVersion': 2,
        'pendingInput': false,
        'openPaused': true,
      };
      editor.emit({'type': 'native-input-settled', ...editor.nativeSnapshot!});
      deferred.complete({
        'revision': 0,
        'sequence': 0,
        'edited': false,
        'inputVersion': 1,
        'pendingInput': true,
        'openPaused': false,
      });
      await tester.pumpAndSettle();

      expect(controller.formulas.single.rawExpression, 'x+100');
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNotNull,
      );
      expect(storage.loadStarted, isFalse);
    },
  );

  for (final edited in [false, true]) {
    testWidgets('Open reconciles pending input after both pause reads fail '
        '(edited: $edited)', (tester) async {
      final storage = _PendingDrawingOpen();
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
      );
      editor.nativeSnapshot = {
        'revision': 0,
        'edited': false,
        'inputVersion': 1,
        'pendingInput': true,
      };
      editor.pauseFailure = StateError('Native pause reads failed');
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNull,
      );

      editor.nativeSnapshot = {
        'revision': 0,
        'sequence': 2,
        'inputVersion': 2,
        'edited': edited,
        'latex': edited ? 'x+100' : 'x^2',
        'pendingInput': false,
        'openPaused': true,
        'openPauseToken': editor.activePauseToken!,
      };
      editor.emit({'type': 'native-input-settled', ...editor.nativeSnapshot!});
      await tester.pumpAndSettle();

      if (edited) {
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
              .onPressed,
          isNotNull,
        );
        expect(storage.loadStarted, isFalse);
      } else {
        expect(find.text('有未保存的更改'), findsNothing);
        expect(storage.loadStarted, isTrue);
      }
    });
  }

  testWidgets(
    'Open waits for formatting after an earlier native input settles',
    (tester) async {
      final storage = _PendingDrawingOpen();
      final controller = MathDrawingController();
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        controller: controller,
        documentStorage: storage,
      );
      editor.nativeSnapshot = {
        'revision': 0,
        'edited': false,
        'inputVersion': 1,
        'pendingInput': true,
      };
      editor.pauseFailure = StateError('Native pause reads failed');
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();

      final stillFormatting = {
        'revision': 0,
        'edited': false,
        'inputVersion': 2,
        'pendingInput': false,
        'formattingDelay': 80,
        'openPaused': true,
        'openPauseToken': editor.activePauseToken!,
      };
      editor.nativeSnapshot = stillFormatting;
      editor.emit({'type': 'native-input-settled', ...stillFormatting});
      await tester.pumpAndSettle();
      expect(storage.loadStarted, isFalse);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNull,
      );

      editor.nativeSnapshot = {
        ...stillFormatting,
        'inputVersion': 3,
        'sequence': 2,
        'formattingDelay': 0,
        'edited': true,
        'latex': r'1\times10^{3}',
      };
      editor.emit({'type': 'native-input-settled', ...editor.nativeSnapshot!});
      await tester.pumpAndSettle();
      expect(controller.formulas.single.rawExpression, r'1\times10^{3}');
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNotNull,
      );
      expect(storage.loadStarted, isFalse);
    },
  );

  for (final scenario in ['clean', 'dirty', 'failed read']) {
    testWidgets('Open revalidates a visible pending-input prompt ($scenario)', (
      tester,
    ) async {
      final storage = _PendingDrawingOpen();
      final (_, first) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
        formulas: const [
          FormulaEntry(rawExpression: 'x^2'),
          FormulaEntry(rawExpression: 'x'),
        ],
      );
      if (scenario == 'failed read') {
        final platform =
            InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
        platform.editors[1].controller.pauseFailure = StateError(
          'Snapshot failed',
        );
      }
      first.nativeSnapshot = {
        'revision': 0,
        'inputVersion': 1,
        'pendingInput': true,
        'edited': scenario == 'dirty',
        'latex': scenario == 'dirty' ? 'x+100' : 'x^2',
      };
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(TextButton, '保存');
      expect(tester.widget<TextButton>(save).onPressed, isNull);

      first.nativeSnapshot = {
        ...first.nativeSnapshot!,
        'inputVersion': 2,
        'pendingInput': false,
      };
      first.emit({'type': 'native-input-settled', ...first.nativeSnapshot!});
      await tester.pumpAndSettle();

      if (scenario == 'clean') {
        expect(save, findsNothing);
        expect(storage.loadStarted, isTrue);
      } else {
        expect(save, findsOneWidget);
        expect(
          tester.widget<TextButton>(save).onPressed,
          scenario == 'failed read' ? isNull : isNotNull,
        );
        expect(storage.loadStarted, isFalse);
      }
    });
  }

  for (final draft in [
    'pending input',
    'a failed read',
    'a focused failed read',
  ]) {
    testWidgets('Open rechecks when the host replaces a native editor with '
        '$draft', (tester) async {
      final storage = _PendingDrawingOpen();
      final showNativeEditor = ValueNotifier(true);
      addTearDown(showNativeEditor.dispose);
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
        showNativeEditor: showNativeEditor,
      );
      if (draft == 'a focused failed read') {
        editor.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
        editor.snapshotFailure = StateError(
          'MathLive blur and snapshot failed',
        );
      }
      if (draft != 'pending input') {
        editor.pauseFailure = StateError('MathLive snapshot failed');
      } else {
        editor.nativeSnapshot = {
          'revision': 0,
          'inputVersion': 1,
          'pendingInput': true,
          'edited': false,
        };
      }
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      expect(find.text('有未保存的更改'), findsOneWidget);

      showNativeEditor.value = false;
      await tester.pumpAndSettle();
      expect(storage.loadStarted, isTrue);
      expect(find.text('有未保存的更改'), findsNothing);
    });
  }

  for (final hostEdit in [false, true]) {
    testWidgets('Open can save a ${hostEdit ? 'host' : 'source'} edit that '
        'replaced an unread draft', (tester) async {
      final storage = _PendingDrawingOpen();
      late MathWorkspaceRegionActions actions;
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
        formulaEditorBuilder: (_, content, regionActions) {
          actions = regionActions;
          return content;
        },
      );
      editor.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();
      editor.snapshotFailure = StateError('MathLive snapshot failed');

      await _switchToSourceMode(tester);
      if (hostEdit) {
        actions.setFormulaExpression(0, 'x+100');
      } else {
        await tester.enterText(find.byType(TextField).first, 'x+100');
      }
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();

      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNotNull,
      );
    });
  }

  testWidgets('Open retries a snapshot superseded by a host source edit', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    late MathWorkspaceRegionActions actions;
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      documentStorage: storage,
      formulaEditorBuilder: (_, content, regionActions) {
        actions = regionActions;
        return content;
      },
    );
    final stale = Completer<Map<String, Object>>();
    editor.nextPause = stale.future;
    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(editor.nextPause, isNull);

    actions.setFormulaExpression(0, 'x+100');
    editor.nativeSnapshot = {'revision': 1, 'edited': false};
    await tester.pumpAndSettle();
    stale.complete({'revision': 0, 'edited': false});
    await tester.pumpAndSettle();

    expect(storage.loadStarted, isFalse);
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNotNull,
    );
  });

  for (final pendingPaste in [false, true]) {
    testWidgets(
      pendingPaste
          ? 'Back protects a pending paste on a paused row while Open waits'
          : 'Back protects the unread row while Open checks another row',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final (_, first) = await _pushNativeWorkspace(
          tester,
          documentStorage: storage,
          showKeyboard: false,
          formulas: const [
            FormulaEntry(rawExpression: 'x^2'),
            FormulaEntry(rawExpression: 'x'),
          ],
        );
        final platform =
            InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
        final second = platform.editors[1].controller;
        final heldPause = Completer<Map<String, Object>>();
        second.nextPause = heldPause.future;
        first.emit({'type': 'focus', 'revision': 0});
        await tester.pumpAndSettle();
        if (pendingPaste) {
          first.nextPause = Future.value({
            'revision': 0,
            'edited': false,
            'pendingInput': true,
          });
        } else {
          first.pauseFailsBeforeCapture = true;
          first.pauseFailure = StateError('MathLive could not pause');
        }
        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        expect(second.nextPause, isNull);
        expect(first.inputPaused, pendingPaste);

        if (pendingPaste) {
          first.nativeSnapshot = {
            'revision': 0,
            'edited': false,
            'pendingInput': true,
          };
        } else {
          first.emit({'type': 'focus', 'revision': 0});
          first.nativeSnapshot = {
            'revision': 0,
            'edited': true,
            'latex': 'x+200',
          };
          first.snapshotFailure = StateError(
            'MathLive could not read the draft',
          );
        }
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(MathDrawingPage), findsOneWidget);
        expect(find.text('有未保存的更改'), findsOneWidget);
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
              .onPressed,
          isNull,
        );
        heldPause.complete({'revision': 0, 'edited': false});
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(storage.loadStarted, isFalse);
      },
    );
  }

  testWidgets(
    'a superseded Open cannot clear the current unread native draft',
    (tester) async {
      final storage = _PendingDrawingOpen();
      final (_, editor) = await _pushNativeWorkspace(
        tester,
        documentStorage: storage,
        showKeyboard: false,
      );
      final obsolete = Completer<Map<String, Object>>();
      editor.nextSnapshot = obsolete.future;
      Future<void> selectTarget() async {
        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
      }

      await selectTarget();
      expect(editor.nextSnapshot, isNull);
      editor.pauseFailsBeforeCapture = true;
      editor.pauseFailure = StateError('MathLive could not pause');
      await selectTarget();
      expect(find.text('有未保存的更改'), findsOneWidget);

      editor.snapshotFailure = StateError('MathLive could not read the draft');
      obsolete.complete({'revision': 0, 'edited': false});
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(MathDrawingPage), findsOneWidget);
      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(storage.loadStarted, isFalse);
    },
  );

  for (final composing in [false, true]) {
    testWidgets(
      composing
          ? 'Open honors one composition discard after a nested route closes'
          : 'Open lets the user close a nested route after unread discard',
      (tester) async {
        final storage = _PendingDrawingOpen();
        final controller = MathDrawingController();
        final nested = GlobalKey<NavigatorState>();
        final (_, editor) = await _pushNativeWorkspace(
          tester,
          controller: controller,
          documentStorage: storage,
          nested: nested,
        );
        if (composing) {
          editor.nativeSnapshot = {
            'revision': 0,
            'edited': false,
            'inputVersion': 1,
            'pendingInput': true,
            'openPaused': false,
          };
        } else {
          editor.pauseFailure = StateError('Native pause snapshot failed');
        }
        await tester.tap(find.byTooltip('打开绘图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Target'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('放弃'));
        await tester.pumpAndSettle();
        expect(storage.loadStarted, isTrue);

        unawaited(
          nested.currentState!.push(
            MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close nested route'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (composing) {
          editor.nativeSnapshot = {
            'revision': 0,
            'sequence': 2,
            'edited': true,
            'latex': 'x+200',
            'inputVersion': 2,
            'pendingInput': false,
            'openPaused': true,
            'openPauseToken': editor.activePauseToken!,
          };
          editor.emit({
            'type': 'native-input-settled',
            ...editor.nativeSnapshot!,
          });
          await tester.pumpAndSettle();
        }
        storage.loadResult.complete(storage.target);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Close nested route'), warnIfMissed: false);
        for (var frame = 0; frame < 8; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Close nested route'), findsNothing);
        expect(find.text('有未保存的更改'), findsNothing);
        expect(controller.formulas.single.rawExpression, '100');
      },
    );
  }

  testWidgets(
    'Open rechecks an unpaused draft after post-discard route cover',
    (tester) async {
      final storage = _PendingDrawingOpen();
      final controller = MathDrawingController();
      final (route, editor) = await _pushNativeWorkspace(
        tester,
        controller: controller,
        documentStorage: storage,
      );
      await tester.tap(find.byTooltip('打开绘图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      expect(storage.loadStarted, isTrue);

      editor.pauseFailsBeforeCapture = true;
      editor.pauseFailure = StateError('MathLive could not pause');
      storage.loadResult.complete(storage.target);
      await tester.pumpAndSettle();
      expect(editor.inputPaused, isFalse);
      expect(find.text('有未保存的更改'), findsOneWidget);

      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '放弃'))
          .onPressed!();
      unawaited(
        showDialog<void>(
          context: route.navigator!.context,
          builder: (context) => AlertDialog(
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  editor.nativeSnapshot = {
                    'revision': 0,
                    'sequence': 2,
                    'edited': true,
                    'latex': 'x+200',
                  };
                  editor.emit({'type': 'input', ...editor.nativeSnapshot!});
                },
                child: const Text('Close host overlay'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close host overlay'));
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.formulas.single.rawExpression, 'x+200');
      expect(find.text('有未保存的更改'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('Open honors discard after a failed final read and late input', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
    );
    editor.emit({'type': 'focus', 'revision': 0});
    editor.pauseFailure = StateError('MathLive final snapshot failed');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(storage.loadStarted, isTrue);

    editor.emit({
      'type': 'input',
      'revision': 0,
      'sequence': 2,
      'edited': true,
      'latex': 'x+100',
    });
    storage.loadResult.complete(storage.target);
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('有未保存的更改'), findsNothing);
    expect(controller.formulas.single.rawExpression, '100');
  });

  testWidgets('Open rechecks a host expression edit after unread discard', (
    tester,
  ) async {
    final storage = _PendingDrawingOpen();
    final controller = MathDrawingController();
    late MathWorkspaceRegionActions actions;
    final (_, editor) = await _pushNativeWorkspace(
      tester,
      controller: controller,
      documentStorage: storage,
      formulaEditorBuilder: (_, content, regionActions) {
        actions = regionActions;
        return content;
      },
    );
    editor.emit({'type': 'focus', 'revision': 0});
    editor.snapshotFailure = StateError('MathLive snapshot failed');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开绘图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(storage.loadStarted, isTrue);

    actions.setFormulaExpression(0, 'x+200');
    editor.snapshotFailure = null;
    storage.loadResult.complete(storage.target);
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.formulas.single.rawExpression, 'x+200');
  });

  testWidgets('explicit source edits can replace an unread native draft', (
    tester,
  ) async {
    final (_, editor) = await _pushNativeWorkspace(tester);
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    editor.snapshotFailure = StateError('MathLive snapshot failed');
    await _switchToSourceMode(tester);
    await tester.enterText(find.byType(TextField).first, 'x+100');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('deleting the active row keeps another unread editor protected', (
    tester,
  ) async {
    final (_, first) = await _pushNativeWorkspace(
      tester,
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
      formulaEditorBuilder: _testDeleteActions,
    );
    await tester.tap(find.byTooltip('添加公式'));
    await tester.pump();
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors.last;
    final bridge = second.controllerFromPlatform<InAppWebViewController>(
      second.controller,
    );
    second.params.onWebViewCreated!(bridge);
    _completeEditorLoad(second, bridge);
    await tester.pumpAndSettle();

    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    second.controller.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    first.snapshotFailure = StateError('first row snapshot failed');

    await tester.tap(find.byTooltip('测试删除公式 3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'a tap bridge event reopens the keyboard after dismissal without a new focus event',
    (tester) async {
      final platform = await _delayedEditors(tester, rows: 1);
      final editor = platform.activeEditors.single.controller;
      editor.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('收起数学键盘'));
      await tester.tap(find.byTooltip('收起数学键盘'));
      await tester.pumpAndSettle();

      editor.emit({'type': 'tap', 'revision': 0});
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('activating a lower math row keeps it visible', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          initialMathematicalMode: true,
          options: MathWorkspaceOptions(
            canvas2DActionsBuilder: _testDeleteActions,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (var i = 1; i < 6; i++) {
      await tester.tap(find.byTooltip('添加公式'));
      await tester.pumpAndSettle();
    }

    final lastField = find.byType(MathFormulaField).last;
    await tester.ensureVisible(lastField);
    await tester.pumpAndSettle();
    await tester.tap(lastField);
    await tester.pumpAndSettle();

    final formulaViewport = tester.getRect(find.byType(ListView).first);
    final lastRow = tester.getRect(lastField);
    expect(lastRow.top, greaterThanOrEqualTo(formulaViewport.top));
    expect(lastRow.bottom, lessThanOrEqualTo(formulaViewport.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unsupported syntax warning stays visible in the fixed math row',
    (tester) async {
      final platform = await _delayedEditors(tester, rows: 1);
      final editor = platform.activeEditors.single.controller;
      final row = find.byType(MathFormulaField).first;
      final rowHeight = tester.getSize(row).height;

      editor.emit({
        'type': 'selection',
        'revision': 0,
        'sequence': 1,
        'errors': ['unexpected-command'],
      });
      await tester.pumpAndSettle();

      expect(find.text('暂不支持此语法，请切换源码'), findsOneWidget);
      expect(tester.getSize(row).height, closeTo(rowHeight, 0.01));
      expect(rowHeight, closeTo(48, 0.01));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending deletion keeps a later confirmation tied to its formula',
    (tester) async {
      final platform = await _delayedEditors(tester, rows: 3);
      final fields = tester
          .stateList<MathFormulaFieldState>(find.byType(MathFormulaField))
          .toList();
      final gate = Completer<void>();
      platform.activeEditors.first.controller.snapshotGate = gate.future;
      await tester.tap(find.byTooltip('测试删除公式 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('测试删除公式 3'));
      await tester.pumpAndSettle();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MathFormulaField), findsNWidgets(2));
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.state<MathFormulaFieldState>(find.byType(MathFormulaField)),
        same(fields[1]),
      );
    },
  );

  testWidgets('plot uses the view selected while editor flush is pending', (
    tester,
  ) async {
    final controller = MathDrawingController();
    final plotted = <MathDrawingSnapshot>[];
    controller.onPlotted = plotted.add;
    final platform = await _delayedEditors(
      tester,
      rows: 2,
      controller: controller,
    );
    final field = tester.state<MathFormulaFieldState>(
      find.byType(MathFormulaField).first,
    );
    field.acceptSnapshot({
      'revision': field.revision,
      'latex': 'A*x',
      'edited': true,
    });
    await tester.pump();

    final gate = Completer<void>();
    platform.activeEditors.first.controller.snapshotGate = gate.future;
    tester
        .widget<MathFormulaField>(find.byType(MathFormulaField).first)
        .onSubmitted();
    await tester.pump();
    expect(
      platform.activeEditors.first.controller.snapshotStarted.isCompleted,
      isTrue,
    );

    final snapshot = controller.snapshot!;
    controller.restore(
      MathDrawingSnapshot(
        formulas: snapshot.formulas,
        parameters: snapshot.parameters,
        activeView: ViewMode.mode3D,
        activeTool: snapshot.activeTool,
        viewport2D: snapshot.viewport2D,
        camera3D: snapshot.camera3D,
        projection3D: snapshot.projection3D,
        scene3D: snapshot.scene3D,
      ),
    );
    expect(controller.activeView, ViewMode.mode3D);
    await tester.pump();

    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(plotted, hasLength(1));
    expect(plotted.single.activeView, ViewMode.mode3D);
    expect(controller.activeView, ViewMode.mode3D);
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('concurrent pending deletions retain the final formula', (
    tester,
  ) async {
    final platform = await _delayedEditors(tester, rows: 2);
    final gate = Completer<void>();
    platform.activeEditors.first.controller.snapshotGate = gate.future;
    await tester.tap(find.byTooltip('测试删除公式 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('测试删除公式 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(MathFormulaField), findsOneWidget);
  });

  testWidgets('short narrow screens keep the canvas and keyboard scrollable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          initialMathematicalMode: true,
          options: MathWorkspaceOptions(
            canvas2DActionsBuilder: _testDeleteActions,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(MathFormulaField));
    await tester.pump();
    await tester.tap(find.byTooltip('全部符号分类'));
    await tester.pumpAndSettle();
    final matrices = find.text('矩阵').last;
    await tester.ensureVisible(matrices);
    await tester.tap(matrices);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byTooltip('收起数学键盘'));
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.pump();
  });
  testWidgets('math keyboard follows row identity across deletion and tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          initialMathematicalMode: true,
          options: MathWorkspaceOptions(
            canvas2DActionsBuilder: _testDeleteActions,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    final fields = tester
        .stateList<MathFormulaFieldState>(find.byType(MathFormulaField))
        .toList();
    fields[1].acceptSnapshot({
      'revision': fields[1].revision,
      'latex': r'\frac{x}{2}',
      'edited': true,
    });
    await tester.pump();
    final secondFormula = find.byType(MathFormulaField).last;
    await tester.ensureVisible(secondFormula);
    await tester.tap(secondFormula);
    await tester.pump();
    await tester.tap(find.byTooltip('测试删除公式 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(
      tester.state<MathFormulaFieldState>(find.byType(MathFormulaField)),
      same(fields[1]),
    );
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到 LaTeX 源码输入'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      r'\frac{x}{2}',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('fallback math keyboard supports insertion', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          initialMathematicalMode: true,
          options: MathWorkspaceOptions(
            canvas2DActionsBuilder: _testDeleteActions,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pump();

    await tester.tap(find.byTooltip('7'));
    await tester.pump();
    expect(
      tester
          .widget<MathFormulaField>(find.byType(MathFormulaField).first)
          .controller
          .text,
      '7',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('stalled MathLive load falls back to keyboard editing', (
    tester,
  ) async {
    final previousTargetPlatform =
        foundation.debugDefaultTargetPlatformOverride;
    foundation.debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final platform = await _unloadedEditorPage(tester);
      final native = platform.editors.single;
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.params.onWebViewCreated!(controller);

      await tester.tap(find.text('Activate loading formula'));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(MathFormulaField).first,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 10));
      expect(
        find.descendant(
          of: find.byType(MathFormulaField).first,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(find.text('Editor ready: true'), findsOneWidget);
      expect(find.text('Structured: false'), findsOneWidget);

      await tester.tap(find.text('Insert loading formula'));
      await tester.pump();
      expect(find.text('Loading formula: x+'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      foundation.debugDefaultTargetPlatformOverride = previousTargetPlatform;
    }
  });

  testWidgets(
    'MathLive main-frame load failure falls back to keyboard editing',
    (tester) async {
      final previousTargetPlatform =
          foundation.debugDefaultTargetPlatformOverride;
      foundation.debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final platform = await _unloadedEditorPage(tester);
        final native = platform.editors.single;
        final controller = native
            .controllerFromPlatform<InAppWebViewController>(native.controller);
        native.params.onWebViewCreated!(controller);

        await tester.tap(find.text('Activate loading formula'));
        await tester.pump();
        native.params.onReceivedError!(
          controller,
          WebResourceRequest(isForMainFrame: true, url: WebUri('about:blank')),
          WebResourceError(
            description: 'network error',
            type: WebResourceErrorType.CANNOT_CONNECT_TO_HOST,
          ),
        );
        await tester.pump();

        expect(
          find.descendant(
            of: find.byType(MathFormulaField).first,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );
        expect(find.text('Editor ready: true'), findsOneWidget);
        expect(find.text('Structured: false'), findsOneWidget);

        await tester.tap(find.text('Insert loading formula'));
        await tester.pump();
        expect(find.text('Loading formula: x+'), findsOneWidget);
        await tester.tap(find.byTooltip('保存绘图'));
        await tester.pumpAndSettle();
        expect(find.text('名称'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        foundation.debugDefaultTargetPlatformOverride = previousTargetPlatform;
      }
    },
  );
}

void _completeEditorLoad(_DelayedEditor editor, InAppWebViewController bridge) {
  editor.params.onLoadStop!(bridge, null);
  // The real MathLive page reports readiness after mounting its editor.
  editor.controller.emit({'type': 'ready', 'revision': -1});
}

Future<_DelayedEditorPlatform> _unloadedEditorPage(WidgetTester tester) async {
  final original = InAppWebViewPlatform.instance;
  final platform = _DelayedEditorPlatform();
  InAppWebViewPlatform.instance = platform;
  addTearDown(
    () => InAppWebViewPlatform.instance = original ?? _DelayedEditorPlatform(),
  );

  await tester.pumpWidget(
    MaterialApp(
      home: MathDrawingPage(
        initialExpression: 'x',
        initialMathematicalMode: true,
        options: MathWorkspaceOptions(
          formulaEditorBuilder: (context, defaultContent, actions) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              defaultContent,
              TextButton(
                onPressed: () => actions.activateFormula(0),
                child: const Text('Activate loading formula'),
              ),
            ],
          ),
          keyboardBuilder: (context, _, actions) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Loading formula: ${actions.formulaExpression(0)}'),
              Text('Editor ready: ${actions.editorReady}'),
              Text('Structured: ${actions.supportsStructuredEditing}'),
              TextButton(
                onPressed: () => actions.sendEditorCommand('insert', '+'),
                child: const Text('Insert loading formula'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  platform.activeEditors = platform.editors;
  return platform;
}

Future<(MaterialPageRoute<void>, _DelayedEditorController)>
_pushNativeWorkspace(
  WidgetTester tester, {
  bool showKeyboard = true,
  ValueNotifier<bool>? showNativeEditor,
  GlobalKey<NavigatorState>? nested,
  bool firstEditorLoading = false,
  List<FormulaEntry>? formulas,
  MathDrawingController? controller,
  MathDrawingStorage documentStorage = const MathDrawingStorage(),
  MathWorkspaceRegionBuilder? formulaEditorBuilder,
  Future<String?> Function()? clipboardReader,
  Future<void> Function(String)? clipboardWriter,
  MathWorkspacePresentation presentation = const MathWorkspacePresentation(),
}) async {
  final previousPlatform = InAppWebViewPlatform.instance;
  final platform = _DelayedEditorPlatform();
  InAppWebViewPlatform.instance = platform;
  addTearDown(_delayedEditorPlatformRestoration(previousPlatform));

  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      theme: ThemeData(platform: TargetPlatform.iOS),
      home: nested == null
          ? const Scaffold(body: Text('Files'))
          : Navigator(
              key: nested,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Files')),
              ),
            ),
    ),
  );
  Widget workspace(bool showWebView) => MathDrawingPage(
    initialExpression: 'x^2',
    initialShowWebView: showWebView,
    controller: controller,
    documentStorage: documentStorage,
    initialDocument: formulas == null
        ? null
        : MathDrawingDocument(
            name: 'Drawing',
            drawing: MathDrawingSnapshot(
              formulas: formulas,
              parameters: const {},
              activeView: ViewMode.mode2D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
            ),
          ),
    initialMathematicalMode: true,
    options: MathWorkspaceOptions(
      showKeyboard: showKeyboard,
      formulaEditorBuilder: formulaEditorBuilder,
      clipboardReader: clipboardReader,
      clipboardWriter: clipboardWriter,
      presentation: presentation,
    ),
  );
  final route = MaterialPageRoute<void>(
    builder: (_) => showNativeEditor == null
        ? workspace(true)
        : ValueListenableBuilder<bool>(
            valueListenable: showNativeEditor,
            builder: (_, showWebView, _) => workspace(showWebView),
          ),
  );
  unawaited((nested ?? navigator).currentState!.push(route));
  await tester.pump();
  for (final editor in platform.editors.skip(firstEditorLoading ? 1 : 0)) {
    final bridge = editor.controllerFromPlatform<InAppWebViewController>(
      editor.controller,
    );
    editor.params.onWebViewCreated!(bridge);
    _completeEditorLoad(editor, bridge);
  }
  if (firstEditorLoading) {
    await tester.pump(const Duration(milliseconds: 400));
  } else {
    await tester.pumpAndSettle();
  }
  return (route, platform.editors.first.controller);
}

Future<_DelayedEditorPlatform> _delayedEditors(
  WidgetTester tester, {
  required int rows,
  MathDrawingController? controller,
}) async {
  final original = InAppWebViewPlatform.instance;
  final platform = _DelayedEditorPlatform();
  InAppWebViewPlatform.instance = platform;
  addTearDown(_delayedEditorPlatformRestoration(original));
  await tester.pumpWidget(
    MaterialApp(
      home: MathDrawingPage(
        controller: controller,
        initialMathematicalMode: true,
        options: const MathWorkspaceOptions(
          formulaEditorBuilder: _testDeleteActions,
        ),
      ),
    ),
  );
  for (var i = 1; i < rows; i++) {
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
  }
  platform.activeEditors = platform.editors.sublist(
    platform.editors.length - rows,
  );
  for (final native in platform.activeEditors) {
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    _completeEditorLoad(native, controller);
  }
  await tester.pumpAndSettle();
  return platform;
}

VoidCallback _delayedEditorPlatformRestoration(
  InAppWebViewPlatform? original,
) => () {
  // The platform interface rejects null assignments; don't create a fresh
  // fixture platform when no platform was registered before this test.
  if (original != null) InAppWebViewPlatform.instance = original;
};

class _DelayedEditorPlatform extends InAppWebViewPlatform {
  final editors = <_DelayedEditor>[];
  late final List<_DelayedEditor> activeEditors;
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) {
    final editor = _DelayedEditor(params);
    editors.add(editor);
    return editor;
  }
}

class _DelayedEditor extends PlatformInAppWebViewWidget {
  final controller = _DelayedEditorController();
  _DelayedEditor(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox();
  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;
  @override
  void dispose() {}
}

class _DelayedEditorController extends PlatformInAppWebViewController {
  Future<void>? snapshotGate;
  Future<void>? sourceImportGate;
  Future<String>? pasteCaptureGate;
  Future<String>? cutCaptureGate;
  String? cutSelectionCapture;
  int cutDispatchCount = 0;
  Object? sourceImportFailure;
  Map<String, Object>? sourceImportResult;
  Future<void>? nextResumeWait;
  Object? snapshotFailure;
  Object? pauseFailure;
  bool pauseFailsBeforeCapture = false;
  int resumeFailures = 0;
  bool resumeReturnsNull = false;
  int snapshotCount = 0;
  bool commandFocused = false;
  int activationCount = 0;
  int sourceImportCount = 0;
  String? lastSourceImport;
  bool inputPaused = false;
  int? activePauseToken;
  Map<String, Object>? nativeSnapshot;
  Map<String, Object>? blurSnapshot;
  ValueChanged<String>? beforeBlurSnapshot;
  Future<Map<String, Object>>? nextSnapshot;
  Future<Map<String, Object>>? nextBlur;
  Future<void>? nextPauseBeforeCapture;
  Future<Map<String, Object>>? nextPause;
  Future<Map<String, Object>>? nextCommand;
  final snapshotStarted = Completer<void>();
  JavaScriptHandlerCallback? _handler;
  _DelayedEditorController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 0),
      );

  void emit(Map<String, dynamic> message) {
    _handler?.call([message]);
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    if (source.contains("stroomMath.activate()")) activationCount++;
    if (source.contains('stroomMath.setSource(')) {
      sourceImportCount++;
      lastSourceImport = source;
      if (sourceImportGate case final gate?) await gate;
      if (sourceImportFailure case final failure?) throw failure;
      if (sourceImportResult case final result?) return result;
    }
    if (source.contains('stroomMath.pauseInput(')) {
      final token = RegExp(r'pauseInput\((\d+),').firstMatch(source);
      if (token != null) activePauseToken = int.parse(token.group(1)!);
      if (nextPauseBeforeCapture case final gate?) {
        nextPauseBeforeCapture = null;
        await gate;
      }
      if (pauseFailsBeforeCapture && pauseFailure != null) throw pauseFailure!;
      inputPaused = true;
      if (nextPause case final result?) {
        nextPause = null;
        return result;
      }
      if (pauseFailure case final failure?) throw failure;
    }
    if (source.contains('stroomMath.resumeInput(')) {
      if (nextResumeWait case final wait?) {
        nextResumeWait = null;
        await wait;
      }
      if (resumeReturnsNull) {
        resumeReturnsNull = false;
        return null;
      }
      if (resumeFailures > 0) {
        resumeFailures--;
        throw StateError('MathLive resume failed');
      }
      inputPaused = false;
      return true;
    }
    if (source.contains('stroomMath.hasOpenPause(')) return inputPaused;
    if (source.contains('stroomMath.blur(')) {
      commandFocused = false;
      beforeBlurSnapshot?.call(
        source.contains('stroomMath.blur(true)') ? 'open-blur' : 'blur',
      );
      if (nextBlur case final result?) {
        nextBlur = null;
        return result;
      }
      if (blurSnapshot case final snapshot?) return snapshot;
      if (snapshotFailure case final failure?) throw failure;
      return nativeSnapshot ?? {'revision': 0, 'edited': false};
    }
    if (source.contains('stroomMath.snapshot()') ||
        RegExp(r'pauseInput\(\d+, true\)').hasMatch(source)) {
      snapshotCount++;
      if (!snapshotStarted.isCompleted) snapshotStarted.complete();
      if (nextSnapshot case final result?) {
        nextSnapshot = null;
        return result;
      }
      await snapshotGate;
      if (snapshotFailure case final failure?) throw failure;
      return nativeSnapshot ?? {'revision': 0, 'edited': false};
    }
    if (source.contains('stroomMath.capturePaste()')) {
      if (pasteCaptureGate case final gate?) return gate;
      return '{"revision":0,"sequence":0,"latex":"x^2","selection":"[]"}';
    }
    if (source.contains('stroomMath.cutSelection()')) {
      if (cutCaptureGate case final gate?) return gate;
      return cutSelectionCapture;
    }
    if (source.contains('stroomMath.deleteSelection(')) cutDispatchCount++;
    if (source.contains('stroomMath.pasteIfUnchanged(')) {
      if (!inputPaused) {
        nativeSnapshot = {
          'revision': 0,
          'sequence': 2,
          'edited': true,
          'latex': 'x^2+123',
        };
      }
      return nativeSnapshot ?? {'revision': 0, 'edited': false};
    }
    if (source.contains('stroomMath.command(')) {
      commandFocused = true;
      final result = nextCommand;
      nextCommand = null;
      return result;
    }
    return null;
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {
    _handler = callback;
  }

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _PendingDrawingOpen extends MathDrawingStorage {
  final saved = <MathDrawingDocument>[];
  bool loadStarted = false;
  final loadResult = Completer<MathDrawingDocument?>();
  final target = MathDrawingDocument(
    name: 'Target',
    drawing: MathDrawingSnapshot(
      formulas: const [FormulaEntry(id: 'target', rawExpression: '100')],
      parameters: const {},
      activeView: ViewMode.mode2D,
      activeTool: ConstructionTool.move,
      viewport2D: Viewport.defaultViewport(),
      camera3D: const Camera3D(),
      projection3D: ProjectionType.parallel,
      scene3D: const [],
    ),
  );

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    saved.add(document);
  }

  @override
  Future<List<String>> listNames() async => ['Target'];

  @override
  Future<MathDrawingDocument?> load(String name) {
    loadStarted = true;
    return loadResult.future;
  }
}
