import "dart:math" as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/vector_field.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('constant field keeps raw values and does not report small nonzeros as roots', () {
    final field = VectorField(['3', '4']);
    final grid = field.sample(radius: 2, count: 5);
    expect(grid.samples.length, 25);
    expect(grid.samples.first.value!.normalized(), const Vector3D(.6, .8, 0));
    expect(grid.samples.first.value!.magnitude, 5);
    for (final (expression, expected) in [
      ('1e16^(-1)', 1e-16),
      ('1e16^0', 1.0),
      ('1e-200^(-1)', 1e200),
      ('1e20*exp(-140/3)', 1e20 * math.exp(-140 / 3)),
      ('2*ln(1e20/3)', 2 * math.log(1e20 / 3)),
      ('2*log(2,1e20/3)', 2 * (math.log(1e20 / 3) / math.log(2))),
      ('2*nrt(3,1e30/3)', 2 * math.pow(1e30 / 3, 1 / 3).toDouble()),
      ('0^(1/3)', 0.0),
      ('max(1/3,x^2)', 1 / 3),
      ('max(x^2,1/3)', 1 / 3),
    ]) {
      final actual = VectorField([expression, '0']).at(Point3D.origin);
      expect(actual?.x, expected, reason: expression);
    }
    expect(field.derivatives(Point3D.origin), (
      divergence: 0.0,
      curl: Vector3D.zero,
    ));
    expect(
      VectorField(['0.00000000001', '0']).sample(radius: 1, count: 3).roots,
      isEmpty,
    );
  });
  test('radial fields have divergence equal to dimension and zero curl', () {
    for (final n in [2, 3]) {
      final field = VectorField(['x', 'y', 'z'].take(n).toList());
      final p = Point3D(1, -2, n == 3 ? 1 : 0);
      expect(field.at(p), p.toVector());
      final d = field.derivatives(p)!;
      expect(d.divergence, closeTo(n, 1e-8));
      expect(d.curl, Vector3D.zero);
      final grid = field.sample(radius: 2, count: 3);
      expect(grid.samples.length, n == 3 ? 27 : 9);
      expect(grid.roots.single.point, Point3D.origin);
    }
  });
  test(
    'positive planar rotation and spatial rotation use right-handed curl',
    () {
      final field = VectorField(['-y', 'x']);
      expect(field.at(const Point3D(1, 0, 0)), Vector3D.unitY);
      final d = field.derivatives(Point3D.origin)!;
      expect(d.divergence, 0);
      expect(d.curl.z, closeTo(2, 1e-9));
      final curl = VectorField(['z', '-z', 'y-x'])
          .derivatives(Point3D.origin)!
          .curl;
      expect((curl - const Vector3D(2, 2, 0)).magnitude, lessThan(1e-9));
    },
  );
  test('refines off-grid candidates and respects the closed search box', () {
    final stepped = VectorField(['x-floor(y+0.1)', 'y-0.5']);
    expect(stepped.at(const Point3D(0, .5, 0)), Vector3D.zero);
    final root = VectorField(['x-0.3', 'y+0.4', 'z-1'])
        .sample(radius: 1, count: 3)
        .roots
        .single;
    expect(root.point.distanceTo(const Point3D(.3, -.4, 1)), lessThan(1e-8));
    expect(root.value!.magnitude, lessThan(1e-8));
    expect(
      VectorField(['x-1.1', 'y']).sample(radius: 1, count: 3).roots,
      isEmpty,
    );
  });
  test(
    'singularities, corners and extreme magnitude spread remain visible',
    () {
      for (final component in [
        'exp(-100*x^2)',
        '10^(-100*x^2)',
        '1e-200*1e-200',
        '1e-200/1e200',
        '1e-400',
        'log(x,2)',
      ]) {
        final uncertain = VectorField([component, '0'])
            .sample(radius: 3, count: 3);
        expect(uncertain.invalid, greaterThan(0), reason: component);
        expect(uncertain.roots, isEmpty, reason: component);
      }
      expect(VectorField(['1e13+x', '0']).derivatives(Point3D.origin), isNull);
      for (final component in [
        '0*tan(pi*x/2)',
        '(x-1)/cos(pi*x/2)',
        '(x-1)/tan(pi*x)',
        '(x-1)/cot(pi*x/2)',
        '(x-1)*cos(pi*x/2)^(-1)',
        '(x-1)/-cos(pi*x/2)',
        '(x-1)/cos(pi*x/2)^2',
        '(x-1)/sin(pi*x)',
        '0*sec(pi*x/2)',
        '0*cot(pi*x)',
        '0*csc(pi*x)',
        '(1e16+x)-1e16',
        '(1e16+3)-(1e16+4)',
        '(1e15+0.3)-(1e15+0.2)',
        '1e9*((1e7+0.300000001)-(1e7+0.3))',
        '180000000*(sqrt(8100000000000001)-90000000)',
        '1e16*(1.0000000000000001-1)',
        '1e16*(sqrt(1.2100000000000002)-1.1)',
        '1e18*(1000000000/1000000001-999999999/1000000000)',
        '100000001*100000001-10000000200000000',
        '(1e16+1-1e16)^2',
        '(1e16+1-1e16)*(1e16+1-1e16)',
      ]) {
        final uncertain = VectorField([component, 'y'])
            .sample(radius: 1, count: 3);
        expect(uncertain.invalid, greaterThanOrEqualTo(6), reason: component);
        expect(
          uncertain.roots.where((s) => s.point.x != 0),
          isEmpty,
          reason: component,
        );
      }
      expect(
        VectorField(['(1e16+x)-1e16', 'y']).derivatives(Point3D.origin),
        isNull,
      );
      for (final component in [
        'x%0.000025',
        'sin(40000*pi*x)',
        '1e-12*floor(x)',
      ]) {
        expect(
          VectorField([component, '0']).derivatives(Point3D.origin),
          isNull,
        );
      }
      expect(
        VectorField(["1/(1+sin(pi))", "0"]).sample(radius: 1, count: 3).invalid,
        0,
      );
      final nested = VectorField(["1/cos(sin(pi*x))", "y"]);
      expect(nested.sample(radius: 1, count: 3).invalid, 0);
      expect(nested.derivatives(const Point3D(1, 0, 0)), isNotNull);
      final steep = VectorField(['x+1000000000*x^3', '0'])
          .derivatives(Point3D.origin);
      if (steep != null) expect(steep.divergence, closeTo(1, 1e-6));
      expect(
        VectorField(['nrt(3,x)', '0']).derivatives(Point3D.origin),
        isNull,
      );
      final factorial = VectorField(['fact((1/3)*3)', 'y'])
          .evaluate(Point3D.origin);
      expect(factorial.uncertain, isTrue);
      final evenRoot = VectorField(['nrt(2,x)', 'y'])
          .sample(radius: 1, count: 3);
      expect(evenRoot.invalid, 3);
      expect(evenRoot.uncertain, 0);
      final masked = VectorField(['1/(1/x)', 'y']).sample(radius: 1, count: 5);
      expect(masked.invalid, 5);
      expect(masked.roots, isEmpty);
      final field = VectorField(['1/x', 'y']);
      final grid = field.sample(radius: 1, count: 5);
      expect(grid.invalid, 5);
      expect(grid.roots, isEmpty);
      expect(field.derivatives(Point3D.origin), isNull);
      expect(VectorField(['abs(x)', 'y']).derivatives(Point3D.origin), isNull);
      expect(
        VectorField(['exp(10*x)', '0']).sample(radius: 1, count: 3).largeSpread,
        isTrue,
      );
    },
  );
  test(
    'rejects wrong dimensions, unknown variables and invalid grid controls',
    () {
      expect(() => VectorField(['z', 'y']), throwsFormatException);
      expect(() => VectorField(['x']), throwsArgumentError);
      final field = VectorField(['x', 'y']);
      expect(
        () => field.sample(radius: double.nan, count: 3),
        throwsArgumentError,
      );
      expect(() => field.sample(radius: 1, count: 1), throwsArgumentError);
    },
  );
}
