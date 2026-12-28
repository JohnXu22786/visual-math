import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';

Future<void> _selectCategory(WidgetTester tester, String category) async {
  await tester.ensureVisible(find.byTooltip('全部符号分类'));
  await tester.tap(find.byTooltip('全部符号分类'));
  await tester.pumpAndSettle();
  final panel = find.byType(AlertDialog);
  final item = find.descendant(of: panel, matching: find.text(category));
  final list = find
      .descendant(of: panel, matching: find.byType(Scrollable))
      .last;
  await tester.scrollUntilVisible(item, 80, scrollable: list);
  await tester.pumpAndSettle();
  await tester.tap(item.last);
  await tester.pumpAndSettle();
}

Future<void> _pumpKeyboard(
  WidgetTester tester,
  List<String> commands, {
  double width = 320,
  double height = 400,
  bool enabled = true,
  bool persistenceEnabled = true,
  String preferenceNamespace = '',
  VoidCallback? onDismiss,
  VoidCallback? onCancel,
  VoidCallback? onPlot,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: width,
            height: height,
            child: MathKeyboard(
              activeLabel: '公式 1',
              enabled: enabled,
              persistenceEnabled: persistenceEnabled,
              preferenceNamespace: preferenceNamespace,
              onDismiss: onDismiss ?? () {},
              onCancel: onCancel ?? () {},
              onPlot: onPlot ?? () {},
              onCommand: (kind, value) async => commands.add('$kind:$value'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('grid follows touch and snaps back without typing', (
    tester,
  ) async {
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);
    final key = find.byTooltip('7');
    final origin = tester.getCenter(key);
    final drag = await tester.startGesture(origin);
    await drag.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(tester.getCenter(key.first).dx, closeTo(origin.dx - 40, 1));
    expect(tester.getCenter(key.last).dx, closeTo(origin.dx + 280, 1));
    await tester.pump(const Duration(milliseconds: 200));
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(key), origin);
    expect(find.text('1/2'), findsOneWidget);
    final reverse = await tester.startGesture(origin);
    await reverse.moveBy(const Offset(80, 0));
    await tester.pump();
    expect(
      tester.getCenter(key).dx,
      inExclusiveRange(origin.dx, origin.dx + 80),
    );
    await reverse.moveBy(const Offset(-200, 0));
    await tester.pump();
    expect(tester.getCenter(key.first).dx, closeTo(origin.dx - 120, 1));
    await reverse.cancel();
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    // Interrupt a jump over page two and return to the grid still on screen.
    await tester.tap(find.text('字母'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.dragFrom(origin, const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(commands, isEmpty);
  });

  testWidgets('grid follows mouse and settles on the next page', (
    tester,
  ) async {
    await _pumpKeyboard(tester, [], width: 700);
    final key = find.byTooltip('7');
    final origin = tester.getCenter(key);
    final drag = await tester.startGesture(
      origin,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-200, 0));
    await tester.pump();
    expect(tester.getCenter(key.first).dx, closeTo(origin.dx - 200, 1));
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(tester.getCenter(key), origin);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(origin);
    await pad.panZoomUpdate(origin, pan: const Offset(200, 0));
    await tester.pump();
    expect(tester.getCenter(key.first).dx, closeTo(origin.dx + 200, 1));
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
  });

  testWidgets('short quick flick advances the grid', (tester) async {
    await _pumpKeyboard(tester, []);
    final drag = await tester.startGesture(
      tester.getCenter(find.byTooltip('7')),
    );
    for (var i = 1; i <= 3; i++) {
      await drag.moveBy(
        const Offset(-12, 0),
        timeStamp: Duration(milliseconds: i * 12),
      );
    }
    await drag.up(timeStamp: const Duration(milliseconds: 36));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
  });

  testWidgets('keyboard resolves category, description, and plot labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 420,
            child: MathKeyboard(
              activeLabel: 'Endpoint',
              enabled: true,
              onDismiss: () {},
              onCancel: () {},
              onPlot: () {},
              onCommand: (_, _) async {},
              plotLabel: 'Plot',
              labelResolver: (source) => 'en:$source',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Plot'), findsOneWidget);
    expect(find.byTooltip('en:收起数学键盘'), findsOneWidget);
    await tester.tap(find.byTooltip('en:全部符号分类'));
    await tester.pumpAndSettle();
    expect(find.text('en:常用'), findsNWidgets(2));
    expect(find.text('en:四则运算、分数、根式与下标'), findsOneWidget);
  });

  testWidgets('keyboard semantics localizes the location label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 420,
            child: MathKeyboard(
              activeLabel: 'Formula',
              location: '公式',
              enabled: true,
              persistenceEnabled: false,
              onDismiss: () {},
              onCancel: () {},
              onPlot: () {},
              onCommand: (_, _) async {},
              labelResolver: (source) => 'en:$source',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Formula · en:公式'), findsOneWidget);
    expect(find.bySemanticsLabel('Formula · 公式'), findsNothing);
    semantics.dispose();
  });

  testWidgets('numeric keyboard scrolls to its keys on a short screen', (
    tester,
  ) async {
    final inserts = <String>[];
    var backspaces = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 150,
            child: MathNumericKeyboard(
              activeLabel: '参数',
              onInsert: (text, {cursorFromEnd}) => inserts.add(text),
              onBackspace: () => backspaces++,
              onMoveCaret: (_) {},
              onDismiss: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('7'));
    await tester.scrollUntilVisible(
      find.byTooltip('⌫'),
      60,
      scrollable: find.descendant(
        of: find.byType(MathNumericKeyboard),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byTooltip('⌫'));
    expect(inserts, ['7']);
    expect(backspaces, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('common first page swaps the operator and function columns', (
    tester,
  ) async {
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);

    final arithmetic = [
      find.byTooltip('加法'),
      find.byTooltip('减法'),
      find.byTooltip('乘法'),
      find.byTooltip('除法'),
    ];
    final operatorRects = arithmetic.map(tester.getRect).toList();
    expect(operatorRects.map((rect) => rect.left).toSet(), hasLength(1));
    for (var index = 1; index < operatorRects.length; index++) {
      expect(
        operatorRects[index].top,
        greaterThan(operatorRects[index - 1].top),
      );
    }

    final fraction = tester.getRect(find.byTooltip('分数：选区放入分子'));
    final power = tester.getRect(find.byTooltip('幂：进入指数'));
    final root = tester.getRect(find.byTooltip(r'\sqrt{x}'));
    final parentheses = tester.getRect(find.byTooltip(r'\left(x\right)'));
    final functionRects = [fraction, power, root, parentheses];
    expect(functionRects.map((rect) => rect.left).toSet(), hasLength(1));
    expect(functionRects.first.left, lessThan(operatorRects.first.left));
    for (var index = 0; index < functionRects.length; index++) {
      expect(functionRects[index].top, operatorRects[index].top);
    }

    final equals = tester.getRect(find.byTooltip('等于'));
    expect(equals.top, operatorRects.last.top);
    expect(
      equals.left,
      closeTo((operatorRects.first.left + functionRects.first.left) / 2, 1),
    );
    expect(
      tester.getRect(find.byTooltip('7')).left,
      greaterThan(operatorRects.first.left),
    );
    expect(find.text('1/2'), findsOneWidget);

    await _selectCategory(tester, '微积分');
    expect(find.text('1/2'), findsOneWidget);
    expect(find.byTooltip(r'\nabla'), findsNothing);
    await tester.drag(find.byTooltip(r'\sum'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(find.byTooltip(r'\nabla'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pager remains visible and bounded on one-page categories', (
    tester,
  ) async {
    await _pumpKeyboard(tester, []);
    final firstPagePrevious = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('上一页'),
        matching: find.byType(IconButton),
      ),
    );
    expect(firstPagePrevious.onPressed, isNull);
    await _selectCategory(tester, '字母');

    expect(find.text('1/1'), findsOneWidget);
    IconButton pagerButton(String label) => tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(label),
        matching: find.byType(IconButton),
      ),
    );
    final previous = pagerButton('上一页');
    final next = pagerButton('下一页');
    expect(previous.onPressed, isNotNull);
    expect(next.onPressed, isNotNull);

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('q'), findsNothing);
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(find.text('1/1'), findsOneWidget);
    expect(find.byTooltip('q'), findsOneWidget);
    await _selectCategory(tester, '样式');
    while (pagerButton('下一页').onPressed != null) {
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
    }
    expect(pagerButton('下一页').onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pager crosses categories with an animated horizontal swipe', (
    tester,
  ) async {
    await _pumpKeyboard(tester, []);
    await _selectCategory(tester, '字母');

    await tester.drag(find.byTooltip('q'), const Offset(100, 0));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('2/2'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 60));
    FractionalTranslation transitionFor(String key) => tester
        .widgetList<FractionalTranslation>(find.byType(FractionalTranslation))
        .singleWhere(
          (transition) =>
              transition.child is KeyedSubtree &&
              (transition.child as KeyedSubtree).key == ValueKey(key),
        );
    final incoming = transitionFor('常用-1');
    final outgoing = transitionFor('字母-0');
    expect(incoming.translation.dx, lessThan(0));
    expect(outgoing.translation.dx, greaterThan(0));
    await tester.pumpAndSettle();
    expect(find.byTooltip('乘法（点号）'), findsOneWidget);
    final previous = tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('上一页'),
        matching: find.byType(IconButton),
      ),
    );
    expect(previous.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('forward page changes animate outgoing and incoming apart', (
    tester,
  ) async {
    await _pumpKeyboard(tester, []);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    FractionalTranslation transitionFor(String key) => tester
        .widgetList<FractionalTranslation>(find.byType(FractionalTranslation))
        .singleWhere(
          (transition) =>
              transition.child is KeyedSubtree &&
              (transition.child as KeyedSubtree).key == ValueKey(key),
        );
    final incoming = transitionFor('常用-1');
    final outgoing = transitionFor('常用-0');
    expect(incoming.translation.dx, greaterThan(0));
    expect(outgoing.translation.dx, lessThan(0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reselecting a multi-page category animates backward to page one',
    (tester) async {
      await _pumpKeyboard(tester, []);
      await _selectCategory(tester, '希腊字母');
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2/2'), findsOneWidget);

      final activeCategory = find.ancestor(
        of: find.text('希腊字母'),
        matching: find.byType(ChoiceChip),
      );
      await tester.tap(activeCategory);
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.text('1/2'), findsOneWidget);
      final incoming = tester
          .widgetList<FractionalTranslation>(find.byType(FractionalTranslation))
          .singleWhere(
            (transition) =>
                transition.child is KeyedSubtree &&
                (transition.child as KeyedSubtree).key ==
                    const ValueKey('希腊字母-0'),
          );
      expect(incoming.translation.dx, lessThan(0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard host height stays fixed while pages and categories change',
    (tester) async {
      await _pumpKeyboard(tester, [], height: 360);
      final keyboard = find.byType(MathKeyboard);
      final initialHeight = tester.getSize(keyboard).height;

      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(tester.getSize(keyboard).height, initialHeight);
      await _selectCategory(tester, '希腊字母');
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(tester.getSize(keyboard).height, initialHeight);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pagination gaps stay balanced when the system keyboard covers safe area',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(bottom: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetViewInsets);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 430,
                height: 400,
                child: MathKeyboard(
                  activeLabel: '公式 1',
                  persistenceEnabled: false,
                  onDismiss: () {},
                  onCancel: () {},
                  onPlot: () {},
                  onCommand: (_, _) async {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final keyboard = tester.getRect(find.byType(MathKeyboard));
      final lastKeyRow = tester.getRect(
        find
            .ancestor(of: find.byTooltip('⌫'), matching: find.byType(Row))
            .first,
      );
      final pagination = tester.getRect(
        find
            .ancestor(
              of: find.byTooltip('上一页'),
              matching: find.byWidgetPredicate(
                (widget) => widget is SizedBox && widget.height == 44,
              ),
            )
            .first,
      );
      final gapAbovePagination = pagination.top - lastKeyRow.bottom;
      final gapBelowPagination = keyboard.bottom - pagination.bottom;

      expect(gapAbovePagination, closeTo(gapBelowPagination, 1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('category order is merged, draggable, selected, and persisted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'math_keyboard_category_order_v1': ['函数', 'missing-category', '常用', '函数'],
    });
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);
    await tester.pumpAndSettle();

    List<String> chipOrder() => tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .map((chip) => (chip.label as Text).data!)
        .toList();

    expect(chipOrder().take(3), ['函数', '常用', '字母']);
    await tester.tap(find.byTooltip('全部符号分类'));
    await tester.pumpAndSettle();
    final dialogRect = tester.getRect(find.byType(AlertDialog));
    final screenCenter = tester.getCenter(find.byType(Scaffold));
    expect(dialogRect.center.dx, closeTo(screenCenter.dx, 1));
    expect(dialogRect.center.dy, closeTo(screenCenter.dy, 1));
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('category-row-常用')))
          .selected,
      isTrue,
    );

    await tester.drag(
      find.byKey(const ValueKey('category-order-handle-函数')),
      const Offset(0, 120),
    );
    await tester.pumpAndSettle();
    final preferences = await SharedPreferences.getInstance();
    final savedOrder = preferences.getStringList(
      'math_keyboard_category_order_v1',
    )!;
    expect(savedOrder, hasLength(14));
    expect(savedOrder.toSet(), hasLength(14));
    expect(savedOrder, isNot(contains('missing-category')));
    expect(savedOrder.first, isNot('函数'));

    await tester.tap(find.text('常用').last);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await _pumpKeyboard(tester, commands);
    await tester.pumpAndSettle();
    expect(chipOrder(), savedOrder);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'category order uses the workspace namespace and can be disabled',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'visual_math.first.math_keyboard_category_order_v1': ['函数'],
        'visual_math.second.math_keyboard_category_order_v1': ['字母'],
      });
      final commands = <String>[];
      await _pumpKeyboard(tester, commands, preferenceNamespace: 'second');
      await tester.pumpAndSettle();
      final chipOrder = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .map((chip) => (chip.label as Text).data!)
          .toList();
      expect(chipOrder.first, '字母');

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpKeyboard(
        tester,
        commands,
        preferenceNamespace: 'isolated',
        persistenceEnabled: false,
      );
      await tester.tap(find.byTooltip('全部符号分类'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('category-order-handle-常用')),
        const Offset(0, 100),
      );
      await tester.pumpAndSettle();
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.getStringList(
          'visual_math.isolated.math_keyboard_category_order_v1',
        ),
        isNull,
      );
    },
  );

  testWidgets('category order reloads when its namespace changes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math.first.math_keyboard_category_order_v1': ['函数'],
      'visual_math.second.math_keyboard_category_order_v1': ['字母'],
    });
    final commands = <String>[];

    List<String> chipOrder() => tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .map((chip) => (chip.label as Text).data!)
        .toList();
    List<String> dialogOrder() => tester
        .widgetList<ListTile>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(ListTile),
          ),
        )
        .map((tile) => (tile.title as Text).data!)
        .toList();

    await _pumpKeyboard(tester, commands, preferenceNamespace: 'first');
    await tester.pumpAndSettle();
    expect(chipOrder().first, '函数');

    await tester.tap(find.byTooltip('全部符号分类'));
    await tester.pumpAndSettle();
    expect(dialogOrder().first, '函数');

    await _pumpKeyboard(tester, commands, preferenceNamespace: 'second');
    await tester.pumpAndSettle();
    expect(dialogOrder().first, '字母');
    await tester.drag(
      find.byKey(const ValueKey('category-order-handle-字母')),
      const Offset(0, 120),
    );
    await tester.pumpAndSettle();

    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getStringList(
        'visual_math.first.math_keyboard_category_order_v1',
      ),
      ['函数'],
    );
    final secondOrder = preferences.getStringList(
      'visual_math.second.math_keyboard_category_order_v1',
    )!;
    expect(secondOrder, hasLength(14));
    expect(secondOrder.first, isNot('函数'));
    expect(secondOrder.first, isNot('字母'));
  });

  testWidgets('reordering keeps the selected category visible in the strip', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'math_keyboard_category_order_v1': [
        '字母',
        '指数/对数',
        '函数',
        '常量',
        '括号/区间',
        '关系',
        '希腊字母',
        '希腊变体',
        '微积分',
        '集合/逻辑',
        '矩阵',
        '箭头',
        '样式',
        '常用',
      ],
    });
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('全部符号分类'));
    await tester.pumpAndSettle();
    final panel = find.byType(AlertDialog);
    final selectedRow = find.byKey(const ValueKey('category-row-常用'));
    final list = find
        .descendant(of: panel, matching: find.byType(Scrollable))
        .last;
    await tester.scrollUntilVisible(selectedRow, 80, scrollable: list);
    await tester.drag(
      find.byKey(const ValueKey('category-order-handle-常用')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();

    final chip = find
        .ancestor(of: find.text('常用').first, matching: find.byType(ChoiceChip))
        .first;
    final chipRect = tester.getRect(chip);
    final keyboard = tester.getRect(find.byType(MathKeyboard));
    expect(chipRect.left, greaterThanOrEqualTo(keyboard.left));
    expect(chipRect.right, lessThanOrEqualTo(keyboard.right - 44));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'category order dialog keeps its actions reachable on short screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 260);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final commands = <String>[];
      await _pumpKeyboard(tester, commands, width: 320, height: 130);
      await tester.tap(find.byTooltip('全部符号分类'));
      await tester.pumpAndSettle();

      final dialog = tester.getRect(find.byType(AlertDialog));
      final done = tester.getRect(find.text('完成'));
      expect(dialog.top, greaterThanOrEqualTo(0));
      expect(dialog.bottom, lessThanOrEqualTo(tester.view.physicalSize.height));
      expect(done.bottom, lessThanOrEqualTo(tester.view.physicalSize.height));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large set operators retain bound and operand template slots', (
    tester,
  ) async {
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);
    await _selectCategory(tester, '集合/逻辑');
    await tester.drag(find.byTooltip(r'\in'), const Offset(-100, 0));
    await tester.pumpAndSettle();

    for (final symbol in [r'\bigcup', r'\bigcap', r'\coprod']) {
      await tester.tap(find.byTooltip(symbol));
    }

    expect(commands, [
      r'insert:\bigcup_{#?}^{#?}#0',
      r'insert:\bigcap_{#?}^{#?}#0',
      r'insert:\coprod_{#?}^{#?}#0',
    ]);
  });

  testWidgets(
    'inverse keys use a-prefix names and insert parser-compatible LaTeX',
    (tester) async {
      final commands = <String>[];
      await _pumpKeyboard(tester, commands);
      await _selectCategory(tester, '函数');

      expect(
        {
          for (final input in mathUnaryInputs.where(
            (input) => ['asin', 'acos', 'atan'].contains(input.name),
          ))
            input.name: input.label,
        },
        {
          'asin': r'\operatorname{asin}',
          'acos': r'\operatorname{acos}',
          'atan': r'\operatorname{atan}',
        },
      );
      for (final label in ['asin（角度用弧度）', 'acos（角度用弧度）', 'atan（角度用弧度）']) {
        expect(find.byTooltip(label), findsOneWidget);
      }

      final inverseSine = find.byTooltip('asin（角度用弧度）');
      expect(inverseSine, findsOneWidget);
      await tester.tap(inverseSine);
      expect(commands, [r'insert:\arcsin\left(#0\right)']);

      await tester.drag(find.byTooltip('sin（角度用弧度）'), const Offset(-100, 0));
      await tester.pumpAndSettle();
      await tester.drag(find.byTooltip('sqrt'), const Offset(-100, 0));
      await tester.pumpAndSettle();
      for (final label in [
        'acot（公式排版）',
        'asec（公式排版）',
        'acsc（公式排版）',
        'asinh（公式排版）',
        'acosh（公式排版）',
        'atanh（公式排版）',
      ]) {
        expect(find.byTooltip(label), findsOneWidget);
      }
    },
  );

  testWidgets('special function keys insert supported scalar templates', (
    tester,
  ) async {
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);
    await _selectCategory(tester, '函数');

    for (final key in [r'\min', r'\max', r'\gcd', r'\arg', r'\Re', r'\Im']) {
      var finder = find.byTooltip(key);
      for (var page = 0; page < 4 && finder.evaluate().isEmpty; page++) {
        await tester.tap(find.byTooltip('下一页'));
        await tester.pumpAndSettle();
        finder = find.byTooltip(key);
      }
      expect(finder, findsOneWidget, reason: key);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    expect(commands, [
      r'insert:\min\left(#0,#?\right)',
      r'insert:\max\left(#0,#?\right)',
      r'insert:\gcd\left(#0,#?\right)',
      r'insert:\arg\left(#0\right)',
      r'insert:\Re\left(#0\right)',
      r'insert:\Im\left(#0\right)',
    ]);
    expect(find.byTooltip(r'\det'), findsNothing);
  });

  testWidgets('parenthesis keys insert individual literal delimiters', (
    tester,
  ) async {
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);
    await _selectCategory(tester, '括号/区间');

    final left = find.byTooltip('左圆括号');
    final right = find.byTooltip('右圆括号');
    expect(find.text('1/2'), findsOneWidget);
    expect(left, findsOneWidget);
    expect(right, findsOneWidget);
    expect(find.byTooltip(r'\left(x\right)'), findsOneWidget);

    await tester.tap(left);
    await tester.tap(right);
    expect(commands, ['insert:(', 'insert:)']);
  });

  for (final width in [320.0, 390.0]) {
    testWidgets(
      'Latin QWERTY shows all letters at $width with persistent Shift and pinned navigation',
      (tester) async {
        final commands = <String>[];
        await _pumpKeyboard(tester, commands, width: width);
        await _selectCategory(tester, '字母');
        final keyboard = tester.getRect(find.byType(MathKeyboard));
        final navigation = tester.getRect(find.byTooltip('光标右移'));
        final rowTops = <double>[];
        for (final row in ['qwertyuiop', 'asdfghjkl', 'zxcvbnm']) {
          final rects = [
            for (final letter in row.split(''))
              tester.getRect(find.byTooltip(letter)),
          ];
          rowTops.add(rects.first.top);
          for (var index = 0; index < rects.length; index++) {
            final rect = rects[index];
            expect(rect.top, rects.first.top);
            expect(rect.height, 44);
            expect(rect.left, greaterThanOrEqualTo(keyboard.left));
            expect(rect.right, lessThanOrEqualTo(keyboard.right));
            expect(navigation.bottom, lessThanOrEqualTo(rect.top));
            if (index > 0)
              expect(rect.left, greaterThan(rects[index - 1].right));
            await tester.tap(find.byTooltip(row[index]));
          }
        }
        expect(rowTops[0], lessThan(rowTops[1]));
        expect(rowTops[1], lessThan(rowTops[2]));
        expect(commands, [
          for (final letter in 'qwertyuiopasdfghjklzxcvbnm'.split(''))
            'insert:$letter',
        ]);
        commands.clear();
        final shift = find.byKey(const ValueKey('math-keyboard-shift'));
        final backspace = find.byTooltip('⌫');
        expect(tester.getRect(shift).top, rowTops.last);
        expect(tester.getRect(backspace).top, rowTops.last);
        final semantics = tester.ensureSemantics();
        expect(
          tester.getSemantics(shift),
          matchesSemantics(
            label: 'Shift',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            hasToggledState: true,
            isToggled: false,
            hasTapAction: true,
          ),
        );
        await tester.tap(shift);
        await tester.pump();
        expect(
          tester.getSemantics(shift),
          matchesSemantics(
            label: 'Shift',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            hasToggledState: true,
            isToggled: true,
            hasTapAction: true,
          ),
        );
        expect(find.byTooltip('Shift：大写已开启，切换小写'), findsOneWidget);
        await tester.tap(find.byTooltip('Q'));
        await tester.tap(find.byTooltip('M'));
        await tester.tap(backspace);
        await tester.tap(find.byTooltip('3'));
        await _selectCategory(tester, '函数');
        await tester.tap(find.byTooltip('7'));
        await _selectCategory(tester, '字母');
        await tester.tap(find.byTooltip('Q'));
        await _selectCategory(tester, '希腊字母');
        await tester.tap(find.byTooltip('Alpha'));
        await _selectCategory(tester, '字母');
        await tester.tap(shift);
        await tester.pump();
        await tester.tap(find.byTooltip('q'));
        expect(commands, [
          'insert:Q',
          'insert:M',
          'command:deleteBackward',
          'insert:3',
          'insert:7',
          'insert:Q',
          'insert:A',
          'insert:q',
        ]);
        expect(tester.getRect(find.byTooltip('光标右移')), navigation);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }

  testWidgets('shifted Greek keys insert supported uppercase forms', (
    tester,
  ) async {
    final commands = <String>[];
    await _pumpKeyboard(tester, commands);
    await _selectCategory(tester, '希腊字母');
    await tester.tap(find.byKey(const ValueKey('math-keyboard-shift')));
    await tester.pump();
    const names = [
      'Alpha',
      'Beta',
      'Gamma',
      'Delta',
      'Epsilon',
      'Zeta',
      'Eta',
      'Theta',
      'Iota',
      'Kappa',
      'Lambda',
      'Mu',
      'Nu',
      'Xi',
      'Omicron',
      'Pi',
      'Rho',
      'Sigma',
      'Tau',
      'Upsilon',
      'Phi',
      'Chi',
      'Psi',
      'Omega',
    ];
    const values = [
      'A',
      'B',
      r'\Gamma',
      r'\Delta',
      'E',
      'Z',
      'H',
      r'\Theta',
      'I',
      'K',
      r'\Lambda',
      'M',
      'N',
      r'\Xi',
      'O',
      r'\Pi',
      'P',
      r'\Sigma',
      'T',
      r'\Upsilon',
      r'\Phi',
      'X',
      r'\Psi',
      r'\Omega',
    ];
    for (var index = 0; index < names.length; index++) {
      if (index == 12) {
        await tester.drag(find.byTooltip('Alpha'), const Offset(-100, 0));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip(names[index]));
    }
    expect(commands, [for (final value in values) 'insert:$value']);
  });

  testWidgets(
    'Greek page swipes preserve Shift slots and reset on category changes',
    (tester) async {
      final commands = <String>[];
      await _pumpKeyboard(tester, commands);
      await _selectCategory(tester, '希腊字母');
      expect(find.text('希腊大写'), findsNothing);
      expect(find.text('1/2'), findsOneWidget);
      expect(
        find.ancestor(of: find.text('1/2'), matching: find.byType(TextButton)),
        findsNothing,
      );
      await tester.drag(find.byTooltip('alpha'), const Offset(-100, 0));
      await tester.pumpAndSettle();
      final firstSlot = tester.getRect(find.byTooltip('nu'));
      const secondPage = [
        'nu',
        'xi',
        'omicron',
        'pi',
        'rho',
        'sigma',
        'tau',
        'upsilon',
        'phi',
        'chi',
        'psi',
        'omega',
      ];
      for (final name in secondPage) {
        await tester.tap(find.byTooltip(name));
      }
      final shift = find.byKey(const ValueKey('math-keyboard-shift'));
      await tester.tap(shift);
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget);
      expect(tester.getRect(find.byTooltip('Nu')), firstSlot);
      for (final name in secondPage) {
        await tester.tap(
          find.byTooltip('${name[0].toUpperCase()}${name.substring(1)}'),
        );
      }
      await tester.tap(shift);
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget);
      expect(tester.getRect(find.byTooltip('nu')), firstSlot);
      await tester.tap(find.byTooltip('nu'));
      expect(commands, [
        for (final name in secondPage) 'insert:\\$name',
        ...[
          'N',
          r'\Xi',
          'O',
          r'\Pi',
          'P',
          r'\Sigma',
          'T',
          r'\Upsilon',
          r'\Phi',
          'X',
          r'\Psi',
          r'\Omega',
        ].map((value) => 'insert:$value'),
        r'insert:\nu',
      ]);
      await tester.tap(shift);
      await tester.pump();
      await _selectCategory(tester, '希腊变体');
      await tester.tap(find.byTooltip('varkappa'));
      await _selectCategory(tester, '希腊字母');
      expect(find.text('1/2'), findsOneWidget);
      await tester.tap(find.byTooltip('Alpha'));
      expect(commands.sublist(commands.length - 2), [
        r'insert:\varkappa',
        'insert:A',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('short Latin keyboard scrolls controls and letters together', (
    tester,
  ) async {
    final commands = <String>[];
    await _pumpKeyboard(tester, commands, height: 90);
    await _selectCategory(tester, '字母');
    final right = find.byTooltip('光标右移');
    final scrollable = find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.byTooltip('q'),
      40,
      scrollable: scrollable,
    );
    await tester.tap(find.byTooltip('q'));
    await tester.scrollUntilVisible(
      find.byTooltip('⌫'),
      40,
      scrollable: scrollable,
    );
    await tester.tap(find.byTooltip('⌫'));
    await tester.ensureVisible(right);
    await tester.tap(right);
    expect(commands, ['insert:q', 'command:deleteBackward', 'navigate:right']);
    expect(tester.getRect(right), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'category directory reaches logs and hidden Greek keys without losing numeric positions',
    (tester) async {
      final commands = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 320,
                height: 220,
                child: MathKeyboard(
                  activeLabel: '公式 1',
                  onDismiss: () {},
                  onCancel: () {},
                  onPlot: () {},
                  onCommand: (kind, value) async =>
                      commands.add('$kind:$value'),
                ),
              ),
            ),
          ),
        ),
      );
      final seven = find.byTooltip('7');
      final before = tester.getRect(seven);
      await _selectCategory(tester, '指数/对数');
      await tester.tap(find.byTooltip('自然对数 ln'));
      await tester.tap(seven);
      expect(tester.getRect(seven), before);
      expect(commands, [r'insert:\ln\left(#0\right)', 'insert:7']);
      await _selectCategory(tester, '希腊字母');
      final selectedTab = tester.getRect(
        find.ancestor(of: find.text('希腊字母'), matching: find.byType(ChoiceChip)),
      );
      final keyboard = tester.getRect(find.byType(MathKeyboard));
      expect(selectedTab.left, greaterThanOrEqualTo(keyboard.left));
      expect(selectedTab.right, lessThanOrEqualTo(keyboard.right - 44));
      expect(tester.getRect(seven), before);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('math-keyboard-shift')),
        40,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('math-keyboard-shift')));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byTooltip('Alpha'),
        -40,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.tap(find.byTooltip('Alpha'));
      expect(commands.last, 'insert:A');
      await tester.drag(find.byTooltip('Alpha'), const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(tester.getRect(seven), before);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('short landscape keyboards expose keys across page changes', (
    tester,
  ) async {
    final commands = <String>[];
    for (final size in [const Size(568, 320), const Size(740, 360)]) {
      await _pumpKeyboard(
        tester,
        commands,
        width: size.width,
        height: mathKeyboardHeightForViewport(size.height),
      );
      for (final page in ['1/2', '2/2']) {
        expect(find.text(page), findsOneWidget);
        final key = find.byTooltip('7');
        expect(
          find.byTooltip('4').hitTestable(at: const Alignment(0, 0.99)),
          findsOneWidget,
        );
        await tester.tap(key);
        await tester.tap(find.byTooltip(page == '1/2' ? '下一页' : '上一页'));
        await tester.pumpAndSettle();
      }
    }
    expect(commands, List.filled(4, 'insert:7'));
  });

  testWidgets(
    'very short keyboard scrolls controls and keys without hiding arrows',
    (tester) async {
      final commands = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 320,
                height: 90,
                child: MathKeyboard(
                  activeLabel: '公式 1',
                  onDismiss: () {},
                  onCancel: () {},
                  onPlot: () {},
                  onCommand: (kind, value) async =>
                      commands.add('$kind:$value'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('1/2'), findsOneWidget);
      expect(find.byTooltip('下一页').hitTestable(), findsOneWidget);
      final right = find.byTooltip('光标右移');
      await tester.scrollUntilVisible(
        find.byTooltip('7'),
        60,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.tap(find.byTooltip('7'));
      expect(find.byTooltip('下一页').hitTestable(), findsOneWidget);
      await tester.ensureVisible(right);
      await tester.tap(right);
      expect(tester.getRect(right), isNotNull);
      expect(commands, ['insert:7', 'navigate:right']);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'navigation stays visible while keys scroll in a short viewport',
    (tester) async {
      final commands = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 320,
                height: 180,
                child: MathKeyboard(
                  activeLabel: '公式 1',
                  onDismiss: () {},
                  onCancel: () {},
                  onPlot: () {},
                  onCommand: (kind, value) async {
                    commands.add('$kind:$value');
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final right = find.byTooltip('光标右移');
      final before = tester.getRect(right);
      await tester.drag(find.byTooltip('7'), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(tester.getRect(right), before);
      await tester.tap(right);
      await tester.tap(find.byTooltip('光标上移 / 切换上层'));
      await tester.tap(find.byTooltip('退出当前结构'));
      expect(commands, ['navigate:right', 'navigate:up', 'navigate:out']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('loading editor disables insertion', (tester) async {
    final commands = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathKeyboard(
            enabled: false,
            activeLabel: '公式 1',
            onDismiss: () {},
            onCancel: () {},
            onPlot: () {},
            onCommand: (kind, value) async {
              commands.add('$kind:$value');
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('7'));
    await tester.tap(find.byTooltip('撤销'));
    expect(commands, isEmpty);
    await _selectCategory(tester, '字母');
    await tester.tap(find.byTooltip('q'));
    await tester.tap(find.byKey(const ValueKey('math-keyboard-shift')));
    await tester.tap(find.byTooltip('光标右移'));
    expect(find.byTooltip('q'), findsOneWidget);
    expect(find.byTooltip('Q'), findsNothing);
    expect(commands, isEmpty);
  });
  testWidgets('changing categories keeps numeric keys usable', (tester) async {
    final commands = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathKeyboard(
            activeLabel: '公式 1',
            onDismiss: () {},
            onCancel: () {},
            onPlot: () {},
            onCommand: (kind, value) async {
              commands.add('$kind:$value');
            },
          ),
        ),
      ),
    );
    final seven = find.descendant(
      of: find.byTooltip('7'),
      matching: find.byType(FilledButton),
    );
    final before = tester.getRect(seven);
    await tester.tap(seven);
    await _selectCategory(tester, '函数');
    expect(tester.getRect(seven), before);
    await tester.tap(find.byTooltip('⌫'));
    expect(commands, ['insert:7', 'command:deleteBackward']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('key height adapts to the available region and caller scale', (
    tester,
  ) async {
    final commands = <String>[];

    Future<void> pump({required double width, required double height}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: height,
              child: MathKeyboard(
                activeLabel: '公式 1',
                keyScale: 1.5,
                persistenceEnabled: false,
                onDismiss: () {},
                onCancel: () {},
                onPlot: () {},
                onCommand: (kind, value) async => commands.add('$kind:$value'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(width: 400, height: 400);
    final fittedKeyHeight = tester.getSize(find.byTooltip('7')).height;
    expect(fittedKeyHeight, closeTo((400 - 12) / 6 - 4, 1));

    await pump(width: 400, height: 500);
    final tallKeyHeight = tester.getSize(find.byTooltip('7')).height;
    expect(tallKeyHeight, closeTo((400 - 12) / 6 - 4, 1));
    await _selectCategory(tester, '字母');
    final alphabetKeyHeight = tester.getSize(find.byTooltip('7')).height;
    expect(alphabetKeyHeight, closeTo(44, 1));
    await _selectCategory(tester, '希腊字母');
    final tallGreekKeyHeight = tester.getSize(find.byTooltip('alpha')).height;
    expect(tallGreekKeyHeight, closeTo((400 - 12) / 6 - 4, 1));
    await pump(width: 400, height: 400);
    expect(tester.getSize(find.byTooltip('alpha')).height, closeTo(51.2, 1));
    await pump(width: 300, height: 500);
    expect(tester.getSize(find.byTooltip('7')).height, closeTo(44, 1));

    await pump(width: 400, height: 260);
    final shortKeyHeight = tester.getSize(find.byTooltip('7')).height;
    expect(shortKeyHeight, lessThan(tallKeyHeight));
    expect(shortKeyHeight, greaterThanOrEqualTo(24));
    expect(tester.takeException(), isNull);
  });

  for (final width in [280.0, 300.0, 320.0, 360.0, 375.0, 390.0, 430.0]) {
    testWidgets('toolbar fits on one row at $width dp', (tester) async {
      tester.view.physicalSize = Size(width, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final commands = <String>[];
      await _pumpKeyboard(
        tester,
        commands,
        width: width,
        height: 300,
        onCancel: () => commands.add('cancel'),
        onPlot: () => commands.add('plot'),
        onDismiss: () => commands.add('dismiss'),
      );
      const actions = {
        '光标左移': 'navigate:left',
        '光标右移': 'navigate:right',
        '光标上移 / 切换上层': 'navigate:up',
        '光标下移 / 切换下层': 'navigate:down',
        '退出当前结构': 'navigate:out',
        '撤销': 'command:undo',
        '重做': 'command:redo',
        '丢弃未提交更改': 'cancel',
        '绘图': 'plot',
        '收起数学键盘': 'dismiss',
      };
      final keyboard = tester.getRect(find.byType(MathKeyboard));
      expect(find.byTooltip("收起数学键盘").hitTestable(), findsOneWidget);
      var previousRight = keyboard.left;
      for (final action in actions.entries) {
        final rect = tester.getRect(find.byTooltip(action.key));
        expect(rect.top, closeTo(keyboard.top, 0.01));
        expect(rect.height, 40);
        expect(
          rect.width,
          closeTo((width / actions.length).clamp(28, 36), 0.01),
        );
        expect(rect.left, greaterThanOrEqualTo(previousRight - 0.01));
        expect(rect.right, lessThanOrEqualTo(keyboard.right + 0.01));
        previousRight = rect.right;
        for (final x in [rect.left + 1, rect.center.dx, rect.right - 1]) {
          await tester.tapAt(Offset(x, rect.center.dy));
          expect(commands, [action.value], reason: action.key);
          commands.clear();
        }
      }
      expect(find.byTooltip('全选、复制、剪切与粘贴').hitTestable(), findsOneWidget);
      expect(find.text('绘图'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('toolbar scrolls to dismiss below minimum target width', (
    tester,
  ) async {
    var dismissed = false;
    await _pumpKeyboard(
      tester,
      [],
      width: 240,
      height: 300,
      onDismiss: () => dismissed = true,
    );
    final hide = find.byTooltip('收起数学键盘');
    expect(hide.hitTestable(), findsNothing);
    await tester.drag(find.byTooltip('退出当前结构'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(hide).width, 28);
    await tester.tap(hide);
    expect(dismissed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide toolbar preserves group and button spacing', (
    tester,
  ) async {
    await _pumpKeyboard(tester, [], width: 390, height: 300);
    final keyboard = tester.getRect(find.byType(MathKeyboard));
    final out = tester.getRect(find.byTooltip('退出当前结构'));
    final undo = tester.getRect(find.byTooltip('撤销'));
    expect(undo.left - out.right, closeTo(12, 0.1));
    final left = tester.getRect(find.byTooltip('光标左移'));
    final right = tester.getRect(find.byTooltip('光标右移'));
    expect(right.left - left.right, closeTo(2, 0.1));
    final cancel = tester.getRect(find.byTooltip('丢弃未提交更改'));
    final apply = tester.getRect(find.byTooltip('绘图'));
    final hide = tester.getRect(find.byTooltip('收起数学键盘'));
    expect(apply.left - cancel.right, closeTo(2, 0.1));
    expect(hide.left, greaterThan(apply.right));
    expect(keyboard.right - hide.right, closeTo(1, 0.1));
    expect(find.byTooltip('全选、复制、剪切与粘贴').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel, keyboard hide, and apply are separate actions', (
    tester,
  ) async {
    var cancelled = 0;
    var hidden = 0;
    var applied = 0;
    await _pumpKeyboard(
      tester,
      [],
      width: 390,
      onCancel: () => cancelled++,
      onDismiss: () => hidden++,
      onPlot: () => applied++,
    );

    await tester.tap(find.byTooltip('丢弃未提交更改'));
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.tap(find.byTooltip('绘图'));

    expect(cancelled, 1);
    expect(hidden, 1);
    expect(applied, 1);
    expect(tester.takeException(), isNull);
  });
}
