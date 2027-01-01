import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test(
    'parallel and perpendicular constructions preserve their directions',
    () {
      final parallel = ConstructionState(tool: ConstructionTool.parallelLine);
      for (final point in const [
        Point3D(1, 1, 0),
        Point3D(0, 0, 0),
        Point3D(2, 0, 0),
      ]) {
        parallel.addPoint(point);
      }
      expect(parallel.result!.type, Object3DType.line);
      expect(
        (parallel.result!.pointB - parallel.result!.pointA).y,
        closeTo(0, 1e-12),
      );

      final perpendicular = ConstructionState(
        tool: ConstructionTool.perpendicularLine,
      );
      for (final point in const [
        Point3D(1, 1, 0),
        Point3D(0, 0, 0),
        Point3D(2, 0, 0),
      ]) {
        perpendicular.addPoint(point);
      }
      expect(perpendicular.result!.type, Object3DType.line);
      expect(
        (perpendicular.result!.pointB - perpendicular.result!.pointA).x,
        closeTo(0, 1e-12),
      );
      expect(
        (perpendicular.result!.pointB - perpendicular.result!.pointA).y.abs(),
        greaterThan(0.9),
      );
    },
  );

  test(
    'angle bisector produces the internal bisector of its selected angle',
    () {
      final construction = ConstructionState(
        tool: ConstructionTool.angleBisector,
      );
      for (final point in const [
        Point3D(1, 0, 0),
        Point3D.origin,
        Point3D(0, 1, 0),
      ]) {
        construction.addPoint(point);
      }
      final bisector = construction.result!;
      expect(bisector.type, Object3DType.line);
      expect(
        (bisector.pointB - bisector.pointA).x,
        closeTo((bisector.pointB - bisector.pointA).y, 1e-12),
      );
    },
  );

  test('equal vector places the matching displacement at its new origin', () {
    final construction = ConstructionState(tool: ConstructionTool.equalVector);
    construction.addPoint(const Point3D(1, 0, 0));
    construction.addPoint(const Point3D(3, 1, 0));
    construction.addPoint(const Point3D(0, 2, 0));

    final vector = construction.result!;
    expect(vector.type, Object3DType.vector);
    expect(vector.point, const Point3D(0, 2, 0));
    expect(vector.vector, const Vector3D(2, 1, 0));
  });

  test('prism and cone extrusion create finite closed solids', () {
    final prism = ConstructionState(tool: ConstructionTool.prism);
    for (final point in const [
      Point3D.origin,
      Point3D(2, 0, 0),
      Point3D(0, 2, 0),
      Point3D(0, 0, 3),
    ]) {
      prism.addPoint(point);
    }
    expect(prism.result!.type, Object3DType.polyhedron);
    expect(prism.result!.vertices, const [
      Point3D.origin,
      Point3D(2, 0, 0),
      Point3D(0, 2, 0),
      Point3D(0, 0, 3),
      Point3D(2, 0, 3),
      Point3D(0, 2, 3),
    ]);
    expect(prism.result!.indices, hasLength(24));
    expect(prism.result!.indices, [
      0,
      2,
      1,
      3,
      4,
      5,
      0,
      1,
      4,
      0,
      4,
      3,
      1,
      2,
      5,
      1,
      5,
      4,
      2,
      0,
      3,
      2,
      3,
      5,
    ]);
    expect(
      prism.result!.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );

    final cone = ConstructionState(tool: ConstructionTool.extrudeCone);
    for (final point in const [
      Point3D.origin,
      Point3D(2, 0, 0),
      Point3D(0, 0, 3),
    ]) {
      cone.addPoint(point);
    }
    final expectedConeIndices = <int>[];
    for (var segment = 0; segment < 24; segment++) {
      final next = (segment + 1) % 24;
      expectedConeIndices.addAll([
        0,
        next + 1,
        segment + 1,
        segment + 1,
        next + 1,
        25,
      ]);
    }
    expect(cone.result!.type, Object3DType.polyhedron);
    expect(cone.result!.vertices, hasLength(26));
    expect(cone.result!.indices, hasLength(144));
    expect(cone.result!.indices, expectedConeIndices);
    expect(cone.result!.vertices.first, Point3D.origin);
    expect(cone.result!.vertices.last, const Point3D(0, 0, 3));
    for (final ringPoint in cone.result!.vertices.skip(1).take(24)) {
      expect(ringPoint.z, closeTo(0, 1e-9));
      expect(ringPoint.distanceTo(Point3D.origin), closeTo(2, 1e-9));
    }
    expect(
      cone.result!.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );
  });

  test('parallel plane and symmetry constructions return expected points', () {
    final plane = ConstructionState(tool: ConstructionTool.parallelPlane);
    for (final point in const [
      Point3D.origin,
      Point3D(1, 0, 0),
      Point3D(0, 1, 0),
      Point3D(0, 0, 4),
    ]) {
      plane.addPoint(point);
    }
    expect(plane.result!.type, Object3DType.plane);
    expect(plane.result!.planeA, closeTo(0, 1e-12));
    expect(plane.result!.planeB, closeTo(0, 1e-12));
    expect(plane.result!.planeC, closeTo(1, 1e-12));
    expect(plane.result!.planeD, closeTo(4, 1e-12));

    final central = ConstructionState(tool: ConstructionTool.centralSymmetry);
    central.addPoint(const Point3D(2, 1, 0));
    central.addPoint(const Point3D(1, 0, 0));
    expect(central.result!.type, Object3DType.point);
    expect(central.result!.point, const Point3D(0, -1, 0));

    final axial = ConstructionState(tool: ConstructionTool.axialSymmetry);
    axial.addPoint(const Point3D(2, 1, 0));
    axial.addPoint(const Point3D(0, -1, 0));
    axial.addPoint(const Point3D(0, 1, 0));
    expect(axial.result!.type, Object3DType.point);
    expect(axial.result!.point.x, closeTo(-2, 1e-12));
    expect(axial.result!.point.y, closeTo(1, 1e-12));
  });

  test('distance construction labels a finite distance', () {
    final state = ConstructionState(tool: ConstructionTool.distance);

    expect(
      state.addPoint(const Point3D(1, 2, 3)),
      ConstructionAction.advanceStep,
    );
    expect(state.addPoint(const Point3D(4, 6, 3)), ConstructionAction.complete);

    expect(state.result?.label, '长度 5.000');
  });

  test('distance rejects overflow and can recover with a finite endpoint', () {
    final state = ConstructionState(tool: ConstructionTool.distance);
    const start = Point3D(-1e308, 0, 0);

    expect(state.addPoint(start), ConstructionAction.advanceStep);
    expect(
      state.addPoint(const Point3D(1e308, 0, 0)),
      ConstructionAction.awaitInput,
    );
    expect(state.points, [start]);
    expect(state.result, isNull);
    expect(state.currentInstruction, contains('距离过大'));
    expect(state.currentInstruction, isNot(contains('Infinity')));

    expect(
      state.addPoint(const Point3D(-5e307, 0, 0)),
      ConstructionAction.complete,
    );
    expect(state.result?.label, startsWith('长度 5e+307'));
    expect(state.result?.label, isNot(contains('Infinity')));
  });

  test('line, segment, and ray reject overflowing endpoint directions', () {
    for (final tool in [
      ConstructionTool.line,
      ConstructionTool.segment,
      ConstructionTool.ray,
    ]) {
      final state = ConstructionState(tool: tool);
      const start = Point3D(-1e308, 0, 0);

      expect(state.addPoint(start), ConstructionAction.advanceStep);
      expect(
        state.addPoint(const Point3D(1e308, 0, 0)),
        ConstructionAction.awaitInput,
      );
      expect(state.points, [start]);
      expect(state.result, isNull);

      expect(
        state.addPoint(const Point3D(-5e307, 0, 0)),
        ConstructionAction.complete,
      );
      expect(state.result?.type, Object3DType.line);
      expect(
        (state.result!.pointB.x - state.result!.pointA.x).isFinite,
        isTrue,
      );
    }
  });

  test(
    'cube rejects endpoints whose difference overflows before committing',
    () {
      final state = ConstructionState(tool: ConstructionTool.cube);
      const start = Point3D(-1e308, 0, 0);

      expect(state.addPoint(start), ConstructionAction.advanceStep);
      expect(
        state.addPoint(const Point3D(1e308, 0, 0)),
        ConstructionAction.awaitInput,
      );
      expect(state.points, [start]);
      expect(state.result, isNull);

      expect(
        state.addPoint(const Point3D(-5e307, 0, 0)),
        ConstructionAction.complete,
      );
      expect(
        state.result!.vertices.every(
          (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
        ),
        isTrue,
      );
    },
  );

  test('cube validates geometry with the supplied plane normal', () {
    final state = ConstructionState(tool: ConstructionTool.cube);
    const start = Point3D(1.55e308, -1.75e308, 0);

    expect(state.addPoint(start), ConstructionAction.advanceStep);
    expect(
      state.addPoint(
        const Point3D(1.7e308, -1.6e308, 0),
        workingPlaneNormal: const Vector3D(0, 0, -1),
      ),
      ConstructionAction.awaitInput,
    );
    expect(state.points, [start]);
    expect(state.result, isNull);
  });

  test('circumcircle sector handles finite points with overflowing deltas', () {
    final state = ConstructionState(tool: ConstructionTool.circumcircleSector);

    state.addPoint(const Point3D(-1e308, 0, 0));
    state.addPoint(const Point3D(1e308, 0, 0));
    expect(
      state.addPoint(const Point3D(0, 1e308, 0)),
      ConstructionAction.complete,
    );

    expect(state.result?.type, Object3DType.polyhedron);
    expect(
      state.result!.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );
  });

  test('large finite square can close a polygon with finite mesh vertices', () {
    final state = ConstructionState(tool: ConstructionTool.polygon);

    state.addPoint(Point3D.origin);
    state.addPoint(const Point3D(1e200, 0, 0));
    state.addPoint(const Point3D(1e200, 1e200, 0));
    state.addPoint(const Point3D(0, 1e200, 0));
    final action = state.addPoint(Point3D.origin);

    expect(action, ConstructionAction.complete);
    expect(state.result?.type, Object3DType.polyhedron);
    expect(
      state.result?.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );
  });

  test(
    'opposite-sign extreme square can close without non-finite vertices',
    () {
      final state = ConstructionState(tool: ConstructionTool.polygon);

      state.addPoint(const Point3D(-1e308, -1e308, 0));
      state.addPoint(const Point3D(1e308, -1e308, 0));
      state.addPoint(const Point3D(1e308, 1e308, 0));
      state.addPoint(const Point3D(-1e308, 1e308, 0));
      final action = state.addPoint(const Point3D(-1e308, -1e308, 0));

      expect(action, ConstructionAction.complete);
      expect(state.result?.type, Object3DType.polyhedron);
      expect(
        state.result?.vertices.every(
          (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
        ),
        isTrue,
      );
    },
  );

  test(
    'large finite square can complete filled area with finite coordinates',
    () {
      final state = ConstructionState(tool: ConstructionTool.area);

      state.addPoint(Point3D.origin);
      state.addPoint(const Point3D(1e200, 0, 0));
      state.addPoint(const Point3D(1e200, 1e200, 0));
      state.addPoint(const Point3D(0, 1e200, 0));
      final action = state.addPoint(Point3D.origin);

      expect(action, ConstructionAction.complete);
      expect(state.result?.type, Object3DType.point);
      expect(state.result?.point.x.isFinite, isTrue);
      expect(state.result?.point.y.isFinite, isTrue);
      expect(state.result?.point.z.isFinite, isTrue);
      expect(state.result?.label, isNot(contains('Infinity')));
      expect(state.result?.label, isNot(contains('NaN')));
      expect(state.result?.label, contains('e'));
    },
  );

  test('clustered extreme polygon area center remains finite', () {
    final state = ConstructionState(tool: ConstructionTool.area);
    final vertices = <Point3D>[
      const Point3D(-1e308, -1e308, 0),
      const Point3D(1e308, -1e308, 0),
      const Point3D(1e308, 1e308, 0),
      const Point3D(-1e308, 1e308, 0),
      const Point3D(-1e308, 7e307, 0),
      for (var index = 1; index <= 40; index++)
        Point3D(-1e308 + index * 1e305, 7e307, 0),
      const Point3D(7e307, 7e307, 0),
      const Point3D(7e307, -7e307, 0),
      for (var index = 1; index <= 40; index++)
        Point3D(-1e308 + (40 - index) * 1e305, -7e307, 0),
    ];

    for (final vertex in vertices) {
      state.addPoint(vertex);
    }
    final action = state.addPoint(vertices.first);

    expect(action, ConstructionAction.complete);
    expect(state.result?.type, Object3DType.point);
    final center = state.result!.point;
    expect(center.x.isFinite && center.y.isFinite && center.z.isFinite, isTrue);
    final insideOuterBoundary =
        center.x > -1e308 &&
        center.x < 1e308 &&
        center.y > -1e308 &&
        center.y < 1e308;
    final outsideTheConcaveNotch = center.x > 7e307 || center.y.abs() > 7e307;
    expect(insideOuterBoundary && outsideTheConcaveNotch, isTrue);
  });

  test('large collinear polygon remains rejected', () {
    final state = ConstructionState(tool: ConstructionTool.polygon);

    state.addPoint(Point3D.origin);
    state.addPoint(const Point3D(1e200, 0, 0));
    state.addPoint(const Point3D(2e200, 0, 0));
    state.addPoint(const Point3D(3e200, 0, 0));
    final action = state.addPoint(Point3D.origin);

    expect(action, ConstructionAction.awaitInput);
    expect(state.result, isNull);
  });

  test('angle measurement remains accurate for large finite vectors', () {
    final state = ConstructionState(tool: ConstructionTool.angle);

    expect(
      state.addPoint(const Point3D(1e155, 0, 0)),
      ConstructionAction.advanceStep,
    );
    expect(state.addPoint(Point3D.origin), ConstructionAction.advanceStep);
    state.addPoint(const Point3D(1e155, 1e155, 0));

    expect(state.result?.label, '角度 45.00°');
  });

  test('angle measurement handles direction subtraction overflow', () {
    final state = ConstructionState(tool: ConstructionTool.angle);

    state.addPoint(const Point3D(1e308, 0, 0));
    state.addPoint(const Point3D(-1e308, 0, 0));
    state.addPoint(const Point3D(-1e308, 1, 0));

    expect(state.result?.label, '角度 90.00°');
  });

  test('plane construction handles direction subtraction overflow', () {
    final state = ConstructionState(tool: ConstructionTool.plane);

    expect(
      state.addPoint(const Point3D(-1e308, 0, 0)),
      ConstructionAction.advanceStep,
    );
    expect(
      state.addPoint(const Point3D(1e308, 0, 0)),
      ConstructionAction.advanceStep,
    );
    expect(
      state.addPoint(const Point3D(-1e308, 1, 0)),
      ConstructionAction.complete,
    );

    expect(state.result?.type, Object3DType.plane);
    expect(state.result?.planeC, closeTo(1, 1e-10));
    expect(state.result?.planeD, closeTo(0, 1e-10));
  });

  test('general plane construction handles direction subtraction overflow', () {
    final state = ConstructionState(tool: ConstructionTool.generalPlane);

    state.addPoint(const Point3D(-1e308, 0, 0));
    state.addPoint(const Point3D(1e308, 0, 0));

    expect(state.result?.type, Object3DType.plane);
    expect(state.result?.planeA, closeTo(1, 1e-10));
    expect(state.result?.planeD, closeTo(-1e308, 1e293));
  });

  test('perpendicular plane handles direction subtraction overflow', () {
    final state = ConstructionState(tool: ConstructionTool.perpendicularPlane);

    state.addPoint(Point3D.origin);
    state.addPoint(const Point3D(1, 0, 0));
    state.addPoint(const Point3D(0, 1, 0));
    state.addPoint(const Point3D(-1e308, 0, 0));
    state.addPoint(const Point3D(1e308, 0, 0));

    expect(state.result?.type, Object3DType.plane);
    expect(state.result?.planeB.abs(), closeTo(1, 1e-10));
  });

  test(
    'rotation axis handles subtraction overflow between finite endpoints',
    () {
      final state = ConstructionState(tool: ConstructionTool.rotation);

      state.addPoint(const Point3D(-1e308, 1, 0));
      state.addPoint(const Point3D(-1e308, 0, 0));
      state.addPoint(const Point3D(1e308, 0, 0));
      state.addPoint(const Point3D(-1e308, 0, 1));

      final result = state.result;
      expect(result?.type, Object3DType.point);
      expect(result?.point.x.isFinite, isTrue);
      expect(result?.point.y, closeTo(0, 1e-10));
      expect(result?.point.z, closeTo(1, 1e-10));
    },
  );

  test('surface of revolution joins crossing rings at one apex', () {
    for (final (start, end, vertexCount) in [
      (const Point3D(1, 0, 0), const Point3D(-1, 0, 2), 513),
      (const Point3D(1, 0, 0), const Point3D(-2, 0, 3), 545),
      (const Point3D(1e20, 0, 1e20), const Point3D(-1, 0, 0), 545),
      (const Point3D(-1, 0, 0), const Point3D(1e20, 0, 1e20), 545),
    ]) {
      final state = ConstructionState(
        tool: ConstructionTool.surfaceOfRevolution,
      );
      state.addPoint(Point3D.origin);
      state.addPoint(const Point3D(0, 0, 1));
      state.addPoint(start);
      expect(state.addPoint(end), ConstructionAction.complete);

      final mesh = state.result!;
      const apex = Point3D(0, 0, 1);
      expect(
        mesh.vertices.where((p) => p.distanceTo(apex) < 1e-12),
        hasLength(1),
      );
      final apexIndex = mesh.vertices.indexWhere(
        (point) => point.distanceTo(apex) < 1e-12,
      );
      expect(apexIndex, greaterThanOrEqualTo(0));
      final apexZ = mesh.vertices[apexIndex].z;
      expect(mesh.vertices, hasLength(vertexCount));
      final fanSizes = <int, int>{};
      for (var i = 0; i < mesh.indices.length; i += 3) {
        final face = mesh.indices.skip(i).take(3).toList();
        expect(face.toSet(), hasLength(3));
        final sides = face
            .map((j) => (mesh.vertices[j].z - apexZ).sign.toInt())
            .toSet();
        expect(sides.containsAll([-1, 1]), isFalse);
        if (face.contains(apexIndex)) {
          sides.remove(0);
          expect(sides, hasLength(1));
          fanSizes.update(
            sides.single,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }
      }
      expect(fanSizes, {-1: 32, 1: 32});
      expect(mesh.vertices, contains(start));
      expect(mesh.vertices, contains(end));
    }
  });

  test('surface of revolution preserves a near miss at large scale', () {
    for (final (start, end) in [
      (const Point3D(1e13, 1, 0), const Point3D(-1e13, 1, 3)),
      (const Point3D(1e15, 1e15, 0), const Point3D(-1e15, -1e15 + 2, 3)),
    ]) {
      final state = ConstructionState(
        tool: ConstructionTool.surfaceOfRevolution,
      );
      state.addPoint(Point3D.origin);
      state.addPoint(const Point3D(0, 0, 1));
      state.addPoint(start);
      expect(state.addPoint(end), ConstructionAction.complete);

      final waist = state.result!.vertices.where((p) => p.z == 1.5);
      expect(state.result!.vertices, hasLength(544));
      expect(waist, hasLength(32));
      for (final p in waist) {
        expect(p.x * p.x + p.y * p.y, closeTo(1, 1e-12));
      }
    }
  });

  test('surface of revolution handles finite extreme axis endpoints', () {
    final state = ConstructionState(tool: ConstructionTool.surfaceOfRevolution);

    state.addPoint(const Point3D(-1e308, 0, 0));
    state.addPoint(const Point3D(1e308, 0, 0));
    state.addPoint(const Point3D(0, 1, 0));
    expect(state.addPoint(const Point3D(0, 2, 0)), ConstructionAction.complete);

    final result = state.result;
    expect(result?.type, Object3DType.surface);
    expect(
      result?.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );
  });

  test('surface of revolution rejects non-finite generated geometry', () {
    final state = ConstructionState(tool: ConstructionTool.surfaceOfRevolution);

    state.addPoint(Point3D.origin);
    state.addPoint(const Point3D(1, 0, 0));
    const profileStart = Point3D(1e308, 1e308, 0);
    state.addPoint(profileStart);
    expect(
      state.addPoint(const Point3D(1e308, -1e308, 0)),
      ConstructionAction.awaitInput,
    );

    expect(state.points, [
      Point3D.origin,
      const Point3D(1, 0, 0),
      profileStart,
    ]);
    expect(state.result, isNull);

    expect(
      state.addPoint(const Point3D(1e308, 5e307, 0)),
      ConstructionAction.complete,
    );
    final result = state.result;
    expect(result?.type, Object3DType.surface);
    expect(
      result?.vertices.every(
        (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
      ),
      isTrue,
    );
  });

  test('dilation direction handles subtraction overflow', () {
    final state = ConstructionState(tool: ConstructionTool.dilation);

    state.addPoint(const Point3D(1e308, 0, 0));
    state.addPoint(const Point3D(-1e308, 0, 0));
    state.addPoint(const Point3D(-1e308, 1e308, 0));

    final result = state.result;
    expect(result?.point.x.isFinite, isTrue);
    expect(result?.point.x, closeTo(0, 1e-10));
    expect(result?.point.y, closeTo(0, 1e-10));
  });

  test('fixed-length segment handles direction subtraction overflow', () {
    final state = ConstructionState(tool: ConstructionTool.fixedLengthSegment);

    state.addPoint(const Point3D(1e308, 0, 0));
    state.addPoint(const Point3D(-1e308, 0, 0));
    state.addPoint(const Point3D(1, 0, 0));

    final result = state.result;
    expect(result?.type, Object3DType.line);
    expect(result?.pointA.x.isFinite, isTrue);
    expect(result?.pointB.x.isFinite, isTrue);
    expect(result?.pointB.x, closeTo(0, 1e-10));
  });

  test('translation rejects overflow and can recover with valid input', () {
    final state = ConstructionState(tool: ConstructionTool.translation);
    const original = Point3D(1e308, 0, 0);
    const vectorStart = Point3D.origin;
    const overflowingVectorEnd = Point3D(1e308, 0, 0);

    state.addPoint(original);
    state.addPoint(vectorStart);
    expect(state.addPoint(overflowingVectorEnd), ConstructionAction.awaitInput);

    expect(state.isComplete, isFalse);
    expect(state.result, isNull);
    expect(state.points, [original, vectorStart]);
    expect(state.previewObject?.type, Object3DType.line);
    expect(state.previewObject?.pointA, original);
    expect(state.previewObject?.pointB, vectorStart);

    expect(
      state.addPoint(const Point3D(1e307, 0, 0)),
      ConstructionAction.complete,
    );
    expect(state.isComplete, isTrue);
    expect(state.result?.point.x.isFinite, isTrue);
    expect(state.result?.point.x, greaterThan(1e308));
  });

  test(
    'fixed-length segment rejects overflow and can recover with valid input',
    () {
      final state = ConstructionState(
        tool: ConstructionTool.fixedLengthSegment,
      );
      const start = Point3D(1e308, 0, 0);
      const directionPoint = Point3D(1.000000000000001e308, 0, 0);

      state.addPoint(start);
      state.addPoint(directionPoint);
      expect(state.addPoint(Point3D.origin), ConstructionAction.awaitInput);

      expect(state.isComplete, isFalse);
      expect(state.result, isNull);
      expect(state.points, [start, directionPoint]);
      expect(state.previewObject?.type, Object3DType.line);
      expect(state.previewObject?.pointA, start);
      expect(state.previewObject?.pointB, directionPoint);

      expect(
        state.addPoint(const Point3D(0.5e308, 0, 0)),
        ConstructionAction.complete,
      );
      expect(state.isComplete, isTrue);
      expect(state.result?.pointA.x.isFinite, isTrue);
      expect(state.result?.pointB.x.isFinite, isTrue);
      expect(state.result?.pointB.x, greaterThan(start.x));
    },
  );

  test('collinear plane points remain incomplete', () {
    final state = ConstructionState(tool: ConstructionTool.plane);

    expect(
      state.addPoint(const Point3D(0, 0, 0)),
      ConstructionAction.advanceStep,
    );
    expect(
      state.addPoint(const Point3D(1, 0, 0)),
      ConstructionAction.advanceStep,
    );
    expect(
      state.addPoint(const Point3D(2, 0, 0)),
      ConstructionAction.awaitInput,
    );

    expect(state.result, isNull);
    expect(state.points, hasLength(2));
  });

  test('zero radius sphere remains incomplete', () {
    final state = ConstructionState(tool: ConstructionTool.sphere);

    expect(state.addPoint(Point3D.origin), ConstructionAction.advanceStep);
    expect(state.addPoint(Point3D.origin), ConstructionAction.awaitInput);

    expect(state.result, isNull);
    expect(state.points, hasLength(1));
  });

  test('ellipse rejects unrepresentable conic coefficients', () {
    final oversized = ConstructionState(tool: ConstructionTool.ellipse);
    oversized.addPoint(Point3D.origin);
    oversized.addPoint(const Point3D(1e200, 0, 0));

    expect(
      oversized.addPoint(const Point3D(0, 1, 0)),
      ConstructionAction.awaitInput,
    );
    expect(oversized.result, isNull);
    expect(oversized.points, hasLength(2));

    final largeButRepresentable = ConstructionState(
      tool: ConstructionTool.ellipse,
    );
    largeButRepresentable.addPoint(Point3D.origin);
    largeButRepresentable.addPoint(const Point3D(1e155, 0, 0));
    expect(
      largeButRepresentable.addPoint(const Point3D(0, 1e155, 0)),
      ConstructionAction.complete,
    );
    expect(largeButRepresentable.result!.conic!.quadraticX, greaterThan(0));
    expect(largeButRepresentable.result!.conic!.quadraticY, greaterThan(0));
  });

  test('hyperbola rejects axes whose implicit coefficients underflow', () {
    final oversized = ConstructionState(tool: ConstructionTool.hyperbola);

    expect(oversized.addPoint(Point3D.origin), ConstructionAction.advanceStep);
    expect(
      oversized.addPoint(const Point3D(1e200, 0, 0)),
      ConstructionAction.advanceStep,
    );
    expect(
      oversized.addPoint(const Point3D(0, 1e200, 0)),
      ConstructionAction.awaitInput,
    );

    expect(oversized.result, isNull);
    expect(oversized.points, hasLength(2));

    final largeButRepresentable = ConstructionState(
      tool: ConstructionTool.hyperbola,
    );
    largeButRepresentable.addPoint(Point3D.origin);
    largeButRepresentable.addPoint(const Point3D(1e155, 0, 0));
    expect(
      largeButRepresentable.addPoint(const Point3D(0, 1e155, 0)),
      ConstructionAction.complete,
    );
    expect(largeButRepresentable.result!.conic!.quadraticX, greaterThan(0));
    expect(largeButRepresentable.result!.conic!.quadraticY, lessThan(0));

    final representable = ConstructionState(tool: ConstructionTool.hyperbola);
    representable.addPoint(Point3D.origin);
    representable.addPoint(const Point3D(2, 0, 0));
    expect(
      representable.addPoint(const Point3D(0, 3, 0)),
      ConstructionAction.complete,
    );

    final conic = representable.result!.conic!;
    expect(conic.quadraticX, closeTo(0.25, 1e-12));
    expect(conic.quadraticY, closeTo(-1 / 9, 1e-12));
  });

  test('preview uses the current point without mutating construction', () {
    final state = ConstructionState(tool: ConstructionTool.line);
    state.addPoint(const Point3D(1, 2, 3));

    final preview = state.previewForPoint(const Point3D(4, 5, 6));

    expect(preview?.type, Object3DType.line);
    expect(state.points, hasLength(1));
  });
}
