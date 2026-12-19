import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  CurveGeometry measure(
    String source, {
    double t = 0,
    double start = 0,
    double end = 2 * math.pi,
    bool includeStart = true,
  }) => analyzeCurve(
    MathExpression.fromInput(source),
    start: start,
    end: end,
    t: t,
    includeStart: includeStart,
  );

  test('line has length but no area, with one-sided endpoint frames', () {
    final slow = measure('(t/128,0)', t: 0.5, end: 1);
    expect(slow.tangent, (1.0, 0.0));
    expect(slow.normal, (0.0, 1.0));
    expect(
      measure('(9007199254740992+t,t)', end: 1).lengthStatus,
      CurveStatus.uncertain,
    );
    for (final t in [0.0, 1.0]) {
      final g = measure('(3*t,4*t)', t: t, end: 1);
      expect(g.length, closeTo(5, 1e-8));
      expect(g.areaStatus, CurveStatus.notClosed);
      expect(g.signedArea, isNull);
      expect(g.curvature, closeTo(0, 1e-7));
      expect(g.tangent!.$1, closeTo(0.6, 1e-8));
      expect(g.normal!.$1, closeTo(-0.8, 1e-8));
    }
    expect(measure('(t,0)', end: 1e-10).signedArea, isNull);
  });
  test(
    'translated circle reverses area but preserves length and curvature',
    () {
      for (final sign in [1, -1]) {
        final g = analyzeCurve(
          MathExpression.fromInput(
            '(10+a*cos(t),$sign*a*sin(t))',
            parameterValues: {'a': 2},
          ),
          start: 0,
          end: 2 * math.pi,
          t: math.pi / 4,
        );
        expect(g.length, closeTo(4 * math.pi, 1e-6));
        expect(g.signedArea, closeTo(sign * 4 * math.pi, 1e-6));
        expect(g.curvature, closeTo(0.5, 1e-5));
        expect(g.normal!.$2, closeTo(-math.sqrt1_2, 1e-5));
        expect(g.lengthError, lessThan(1e-5));
      }
    },
  );
  test('ellipse agrees with complete elliptic integral and axis curvature', () {
    expect(
      measure('(134217728*cos(t+1),134217728*sin(t+1))').areaStatus,
      CurveStatus.converged,
    );
    expect(
      measure('(1000000000000*(cos(t)-1),1000000000000*sin(t)+t/2)').signedArea,
      isNull,
    );
    final g = measure('(2*cos(t),sin(t))');
    expect(g.length, closeTo(9.68844822055, 1e-6));
    expect(g.signedArea, closeTo(2 * math.pi, 1e-6));
    expect(g.curvature, closeTo(2, 1e-5));
  });
  test(
    'cusps, corners and incompatible second derivatives withhold frames',
    () {
      expect(
        measure('(t,max(0.00000002*abs(t),t^2))', start: -1, end: 1).tangent,
        isNull,
      );
      expect(
        measure(
          '(t,0.000001*t*abs(t)*max(0,1-2000*abs(t)))',
          start: -1,
          end: 1,
        ).curvature,
        isNull,
      );
      expect(
        measure(
          '(t,0.01*t*abs(t)*max(0,1-10000*abs(t)))',
          start: -1,
          end: 1,
        ).curvature,
        isNull,
      );
      expect(
        measure('(t,max(abs(t),4096*t^2))', start: -0.5, end: 0.5).tangent,
        isNull,
      );
      expect(
        measure(
          '(0.000001*t,0.000000000001*max(t,0)^2)',
          start: -1,
          end: 1,
        ).curvature,
        isNull,
      );
      expect(
        measure('(t^2,t^3)', t: 1e-7, start: -1, end: 1).curvature,
        isNull,
      );
      for (final source in [
        '(t^2,t^3)',
        '(t,abs(t))',
        '(1000000*t,abs(t))',
        '(t,0.000001*abs(t))',
        '(t,t*abs(t))',
        '(t^3,t^4)',
      ]) {
        final g = measure(source, start: -1, end: 1);
        expect(g.tangent, isNull, reason: source);
        expect(g.curvature, isNull);
        expect(
          g.localStatus,
          isIn([CurveStatus.stationary, CurveStatus.unstable]),
        );
      }
    },
  );
  test('invalid, uncertain, unresolved and open intervals stay distinct', () {
    expect(
      measure('(t,floor(2^44*t)/2^44)', start: -0.5, end: 0.5).tangent,
      isNull,
    );
    expect(measure('(t-(t%1),0)', end: 1e9, t: 0.5).length, isNull);
    expect(measure('(floor(t),0)', end: 1e9, t: 0.5).length, isNull);
    expect(measure("r(deg)=2").lengthStatus, CurveStatus.invalid);
    expect(measure('(t+floor(t/1000000),0)', end: 1000000).length, isNull);
    expect(measure('(1/t,t)').lengthStatus, CurveStatus.invalid);
    expect(measure('(t,exp(1000))').lengthStatus, CurveStatus.uncertain);
    expect(measure('(t,floor(t-0.123))').length, isNull);
    expect(measure('(t,1/(t-0.123))').length, isNull);
    expect(measure('(t,t)', end: 0).lengthStatus, CurveStatus.invalid);
    final g = measure('(cos(t),sin(t))', includeStart: false);
    expect(g.signedArea, isNull);
    expect(g.localStatus, CurveStatus.invalid);
    expect(g.lengthStatus, CurveStatus.uncertain);
    expect(measure('(t,t)', t: 10).localStatus, CurveStatus.invalid);
  });
  test('short intervals do not mask curvature through rounding', () {
    expect(
      measure(
        '(t,min(t^2,0.000000000000001))',
        start: -0.5,
        end: 0.5,
      ).curvature,
      anyOf(isNull, closeTo(2, 1e-6)),
    );
    expect(
      measure('(0.000001*t,1+0.00000000001*t^2)', end: 2).curvature,
      isNull,
    );
    expect(measure('(t,1-cos(t))', end: 1e-6).curvature, isNull);
    final g = measure('(t,cos(t))', end: 1e-6);
    expect(g.localStatus, CurveStatus.uncertain);
    expect(g.curvature, isNull);
  });
  test('oscillations aliased on the first grids cannot certify a line', () {
    final thin = measure(
      '(1000000*min(t,1-t,0.25),max(0,1-2048*abs(t-1/256)))',
      end: 1,
      t: 0.5,
    );
    expect(thin.signedArea, anyOf(isNull, closeTo(-488.28125, 1e-4)));
    final peak = measure('(t,max(0,1-100000*abs(t-0.1)))', end: 1, t: 0.1);
    expect(peak.length, anyOf(isNull, closeTo(2.99998, 1e-6)));
    final spike = measure('(t,max(0,1-2048*abs(t-1/256)))', end: 1, t: 0.5);
    expect(spike.length, anyOf(isNull, closeTo(2.999023675918565, 1e-6)));
    final g = measure('(t,0.000004*cos(2*pi*16512*t))', end: 1);
    expect(g.lengthStatus, CurveStatus.didNotConverge);
    expect(g.length, isNull);
  });
  test('a hole detected at t also invalidates the integral', () {
    final g = measure('(t,(t-0.1)/(t-0.1))', end: 1, t: 0.1);
    expect(g.localStatus, CurveStatus.invalid);
    expect(g.lengthStatus, CurveStatus.invalid);
    expect(measure('(t,t)', end: 1, t: 10).length, closeTo(math.sqrt2, 1e-8));
  });
  test('aliased derivative stencils do not certify zero curvature', () {
    final g = measure('(t,0.000001*cos(4000*pi*t))', start: -1, end: 1);
    expect(g.localStatus, CurveStatus.unstable);
    expect(g.curvature, isNull);
  });
}
