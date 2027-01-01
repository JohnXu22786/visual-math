import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('74 reference placements plus the retained two-point circle', () {
    final grouped = [
      for (final group in ToolGroup.visible) ...ToolInfo.groupedEntries[group]!,
    ];
    final requested = grouped.where((tool) => tool != ConstructionTool.circle);
    expect(requested, hasLength(74));
    expect(requested.toSet(), hasLength(67));
    expect(
      ToolInfo.groupedEntries[ToolGroup.curves],
      contains(ConstructionTool.intersectionCurve),
    );
    expect(
      ToolInfo.groupedEntries[ToolGroup.basic],
      contains(ConstructionTool.intersectionCurve),
    );
    expect(ToolInfo.groupedEntryCount, 75);
    expect(
      ToolInfo.all.values.map((info) => info.iconData).toSet(),
      hasLength(68),
    );
    expect(grouped.toSet(), ToolInfo.all.keys.toSet());
    for (final group in ToolGroup.visible) {
      for (final tool in ToolInfo.groupedEntries[group]!) {
        expect(ToolInfo.all, contains(tool), reason: '$tool');
      }
    }
    expect(ToolGroup.visible, contains(ToolGroup.edit));
    expect(ToolGroup.basic.tools, [
      ConstructionTool.move,
      ConstructionTool.deleteObject,
      ConstructionTool.showHideLabels,
      ConstructionTool.showHideObject,
      ConstructionTool.viewDirection,
    ]);
    expect(ToolGroup.circles.tools, contains(ConstructionTool.circle));
    expect(ToolGroup.points.tools.first, ConstructionTool.point);
  });
  testWidgets('initially selected tool is visible in a narrow toolbar', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.regularPolygon,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tool = find.textContaining('正多边形').first;
    final rect = tester.getRect(tool);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(390));
  });

  testWidgets('regular polygon controls resolve English chrome labels', (
    tester,
  ) async {
    const translations = {'边数：': 'Sides: '};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.regularPolygon,
            onToolSelected: (_) {},
            labelResolver: (source) => translations[source] ?? source,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sides: '), findsOneWidget);
    expect(find.byTooltip('搜索工具'), findsOneWidget);
  });

  testWidgets('compact Move retains explicit host instructions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            instruction: 'Host hint',
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.textContaining('Host hint'), findsOneWidget);
  });

  testWidgets('move tool does not show a persistent instruction row', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            instructionIsResolved: true,
            onToolSelected: (_) {},
            labelResolver: (source) => 'en:$source',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('en:拖动点移动对象；点击已选点切换平面/高度移动；空白处拖动旋转视图'), findsNothing);
  });

  testWidgets('compact picker browsing does not change tool until selected', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var active = ConstructionTool.move;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: active,
              onToolSelected: (tool) => setState(() => active = tool),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining(ToolInfo.all[ConstructionTool.move]!.name),
      findsWidgets,
    );
    expect(find.byType(DropdownButton<ToolGroup>), findsNothing);
    expect(active, ConstructionTool.move);
    final solidsCategory = find.text(ToolGroup.solids.label);
    await tester.ensureVisible(solidsCategory);
    await tester.tap(solidsCategory);
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.move);
    expect(
      find.text(ToolInfo.all[ConstructionTool.cube]!.name),
      findsOneWidget,
    );

    await tester.tap(find.text(ToolInfo.all[ConstructionTool.cube]!.name));
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.cube);
    expect(find.textContaining('立体图形 / 正六面体'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker search finds translated tools across groups', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(412, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var selected = ConstructionTool.move;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: selected,
              useCompactGroupedEntries: true,
              onToolSelected: (tool) => setState(() => selected = tool),
              labelResolver: (source) => source == '正六面体' ? 'Cube' : source,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final initialTiles = find.byType(TextButton);
    expect(initialTiles, findsNWidgets(8));
    final firstRowTop = tester.getRect(initialTiles.at(0)).top;
    for (var index = 0; index < 4; index++) {
      expect(tester.getRect(initialTiles.at(index)).top, firstRowTop);
    }
    expect(tester.getRect(initialTiles.at(4)).top, greaterThan(firstRowTop));
    await tester.tap(find.byTooltip('搜索工具'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'cube');
    await tester.pumpAndSettle();

    expect(find.text('Cube'), findsOneWidget);
    expect(find.text('棱锥'), findsNothing);
    await tester.tap(find.text('Cube'));
    await tester.pumpAndSettle();
    expect(selected, ConstructionTool.cube);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'inline picker has no external shortcuts and long-press returns to Move',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var active = ConstructionTool.cube;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Math3DToolbar(
                activeTool: active,
                onToolSelected: (tool) => setState(() => active = tool),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ChoiceChip), findsNWidgets(ToolGroup.visible.length));
      expect(
        find.byType(TextButton),
        findsNWidgets(
          ToolInfo.groupedEntries[ToolInfo.all[active]!.group]!.length,
        ),
      );
      await tester.longPress(
        find.textContaining(ToolInfo.all[active]!.name).first,
      );
      await tester.pumpAndSettle();
      expect(active, ConstructionTool.move);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact inline header fully identifies long active tool names', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const labels = {
      '圆(圆心, 法向量与半径)': 'Circle by center, normal, and radius',
      '圆(圆心与点)': 'Circle by center and point',
      '圆': 'Circles',
    };
    for (final size in [
      const Size(320, 600),
      const Size(360, 800),
      const Size(480, 240),
    ]) {
      tester.view.physicalSize = size;
      for (final tool in [
        ConstructionTool.circleCenterNormalRadius,
        ConstructionTool.circle,
      ]) {
        final name = labels[ToolInfo.all[tool]!.name]!;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Math3DToolbar(
                    activeTool: tool,
                    onToolSelected: (_) {},
                    labelResolver: (source) => labels[source] ?? source,
                  ),
                  const Expanded(child: ColoredBox(color: Colors.black12)),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(name), findsWidgets, reason: '$size, $name');
        final trigger = tester.getRect(find.byType(Math3DToolbar));
        final activeLabel = tester.getRect(find.textContaining(name).first);
        expect(activeLabel.left, greaterThanOrEqualTo(trigger.left));
        expect(activeLabel.right, lessThanOrEqualTo(trigger.right));
        expect(activeLabel.bottom, lessThanOrEqualTo(trigger.bottom));
        final canvas = tester.getRect(
          find.byWidgetPredicate(
            (widget) => widget is ColoredBox && widget.color == Colors.black12,
          ),
        );
        expect(canvas.height, greaterThan(100), reason: '$size');
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('toolbar shows its canonical inline category at wide widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.segment,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.byType(ChoiceChip), findsNWidgets(ToolGroup.visible.length));
    expect(
      find.byType(TextButton),
      findsNWidgets(ToolInfo.groupedEntries[ToolGroup.lines]!.length),
    );
    expect(find.text('直线与多边形 / 线段'), findsOneWidget);
    final triggerLabel = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text && widget.textSpan?.toPlainText() == '直线与多边形 / 线段',
      ),
    );
    expect(
      triggerLabel.textSpan!.style!.color,
      Theme.of(tester.element(find.byType(Math3DToolbar))).colorScheme.primary,
    );
    expect(triggerLabel.textSpan!.style!.fontWeight, FontWeight.w600);
    expect(
      (triggerLabel.textSpan! as TextSpan).children!.first.style!.color,
      Theme.of(tester.element(find.byType(Math3DToolbar)))
          .colorScheme
          .onSurfaceVariant,
    );
    expect(
      (triggerLabel.textSpan! as TextSpan).children!.first.style!.fontWeight,
      FontWeight.normal,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact trigger keeps its tool name visible at breakpoints', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [119.0, 120.0]) {
      tester.view.physicalSize = Size(width, 320);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: Math3DToolbar(
                activeTool: ConstructionTool.move,
                onToolSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final name = find.text(ToolInfo.all[ConstructionTool.move]!.name);
      expect(name, findsOneWidget, reason: 'width=$width');
      expect(
        tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
        isFalse,
        reason: 'tool name should not be ellipsized at width=$width',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('picker selection updates the unified active row', (
    tester,
  ) async {
    var active = ConstructionTool.move;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: active,
              onToolSelected: (tool) => setState(() => active = tool),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(ToolGroup.specialLines.label));
    await tester.tap(find.text(ToolGroup.specialLines.label));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(ToolInfo.all[ConstructionTool.equalVector]!.name),
    );
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.equalVector);
    expect(find.text('特殊直线 / 相等向量'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('active tool uses its canonical category in the inline picker', (
    tester,
  ) async {
    var active = ConstructionTool.intersectionCurve;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: active,
              onToolSelected: (tool) => setState(() => active = tool),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(ToolGroup.curves.label), findsOneWidget);
    await tester.tap(find.text(ToolInfo.all[active]!.name));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('曲线 / ${ToolInfo.all[active]!.name}'),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('short landscape unified trigger keeps canvas room at 480x240', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 240);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const labels = {
      '圆(圆心, 法向量与半径)': 'Circle by center, normal, and radius',
      '圆': 'Circles',
    };
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Column(
            children: [
              Math3DToolbar(
                activeTool: ConstructionTool.circleCenterNormalRadius,
                onToolSelected: (_) {},
                labelResolver: (source) => labels[source] ?? source,
              ),
              const Expanded(child: ColoredBox(color: Colors.black12)),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final activeName = find.textContaining(labels['圆(圆心, 法向量与半径)']!).first;
    expect(tester.getRect(activeName).height, lessThanOrEqualTo(48));
    expect(
      tester
          .getRect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox && widget.color == Colors.black12,
            ),
          )
          .height,
      greaterThan(100),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide toolbar shows inline groups and tool cards', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            useCompactGroupedEntries: true,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.byType(ChoiceChip), findsNWidgets(ToolGroup.visible.length));
    expect(find.byType(TextButton), findsNWidgets(8));
  });

  testWidgets('inline groups fit short landscape without selecting a tool', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 240);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var active = ConstructionTool.regularPolygon;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: active,
              onToolSelected: (tool) => setState(() => active = tool),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.textSpan?.toPlainText() ?? widget.data ?? '').contains(
              ToolInfo.all[active]!.name,
            ),
      ),
      findsWidgets,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(Math3DToolbar)).bottom,
      lessThanOrEqualTo(240),
    );
    await tester.ensureVisible(find.text(ToolGroup.solids.label));
    await tester.tap(find.text(ToolGroup.solids.label));
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.regularPolygon);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker retains the chosen source group for overlapping tools', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var active = ConstructionTool.move;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: active,
              onToolSelected: (tool) => setState(() => active = tool),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(ToolGroup.points.label));
    await tester.tap(find.text(ToolGroup.points.label));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(ToolInfo.all[ConstructionTool.point]!.name).last,
    );
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.point);
    await tester.pumpAndSettle();
    final pointsChip = tester.widget<ChoiceChip>(
      find
          .ancestor(
            of: find.text(ToolGroup.points.label).first,
            matching: find.byType(ChoiceChip),
          )
          .first,
    );
    expect(pointsChip.selected, isTrue);
    expect(active, ConstructionTool.point);
    expect(tester.takeException(), isNull);
  });

  testWidgets('command selection preserves the browsing category', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var active = ConstructionTool.segment;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: active,
              onToolSelected: (tool) {
                if (tool != ConstructionTool.showHideLabels) {
                  setState(() => active = tool);
                }
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(ToolGroup.edit.label));
    await tester.tap(find.text(ToolGroup.edit.label));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(ToolInfo.all[ConstructionTool.showHideLabels]!.name),
    );
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.segment);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.textSpan?.toPlainText().contains(
                  '${ToolGroup.edit.label} / ${ToolInfo.all[ConstructionTool.segment]!.name}',
                ) ==
                true,
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    final editChip = tester.widget<ChoiceChip>(
      find
          .ancestor(
            of: find.text(ToolGroup.edit.label).first,
            matching: find.byType(ChoiceChip),
          )
          .first,
    );
    expect(editChip.selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('inline picker remains available at compact breakpoints', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final size in [
      const Size(320, 600),
      const Size(360, 800),
      const Size(800, 360),
      const Size(480, 240),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Math3DToolbar(
              activeTool: ConstructionTool.move,
              useCompactGroupedEntries: true,
              onToolSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(find.text(ToolGroup.basic.label), findsOneWidget, reason: '$size');
      expect(find.byType(TextButton), findsNWidgets(8), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('search toggle preserves the selected browsing category', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            useCompactGroupedEntries: true,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(ToolGroup.solids.label));
    await tester.tap(find.text(ToolGroup.solids.label));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索工具'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    final solidsChip = tester.widget<ChoiceChip>(
      find
          .ancestor(
            of: find.text(ToolGroup.solids.label).first,
            matching: find.byType(ChoiceChip),
          )
          .first,
    );
    expect(solidsChip.selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker categories respond to vertical mouse wheel', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final categoryStrip = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    final scrollableFinder = find
        .descendant(of: categoryStrip, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollableFinder).position;
    final before = position.pixels;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(categoryStrip),
        scrollDelta: const Offset(0, 180),
      ),
    );
    await tester.pump();
    expect(position.pixels, greaterThan(before));
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker cards fit long localized tool names', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final toolNames = ToolInfo.all.values.map((info) => info.name).toSet();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            onToolSelected: (_) {},
            labelResolver: (source) => toolNames.contains(source)
                ? 'Perpendicular bisector plane with a very long localized label'
                : source,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('inline picker presentation follows rotation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final categoryStrip = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    void expectSelectedGroupVisible() {
      final viewport = tester.getRect(categoryStrip);
      final selectedLabel = tester.getRect(
        find.text(ToolGroup.solids.label).first,
      );
      expect(selectedLabel.left, greaterThanOrEqualTo(viewport.left));
      expect(selectedLabel.right, lessThanOrEqualTo(viewport.right));
    }

    await tester.ensureVisible(find.text(ToolGroup.solids.label));
    await tester.tap(find.text(ToolGroup.solids.label));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    tester.view.physicalSize = const Size(800, 360);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    var solidsChip = tester.widget<ChoiceChip>(
      find
          .ancestor(
            of: find.text(ToolGroup.solids.label).first,
            matching: find.byType(ChoiceChip),
          )
          .first,
    );
    expect(solidsChip.selected, isTrue);
    expectSelectedGroupVisible();

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    solidsChip = tester.widget<ChoiceChip>(
      find
          .ancestor(
            of: find.text(ToolGroup.solids.label).first,
            matching: find.byType(ChoiceChip),
          )
          .first,
    );
    expect(solidsChip.selected, isTrue);
    expectSelectedGroupVisible();
    expect(tester.takeException(), isNull);
  });

  testWidgets('category hover does not lock inline picker after rotation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 360);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(3)),
          child: child!,
        ),
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(ToolGroup.lines.label));
    await tester.pumpAndSettle();
    final categoryStrip = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    await tester.sendEventToBinding(
      PointerHoverEvent(position: tester.getCenter(categoryStrip)),
    );
    await tester.pump();

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    final contentStrip = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.vertical,
    );
    final contentScrollable = tester.state<ScrollableState>(
      find
          .descendant(of: contentStrip.last, matching: find.byType(Scrollable))
          .first,
    );
    expect(contentScrollable.position.maxScrollExtent, greaterThan(0));
    final gridCenter = tester.getCenter(find.byType(Wrap).last);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: gridCenter,
        scrollDelta: const Offset(0, 180),
      ),
    );
    await tester.pump();
    expect(contentScrollable.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker cards fit long names at large text scales', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final toolNames = ToolInfo.all.values.map((info) => info.name).toSet();
    for (final textScale in [2.4, 3.0, 3.5]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Math3DToolbar(
              activeTool: ConstructionTool.move,
              onToolSelected: (_) {},
              labelResolver: (source) => toolNames.contains(source)
                  ? 'Perpendicular bisector plane with a very long localized label'
                  : source,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cardName = find.text(
        'Perpendicular bisector plane with a very long localized label',
      );
      expect(cardName, findsWidgets);
      expect(
        MediaQuery.textScalerOf(tester.element(cardName.last)).scale(1),
        closeTo(textScale, 0.01),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('short landscape inline tools scroll with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 240);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final selected = <ConstructionTool>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(3),
            padding: const EdgeInsets.symmetric(vertical: 24),
            viewPadding: const EdgeInsets.symmetric(vertical: 24),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            onToolSelected: selected.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);

    final categoryStrip = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    final categoryScrollable = tester.state<ScrollableState>(
      find
          .descendant(of: categoryStrip, matching: find.byType(Scrollable))
          .first,
    );
    final contentStrip = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.vertical,
    );
    final contentScrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.descendant(
              of: find.byType(Math3DToolbar),
              matching: contentStrip,
            ),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    contentScrollable.position.jumpTo(0);
    await tester.pumpAndSettle();
    final categoryCenter = tester.getCenter(categoryStrip);
    await tester.sendEventToBinding(
      PointerHoverEvent(position: categoryCenter),
    );
    await tester.pump();
    final verticalOffset = contentScrollable.position.pixels;
    final horizontalOffset = categoryScrollable.position.pixels;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: categoryCenter,
        scrollDelta: const Offset(0, 180),
      ),
    );
    await tester.pump();
    expect(
      categoryScrollable.position.maxScrollExtent,
      greaterThan(0),
      reason: 'category strip must have horizontal overflow',
    );
    expect(
      categoryScrollable.position.pixels,
      greaterThan(horizontalOffset),
      reason:
          'category wheel did not move; vertical=${contentScrollable.position.pixels}, max=${categoryScrollable.position.maxScrollExtent}',
    );
    expect(contentScrollable.position.pixels, verticalOffset);

    final deleteTool = find.text(
      ToolInfo.all[ConstructionTool.deleteObject]!.name,
    );
    await tester.ensureVisible(deleteTool);
    await tester.tap(deleteTool);
    await tester.pumpAndSettle();
    expect(selected, [ConstructionTool.deleteObject]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('short landscape keeps the compact toolbar within the shell', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 360);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Math3DToolbar(
                activeTool: ConstructionTool.move,
                onToolSelected: (_) {},
              ),
              const Expanded(child: ColoredBox(color: Colors.black12)),
            ],
          ),
        ),
      ),
    );
    final toolbar = tester.getRect(find.byType(Math3DToolbar));
    expect(toolbar.height, lessThanOrEqualTo(120));
    expect(toolbar.bottom, lessThanOrEqualTo(360));
    expect(
      tester
          .getRect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox && widget.color == Colors.black12,
            ),
          )
          .height,
      greaterThan(250),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('standalone toolbar scrolls full large-text instructions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 180);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const instruction = '选择一个顶点，然后创建一个正多边形并调整边数，直到完整说明全部显示为止。';
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(3)),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Math3DToolbar(
                    activeTool: ConstructionTool.regularPolygon,
                    instruction: instruction,
                    instructionIsResolved: true,
                    onToolSelected: (_) {},
                  ),
                  const SizedBox(
                    height: 80,
                    child: ColoredBox(color: Colors.black12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final instructionWidget = tester.widget<Text>(find.text(instruction));
    expect(instructionWidget.maxLines, isNull);
    expect(instructionWidget.overflow, isNull);
    final verticalContent = find.descendant(
      of: find.byType(Math3DToolbar),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.vertical,
      ),
    );
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(of: verticalContent, matching: find.byType(Scrollable))
          .first,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    expect(
      tester
          .getRect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox && widget.color == Colors.black12,
            ),
          )
          .height,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('command feedback follows the current label resolver', (
    tester,
  ) async {
    var language = 'English';
    var labelsVisible = true;
    final selected = <ConstructionTool>[];
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Math3DToolbar(
                activeTool: ConstructionTool.move,
                labelsVisible: labelsVisible,
                onToolSelected: (tool) {
                  selected.add(tool);
                  if (tool == ConstructionTool.showHideLabels) {
                    update(() => labelsVisible = !labelsVisible);
                  }
                },
                labelResolver: (source) => '$language:$source',
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('English:${ToolGroup.edit.label}'));
    await tester.tap(find.text('English:${ToolGroup.edit.label}'));
    await tester.pumpAndSettle();
    final labelToggle = find.text('English:隐藏标签');
    await tester.tap(labelToggle);
    await tester.pump();
    expect(selected.last, ConstructionTool.showHideLabels);
    expect(find.text('English:命令：English:标签已隐藏'), findsOneWidget);

    update(() => language = 'French');
    await tester.pump();
    expect(find.text('French:命令：French:标签已隐藏'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('French:视图方向'));
    await tester.pump();
    expect(selected.last, ConstructionTool.viewDirection);
    expect(find.text('French:命令：French:切换到标准等轴测视图'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('French:命令：French:切换到标准等轴测视图'), findsNothing);
  });

  testWidgets('label feedback waits for host visibility confirmation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            activeTool: ConstructionTool.move,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(ToolGroup.edit.label));
    await tester.tap(find.text(ToolGroup.edit.label));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(ToolInfo.all[ConstructionTool.showHideLabels]!.name),
    );
    await tester.pump();
    expect(find.text('命令：已请求切换标签显示'), findsOneWidget);
    expect(find.text('命令：标签已隐藏'), findsNothing);
    await tester.pumpAndSettle();
    expect(
      find.text(ToolInfo.all[ConstructionTool.showHideLabels]!.name),
      findsOneWidget,
    );
    expect(find.text('隐藏标签'), findsNothing);
  });

  testWidgets('changing tools cancels a pending label confirmation', (
    tester,
  ) async {
    var active = ConstructionTool.move;
    var labelsVisible = true;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Math3DToolbar(
                activeTool: active,
                labelsVisible: labelsVisible,
                onToolSelected: (_) {},
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(ToolGroup.edit.label));
    await tester.tap(find.text(ToolGroup.edit.label));
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐藏标签'));
    await tester.pump();
    expect(find.text('命令：已请求切换标签显示'), findsOneWidget);

    update(() => active = ConstructionTool.segment);
    await tester.pump();
    update(() => labelsVisible = false);
    await tester.pump();
    expect(find.textContaining('命令：'), findsNothing);
  });

  testWidgets('view menu toggle labels are resolved once', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathCanvas3D(labelResolver: (source) => 'en:$source'),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('en:3D 绘图工具'));
    await tester.pumpAndSettle();

    expect(find.text('en:坐标轴'), findsOneWidget);
    expect(find.text('en:xOy 平面'), findsOneWidget);
    expect(find.text('en:网格'), findsOneWidget);
  });

  testWidgets(
    'changing regular polygon sides preserves partial input and refreshes preview',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var tool = ConstructionTool.point;
      var sides = 6;
      var instruction = '';
      final key = GlobalKey<MathCanvas3DState>();
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return Column(
                  children: [
                    Math3DToolbar(
                      activeTool: tool,
                      instruction: instruction,
                      polygonSides: sides,
                      onPolygonSidesChanged: (value) =>
                          update(() => sides = value),
                      onToolSelected: (value) => update(() => tool = value),
                    ),
                    Expanded(
                      child: MathCanvas3D(
                        key: key,
                        currentTool: tool,
                        onToolInstruction: (value) =>
                            update(() => instruction = value),
                        polygonSides: sides,
                        onObjectCreated: (object) => key.currentState!
                            .setObjects([...key.currentState!.objects, object]),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();
      final lineAndPolygonCategory = find.text('直线与多边形');
      await tester.ensureVisible(lineAndPolygonCategory);
      await tester.tap(lineAndPolygonCategory);
      await tester.pumpAndSettle();
      final regularPolygonTool = find.text('正多边形');
      await tester.ensureVisible(regularPolygonTool);
      await tester.tap(regularPolygonTool);
      await tester.pumpAndSettle();
      final canvasRect = tester.getRect(find.byType(MathCanvas3D));
      final start = canvasRect.center;
      await tester.tapAt(start);
      await tester.pump();
      expect(key.currentState!.constructionState!.points, hasLength(1));
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('5').last);
      await tester.pumpAndSettle();
      final construction = key.currentState!.constructionState!;
      expect(construction.points, hasLength(1));

      final radiusGesture = await tester.startGesture(
        start + const Offset(65, 0),
      );
      await tester.pump();
      expect(key.currentState!.constructionState, same(construction));
      expect(key.currentState!.constructionState!.points, hasLength(1));
      expect(key.currentState!.constructionPreview!.vertices, hasLength(5));
      update(() => sides = 4);
      await tester.pump();
      expect(key.currentState!.constructionState, same(construction));
      expect(key.currentState!.constructionState!.points, hasLength(1));
      expect(key.currentState!.constructionPreview!.vertices, hasLength(4));
      await radiusGesture.up();
      await tester.pump();
      expect(key.currentState!.objects.single.vertices, hasLength(4));
      expect(key.currentState!.constructionPreview, isNull);
      update(() => sides = 3);
      await tester.pump();
      expect(key.currentState!.constructionPreview, isNull);
      await tester.longPress(
        find
            .textContaining(ToolInfo.all[ConstructionTool.regularPolygon]!.name)
            .first,
      );
      await tester.pumpAndSettle();
      expect(key.currentState!.activeTool, ConstructionTool.move);
      expect(tester.takeException(), isNull);
    },
  );
}
