import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('line intersections remain finite for a very large sphere', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvas3DState>();
    String? instruction;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(
              key: key,
              currentTool: ConstructionTool.intersectionPoint,
              onToolInstruction: (value) => instruction = value,
            ),
          ),
        ),
      ),
    );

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

    Future<List<Object3D>> intersect(
      Object3D line,
      Object3D sphere,
      Point3D lineTap,
      Point3D sphereTap, {
      Offset? tapOffset,
      Point3D? cameraTarget,
    }) async {
      state.setObjects([line]);
      await tester.pump();
      await tester.tapAt(screen(lineTap));
      await tester.pump();
      expect(instruction, '再点击第二个相交对象');

      state.setObjects([line, sphere]);
      await tester.pump();
      if (cameraTarget case final target?) {
        state.setCamera(Camera3D(target: target, distance: 1e16, phi: 0));
        await tester.pump();
      }
      await tester.tapAt(tapOffset ?? screen(sphereTap));
      await tester.pump();
      expect(instruction, isNot('再点击第二个相交对象'));
      return state.objects
          .where((object) => object.type == Object3DType.point)
          .toList();
    }

    const line = Object3D.line(
      Point3D(0, 0, 0),
      Point3D(1, 0, 0),
      lineKind: Line3DKind.line,
    );
    final ordinary = await intersect(
      line,
      const Object3D.sphere(center: Point3D.origin, radius: 2),
      const Point3D(0.5, 0, 0),
      Point3D.origin,
    );
    expect(ordinary, hasLength(2));
    expect(ordinary.map((object) => object.point.x), [-2, 2]);

    final longSegment = await intersect(
      const Object3D.line(Point3D(-1e16, 0, 0), Point3D(1e16, 0, 0)),
      const Object3D.sphere(center: Point3D.origin, radius: 1),
      Point3D.origin,
      Point3D.origin,
    );
    expect(longSegment, hasLength(2));
    expect(longSegment.map((object) => object.point.x), [-1, 1]);

    final offsetLongSegment = await intersect(
      const Object3D.line(Point3D(-1e16, 0, 0), Point3D(2e16, 0, 0)),
      const Object3D.sphere(center: Point3D(1, 0, 0), radius: 0.1),
      Point3D.origin,
      const Point3D(1, 0, 0),
    );
    expect(offsetLongSegment, hasLength(2));
    expect(offsetLongSegment.first.point.x, closeTo(0.9, 1e-9));
    expect(offsetLongSegment.last.point.x, closeTo(1.1, 1e-9));

    final large = await intersect(
      line,
      const Object3D.sphere(center: Point3D.origin, radius: 1e155),
      const Point3D(0.5, 0, 0),
      Point3D.origin,
      tapOffset: const Offset(20, 20),
    );
    expect(large, hasLength(2));
    expect(large.map((object) => object.point.x), [-1e155, 1e155]);
    for (final point in large.map((object) => object.point)) {
      expect(point.x.isFinite, isTrue);
      expect(point.y.isFinite, isTrue);
      expect(point.z.isFinite, isTrue);
    }

    final extremeSegment = await intersect(
      const Object3D.line(Point3D(-1e308, -1e308, 0), Point3D(1e308, 1e308, 0)),
      const Object3D.sphere(center: Point3D.origin, radius: 1e307),
      Point3D.origin,
      Point3D.origin,
      tapOffset: const Offset(20, 20),
    );
    expect(extremeSegment, hasLength(2));
    for (final object in extremeSegment) {
      expect(object.point.x.isFinite, isTrue);
      expect(object.point.y.isFinite, isTrue);
      expect(object.point.z.isFinite, isTrue);
    }

    final longSegmentNearEndpoint = await intersect(
      const Object3D.line(Point3D(-1e16, 0, 0), Point3D(1e16, 0, 0)),
      const Object3D.sphere(center: Point3D(1e16 - 1000, 0, 0), radius: 100),
      Point3D.origin,
      Point3D(1e16 - 1000, 0, 0),
      cameraTarget: Point3D(1e16 - 1000, 0, 0),
    );
    expect(longSegmentNearEndpoint, hasLength(2));
    expect(longSegmentNearEndpoint.map((object) => object.point.x), [
      1e16 - 1100,
      1e16 - 900,
    ]);

    final beyondLongSegmentEndpoint = await intersect(
      const Object3D.line(Point3D(-1e16, 0, 0), Point3D(1e16, 0, 0)),
      const Object3D.sphere(center: Point3D(1e16 + 1000, 0, 0), radius: 100),
      Point3D.origin,
      Point3D(1e16 + 1000, 0, 0),
      cameraTarget: Point3D(1e16 + 1000, 0, 0),
    );
    expect(beyondLongSegmentEndpoint, isEmpty);

    final atSegmentEndpoint = await intersect(
      const Object3D.line(Point3D(0, 0, 0), Point3D(1, 0, 0)),
      const Object3D.sphere(center: Point3D(2, 0, 0), radius: 1),
      const Point3D(0.5, 0, 0),
      const Point3D(2, 0, 0),
    );
    expect(atSegmentEndpoint, hasLength(1));
    expect(atSegmentEndpoint.single.point, const Point3D(1, 0, 0));
  });
}
