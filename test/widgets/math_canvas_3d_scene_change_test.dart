import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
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

  testWidgets('visibility mutation notifies exactly once', (tester) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    state.setObjects([const Object3D.point(Point3D.origin)]);
    state.setTool(ConstructionTool.showHideObject);
    await tester.pump();
    final beforeAction = sceneChanges;

    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    expect(state.objects.single.visible, isFalse);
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

    expect(state.showLabels, isFalse);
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
        state.objects.where((object) => object.type == Object3DType.point),
        hasLength(2),
      );
      expect(sceneChanges, beforeAction + 2);
    },
  );
}
