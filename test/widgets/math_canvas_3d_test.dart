import 'dart:ui' show Paragraph;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

class _CountingCanvas extends Fake implements Canvas {
  int lines = 0;
  int circles = 0;
  int paths = 0;
  int paragraphs = 0;

  @override
  void drawPath(Path path, Paint paint) => paths++;

  @override
  void drawParagraph(Paragraph paragraph, Offset offset) => paragraphs++;

  @override
  void drawCircle(Offset center, double radius, Paint paint) {
    circles++;
  }

  final segments = <(Offset, Offset)>[];

  @override
  void drawRect(Rect rect, Paint paint) {}

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {
    lines++;
    segments.add((p1, p2));
    if (lines > 202) throw StateError('Grid has too many lines');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MathCanvas3D - initial state', () {
    testWidgets('construction instruction uses the host label resolver', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                labelResolver: (source) => source == '选择底面第一个顶点'
                    ? 'Select the first base vertex'
                    : source,
              ),
            ),
          ),
        ),
      );
      key.currentState!.setTool(ConstructionTool.pyramid);

      expect(
        key.currentState!.constructionInstruction,
        'Select the first base vertex',
      );
    });

    testWidgets(
      'known construction prompts use their specific English fallback',
      (tester) async {
        final key = GlobalKey<MathCanvas3DState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 400,
                child: MathCanvas3D(
                  key: key,
                  labelResolver: (source) => source,
                  constructionFallbackToEnglish: true,
                ),
              ),
            ),
          ),
        );
        key.currentState!.setTool(ConstructionTool.pyramid);

        expect(
          key.currentState!.constructionInstruction,
          'Select the first base vertex',
        );
      },
    );

    testWidgets('unmapped construction prompts use a generic fallback', (
      tester,
    ) async {
      final originalWorkflow =
          ConstructionWorkflow.workflows[ConstructionTool.pyramid]!;
      ConstructionWorkflow.workflows[ConstructionTool.pyramid] =
          const ConstructionWorkflow(
            tool: ConstructionTool.pyramid,
            steps: [
              ConstructionStep(
                instruction: '选择一个未映射的构造步骤',
                instructionEn: 'Continue construction',
              ),
            ],
          );
      addTearDown(() {
        ConstructionWorkflow.workflows[ConstructionTool.pyramid] =
            originalWorkflow;
      });

      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                labelResolver: (source) => source,
                constructionFallbackToEnglish: true,
              ),
            ),
          ),
        ),
      );
      key.currentState!.setTool(ConstructionTool.pyramid);

      expect(
        key.currentState!.constructionInstruction,
        'Select the next point for this construction.',
      );
    });

    testWidgets(
      'untranslated validation errors keep their specific English guidance',
      (tester) async {
        final key = GlobalKey<MathCanvas3DState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 400,
                child: MathCanvas3D(
                  key: key,
                  currentTool: ConstructionTool.segment,
                  labelResolver: (source) => source,
                  constructionFallbackToEnglish: true,
                ),
              ),
            ),
          ),
        );
        final construction = key.currentState!.constructionState!;
        construction.addPoint(const Point3D(0, 0, 0));
        construction.addPoint(const Point3D(0, 0, 0));

        expect(construction.validationMessage, '两点不能重合，请重新选择第二个点');
        expect(
          key.currentState!.constructionInstruction,
          'The two points cannot coincide. Select the second point again.',
        );
      },
    );

    testWidgets('identity resolver preserves Chinese construction prompts', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(key: key, labelResolver: (source) => source),
            ),
          ),
        ),
      );
      key.currentState!.setTool(ConstructionTool.pyramid);

      expect(key.currentState!.constructionInstruction, '选择底面第一个顶点');
    });

    testWidgets(
      'construction instructions update when the host language changes',
      (tester) async {
        var english = true;
        var currentTool = ConstructionTool.move;
        String resolve(String source) => source == '选择底面第一个顶点' && english
            ? 'Select the first base vertex'
            : source;
        final key = GlobalKey<MathCanvas3DState>();
        late StateSetter update;
        Widget app() => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return SizedBox(
                  width: 400,
                  height: 400,
                  child: MathCanvas3D(
                    key: key,
                    currentTool: currentTool,
                    labelResolver: resolve,
                  ),
                );
              },
            ),
          ),
        );

        await tester.pumpWidget(app());
        currentTool = ConstructionTool.pyramid;
        update(() {});
        await tester.pumpAndSettle();
        expect(
          key.currentState!.constructionInstruction,
          'Select the first base vertex',
        );

        english = false;
        update(() {});
        await tester.pump();
        expect(key.currentState!.constructionInstruction, '选择底面第一个顶点');
      },
    );

    testWidgets('generated object labels follow host language changes', (
      tester,
    ) async {
      var english = true;
      String resolve(String source) =>
          source == '直线1' && english ? 'Line1' : source;
      final generatedLine = Object3D.line(
        const Point3D(-1, 0, 0),
        const Point3D(1, 0, 0),
        label: 'Line1',
      ).copyWith(generatedLabelSource: '直线1');
      final key = GlobalKey<MathCanvas3DState>();
      late StateSetter update;
      Widget app() => MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return SizedBox(
                width: 400,
                height: 400,
                child: MathCanvas3D(
                  key: key,
                  initialObjects: [generatedLine],
                  labelResolver: resolve,
                ),
              );
            },
          ),
        ),
      );
      MathCanvas3DPainter canvasPainter() =>
          tester
                  .widget<CustomPaint>(
                    find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is MathCanvas3DPainter,
                    ),
                  )
                  .painter!
              as MathCanvas3DPainter;

      await tester.pumpWidget(app());
      await tester.tapAt(const Offset(200, 200));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('solid-style-controls')),
        findsOneWidget,
      );
      expect(find.text('Line1'), findsOneWidget);
      final englishPainter = canvasPainter();
      expect(englishPainter.resolvedGeneratedLabels, ['Line1']);

      english = false;
      update(() {});
      await tester.pump();
      expect(find.text('直线1'), findsOneWidget);
      expect(key.currentState!.objects.single.label, 'Line1');
      final chinesePainter = canvasPainter();
      expect(chinesePainter.resolvedGeneratedLabels, ['直线1']);
      expect(chinesePainter.shouldRepaint(englishPainter), isTrue);
    });

    testWidgets('canvas is ready callback fires', (tester) async {
      bool ready = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(onReady: () => ready = true),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(ready, isTrue);
    });
  });

  group('MathCanvas3D - camera controls', () {
    testWidgets('orbit with drag does not crash', (tester) async {
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(key: key),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // Simulate a drag gesture (orbit)
      await tester.drag(find.byType(MathCanvas3D), const Offset(50, 30));
      await tester.pump();
      // Should not crash after drag
      expect(find.byType(MathCanvas3D), findsOneWidget);
    });

    testWidgets('resetView restores default camera', (tester) async {
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(key: key),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final state = key.currentState!;
      // Get initial camera
      final initialCamera = state.camera;
      // Drag to orbit
      await tester.drag(find.byType(MathCanvas3D), const Offset(100, 50));
      await tester.pump();
      // Camera should have changed
      final afterDrag = state.camera;
      expect(afterDrag.theta, isNot(closeTo(initialCamera.theta, 1e-10)));
      // Reset
      state.resetView();
      await tester.pump();
      // Camera should be back to initial
      expect(state.camera.distance, closeTo(initialCamera.distance, 1e-10));
    });

    testWidgets('fitToView keeps camera finite for extreme finite points', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      final state = key.currentState!;
      state.setObjects([
        Object3D.point(const Point3D(1e308, 0, 0)),
        Object3D.point(const Point3D(1.1e308, 0, 0)),
      ]);
      state.fitToView();

      expect(state.camera.target.x, closeTo(1.05e308, 1e293));
      expect(state.camera.target.x.isFinite, isTrue);
      expect(state.camera.target.y.isFinite, isTrue);
      expect(state.camera.target.z.isFinite, isTrue);
      expect(state.camera.distance.isFinite, isTrue);
      expect(state.camera.position.x.isFinite, isTrue);
      expect(state.camera.position.y.isFinite, isTrue);
      expect(state.camera.position.z.isFinite, isTrue);

      final fittedCamera = state.camera;
      state.setObjects([
        Object3D.point(const Point3D(1e308, 1e308, 1e308)),
        Object3D.point(const Point3D(1.0000000000000002e308, 1e308, 1e308)),
      ]);
      state.fitToView();

      expect(state.camera.target, fittedCamera.target);
      expect(state.camera.distance, fittedCamera.distance);

      state.setProjectionType(ProjectionType.perspective);
      state.setObjects([
        Object3D.point(const Point3D(1.6e308, 0, 0)),
        Object3D.point(const Point3D(1.79e308, 0, 0)),
      ]);
      state.fitToView();

      expect(state.camera.target, fittedCamera.target);
      expect(state.camera.distance, fittedCamera.distance);

      state.setObjects([
        Object3D.point(const Point3D(-double.maxFinite, 0, 0)),
        Object3D.point(const Point3D(double.maxFinite, 0, 0)),
      ]);
      state.fitToView();

      expect(state.camera.target, fittedCamera.target);
      expect(state.camera.distance, fittedCamera.distance);
    });
  });

  group('MathCanvas3D - objects', () {
    testWidgets('renders the initial scene supplied by the host', (
      tester,
    ) async {
      final initialObject = Object3D.point(
        const Point3D(1, 2, 3),
        label: 'host point',
      );
      List<Object3D>? sceneUpdate;
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                initialObjects: [initialObject],
                initialCamera: const Camera3D(distance: 12),
                onSceneUpdated: (objects) => sceneUpdate = objects,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(key.currentState!.objects, [initialObject]);
      expect(key.currentState!.camera.distance, 12);
      key.currentState!.setCamera(const Camera3D(distance: 20));
      key.currentState!.setObjects(const []);
      await tester.pump();
      expect(sceneUpdate, isEmpty);
      key.currentState!.resetView();
      await tester.pump();
      expect(key.currentState!.camera.distance, 12);
    });

    testWidgets('setSurface adds a surface mesh', (tester) async {
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      final state = key.currentState!;
      state.setSurface(
        vertices: [Point3D(0, 0, 0), Point3D(1, 0, 0), Point3D(0, 1, 0)],
        indices: [0, 1, 2],
        color: 0x800000FF,
      );
      await tester.pump();
      expect(state.objectCount, 1);
    });
  });

  group('MathCanvas3D - callbacks', () {
    testWidgets('onSceneUpdated fires after dragging an existing point', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvas3DState>();
      List<Object3D>? sceneUpdate;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                initialObjects: const [
                  Object3D.point(Point3D(1, 1, 2), label: 'P'),
                ],
                onSceneUpdated: (objects) => sceneUpdate = objects,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final state = key.currentState!;
      final start = worldToScreen(
        state.objects.single.point,
        state.camera,
        Projection3D.parallel(width: 400, height: 400, scale: 6),
      );
      await tester.tapAt(Offset(start.x, start.y));
      await tester.pump();
      final pointer = await tester.startGesture(
        Offset(start.x, start.y),
        kind: PointerDeviceKind.mouse,
      );
      await pointer.moveBy(const Offset(0, -40));
      await pointer.up();
      await tester.pump();

      expect(sceneUpdate, isNotNull);
      expect(sceneUpdate!.single.point, isNot(const Point3D(1, 1, 2)));
    });

    testWidgets('onSceneUpdated fires after a construction adds an object', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvas3DState>();
      List<Object3D>? sceneUpdate;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                currentTool: ConstructionTool.line,
                labelResolver: (source) => source == '直线' ? 'Line' : source,
                onSceneUpdated: (objects) => sceneUpdate = objects,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tapAt(const Offset(150, 200));
      await tester.pump();
      await tester.tapAt(const Offset(250, 200));
      await tester.pump();

      expect(sceneUpdate, hasLength(1));
      expect(sceneUpdate!.single.type, Object3DType.line);
      expect(sceneUpdate!.single.label, 'Line1');
    });

    testWidgets('measurement labels use the host translation', (tester) async {
      final key = GlobalKey<MathCanvas3DState>();
      List<Object3D>? sceneUpdate;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                currentTool: ConstructionTool.distance,
                labelResolver: (source) => source.startsWith('长度 ')
                    ? 'Length ${source.substring('长度 '.length)}'
                    : source,
                onSceneUpdated: (objects) => sceneUpdate = objects,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tapAt(const Offset(150, 200));
      await tester.pump();
      await tester.tapAt(const Offset(250, 200));
      await tester.pump();

      expect(sceneUpdate, hasLength(1));
      expect(sceneUpdate!.single.label, startsWith('Length '));
    });

    testWidgets('onSceneUpdated returns immutable object geometry', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvas3DState>();
      List<Object3D>? sceneUpdate;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                onSceneUpdated: (objects) => sceneUpdate = objects,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final vertices = <Point3D>[
        const Point3D(0, 0, 0),
        const Point3D(1, 0, 0),
        const Point3D(0, 1, 0),
      ];
      key.currentState!.setObjects([
        Object3D.surface(vertices: vertices, indices: [0, 1, 2]),
      ]);

      expect(
        () => sceneUpdate!.single.vertices.add(const Point3D(2, 2, 2)),
        throwsUnsupportedError,
      );
      expect(vertices, hasLength(3));
      expect(key.currentState!.objects.single.vertices, hasLength(3));
    });

    testWidgets('onSceneUpdated fires once for an actual object action', (
      tester,
    ) async {
      var sceneUpdateCount = 0;
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                currentTool: ConstructionTool.intersectionPoint,
                initialObjects: const [
                  Object3D.point(Point3D(0, 0, 0), label: 'P'),
                ],
                onSceneUpdated: (_) => sceneUpdateCount++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final state = key.currentState!;
      final projected = worldToScreen(
        state.objects.single.point,
        state.camera,
        Projection3D.parallel(width: 400, height: 400, scale: 6),
      );
      final screenPoint = Offset(projected.x, projected.y);
      await tester.tapAt(screenPoint);
      await tester.pump();
      expect(sceneUpdateCount, 0);

      state.setTool(ConstructionTool.deleteObject);
      await tester.tapAt(screenPoint);
      await tester.pump();
      expect(state.objects, isEmpty);
      expect(sceneUpdateCount, 1);
    });

    testWidgets('onSceneUpdated ignores copy-style actions with no change', (
      tester,
    ) async {
      var legacyCallbackCount = 0;
      var sceneUpdateCount = 0;
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                currentTool: ConstructionTool.copyStyle,
                initialObjects: const [
                  Object3D.point(Point3D(0, 0, 0), label: 'P'),
                ],
                onSceneChanged: () => legacyCallbackCount++,
                onSceneUpdated: (_) => sceneUpdateCount++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final state = key.currentState!;
      final projected = worldToScreen(
        state.objects.single.point,
        state.camera,
        Projection3D.parallel(width: 400, height: 400, scale: 6),
      );
      final screenPoint = Offset(projected.x, projected.y);
      await tester.tapAt(screenPoint);
      await tester.pump();
      await tester.tapAt(screenPoint);
      await tester.pump();

      expect(legacyCallbackCount, 2);
      expect(sceneUpdateCount, 0);
    });

    testWidgets(
      'tool commands preserve legacy callback without scene payload',
      (tester) async {
        var legacyCallbackCount = 0;
        var sceneUpdateCount = 0;
        final key = GlobalKey<MathCanvas3DState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 400,
                child: MathCanvas3D(
                  key: key,
                  onSceneChanged: () => legacyCallbackCount++,
                  onSceneUpdated: (_) => sceneUpdateCount++,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        key.currentState!.performToolCommand(ConstructionTool.showHideLabels);
        expect(legacyCallbackCount, 1);
        expect(sceneUpdateCount, 0);
      },
    );

    testWidgets('onViewportChange fires after resetView', (tester) async {
      bool viewportChanged = false;
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: MathCanvas3D(
                key: key,
                onViewportChange: () => viewportChanged = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      key.currentState!.resetView();
      await tester.pump();

      expect(viewportChanged, isTrue);
    });
  });

  group('MathCanvas3DPainter', () {
    test('reference geometry behind the camera is hidden in perspective', () {
      _CountingCanvas paint(ProjectionType projection) {
        final canvas = _CountingCanvas();
        MathCanvas3DPainter(
          cameraDistance: 1,
          cameraTheta: 0,
          cameraPhi: -1.5,
          cameraTarget: const Point3D(0, 0, 20),
          projectionType: projection,
          showPlane: true,
          showGrid: true,
          showAxes: true,
        ).paint(canvas, const Size(400, 400));
        return canvas;
      }

      final perspective = paint(ProjectionType.perspective);
      expect(perspective.paths, 0);
      expect(perspective.lines, 0);
      expect(perspective.circles, 0);
      expect(perspective.paragraphs, 0);

      final parallel = paint(ProjectionType.parallel);
      expect(parallel.paths, greaterThan(0));
      expect(parallel.lines, greaterThan(0));
      expect(parallel.circles, 1);
      expect(parallel.paragraphs, greaterThan(0));
    });

    test('perspective points respect the near plane', () {
      int paintPoint(double y, ProjectionType projectionType) {
        final canvas = _CountingCanvas();
        MathCanvas3DPainter(
          cameraTheta: 0,
          cameraPhi: 0,
          projectionType: projectionType,
          showAxes: false,
          showPlane: false,
          showGrid: false,
          showLabels: false,
          objects: [Object3D.point(Point3D(0, y, 0))],
        ).paint(canvas, const Size(400, 400));
        return canvas.circles;
      }

      expect(paintPoint(9.95, ProjectionType.perspective), 0);
      expect(paintPoint(9.8, ProjectionType.perspective), 1);
      expect(paintPoint(9.95, ProjectionType.parallel), 1);
    });

    test('clipped selected points do not draw guides', () {
      final canvas = _CountingCanvas();
      const point = Object3D.point(Point3D(0, 9.95, 0));
      MathCanvas3DPainter(
        cameraTheta: 0,
        cameraPhi: 0,
        projectionType: ProjectionType.perspective,
        showAxes: false,
        showPlane: false,
        showGrid: false,
        showLabels: false,
        objects: const [point],
        selectedPoint: point,
      ).paint(canvas, const Size(400, 400));
      expect(canvas.circles, 0);
      expect(canvas.lines, 0);
    });

    test('selected point ground guides clip at the near depth plane', () {
      const point = Object3D.point(Point3D(0, 20, 20));
      const target = Point3D.origin;
      const cameraDistance = 10.0;
      const cameraTheta = 0.0;
      const cameraPhi = -0.8;
      final canvas = _CountingCanvas();
      const size = Size(400, 400);
      MathCanvas3DPainter(
        cameraDistance: cameraDistance,
        cameraTheta: cameraTheta,
        cameraPhi: cameraPhi,
        cameraTarget: target,
        projectionType: ProjectionType.perspective,
        showAxes: false,
        showPlane: false,
        showGrid: false,
        showLabels: false,
        objects: const [point],
        selectedPoint: point,
      ).paint(canvas, size);

      final camera = Camera3D(
        target: target,
        distance: cameraDistance,
        theta: cameraTheta,
        phi: cameraPhi,
      );
      final projection = Projection3D.perspective(
        width: size.width,
        height: size.height,
      );
      final pointScreen = worldToScreen(point.point, camera, projection);
      final ground = Point3D(point.point.x, point.point.y, 0);
      final pointDepth = pointScreen.z;
      final groundDepth = worldToScreen(ground, camera, projection).z;
      expect(pointDepth, greaterThan(projection.near));
      expect(groundDepth, lessThan(projection.near));

      final clippedFraction =
          (projection.near - pointDepth) / (groundDepth - pointDepth);
      final clippedGround =
          point.point + (ground - point.point) * clippedFraction;
      final clippedScreen = worldToScreen(clippedGround, camera, projection);
      final selectedCenter = Offset(pointScreen.x, pointScreen.y);
      final expectedGuideEnd = Offset(clippedScreen.x, clippedScreen.y);
      expect(
        canvas.segments.any(
          (segment) =>
              (segment.$1 - selectedCenter).distance < 1e-6 &&
              (segment.$2 - expectedGuideEnd).distance < 1e-5,
        ),
        isTrue,
      );
      expect(
        canvas.segments.every(
          (segment) =>
              segment.$1.dx.isFinite &&
              segment.$1.dy.isFinite &&
              segment.$2.dx.isFinite &&
              segment.$2.dy.isFinite,
        ),
        isTrue,
      );
    });

    test('grid lines stay on world coordinates after fractional pans', () {
      for (final distance in [10.0, 10.2, 100.0]) {
        for (final target in [
          Point3D.origin,
          const Point3D(0.3, -0.7, 0),
          const Point3D(-2.3, 1.7, 0),
        ]) {
          final canvas = _CountingCanvas();
          MathCanvas3DPainter(
            cameraDistance: distance,
            cameraTarget: target,
            projectionType: ProjectionType.perspective,
            showGrid: true,
            showPlane: false,
            showAxes: false,
          ).paint(canvas, const Size(400, 400));
          final camera = Camera3D(target: target, distance: distance);
          final projection = Projection3D.perspective(width: 400, height: 400);
          final range = distance * 1.5;
          final step = distance == 100 ? 3.0 : 1.0;
          for (final coordinates in [
            (0.0, 0.0),
            (step, step),
            (
              ((target.y + range) / step).floor() * step,
              ((target.x + range) / step).floor() * step,
            ),
          ]) {
            for (final endpoints in [
              (
                Point3D(target.x - range, coordinates.$1, 0),
                Point3D(target.x + range, coordinates.$1, 0),
              ),
              (
                Point3D(coordinates.$2, target.y - range, 0),
                Point3D(coordinates.$2, target.y + range, 0),
              ),
            ]) {
              var start = endpoints.$1;
              var end = endpoints.$2;
              final startDepth = worldToScreen(start, camera, projection).z;
              final endDepth = worldToScreen(end, camera, projection).z;
              if (startDepth < projection.near && endDepth < projection.near) {
                continue;
              }
              final delta = end - start;
              if (startDepth < projection.near) {
                start =
                    start +
                    delta *
                        ((projection.near - startDepth) /
                            (endDepth - startDepth));
              } else if (endDepth < projection.near) {
                end =
                    start +
                    delta *
                        ((projection.near - startDepth) /
                            (endDepth - startDepth));
              }
              final a = worldToScreen(start, camera, projection);
              final b = worldToScreen(end, camera, projection);
              expect(
                canvas.segments.any(
                  (line) =>
                      (line.$1 - Offset(a.x, a.y)).distance < 1e-6 &&
                      (line.$2 - Offset(b.x, b.y)).distance < 1e-6,
                ),
                isTrue,
              );
            }
          }
        }
      }
    });

    test('grid rendering remains bounded at large camera distances', () {
      for (final distance in [10.0, 10000.0, 1e20, double.maxFinite]) {
        final canvas = _CountingCanvas();
        MathCanvas3DPainter(
          cameraDistance: distance,
          cameraTarget: const Point3D(1e20, 1e20, 0),
          showGrid: true,
          showPlane: false,
          showAxes: false,
        ).paint(canvas, const Size(400, 400));
        expect(canvas.lines, inInclusiveRange(1, 202));
      }
    });

    test('painter shouldRepaint returns true when camera changes', () {
      const painter1 = MathCanvas3DPainter(
        cameraDistance: 10,
        cameraTheta: 0,
        cameraPhi: 0.785,
      );
      const painter2 = MathCanvas3DPainter(
        cameraDistance: 20,
        cameraTheta: 0,
        cameraPhi: 0.785,
      );
      expect(painter1.shouldRepaint(painter2), isTrue);
    });

    test('painter shouldRepaint returns false for same values', () {
      const painter1 = MathCanvas3DPainter(
        cameraDistance: 10,
        cameraTheta: 0,
        cameraPhi: 0.785,
      );
      const painter2 = MathCanvas3DPainter(
        cameraDistance: 10,
        cameraTheta: 0,
        cameraPhi: 0.785,
      );
      expect(painter1.shouldRepaint(painter2), isFalse);
    });

    test('painter shouldRepaint returns true when objects are replaced', () {
      const painter1 = MathCanvas3DPainter(
        objects: [Object3D.point(Point3D(1, 2, 3))],
      );
      const painter2 = MathCanvas3DPainter();
      expect(painter1.shouldRepaint(painter2), isTrue);
    });

    test('painter shouldRepaint detects in-place object changes', () {
      final objects = <Object3D>[];
      final painter1 = MathCanvas3DPainter(
        cameraDistance: 10,
        cameraTheta: 0,
        cameraPhi: 0.785,
        objects: objects,
        objectsVersion: 1,
      );
      objects.add(const Object3D.point(Point3D(1, 2, 3)));
      final painter2 = MathCanvas3DPainter(
        cameraDistance: 10,
        cameraTheta: 0,
        cameraPhi: 0.785,
        objects: objects,
        objectsVersion: 0,
      );
      expect(painter1.shouldRepaint(painter2), isTrue);
    });
  });
}
