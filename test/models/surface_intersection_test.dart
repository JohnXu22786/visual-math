import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  const sphere = 'x^2+y^2+z^2=1';
  test('sphere contour on an oblique plane closes with bounded residuals', () {
    final cut = SurfaceIntersection.sample(sphere, 'z=x');
    final ring = cut.branches.single;
    expect(ring.first, ring.last);
    expect(ring.length, greaterThan(12));
    expect(cut.maxResidual!, lessThanOrEqualTo(1e-6));
    for (final p in ring) {
      expect(p.x, closeTo(p.z, 1e-6));
      expect(p.toVector().magnitude, closeTo(1, 1e-6));
    }
  });
  test('cylinder section separates two generators up to box endpoints', () {
    for (final (a, b) in [
      ('x+y=4', '2*x+y=6'),
      ('2*x+y=6', 'x+y=4'),
      ('x=2', 'x+y=4'),
      ('x+y=4', 'x=2'),
    ]) {
      final edge = SurfaceIntersection.sample(a, b).branches.single;
      expect({edge.first.z, edge.last.z}, {-2, 2});
      expect(edge.every((p) => p.x == 2 && p.y == 2), isTrue);
    }
    final straight = SurfaceIntersection.sample(
      'x=2',
      'y=2',
      minimum: const Point3D(-2, -2, 0),
      maximum: const Point3D(2, 2, 3),
      resolution: 5,
    ).branches.single;
    expect({straight.first.z, straight.last.z}, {0, 3});
    final extra = SurfaceIntersection.sample(
      'x+y-4',
      'x^2-2*x+y-2',
    ).branches.single;
    expect({extra.first.z, extra.last.z}, {-2, 2});
    final steep = SurfaceIntersection.sample(
      'sqrt(16777216*x+1)-1',
      'z',
      minimum: const Point3D(0, -2, -2),
      maximum: const Point3D(4, 2, 2),
    );
    expect(steep.invalid, isFalse);
    expect(steep.branches.single.every((p) => p.x == 0), isTrue);
    final narrow = SurfaceIntersection.sample(
      'sqrt(x)=0.001',
      'z=0',
      minimum: const Point3D(0.0000005, -2, -2),
      maximum: const Point3D(0.0000085, 2, 2),
    );
    expect(narrow.invalid, isFalse);
    final line = narrow.branches.single;
    expect({line.first.y, line.last.y}, {-2, 2});
    final offGrid = SurfaceIntersection.sample(
      '(z-0.1)+(2-x)',
      'z=0.1',
    ).branches.single;
    expect({offGrid.first.y, offGrid.last.y}, {-2, 2});
    for (final p in offGrid) {
      expect(p.x, 2);
      expect(p.z, closeTo(0.1, 1e-6));
    }
    final parabola = SurfaceIntersection.sample('y=x^2', 'z=0').branches.single;
    for (final p in [parabola.first, parabola.last]) {
      expect(p.y, 2);
      expect(p.x * p.x, closeTo(2, 1e-6));
    }
    final cut = SurfaceIntersection.sample('x^2+y^2=1', 'y=0');
    expect(cut.branches.length, 2);
    expect(cut.branches.map((b) => b.first.x).toSet(), {-1, 1});
    for (final b in cut.branches) {
      expect({b.first.z, b.last.z}, {-2, 2});
      expect(b.every((p) => p.x == b.first.x && p.y == 0), isTrue);
    }
  });
  test('two curved surfaces refine vertices against both equations', () {
    final cut = SurfaceIntersection.sample(sphere, 'x^2+y^2=0.4');
    expect(cut.branches.length, 2);
    for (final ring in cut.branches) {
      expect(ring.first, ring.last);
      for (final p in ring) {
        expect(p.x * p.x + p.y * p.y, closeTo(0.4, 1e-6));
        expect(p.z * p.z, closeTo(0.6, 1e-6));
      }
    }
  });
  test(
    'tangencies and coincidence are flagged separately from empty sampling',
    () {
      for (final g in ['z=1', sphere]) {
        final cut = SurfaceIntersection.sample(sphere, g);
        expect(cut.degenerate, isTrue);
        expect(cut.branches, isEmpty);
      }
      final tangent = SurfaceIntersection.sample('z=1000000*x^3', 'z=0');
      expect(tangent.degenerate, isTrue);
      expect(tangent.branches, isEmpty);
      final crossing = SurfaceIntersection.sample(
        '(x-0.125)*(y-0.125)=0',
        'z=0',
      );
      expect(crossing.degenerate, isTrue);
      expect(crossing.branches.length, 4);
      for (final path in crossing.branches) {
        expect(
          path.every((p) => (p.x - 0.125).abs() < 1e-9) ||
              path.every((p) => (p.y - 0.125).abs() < 1e-9),
          isTrue,
        );
      }
      final oblique = SurfaceIntersection.sample(
        '(x-0.125)*(y-0.125-0.5*(x-0.125))',
        'z',
      );
      expect(oblique.degenerate, isTrue);
      for (final path in oblique.branches) {
        expect(
          path.every((p) => (p.x - 0.125).abs() < 1e-9) ||
              path.every(
                (p) => (p.y - 0.125 - 0.5 * (p.x - 0.125)).abs() < 1e-9,
              ),
          isTrue,
        );
      }
      final crease = SurfaceIntersection.sample('z+abs(x)+0.5*x', 'z');
      expect(crease.degenerate, isTrue);
      expect(crease.branches, isEmpty);
      expect(SurfaceIntersection.sample('z=0.1', 'z=0.1').degenerate, isTrue);
      final fractional = SurfaceIntersection.sample('z+x*sqrt(abs(x))', 'z');
      expect(fractional.degenerate, isTrue);
      expect(fractional.branches, isEmpty);
      final tilted = SurfaceIntersection.sample('x+z+100000000*x^3', 'x+z');
      expect(tilted.degenerate, isTrue);
      expect(tilted.branches, isEmpty);
      expect(SurfaceIntersection.sample('(x-0.125)^2', 'z').degenerate, isTrue);
      expect(SurfaceIntersection.sample('z', '(x-0.125)^2').degenerate, isTrue);
      final repeated = SurfaceIntersection.sample(
        'z',
        '(x-1)^2',
        minimum: const Point3D(0, -750, -1250),
        maximum: const Point3D(1125, 750, 1250),
      );
      expect(repeated.degenerate, isTrue);
      expect(repeated.branches, isEmpty);
      for (final (a, b) in [('(x-0.125)^2*y', 'z'), ('z', '(x-0.125)^2*y')]) {
        final mixed = SurfaceIntersection.sample(a, b);
        expect(mixed.degenerate, isTrue);
        expect(mixed.branches, isNotEmpty);
      }
      final diagonal = SurfaceIntersection.sample('x+abs(x+z)-abs(x-z)', 'x+z');
      expect(diagonal.degenerate, isTrue);
      expect(diagonal.branches, isEmpty);
      final scaled = SurfaceIntersection.sample('z+0.002*x*sqrt(abs(x))', 'z');
      expect(scaled.degenerate, isTrue);
      expect(scaled.branches, isEmpty);
      final miss = SurfaceIntersection.sample(sphere, 'z=1.5');
      expect(miss.degenerate, isFalse);
      expect(miss.maxResidual, isNull);
    },
  );
  test('invalid domain does not connect across a pole', () {
    final cut = SurfaceIntersection.sample('y/(x-0.13)', 'z=0');
    expect(cut.invalid, isTrue);
    expect(cut.branches.length, 2);
    for (final b in cut.branches) {
      expect(b.map((p) => (p.x - 0.13).sign).toSet().length, 1);
    }
  });
}
