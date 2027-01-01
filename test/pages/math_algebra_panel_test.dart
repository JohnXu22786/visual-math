import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    'scene algebra row reflects stored values and toggles visibility',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathDrawingPage(
              controller: controller,
              initialShowWebView: false,
              options: const MathWorkspaceOptions(
                showScaffold: false,
                showViewSelector: false,
              ),
              initialDocument: MathDrawingDocument(
                name: 'algebra',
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
                      id: 'point-a',
                      kind: 'point',
                      label: 'A',
                      parameters: const {'x': 2, 'y': -3},
                      payload: const {'mode': '2D'},
                    ),
                    MathSceneRecord(
                      id: 'dependent',
                      kind: 'measurement',
                      dependencyIds: const ['point-a'],
                      payload: const {'mode': '2D', 'value': '5'},
                    ),
                    MathSceneRecord(
                      id: 'default-mode',
                      kind: 'point',
                      label: 'C',
                      parameters: const {'x': 7, 'y': 8},
                      payload: const {'mode': 42},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('A'), findsOneWidget);
      expect(find.textContaining('(2, -3)'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.textContaining('(7, 8)'), findsOneWidget);
      await tester.tap(find.byTooltip('对象操作：A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('隐藏对象'));
      await tester.pumpAndSettle();

      expect(controller.sceneRecords.first.visible, isFalse);
      await tester.tap(find.byTooltip('撤销场景操作'));
      await tester.pumpAndSettle();
      expect(controller.sceneRecords.first.visible, isTrue);
      await tester.tap(find.byTooltip('重做场景操作'));
      await tester.pumpAndSettle();
      expect(controller.sceneRecords.first.visible, isFalse);

      await tester.tap(find.byTooltip('对象操作：A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名对象'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'B');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(controller.sceneRecords.first.label, 'B');

      await tester.tap(find.byTooltip('对象操作：B'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除对象').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 个关联对象'), findsOneWidget);
      await tester.tap(find.text('删除对象').last);
      await tester.pumpAndSettle();
      expect(controller.sceneRecords.map((record) => record.id), [
        'default-mode',
      ]);
      await tester.tap(find.byTooltip('撤销场景操作'));
      await tester.pumpAndSettle();
      expect(controller.sceneRecords.map((record) => record.id), [
        'point-a',
        'dependent',
        'default-mode',
      ]);
    },
  );

  testWidgets('3D algebra row shows coordinates from the native scene object', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathDrawingPage(
            controller: controller,
            initialShowWebView: false,
            options: const MathWorkspaceOptions(
              showScaffold: false,
              initialView: ViewMode.mode3D,
              show2D: false,
            ),
            initialDocument: MathDrawingDocument(
              name: 'space',
              drawing: MathDrawingSnapshot(
                formulas: const [],
                parameters: const {},
                activeView: ViewMode.mode3D,
                activeTool: ConstructionTool.move,
                viewport2D: Viewport.defaultViewport(),
                camera3D: const Camera3D(),
                projection3D: ProjectionType.parallel,
                scene3D: [
                  Object3D.point(
                    const Point3D(9, 9, 9),
                    label: 'formula plot',
                  ).copyWith(formulaRowId: 'formula-1'),
                  Object3D.point(const Point3D(1, 2, 3), label: 'P'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    controller.restore(
      MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: [
          Object3D.point(
            const Point3D(9, 9, 9),
            label: 'formula plot',
          ).copyWith(formulaRowId: 'formula-1'),
          Object3D.point(const Point3D(1, 2, 3), label: 'P'),
          const Object3D.sphere(radius: 2, label: 'S'),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.scene3D, hasLength(2));
    await tester.tap(find.text('公式').first);
    await tester.pumpAndSettle();
    expect(find.text('P'), findsOneWidget);
    expect(find.text('S'), findsOneWidget);
    expect(find.text('球面'), findsOneWidget);
    expect(find.text('formula plot'), findsNothing);
    expect(find.textContaining('(1, 2, 3)'), findsOneWidget);
  });

  testWidgets('3D algebra edits preserve native scene relationships', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvas3DState>();
    final target = Object3D.point(const Point3D(0, 0, 0))
        .copyWith(documentId: 'target');
    final attached = Object3D.point(const Point3D(1, 1, 1))
        .copyWith(documentId: 'attached');
    final dependent = Object3D.point(const Point3D(2, 2, 2))
        .copyWith(documentId: 'dependent');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathCanvas3D(
            key: key,
            currentTool: ConstructionTool.move,
            initialObjects: [target, attached, dependent],
          ),
        ),
      ),
    );
    final state = key.currentState!;
    state.restoreDocumentRelationships(
      pointAttachments: const [
        PointAttachment(pointId: 'attached', targetId: 'target'),
      ],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'dependent',
          tool: ConstructionTool.line,
          inputPoints: const [],
          sourcePointIds: ['target'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 3,
        ),
      ],
    );

    state.replaceObject(target, target.copyWith(label: 'renamed'));

    expect(state.documentPointAttachments.single.pointId, 'attached');
    expect(state.documentPointAttachments.single.targetId, 'target');
    expect(state.documentConstructionDependencies.single.objectId, 'dependent');
    expect(state.documentConstructionDependencies.single.sourcePointIds, [
      'target',
    ]);
  });

  testWidgets('algebra action targets remain usable at 320dp with large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.7)),
          child: Scaffold(
            body: MathDrawingPage(
              initialShowWebView: false,
              options: MathWorkspaceOptions(
                sceneValueResolver: (record, mode) =>
                    record.id == 'long-name' ? '$mode computed' : null,
              ),
              initialDocument: MathDrawingDocument(
                name: 'narrow',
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
                      id: 'long-name',
                      kind: 'point',
                      label: 'A point with a long localized label',
                      parameters: const {'x': 123.456, 'y': -987.654},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final menu = find.byTooltip('对象操作：A point with a long localized label');
    expect(find.text('2D computed'), findsOneWidget);
    expect(tester.getSize(menu).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unlabeled scene kinds use the host translation', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathDrawingPage(
            initialShowWebView: false,
            options: MathWorkspaceOptions(
              presentation: MathWorkspacePresentation(
                labels: MathWorkspaceLabels(
                  translate: (source) => source == 'point' ? '点' : source,
                ),
              ),
            ),
            initialDocument: MathDrawingDocument(
              name: 'translated',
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
                    id: 'unlabeled',
                    kind: 'point',
                    parameters: const {'x': 1, 'y': 2},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('点'), findsOneWidget);
    expect(find.byTooltip('对象操作：点'), findsOneWidget);
  });

  testWidgets('scene rows keep the formula tab available for a custom host', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathDrawingPage(
            controller: controller,
            initialShowWebView: false,
            options: const MathWorkspaceOptions(
              showScaffold: false,
              showFormulaEditor: false,
              showParameterControls: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Host point'), findsNothing);

    controller.restore(
      MathDrawingSnapshot(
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
            id: 'host-point',
            kind: 'point',
            label: 'Host point',
            parameters: const {'x': 4, 'y': 9},
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Host point'), findsOneWidget);
    expect(find.textContaining('(4, 9)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new host records reopen an unavailable formula panel', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathDrawingPage(
            controller: controller,
            initialShowWebView: false,
            options: const MathWorkspaceOptions(
              showScaffold: false,
              showFormulaEditor: false,
              showParameterControls: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Late point'), findsNothing);

    controller.setSceneRecord(
      MathSceneRecord(
        id: 'late-point',
        kind: 'point',
        label: 'Late point',
        parameters: const {'x': 4, 'y': 9},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Late point'), findsOneWidget);
    expect(find.textContaining('(4, 9)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid serialized slider does not block document restore', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathDrawingPage(
            controller: controller,
            initialShowWebView: false,
            options: const MathWorkspaceOptions(showScaffold: false),
            initialDocument: MathDrawingDocument(
              name: 'legacy slider',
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
                    id: 'invalid-slider',
                    kind: 'slider',
                    label: 'A',
                    parameters: const {
                      'value': 1.0,
                      'min': 1.0,
                      'max': 1.0,
                      'step': 0.1,
                    },
                    payload: const {'mode': '2D', 'geometry': 'slider'},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
    expect(controller.sceneRecords.single.id, 'invalid-slider');
    expect(tester.takeException(), isNull);
  });
}
