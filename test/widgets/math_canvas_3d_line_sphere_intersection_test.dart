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

    const roundedOutsideCenter = Point3D(1e16 + 2, 0, 0);
    final roundsOntoEndpoint = await intersect(
      const Object3D.line(Point3D(-1e16, 0, 0), Point3D(1e16, 0, 0)),
      const Object3D.sphere(center: roundedOutsideCenter, radius: 1.5),
      Point3D.origin,
      roundedOutsideCenter,
      cameraTarget: roundedOutsideCenter,
    );
    expect(roundsOntoEndpoint, isEmpty);

    const segmentEndingAtOrigin = Object3D.line(
      Point3D(-1e16, 0, 0),
      Point3D.origin,
    );
    final justBeyondEndpoint = await intersect(
      segmentEndingAtOrigin,
      const Object3D.sphere(center: Point3D(0.25, 0, 0), radius: 0.125),
      const Point3D(-2, 0, 0),
      const Point3D(0.25, 0, 0),
    );
    expect(justBeyondEndpoint, isEmpty);

    final straddlingEndpoint = await intersect(
      segmentEndingAtOrigin,
      const Object3D.sphere(center: Point3D.origin, radius: 0.125),
      const Point3D(-2, 0, 0),
      Point3D.origin,
    );
    expect(straddlingEndpoint, hasLength(1));
    expect(straddlingEndpoint.single.point, const Point3D(-0.125, 0, 0));

    final tinySphereHits = await intersect(
      const Object3D.line(Point3D(6.8e14, 0, 0), Point3D(-4.8e14, 0, 0)),
      const Object3D.sphere(center: Point3D(-4, 0, 0), radius: 0.125),
      Point3D.origin,
      const Point3D(-4, 0, 0),
    );
    expect(tinySphereHits.map((object) => object.point.x), [-3.875, -4.125]);

    final atSegmentEndpoint = await intersect(
      const Object3D.line(Point3D(0, 0, 0), Point3D(1, 0, 0)),
      const Object3D.sphere(center: Point3D(2, 0, 0), radius: 1),
      const Point3D(0.5, 0, 0),
      const Point3D(2, 0, 0),
    );
    expect(atSegmentEndpoint, hasLength(1));
    expect(atSegmentEndpoint.single.point, const Point3D(1, 0, 0));

    const nearBoundaryCenter = Point3D(3.9999999999999996, 4, 0);
    const unitEndpoint = Point3D(1, 0, 0);
    for (final (start, end) in [
      (Point3D.origin, unitEndpoint),
      (unitEndpoint, Point3D.origin),
    ]) {
      final justInsideEndpoint = await intersect(
        Object3D.line(start, end),
        const Object3D.sphere(center: nearBoundaryCenter, radius: 5),
        const Point3D(0.5, 0, 0),
        nearBoundaryCenter,
      );
      expect(justInsideEndpoint, hasLength(1));
      expect(justInsideEndpoint.single.point.x, closeTo(1, 1e-15));
      expect(justInsideEndpoint.single.point.x, lessThanOrEqualTo(1));
    }

    for (final (endpoint, center, radius) in [
      (const Point3D(1, 1, 0), const Point3D(4, 5, 0), 5.0),
      (
        const Point3D(0.03125, 0.03125, 0),
        const Point3D(3.125, 0.65625, 0),
        3.15625,
      ),
    ]) {
      final atDiagonalEndpoint = await intersect(
        Object3D.line(Point3D.origin, endpoint),
        Object3D.sphere(center: center, radius: radius),
        Point3D.origin.midpoint(endpoint),
        center,
      );
      expect(atDiagonalEndpoint, hasLength(1), reason: 'Sphere at $center');
      expect(atDiagonalEndpoint.single.point, endpoint);
    }

    const longDiagonal = Object3D.line(
      Point3D(-1e16, -1e16, 0),
      Point3D.origin,
    );
    const endpointSphereCenter = Point3D(1, 0, 0);
    final atLongDiagonalEndpoint = await intersect(
      longDiagonal,
      const Object3D.sphere(center: endpointSphereCenter, radius: 1),
      const Point3D(-2, -2, 0),
      endpointSphereCenter,
    );
    expect(atLongDiagonalEndpoint, hasLength(1));
    expect(atLongDiagonalEndpoint.single.point, Point3D.origin);

    const exteriorSphereCenter = Point3D(0, 1, 0);
    final beyondLongDiagonal = await intersect(
      longDiagonal,
      const Object3D.sphere(center: exteriorSphereCenter, radius: 0.75),
      const Point3D(-2, -2, 0),
      exteriorSphereCenter,
    );
    expect(beyondLongDiagonal, isEmpty);

    const extent = 18014398509481984.0; // 2^54
    const farStart = Point3D(-extent, -extent, 0);
    const farEnd = Point3D(extent - 2, extent, 0);
    for (final (start, end) in [(farStart, farEnd), (farEnd, farStart)]) {
      final alongRoundedDiagonal = await intersect(
        Object3D.line(start, end),
        const Object3D.sphere(center: Point3D.origin, radius: 1),
        Point3D.origin,
        Point3D.origin,
      );
      final points = alongRoundedDiagonal.map((object) => object.point).toList()
        ..sort((a, b) => a.x.compareTo(b.x));
      expect(points, hasLength(2));
      expect(points.first.x, closeTo(-1, 1e-12));
      expect(points.first.y, closeTo(0, 1e-12));
      expect(points.last.x, closeTo(0, 1e-12));
      expect(points.last.y, closeTo(1, 1e-12));
    }

    const tangentEndpoint = Point3D(396 / 34359738368, 403 / 34359738368, 0);
    const tangentCenter = Point3D(403 / 128, -396 / 128, 0);
    final tangentAtEndpoint = await intersect(
      const Object3D.line(Point3D.origin, tangentEndpoint),
      const Object3D.sphere(center: tangentCenter, radius: 565 / 128),
      tangentEndpoint,
      tangentCenter,
    );
    expect(tangentAtEndpoint, hasLength(1));
    expect(tangentAtEndpoint.single.point, Point3D.origin);

    const decimalTangentCenter = Point3D(1, 0.4, 0);
    const decimalTangentEndpoint = Point3D(1, 0.1, 0);
    final decimalTangency = await intersect(
      const Object3D.line(Point3D(0, 0.1, 0), decimalTangentEndpoint),
      const Object3D.sphere(center: decimalTangentCenter, radius: 0.3),
      const Point3D(0.5, 0.1, 0),
      decimalTangentCenter,
    );
    expect(decimalTangency, hasLength(1));
    expect(decimalTangency.single.point, decimalTangentEndpoint);

    const roundedTangentCenter = Point3D(1, 0.1, 0);
    final roundedTangency = await intersect(
      const Object3D.line(Point3D(0, 1, 0), Point3D(2, 1, 0)),
      const Object3D.sphere(center: roundedTangentCenter, radius: 0.9),
      const Point3D(0.5, 1, 0),
      roundedTangentCenter,
    );
    expect(roundedTangency, hasLength(1));
    expect(roundedTangency.single.point, const Point3D(1, 1, 0));

    const slightSecantCenter = Point3D(0, 0.1, 0);
    final clippedNearTangent = await intersect(
      const Object3D.line(Point3D(-3, 1, 0), Point3D(-1e-9, 1, 0)),
      const Object3D.sphere(center: slightSecantCenter, radius: 0.9),
      const Point3D(-2, 1, 0),
      slightSecantCenter,
    );
    expect(clippedNearTangent, hasLength(1));
    expect(clippedNearTangent.single.point.x, closeTo(-7.07e-9, 1e-11));

    for (final center in [
      const Point3D(0, 1 - 1 / 9007199254740992, 3 / 268435456),
      const Point3D(0, 0.7071067811865476, 0.7071067811865475),
    ]) {
      final nearTangentSecant = await intersect(
        const Object3D.line(Point3D(-5, 0, 0), Point3D(5, 0, 0)),
        Object3D.sphere(center: center, radius: 1),
        const Point3D(-1, 0, 0),
        center,
      );
      expect(nearTangentSecant, hasLength(2));
      expect(nearTangentSecant.first.point.x, lessThan(0));
      expect(nearTangentSecant.last.point.x, greaterThan(0));
    }

    const vectorOrigin = Point3D(1e16, 0, 0);
    state.setCamera(const Camera3D(target: vectorOrigin));
    await tester.pump();
    final onVector = await intersect(
      const Object3D.vectorObj(origin: vectorOrigin, vector: Vector3D(1, 1, 0)),
      const Object3D.sphere(center: vectorOrigin, radius: 0.75),
      const Point3D(1e16, 0.5, 0),
      vectorOrigin,
    );
    expect(onVector, hasLength(1));
    expect(onVector.single.point.y, closeTo(0.75 / 1.4142135623730951, 1e-15));

    state.setCamera(const Camera3D());
    await tester.pump();
    const distantCenter = Point3D(-1, 1208925819614629174706176.0, 0); // 2^80
    final distantOffAxisSphere = await intersect(
      const Object3D.line(Point3D(-2, 0, 0), Point3D.origin),
      const Object3D.sphere(center: distantCenter, radius: 0.125),
      const Point3D(-1, 0, 0),
      distantCenter,
      cameraTarget: distantCenter,
    );
    expect(distantOffAxisSphere, isEmpty);

    state.setCamera(const Camera3D());
    await tester.pump();
    const largeTangentRadius = 1000000000000000128.0;
    const largeTangentCenter = Point3D(0, largeTangentRadius, 0);
    final largeTangent = await intersect(
      const Object3D.line(Point3D(-1, 0, 0), Point3D(2, 0, 0)),
      const Object3D.sphere(
        center: largeTangentCenter,
        radius: largeTangentRadius,
      ),
      Point3D.origin,
      largeTangentCenter,
      cameraTarget: largeTangentCenter,
    );
    expect(largeTangent, hasLength(1));
    expect(largeTangent.single.point, Point3D.origin);

    state.setCamera(const Camera3D(distance: 1e20, phi: 0));
    await tester.pump();
    const scale = 1152921504606846976.0; // 2^60
    const cancellationCenter = Point3D(8 * scale, 15 * scale, 0);
    final cancellationHits = await intersect(
      const Object3D.line(
        Point3D(-8 * scale, -15 * scale, 0),
        Point3D(24 * scale, 45 * scale, 0),
      ),
      const Object3D.sphere(center: cancellationCenter, radius: 17 * scale),
      Point3D.origin,
      cancellationCenter,
      cameraTarget: cancellationCenter,
    );
    expect(cancellationHits.map((object) => object.point), [
      Point3D.origin,
      const Point3D(16 * scale, 30 * scale, 0),
    ]);

    Future<List<Point3D>> intersectOverlapping(
      Object3D line,
      Object3D sphere, {
      Point3D lineTap = Point3D.origin,
    }) async {
      // Hide the first object before selecting an overlapping sphere.
      // Retain its construction selection.
      state.setCamera(const Camera3D());
      final source = line.copyWith(
        documentId: 'overlapping-line',
        formulaRowId: 'overlapping-line',
      );
      state.setObjects([source]);
      await tester.pump();
      await tester.tapAt(screen(lineTap));
      await tester.pump();
      expect(instruction, '再点击第二个相交对象');

      state.replaceFormulaObjects([source.copyWith(visible: false), sphere]);
      await tester.pump();
      await tester.tapAt(screen(Point3D.origin));
      await tester.pump();
      expect(instruction, isNot('再点击第二个相交对象'));
      return state.objects
          .where((object) => object.type == Object3DType.point)
          .map((object) => object.point)
          .toList();
    }

    const distantRadius = 3.273390607896142e150; // 2^500
    const distantSecant = Object3D.sphere(
      center: Point3D(distantRadius, 4.523128485832664e74, 0),
      radius: distantRadius,
    );
    const smallEnd = Point3D(1, 0, 0);
    for (final (start, end) in [
      (Point3D.origin, smallEnd),
      (smallEnd, Point3D.origin),
    ]) {
      final distantHits = await intersectOverlapping(
        Object3D.line(start, end),
        distantSecant,
        lineTap: const Point3D(0.5, 0, 0),
      );
      expect(distantHits, [const Point3D(0.03125, 0, 0)]);
    }

    const subnormal = double.minPositive;
    const subnormalEndpoint = Point3D(subnormal, subnormal, 0);
    final subnormalEndpointHits = await intersectOverlapping(
      const Object3D.line(
        subnormalEndpoint,
        Point3D(10 * subnormal, 10 * subnormal, 0),
      ),
      const Object3D.sphere(
        center: Point3D(2 * subnormal, subnormal, 0),
        radius: subnormal,
      ),
    );
    expect(subnormalEndpointHits, [
      subnormalEndpoint,
      const Point3D(2 * subnormal, 2 * subnormal, 0),
    ]);

    final subnormalChord = await intersectOverlapping(
      const Object3D.line(
        Point3D(-40 * subnormal, -52 * subnormal, 0),
        Point3D(40 * subnormal, 48 * subnormal, 0),
      ),
      const Object3D.sphere(center: Point3D.origin, radius: 2 * subnormal),
    );
    expect(subnormalChord, [
      const Point3D(0, -2 * subnormal, 0),
      const Point3D(2 * subnormal, 0, 0),
    ]);
  });
}
