import 'dart:math' as dart_math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  group('Expression3D - surface parsing', () {
    test('parses z = f(x, y) surface from simple expression', () {
      final expr = Expression3D.surface('x^2 + y^2');
      expect(expr.isValid, isTrue);
      expect(expr.type, Expression3DType.surface);
    });

    test('surface evaluator returns correct z values', () {
      final expr = Expression3D.surface('x^2 + y^2');
      expect(expr.isValid, isTrue);
      expect(expr.evaluateSurface(0, 0), closeTo(0, 1e-10));
      expect(expr.evaluateSurface(1, 1), closeTo(2, 1e-10));
      expect(expr.evaluateSurface(-1, 2), closeTo(5, 1e-10));
    });

    test('treats mixed-case function names as parameters', () {
      final surface = Expression3D.surface(
        'Sin + x + sin(x) + PI',
        parameterValues: {'Sin': 2},
      );
      expect(surface.isValid, isTrue, reason: surface.parseError);
      expect(surface.parameters, {'Sin'});
      expect(
        surface.evaluateSurface(1, 0),
        closeTo(2 + 1 + dart_math.sin(1) + dart_math.pi, 1e-10),
      );
    });

    test('uppercase constants evaluate in every 3D expression type', () {
      final surface = Expression3D.surface('PI + E + LN2 + SQRT2');
      expect(surface.parameters, isEmpty);
      expect(
        surface.evaluateSurface(0, 0),
        closeTo(
          dart_math.pi + dart_math.e + dart_math.ln2 + dart_math.sqrt2,
          1e-10,
        ),
      );

      final curve = Expression3D.parametricCurve('(PI, E, t)');
      final curvePoint = curve.evaluateCurve(2);
      expect(curvePoint.x, closeTo(dart_math.pi, 1e-10));
      expect(curvePoint.y, closeTo(dart_math.e, 1e-10));
      expect(curvePoint.z, closeTo(2, 1e-10));

      final parametric = Expression3D.parametricSurface('(PI, E, u+v)');
      final surfacePoint = parametric.evaluateParametricSurface(2, 3);
      expect(surfacePoint.x, closeTo(dart_math.pi, 1e-10));
      expect(surfacePoint.y, closeTo(dart_math.e, 1e-10));
      expect(surfacePoint.z, closeTo(5, 1e-10));
    });

    test('mixed-case constant names remain adjustable parameters', () {
      for (final input in ['Pi+x', r'\Pi+x']) {
        final surface = Expression3D.surface(input);
        expect(surface.isValid, isTrue, reason: surface.parseError);
        expect(surface.parameters, {'Pi'}, reason: input);
        expect(surface.evaluateSurface(2, 0), 3, reason: input);

        final updated = Expression3D.surface(input, parameterValues: {'Pi': 4});
        expect(updated.parameters, {'Pi'}, reason: input);
        expect(updated.evaluateSurface(2, 0), 6, reason: input);
      }

      for (final name in ['pi', 'PI']) {
        final constant = Expression3D.surface('$name+x');
        expect(constant.parameters, isEmpty, reason: name);
        expect(
          constant.evaluateSurface(2, 0),
          closeTo(dart_math.pi + 2, 1e-10),
          reason: name,
        );
      }
    });

    test('constant products before parentheses accept uppercase names', () {
      for (final name in ['pi', 'PI']) {
        final surface = Expression3D.surface('$name(x+1) + sin(x)');
        expect(surface.isValid, isTrue, reason: surface.parseError);
        expect(surface.parameters, isEmpty);
        expect(
          surface.evaluateSurface(1, 0),
          closeTo(2 * dart_math.pi + dart_math.sin(1), 1e-10),
        );
      }
      final curve = Expression3D.parametricCurve('(LN2(t+1), SQRT2(t), t)');
      expect(curve.isValid, isTrue, reason: curve.parseError);
      final point = curve.evaluateCurve(2);
      expect(point.x, closeTo(3 * dart_math.ln2, 1e-10));
      expect(point.y, closeTo(2 * dart_math.sqrt2, 1e-10));
    });

    test('scientific literals retain exponents and implicit products', () {
      final surface = Expression3D.surface('1e-3x + 2E+2y + .5e1');
      expect(surface.isValid, isTrue);
      expect(surface.evaluateSurface(2, 3), closeTo(605.002, 1e-10));
      expect(surface.parameters, isEmpty);

      final parameter = Expression3D.surface(
        'a1*e-3',
        parameterValues: {'a1': 2},
      );
      expect(
        parameter.evaluateSurface(0, 0),
        closeTo(2 * dart_math.e - 3, 1e-10),
      );

      final curve = Expression3D.parametricCurve('(1e-3t, 2E+1, 1e2)');
      expect(curve.isValid, isTrue);
      final point = curve.evaluateCurve(2);
      expect(point.x, closeTo(0.002, 1e-10));
      expect(point.y, closeTo(20, 1e-10));
      expect(point.z, closeTo(100, 1e-10));
    });

    test(
      'preserves complete parameter identifiers during implicit products',
      () {
        final surface = Expression3D.surface(
          'xy_1 + a1b + 2xy + 3a1b',
          parameterValues: {'xy_1': 4, 'a1b': 5},
        );
        expect(surface.isValid, isTrue, reason: surface.parseError);
        expect(surface.parameters, {'xy_1', 'a1b'});
        expect(surface.evaluateSurface(2, 3), 36);

        final curve = Expression3D.parametricCurve(
          '(xy_1, a1b, 2t)',
          parameterValues: {'xy_1': 4, 'a1b': 5},
        );
        expect(curve.isValid, isTrue, reason: curve.parseError);
        expect(curve.parameters, {'xy_1', 'a1b'});
        final point = curve.evaluateCurve(3);
        expect([point.x, point.y, point.z], [4, 5, 6]);
      },
    );

    test(
      'implicit curve multiplication accepts leading-underscore parameters',
      () {
        final curve = Expression3D.parametricCurve(
          '(2_a*t, t, 0)',
          parameterValues: {'_a': 3},
        );

        expect(curve.isValid, isTrue, reason: curve.parseError);
        expect(curve.parameters, {'_a'});
        final point = curve.evaluateCurve(2);
        expect([point.x, point.y, point.z], [12, 2, 0]);
      },
    );

    test('surface with z= prefix works', () {
      final expr = Expression3D.surface('z = x^2 + y^2');
      expect(expr.isValid, isTrue);
      expect(expr.evaluateSurface(2, 3), closeTo(13, 1e-10));
    });

    test('surface with f(x,y)= prefix works', () {
      final expr = Expression3D.surface('f(x,y) = x^2 + y^2');
      expect(expr.isValid, isTrue);
      expect(expr.evaluateSurface(0, 0), closeTo(0, 1e-10));
    });
  });

  group('Expression3D - parametric curve', () {
    test('parses 3D parametric curve', () {
      final expr = Expression3D.parametricCurve('(cos(t), sin(t), t)');
      expect(expr.isValid, isTrue);
      expect(expr.parseError, isNull);
      expect(expr.type, Expression3DType.parametricCurve);
    });

    test('parametric curve evaluates at t values', () {
      final expr = Expression3D.parametricCurve(
        '(cos(t), sin(t), t)',
        tMin: 0,
        tMax: 2 * dart_math.pi,
      );
      expect(expr.isValid, isTrue);
      final pt0 = expr.evaluateCurve(0);
      expect(pt0.x, closeTo(1, 1e-4)); // cos(0) = 1
      expect(pt0.y, closeTo(0, 1e-4)); // sin(0) = 0
      expect(pt0.z, closeTo(0, 1e-10));

      final ptHalfPi = expr.evaluateCurve(dart_math.pi / 2);
      expect(ptHalfPi.x, closeTo(0, 1e-4));
      expect(ptHalfPi.y, closeTo(1, 1e-4));
    });

    test('rejects non-finite lower parameter bounds', () {
      for (final tMin in [
        double.negativeInfinity,
        double.infinity,
        double.nan,
      ]) {
        final expr = Expression3D.parametricCurve(
          '(t, 0, 0)',
          tMin: tMin,
          tMax: 1,
        );

        expect(expr.isValid, isFalse);
        expect(expr.sampleCurveSegments(), isEmpty);
      }
    });

    test('rejects non-finite upper parameter bounds', () {
      for (final tMax in [
        double.negativeInfinity,
        double.infinity,
        double.nan,
      ]) {
        final expr = Expression3D.parametricCurve(
          '(t, 0, 0)',
          tMin: 0,
          tMax: tMax,
        );

        expect(expr.isValid, isFalse);
        expect(expr.sampleCurveSegments(), isEmpty);
      }
    });

    test('keeps finite parameter bounds valid and sampleable', () {
      final expr = Expression3D.parametricCurve('(t, 0, 0)', tMin: 1, tMax: -1);

      expect(expr.isValid, isTrue);
      final points = expr.sampleCurveSegments(numSamples: 3).single;
      expect(points, hasLength(3));
      expect(points.map((point) => point.x), [1, 0, -1]);
    });

    test('samples opposite-sign extreme finite bounds without overflow', () {
      final expr = Expression3D.parametricCurve(
        '(t, 0, 0)',
        tMin: -1e308,
        tMax: 1e308,
      );

      final segments = expr.sampleCurveSegments(numSamples: 3);

      expect(segments, hasLength(1));
      final points = segments.single;
      expect(points, hasLength(3));
      expect(
        points.every(
          (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
        ),
        isTrue,
      );
      expect(points.map((point) => point.x), [-1e308, 0, 1e308]);
    });

    test('samples same-sign large finite bounds with exact endpoints', () {
      final expr = Expression3D.parametricCurve(
        '(t, 0, 0)',
        tMin: 1e308,
        tMax: 1.7e308,
      );

      final segments = expr.sampleCurveSegments(numSamples: 3);

      expect(segments, hasLength(1));
      final points = segments.single;
      expect(points, hasLength(3));
      expect(
        points.every(
          (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
        ),
        isTrue,
      );
      expect(points.first.x, 1e308);
      expect(points[1].x, closeTo(1.35e308, 1e292));
      expect(points.last.x, 1.7e308);
    });

    test('sampleCurve generates correct number of points', () {
      final expr = Expression3D.parametricCurve(
        '(cos(t), sin(t), t)',
        tMin: 0,
        tMax: 2 * dart_math.pi,
      );
      final pts = expr.sampleCurve(numSamples: 50);
      expect(pts.length, 50);
    });

    test(
      'keeps a continuous segment when parameter midpoint sums overflow',
      () {
        final expr = Expression3D.parametricCurve(
          '(t, 0, 0)',
          tMin: 1e308,
          tMax: 1.7e308,
        );

        final segments = expr.sampleCurveSegments(numSamples: 3);

        expect(segments, hasLength(1));
        expect(segments.single, hasLength(3));
        expect(
          segments.single.every(
            (point) => point.x.isFinite && point.y.isFinite && point.z.isFinite,
          ),
          isTrue,
        );
      },
    );

    test('preserves finite samples when an interval probe throws', () {
      final expr = Expression3D.parametricCurve(
        '(fact(t), t, 0)',
        tMin: 0,
        tMax: 1,
      );

      final segments = expr.sampleCurveSegments(numSamples: 2);

      expect(segments, hasLength(2));
      expect(segments[0], hasLength(1));
      expect(segments[0].single.x, 1);
      expect(segments[0].single.y, 0);
      expect(segments[1], hasLength(1));
      expect(segments[1].single.x, 1);
      expect(segments[1].single.y, 1);
    });

    test('splits branches when a pole falls between default samples', () {
      final expr = Expression3D.parametricCurve(
        '(1/t, 0, t)',
        tMin: -1,
        tMax: 1,
      );

      final segments = expr.sampleCurveSegments();

      expect(segments, hasLength(2));
      expect(segments.first.last.x, lessThan(0));
      expect(segments.last.first.x, greaterThan(0));
    });

    test('splits branches across a tangent pole', () {
      final expr = Expression3D.parametricCurve(
        '(tan(t), 0, t)',
        tMin: 0,
        tMax: dart_math.pi,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test('keeps a steep continuous exponential zero crossing connected', () {
      final expr = Expression3D.parametricCurve(
        '(exp(-10000*t)-exp(-8), t, 0)',
        tMin: 0,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(numSamples: 100), hasLength(1));
    });

    test('splits branches when a pole is close to a default sample', () {
      final expr = Expression3D.parametricCurve(
        '(1/(t+0.010001), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      final segments = expr.sampleCurveSegments();

      expect(segments.length, greaterThan(1));
      expect(segments.first.last.x, lessThan(0));
      expect(segments.last.first.x, greaterThan(0));
    });

    test('splits a pole immediately before a default sample', () {
      final expr = Expression3D.parametricCurve(
        '(1/(t-0.0101010100), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test('splits branches when a constant offset hides a pole sign change', () {
      final expr = Expression3D.parametricCurve(
        '(1000000000 + 1/(t-0.0101010201), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test(
      'keeps a steep shifted curve with a positive denominator connected',
      () {
        const delta = 't-0.0101010201';
        final squares = [
          '($delta)^2',
          '($delta)*($delta)',
          '-(-($delta)*($delta))',
          'abs(($delta)*($delta))',
          'sqrt(($delta)^4)',
          '(($delta)^4)^0.5',
          'pow($delta,2)',
          '($delta)^2.0',
          'pow($delta,2.0)',
          '($delta)^(1+1)',
        ];
        for (final denominator in [
          for (final square in squares) '$square+1e-20',
          'abs(($delta)^2+1e-20)',
          '($delta)^2-pow(-1,-1)*1e-20',
          '(($delta)^2+1e-20)^(0.5+0.5)',
        ]) {
          final expr = Expression3D.parametricCurve(
            '(1e9+($delta)/($denominator), 0, t)',
            tMin: -1,
            tMax: 1,
          );

          expect(expr.isValid, isTrue, reason: expr.parseError);
          expect(expr.sampleCurveSegments(), hasLength(1), reason: denominator);
        }
      },
    );

    test('splits a pole when a function evaluation cancels a constant', () {
      for (final difference in [
        'pow(0.1,1)-0.1',
        'cot(0.2)-${1 / dart_math.tan(0.2)}',
      ]) {
        final expr = Expression3D.parametricCurve(
          '(1/($difference+t-1e-25), t, 0)',
          tMin: 0,
          tMax: 1e-18,
        );

        expect(expr.isValid, isTrue, reason: expr.parseError);
        final segments = expr.sampleCurveSegments();
        expect(segments, hasLength(2), reason: difference);
        expect(segments.first.last.y, lessThan(1e-25));
        expect(segments.last.first.y, greaterThan(1e-25));
      }
    });

    test('probes a real pole beside a steep continuous coordinate', () {
      for (final expression in [
        '(1/(t+0.000001), t+1e-20/(t-0.0009765625), 0)',
        '(1/(t+0.000001), t+1e-100/(t-0.0009765625), atan(1000000*(t-0.003)))',
        '((t-1e-6)/((t-1e-6)^2+1e-20), t+1e-100/(t-0.3), 0)',
      ]) {
        final expr = Expression3D.parametricCurve(expression, tMin: 0, tMax: 1);

        expect(expr.isValid, isTrue, reason: expr.parseError);
        final segments = expr.sampleCurveSegments(numSamples: 2);
        expect(segments, hasLength(2), reason: expression);
        expect(segments.first.single.y, closeTo(0, 1e-15));
        expect(segments.last.single.y, 1);
      }
    });

    test('splits an offset pole near the start of the parameter range', () {
      final expr = Expression3D.parametricCurve(
        '(0.0001+0.0000000001/(t-0.000000000001), t, 0)',
        tMin: 0,
        tMax: 1,
      );

      expect(expr.isValid, isTrue, reason: expr.parseError);
      final segments = expr.sampleCurveSegments();
      expect(segments, hasLength(2));
      expect(segments.first.last.y, lessThan(1e-12));
      expect(segments.last.first.y, greaterThan(1e-12));
    });

    test('keeps a steep smooth crossing near a sample connected', () {
      final expr = Expression3D.parametricCurve(
        '(tanh(10000*(t-0.01010096)), 0, t)',
        tMin: 0,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('keeps a smooth steep exponential crossing connected', () {
      final expr = Expression3D.parametricCurve(
        '((t-0.000001)*exp(1000*(t-0.000001)), 0, t)',
        tMin: 0,
        tMax: 2,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test(
      'keeps an asymmetric smooth crossing connected with sparse samples',
      () {
        final expr = Expression3D.parametricCurve(
          '((t-0.01)*exp(400*(t-0.01)), 0, t)',
          tMin: -0.02,
          tMax: 0.02,
        );

        expect(expr.sampleCurveSegments(numSamples: 2), hasLength(1));
      },
    );

    test('splits branches across an even-order pole', () {
      final expr = Expression3D.parametricCurve(
        '(1/(t+0.010001)^2, 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test('splits branches when a pole falls between adaptive probes', () {
      final expr = Expression3D.parametricCurve(
        '(1/(t-0.1875), 0, t)',
        tMin: 0,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(numSamples: 3).length, greaterThan(1));
    });

    test('detects a pole with a small coordinate amplitude', () {
      final expr = Expression3D.parametricCurve(
        '(0.000000000001/(t-0.001), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test('detects a pole beside a large coordinate offset', () {
      final expr = Expression3D.parametricCurve(
        '(1000000000+1/(t-0.001), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test('detects a pole beside a large constant coordinate', () {
      final expr = Expression3D.parametricCurve(
        '(1/(t-0.001), 1000000000, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test('keeps a narrow smooth peak connected', () {
      final expr = Expression3D.parametricCurve(
        '(1/(1+((t+1/99)/0.001)^2), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('keeps a narrow smooth peak between samples connected', () {
      final expr = Expression3D.parametricCurve(
        '(1/(1+(t/0.000001)^2), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('keeps a smooth high-frequency curve connected', () {
      final expr = Expression3D.parametricCurve(
        '(sin(100000*t), 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('keeps a smooth steep curve connected at the range boundary', () {
      final expr = Expression3D.parametricCurve(
        '((1+t)^1200, 0, 0)',
        tMin: -0.9,
        tMax: 0,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('keeps a continuous cusp connected', () {
      final expr = Expression3D.parametricCurve(
        '(t^(1/4), 0, t)',
        tMin: 0,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('splits branches across a pole between interior probes', () {
      final expr = Expression3D.parametricCurve(
        '(1/(t+0.0025252525)^2, 0, t)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments().length, greaterThan(1));
    });

    test('keeps a smooth large peak in one curve segment', () {
      final expr = Expression3D.parametricCurve(
        '(100-990000*t^2, t, 0)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('keeps a smooth crossing between sparse samples connected', () {
      final expr = Expression3D.parametricCurve(
        '(4*((t+1)*99/2)^2-2*((t+1)*99/2)-1, 0, 0)',
        tMin: -1,
        tMax: 1,
      );

      expect(expr.sampleCurveSegments(), hasLength(1));
    });

    test('returns empty points for invalid curve', () {
      final expr = Expression3D.parametricCurve('invalid');
      expect(expr.isValid, isFalse);
      expect(expr.sampleCurve(), isEmpty);
    });
  });

  group('Expression3D - parametric surface', () {
    test('parses 3D parametric surface', () {
      final expr = Expression3D.parametricSurface(
        '((R + r*cos(u))*cos(v), (R + r*cos(u))*sin(v), r*sin(u))',
        uMin: 0,
        uMax: 2,
        vMin: 0,
        vMax: 2,
      );
      expect(expr.isValid, isTrue);
      expect(expr.type, Expression3DType.parametricSurface);
    });

    test('parametric surface evaluates at u,v values', () {
      final expr = Expression3D.parametricSurface(
        '(cos(u)*cos(v), cos(u)*sin(v), sin(u))', // unit sphere
        uMin: -dart_math.pi / 2,
        uMax: dart_math.pi / 2,
        vMin: 0,
        vMax: 2 * dart_math.pi,
      );
      expect(expr.isValid, isTrue);
      final pt = expr.evaluateParametricSurface(0, 0);
      expect(pt.x, closeTo(1, 1e-4));
      expect(pt.y, closeTo(0, 1e-4));
      expect(pt.z, closeTo(0, 1e-4));
    });
  });

  group('Expression3D - error handling', () {
    test('returns invalid for empty input', () {
      final expr = Expression3D.surface('');
      expect(expr.isValid, isFalse);
      expect(expr.parseError, isNotNull);
    });

    test('returns error for invalid surface expression', () {
      final expr = Expression3D.surface('x ^^ y');
      expect(expr.isValid, isFalse);
    });

    test('returns error for malformed parametric curve', () {
      final expr = Expression3D.parametricCurve('(x, y)'); // no t parameter
      expect(expr.isValid, isFalse);
    });
  });

  group('Expression3D - surface sampling', () {
    test('leaves the drawing grid open across an off-grid pole', () {
      for (final pole in [0.1, 0.166667]) {
        final mesh = Expression3D.surface('1/(x-$pole)')
            .sampleSurfaceGrid(gridX: 30, gridY: 30);
        expect(mesh.indices, hasLength(29 * 30 * 6));
        for (var i = 0; i < mesh.indices.length; i += 3) {
          final sides = mesh.indices
              .sublist(i, i + 3)
              .map((index) => mesh.vertices[index].x < pole);
          expect(sides.toSet(), hasLength(1));
        }
      }
    });

    test('keeps steep continuous folds between grid points connected', () {
      for (final formula in [
        '1000000*(y-0.1)^2',
        '(x-0.1)/((x-0.1)^2+0.00000001)',
        '(x-0.1)/((x-0.1)^2+10^(-30))',
      ]) {
        final mesh = Expression3D.surface(formula)
            .sampleSurfaceGrid(gridX: 30, gridY: 30);
        expect(mesh.indices, hasLength(30 * 30 * 6), reason: formula);
      }
    });

    test('samples each shared edge once on a dense continuous grid', () {
      const gridX = 90;
      const gridY = 70;
      const vertexCount = (gridX + 1) * (gridY + 1);
      const edgeCount =
          gridX * (gridY + 1) + (gridX + 1) * gridY + gridX * gridY;
      var samples = 0;
      final mesh = SurfaceMesh.fromFunction(
        xMin: -5,
        xMax: 5,
        yMin: -5,
        yMax: 5,
        gridX: gridX,
        gridY: gridY,
        f: (x, y) {
          samples++;
          return 2.0 * x + y;
        },
      );
      expect(mesh.vertices, hasLength(vertexCount));
      expect(mesh.indices, hasLength(gridX * gridY * 6));
      expect(samples, vertexCount + edgeCount);
    });

    test('sampleSurfaceGrid returns proper mesh data', () {
      final expr = Expression3D.surface('x^2 + y^2');
      final mesh = expr.sampleSurfaceGrid(
        xMin: -2,
        xMax: 2,
        yMin: -2,
        yMax: 2,
        gridX: 4,
        gridY: 4,
      );
      // 5x5 grid = 25 vertices
      // 4x4 cells × 2 triangles = 32 triangles = 96 indices
      expect(mesh.vertices.length, 25);
      expect(mesh.indices.length, 96);
      // Center should be at z=0
      expect(mesh.vertices[12].z, closeTo(0, 1e-10));
      // Corners should be at z=8 (2^2+2^2=8)
      expect(mesh.vertices[0].z, closeTo(8, 1e-10));
      expect(mesh.vertices[4].z, closeTo(8, 1e-10));
      expect(mesh.vertices[20].z, closeTo(8, 1e-10));
      expect(mesh.vertices[24].z, closeTo(8, 1e-10));
    });

    test('sampleSurfaceGrid handles sine waves correctly', () {
      final expr = Expression3D.surface('sin(x)*cos(y)');
      final mesh = expr.sampleSurfaceGrid(
        xMin: -dart_math.pi,
        xMax: dart_math.pi,
        yMin: -dart_math.pi,
        yMax: dart_math.pi,
        gridX: 6,
        gridY: 6,
      );
      expect(mesh.vertices.length, 49); // 7x7
      // sin(0)*cos(0) = 0
      expect(mesh.vertices[24].z, closeTo(0, 1e-10)); // center
    });

    test('returns empty mesh for invalid expression', () {
      final expr = Expression3D.surface('');
      final mesh = expr.sampleSurfaceGrid();
      expect(mesh.vertices, isEmpty);
      expect(mesh.indices, isEmpty);
    });

    test('handles limited domain correctly', () {
      final expr = Expression3D.surface('sqrt(4 - x^2 - y^2)');
      final mesh = expr.sampleSurfaceGrid(
        xMin: -1,
        xMax: 1,
        yMin: -1,
        yMax: 1,
        gridX: 4,
        gridY: 4,
      );
      expect(mesh.vertices.length, 25);
      // sqrt(4 - 0 - 0) = 2 at center
      expect(mesh.vertices[12].z, closeTo(2, 1e-5));
    });
  });

  group('Expression3D - LaTeX support', () {
    test('keyboard templates evaluate in every 3D expression type', () {
      final surface = Expression3D.surface(
        r'\sqrt[3]{\left|x\right|}+\left(y\right)!+\log_{2}\left(8\right)+\left\lfloor1.8\right\rfloor',
      );
      expect(surface.isValid, isTrue, reason: surface.parseError);
      expect(surface.evaluateSurface(-27, 3), closeTo(13, 1e-10));
      expect(surface.parameters, isEmpty);
      final negativeRoot = Expression3D.surface(r'\sqrt[3]{x}');
      expect(negativeRoot.evaluateSurface(-8, 0), closeTo(-2, 1e-10));
      final adjacentNumber = Expression3D.surface(
        r'\sqrt[3]{x}2+\left(y\right)!3',
      );
      expect(adjacentNumber.isValid, isTrue, reason: adjacentNumber.parseError);
      expect(adjacentNumber.evaluateSurface(8, 3), closeTo(22, 1e-10));
      final adjacent = Expression3D.surface(
        r'\pi x + \alpha y',
        parameterValues: {'alpha': 2},
      );
      expect(
        adjacent.evaluateSurface(2, 3),
        closeTo(2 * dart_math.pi + 6, 1e-10),
      );
      expect(adjacent.parameters, {'alpha'});
      final grouped = Expression3D.surface(
        r'\pi\left(x+1\right)+\alpha\left(y+1\right)',
        parameterValues: {'alpha': 2},
      );
      expect(grouped.isValid, isTrue, reason: grouped.parseError);
      expect(
        grouped.evaluateSurface(1, 2),
        closeTo(2 * dart_math.pi + 6, 1e-10),
      );
      final products = Expression3D.surface(
        r'\pi 2 + \alpha \beta \gamma',
        parameterValues: {'alpha': 2, 'beta': 3, 'gamma': 4},
      );
      expect(
        products.evaluateSurface(0, 0),
        closeTo(2 * dart_math.pi + 24, 1e-10),
      );
      final spacedCurve = Expression3D.parametricCurve(r'(t\,2,0,0)');
      expect(spacedCurve.isValid, isTrue, reason: spacedCurve.parseError);
      expect(spacedCurve.evaluateCurve(3).x, 6);

      final curve = Expression3D.parametricCurve(
        r'(\left|t\right|,\sqrt[3]{\left|t\right|},\left(3\right)!)',
      );
      expect(curve.isValid, isTrue, reason: curve.parseError);
      final point = curve.evaluateCurve(-27);
      expect(point.x, 27);
      expect(point.y, closeTo(3, 1e-10));
      expect(point.z, 6);
      expect(curve.parameters, isEmpty);

      final parametric = Expression3D.parametricSurface(
        r'(\left|u\right|,\sqrt[3]{v},\left(3\right)!)',
      );
      expect(parametric.isValid, isTrue, reason: parametric.parseError);
      final p = parametric.evaluateParametricSurface(-2, 27);
      expect(p.x, 2);
      expect(p.y, closeTo(3, 1e-10));
      expect(p.z, 6);
      expect(parametric.parameters, isEmpty);

      expect(Expression3D.surface(r'\sqrt[3]{').isValid, isFalse);
      expect(Expression3D.parametricCurve(r'(\left|t,0,0)').isValid, isFalse);
    });

    test('LaTeX commands work in surface expressions', () {
      final expr = Expression3D.surface(r'\sin(x) \times \cos(y)');
      expect(expr.isValid, isTrue);
      expect(expr.evaluateSurface(0, 0), closeTo(0, 1e-10));
    });

    test('frac works in surface expressions', () {
      final expr = Expression3D.surface(r'\frac{x}{y}');
      expect(expr.isValid, isTrue);
      expect(expr.evaluateSurface(4, 2), closeTo(2, 1e-10));
    });
  });

  group('Expression3D - parameters', () {
    test(
      'uppercase independent variable names remain adjustable parameters',
      () {
        final surface = Expression3D.surface('X+x+Y+y');
        expect(surface.parameters, {'X', 'Y'});
        expect(surface.evaluateSurface(2, 3), 7);
        expect(
          surface.withParameters({'X': 4, 'Y': 5}).evaluateSurface(2, 3),
          14,
        );

        final curve = Expression3D.parametricCurve('(T+t, t, 0)');
        expect(curve.parameters, {'T'});
        expect(curve.evaluateCurve(2).x, 3);
        expect(curve.withParameters({'T': 4}).evaluateCurve(2).x, 6);

        final parametric = Expression3D.parametricSurface('(U+u, V+v, 0)');
        expect(parametric.parameters, {'U', 'V'});
        expect(parametric.evaluateParametricSurface(2, 3).x, 3);
        final point = parametric
            .withParameters({'U': 4, 'V': 5})
            .evaluateParametricSurface(2, 3);
        expect(point.x, 6);
        expect(point.y, 8);
      },
    );

    test('extracts parameters from surface expression', () {
      final expr = Expression3D.surface('a*x^2 + b*y^2');
      expect(expr.parameters, contains('a'));
      expect(expr.parameters, contains('b'));
      expect(expr.parameters, isNot(contains('x')));
      expect(expr.parameters, isNot(contains('y')));
    });

    test('does not expose supported parser functions as parameters', () {
      final expr = Expression3D.surface(
        'min(x,y) + max(x,y) + gcd(2,3) + arg(x) + Re(y) + Im(x) + a',
      );

      expect(expr.isValid, isTrue, reason: expr.parseError);
      expect(expr.parameters, {'a'});
      expect(expr.evaluateSurface(1, 2), closeTo(7, 1e-10));

      final bareFunctionName = Expression3D.surface('min + x');
      expect(
        bareFunctionName.isValid,
        isTrue,
        reason: bareFunctionName.parseError,
      );
      expect(bareFunctionName.parameters, {'min'});
      expect(bareFunctionName.evaluateSurface(2, 0), 3);
    });

    test('evaluates surface with parameters', () {
      final expr = Expression3D.surface(
        'a*x^2 + b*y^2',
        parameterValues: {'a': 2, 'b': 3},
      );
      expect(expr.isValid, isTrue);
      // 2*1^2 + 3*2^2 = 2 + 12 = 14
      expect(expr.evaluateSurface(1, 2), closeTo(14, 1e-10));
    });

    test('withParameters creates updated evaluator', () {
      final expr = Expression3D.surface('a*x^2', parameterValues: {'a': 1});
      final updated = expr.withParameters({'a': 5});
      expect(updated.evaluateSurface(2, 0), closeTo(20, 1e-10));
    });
  });
}
