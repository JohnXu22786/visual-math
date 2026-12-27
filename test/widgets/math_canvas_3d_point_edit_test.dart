import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

Future<void> _expectPlanarArrowsFollowAxes(
  WidgetTester tester, {
  required Camera3D camera,
  required ProjectionType projectionType,
  required Point3D point,
}) async {
  const size = Size(800, 600);
  final projection = projectionType == ProjectionType.parallel
      ? Projection3D.parallel(
          width: size.width,
          height: size.height,
          scale: camera.distance * 0.6,
        )
      : Projection3D.perspective(
          width: size.width,
          height: size.height,
          fov: 60,
        );
  final center = worldToScreen(point, camera, projection);
  final origin = Offset(center.x, center.y);
  final sampleDistance = projectionType == ProjectionType.perspective
      ? 0.01
      : 1.0;

  Offset axisOffset(Vector3D axis) {
    final screenPoint = worldToScreen(
      point + axis * sampleDistance,
      camera,
      projection,
    );
    final projectedAxis = Offset(
      screenPoint.x - center.x,
      screenPoint.y - center.y,
    );
    return projectedAxis / projectedAxis.distance * 28;
  }

  final xAxis = axisOffset(Vector3D.unitX);
  final yAxis = axisOffset(Vector3D.unitY);
  final painter = MathCanvas3DPainter(
    cameraTarget: camera.target,
    cameraDistance: camera.distance,
    cameraTheta: camera.theta,
    cameraPhi: camera.phi,
    projectionType: projectionType,
    showAxes: false,
    showPlane: false,
    showGrid: false,
    showLabels: false,
    selectedPoint: Object3D.point(point),
    pointDragMode: PointDragMode.plane,
  );
  final pixels = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder), size);
    final image = await recorder.endRecording().toImage(
      size.width.toInt(),
      size.height.toInt(),
    );
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    image.dispose();

    final result = <Offset>[];
    for (var y = 0; y < size.height; y++) {
      for (var x = 0; x < size.width; x++) {
        final index = (y * size.width.toInt() + x) * 4;
        final red = bytes[index];
        final green = bytes[index + 1];
        final blue = bytes[index + 2];
        if (red > 100 && green < 140 && blue > 100) {
          result.add(Offset(x.toDouble(), y.toDouble()));
        }
      }
    }
    return result;
  });

  expect(pixels, isNotNull);
  for (final direction in [xAxis, -xAxis, yAxis, -yAxis]) {
    final expectedArrowPoint = origin + direction * (20 / 28);
    expect(
      pixels!.any((pixel) => (pixel - expectedArrowPoint).distance < 2),
      isTrue,
      reason: 'Expected an arrow along projected direction $direction',
    );
  }
}

void main() {
  Future<MathCanvas3DState> setup(
    WidgetTester tester, {
    VoidCallback? onSceneChanged,
    VoidCallback? onViewportChange,
    ValueChanged<Object3D?>? onSelectionChanged,
    ValueChanged<String>? onToolInstruction,
    void Function(MathCanvas3DState)? captureScene,
  }) async {
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathCanvas3D(
            key: key,
            currentTool: ConstructionTool.point,
            onSelectionChanged: onSelectionChanged,
            onViewportChange: onViewportChange,
            onToolInstruction: onToolInstruction,
            onSceneChanged: () {
              onSceneChanged?.call();
              captureScene?.call(key.currentState!);
            },
            onObjectCreated: (object) {
              key.currentState!.setObjects([
                ...key.currentState!.objects,
                object,
              ]);
              if (captureScene != null) key.currentState!.ensureDocumentIds();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    return key.currentState!;
  }

  Offset screen(MathCanvas3DState state, Point3D point) {
    final projected = worldToScreen(
      point,
      state.camera,
      state.projectionType == ProjectionType.parallel
          ? Projection3D.parallel(
              width: 800,
              height: 600,
              scale: state.camera.distance * 0.6,
            )
          : Projection3D.perspective(width: 800, height: 600, fov: 60),
    );
    return Offset(projected.x, projected.y);
  }

  Future<Iterable<Point3D>> intersectCircle(
    WidgetTester tester,
    Object3D line,
    double radiusSquared, {
    Vector3D axisU = Vector3D.unitX,
    Vector3D axisV = Vector3D.unitY,
  }) async {
    String? instruction;
    final state = await setup(
      tester,
      onToolInstruction: (value) => instruction = value,
    );
    final camera = state.camera;
    state.setCamera(Camera3D(target: line.pointA));
    state.setObjects([line]);
    state.setTool(ConstructionTool.intersectionPoint);
    await tester.pump();
    await tester.tapAt(screen(state, line.pointA));
    await tester.pump();
    expect(instruction, '再点击第二个相交对象');
    final radius = math.sqrt(radiusSquared);
    final circle = Object3D.curve(
      points: [
        for (var i = 0; i <= 32; i++)
          Point3D(
            radius * math.cos(2 * math.pi * i / 32),
            radius * math.sin(2 * math.pi * i / 32),
            0,
          ),
      ],
      conic: Conic3D(
        origin: Point3D.origin,
        axisU: axisU,
        axisV: axisV,
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 1,
        linearX: 0,
        linearY: 0,
        constant: -radiusSquared,
      ),
    );
    state.setCamera(camera);
    state.setObjects([line, circle]);
    await tester.pump();
    await tester.tapAt(screen(state, circle.vertices[24]));
    await tester.pump();
    final points = state.objects.where((o) => o.type == Object3DType.point);
    return points.map((o) => o.point);
  }

  testWidgets('distant line anchors preserve both circle crossings', (
    tester,
  ) async {
    for (final (a, b) in [(1e6, 1e6 + 1), (1e6 + 1, 1e6)]) {
      final points = await intersectCircle(
        tester,
        Object3D.line(
          Point3D(a, 0, 0),
          Point3D(b, 0, 0),
          lineKind: Line3DKind.line,
        ),
        1,
      );
      expect(
        points,
        unorderedEquals([const Point3D(-1, 0, 0), const Point3D(1, 0, 0)]),
        reason: '$a → $b',
      );
    }
  });

  testWidgets('a distant line just outside the circle does not intersect', (
    tester,
  ) async {
    const y = 1 + 2e-13;
    final points = await intersectCircle(
      tester,
      const Object3D.line(
        Point3D(1e6, y, 0),
        Point3D(1e6 + 1, y, 0),
        lineKind: Line3DKind.line,
      ),
      1,
    );
    expect(points, isEmpty);
  });

  testWidgets('diagonal tangent produces one circle intersection', (
    tester,
  ) async {
    final points = await intersectCircle(
      tester,
      const Object3D.line(
        Point3D(0, 2, 0),
        Point3D(2, 0, 0),
        lineKind: Line3DKind.line,
      ),
      2,
    );
    expect(points.single.distanceTo(const Point3D(1, 1, 0)), lessThan(1e-10));
  });

  testWidgets('rotated tangent produces one circle intersection', (
    tester,
  ) async {
    const a = 0.7071067811865475;
    final points = await intersectCircle(
      tester,
      const Object3D.line(
        Point3D(2 * a, 0, 0),
        Point3D(0, 2 * a, 0),
        lineKind: Line3DKind.line,
      ),
      1,
      axisU: const Vector3D(a, a, 0),
      axisV: const Vector3D(-a, a, 0),
    );
    expect(points.single.distanceTo(const Point3D(a, a, 0)), lessThan(1e-10));
  });

  testWidgets('near-secant preserves a short chord', (tester) async {
    const y = 1 - 2e-13;
    for (final anchor in [0.0, 1e6]) {
      final points = await intersectCircle(
        tester,
        Object3D.line(
          Point3D(anchor, y, 0),
          Point3D(anchor + 1, y, 0),
          lineKind: Line3DKind.line,
        ),
        1,
      );
      final x = math.sqrt(1 - y * y);
      expect(
        points.map((p) => p.x),
        unorderedEquals([closeTo(-x, 1e-12), closeTo(x, 1e-12)]),
      );
    }
  });

  testWidgets('decimal radius preserves axis and diagonal tangents', (
    tester,
  ) async {
    const radius = 1.6;
    final points = await intersectCircle(
      tester,
      const Object3D.line(
        Point3D(0, radius, 0),
        Point3D(1, radius, 0),
        lineKind: Line3DKind.line,
      ),
      radius * radius,
    );
    expect(
      points.single.distanceTo(const Point3D(0, radius, 0)),
      lessThan(1e-10),
    );
    final endpoint = await intersectCircle(
      tester,
      const Object3D.line(Point3D(0, radius, 0), Point3D(1e-9, radius, 0)),
      radius * radius,
    );
    expect(
      endpoint.single.distanceTo(const Point3D(0, radius, 0)),
      lessThan(1e-10),
    );
    final diagonal = await intersectCircle(
      tester,
      const Object3D.line(
        Point3D(0, 2, 0),
        Point3D(8, -4, 0),
        lineKind: Line3DKind.line,
      ),
      radius * radius,
    );
    expect(
      diagonal.single.distanceTo(const Point3D(0.96, 1.28, 0)),
      lessThan(1e-10),
    );
  });

  testWidgets('circle intersections include points between sampled vertices', (
    tester,
  ) async {
    final state = await setup(tester);
    final circle = Object3D.curve(
      points: [
        for (var i = 0; i <= 32; i++)
          Point3D(
            math.cos(2 * math.pi * i / 32),
            math.sin(2 * math.pi * i / 32),
            0,
          ),
      ],
      conic: const Conic3D(
        origin: Point3D.origin,
        axisU: Vector3D.unitX,
        axisV: Vector3D.unitY,
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 1,
        linearX: 0,
        linearY: 0,
        constant: -1,
      ),
    );
    final angle = math.pi / 32;
    final direction = Vector3D(math.cos(angle), math.sin(angle), 0);
    final line = Object3D.line(
      Point3D.origin + direction * -2,
      Point3D.origin + direction * 2,
    );
    Object3D plot() => Object3D.surface(
      vertices: const [],
      indices: const [],
    ).copyWith(documentId: 'plot', formulaRowId: 'row');
    state.setObjects([circle, line, plot()]);
    state.setTool(ConstructionTool.intersectionPoint);
    await tester.pump();
    await tester.tapAt(screen(state, const Point3D(0, 1, 0)));
    await tester.pump();
    state.replaceFormulaObjects([plot()]);
    await tester.pump();
    await tester.tapAt(screen(state, Point3D.origin));
    await tester.pump();
    final points = state.objects
        .where((object) => object.type == Object3DType.point)
        .toList();
    expect(points, hasLength(2));
    expect(
      points.any(
        (object) => object.point.distanceTo(Point3D.origin + direction) < 1e-8,
      ),
      isTrue,
    );
    expect(
      points.any(
        (object) =>
            object.point.distanceTo(Point3D.origin + direction * -1) < 1e-8,
      ),
      isTrue,
    );
    final arc = Object3D.curve(
      points: circle.vertices.take(5).toList(),
      conic: circle.conic,
    );
    state.setObjects([arc, line, plot()]);
    await tester.pump();
    await tester.tapAt(
      screen(state, Point3D(math.cos(math.pi / 8), math.sin(math.pi / 8), 0)),
    );
    await tester.pump();
    state.replaceFormulaObjects([plot()]);
    await tester.pump();
    await tester.tapAt(screen(state, Point3D.origin));
    await tester.pump();
    final arcPoints = state.objects
        .where((o) => o.type == Object3DType.point)
        .toList();
    expect(arcPoints, hasLength(1));
    expect(
      arcPoints.single.point.distanceTo(Point3D.origin + direction),
      lessThan(1e-8),
    );
  });

  testWidgets('non-circle conic intersections stop at sampled path endpoints', (
    tester,
  ) async {
    String? instruction;
    final state = await setup(
      tester,
      onToolInstruction: (value) => instruction = value,
    );
    final curve = Object3D.curve(
      points: const [Point3D(1, 0, 0), Point3D(-1, 0, 0)],
      conic: const Conic3D(
        origin: Point3D.origin,
        axisU: Vector3D.unitX,
        axisV: Vector3D(0, 0, 2),
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 1,
        linearX: 0,
        linearY: 0,
        constant: -1,
      ),
    );
    final outsideLine = Object3D.line(
      const Point3D(-2, 0, -0.01),
      const Point3D(2, 0, -0.01),
      lineKind: Line3DKind.line,
    );
    Object3D plot() => Object3D.surface(
      vertices: const [],
      indices: const [],
    ).copyWith(documentId: 'plot', formulaRowId: 'row');
    Future<List<Object3D>> intersections(
      Object3D curve,
      Object3D line,
      Point3D curveTap,
      Point3D lineTap,
    ) async {
      state.setObjects([curve, line, plot()]);
      state.setTool(ConstructionTool.intersectionPoint);
      await tester.pump();
      await tester.tapAt(screen(state, curveTap));
      await tester.pump();
      expect(instruction, '再点击第二个相交对象');
      state.replaceFormulaObjects([plot()]);
      await tester.pump();
      await tester.tapAt(screen(state, lineTap));
      await tester.pump();
      return state.objects
          .where((object) => object.type == Object3DType.point)
          .toList();
    }

    final outsideIntersections = await intersections(
      curve,
      outsideLine,
      const Point3D(0.8, 0, 0),
      const Point3D(3, 0, -0.01),
    );
    expect(outsideIntersections, isEmpty);

    const translatedOrigin = Point3D(1e12, 0, 0);
    state.setCamera(
      Camera3D(
        target: translatedOrigin,
        distance: state.camera.distance,
        theta: state.camera.theta,
        phi: state.camera.phi,
      ),
    );
    final translatedCurve = Object3D.curve(
      points: const [Point3D(1e12 + 1, 0, 0), Point3D(1e12 - 1, 0, 0)],
      conic: const Conic3D(
        origin: translatedOrigin,
        axisU: Vector3D.unitX,
        axisV: Vector3D(0, 0, 2),
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 1,
        linearX: 0,
        linearY: 0,
        constant: -1,
      ),
    );
    final translatedOutsideLine = Object3D.line(
      const Point3D(1e12 - 2, 0, -0.001),
      const Point3D(1e12 + 2, 0, -0.001),
      lineKind: Line3DKind.line,
    );
    final translatedOutsideIntersections = await intersections(
      translatedCurve,
      translatedOutsideLine,
      const Point3D(1e12 + 0.8, 0, 0),
      const Point3D(1e12 + 3, 0, -0.001),
    );
    expect(translatedOutsideIntersections, isEmpty);

    final translatedParabola = Object3D.curve(
      points: const [Point3D(1e12, 0, 0), Point3D(1e12 + 1, 0, 1)],
      conic: const Conic3D(
        origin: translatedOrigin,
        axisU: Vector3D.unitX,
        axisV: Vector3D(0, 0, 1),
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 0,
        linearX: 0,
        linearY: -1,
        constant: 0,
      ),
    );
    final tangentLine = Object3D.line(
      const Point3D(1e12 - 2, 0, 0),
      const Point3D(1e12 + 2, 0, 0),
      lineKind: Line3DKind.line,
    );
    final translatedEndpointIntersections = await intersections(
      translatedParabola,
      tangentLine,
      const Point3D(1e12 + 0.5, 0, 0.25),
      const Point3D(1e12 + 3, 0, 0),
    );
    expect(translatedEndpointIntersections, hasLength(1));
    expect(
      translatedEndpointIntersections.single.point.distanceTo(translatedOrigin),
      lessThan(1e-9),
    );

    state.setCamera(
      Camera3D(
        target: Point3D.origin,
        distance: state.camera.distance,
        theta: state.camera.theta,
        phi: state.camera.phi,
      ),
    );
    final insideCurve = Object3D.curve(
      points: [
        for (var i = 0; i <= 10; i++)
          Point3D(-1 + i * 0.2, 0, (-1 + i * 0.2) * (-1 + i * 0.2)),
      ],
      conic: const Conic3D(
        origin: Point3D.origin,
        axisU: Vector3D.unitX,
        axisV: Vector3D(0, 0, 1),
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 0,
        linearX: 0,
        linearY: -1,
        constant: 0,
      ),
    );
    final insideLine = Object3D.line(
      const Point3D(-2, 0, 0.5),
      const Point3D(2, 0, 0.5),
      lineKind: Line3DKind.line,
    );
    final insidePoints = await intersections(
      insideCurve,
      insideLine,
      const Point3D(0.8, 0, 0.64),
      const Point3D(0, 0, 0.5),
    );
    expect(insidePoints, hasLength(2));
    expect(
      insidePoints.every(
        (object) => (object.point.x.abs() - math.sqrt(0.5)).abs() < 1e-8,
      ),
      isTrue,
    );
  });

  testWidgets('near-parallel circles with a shared center intersect twice', (
    tester,
  ) async {
    final instructions = <String>[];
    final state = await setup(tester, onToolInstruction: instructions.add);
    const tilt = 1e-320;
    final firstCircle = Object3D.curve(
      points: [
        for (var i = 0; i <= 32; i++)
          Point3D(
            math.cos(2 * math.pi * i / 32),
            math.sin(2 * math.pi * i / 32),
            0,
          ),
      ],
      conic: const Conic3D(
        origin: Point3D.origin,
        axisU: Vector3D.unitX,
        axisV: Vector3D.unitY,
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 1,
        linearX: 0,
        linearY: 0,
        constant: -1,
      ),
    );
    final tiltedCircle = Object3D.curve(
      points: [
        for (var i = 0; i <= 6; i++)
          Point3D(
            math.cos(2 * math.pi * i / 6),
            math.sin(2 * math.pi * i / 6) * math.cos(tilt),
            math.sin(2 * math.pi * i / 6) * math.sin(tilt),
          ),
      ],
      conic: Conic3D(
        origin: Point3D.origin,
        axisU: Vector3D.unitX,
        axisV: Vector3D(0, math.cos(tilt), math.sin(tilt)),
        quadraticX: 1,
        quadraticXY: 0,
        quadraticY: 1,
        linearX: 0,
        linearY: 0,
        constant: -1,
      ),
    );
    Object3D plot() => Object3D.surface(
      vertices: const [],
      indices: const [],
    ).copyWith(documentId: 'plot', formulaRowId: 'row');
    state.setObjects([firstCircle, tiltedCircle, plot()]);
    state.setTool(ConstructionTool.intersectionPoint);
    await tester.pump();

    final firstAngle = 2 * math.pi / 32;
    await tester.tapAt(
      screen(state, Point3D(math.cos(firstAngle), math.sin(firstAngle), 0)),
    );
    await tester.pump();
    final secondAngle = 2 * math.pi / 6;
    await tester.tapAt(
      screen(state, Point3D(math.cos(secondAngle), math.sin(secondAngle), 0)),
    );
    await tester.pump();
    expect(instructions, contains('再点击第二个相交对象'));

    final intersections = state.objects
        .where((object) => object.type == Object3DType.point)
        .map((object) => object.point)
        .toList();
    expect(intersections, hasLength(2));
    expect(
      intersections.any(
        (point) => point.distanceTo(const Point3D(1, 0, 0)) < 1e-8,
      ),
      isTrue,
    );
    expect(
      intersections.any(
        (point) => point.distanceTo(const Point3D(-1, 0, 0)) < 1e-8,
      ),
      isTrue,
    );
  });

  testWidgets(
    'translated near-parallel circles return accurate shared-center intersections',
    (tester) async {
      final state = await setup(tester);
      const tilt = 1e-14;
      const center = Point3D(0, 1, 1);
      final firstCircle = Object3D.curve(
        points: [
          for (var i = 0; i <= 32; i++)
            Point3D(
              math.cos(2 * math.pi * i / 32),
              1 + math.sin(2 * math.pi * i / 32),
              1,
            ),
        ],
        conic: const Conic3D(
          origin: center,
          axisU: Vector3D.unitX,
          axisV: Vector3D.unitY,
          quadraticX: 1,
          quadraticXY: 0,
          quadraticY: 1,
          linearX: 0,
          linearY: 0,
          constant: -1,
        ),
      );
      final tiltedAxisV = Vector3D(0, math.cos(tilt), math.sin(tilt));
      final tiltedCircle = Object3D.curve(
        points: [
          for (var i = 0; i <= 6; i++)
            center +
                Vector3D.unitX * math.cos(2 * math.pi * i / 6) +
                tiltedAxisV * math.sin(2 * math.pi * i / 6),
        ],
        conic: Conic3D(
          origin: center,
          axisU: Vector3D.unitX,
          axisV: tiltedAxisV,
          quadraticX: 1,
          quadraticXY: 0,
          quadraticY: 1,
          linearX: 0,
          linearY: 0,
          constant: -1,
        ),
      );
      Object3D plot() => Object3D.surface(
        vertices: const [],
        indices: const [],
      ).copyWith(documentId: 'plot', formulaRowId: 'row');
      state.setObjects([firstCircle, tiltedCircle, plot()]);
      state.setTool(ConstructionTool.intersectionPoint);
      await tester.pump();

      final firstAngle = 2 * math.pi / 32;
      await tester.tapAt(
        screen(
          state,
          center + Vector3D(math.cos(firstAngle), math.sin(firstAngle), 0),
        ),
      );
      await tester.pump();
      final secondAngle = 2 * math.pi / 6;
      await tester.tapAt(
        screen(
          state,
          center +
              Vector3D(
                math.cos(secondAngle),
                math.sin(secondAngle) * math.cos(tilt),
                math.sin(secondAngle) * math.sin(tilt),
              ),
        ),
      );
      await tester.pump();

      final intersections = state.objects
          .where((object) => object.type == Object3DType.point)
          .map((object) => object.point)
          .toList();
      expect(intersections, hasLength(2));
      expect(
        intersections.any(
          (point) => point.distanceTo(const Point3D(1, 1, 1)) < 1e-8,
        ),
        isTrue,
      );
      expect(
        intersections.any(
          (point) => point.distanceTo(const Point3D(-1, 1, 1)) < 1e-8,
        ),
        isTrue,
      );
    },
  );

  testWidgets('snapshot during creation retains point and construction links', (
    tester,
  ) async {
    var publishedDependencies = 0;
    var publishedAttachments = 0;
    var incompletePublication = false;
    final state = await setup(
      tester,
      captureScene: (canvas) {
        canvas.ensureDocumentIds();
        publishedDependencies = canvas.documentConstructionDependencies.length;
        publishedAttachments = canvas.documentPointAttachments.length;
        if (canvas.objects.any(
              (object) => object.type == Object3DType.polyhedron,
            ) &&
            publishedDependencies == 0) {
          incompletePublication = true;
        }
      },
    );
    const first = Point3D(-2, 0, 0);
    const second = Point3D(-1, 0, 0);
    state.setObjects([
      const Object3D.point(first),
      const Object3D.point(second),
    ]);
    state.setTool(ConstructionTool.tetrahedron);
    await tester.pump();
    await tester.tapAt(screen(state, first));
    await tester.pump();
    await tester.tapAt(screen(state, second));
    await tester.pump();
    expect(state.documentConstructionDependencies, hasLength(1));
    expect(publishedDependencies, 1);
    expect(incompletePublication, isFalse);

    state.setObjects([const Object3D.plane(c: 1, d: 0)]);
    state.setTool(ConstructionTool.pointOnObject);
    await tester.pump();
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(state.documentPointAttachments, hasLength(1));
    expect(state.selectedPoint, same(state.objects.last));
    expect(publishedAttachments, 1);
  });

  testWidgets('point drag controls follow the active editing tool', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setObjects([const Object3D.plane(c: 1, d: 0)]);
    state.setTool(ConstructionTool.pointOnObject);
    await tester.pump();
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    final mode = find.byKey(const ValueKey('point-drag-mode'));
    final attached = state.objects.last;
    expect(state.selectedPoint, same(attached));
    expect(state.documentPointAttachments, hasLength(1));
    expect(mode, findsNothing);

    for (final tool in [ConstructionTool.move, ConstructionTool.point]) {
      state.setTool(tool);
      await tester.pump();
      await tester.tapAt(screen(state, attached.point));
      await tester.pump();
      expect(state.selectedPoint, same(attached));
      await tester.tap(mode);
      await tester.pump();
      expect(state.pointDragMode, PointDragMode.height);
    }
  });

  testWidgets('free point starts on z=0 even over an elevated surface', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setObjects([const Object3D.plane(c: 1, d: 2)]);
    await tester.pump();
    await tester.tapAt(const Offset(340, 330));
    await tester.pump();
    expect(state.objects.last.point.z, 0);
    expect(state.selectedPoint, same(state.objects.last));
    expect(state.pointDragMode, PointDragMode.height);
  });

  testWidgets(
    'moving a source point updates its solid and deleting it preserves the solid',
    (tester) async {
      final state = await setup(tester);
      const first = Point3D(-2, 0, 0);
      const second = Point3D(-1, 0, 0);
      state.setObjects([
        const Object3D.point(first, label: 'A'),
        const Object3D.point(second, label: 'B'),
      ]);
      state.setTool(ConstructionTool.tetrahedron);
      await tester.pump();

      await tester.tapAt(screen(state, first));
      await tester.pump();
      await tester.tapAt(screen(state, second));
      await tester.pump();

      final initialSolid = state.objects.last;
      expect(initialSolid.type, Object3DType.polyhedron);
      expect(initialSolid.vertices[0], first);
      expect(initialSolid.vertices[1], second);

      state.setTool(ConstructionTool.move);
      await tester.pump();
      await tester.dragFrom(screen(state, first), const Offset(-45, 24));
      await tester.pump();

      final movedPoint = state.objects[0].point;
      final movedSolid = state.objects.last;
      expect(movedPoint.distanceTo(first), greaterThan(0.1));
      expect(movedSolid.vertices[0], movedPoint);
      expect(
        movedSolid.vertices[2].distanceTo(initialSolid.vertices[2]),
        greaterThan(0.1),
      );

      state.setTool(ConstructionTool.deleteObject);
      await tester.pump();
      await tester.tapAt(screen(state, movedPoint));
      await tester.pump();

      expect(state.objects, hasLength(2));
      expect(
        state.objects.any(
          (object) =>
              object.type == Object3DType.point && object.point == movedPoint,
        ),
        isFalse,
      );
      final preservedSolid = state.objects.singleWhere(
        (object) => object.type == Object3DType.polyhedron,
      );
      expect(preservedSolid.vertices, movedSolid.vertices);
    },
  );

  testWidgets('moving source points refreshes measurement labels', (
    tester,
  ) async {
    for (final tool in [ConstructionTool.distance, ConstructionTool.angle]) {
      final state = await setup(tester);
      const points = [Point3D(-2, 0, 0), Point3D(-1, 0, 0), Point3D(-1, 1, 0)];
      final count = tool == ConstructionTool.distance ? 2 : 3;
      state.setObjects(
        points.take(count).map((p) => Object3D.point(p)).toList(),
      );
      state.setTool(tool);
      await tester.pump();
      for (final point in points.take(count)) {
        await tester.tapAt(screen(state, point));
        await tester.pump();
      }
      final originalLabel = state.objects.last.label;
      state.setTool(ConstructionTool.move);
      await tester.pump();
      await tester.dragFrom(screen(state, points.first), const Offset(-45, 24));
      await tester.pump();

      final rebuilt = ConstructionState(tool: tool);
      for (final object in state.objects.take(count)) {
        rebuilt.addPoint(object.point);
      }
      expect(rebuilt.result!.label, isNot(originalLabel));
      expect(state.objects.last.label, rebuilt.result!.label);
      state.ensureDocumentIds();
      final document = MathDrawingDocument(
        name: 'measurement',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode3D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: state.camera,
          projection3D: state.projectionType,
          scene3D: state.objects,
          pointAttachments3D: state.documentPointAttachments,
          constructionDependencies3D: state.documentConstructionDependencies,
        ),
      );
      expect(
        MathDrawingDocument.decode(document.encode())
            .drawing
            .scene3D
            .last
            .label,
        rebuilt.result!.label,
      );
    }
  });

  testWidgets('restored construction dependencies remain editable', (
    tester,
  ) async {
    final original = await setup(tester);
    const first = Point3D(-2, 0, 0);
    const second = Point3D(-1, 0, 0);
    original.setObjects([
      const Object3D.point(first, label: 'A'),
      const Object3D.point(second, label: 'B'),
    ]);
    original.setTool(ConstructionTool.tetrahedron);
    await tester.pump();
    await tester.tapAt(screen(original, first));
    await tester.pump();
    await tester.tapAt(screen(original, second));
    await tester.pump();

    original.ensureDocumentIds();
    final document = MathDrawingDocument(
      name: 'construction',
      drawing: MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: original.camera,
        projection3D: original.projectionType,
        scene3D: original.objects,
        pointAttachments3D: original.documentPointAttachments,
        constructionDependencies3D: original.documentConstructionDependencies,
      ),
    );
    final reopenedDocument = MathDrawingDocument.decode(document.encode());
    final reopenedSnapshot = reopenedDocument.drawing;
    final reopened = await setup(tester);
    reopened.setObjects(reopenedSnapshot.scene3D);
    reopened.restoreDocumentRelationships(
      pointAttachments: reopenedSnapshot.pointAttachments3D,
      constructionDependencies: reopenedSnapshot.constructionDependencies3D,
    );
    reopened.setTool(ConstructionTool.move);
    await tester.pump();
    final oldPoint = reopened.objects.first.point;
    final oldDerived = reopened.objects.last.vertices;
    await tester.dragFrom(screen(reopened, oldPoint), const Offset(-45, 24));
    await tester.pump();

    final movedPoint = reopened.objects.first.point;
    expect(movedPoint.distanceTo(oldPoint), greaterThan(0.1));
    expect(reopened.objects.last.vertices[0], movedPoint);
    expect(
      reopened.objects.last.vertices[2].distanceTo(oldDerived[2]),
      greaterThan(0.1),
    );
  });

  testWidgets('restoration skips relationships with missing object IDs', (
    tester,
  ) async {
    final state = await setup(tester);
    const point = Point3D(0, 0, 0);
    const endpoint = Point3D(1, 0, 0);
    state.setObjects([
      Object3D.point(point).copyWith(documentId: 'point'),
      Object3D.line(point, endpoint).copyWith(documentId: 'line'),
    ]);

    expect(
      () => state.restoreDocumentRelationships(
        pointAttachments: const [
          PointAttachment(pointId: 'point', targetId: 'line'),
          PointAttachment(pointId: 'missing-point', targetId: 'line'),
          PointAttachment(pointId: 'point', targetId: 'missing-target'),
        ],
        constructionDependencies: [
          ConstructionDependency(
            objectId: 'line',
            tool: ConstructionTool.segment,
            inputPoints: const [point, endpoint],
            sourcePointIds: const ['point', null],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 3,
          ),
          ConstructionDependency(
            objectId: 'missing-object',
            tool: ConstructionTool.segment,
            inputPoints: const [point, endpoint],
            sourcePointIds: const ['point', null],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 3,
          ),
          ConstructionDependency(
            objectId: 'line',
            tool: ConstructionTool.segment,
            inputPoints: const [point, endpoint],
            sourcePointIds: const ['missing-source', null],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 3,
          ),
        ],
      ),
      returnsNormally,
    );

    expect(
      state.documentPointAttachments.map(
        (attachment) => (attachment.pointId, attachment.targetId),
      ),
      [('point', 'line')],
    );
    final restoredDependencies = state.documentConstructionDependencies;
    expect(restoredDependencies, hasLength(1));
    expect(restoredDependencies.single.objectId, 'line');
    expect(restoredDependencies.single.sourcePointIds, ['point', null]);
  });

  testWidgets(
    'restored construction and attachment chains follow a moved point',
    (tester) async {
      final state = await setup(tester);
      const a = Point3D(-2, 0, 0);
      const b = Point3D(2, 0, 0);
      const midpoint = Point3D(0, 0, 0);
      const attached = Point3D(1, 0, 0);
      state.setObjects([
        Object3D.point(a).copyWith(documentId: 'a'),
        Object3D.point(b).copyWith(documentId: 'b'),
        Object3D.point(midpoint).copyWith(documentId: 'm'),
        Object3D.line(midpoint, b).copyWith(documentId: 'segment'),
        Object3D.point(attached).copyWith(documentId: 'p'),
        Object3D.line(a, attached).copyWith(documentId: 'downstream'),
        Object3D.point(
          const Point3D(0, 1, 0),
          label: 'area',
        ).copyWith(documentId: 'area'),
        Object3D.point(const Point3D(0, 3, 0)).copyWith(documentId: 'c'),
        Object3D.curve(points: const [a, b, Point3D(0, 3, 0), a])
            .copyWith(documentId: 'curve'),
        Object3D.point(attached).copyWith(documentId: 'invalid-midpoint'),
      ]);
      ConstructionDependency dependency(
        String id,
        ConstructionTool tool,
        List<Point3D> points,
        List<String?> sources,
      ) => ConstructionDependency(
        objectId: id,
        tool: tool,
        inputPoints: points,
        sourcePointIds: sources,
        workingPlaneNormal: Vector3D.unitZ,
        polygonSides: 3,
      );
      state.restoreDocumentRelationships(
        pointAttachments: const [
          PointAttachment(pointId: 'p', targetId: 'segment'),
          PointAttachment(pointId: 'invalid-midpoint', targetId: 'segment'),
        ],
        // Intentionally reverse dependency order to exercise graph ordering.
        constructionDependencies: [
          dependency(
            'downstream',
            ConstructionTool.segment,
            [a, attached],
            ['a', 'p'],
          ),
          dependency(
            'segment',
            ConstructionTool.segment,
            [midpoint, b],
            ['m', 'b'],
          ),
          dependency('m', ConstructionTool.midpoint, [a, b], ['a', 'b']),
          dependency(
            'invalid-midpoint',
            ConstructionTool.midpoint,
            [a, a],
            ['a', 'a'],
          ),
          dependency(
            'curve',
            ConstructionTool.polyline,
            [a, b, const Point3D(0, 3, 0), a],
            ['a', 'b', 'c', null],
          ),
          dependency(
            'area',
            ConstructionTool.area,
            [a, b, const Point3D(0, 3, 0)],
            ['a', 'b', 'c'],
          ),
        ],
      );
      final document = MathDrawingDocument(
        name: 'chain',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode3D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: state.camera,
          projection3D: state.projectionType,
          scene3D: state.objects,
          pointAttachments3D: state.documentPointAttachments,
          constructionDependencies3D: state.documentConstructionDependencies,
        ),
      );
      final snapshot = MathDrawingDocument.decode(document.encode()).drawing;
      final reopened = await setup(tester);
      reopened.setObjects(snapshot.scene3D);
      reopened.restoreDocumentRelationships(
        pointAttachments: snapshot.pointAttachments3D,
        constructionDependencies: snapshot.constructionDependencies3D,
      );
      reopened.setTool(ConstructionTool.move);
      await tester.pump();
      await tester.dragFrom(screen(reopened, a), const Offset(-45, 24));
      await tester.pump();

      final movedA = reopened.objects[0].point;
      final movedMidpoint = reopened.objects[2].point;
      final movedAttached = reopened.objects[4].point;
      expect(movedA.distanceTo(a), greaterThan(0.1));
      expect(movedMidpoint, movedA.midpoint(b));
      expect(reopened.objects[3].pointA, movedMidpoint);
      expect(movedAttached.distanceTo(attached), greaterThan(0.001));
      expect(reopened.objects[5].pointA, movedA);
      expect(reopened.objects[5].pointB, movedAttached);
      expect(reopened.objects[6].label, startsWith('面积 '));
      expect(reopened.objects[8].vertices.first, movedA);
      expect(reopened.objects[8].vertices.last, movedA);
      expect(reopened.objects[9].point, movedAttached);
    },
  );
  testWidgets('attachment rejects targets constructed from the point', (
    tester,
  ) async {
    final state = await setup(tester);
    const a = Point3D(-2, 0, 0);
    const b = Point3D(2, 0, 0);
    state.setObjects([
      Object3D.point(a).copyWith(documentId: 'a'),
      Object3D.point(b).copyWith(documentId: 'b'),
      Object3D.line(a, b).copyWith(documentId: 'line'),
    ]);
    state.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'line',
          tool: ConstructionTool.line,
          inputPoints: [a, b],
          sourcePointIds: ['a', 'b'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 3,
        ),
      ],
    );
    state.setTool(ConstructionTool.attachDetachPoint);
    await tester.pump();
    await tester.tapAt(screen(state, a));
    await tester.pump();
    await tester.tapAt(screen(state, Point3D.origin));
    await tester.pump();
    expect(state.documentPointAttachments, isEmpty);
  });

  testWidgets('a constructed midpoint moves only with its sources', (
    tester,
  ) async {
    final state = await setup(tester);
    const a = Point3D(-2, 0, 0);
    const b = Point3D(2, 0, 0);
    state.setObjects([const Object3D.point(a), const Object3D.point(b)]);
    state.setTool(ConstructionTool.midpoint);
    await tester.pump();
    for (final point in [a, b]) {
      await tester.tapAt(screen(state, point));
      await tester.pump();
    }
    final midpoint = state.objects[2].point;
    expect(midpoint, a.midpoint(b));

    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, midpoint), const Offset(-45, 24));
    await tester.pump();
    expect(state.objects[2].point, midpoint);

    await tester.dragFrom(screen(state, a), const Offset(-45, 24));
    await tester.pump();
    expect(state.objects[0].point, isNot(a));
    expect(state.objects[2].point, state.objects[0].point.midpoint(b));
  });

  testWidgets('cyclic construction relationships terminate on drag', (
    tester,
  ) async {
    final state = await setup(tester);
    const a = Point3D(-2, 0, 0);
    const b = Point3D(2, 0, 0);
    const downstream = Point3D(1, 0, 0);
    state.setObjects([
      Object3D.point(a).copyWith(documentId: 'a'),
      Object3D.point(b).copyWith(documentId: 'b'),
      Object3D.point(Point3D.origin).copyWith(documentId: 'm'),
      Object3D.point(downstream).copyWith(documentId: 'n'),
    ]);
    ConstructionDependency midpoint(
      String id,
      List<Point3D> points,
      List<String> sources,
    ) => ConstructionDependency(
      objectId: id,
      tool: ConstructionTool.midpoint,
      inputPoints: points,
      sourcePointIds: sources,
      workingPlaneNormal: Vector3D.unitZ,
      polygonSides: 3,
    );
    state.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        midpoint('m', [a, b], ['a', 'b']),
        midpoint('n', [Point3D.origin, b], ['m', 'b']),
        midpoint('a', [Point3D.origin, b], ['m', 'b']),
      ],
    );
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, downstream), const Offset(-45, 24));
    await tester.pump();
    expect(state.objects[3].point, downstream);

    await tester.dragFrom(screen(state, a), const Offset(-45, 24));
    await tester.pump();
    expect(state.objects[0].point.distanceTo(a), greaterThan(0.1));
    expect(state.objects[2].point, state.objects[0].point.midpoint(b));
  });

  testWidgets(
    'polygon reconstruction retains every vertex after a source moves',
    (tester) async {
      for (final count in [3, 4]) {
        for (final hasClosingInput in [false, true]) {
          for (final truncated in [false, true]) {
            if (truncated && count != 4) continue;
            final state = await setup(tester);
            const points = [
              Point3D(-2, -1, 0),
              Point3D(1, -1, 0),
              Point3D(1, 2, 0),
              Point3D(-2, 2, 0),
            ];
            final vertices = points.take(count).toList();
            final construction = ConstructionState(
              tool: ConstructionTool.polygon,
            );
            for (final point in [...vertices, vertices.first]) {
              construction.addPoint(point);
            }
            state.setObjects([
              for (final point in vertices) Object3D.point(point),
              if (truncated)
                Object3D.polyhedron(
                  vertices: vertices.take(3).toList(),
                  indices: const [0, 1, 2],
                )
              else
                construction.result!,
            ]);
            state.ensureDocumentIds();
            final objects = state.objects;
            state.restoreDocumentRelationships(
              pointAttachments: const [],
              constructionDependencies: [
                ConstructionDependency(
                  objectId: objects.last.documentId,
                  tool: ConstructionTool.polygon,
                  inputPoints: [
                    ...vertices,
                    if (hasClosingInput) vertices.first,
                  ],
                  sourcePointIds: [
                    for (var i = 0; i < count; i++) objects[i].documentId,
                    if (hasClosingInput) objects.first.documentId,
                  ],
                  workingPlaneNormal: Vector3D.unitZ,
                  polygonSides: 6,
                ),
              ],
            );
            state.setTool(ConstructionTool.move);
            await tester.pump();
            await tester.dragFrom(
              screen(state, vertices.first),
              const Offset(-45, 24),
            );
            await tester.pump();
            final moved = state.objects.first.point;
            expect(moved.distanceTo(vertices.first), greaterThan(0.1));
            expect(
              state.objects.last.vertices,
              truncated
                  ? vertices.take(3).toList()
                  : [moved, ...vertices.skip(1)],
            );
          }
        }
      }
    },
  );

  testWidgets('rejected polygon retries use only the new source points', (
    tester,
  ) async {
    const rejected = [
      Point3D(-2, -2, 0),
      Point3D(2, 2, 0),
      Point3D(-2, 2, 0),
      Point3D(2, -2, 0),
    ];
    const retry = [Point3D(-1, -1, 0), Point3D(1, -1, 0), Point3D(0, 1, 0)];
    final state = await setup(tester);
    state.setObjects([
      for (final point in [...rejected, ...retry]) Object3D.point(point),
    ]);
    state.ensureDocumentIds();
    state.setTool(ConstructionTool.polygon);
    await tester.pump();
    for (final point in [...rejected, rejected.first, ...retry, retry.first]) {
      await tester.tapAt(screen(state, point));
      await tester.pump();
    }
    expect(state.objects, hasLength(8));
    final dependency = state.documentConstructionDependencies.single;
    expect(dependency.sourcePointIds, [
      for (final object in state.objects.skip(4).take(3)) object.documentId,
    ]);
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, retry.first), const Offset(-45, 24));
    await tester.pump();
    expect(state.objects.last.vertices, [
      state.objects[4].point,
      ...retry.skip(1),
    ]);
  });

  testWidgets('formula refresh preserves polygon retry source points', (
    tester,
  ) async {
    const rejected = [
      Point3D(-2, -2, 0),
      Point3D(2, 2, 0),
      Point3D(-2, 2, 0),
      Point3D(2, -2, 0),
    ];
    const retry = [Point3D(-1, -1, 0), Point3D(1, -1, 0), Point3D(0, 1, 0)];
    final state = await setup(tester);
    Object3D plot() => Object3D.surface(
      vertices: const [],
      indices: const [],
    ).copyWith(documentId: 'plot', formulaRowId: 'row');
    state.setObjects([
      for (final point in [...rejected, ...retry]) Object3D.point(point),
      plot(),
    ]);
    state.ensureDocumentIds();
    state.setTool(ConstructionTool.polygon);
    await tester.pump();
    for (final point in [...rejected, rejected.first, ...retry.take(2)]) {
      await tester.tapAt(screen(state, point));
      await tester.pump();
    }
    final pointer = await tester.startGesture(screen(state, retry.last));
    await tester.pump();
    expect(state.constructionPreview, isNotNull);
    state.replaceFormulaObjects([plot()]);
    await tester.pump();
    expect(state.constructionPreview, isNotNull);
    await pointer.cancel();
    await tester.pump();
    for (final point in [retry.last, retry.first]) {
      await tester.tapAt(screen(state, point));
      await tester.pump();
    }
    final dependency = state.documentConstructionDependencies.single;
    expect(dependency.sourcePointIds, [
      for (final object in state.objects.skip(4).take(3)) object.documentId,
    ]);
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, retry.first), const Offset(-45, 24));
    await tester.pump();
    expect(state.objects.last.vertices, [
      state.objects[4].point,
      ...retry.skip(1),
    ]);
  });

  testWidgets('nearby closing clicks retain polygon geometry', (tester) async {
    final state = await setup(tester);
    const vertices = [Point3D(-2, 0, 0), Point3D(0, 0, 0), Point3D(0, 2, 0)];
    state.setObjects([
      for (final point in vertices.skip(1)) Object3D.point(point),
    ]);
    state.setTool(ConstructionTool.polygon);
    await tester.pump();
    for (final point in vertices) {
      await tester.tapAt(screen(state, point));
      await tester.pump();
    }
    await tester.tapAt(screen(state, vertices.first) + const Offset(10, 0));
    await tester.pump();
    expect(state.objects, hasLength(3));
    final inputs = state.documentConstructionDependencies.single.inputPoints;
    expect(inputs, hasLength(3));
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, vertices[1]), const Offset(-45, 24));
    await tester.pump();
    expect(state.objects.last.vertices, [
      inputs.first,
      state.objects.first.point,
      vertices.last,
    ]);
  });

  testWidgets('ambiguous old closing inputs preserve polygon geometry', (
    tester,
  ) async {
    final state = await setup(tester);
    const vertices = [Point3D(-2, 0, 0), Point3D(0, 0, 0), Point3D(0, 2, 0)];
    final construction = ConstructionState(tool: ConstructionTool.polygon);
    for (final point in [...vertices, vertices.first]) {
      construction.addPoint(point);
    }
    state.setObjects([
      for (final point in vertices) Object3D.point(point),
      construction.result!,
    ]);
    state.ensureDocumentIds();
    final objects = state.objects;
    state.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        ConstructionDependency(
          objectId: objects.last.documentId,
          tool: ConstructionTool.polygon,
          inputPoints: [...vertices, const Point3D(-1.9, 0, 0)],
          sourcePointIds: [
            ...objects.take(3).map((point) => point.documentId),
            null,
          ],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 6,
        ),
      ],
    );
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, vertices.first), const Offset(-45, 24));
    await tester.pump();
    expect(
      state.objects.first.point.distanceTo(vertices.first),
      greaterThan(0.1),
    );
    expect(state.objects.last.vertices, vertices);
  });

  testWidgets('coincident polygon inputs retain their source relationships', (
    tester,
  ) async {
    final state = await setup(tester);
    const vertices = [
      Point3D(-2, -1, 0),
      Point3D(1, -1, 0),
      Point3D(1, 2, 0),
      Point3D(-2, 2, 0),
    ];
    final construction = ConstructionState(tool: ConstructionTool.polygon);
    for (final point in [...vertices, vertices.first]) {
      construction.addPoint(point);
    }
    state.setObjects([
      Object3D.point(vertices.first),
      Object3D.point(vertices[1]),
      Object3D.point(vertices[2]),
      Object3D.point(vertices.first),
      construction.result!,
    ]);
    state.ensureDocumentIds();
    final objects = state.objects;
    state.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        ConstructionDependency(
          objectId: objects.last.documentId,
          tool: ConstructionTool.polygon,
          inputPoints: [
            vertices.first,
            vertices[1],
            vertices[2],
            vertices.first,
          ],
          sourcePointIds: [
            for (final point in objects.take(4)) point.documentId,
          ],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 6,
        ),
      ],
    );
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, vertices[1]), const Offset(-30, 10));
    await tester.pump();
    expect(
      state.documentConstructionDependencies.single.sourcePointIds,
      hasLength(4),
    );
    expect(state.objects.last.vertices, vertices);
  });

  testWidgets(
    'polygon replay retains a near-first vertex after a source moves',
    (tester) async {
      final state = await setup(tester);
      const first = Point3D(0, 0, 0);
      const nearFirst = Point3D(0.0000000005, 0, 0);
      const source = Point3D(2, 0, 0);
      const other = Point3D(0, 2, 0);
      const vertices = [first, nearFirst, source, other];
      final construction = ConstructionState(tool: ConstructionTool.polygon);
      for (final point in vertices) {
        construction.addPoint(point, allowWorldClosure: false);
      }
      construction.addPoint(first, closeToFirstPoint: true);
      state.setObjects([
        Object3D.point(source).copyWith(documentId: 'source'),
        construction.result!.copyWith(documentId: 'polygon'),
      ]);
      state.restoreDocumentRelationships(
        pointAttachments: const [],
        constructionDependencies: [
          ConstructionDependency(
            objectId: 'polygon',
            tool: ConstructionTool.polygon,
            inputPoints: vertices,
            sourcePointIds: [null, null, 'source', null],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 3,
          ),
        ],
      );
      state.setTool(ConstructionTool.move);
      await tester.pump();
      await tester.dragFrom(screen(state, source), const Offset(45, 24));
      await tester.pump();
      expect(state.objects.first.point.distanceTo(source), greaterThan(0.1));
      expect(state.objects.last.vertices, [
        first,
        nearFirst,
        state.objects.first.point,
        other,
      ]);
    },
  );

  testWidgets('replaying a curve preserves vertices near its first point', (
    tester,
  ) async {
    final state = await setup(tester);
    const first = Point3D(0, 0, 0);
    const nearFirst = Point3D(0.0000000005, 0, 0);
    const source = Point3D(2, 0, 0);
    const other = Point3D(0, 2, 0);
    const vertices = [first, nearFirst, source, other, first];
    state.setObjects([
      Object3D.point(source).copyWith(documentId: 'source'),
      Object3D.curve(points: vertices).copyWith(documentId: 'curve'),
    ]);
    state.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'curve',
          tool: ConstructionTool.polyline,
          inputPoints: vertices,
          sourcePointIds: [null, null, 'source', null, null],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 3,
        ),
      ],
    );
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.dragFrom(screen(state, source), const Offset(45, 24));
    await tester.pump();
    expect(state.objects.first.point.distanceTo(source), greaterThan(0.1));
    expect(state.objects.last.vertices[2], state.objects.first.point);
    expect(state.objects.last.vertices[1], nearFirst);
  });

  testWidgets('area follows its source vertices before and after reopening', (
    tester,
  ) async {
    final original = await setup(tester);
    const vertices = [Point3D(-2, 0, 0), Point3D(0, 0, 0), Point3D(0, 2, 0)];
    original.setObjects([for (final point in vertices) Object3D.point(point)]);
    original.setTool(ConstructionTool.area);
    await tester.pump();
    for (final point in [...vertices, vertices.first]) {
      await tester.tapAt(screen(original, point));
      await tester.pump();
    }
    expect(original.objects, hasLength(4));
    expect(original.objects.last.label, '面积 2.000');

    Future<void> moveAndCheck(MathCanvas3DState state) async {
      state.setTool(ConstructionTool.move);
      await tester.pump();
      final oldPoint = state.objects.first.point;
      final oldArea = state.objects.last;
      await tester.dragFrom(screen(state, oldPoint), const Offset(-45, 24));
      await tester.pump();
      expect(state.objects.first.point.distanceTo(oldPoint), greaterThan(0.1));
      expect(
        state.objects.last.point.distanceTo(oldArea.point),
        greaterThan(0.01),
      );
      expect(state.objects.last.label, isNot(oldArea.label));
    }

    await moveAndCheck(original);
    original.ensureDocumentIds();
    final document = MathDrawingDocument(
      name: 'area',
      drawing: MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: original.camera,
        projection3D: original.projectionType,
        scene3D: original.objects,
        constructionDependencies3D: original.documentConstructionDependencies,
      ),
    );
    final snapshot = MathDrawingDocument.decode(document.encode()).drawing;
    final reopened = await setup(tester);
    reopened.setObjects(snapshot.scene3D);
    reopened.restoreDocumentRelationships(
      pointAttachments: snapshot.pointAttachments3D,
      constructionDependencies: snapshot.constructionDependencies3D,
    );
    await moveAndCheck(reopened);
  });

  testWidgets('scene replacement detaches sources in a construction', (
    tester,
  ) async {
    for (final clearFirst in [false, true]) {
      final state = await setup(tester);
      const original = Point3D(-2, 0, 0);
      const replacement = Point3D(0, 0, 0);
      const second = Point3D(2, 0, 0);
      state.setObjects([Object3D.point(original).copyWith(documentId: 'old')]);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(screen(state, original));
      await tester.pump();
      expect(state.constructionState!.points, [original]);

      if (clearFirst) state.clearObjects();
      state.setObjects([
        Object3D.point(replacement).copyWith(documentId: 'replacement'),
        Object3D.point(second).copyWith(documentId: 'second'),
      ]);
      await tester.pump();
      await tester.tapAt(screen(state, second));
      await tester.pump();
      expect(state.documentConstructionDependencies.single.sourcePointIds, [
        null,
        'second',
      ]);
      final segment = state.objects.last;
      state.setTool(ConstructionTool.move);
      await tester.pump();
      await tester.dragFrom(screen(state, replacement), const Offset(-45, 24));
      await tester.pump();
      expect(
        state.objects.first.point.distanceTo(replacement),
        greaterThan(0.1),
      );
      expect(state.objects.last.pointA, segment.pointA);
      expect(state.objects.last.pointB, segment.pointB);
    }
  });

  testWidgets('replot reports moved selected attached point', (tester) async {
    final observed = <Object3D?>[];
    final state = await setup(tester, onSelectionChanged: observed.add);
    Object3D surface(double z) => Object3D.surface(
      vertices: [Point3D(-2, -2, z), Point3D(2, -2, z), Point3D(0, 2, z)],
      indices: const [0, 1, 2],
    ).copyWith(documentId: 'plot', formulaRowId: 'row');
    state.setObjects([
      surface(0),
      Object3D.point(Point3D.origin).copyWith(documentId: 'p'),
    ]);
    state.restoreDocumentRelationships(
      pointAttachments: const [PointAttachment(pointId: 'p', targetId: 'plot')],
      constructionDependencies: const [],
    );
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.tapAt(screen(state, Point3D.origin));
    await tester.pump();
    expect(state.selectedPoint?.documentId, 'p');
    observed.clear();
    state.replaceFormulaObjects([surface(1)]);
    await tester.pump();
    expect(state.selectedPoint!.point.z, closeTo(1, 1e-8));
    expect(observed.last!.point.z, closeTo(1, 1e-8));
  });

  testWidgets('replot retains selection of a constructed point', (
    tester,
  ) async {
    final state = await setup(tester);
    const point = Point3D(-2, 0, 0);
    state.setObjects([
      Object3D.surface(
        vertices: const [],
        indices: const [],
      ).copyWith(documentId: 'plot:1', formulaRowId: 'row'),
      Object3D.point(point).copyWith(documentId: 'p'),
    ]);
    await tester.pump();
    await tester.tapAt(screen(state, point));
    await tester.pump();
    expect(state.selectedPoint?.documentId, 'p');
    state.replaceFormulaObjects([
      Object3D.surface(
        vertices: const [],
        indices: const [],
      ).copyWith(documentId: 'plot:1', formulaRowId: 'row'),
    ]);
    await tester.pump();
    expect(state.selectedPoint?.documentId, 'p');
  });

  testWidgets('replot keeps the source of a construction in progress', (
    tester,
  ) async {
    final state = await setup(tester);
    const point = Point3D(-2, 0, 0);
    state.setObjects([
      Object3D.surface(
        vertices: const [],
        indices: const [],
      ).copyWith(documentId: 'plot:1', formulaRowId: 'row'),
      Object3D.point(point).copyWith(documentId: 'p'),
    ]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, point));
    await tester.pump();
    expect(state.constructionState!.points, [point]);
    state.replaceFormulaObjects([
      Object3D.surface(
        vertices: const [],
        indices: const [],
      ).copyWith(documentId: 'plot:1', formulaRowId: 'row'),
    ]);
    await tester.pump();
    await tester.tapAt(screen(state, const Point3D(2, 2, 0)));
    await tester.pump();
    expect(
      state.documentConstructionDependencies.single.sourcePointIds.first,
      'p',
    );
  });

  testWidgets('replot preserves attachment along a short segment', (
    tester,
  ) async {
    final state = await setup(tester);
    for (final (length, offset) in [
      (1e-7, 1e-8),
      (1e-162, 1e-163),
      (1e-162, 1.0),
      (1e-320, 1e-10),
      (1e-323, 1.0),
      (1e-7, 1e308),
    ]) {
      final end = Point3D(length, 0, 0);
      for (final mesh in [false, true]) {
        Object3D target() =>
            (mesh
                    ? Object3D.surface(
                        vertices: [Point3D.origin, end, end],
                        indices: const [0, 1, 2],
                      )
                    : Object3D.curve(points: [Point3D.origin, end]))
                .copyWith(documentId: 'plot', formulaRowId: 'row');
        state.setObjects([
          target(),
          Object3D.point(Point3D(length / 2, offset, 0))
              .copyWith(documentId: 'p'),
        ]);
        state.restoreDocumentRelationships(
          pointAttachments: const [
            PointAttachment(pointId: 'p', targetId: 'plot'),
          ],
          constructionDependencies: const [],
        );
        state.replaceFormulaObjects([target()]);
        await tester.pump();
        final point = state.objects
            .singleWhere((o) => o.documentId == 'p')
            .point;
        expect(
          point.x / length,
          closeTo(0.5, 1e-5),
          reason: 'mesh: $mesh, length: $length',
        );
        expect(
          point.y / length,
          closeTo(0, 1e-5),
          reason: 'mesh: $mesh, length: $length',
        );
      }
    }
  });

  testWidgets('replot updates a moved source in an active construction', (
    tester,
  ) async {
    final state = await setup(tester);
    Object3D surface(double z) => Object3D.surface(
      vertices: [Point3D(-5, -5, z), Point3D(5, -5, z), Point3D(0, 5, z)],
      indices: const [0, 1, 2],
    ).copyWith(documentId: 'plot', formulaRowId: 'row');
    state.setObjects([
      surface(0),
      Object3D.point(Point3D.origin).copyWith(documentId: 'p'),
    ]);
    state.restoreDocumentRelationships(
      pointAttachments: const [PointAttachment(pointId: 'p', targetId: 'plot')],
      constructionDependencies: const [],
    );
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, Point3D.origin));
    await tester.pump();
    state.replaceFormulaObjects([surface(1)]);
    await tester.pump();
    expect(
      state.objects.singleWhere((o) => o.documentId == 'p').point.z,
      closeTo(1, 1e-9),
    );
    expect(state.constructionState!.points.first.z, closeTo(1, 1e-9));
    await tester.tapAt(screen(state, const Point3D(2, 2, 0)));
    await tester.pump();
    final segment = state.objects.singleWhere(
      (o) => o.type == Object3DType.line,
    );
    expect(segment.pointA.z, closeTo(1, 1e-9));
  });

  testWidgets('construction closure ignores first points beyond the viewport', (
    tester,
  ) async {
    final state = await setup(tester);
    for (final projection in ProjectionType.values) {
      state.setProjectionType(projection);
      final view = state.camera.viewMatrix();
      final right = Vector3D(view[0], view[4], view[8]).normalized();
      final center = screen(state, Point3D.origin);
      final unit = screen(state, Point3D.origin + right);
      final first =
          Point3D.origin + right * ((-10 - center.dx) / (unit.dx - center.dx));
      final projected = screen(state, first);
      expect(projected.dx, closeTo(-10, 1e-6));
      state.setTool(ConstructionTool.polyline);
      state.constructionState!.addPoint(first);
      state.constructionState!.addPoint(const Point3D(2, 0, 0));
      state.constructionState!.addPoint(const Point3D(0, 2, 0));
      await tester.pump();
      await tester.tapAt(Offset(1, projected.dy));
      await tester.pump();
      expect(
        state.constructionState!.points,
        hasLength(4),
        reason: '$projection',
      );
      expect(state.objects, isEmpty);
      state.setTool(ConstructionTool.move);
    }
  });

  testWidgets('construction closure ignores clipped perspective first points', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setProjectionType(ProjectionType.perspective);
    final eye = state.camera.position;
    final projection = Projection3D.perspective(width: 800, height: 600);
    for (final tool in [
      ConstructionTool.polygon,
      ConstructionTool.area,
      ConstructionTool.polyline,
      ConstructionTool.locus,
    ]) {
      for (final factor in [-0.1, 0.005, 200.0]) {
        final first = eye + (Point3D.origin - eye) * factor;
        final projected = worldToScreen(first, state.camera, projection);
        expect(
          projected.z < projection.near || projected.z > projection.far,
          isTrue,
        );
        state.setTool(tool);
        state.constructionState!.addPoint(first);
        state.constructionState!.addPoint(const Point3D(2, 0, 0));
        state.constructionState!.addPoint(const Point3D(0, 2, 0));
        await tester.pump();
        await tester.tapAt(Offset(projected.x, projected.y));
        await tester.pump();
        expect(
          state.constructionState!.points,
          hasLength(4),
          reason: '$tool, $factor',
        );
        expect(state.objects, isEmpty);
        state.setTool(ConstructionTool.move);
      }
      final view = state.camera.viewMatrix();
      final right = Vector3D(view[0], view[4], view[8]).normalized();
      final first = eye + (Point3D.origin - eye) * 0.005 + right * 0.01;
      state.setTool(tool);
      state.constructionState!.addPoint(first);
      state.constructionState!.addPoint(first + right * 0.5);
      state.constructionState!.addPoint(first + right * 1.0);
      await tester.pump();
      await tester.tapAt(screen(state, first));
      await tester.pump();
      expect(
        state.constructionState!.points,
        hasLength(4),
        reason: '$tool same plane',
      );
      expect(state.objects, isEmpty);
      state.setTool(ConstructionTool.move);
    }
  });

  testWidgets('perspective construction ignores hidden snap geometry', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setProjectionType(ProjectionType.perspective);
    const visible = Point3D(2, 0, 0);
    final eye = state.camera.position;
    final hidden = eye + (eye - visible);
    final tangent = Vector3D(0, 0, 0.2);
    final visibleDepth = worldToScreen(
      visible,
      state.camera,
      Projection3D.perspective(width: 800, height: 600),
    ).z;
    final justClipped = eye + (visible - eye) * ((0.1 - 5e-10) / visibleDepth);
    final objects = [
      Object3D.point(hidden),
      Object3D.polyhedron(vertices: [hidden], indices: const []),
      Object3D.curve(points: [hidden + tangent, hidden + tangent * -1]),
      Object3D.curve(points: [justClipped]),
    ];
    for (final object in objects) {
      state.setObjects([object]);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(screen(state, visible));
      await tester.pump();
      final snapped = state.constructionState!.points.single;
      final depth = worldToScreen(
        snapped,
        state.camera,
        Projection3D.perspective(width: 800, height: 600),
      ).z;
      expect(depth, greaterThanOrEqualTo(0.1));
      state.setTool(ConstructionTool.move);
    }
  });

  testWidgets('mesh snapping ignores its own hidden back-side features', (
    tester,
  ) async {
    final state = await setup(tester);
    final camera = state.camera;
    final view = camera.viewMatrix();
    final right = Vector3D(view[0], view[4], view[8]).normalized();
    final up = Vector3D(view[1], view[5], view[9]).normalized();
    final forward = (camera.target - camera.position).normalized();
    final center = camera.target + right * 1.5;

    Point3D onFront(double x, double y) => center + right * x + up * y;
    Point3D onBack(double x, double y) =>
        center + forward * 2 + right * x + up * y;

    final backVertex = onBack(0, 0);
    state.setObjects([
      Object3D.polyhedron(
        vertices: [
          onFront(-3, -2),
          onFront(3, -2),
          onFront(0, 3),
          onBack(0.35, -0.2),
          onBack(-0.35, -0.2),
          backVertex,
        ],
        indices: const [
          0,
          1,
          2,
          3,
          4,
          5,
          0,
          3,
          1,
          1,
          3,
          5,
          1,
          5,
          2,
          2,
          5,
          4,
          2,
          4,
          0,
          0,
          4,
          3,
        ],
      ),
    ]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();

    await tester.tapAt(screen(state, backVertex));
    await tester.pump();
    expect(state.constructionState!.points.single, isNot(backVertex));

    state.setTool(ConstructionTool.move);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    final visibleVertex = onFront(-3, -2);
    await tester.tapAt(screen(state, visibleVertex));
    await tester.pump();
    expect(state.constructionState!.points.single, visibleVertex);

    final sharedBackVertex = onBack(0, 0);
    state.setObjects([
      Object3D.polyhedron(
        vertices: [sharedBackVertex, onBack(0.35, -0.2), onBack(-0.35, -0.2)],
        indices: const [0, 1, 2],
      ),
      Object3D.polyhedron(
        vertices: [
          sharedBackVertex,
          onFront(-3, -2),
          onFront(3, -2),
          onFront(0, 3),
        ],
        indices: const [1, 2, 3],
      ),
    ]);
    state.setTool(ConstructionTool.move);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, sharedBackVertex));
    await tester.pump();
    expect(state.constructionState!.points.single, isNot(sharedBackVertex));

    state.setProjectionType(ProjectionType.parallel);
    state.setCamera(camera.copyWith(target: const Point3D(0, 0, 1e14)));
    final distantCamera = state.camera;
    final distantView = distantCamera.viewMatrix();
    final distantRight = Vector3D(
      distantView[0],
      distantView[4],
      distantView[8],
    ).normalized();
    final distantUp = Vector3D(
      distantView[1],
      distantView[5],
      distantView[9],
    ).normalized();
    final distantForward = (distantCamera.target - distantCamera.position)
        .normalized();
    final distantCenter = distantCamera.target + distantRight * 1.5;
    Point3D distantFront(double x, double y) =>
        distantCenter +
        distantForward * 1.875 +
        distantRight * x +
        distantUp * y;
    Point3D distantBack(double x, double y) =>
        distantCenter + distantForward * 2 + distantRight * x + distantUp * y;
    final distantBackVertex = distantBack(0, 0);
    state.setObjects([
      Object3D.polyhedron(
        vertices: [
          distantFront(-3, -2),
          distantFront(3, -2),
          distantFront(0, 3),
          distantBack(0.35, -0.2),
          distantBack(-0.35, -0.2),
          distantBackVertex,
        ],
        indices: const [
          0,
          1,
          2,
          3,
          4,
          5,
          0,
          3,
          1,
          1,
          3,
          5,
          1,
          5,
          2,
          2,
          5,
          4,
          2,
          4,
          0,
          0,
          4,
          3,
        ],
      ),
    ]);
    state.setTool(ConstructionTool.move);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, distantBackVertex));
    await tester.pump();
    expect(state.constructionState!.points.single, isNot(distantBackVertex));
  });

  testWidgets(
    'parallel sphere snapping uses the front surface across the camera plane',
    (tester) async {
      final state = await setup(tester);
      state.setProjectionType(ProjectionType.parallel);
      final eye = state.camera.position;
      final forward = (state.camera.target - eye).normalized();
      for (final distance in [-4.0, 0.0, 4.0]) {
        final center = eye + forward * distance;
        state.setObjects([Object3D.sphere(center: center, radius: 2)]);
        state.setTool(ConstructionTool.segment);
        await tester.pump();
        await tester.tapAt(const Offset(430, 300));
        await tester.pump();
        final snapped = state.constructionState!.points.single;
        expect(
          snapped.distanceTo(center),
          closeTo(2, 1e-6),
          reason: '$distance',
        );
        expect(
          (snapped - center).dot(forward),
          lessThan(0),
          reason: '$distance',
        );
        state.setTool(ConstructionTool.move);
      }
      final front = eye + forward * -4;
      final back = eye + forward * 4;
      state.setObjects([
        Object3D.sphere(center: back, radius: 2),
        Object3D.sphere(center: front, radius: 2),
      ]);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(const Offset(430, 300));
      await tester.pump();
      expect(
        state.constructionState!.points.single.distanceTo(front),
        closeTo(2, 1e-6),
      );
    },
  );

  testWidgets('sphere snapping survives formula refresh during construction', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setProjectionType(ProjectionType.parallel);
    final eye = state.camera.position;
    final forward = (state.camera.target - eye).normalized();
    final center = eye + forward * 4;
    const first = Point3D(-2, 0, 0);
    Object3D plot() => Object3D.surface(
      vertices: const [],
      indices: const [],
    ).copyWith(documentId: 'plot', formulaRowId: 'row');
    state.setObjects([
      Object3D.point(first).copyWith(documentId: 'first'),
      Object3D.sphere(center: center, radius: 2).copyWith(documentId: 'sphere'),
      plot(),
    ]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, first));
    await tester.pump();
    expect(state.constructionState!.points.single, first);
    state.replaceFormulaObjects([plot()]);
    await tester.pump();
    await tester.tapAt(const Offset(430, 300));
    await tester.pump();
    final line = state.objects.last;
    expect(line.type, Object3DType.line);
    expect(line.pointB.distanceTo(center), closeTo(2, 1e-6));
    expect((line.pointB - center).dot(forward), lessThan(0));
    expect(
      state.documentConstructionDependencies.single.sourcePointIds.first,
      'first',
    );
  });

  testWidgets('parallel snaps to a large representable sphere', (tester) async {
    final state = await setup(tester);
    state.setProjectionType(ProjectionType.parallel);
    final eye = state.camera.position;
    final construction = ConstructionState(tool: ConstructionTool.sphere);
    construction.addPoint(eye);
    expect(
      construction.addPoint(eye + Vector3D(1e154, 0, 0)),
      ConstructionAction.complete,
    );
    state.setObjects([construction.result!]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(const Offset(430, 300));
    await tester.pump();
    final snapped = state.constructionState!.points.single;
    expect(
      snapped.x.isFinite && snapped.y.isFinite && snapped.z.isFinite,
      isTrue,
    );
    expect((snapped - eye).magnitude / 1e154, closeTo(1, 1e-12));

    state.setTool(ConstructionTool.move);
    state.setObjects([Object3D.sphere(center: eye, radius: 1e155)]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(const Offset(430, 300));
    await tester.pump();
    final largeHit = state.constructionState!.points.single - eye;
    expect(
      largeHit.x.isFinite && largeHit.y.isFinite && largeHit.z.isFinite,
      isTrue,
    );
    expect((largeHit * 1e-155).magnitude, closeTo(1, 1e-12));

    state.setTool(ConstructionTool.move);
    final view = state.camera.viewMatrix();
    final right = Vector3D(view[0], view[4], view[8]);
    final offAxisCenter = eye + right * 1e155;
    state.setObjects([Object3D.sphere(center: offAxisCenter, radius: 2e155)]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(const Offset(430, 300));
    await tester.pump();
    final offAxisHit = state.constructionState!.points.single - offAxisCenter;
    expect((offAxisHit * 5e-156).magnitude, closeTo(1, 1e-12));
  });

  testWidgets('perspective snaps to the visible exit of a clipped sphere', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setProjectionType(ProjectionType.perspective);
    final eye = state.camera.position;
    state.setObjects([Object3D.sphere(center: eye, radius: 2)]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(const Offset(500, 300));
    await tester.pump();
    expect(
      state.constructionState!.points.single.distanceTo(eye),
      closeTo(2, 1e-6),
    );
  });

  testWidgets('a snapped solid vertex can begin a later construction', (
    tester,
  ) async {
    final state = await setup(tester);
    const vertex = Point3D(-2, 0, 0);
    state.setObjects([
      Object3D.polyhedron(
        vertices: const [
          vertex,
          Point3D(-1, 0, 0),
          Point3D(-2, 1, 0),
          Point3D(-2, 0, 1),
        ],
        indices: const [0, 2, 1, 0, 1, 3, 1, 2, 3, 2, 0, 3],
      ),
    ]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();

    await tester.tapAt(screen(state, vertex));
    await tester.pump();
    expect(state.constructionState!.points, [vertex]);

    const endpoint = Point3D(2, 2, 0);
    await tester.tapAt(screen(state, endpoint));
    await tester.pump();

    final segment = state.objects.singleWhere(
      (object) => object.type == Object3DType.line,
    );
    expect([segment.pointA, segment.pointB], contains(vertex));
  });

  testWidgets('polyhedron snapping skips hidden triangulation diagonals', (
    tester,
  ) async {
    final state = await setup(tester);
    const a = Point3D(-2, -2, 2);
    const b = Point3D(2, -2, 2);
    const c = Point3D(2, 2, 2);
    const d = Point3D(-2, 2, 2);
    state.setObjects([
      Object3D.polyhedron(
        vertices: const [a, b, c, d],
        indices: const [0, 1, 2, 0, 2, 3],
      ),
    ]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();

    final hiddenDiagonalMidpoint = Point3D.origin + Vector3D(0, 0, 2);
    await tester.tapAt(screen(state, hiddenDiagonalMidpoint));
    await tester.pump();
    expect(state.constructionState!.points.single.z, closeTo(0, 1e-8));

    state.setTool(ConstructionTool.segment);
    await tester.pump();
    const visibleBoundaryMidpoint = Point3D(0, -2, 2);
    await tester.tapAt(screen(state, visibleBoundaryMidpoint));
    await tester.pump();
    expect(
      state.constructionState!.points.single.distanceTo(
        visibleBoundaryMidpoint,
      ),
      lessThan(1e-8),
    );
  });

  testWidgets('polyhedron snapping honors opaque-face visibility', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setCamera(const Camera3D(theta: 0, phi: 0));
    const frontFace = Object3D.surface(
      vertices: [
        Point3D(-2, 0, -2),
        Point3D(2, 0, -2),
        Point3D(2, 0, 2),
        Point3D(-2, 0, 2),
      ],
      indices: [0, 1, 2, 0, 2, 3],
    );
    const rearSolid = Object3D.polyhedron(
      vertices: [
        Point3D(-1, -1, -1),
        Point3D(1, -1, -1),
        Point3D(1, -1, 1),
        Point3D(-1, -1, 1),
        Point3D(-1, -3, -1),
        Point3D(1, -3, -1),
        Point3D(1, -3, 1),
        Point3D(-1, -3, 1),
      ],
      indices: [
        0,
        1,
        2,
        0,
        2,
        3,
        4,
        6,
        5,
        4,
        7,
        6,
        1,
        5,
        6,
        1,
        6,
        2,
        0,
        3,
        7,
        0,
        7,
        4,
        3,
        2,
        6,
        3,
        6,
        7,
        0,
        4,
        5,
        0,
        5,
        1,
      ],
    );
    state.setObjects([frontFace, rearSolid]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();

    const hiddenRearVertex = Point3D(1, -3, 1);
    await tester.tapAt(screen(state, hiddenRearVertex));
    await tester.pump();
    expect(
      state.constructionState!.points.single.y,
      closeTo(0, 1e-8),
      reason: 'the opaque face at y=0 hides the rear vertex at y=-3',
    );

    state.setTool(ConstructionTool.segment);
    await tester.pump();
    const hiddenRearCreaseMidpoint = Point3D(1, -3, 0);
    await tester.tapAt(screen(state, hiddenRearCreaseMidpoint));
    await tester.pump();

    expect(
      state.constructionState!.points.single.y,
      closeTo(0, 1e-8),
      reason: 'the opaque face at y=0 hides the rear crease at y=-3',
    );
  });

  testWidgets('surface snapping respects opaque-face visibility', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setCamera(const Camera3D(theta: 0, phi: 0));
    const frontFace = Object3D.surface(
      vertices: [
        Point3D(-2, 0, -2),
        Point3D(2, 0, -2),
        Point3D(2, 0, 2),
        Point3D(-2, 0, 2),
      ],
      indices: [0, 1, 2, 0, 2, 3],
    );
    const rearSurface = Object3D.surface(
      vertices: [
        Point3D(-1, -3, -1),
        Point3D(1, -3, -1),
        Point3D(1, -3, 1),
        Point3D(-1, -3, 1),
      ],
      indices: [0, 1, 2, 0, 2, 3],
    );
    const hiddenVertex = Point3D(1, -3, 1);
    const hiddenEdgeMidpoint = Point3D(0, -3, -1);

    for (final hiddenFeature in [hiddenVertex, hiddenEdgeMidpoint]) {
      state.setObjects([frontFace, rearSurface]);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(screen(state, hiddenFeature));
      await tester.pump();
      expect(
        state.constructionState!.points.single.distanceTo(hiddenFeature),
        greaterThan(0.1),
        reason: 'the opaque face hides rear surface features',
      );

      state.setObjects([frontFace.copyWith(opacity: 0.5), rearSurface]);
      state.setTool(ConstructionTool.move);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(screen(state, hiddenFeature));
      await tester.pump();
      expect(
        state.constructionState!.points.single.distanceTo(hiddenFeature),
        lessThan(1e-8),
        reason: 'transparent faces do not occlude rear surface features',
      );
    }

    for (final visibleFeature in [hiddenVertex, hiddenEdgeMidpoint]) {
      state.setObjects([rearSurface]);
      state.setTool(ConstructionTool.move);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(screen(state, visibleFeature));
      await tester.pump();
      expect(
        state.constructionState!.points.single.distanceTo(visibleFeature),
        lessThan(1e-8),
        reason: 'visible surface features remain snappable',
      );
    }

    const slopedSurface = Object3D.surface(
      vertices: [
        Point3D(2, -3, 2),
        Point3D(1, -3, 2),
        Point3D(2, -3, 1),
        Point3D(8, 0, 3),
        Point3D(8, 1, -2),
        Point3D(3, 2, 3),
      ],
      indices: [0, 1, 2, 3, 4, 5],
    );
    const slopedVertex = Point3D(2, -3, 2);
    const offsetTap = Point3D(2.05, -3, 2.05);
    state.setObjects([slopedSurface]);
    state.setProjectionType(ProjectionType.parallel);
    state.setTool(ConstructionTool.move);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, offsetTap));
    await tester.pump();
    expect(
      state.constructionState!.points.single.distanceTo(slopedVertex),
      lessThan(0.01),
      reason: 'a nearby tap on a sloped surface keeps its visible vertex selectable',
    );
  });

  testWidgets('polyhedron snapping keeps its sloped vertex selectable', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setCamera(const Camera3D(theta: 0, phi: 0));
    state.setProjectionType(ProjectionType.parallel);
    const foldedPolyhedron = Object3D.polyhedron(
      vertices: [
        Point3D(2, -3, 2),
        Point3D(1, -3, 2),
        Point3D(2, -3, 1),
        Point3D(8, 0, 3),
        Point3D(8, 1, -2),
        Point3D(3, 2, 3),
      ],
      indices: [0, 1, 2, 3, 4, 5],
    );
    const vertex = Point3D(2, -3, 2);
    const offsetTap = Point3D(2.05, -3, 2.05);
    state.setObjects([foldedPolyhedron]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, offsetTap));
    await tester.pump();

    expect(
      state.constructionState!.points.single.distanceTo(vertex),
      lessThan(0.01),
      reason: 'a nearby tap does not let another face of the polyhedron hide its vertex',
    );
  });

  testWidgets('plane snapping respects opaque surface occlusion', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setCamera(const Camera3D(theta: 0, phi: 0));
    const frontFace = Object3D.surface(
      vertices: [
        Point3D(-2, 0, -2),
        Point3D(2, 0, -2),
        Point3D(2, 0, 2),
        Point3D(-2, 0, 2),
      ],
      indices: [0, 1, 2, 0, 2, 3],
    );
    const rearPlane = Object3D.plane(b: 1, c: 0, d: -3);
    const hidden = Point3D(-0.8, -3, 1.2);
    const visible = Point3D(3, -3, 1.2);

    state.setObjects([frontFace, rearPlane]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, hidden));
    await tester.pump();
    expect(
      state.constructionState!.points.single.distanceTo(hidden),
      greaterThan(0.1),
      reason: 'the opaque face hides the plane candidate behind it',
    );

    state.setTool(ConstructionTool.move);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, visible));
    await tester.pump();
    expect(
      state.constructionState!.points.single.x,
      closeTo(visible.x, 1e-8),
      reason: 'plane candidates outside the opaque face remain snappable',
    );
    expect(state.constructionState!.points.single.z, closeTo(visible.z, 1e-8));

    state.setObjects([frontFace.copyWith(opacity: 0.5), rearPlane]);
    state.setTool(ConstructionTool.move);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, hidden));
    await tester.pump();
    expect(
      state.constructionState!.points.single.x,
      closeTo(hidden.x, 1e-8),
      reason: 'transparent surfaces do not occlude plane candidates',
    );
    expect(state.constructionState!.points.single.z, closeTo(hidden.z, 1e-8));
  });

  testWidgets('object snap features respect opaque surface occlusion', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setCamera(const Camera3D(theta: 0, phi: 0));
    const frontFace = Object3D.surface(
      vertices: [
        Point3D(-2, 0, -2),
        Point3D(2, 0, -2),
        Point3D(2, 0, 2),
        Point3D(-2, 0, 2),
      ],
      indices: [0, 1, 2, 0, 2, 3],
    );
    const hidden = Point3D(-0.8, -3, 1.2);
    final hiddenFeatures = <Object3D>[
      const Object3D.point(hidden),
      const Object3D.line(hidden, Point3D(-0.6, -3, 1.2)),
      const Object3D.curve(points: [hidden]),
      const Object3D.vectorObj(origin: hidden, vector: Vector3D(0.2, 0, 0)),
    ];

    for (final projection in ProjectionType.values) {
      state.setProjectionType(projection);
      for (final feature in hiddenFeatures) {
        state.setObjects([frontFace, feature]);
        state.setTool(ConstructionTool.segment);
        await tester.pump();
        await tester.tapAt(screen(state, hidden));
        await tester.pump();
        expect(
          state.constructionState!.points.single.distanceTo(hidden),
          greaterThan(0.1),
          reason: '$projection should not snap to hidden ${feature.type}',
        );
      }

      const visible = Point3D(3, -3, 1.2);
      state.setObjects([frontFace, const Object3D.point(visible)]);
      state.setTool(ConstructionTool.move);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(screen(state, visible));
      await tester.pump();
      expect(
        state.constructionState!.points.single.distanceTo(visible),
        lessThan(1e-8),
        reason: '$projection should keep unoccluded points snappable',
      );

      state.setObjects([
        frontFace.copyWith(opacity: 0.5),
        hiddenFeatures.first,
      ]);
      state.setTool(ConstructionTool.move);
      state.setTool(ConstructionTool.segment);
      await tester.pump();
      await tester.tapAt(screen(state, hidden));
      await tester.pump();
      expect(
        state.constructionState!.points.single.distanceTo(hidden),
        lessThan(1e-8),
        reason: '$projection should not let transparent surfaces occlude',
      );
    }
  });

  testWidgets('clipped perspective points cannot intercept selection', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setCamera(const Camera3D(theta: 0, phi: 0));
    state.setProjectionType(ProjectionType.perspective);
    state.setObjects([const Object3D.point(Point3D(0, 9.95, 0))]);
    state.setTool(ConstructionTool.move);
    await tester.pump();
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(state.selectedPoint, isNull);

    state.setTool(ConstructionTool.pointOnObject);
    await tester.pump();
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(state.objects, hasLength(1));
  });

  testWidgets('construction does not snap to a clipped point', (tester) async {
    final state = await setup(tester);
    state.setCamera(const Camera3D(theta: 0, phi: 0));
    state.setProjectionType(ProjectionType.perspective);
    const clipped = Point3D(0.001, 9.95, 0);
    state.setObjects([const Object3D.point(clipped)]);
    state.setTool(ConstructionTool.segment);
    await tester.pump();
    await tester.tapAt(screen(state, clipped));
    await tester.pump();
    await tester.tapAt(const Offset(500, 300));
    await tester.pump();
    final segment = state.objects.singleWhere(
      (object) => object.type == Object3DType.line,
    );
    expect(segment.pointA.distanceTo(clipped), greaterThan(0.1));
  });

  testWidgets('visible points beyond the parallel camera remain editable', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setObjects([const Object3D.point(Point3D(0, 0, 12))]);
    await tester.pump();
    await tester.tap(find.byTooltip('3D 绘图工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('俯视 xOy'));
    await tester.pumpAndSettle();
    final initial = state.objects.single.point;
    await tester.tapAt(screen(state, initial));
    await tester.pump();
    expect(state.objects, hasLength(1));
    expect(state.selectedPoint, isNotNull);
    await tester.dragFrom(screen(state, initial), const Offset(0, -40));
    await tester.pump();
    final moved = state.objects.single.point;
    expect(moved.z, initial.z);
    expect(moved.distanceTo(initial), greaterThan(0.1));
    await tester.tapAt(screen(state, moved));
    await tester.pump();
    await tester.dragFrom(screen(state, moved), const Offset(0, -40));
    await tester.pump();
    expect(state.objects.single.point.z, greaterThan(initial.z));
  });

  testWidgets('height dragging works at close and shallow perspective depths', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setProjectionType(ProjectionType.perspective);
    while (state.camera.distance > 0.25) {
      state.zoomIn();
    }
    final forward = (state.camera.target - state.camera.position).normalized();
    for (final depth in [0.25, 0.12]) {
      final initial = state.camera.position + forward * depth;
      state.setObjects([Object3D.point(initial)]);
      await tester.pump();
      await tester.tapAt(screen(state, initial));
      await tester.pump();
      await tester.tapAt(screen(state, initial));
      await tester.pump();
      expect(state.pointDragMode, PointDragMode.height);
      await tester.dragFrom(screen(state, initial), const Offset(0, -40));
      await tester.pump();
      final raised = state.objects.single.point;
      expect(raised.z, greaterThan(initial.z), reason: 'depth=$depth');
      expect(raised.x, initial.x);
      expect(raised.y, initial.y);
      await tester.dragFrom(screen(state, raised), const Offset(0, 80));
      await tester.pump();
      expect(state.objects.single.point.z, lessThan(raised.z));
    }
  });

  for (final projection in ProjectionType.values) {
    testWidgets('point toggles height and current plane in $projection', (
      tester,
    ) async {
      final state = await setup(tester);
      state.setProjectionType(projection);
      await tester.pump();
      await tester.tapAt(const Offset(340, 330));
      await tester.pump();
      final initial = state.objects.single.point;
      final camera = state.camera;
      await tester.dragFrom(screen(state, initial), const Offset(18, -60));
      await tester.pump();
      final raised = state.objects.single.point;
      expect(raised.x, closeTo(initial.x, 1e-8));
      expect(raised.y, closeTo(initial.y, 1e-8));
      expect(raised.z, greaterThan(0));
      expect(state.camera.theta, camera.theta);
      expect(state.pointDragMode, PointDragMode.height);

      await tester.tapAt(screen(state, raised));
      await tester.pump();
      expect(state.pointDragMode, PointDragMode.plane);
      await tester.dragFrom(screen(state, raised), const Offset(70, 20));
      await tester.pump();
      final moved = state.objects.single.point;
      expect(moved.z, closeTo(raised.z, 1e-8));
      expect(moved.distanceTo(raised), greaterThan(0.1));
      expect(state.objects, hasLength(1));
    });
  }

  testWidgets('deselected point can be selected and dragged with a mouse', (
    tester,
  ) async {
    final state = await setup(tester);
    state.setTool(ConstructionTool.move);
    state.setObjects([const Object3D.point(Point3D(1, 1, 2), label: 'A')]);
    await tester.pump();
    await tester.tapAt(screen(state, state.objects.single.point));
    await tester.pump();
    expect(state.selectedPoint?.label, 'A');
    await tester.tapAt(screen(state, state.objects.single.point));
    await tester.pump();
    final start = state.objects.single.point;
    final pointer = await tester.startGesture(
      screen(state, start),
      kind: PointerDeviceKind.mouse,
    );
    await pointer.moveBy(const Offset(0, -70));
    await pointer.up();
    await tester.pump();
    expect(state.objects.single.point.z, greaterThan(start.z));
    expect(state.objects.single.point.x, start.x);
    expect(state.objects.single.point.y, start.y);
    await tester.tapAt(const Offset(100, 500));
    await tester.pump();
    expect(state.selectedPoint, isNull);
    await tester.tapAt(screen(state, state.objects.single.point));
    await tester.pump();
    expect(state.selectedPoint, isNotNull);
  });

  testWidgets(
    'floating controls do not create points and created labels are unique',
    (tester) async {
      final state = await setup(tester);
      await tester.tapAt(const Offset(340, 330));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('point-drag-mode')));
      await tester.pump();
      expect(state.pointDragMode, PointDragMode.plane);
      expect(state.objects, hasLength(1));
      await tester.tap(find.byTooltip('放大'));
      await tester.pump();
      expect(state.objects, hasLength(1));
      await tester.tapAt(const Offset(230, 410));
      await tester.pump();
      expect(state.objects, hasLength(2));
      expect(state.objects.map((object) => object.label).toSet(), hasLength(2));
    },
  );

  testWidgets('committing a point drag publishes the moved scene', (
    tester,
  ) async {
    final published = <Point3D>[];
    final state = await setup(
      tester,
      captureScene: (state) => published.add(state.objects.single.point),
    );
    state.setObjects([const Object3D.point(Point3D(1, 1, 2))]);
    await tester.pump();
    final initial = state.objects.single.point;
    published.clear();
    final pointer = await tester.startGesture(screen(state, initial));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(published, isEmpty);
    await pointer.up();
    await tester.pump();
    expect(state.objects.single.point.distanceTo(initial), greaterThan(0.1));
    expect(published, [state.objects.single.point]);
  });

  testWidgets('cancelling a point drag restores it without creating objects', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    await tester.tapAt(const Offset(340, 330));
    await tester.pump();
    final beforeCancel = sceneChanges;
    final initial = state.objects.single;
    final pointer = await tester.startGesture(screen(state, initial.point));
    await pointer.moveBy(const Offset(0, -80));
    await tester.pump();
    await pointer.cancel();
    await tester.pump();
    expect(state.objects, [initial]);
    expect(sceneChanges, beforeCancel + 1);

    final beforeToolChange = sceneChanges;
    final interrupted = await tester.startGesture(screen(state, initial.point));
    await interrupted.moveBy(const Offset(0, -80));
    await tester.pump();
    state.setTool(ConstructionTool.move);
    await tester.pump();
    expect(state.objects.single.point, initial.point);
    expect(sceneChanges, beforeToolChange + 1);
    await interrupted.cancel();
    await tester.pump();
  });

  testWidgets('cancelling before point drag threshold does not publish scene', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    await tester.tapAt(const Offset(340, 330));
    await tester.pump();
    final beforeCancel = sceneChanges;

    final pointer = await tester.startGesture(
      screen(state, state.objects.single.point),
    );
    await pointer.moveBy(const Offset(3, 0));
    await tester.pump();
    await pointer.cancel();
    await tester.pump();

    expect(state.objects, hasLength(1));
    expect(sceneChanges, beforeCancel);
  });

  testWidgets(
    'cancelling a rejected perspective height drag does not publish scene',
    (tester) async {
      var sceneChanges = 0;
      final state = await setup(tester, onSceneChanged: () => sceneChanges++);
      state.setProjectionType(ProjectionType.perspective);
      while (state.camera.distance > 0.25) {
        state.zoomIn();
      }
      state.setCamera(
        Camera3D(
          target: state.camera.target,
          distance: state.camera.distance,
          theta: state.camera.theta,
          phi: -math.pi / 6,
        ),
      );
      final forward = (state.camera.target - state.camera.position)
          .normalized();
      final initial = state.camera.position + forward * 0.12;
      state.setObjects([Object3D.point(initial)]);
      await tester.pump();
      await tester.tapAt(screen(state, initial));
      await tester.pump();
      await tester.tapAt(screen(state, initial));
      await tester.pump();
      expect(state.pointDragMode, PointDragMode.height);
      final beforeDrag = sceneChanges;

      final pointer = await tester.startGesture(screen(state, initial));
      await pointer.moveBy(const Offset(0, -500000));
      await tester.pump();
      expect(state.objects.single.point, initial);
      await pointer.cancel();
      await tester.pump();

      expect(state.objects.single.point, initial);
      expect(sceneChanges, beforeDrag);
    },
  );

  testWidgets('cancelling a constrained no-op point drag does not publish', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    const location = Point3D(1, 1, 0);
    state.setObjects([
      Object3D.point(location).copyWith(documentId: 'target'),
      Object3D.point(location).copyWith(documentId: 'attached'),
    ]);
    state.restoreDocumentRelationships(
      pointAttachments: const [
        PointAttachment(pointId: 'attached', targetId: 'target'),
      ],
      constructionDependencies: const [],
    );
    await tester.pump();
    final beforeDrag = sceneChanges;

    final pointer = await tester.startGesture(screen(state, location));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(state.objects[1].point, location);
    await pointer.cancel();
    await tester.pump();

    expect(state.objects[1].point, location);
    expect(sceneChanges, beforeDrag);
  });

  testWidgets('changing tool before point drag threshold does not publish', (
    tester,
  ) async {
    var sceneChanges = 0;
    final state = await setup(tester, onSceneChanged: () => sceneChanges++);
    await tester.tapAt(const Offset(340, 330));
    await tester.pump();
    final initial = state.objects.single;
    final beforeToolChange = sceneChanges;

    final pointer = await tester.startGesture(screen(state, initial.point));
    await pointer.moveBy(const Offset(3, 0));
    await tester.pump();
    state.setTool(ConstructionTool.move);
    await tester.pump();

    expect(state.objects, [initial]);
    expect(sceneChanges, beforeToolChange);
    await pointer.cancel();
    await tester.pump();
  });

  testWidgets(
    'planar drag arrows follow projected axes in parallel and perspective views',
    (tester) async {
      await _expectPlanarArrowsFollowAxes(
        tester,
        camera: const Camera3D(theta: 0.9, phi: 0.8),
        projectionType: ProjectionType.parallel,
        point: Point3D.origin,
      );

      const camera = Camera3D(theta: 0.9, phi: 0.8);
      final forward = (camera.target - camera.position).normalized();
      final point = camera.position + forward * 0.2;
      await _expectPlanarArrowsFollowAxes(
        tester,
        camera: camera,
        projectionType: ProjectionType.perspective,
        point: point,
      );
    },
  );

  testWidgets('trackpad pans once without triggering the delete tool', (
    tester,
  ) async {
    final state = await setup(tester);
    final point = Object3D.point(state.camera.target);
    state.setObjects([point]);
    state.setTool(ConstructionTool.deleteObject);
    await tester.pump();

    final position = screen(state, point.point);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(position);
    await pad.panZoomUpdate(position, pan: const Offset(30, 0));
    await pad.panZoomUpdate(position, pan: const Offset(60, 0));
    await pad.panZoomEnd();
    await tester.pump();

    expect(screen(state, point.point).dx, closeTo(position.dx + 60, 0.01));
    expect(state.objects, [point]);
  });

  testWidgets('two fingers pan and zoom without triggering the delete tool', (
    tester,
  ) async {
    var viewportChanges = 0;
    final state = await setup(
      tester,
      onViewportChange: () => viewportChanges++,
    );
    final camera = state.camera;
    final point = Object3D.point(camera.target);
    state.setObjects([point]);
    state.setTool(ConstructionTool.deleteObject);
    await tester.pump();

    final beforeGesture = viewportChanges;
    final position = screen(state, point.point);
    final first = await tester.startGesture(position, pointer: 1);
    final second = await tester.startGesture(
      position + const Offset(80, 0),
      pointer: 2,
    );
    await first.moveBy(const Offset(-30, 20));
    await second.moveBy(const Offset(30, 20));
    await second.up();
    await first.moveTo(screen(state, point.point));
    await first.up();
    await tester.pump();

    expect(state.objects, [point]);
    expect(viewportChanges, beforeGesture + 1);
    expect(state.camera.distance, lessThan(camera.distance));
    expect(state.camera.target.distanceTo(camera.target), greaterThan(0));

    await tester.tapAt(screen(state, point.point));
    await tester.pump();
    expect(state.objects, isEmpty);
  });

  testWidgets('two fingers navigate without moving or creating a point', (
    tester,
  ) async {
    final state = await setup(tester);
    await tester.tapAt(const Offset(340, 330));
    await tester.pump();
    final initial = state.objects.single;
    final position = screen(state, initial.point);
    final first = await tester.startGesture(position, pointer: 1);
    final second = await tester.startGesture(
      position + const Offset(80, 0),
      pointer: 2,
    );
    await first.moveBy(const Offset(-30, 0));
    await second.moveBy(const Offset(30, 0));
    await first.up();
    await second.up();
    await tester.pump();
    expect(state.objects, [initial]);
    expect(state.camera.distance, lessThan(10));
  });
}
