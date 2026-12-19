import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('sphere and ellipsoid satisfy the requested vertex residual', () {
    for (final a in [1, 4]) {
      final result = ImplicitSurface.sample(
        'x^2+$a*y^2+z^2=1',
        tolerance: 1e-7,
      );
      expect(result.mesh.indices, isNotEmpty);
      expect(result.failedCells, 0);
      expect(result.maxResidual, lessThanOrEqualTo(1e-7));
      for (final p in result.mesh.vertices) {
        expect(p.x * p.x + a * p.y * p.y + p.z * p.z, closeTo(1, 1e-7));
      }
      expect(result.mesh.vertices.any((p) => p.z < -0.9), isTrue);
      expect(result.mesh.vertices.any((p) => p.z > 0.9), isTrue);
    }
  });

  test('saddle and grid-aligned sheets include closed box boundaries', () {
    final mesh = ImplicitSurface.sample('z=xy', resolution: 8).mesh;
    expect(mesh.vertices, contains(const Point3D(2, 1, 2)));
    for (final p in mesh.vertices) {
      expect(p.z, closeTo(p.x * p.y, 1e-5));
    }
    final translated = ImplicitSurface.sample(
      'x-9999=0.1',
      minimum: const Point3D(9999, 0, 0),
      maximum: const Point3D(10000, 1, 1),
    );
    expect(translated.mesh.indices, isNotEmpty);
    expect(translated.failedCells, 0);
    final trig = ImplicitSurface.sample('cos(pi*x)=0');
    expect(trig.mesh.vertices.map((p) => p.x).toSet(), {-1.5, -0.5, 0.5, 1.5});
    final rounded = ImplicitSurface.sample(
      'x*x=0.01',
      minimum: Point3D.origin,
      maximum: const Point3D(1, 1, 1),
      resolution: 10,
    );
    expect(rounded.mesh.indices, isNotEmpty);
    expect(rounded.failedCells, 0);
    final decimal = ImplicitSurface.sample('x=0.4', resolution: 10);
    expect(decimal.mesh.indices, isNotEmpty);
    expect(decimal.failedCells, 0);
    for (final x in [-2, 0, 2]) {
      final sheet = ImplicitSurface.sample('x=$x', resolution: 8).mesh;
      expect(sheet.indices.length, 8 * 8 * 6);
      expect(sheet.vertices.every((p) => p.x == x), isTrue);
    }
  });

  test('separated thin sheets do not share triangles', () {
    final crossing = ImplicitSurface.sample('(x-0.125)*(y-0.125)');
    expect(crossing.riskCenters, contains(const Point3D(0.125, 0.125, 0.125)));
    final thin = ImplicitSurface.sample('z^2-0.01', resolution: 8);
    expect(thin.riskCenters, isNotEmpty);
    final mesh = thin.mesh;
    expect(mesh.vertices.any((p) => p.z < 0), isTrue);
    expect(mesh.vertices.any((p) => p.z > 0), isTrue);
    for (var i = 0; i < mesh.indices.length; i += 3) {
      final zs = mesh.indices.sublist(i, i + 3).map((j) => mesh.vertices[j].z);
      expect(zs.every((z) => z.sign == zs.first.sign), isTrue);
    }
  });

  test(
    'repeated roots are sampled and empty or flat fields stay uncertain',
    () {
      final result = ImplicitSurface.sample('(z-0.13)^2');
      expect(result.riskCenters, contains(const Point3D(0.125, 0.125, 0.125)));
      expect(result.mesh.indices, isNotEmpty);
      expect(
        result.mesh.vertices.every((p) => (p.z - 0.13).abs() < 1e-4),
        isTrue,
      );
      final mixed = ImplicitSurface.sample(
        '(z-0.13)^2*(z-0.13)',
        tolerance: 1e-9,
      );
      expect(mixed.mesh.vertices.map((p) => p.z).toSet(), hasLength(1));
      for (final expression in ['0', '1e-10', 'x^2+1']) {
        expect(ImplicitSurface.sample(expression).mesh.indices, isEmpty);
      }
    },
  );

  test('rejects malformed inputs and unbounded workloads', () {
    for (final input in ['sin(x=y)', 'x=', 'x=y=z', 'foo', 'sin(', '']) {
      expect(() => ImplicitSurface.sample(input), throwsFormatException);
    }
    expect(
      () => ImplicitSurface.sample('x', resolution: 1000),
      throwsFormatException,
    );
    expect(
      () => ImplicitSurface.sample('x', tolerance: double.nan),
      throwsFormatException,
    );
    expect(
      () => ImplicitSurface.sample('x', minimum: const Point3D(2, 0, 0)),
      throwsFormatException,
    );
  });

  test('non-finite regions and unresolved poles do not become triangles', () {
    for (final expression in ['1/(1/x)', 'exp(-1000*x)']) {
      final result = ImplicitSurface.sample(expression);
      expect(result.mesh.indices, isEmpty, reason: expression);
      expect(result.invalidCells, greaterThan(0), reason: expression);
    }
    final cancellation = ImplicitSurface.sample(
      '1e16+(x^2+1)=1e16',
      resolution: 4,
    );
    expect(cancellation.mesh.indices, isEmpty);
    expect(cancellation.invalidCells, greaterThan(0));
    final partial = ImplicitSurface.sample('sqrt(x)-z');
    expect(partial.invalidCells, greaterThan(0));
    expect(partial.mesh.vertices, isNotEmpty);
    expect(partial.mesh.vertices.every((p) => p.x >= 0), isTrue);
    final hit = ImplicitSurface.sample('1/(x-0.0625)');
    expect(hit.invalidCells, greaterThan(0));
    expect(hit.failedCells, 0);
    final smallJump = ImplicitSurface.sample('x+0.000002*floor(x)+0.000001');
    expect(smallJump.mesh.indices, isEmpty);
    expect(smallJump.failedCells, greaterThan(0));
    final jump = ImplicitSurface.sample('floor(x)-0.000001');
    expect(jump.mesh.indices, isEmpty);
    expect(jump.failedCells, greaterThan(0));
    final removable = ImplicitSurface.sample('(x-0.13)^2/(x-0.13)');
    expect(removable.mesh.indices, isEmpty);
    expect(removable.incompleteCenters, isNotEmpty);
    final decimalPole = ImplicitSurface.sample('1/(x-0.13)');
    expect(decimalPole.invalidCells, greaterThan(0));
    expect(decimalPole.mesh.indices, isEmpty);
    final pole = ImplicitSurface.sample('1/(x^2-2)');
    expect(pole.failedCells, greaterThan(0));
    expect(pole.mesh.indices, isEmpty);
  });
}
