import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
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

    final tool = find.text('正多边形');
    final rect = tester.getRect(tool);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(390));
  });

  testWidgets('regular polygon controls resolve English chrome labels', (
    tester,
  ) async {
    const translations = {
      '边数：': 'Sides: ',
      '结束工具，返回移动': 'End tool and return to Move',
    };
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
    expect(find.byTooltip('End tool and return to Move'), findsOneWidget);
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

    expect(
      find.text('en:移动 · en:拖动点移动对象；点击已选点切换平面/高度移动；空白处拖动旋转视图'),
      findsNothing,
    );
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
      findsOneWidget,
    );
    expect(find.byType(DropdownButton<ToolGroup>), findsNothing);
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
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
    expect(find.text('基本工具'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact shortcuts stay available at phone widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    expect(ToolGroup.basic.tools.take(3), [
      ConstructionTool.move,
      ConstructionTool.point,
      ConstructionTool.deleteObject,
    ]);
    for (final size in [const Size(320, 600), const Size(360, 800)]) {
      tester.view.physicalSize = size;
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
      for (final tool in [
        ConstructionTool.move,
        ConstructionTool.point,
        ConstructionTool.deleteObject,
      ]) {
        expect(find.byTooltip(ToolInfo.all[tool]!.tooltip), findsOneWidget);
      }
      expect(
        find.textContaining(ToolInfo.all[ConstructionTool.move]!.name),
        findsOneWidget,
      );
      Finder shortcut(ConstructionTool tool) => find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.icon is Icon &&
            (widget.icon as Icon).icon == ToolInfo.all[tool]!.iconData,
      );
      Finder shortcutSemantics(ConstructionTool tool) => find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == ToolInfo.all[tool]!.name &&
            widget.properties.selected != null,
      );
      final semantics = tester.ensureSemantics();
      try {
        expect(
          tester
              .widget<IconButton>(shortcut(ConstructionTool.move))
              .style!
              .backgroundColor!
              .resolve({}),
          isNotNull,
        );
        expect(
          tester
              .getSemantics(shortcutSemantics(ConstructionTool.move).first)
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
        await tester.tap(
          find.byTooltip(ToolInfo.all[ConstructionTool.deleteObject]!.tooltip),
        );
        await tester.pumpAndSettle();
        expect(active, ConstructionTool.deleteObject);
        expect(
          tester
              .widget<IconButton>(shortcut(ConstructionTool.move))
              .style!
              .backgroundColor
              ?.resolve({}),
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(shortcut(ConstructionTool.deleteObject))
              .style!
              .backgroundColor!
              .resolve({}),
          isNotNull,
        );
        expect(
          tester
              .getSemantics(
                shortcutSemantics(ConstructionTool.deleteObject).first,
              )
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
      } finally {
        semantics.dispose();
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('compact trigger fully identifies long active tool names', (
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
        expect(find.text(name), findsOneWidget, reason: '$size, $name');
        expect(find.text('$name · Circles'), findsNothing);
        final trigger = tester.getRect(find.byType(OutlinedButton));
        final activeLabel = tester.getRect(find.text(name));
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

  testWidgets('entering the full toolbar reveals the active tool', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final toolbarKey = GlobalKey();
    final activeTool = ToolGroup.solids.tools.last;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(
            key: toolbarKey,
            activeTool: activeTool,
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.textContaining(ToolInfo.all[activeTool]!.name), findsWidgets);

    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    final toolStrip = find
        .byWidgetPredicate(
          (widget) =>
              widget is SingleChildScrollView &&
              widget.scrollDirection == Axis.horizontal,
        )
        .last;
    final stripRect = tester.getRect(toolStrip);
    final activeLabel = tester.getRect(
      find.text(ToolInfo.all[activeTool]!.name).first,
    );
    expect(activeLabel.left, greaterThanOrEqualTo(stripRect.left));
    expect(activeLabel.right, lessThanOrEqualTo(stripRect.right));
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection after rotation reveals the returned tool group', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var activeTool = ConstructionTool.move;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Math3DToolbar(
              activeTool: activeTool,
              onToolSelected: (tool) => setState(() => activeTool = tool),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    final specialLinesChip = find
        .descendant(
          of: find.byType(Dialog),
          matching: find.text(ToolGroup.specialLines.label),
        )
        .first;
    await tester.ensureVisible(specialLinesChip);
    await tester.tap(specialLinesChip);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text(ToolInfo.all[ConstructionTool.equalVector]!.name),
      ),
    );
    await tester.pumpAndSettle();
    expect(activeTool, ConstructionTool.equalVector);

    final toolStrips = find
        .byWidgetPredicate(
          (widget) =>
              widget is SingleChildScrollView &&
              widget.scrollDirection == Axis.horizontal,
        )
        .evaluate()
        .toList();
    final groupViewport = tester.getRect(
      find.byWidget(toolStrips.first.widget),
    );
    final toolViewport = tester.getRect(find.byWidget(toolStrips.last.widget));
    final groupLabel = tester.getRect(
      find.text(ToolGroup.specialLines.label).first,
    );
    final toolLabel = tester.getRect(
      find.text(ToolInfo.all[ConstructionTool.equalVector]!.name).first,
    );
    expect(groupLabel.left, greaterThanOrEqualTo(groupViewport.left));
    expect(groupLabel.right, lessThanOrEqualTo(groupViewport.right));
    expect(toolLabel.left, greaterThanOrEqualTo(toolViewport.left));
    expect(toolLabel.right, lessThanOrEqualTo(toolViewport.right));
    expect(tester.takeException(), isNull);
  });

  testWidgets('selection of same tool reveals it in the returned group', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const activeTool = ConstructionTool.intersectionCurve;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Math3DToolbar(activeTool: activeTool, onToolSelected: (_) {}),
        ),
      ),
    );
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();

    final basicChip = find.descendant(
      of: find.byType(Dialog),
      matching: find.text(ToolGroup.basic.label),
    );
    await tester.ensureVisible(basicChip.first);
    await tester.tap(basicChip.first);
    await tester.pumpAndSettle();
    final sameTool = find.descendant(
      of: find.byType(Dialog),
      matching: find.text(ToolInfo.all[activeTool]!.name),
    );
    await tester.tap(sameTool);
    await tester.pumpAndSettle();

    final toolStrips = find
        .byWidgetPredicate(
          (widget) =>
              widget is SingleChildScrollView &&
              widget.scrollDirection == Axis.horizontal,
        )
        .evaluate()
        .toList();
    final groupViewport = tester.getRect(
      find.byWidget(toolStrips.first.widget),
    );
    final toolViewport = tester.getRect(find.byWidget(toolStrips.last.widget));
    final groupLabel = tester.getRect(find.text(ToolGroup.basic.label).first);
    final toolLabel = tester.getRect(
      find.text(ToolInfo.all[activeTool]!.name).first,
    );
    expect(groupLabel.left, greaterThanOrEqualTo(groupViewport.left));
    expect(groupLabel.right, lessThanOrEqualTo(groupViewport.right));
    expect(toolLabel.left, greaterThanOrEqualTo(toolViewport.left));
    expect(toolLabel.right, lessThanOrEqualTo(toolViewport.right));
    expect(tester.takeException(), isNull);
  });

  testWidgets('wrapped compact trigger keeps canvas room at 480x240', (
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
    final activeName = find.text(labels['圆(圆心, 法向量与半径)']!);
    expect(tester.getRect(activeName).height, greaterThan(40));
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

  testWidgets('wide basic row shows original text buttons for quick tools', (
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
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final tool in [
      ConstructionTool.move,
      ConstructionTool.point,
      ConstructionTool.deleteObject,
    ]) {
      final label = find.text(ToolInfo.all[tool]!.name);
      final button = find
          .ancestor(of: label, matching: find.byType(TextButton))
          .first;
      expect(tester.getSize(button), const Size(112, 72));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact picker can be cancelled and fits short landscape', (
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
            widget.data ==
                '${ToolInfo.all[active]!.name} · ${ToolGroup.lines.label}',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(Math3DToolbar)).bottom,
      lessThanOrEqualTo(240),
    );
    await tester.tapAt(const Offset(470, 10));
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
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(ToolGroup.points.label));
    await tester.tap(find.text(ToolGroup.points.label));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(ToolInfo.all[ConstructionTool.point]!.name).last,
    );
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.point);

    await tester.tap(find.byTooltip('选择工具'));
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
    expect(find.byTooltip('关闭'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(active, ConstructionTool.point);
    expect(tester.takeException(), isNull);
  });

  testWidgets('command selection leaves active tool group unchanged', (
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
    await tester.tap(find.byTooltip('选择工具'));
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
            widget.data ==
                '${ToolInfo.all[ConstructionTool.segment]!.name} · ${ToolGroup.lines.label}',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
    final linesChip = tester.widget<ChoiceChip>(
      find
          .ancestor(
            of: find.text(ToolGroup.lines.label).first,
            matching: find.byType(ChoiceChip),
          )
          .first,
    );
    expect(linesChip.selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker opens at requested compact breakpoints', (tester) async {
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
              onToolSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择工具'));
      await tester.pumpAndSettle();
      expect(find.text('选择工具'), findsOneWidget, reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('active category is restored after resizing compact', (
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
            onToolSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text(ToolGroup.solids.label));
    await tester.tap(find.text(ToolGroup.solids.label));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();

    expect(
      find.textContaining(ToolInfo.all[ConstructionTool.move]!.name),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
    final basicChip = tester.widget<ChoiceChip>(
      find
          .ancestor(
            of: find.text(ToolGroup.basic.label).first,
            matching: find.byType(ChoiceChip),
          )
          .first,
    );
    expect(basicChip.selected, isTrue);
    expect(
      find.text(ToolInfo.all[ConstructionTool.move]!.name).last,
      findsOneWidget,
    );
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
    await tester.tap(find.byTooltip('选择工具'));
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
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker presentation follows rotation while open', (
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
    await tester.tap(find.byTooltip('选择工具'));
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
    expect(find.byType(Dialog), findsOneWidget);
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
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('category hover does not lock picker after rotation', (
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
    await tester.tap(find.byTooltip('选择工具'));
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
      await tester.tap(find.byTooltip('选择工具'));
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
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('short landscape large-text picker scrolls to tools', (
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
    await tester.tap(find.byTooltip('选择工具'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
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
              of: find.byType(Dialog),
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
    expect(toolbar.height, lessThanOrEqualTo(60));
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

  testWidgets('command feedback follows the current label resolver', (
    tester,
  ) async {
    var language = 'English';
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
                onToolSelected: selected.add,
                labelResolver: (source) => '$language:$source',
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('English:编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('English:切换场景中对象标签的显示'));
    await tester.pump();
    expect(selected.last, ConstructionTool.showHideLabels);
    expect(find.text('English:命令：English:切换场景中对象标签的显示'), findsOneWidget);

    update(() => language = 'French');
    await tester.pump();
    expect(find.text('French:命令：French:切换场景中对象标签的显示'), findsOneWidget);

    await tester.tap(find.byTooltip('French:切换到标准等轴测视图'));
    await tester.pump();
    expect(selected.last, ConstructionTool.viewDirection);
    expect(find.text('French:命令：French:切换到标准等轴测视图'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('French:命令：French:切换到标准等轴测视图'), findsNothing);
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

    await tester.tap(find.byTooltip('en:3D 视图设置'));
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
      await tester.tap(find.byTooltip('结束工具，返回移动'));
      await tester.pumpAndSettle();
      expect(key.currentState!.activeTool, ConstructionTool.move);
      expect(tester.takeException(), isNull);
    },
  );
}
