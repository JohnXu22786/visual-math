import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/formula_entry.dart';
import 'package:visual_math/src/models/math_expression.dart';
import 'package:visual_math/src/models/math_2d_advanced.dart';
import 'package:visual_math/src/models/math_2d_construction.dart';
import 'package:visual_math/src/models/math_2d_tool.dart';
import 'package:visual_math/src/models/math_document_content.dart';

typedef T = Math2DToolId;
typedef P = Math2DPoint;
typedef R = MathSceneRecord;
void main() {
  final records = <R>[];
  R point(String id, double x, double y) {
    final p = Math2DConstruction.point(id, P(x, y));
    records.add(p);
    return p;
  }

  R path(T t, List<R> points) {
    final r = Math2DConstruction.path(
      id: 's${records.length}',
      tool: t,
      points: points,
    );
    records.add(r);
    return r;
  }

  R make(T t, List<R> inputs, [double? value]) {
    final r = AdvancedScene.record('r${records.length}', t, inputs, value);
    records.add(r);
    return r;
  }

  AdvancedShape? shape(R r) => AdvancedScene(records).resolve(r);
  late R o, x, y, w, circle, line;
  setUp(() {
    records.clear();
    o = point('o', 0, 0);
    x = point('x', 2, 0);
    y = point('y', 0, 2);
    w = point('w', -2, 0);
    circle = make(T.circleCenterPoint, [o, x]);
    line = path(T.line, [x, w]);
  });
  test('circles copy distances and respect arc orientation', () {
    expect(shape(make(T.circleByRadius, [w, x, y]))!.radius, 4);
    expect(shape(make(T.circleCenterRadius, [o], -1)), isNull);
    expect(
      shape(make(T.semicircle, [w, x]))!.length,
      closeTo(2 * math.pi, 1e-7),
    );
    expect(shape(make(T.arc, [o, y, x]))!.length, closeTo(3 * math.pi, 1e-7));
    expect(
      shape(make(T.circumcircleArc, [y, w, x]))!.length,
      closeTo(3 * math.pi, 1e-7),
    );
    for (final t in [T.circularSector, T.circumcircleSector]) {
      expect(
        shape(
          make(
            t,
            t == T.circularSector
                ? [o, x, y]
                : [x, point('m', math.sqrt(2), math.sqrt(2)), y],
          ),
        )!.area,
        closeTo(math.pi, 1e-7),
      );
    }
    expect(shape(make(T.circleThreePoints, [w, o, x])), isNull);
  });
  test('conics satisfy the defining points and reject degenerate input', () {
    final a = point('a', 1, 1),
        b = point('b', -1, 1),
        d = point('d', 2, 4),
        e = point('e', -2, 4);
    final parabola = make(T.conic, [o, a, b, d, e]);
    final sideways = make(T.conic, [
      o,
      a,
      point('m', 1, -1),
      point('n', 4, 2),
      point('u', 4, -2),
    ]);
    final cuts = make(T.intersectionPoint, [
      sideways,
      make(T.circleCenterRadius, [o], math.sqrt(2)),
    ]);
    final tied = make(T.circleCenterRadius, [
      AdvancedScene.solution(cuts, 0),
    ], 1);
    P centerAt(double h) => AdvancedScene(
      records,
      left: -h,
      right: h,
      bottom: -h,
      top: h,
    ).resolve(tied)!.center!;
    expect(centerAt(25).y, closeTo(centerAt(36).y, 1e-7));
    final pole = shape(make(T.inversion, [parabola, o], 1))!;
    expect(pole.distanceTo(const P(.5, .5)), lessThan(1e-5));
    expect(pole.distanceTo(const P(-.5, .5)), lessThan(1e-5));
    final scaled = make(T.dilation, [parabola, o], .1);
    expect(shape(scaled)!.paths.single.last.y, greaterThanOrEqualTo(10));
    for (final p in shape(parabola)!.paths.expand((v) => v)) {
      expect(p.y, closeTo(p.x * p.x, 1e-6));
    }
    expect(shape(make(T.conic, [w, o, x, a, b])), isNull);
    expect(
      shape(make(T.ellipse, [x, w, y]))!.area,
      closeTo(math.pi * math.sqrt(8) * 2, 1e-7),
    );
    expect(shape(make(T.hyperbola, [x, w], 4)), isNull);
    expect(
      shape(make(T.hyperbola, [x, w], 2))!.paths.length,
      greaterThanOrEqualTo(2),
    );
    expect(shape(make(T.parabola, [o, line])), isNull);
    final inverse = make(T.inversion, [
      make(T.parabola, [y, line]),
      o,
    ], 1);
    expect(
      shape(inverse)!.distanceTo(const P(20 / 10601, 101 / 10601)),
      lessThan(1e-5),
    );
    expect(
      AdvancedScene(records, left: 20, right: 30).resolve(inverse)!.paths,
      shape(inverse)!.paths,
    );
    for (final p in shape(make(T.parabola, [y, line]))!.paths.first) {
      expect(p.y, closeTo(1 + p.x * p.x / 4, 1e-6));
    }
  });
  test(
    'tangents, polar and bounded intersections keep distinct real solutions',
    () {
      final ellipse = make(T.ellipse, [x, w, y]);
      final near = make(T.circleCenterRadius, [o], 2.0000001);
      expect(
        shape(make(T.intersectionPoint, [ellipse, near]))!.points,
        hasLength(4),
      );
      expect(
        shape(make(T.intersectionPoint, [ellipse, circle]))!.points,
        hasLength(2),
      );
      final square = path(T.polygon, [o, x, point('corner', 2, 2), y]);
      expect(shape(make(T.intersectionPoint, [line, square])), isNull);
      final outside = point('a', 4, 0);
      final left = path(T.segment, [o, x]);
      final right = path(T.segment, [x, outside]);
      expect(
        shape(make(T.intersectionPoint, [left, right]))!.points.single,
        const P(2, 0),
      );
      expect(
        shape(
          make(T.intersectionPoint, [
            left,
            path(T.segment, [o, outside]),
          ]),
        ),
        isNull,
      );
      final sectorA = make(T.circularSector, [o, x, y]);
      final sectorB = make(T.circularSector, [
        o,
        point('diag', math.sqrt(2), math.sqrt(2)),
        point('nw', -1, 1),
      ]);
      final only = shape(make(T.intersectionPoint, [sectorA, sectorB]))!
          .points
          .single;
      expect(only.x, closeTo(0, 1e-7));
      expect(only.y, closeTo(0, 1e-7));
      final longArc = make(T.arc, [o, x, point('down', 0, -2)]);
      final other = make(T.arc, [o, y, x]);
      expect(
        shape(make(T.intersectionPoint, [longArc, other]))!.points.single.x,
        closeTo(2, 1e-7),
      );
      final top = make(T.semicircle, [w, x]),
          bottom = make(T.semicircle, [x, w]);
      expect(
        shape(make(T.intersectionPoint, [top, bottom]))!.points,
        hasLength(2),
      );
      final pair = make(T.tangent, [outside, circle]);
      final branches = [
        for (final i in [0, 1])
          pair.copyWith(payload: {...pair.payload, 'lineIndex': i}),
      ];
      expect(
        shape(make(T.intersectionPoint, branches))!.points.single.x,
        closeTo(4, 1e-7),
      );
      for (var i = 0; i < 2; i++) {
        final branch = pair.copyWith(
          payload: {...pair.payload, 'lineIndex': i},
        );
        expect(
          shape(make(T.inversion, [branch, o], 2))!.radius,
          closeTo(1, 1e-7),
        );
      }
      expect(shape(make(T.tangent, [outside, circle]))!.lines.length, 2);
      expect(shape(make(T.tangent, [o, circle])), isNull);
      expect(
        shape(make(T.tangent, [x, circle]))!.lines.single.first.x,
        closeTo(2, 1e-7),
      );
      expect(
        shape(make(T.polarDiameter, [outside, circle]))!.lines.single.first.x,
        closeTo(1, 1e-7),
      );
      expect(
        shape(make(T.intersectionPoint, [line, circle]))!.points.length,
        2,
      );
      expect(
        shape(
          make(T.intersectionPoint, [
            path(T.segment, [o, outside]),
            circle,
          ]),
        )!.points.single.x,
        closeTo(2, 1e-7),
      );
      expect(
        shape(
          make(T.intersectionPoint, [
            circle,
            make(T.circleCenterPoint, [x, o]),
          ]),
        )!.points.length,
        2,
      );
      expect(
        shape(
          make(T.intersectionPoint, [
            circle,
            make(T.circleCenterPoint, [o, y]),
          ]),
        ),
        isNull,
      );
    },
  );
  test('measurements follow restored dependencies, handle zero slope and vertical fit', () {
    final ellipse = make(T.ellipse, [x, w, y]);
    final perimeter = make(T.distance, [ellipse]);
    final original = shape(perimeter)!.value!;
    expect(original, closeTo(15.2807911561, 1e-6));
    final area = make(T.area, [circle]);
    expect(shape(area)!.value, closeTo(4 * math.pi, 1e-7));
    records[records.indexOf(x)] = x.copyWith(parameters: {'x': 3, 'y': 0});
    expect(shape(perimeter)!.value!, greaterThan(original));
    expect(shape(R.fromJson(area.toJson()))!.value, closeTo(9 * math.pi, 1e-7));
    expect(shape(make(T.distance, [o, x]))!.value, 3);
    expect(shape(make(T.angle, [x, o, y]))!.value, 90);
    expect(shape(make(T.slope, [line]))!.value, 0);
    expect(
      shape(
        make(T.slope, [
          path(T.line, [o, y]),
        ]),
      ),
      isNull,
    );
    final list = Math2DConstruction.pointList('list', [o, y]);
    records.add(list);
    expect(shape(make(T.bestFitLine, [list]))!.lines.single.last.x, 0);
    final decimal = Math2DConstruction.pointList('decimal', [
      point('p', .1, -4),
      point('q', .1, 2),
      point('r', .1, 5),
    ]);
    records.add(decimal);
    final fit = shape(make(T.bestFitLine, [decimal]))!.lines.single;
    expect(fit.first.x, fit.last.x);
  });
  test('transforms use selected inputs and reject inversion at the center', () {
    void check(T t, List<R> inputs, double? v, double x, double y) {
      final p = shape(make(t, inputs, v))!.points.single;
      expect(p.x, closeTo(x, 1e-7));
      expect(p.y, closeTo(y, 1e-7));
    }

    final diamond = path(T.polygon, [x, y, w, point("down", 0, -2)]);
    final exterior = shape(make(T.inversion, [diamond, o], 1))!;
    expect(exterior.fill, isFalse);
    expect(exterior.paths.single.first, exterior.paths.single.last);
    check(T.rotation, [x, o], 90, 0, 2);
    check(T.fixedAngle, [x, o], 90, 0, 2);
    check(T.dilation, [x, o], -2, -4, 0);
    check(T.centralSymmetry, [x, o], null, -2, 0);
    check(T.axialSymmetry, [y, line], null, 0, -2);
    check(
      T.translation,
      [
        y,
        path(T.vector, [o, x]),
      ],
      null,
      2,
      2,
    );
    check(T.inversion, [x, o], 4, 8, 0);
    expect(shape(make(T.inversion, [o, o], 2)), isNull);
    final ray = path(T.ray, [o, x]);
    final smallCircle = make(T.circleCenterRadius, [o], 1e-6);
    expect(
      shape(make(T.inversion, [smallCircle, o], 1))!.radius,
      closeTo(1e6, 1e-6),
    );
    final broken = path(T.polyline, [w, x, point('lastCorner', 2, 2)]);
    final pieces = shape(make(T.inversion, [broken, o], 1))!;
    expect(pieces.distanceTo(const P(-9, 0)), closeTo(0, 1e-7));
    expect(pieces.distanceTo(const P(.4, .2)), lessThan(1e-5));
    final throughPole = make(T.inversion, [
      path(T.segment, [w, x]),
      o,
    ], 1);
    final restored = make(T.inversion, [throughPole, o], 1);
    expect(shape(restored)!.distanceTo(const P(1.5, 0)), closeTo(0, 1e-7));
    expect(
      shape(
        make(T.intersectionPoint, [
          restored,
          path(T.line, [o, y]),
        ]),
      ),
      isNull,
    );
    final halfOpen = make(T.inversion, [
      path(T.ray, [point('one', 1, 0), x]),
      o,
    ], 1);
    final twice = make(T.inversion, [halfOpen, x], 1);
    final atEnd = path(T.line, [point('end1', 1.5, 0), point('end2', 1.5, 1)]);
    expect(shape(make(T.intersectionPoint, [twice, atEnd])), isNull);
    final translated = make(T.translation, [
      ray,
      path(T.vector, [o, y]),
    ]);
    final vertical = path(T.line, [point('a', 5, 0), point('b', 5, 1)]);
    expect(
      shape(make(T.intersectionPoint, [translated, vertical]))!.points.single,
      const P(5, 2),
    );
    final inverse = make(T.inversion, [translated, o], 2);
    expect(shape(make(T.intersectionPoint, [inverse, line])), isNull);
    final semi = make(T.semicircle, [w, x]);
    final rays = shape(make(T.inversion, [semi, y], 2))!;
    expect(rays.ray, isTrue);
    expect(rays.paths, hasLength(2));
    expect(rays.distanceTo(const P(0, 1)), closeTo(1, 1e-7));
    expect(rays.distanceTo(const P(-7, 1)), closeTo(0, 1e-7));
    final q5 = make(T.circularSector, [o, point('u', 5, 0), point('v', 0, 5)]);
    expect(
      shape(make(T.inversion, [q5, point('pole', 3, 4)], 1))!.components
          .any((s) => s.ray),
      isTrue,
    );
    final quarter = make(T.circularSector, [o, x, y]);
    final inverted = shape(
      make(T.inversion, [quarter, point('external', 4, 4)], 2),
    )!;
    expect(inverted.distanceTo(const P(3.52, 3.36)), lessThan(1e-5));
    final enlarged = make(T.dilation, [circle, o], -2);
    expect(shape(make(T.area, [enlarged]))!.value, closeTo(math.pi * 16, 1e-8));
  });
  test(
    'affine images retain conic tangents and inverted lines exclude infinity',
    () {
      final ellipse = make(T.ellipse, [w, x, y]);
      for (final shapeRecord in [circle, ellipse]) {
        expect(shape(make(T.inversion, [shapeRecord, o], 1))!.fill, isFalse);
      }
      final rotated = make(T.rotation, [ellipse, o], 90);
      final tangent = shape(make(T.tangent, [w, rotated]))!.lines.single;
      expect(tangent.first.x, closeTo(-2, 1e-7));
      expect(tangent.last.x, closeTo(-2, 1e-7));
      final segment = path(T.segment, [
        point('first', .01, -1),
        point('last', .01, 4),
      ]);
      final arc = make(T.inversion, [segment, o], 1);
      final cut = path(T.line, [point('c', 10, -1), point('d', 10, 1)]);
      expect(
        shape(make(T.intersectionPoint, [arc, cut]))!.points,
        hasLength(2),
      );
      final vertical = path(T.line, [x, point('h', 2, 3)]);
      final inverse = make(T.inversion, [vertical, o], 2);
      final twice = make(T.inversion, [inverse, point('next', 3, 0)], 3);
      expect(
        shape(make(T.intersectionPoint, [twice, line]))!.points.single.x,
        closeTo(-6, 1e-7),
      );
      expect(shape(make(T.tangent, [y, inverse]))!.lines, hasLength(1));
      expect(
        shape(make(T.intersectionPoint, [inverse, line]))!.points.single.x,
        closeTo(2, 1e-7),
      );
    },
  );

  test('locus follows a path-constrained driver through a dependent point', () {
    final crossing = path(T.segment, [
      point("before", -.5, 0),
      point("after", .7, 0),
    ]);
    final pivot = Math2DConstruction.constrainToPath(
      "pivot",
      const P(.2, 0),
      crossing,
      records,
    );
    records.add(pivot);
    final varying = make(T.inversion, [o, pivot], 1);
    final split = shape(
      make(T.locus, [AdvancedScene.solution(varying, 0), pivot]),
    )!;
    expect(split.paths, hasLength(2));
    expect(split.distanceTo(const P(0, 0)), greaterThan(.7));
    final wide = path(T.segment, [w, point('wide', 4, 0)]);
    final mobile = Math2DConstruction.constrainToPath(
      'mobile',
      const P(1, 0),
      wide,
      records,
    );
    final half = Math2DConstruction.midpoint('half', mobile, o);
    records.addAll([mobile, half]);
    final inverted = make(T.inversion, [half, o], 1);
    final pieces = shape(
      make(T.locus, [AdvancedScene.solution(inverted, 0), mobile]),
    )!;
    expect(pieces.distanceTo(const P(0, 0)), closeTo(.5, 1e-7));
    final segment = path(T.segment, [o, x]);
    final driver = Math2DConstruction.constrainToPath(
      'driver',
      const P(1, 0),
      segment,
      records,
    );
    final mid = Math2DConstruction.midpoint('mid', driver, y);
    records.addAll([driver, mid]);
    final movingVertex = make(T.fixedAngle, [o, driver], 90);
    final sweepAngle = shape(
      make(T.locus, [AdvancedScene.solution(movingVertex, 0), driver]),
    )!;
    expect(sweepAngle.distanceTo(const P(1, -1)), closeTo(0, 1e-7));
    final infinite = Math2DConstruction.constrainToPath(
      'onLine',
      const P(1, 0),
      line,
      records,
    );
    records.add(infinite);
    final mobileCenter = make(T.dilation, [y, infinite], .99);
    final sweep = shape(
      make(T.locus, [AdvancedScene.solution(mobileCenter, 0), infinite]),
    )!;
    expect(sweep.distanceTo(const P(9, 1.98)), closeTo(0, 1e-7));
    final movingCircle = make(T.circleCenterRadius, [driver], 1);
    final temporary = make(T.intersectionPoint, [
      movingCircle,
      path(T.line, [o, y]),
    ]);
    final partial = shape(
      make(T.locus, [AdvancedScene.solution(temporary, 0), driver]),
    )!;
    expect(partial.paths.single.last.y, closeTo(0, 1e-8));
    final moved = Math2DConstruction.constrainToPath(
      driver.id,
      const P(1.5, 0),
      segment,
      records,
    );
    expect(
      AdvancedScene([...records, moved]).resolve(records.last)!.paths,
      partial.paths,
    );
    final pair = make(T.tangent, [point('external', 4, 0), circle]);
    final reflected = make(T.axialSymmetry, [
      infinite,
      pair.copyWith(payload: {...pair.payload, 'lineIndex': 1}),
    ]);
    expect(
      shape(make(T.locus, [AdvancedScene.solution(reflected, 0), infinite]))!
          .lines,
      hasLength(1),
    );
    final far = Math2DConstruction.midpoint(
      'far',
      point('farAnchor', 8, 4),
      infinite,
    );
    records.add(far);
    final chained = make(T.dilation, [far, o], .1);
    expect(
      shape(make(T.locus, [AdvancedScene.solution(chained, 0), infinite]))!
          .distanceTo(const P(-9, .2)),
      closeTo(0, 1e-7),
    );
    expect(
      shape(make(T.locus, [far, infinite]))!.distanceTo(const P(-10, 2)),
      closeTo(0, 1e-7),
    );
    final small = make(T.dilation, [infinite, o], .1);
    expect(
      shape(make(T.locus, [AdvancedScene.solution(small, 0), infinite]))!
          .distanceTo(const P(9, 0)),
      closeTo(0, 1e-9),
    );
    final locus = shape(make(T.locus, [mid, driver]))!.paths.single;
    expect(locus.first, const P(0, 1));
    expect(locus.last, const P(1, 1));
    final image = make(T.centralSymmetry, [driver, y]);
    final dependent = AdvancedScene.solution(image, 0);
    final trace = shape(make(T.locus, [dependent, driver]))!.paths.single;
    expect(trace.first, const P(0, 4));
    expect(trace.last, const P(-2, 4));
    expect(shape(make(T.locus, [x, driver])), isNull);
  });
  test('function analysis follows live identities, respects open bounds and ignores poles', () {
    AdvancedScene scene(String expression, {double? min, double bound = 10}) =>
        AdvancedScene(
          left: -bound,
          right: bound,
          records,
          formulas: [
            FormulaEntry(
              id: 'f',
              rawExpression: expression,
              parsed: MathExpression.fromInput(expression),
              domainMin: min,
              includeDomainMin: false,
            ),
          ],
        );
    final f = scene('x^2-1').functions.single;
    final edge = path(T.segment, [point('neg', -1, -1), o]);
    final lower = make(T.semicircle, [x, w]);
    expect(
      scene("sqrt(4-x^2)")
          .resolve(make(T.intersectionPoint, [f, lower]))!
          .points,
      hasLength(2),
    );
    final quadrant = make(T.circularSector, [o, x, y]);
    expect(
      scene("sqrt(4-x^2)").resolve(make(T.intersectionPoint, [f, quadrant])),
      isNull,
    );
    final unitCircle = make(T.circleCenterRadius, [o], 1);
    expect(
      scene("sqrt(1-x^2)").resolve(make(T.intersectionPoint, [f, unitCircle])),
      isNull,
    );
    expect(
      scene("1")
          .resolve(make(T.intersectionPoint, [f, unitCircle]))!
          .points
          .single
          .x,
      closeTo(0, 1e-7),
    );
    final box = path(T.polygon, [o, x, point('corner', 2, 2), y]);
    expect(scene('0').resolve(make(T.intersectionPoint, [f, box])), isNull);
    final tangentLine = path(T.line, [
      point('above', 0, 1),
      point('side', 1, 1),
    ]);
    expect(
      scene('x^4+1')
          .resolve(make(T.intersectionPoint, [f, tangentLine]))!
          .points
          .single
          .x,
      closeTo(0, 1e-7),
    );
    expect(
      scene(
        'x^4+1',
        bound: .05,
      ).resolve(make(T.intersectionPoint, [f, tangentLine]))!.points.single.x,
      closeTo(0, 1e-7),
    );
    final decimalLine = path(T.line, [o, point('tenth', 10, 1)]);
    expect(
      scene('0.1*x').resolve(make(T.intersectionPoint, [f, decimalLine])),
      isNull,
    );
    final equivalent = AdvancedScene(
      records,
      left: -8,
      right: 8,
      formulas: [
        for (final raw in ["0.1*x", "x/10"])
          FormulaEntry(
            id: raw,
            rawExpression: raw,
            parsed: MathExpression.fromInput(raw),
          ),
      ],
    );
    expect(
      equivalent.resolve(make(T.intersectionPoint, equivalent.functions)),
      isNull,
    );
    final endpointScene = AdvancedScene(
      records,
      formulas: [
        FormulaEntry(
          id: 'side',
          rawExpression: 'x',
          parsed: MathExpression.fromInput('x'),
          domainMin: 0,
        ),
      ],
    );
    final endpoint = make(T.intersectionPoint, [
      endpointScene.functions.single,
      edge,
    ]);
    expect(endpointScene.resolve(endpoint)!.points.single, const P(0, 0));
    final overlap = AdvancedScene(
      records,
      formulas: [
        FormulaEntry(
          id: 'left',
          rawExpression: 'x',
          parsed: MathExpression.fromInput('x'),
          domainMax: 0,
        ),
        FormulaEntry(
          id: 'right',
          rawExpression: '-x',
          parsed: MathExpression.fromInput('-x'),
          domainMin: 0,
        ),
      ],
    );
    expect(
      overlap
          .resolve(make(T.intersectionPoint, overlap.functions))!
          .points
          .single,
      const P(0, 0),
    );
    final roots = make(T.zero, [f]);
    expect(scene('x^2-1').resolve(roots)!.points.length, 2);
    final live = AdvancedScene(
      records,
      formulas: [
        FormulaEntry(
          id: 'f',
          rawExpression: 'x-a',
          parsed: MathExpression.fromInput('x-a'),
          parameterValues: const {'a': 3},
        ),
      ],
    );
    expect(live.resolve(roots)!.points.single.x, closeTo(3, 1e-6));
    expect(
      scene('x^2-1', min: -1).resolve(roots)!.points.single.x,
      closeTo(1, 1e-6),
    );
    final boundaries = scene('sqrt(2-x^2)').resolve(roots)!.points;
    expect(boundaries.first.x, closeTo(-math.sqrt2, 1e-7));
    expect(boundaries.last.x, closeTo(math.sqrt2, 1e-7));
    expect(scene('sqrt(2-x^2)+0.001').resolve(roots), isNull);
    final offsetScene = AdvancedScene(
      records,
      left: -9,
      right: 11,
      formulas: [
        FormulaEntry(
          id: 'f',
          rawExpression: 'x^2',
          parsed: MathExpression.fromInput('x^2'),
        ),
      ],
    );
    expect(
      offsetScene.resolve(make(T.zero, offsetScene.functions))!.points.single.x,
      0,
    );
    final sharp = scene('sqrt(abs(x^2-2))').resolve(roots)!.points;
    expect(sharp, hasLength(2));
    expect(sharp.first.x, closeTo(-math.sqrt(2), 1e-7));
    expect(sharp.last.x, closeTo(math.sqrt(2), 1e-7));
    expect(scene('abs(x)+x').resolve(roots), isNull);
    expect(scene('sqrt(x-1)').resolve(roots)!.points.single.x, 1);
    expect(scene('sqrt(x-1)', min: 1).resolve(roots), isNull);
    expect(
      scene('sqrt(sqrt(abs(x)))')
          .resolve(make(T.extremum, [f]))!
          .points
          .single
          .x,
      closeTo(0, 1e-7),
    );
    expect(
      scene('x^6+1').resolve(make(T.extremum, [f]))!.points.single.x,
      closeTo(0, 1e-6),
    );
    final edgeMinimum = scene('(x-0.001)^2', min: 0);
    for (final t in [T.extremum, T.zero]) {
      expect(
        edgeMinimum.resolve(make(t, [f]))!.points.single.x,
        closeTo(.001, 1e-7),
      );
    }
    final flat = scene('x^4+1').resolve(make(T.extremum, [f]))!.points.single;
    expect(flat.x, closeTo(0, 1e-6));
    final tangent = make(T.tangent, [o, f]);
    final scaled = scene('0.01*sqrt(x)').resolve(tangent)!.lines.single;
    expect(scaled.first.x, scaled.last.x);
    final near = scene("0.0002*sqrt(x+0.00000001)")
        .resolve(tangent)!
        .lines
        .single;
    expect(
      (near.last.y - near.first.y) / (near.last.x - near.first.x),
      closeTo(1, 1e-5),
    );
    final slow = scene("x^0.95").resolve(tangent)!.lines.single;
    expect(slow.first.x, slow.last.x);
    expect(
      scene("x^1.1").resolve(tangent)!.lines.single.last.y,
      closeTo(0, 1e-6),
    );
    final upright = scene('sqrt(x)').resolve(tangent)!.lines.single;
    expect(upright.first.x, upright.last.x);
    expect(
      scene('1000000*x^2').resolve(tangent)!.lines.single.last.y,
      closeTo(0, 1e-7),
    );
    expect(scene('abs(x)').resolve(tangent), isNull);
    expect(
      scene('abs(x)^1.1').resolve(tangent)!.lines.single.last.y,
      closeTo(0, 1e-6),
    );
    expect(scene('abs(x)+1').resolve(tangent), isNull);
    expect(scene('x^2+1000000').resolve(tangent)!.lines.single.last.y, 1000000);
    expect(scene('x^2+0.00000000000001').resolve(roots), isNull);
    expect(scene('10000000000000000*x^2+0.1').resolve(roots), isNull);
    final linked = make(T.circleCenterRadius, [
      AdvancedScene.solution(roots, 0),
    ], 1);
    final panned = AdvancedScene(
      records,
      left: 0,
      right: 2,
      formulas: [
        FormulaEntry(
          id: 'f',
          rawExpression: 'x^2-1',
          parsed: MathExpression.fromInput('x^2-1'),
        ),
      ],
    );
    expect(panned.resolve(linked)!.center!.x, closeTo(-1, 1e-7));
    expect(scene('1/(x-0.23)').resolve(roots), isNull);
    expect(
      scene('(x-0.23)^2').resolve(roots)!.points.single.x,
      closeTo(.23, 1e-6),
    );
    expect(
      scene('x^2-1').resolve(make(T.extremum, [f]))!.points.single.y,
      closeTo(-1, 1e-6),
    );
    expect(
      scene('x^2-1')
          .resolve(make(T.intersectionPoint, [line, f]))!
          .points
          .length,
      2,
    );
  });
}
