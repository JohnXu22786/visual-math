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

  testWidgets('resolved instruction flag does not skip fallback tooltip', (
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
      findsOneWidget,
    );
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
