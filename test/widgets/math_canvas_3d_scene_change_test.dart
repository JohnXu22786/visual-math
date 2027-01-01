import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  MathDrawingSnapshot reopen(MathCanvas3DState state) {
    final doc = MathDrawingDocument(
      name: 'space',
      drawing: MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: state.camera,
        projection3D: state.projectionType,
        showLabels3D: state.showLabels,
        scene3D: state.objects,
        pointAttachments3D: state.documentPointAttachments,
      ),
    );
    return MathDrawingDocument.decode(doc.encode()).drawing;
  }

  Future<MathCanvas3DState> setup(
    WidgetTester tester, {
    required VoidCallback onSceneChanged,
    ValueChanged<Object3D>? onObjectCreated,
  }) async {
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(
              key: key,
              onSceneChanged: onSceneChanged,
              onObjectCreated: onObjectCreated,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return key.currentState!;
  }

  testWidgets('volume measurement does not notify a scene change', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    state.setObjects([const Object3D.point(Point3D.origin)]);
    state.setTool(ConstructionTool.volume);
    await tester.pump();
    final beforeAction = sceneChanges;

    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    expect(sceneChanges, beforeAction);
  });

  testWidgets('volume tool reports the measured sphere volume', (tester) async {
    final state = await setup(tester, onSceneChanged: () {});
    state.setObjects(const [Object3D.sphere(radius: 1)]);
    state.setTool(ConstructionTool.volume);
    await tester.pump();

    await tester.tapAt(const Offset(400, 300));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('4.189'), findsOneWidget);
    expect(state.objects, hasLength(1));
  });

  testWidgets('first intersection source selection does not notify', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    state.setObjects([const Object3D.point(Point3D.origin)]);
    state.setTool(ConstructionTool.intersectionPoint);
    await tester.pump();
    final beforeAction = sceneChanges;

    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    expect(sceneChanges, beforeAction);
    expect(state.objects, hasLength(1));
  });

  testWidgets('toolbar selection creates a 3D point through a canvas tap', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final canvasKey = GlobalKey<MathCanvas3DState>();
    var activeTool = ConstructionTool.move;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                Math3DToolbar(
                  activeTool: activeTool,
                  onToolSelected: (tool) => setState(() => activeTool = tool),
                ),
                Expanded(
                  child: MathCanvas3D(key: canvasKey, currentTool: activeTool),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final points = find.widgetWithText(ChoiceChip, ToolGroup.points.label);
    await tester.ensureVisible(points);
    await tester.tap(points);
    await tester.pumpAndSettle();
    final point = find.text(ToolInfo.all[ConstructionTool.point]!.name);
    await tester.ensureVisible(point);
    await tester.tap(point);
    await tester.pumpAndSettle();
    expect(activeTool, ConstructionTool.point);
    expect(canvasKey.currentState!.constructionInstruction, isNotEmpty);

    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pumpAndSettle();
    expect(canvasKey.currentState!.objects, hasLength(1));
    expect(canvasKey.currentState!.objects.single.type, Object3DType.point);
  });

  testWidgets('text tool stores entered text at the tapped position', (
    tester,
  ) async {
    final state = await setup(tester, onSceneChanged: () {});
    state.setTool(ConstructionTool.text);
    await tester.pump();

    await tester.tapAt(const Offset(400, 300));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'A label');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();

    expect(state.objects, hasLength(1));
    expect(state.objects.single.isTextAnnotation, isTrue);
    expect(reopen(state).scene3D.single.label, 'A label');
  });

  testWidgets('pan and rotate view tools change their respective camera axes', (
    tester,
  ) async {
    final state = await setup(tester, onSceneChanged: () {});
    final initial = state.camera;
    state.setTool(ConstructionTool.panView);
    await tester.pump();
    await tester.dragFrom(const Offset(350, 300), const Offset(55, 25));
    await tester.pumpAndSettle();
    final panned = state.camera;
    expect(panned.target, isNot(initial.target));

    state.setTool(ConstructionTool.rotateView);
    await tester.pump();
    await tester.dragFrom(const Offset(350, 300), const Offset(55, 25));
    await tester.pumpAndSettle();
    final rotated = reopen(state).camera3D;
    expect(rotated.theta, isNot(panned.theta));
    expect(rotated.target, panned.target);
    state.performToolCommand(ConstructionTool.viewDirection);
    await tester.pumpAndSettle();
    await tester.tap(find.text('俯视 xOy'));
    await tester.pumpAndSettle();
    expect(reopen(state).camera3D.phi, isNot(rotated.phi));
  });

  testWidgets('tangent tool creates a line at a selected circle point', (
    tester,
  ) async {
    final state = await setup(tester, onSceneChanged: () {});
    final circle = ConstructionState(tool: ConstructionTool.circle);
    circle.addPoint(Point3D.origin);
    circle.addPoint(const Point3D(1, 0, 0));
    const point = Point3D(1, 0, 0);
    state.setObjects([Object3D.point(point), circle.result!]);
    state.setTool(ConstructionTool.tangentLine);
    await tester.pump();
    final projection = Projection3D.parallel(
      width: 800,
      height: 600,
      scale: state.camera.distance * 0.6,
    );
    for (final position in [point, const Point3D(0, 1, 0)]) {
      final screen = worldToScreen(position, state.camera, projection);
      await tester.tapAt(Offset(screen.x, screen.y));
      await tester.pumpAndSettle();
    }
    expect(state.objects, hasLength(3));
    final tangent = reopen(state).scene3D.last;
    expect(tangent.type, Object3DType.line);
    expect(tangent.label, contains('切线'));
    final tangentDirection = tangent.pointB - tangent.pointA;
    expect(tangent.pointA.x, closeTo(1, 1e-9));
    expect(tangent.pointB.x, closeTo(1, 1e-9));
    expect(tangentDirection.dot(point.toVector()), closeTo(0, 1e-9));
  });

  testWidgets('polar tool creates a finite line for a point inside a circle', (
    tester,
  ) async {
    final state = await setup(tester, onSceneChanged: () {});
    final circle = ConstructionState(tool: ConstructionTool.circle);
    circle.addPoint(Point3D.origin);
    circle.addPoint(const Point3D(2, 0, 0));
    const point = Point3D(0, 0.5, 0);
    state.setObjects([Object3D.point(point), circle.result!]);
    state.setTool(ConstructionTool.polarDiameter);
    await tester.pump();
    final projection = Projection3D.parallel(
      width: 800,
      height: 600,
      scale: state.camera.distance * 0.6,
    );
    for (final position in [point, const Point3D(0, 2, 0)]) {
      final screen = worldToScreen(position, state.camera, projection);
      await tester.tapAt(Offset(screen.x, screen.y));
      await tester.pumpAndSettle();
    }
    expect(state.objects, hasLength(3));
    final polar = reopen(state).scene3D.last;
    expect(polar.type, Object3DType.line);
    expect(polar.label, contains('极线'));
    expect(polar.pointA.y, closeTo(8, 1e-8));
    expect(polar.pointB.y, closeTo(8, 1e-8));
  });

  testWidgets(
    'disjoint spheres explain the missing curve without a scene change',
    (tester) async {
      var sceneChanges = 0;
      final state = await setup(tester, onSceneChanged: () => sceneChanges++);
      const spheres = [
        Object3D.sphere(center: Point3D(0, 0, -2), radius: 1),
        Object3D.sphere(center: Point3D(0, 0, 2), radius: 1),
      ];
      state.setObjects(spheres);
      state.setTool(ConstructionTool.intersectionCurve);
      await tester.pump();
      final beforeAction = sceneChanges;
      final projection = Projection3D.parallel(
        width: 800,
        height: 600,
        scale: state.camera.distance * 0.6,
      );

      for (final sphere in spheres) {
        expect(find.byType(SnackBar), findsNothing);
        final center = worldToScreen(
          sphere.sphereCenter,
          state.camera,
          projection,
        );
        await tester.tapAt(Offset(center.x, center.y));
        await tester.pumpAndSettle();
      }

      expect(find.text('这两个对象没有可显示的交线'), findsOneWidget);
      expect(state.objects, spheres);
      expect(sceneChanges, beforeAction);
    },
  );

  testWidgets('intersecting spheres create a finite 3D curve from two taps', (
    tester,
  ) async {
    final state = await setup(tester, onSceneChanged: () {});
    const spheres = [
      Object3D.sphere(center: Point3D(-1.5, 0, 0), radius: 2),
      Object3D.sphere(center: Point3D(1.5, 0, 0), radius: 2),
    ];
    state.setObjects(spheres);
    state.setTool(ConstructionTool.intersectionCurve);
    await tester.pump();
    final projection = Projection3D.parallel(
      width: 800,
      height: 600,
      scale: state.camera.distance * 0.6,
    );

    for (final sphere in spheres) {
      final center = worldToScreen(
        sphere.sphereCenter,
        state.camera,
        projection,
      );
      await tester.tapAt(Offset(center.x, center.y));
      await tester.pumpAndSettle();
    }

    expect(state.objects, hasLength(3));
    final intersection = reopen(state).scene3D.last;
    expect(intersection.type, Object3DType.curve);
    expect(intersection.vertices.length, greaterThan(2));
    expect(
      intersection.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );
    for (final point in intersection.vertices) {
      expect(point.distanceTo(spheres[0].sphereCenter), closeTo(2, 1e-8));
      expect(point.distanceTo(spheres[1].sphereCenter), closeTo(2, 1e-8));
    }
  });

  testWidgets('unfold action adds a planar net from a tapped tetrahedron', (
    tester,
  ) async {
    final state = await setup(tester, onSceneChanged: () {});
    const tetrahedron = Object3D.polyhedron(
      vertices: [
        Point3D(0, 0, 1),
        Point3D(-1, -1, -1),
        Point3D(1, -1, -1),
        Point3D(0, 1, -1),
      ],
      indices: [0, 2, 1, 0, 1, 3, 1, 2, 3, 2, 0, 3],
      label: 'T',
    );
    state.setObjects([tetrahedron]);
    state.setTool(ConstructionTool.unfoldNet);
    await tester.pump();
    final projection = Projection3D.parallel(
      width: 800,
      height: 600,
      scale: state.camera.distance * 0.6,
    );
    final faceCenter = worldToScreen(
      const Point3D(0, -1 / 3, -1 / 3),
      state.camera,
      projection,
    );

    await tester.tapAt(Offset(faceCenter.x, faceCenter.y));
    await tester.pumpAndSettle();

    expect(state.objects, hasLength(2));
    final net = reopen(state).scene3D.last;
    expect(net.type, Object3DType.polyhedron);
    expect(net.indices, hasLength(12));
    expect(net.label, '展开图');
    expect(
      net.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );
    final normal = (net.vertices[1] - net.vertices[0])
        .cross(net.vertices[2] - net.vertices[0])
        .normalized();
    for (final vertex in net.vertices.skip(1)) {
      expect(
        (vertex - net.vertices.first).dot(normal).abs(),
        lessThan(1e-9),
        reason: 'every triangle in the net must lie in one plane',
      );
    }
    for (var face = 0; face < net.indices.length; face += 3) {
      final originalFace = [
        tetrahedron.vertices[tetrahedron.indices[face]],
        tetrahedron.vertices[tetrahedron.indices[face + 1]],
        tetrahedron.vertices[tetrahedron.indices[face + 2]],
      ];
      final unfoldedFace = [
        net.vertices[net.indices[face]],
        net.vertices[net.indices[face + 1]],
        net.vertices[net.indices[face + 2]],
      ];
      for (var edge = 0; edge < 3; edge++) {
        expect(
          unfoldedFace[edge].distanceTo(unfoldedFace[(edge + 1) % 3]),
          closeTo(
            originalFace[edge].distanceTo(originalFace[(edge + 1) % 3]),
            1e-9,
          ),
          reason: 'unfolding must preserve each face edge length',
        );
      }
    }
  });

  testWidgets(
    'style and point attachment survive reopening before detachment',
    (tester) async {
      final state = await setup(tester, onSceneChanged: () {});
      const p = Point3D(0, 0, 2), a = Point3D(-2, 0, 0), b = Point3D(2, 0, 0);
      state.setObjects([
        const Object3D.point(p, color: 0xff123456).copyWith(documentId: 'p'),
        const Object3D.line(a, b).copyWith(documentId: 'line'),
      ]);
      Future<void> tap(Point3D point) async {
        final screen = worldToScreen(
          point,
          state.camera,
          Projection3D.parallel(
            width: 800,
            height: 600,
            scale: state.camera.distance * .6,
          ),
        );
        await tester.tapAt(Offset(screen.x, screen.y));
        await tester.pumpAndSettle();
      }

      state.setTool(ConstructionTool.copyStyle);
      await tester.pump();
      await tap(p);
      await tap(Point3D.origin);
      expect(state.objects.last.color, 0xff123456);
      state.setTool(ConstructionTool.attachDetachPoint);
      await tester.pump();
      await tap(p);
      await tap(Point3D.origin);
      expect(state.documentPointAttachments, hasLength(1));
      final restored = reopen(state);
      state.setObjects(restored.scene3D);
      state.restoreDocumentRelationships(
        pointAttachments: restored.pointAttachments3D,
        constructionDependencies: const [],
      );
      state.setTool(ConstructionTool.attachDetachPoint);
      await tester.pump();
      expect(state.objects.last.color, 0xff123456);
      expect(state.documentPointAttachments, hasLength(1));
      await tap(state.objects.first.point);
      expect(state.documentPointAttachments, isEmpty);
    },
  );

  testWidgets('visibility mutation notifies exactly once', (tester) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    state.setObjects([const Object3D.point(Point3D.origin)]);
    state.setTool(ConstructionTool.showHideObject);
    await tester.pump();
    final beforeAction = sceneChanges;

    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    expect(reopen(state).scene3D.single.visible, isFalse);
    expect(sceneChanges, beforeAction + 1);
  });

  testWidgets('delete ignores a hidden point until it is shown again', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    state.setObjects([const Object3D.point(Point3D.origin)]);

    Future<void> tapPoint(ConstructionTool tool) async {
      state.setTool(tool);
      await tester.pump();
      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
    }

    await tapPoint(ConstructionTool.showHideObject);
    expect(state.objects.single.visible, isFalse);
    final afterHide = sceneChanges;

    await tapPoint(ConstructionTool.deleteObject);
    expect(state.objects.single.visible, isFalse);
    expect(sceneChanges, afterHide);

    await tapPoint(ConstructionTool.showHideObject);
    expect(state.objects.single.visible, isTrue);
    await tapPoint(ConstructionTool.deleteObject);
    expect(state.objects, isEmpty);
    expect(sceneChanges, afterHide + 2);
    expect(reopen(state).scene3D, isEmpty);
  });

  testWidgets('delete skips transparent points over a visible point', (
    tester,
  ) async {
    final state = await setup(tester, onSceneChanged: () {});
    state.setObjects(const [
      Object3D.point(Point3D.origin, label: 'Visible'),
      Object3D.point(Point3D.origin, label: 'Zero opacity', opacity: 0),
      Object3D.point(Point3D.origin, label: 'Zero alpha', color: 0x00000000),
    ]);
    state.setTool(ConstructionTool.deleteObject);
    await tester.pump();

    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    expect(state.objects.map((object) => object.label), [
      'Zero opacity',
      'Zero alpha',
    ]);
  });

  testWidgets('tool commands notify only when scene state changes', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    final beforeAction = sceneChanges;

    state.performToolCommand(ConstructionTool.viewDirection);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
    await tester.pumpAndSettle();

    expect(sceneChanges, beforeAction);

    state.performToolCommand(ConstructionTool.showHideLabels);
    await tester.pump();

    expect(reopen(state).showLabels3D, isFalse);
    expect(sceneChanges, beforeAction + 1);
  });

  testWidgets(
    'created intersections rely on the object callback notification',
    (tester) async {
      var sceneChanges = 0;
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: MathCanvas3D(
                key: key,
                currentTool: ConstructionTool.intersectionPoint,
                onSceneChanged: () => sceneChanges++,
                onObjectCreated: (object) {
                  key.currentState!.setObjects([
                    ...key.currentState!.objects,
                    object,
                  ]);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final state = key.currentState!;
      Offset screen(Point3D point) {
        final projected = worldToScreen(
          point,
          state.camera,
          Projection3D.parallel(
            width: 800,
            height: 600,
            scale: state.camera.distance * 0.6,
          ),
        );
        return Offset(projected.x, projected.y);
      }

      const line = Object3D.line(
        Point3D(0, 0, 0),
        Point3D(1, 0, 0),
        lineKind: Line3DKind.line,
      );
      const sphere = Object3D.sphere(center: Point3D.origin, radius: 2);
      state.setObjects([line]);
      await tester.pump();
      await tester.tapAt(screen(const Point3D(0.5, 0, 0)));
      await tester.pump();
      state.setObjects([line, sphere]);
      await tester.pump();
      final beforeAction = sceneChanges;

      await tester.tapAt(screen(Point3D.origin));
      await tester.pump();

      expect(
        reopen(state).scene3D
            .where((object) => object.type == Object3DType.point),
        hasLength(2),
      );
      expect(sceneChanges, beforeAction + 2);
    },
  );
}
