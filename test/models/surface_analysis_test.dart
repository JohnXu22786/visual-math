import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test(
    'parameterized gradient defines the tangent plane and unit direction',
    () {
      final field = SurfaceAnalysis(
        'z=a*x^2+x*y',
        maximum: const Point3D(3, 3, 3),
        dx: 3,
        dy: 4,
        parameters: {'a': 2},
      );
      final local = field.at(1, 2);
      expect(local.point, const Point3D(1, 2, 4));
      expect(local.gradient!.x, closeTo(6, 1e-7));
      expect(local.gradient!.y, closeTo(1, 1e-7));
      expect(local.directional, closeTo(4.4, 1e-7));
      expect(SurfaceAnalysis('x', dx: 0, dy: 0).at(0, 0).directional, isNull);
      expect(local.tangentHeight(2, 3), closeTo(11, 1e-7));
      expect(local.error, lessThan(1e-6));
      expect(() => SurfaceAnalysis('a*x'), throwsFormatException);
    },
  );

  test('closed edges use inward differences, invalid and unstable points stay distinct', () {
    final field = SurfaceAnalysis(
      'x^2-y^2',
      minimum: Point3D.origin,
      dx: 0,
      dy: -1,
    );
    final edge = field.at(0, 2);
    expect(edge.oneSided, isTrue);
    expect(
      SurfaceAnalysis(
        '131072+x^2+y^2-0.00000095367431640625*(abs(x)+abs(y)-abs(x+y))',
        step: 1 / 1024,
      ).at(0, 0).gradient,
      isNull,
    );
    expect(
      SurfaceAnalysis(
        '1099511627776*(x+y)+abs(x-y)',
        step: 1 / 1024,
        dy: -1,
      ).at(0, 0).gradient,
      isNull,
    );
    expect(
      SurfaceAnalysis(
        '131072+x^2+y^2-0.00000095367431640625*abs(x)',
        step: 1 / 1024,
      ).at(0, 0).gradient,
      isNull,
    );
    const scaledPlane = '0.000000000001*(x-1)';
    expect(
      SurfaceAnalysis(scaledPlane, implicit: true).at(1, 0, 0).normal!.x,
      closeTo(1e-12, 1e-18),
    );
    expect(SurfaceAnalysis(scaledPlane).search().points, isEmpty);
    for (final formula in [
      '0.000000000001*abs(1000000*x-1000000)',
      '0.000001*abs(x-1)',
    ]) {
      expect(SurfaceAnalysis(formula).at(1, 0).gradient, isNull);
    }
    expect(
      SurfaceAnalysis('8*x^2+y^2-1').at(0, 1).gradient!.y,
      closeTo(2, 1e-7),
    );
    expect(
      SurfaceAnalysis(
        'x',
        minimum: Point3D.origin,
        dx: -1,
      ).at(0, 2).directional,
      isNull,
    );
    expect(edge.directional, closeTo(4, 1e-6));
    expect(
      SurfaceAnalysis('x+y', includeBoundary: false).at(-2, 0).status,
      SurfaceStatus.undefined,
    );
    expect(edge.gradient!.y, closeTo(-4, 1e-6));
    expect(field.at(-1, 0).status, SurfaceStatus.undefined);
    expect(SurfaceAnalysis('sin(pi)+x').at(0, 0).gradient!.x, closeTo(1, 1e-8));
    const folded = 'abs(y-x)-2*abs(y-2*x)+abs(y-3*x)';
    expect(SurfaceAnalysis(folded, step: 0.125).at(0, 0).normal, isNull);
    expect(
      SurfaceAnalysis(
        'z+$folded',
        implicit: true,
        step: 0.125,
      ).at(0, 0, 0).normal,
      isNull,
    );
    final kink = SurfaceAnalysis(folded, step: 0.125, dy: 2);
    expect(kink.at(0, 0).directional, isNull);
    expect(kink.at(0, 0).normal, isNull);
    expect(SurfaceAnalysis('1/x').at(0, 0).status, SurfaceStatus.undefined);
    for (final formula in [
      'abs(x)',
      'sqrt(abs(x))',
      '10000000000000000+x',
      '(10000000000000000+x)-10000000000000000',
      'sqrt(abs(x*y))',
      '0.000000000001*abs(1000000*x)',
      'x^2+y^2-0.000001*(abs(x)+abs(y)-abs(x+y))+x^3',
      '10000000000000+10*x-(10000000000000+9.9*x)+x^2+y^2',
      '10000000000000000*(acos(x/10000000000000000)-pi/2)+x^2+y^2',
      'x^2+y^2-0.000001*abs(x)+2*x^3',
      'x^2+y^2-0.000001*abs(x)+2*abs(x)^3',
      '1000000000000000*(2^(x/1000000000000000)-1)+x^2+y^2',
      '1000000000000000*(pow(2,x/1000000000000000)-1)+x^2+y^2',
      '1000000000000000*(exp(x/1000000000000000)-1)+x^2+y^2',
      'sin(10000000000000000*pi)*x',
      'x/(0.1+0.2-0.3)',
      'sin(2*pi*(x/0.00025))',
      'x^2+y^2-0.000001*abs(x)',
      '((10000000000000000+x)-10000000000000000)+sin(pi)',
      'sin(pi)+((10000000000000000+x)-10000000000000000)',
    ]) {
      expect(SurfaceAnalysis(formula).at(0, 0).gradient, isNull);
    }
  });

  test('bounded search refines off-grid extrema and mixed saddles', () {
    for (final power in [4, 6]) {
      final smooth = SurfaceAnalysis('1+x^$power+x^2+y^2').at(0, 0);
      expect(smooth.kind, SurfaceCriticalKind.minimum);
    }
    expect(
      SurfaceAnalysis('(x-1.5)^2+y^2').at(1.5, 0).kind,
      SurfaceCriticalKind.minimum,
    );
    final rotated = SurfaceAnalysis(
      '137438953472*(x+y)^2+(x-y-0.5)^2',
      step: 1 / 1024,
    );
    expect(rotated.at(0, 0).kind, isNull);
    expect(rotated.search().points.single.point.x, closeTo(0.25, 1e-6));
    final stiff = SurfaceAnalysis('10000000000*x^2+y^2');
    expect(stiff.at(0, 0.5).kind, isNull);
    expect(stiff.search().points.single.point.y, closeTo(0, 1e-6));
    final result = SurfaceAnalysis('(x-0.31)^2+(y+0.42)^2').search();
    final minimum = result.points.single;
    expect(minimum.kind, SurfaceCriticalKind.minimum);
    expect(minimum.point.x, closeTo(0.31, 1e-6));
    expect(minimum.point.y, closeTo(-0.42, 1e-6));
    expect(minimum.gradient!.magnitude, lessThan(1e-6));
    expect(
      SurfaceAnalysis('-x^2-y^2').search().points.single.kind,
      SurfaceCriticalKind.maximum,
    );
    expect(
      SurfaceAnalysis('x*y').search().points.single.kind,
      SurfaceCriticalKind.saddle,
    );
  });

  test('flat, nonsmooth curvature and failed searches do not force labels', () {
    for (final formula in [
      'x^4+y^2',
      'x*abs(x)+y^2',
      'abs(x*y)-0.2*(x^2+y^2)',
    ]) {
      expect(
        SurfaceAnalysis(formula).at(0, 0).kind,
        SurfaceCriticalKind.uncertain,
      );
    }
    final scaled = SurfaceAnalysis(
      '1000000000000*(cos(x/1000000)-1)+0.1*x^2+y^2',
    );
    expect(scaled.at(0, 0).kind, anyOf(isNull, SurfaceCriticalKind.uncertain));
    final directionalFold = SurfaceAnalysis(
      'x^2+y^2+10*((y-2*x)*(y-4*x)-abs((y-2*x)*(y-4*x)))',
      dx: 1,
      dy: 3,
    );
    expect(directionalFold.at(0, 0).kind, SurfaceCriticalKind.uncertain);
    final canceled = SurfaceAnalysis(
      'x*(100000000000000+x-100000000000000)-0.5*x^2+y^2',
    );
    expect(
      canceled.at(0, 0).kind,
      anyOf(isNull, SurfaceCriticalKind.uncertain),
    );
    final rounded = SurfaceAnalysis('cos(x)-1+0.1*x^2+y^2', step: 1e-9);
    expect(rounded.at(0, 0).kind, anyOf(isNull, SurfaceCriticalKind.uncertain));
    final oscillating = SurfaceAnalysis(
      'x^2+y^2+sin(16*pi*x)*sin(16*pi*y)',
      step: 0.125,
    );
    expect(
      oscillating.at(0, 0).kind,
      anyOf(isNull, SurfaceCriticalKind.uncertain),
    );
    final monotone = SurfaceAnalysis(
      'x^3+0.000000476837158203125*x+y^2',
      step: 1 / 1024,
    );
    expect(monotone.at(0, 0).gradient!.x, closeTo(4.76837158203125e-7, 1e-13));
    expect(monotone.search().points, isEmpty);
    expect(SurfaceAnalysis('x+y').search().points, isEmpty);
    expect(SurfaceAnalysis('0.0000000001*x').search().points, isEmpty);
    expect(SurfaceAnalysis('sqrt(-1)').search().invalid, greaterThan(0));
  });

  test('implicit normals require a regular point satisfying the equation', () {
    final scaled = SurfaceAnalysis(
      '10000000000*(x+y-z)',
      implicit: true,
    ).at(0.1, 0.2, 0.3);
    expect(scaled.normal!.x, closeTo(1e10, 1));
    for (final expression in ['x+y=z', 'x+y-z', '(x+y-z)', 'x+y-z=0']) {
      final plane = SurfaceAnalysis(
        expression,
        implicit: true,
      ).at(0.1, 0.2, 0.3);
      expect(plane.residual, lessThan(1e-12));
      expect(plane.normal!.x, closeTo(1, 1e-7));
      expect(plane.normal!.y, closeTo(1, 1e-7));
      expect(plane.normal!.z, closeTo(-1, 1e-7));
    }
    final field = SurfaceAnalysis(
      'x^2+y^2+z^2=a',
      implicit: true,
      parameters: {'a': 1},
    );
    expect(field.at(0, 0, 1).normal!.z, closeTo(2, 1e-6));
    expect(field.at(0, 0, 0).status, SurfaceStatus.offSurface);
    expect(field.at(0, 0, 0).normal, isNull);
    expect(
      SurfaceAnalysis('x^2+y^2+z^2', implicit: true).at(0, 0, 0).normal,
      isNull,
    );
    for (final crease in ['z+abs(x)/5=0', '0.000000000001*(z+abs(x)/5)=0']) {
      expect(
        SurfaceAnalysis(crease, implicit: true).at(0, 0, 0).normal,
        isNull,
      );
    }
    expect(() => SurfaceAnalysis('x=', implicit: true), throwsFormatException);
  });
}
