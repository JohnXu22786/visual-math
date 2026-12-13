import 'dart:ui' show Tristate;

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

  testWidgets(
    'compact toolbar exposes the complete group menu and selected tools',
    (tester) async {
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
        tester.getSize(find.byType(Math3DToolbar)).height,
        lessThanOrEqualTo(60),
      );
      expect(find.byType(DropdownButton<ToolGroup>), findsOneWidget);
      expect(find.text('移动 · 拖动点移动对象；点击已选点切换平面/高度移动；空白处拖动旋转视图'), findsNothing);
      final moveFinder = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.icon is Icon &&
            (widget.icon as Icon).icon ==
                ToolInfo.all[ConstructionTool.move]!.iconData,
      );
      final move = tester.widget<IconButton>(moveFinder);
      expect(move.style!.backgroundColor!.resolve({}), isNotNull);
      final semantics = tester.ensureSemantics();
      try {
        expect(
          tester
              .getSemantics(
                find.bySemanticsLabel(
                  ToolInfo.all[ConstructionTool.move]!.name,
                ),
              )
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
      } finally {
        semantics.dispose();
      }
      await tester.tap(find.byType(PopupMenuButton<ConstructionTool>));
      await tester.pumpAndSettle();
      for (final tool in ToolGroup.basic.tools) {
        expect(find.text(ToolInfo.all[tool]!.name), findsOneWidget);
      }
      await tester.tap(find.text(ToolInfo.all[ConstructionTool.cube]!.name));
      await tester.pumpAndSettle();
      expect(active, ConstructionTool.cube);
      expect(tester.takeException(), isNull);
    },
  );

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
