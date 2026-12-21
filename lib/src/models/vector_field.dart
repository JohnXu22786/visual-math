import 'dart:math' as math;

import 'math_3d_object.dart';
import 'math_expression_parser.dart';

typedef FieldSample = ({Point3D point, Vector3D? value});
typedef FieldGrid = ({
  List<FieldSample> samples,
  List<FieldSample> roots,
  int invalid,
  int uncertain,
  bool largeSpread,
});

/// Planar fields use z = 0 and report the z component of the curl.
class VectorField {
  final List<double Function(Map<String, num>)> _components;
  bool get spatial => _components.length == 3;
  final List<String> _expressions;
  VectorField._(this._components, this._expressions);

  /// Certify continuity across the entire rectangle, not just sampled stages.
  /// An unsupported expression yields false rather than a spurious connection.
  bool continuousInPlane(double xmin, double xmax, double ymin, double ymax) =>
      !spatial &&
      _expressions.every(
        (source) => MathExpressionParser.isContinuousOn(
          source,
          variables: const ['x', 'y'],
          substitutions: const {},
          includeFiniteExtrema: true,
          intervals: {'x': (xmin, xmax), 'y': (ymin, ymax)},
        ),
      );

  factory VectorField(List<String> expressions) {
    if (expressions.length != 2 && expressions.length != 3)
      throw ArgumentError.value(expressions);
    final variables = ['x', 'y', 'z'].take(expressions.length);
    return VectorField._([
      for (final source in expressions)
        MathExpressionParser.parse(
          source,
          variables: variables,
          checked: true,
          allowApproximateZeros: true,
          rejectRoundedZeros: true,
        ),
    ], List.unmodifiable(expressions));
  }

  Vector3D? at(Point3D p) => evaluate(p).value;

  ({Vector3D? value, bool uncertain}) evaluate(Point3D p) {
    final args = {'x': p.x, 'y': p.y, 'z': p.z};
    try {
      final value = Vector3D(
        _components[0](args),
        _components[1](args),
        spatial ? _components[2](args) : 0,
      );
      if (!value.magnitude.isFinite) return (value: null, uncertain: true);
      return (value: value, uncertain: false);
    } on UncertainEvaluation {
      return (value: null, uncertain: true);
    } on FormatException {
      return (value: null, uncertain: false);
    } on ArgumentError {
      return (value: null, uncertain: false);
    }
  }

  // Compare second-order one-sided differences to reject corners and jumps.
  Vector3D? _partial(
    Point3D p,
    Vector3D axis,
    Vector3D center,
    double coordinate,
  ) {
    final h = 1e-4 * math.max(1, coordinate.abs());
    // A large offset can swallow every change at the finest step.
    // Do not infer a flat field when rounding alone exceeds our tolerance.
    const epsilon = 2.220446049250313e-16;
    if (center.magnitude * epsilon / (h / (2 * math.sqrt2)) > 1e-6) return null;
    Vector3D? slope(double step) {
      final far = at(p + axis * step);
      final near = at(p + axis * (step / 2));
      if (far == null || near == null) return null;
      return ((near - center) * 4 - (far - center)) * (1 / step);
    }

    final left = slope(-h), right = slope(h);
    // Avoid sampling periodic components at the same phase at both scales.
    final fineLeft = slope(-h / math.sqrt2), fineRight = slope(h / math.sqrt2);
    if (left == null || right == null || fineLeft == null || fineRight == null)
      return null;
    // Compare relative to each component, allowing for rounding in the
    // weighted differences. A fixed floor would hide small jumps.
    bool agrees(double a, double b, double value) =>
        a.isFinite &&
        b.isFinite &&
        (a - b).abs() <=
            1e-6 * math.max(a.abs(), b.abs()) + 20 * epsilon * value.abs() / h;
    bool consistent(Vector3D a, Vector3D b) =>
        agrees(a.x, b.x, center.x) &&
        agrees(a.y, b.y, center.y) &&
        agrees(a.z, b.z, center.z);
    if (!consistent(left, right) ||
        !consistent(left, fineLeft) ||
        !consistent(right, fineRight) ||
        !consistent(fineLeft, fineRight))
      return null;
    return fineLeft * .5 + fineRight * .5;
  }

  ({Vector3D x, Vector3D y, Vector3D z})? _jacobian(
    Point3D p,
    Vector3D center,
  ) {
    final x = _partial(p, Vector3D.unitX, center, p.x);
    final y = _partial(p, Vector3D.unitY, center, p.y);
    final z = spatial
        ? _partial(p, Vector3D.unitZ, center, p.z)
        : Vector3D.unitZ;
    if (x == null || y == null || z == null) return null;
    return (x: x, y: y, z: z);
  }

  ({double divergence, Vector3D curl})? derivatives(Point3D point) {
    final center = at(point);
    if (center == null) return null;
    final d = _jacobian(point, center);
    if (d == null) return null;
    final div = d.x.x + d.y.y + (spatial ? d.z.z : 0);
    final curl = Vector3D(d.y.z - d.z.y, d.z.x - d.x.z, d.x.y - d.y.x);
    if (!div.isFinite || !curl.magnitude.isFinite) return null;
    return (divergence: div, curl: curl);
  }

  // Solve J delta = -V. Only accept a small step with reduced residual,
  // or a point that directly evaluates to zero. Singular systems may fail.
  FieldSample? _refine(FieldSample seed, double radius) {
    var p = seed.point;
    var v = seed.value!;
    for (var i = 0; i < 16; i++) {
      if (v == Vector3D.zero) return (point: p, value: v);
      final j = _jacobian(p, v);
      if (j == null) return null;
      final yz = j.y.cross(j.z);
      final det = j.x.dot(yz);
      if (det == 0 || !det.isFinite) return null;
      final delta = Vector3D(
        -v.dot(yz) / det,
        -v.dot(j.z.cross(j.x)) / det,
        -v.dot(j.x.cross(j.y)) / det,
      );
      if (!delta.magnitude.isFinite) return null;
      final next = p + delta;
      if ([
        next.x,
        next.y,
        next.z,
      ].any((x) => x.abs() > radius + 1e-12 * radius))
        return null;
      p = Point3D(
        next.x.clamp(-radius, radius),
        next.y.clamp(-radius, radius),
        next.z.clamp(-radius, radius),
      );
      final newValue = at(p);
      if (newValue == null || newValue.magnitude >= v.magnitude) return null;
      v = newValue;
      if (v == Vector3D.zero ||
          (delta.magnitude <= 1e-8 && v.magnitude <= 1e-8)) {
        return (point: p, value: v);
      }
    }
    return null;
  }

  FieldGrid sample({required double radius, required int count}) {
    if (!radius.isFinite || radius <= 0 || count < 3 || count > 15)
      throw ArgumentError('Invalid grid');
    double coordinate(int i) => radius * ((2 * i - (count - 1)) / (count - 1));
    final samples = <FieldSample>[];
    var invalid = 0, uncertain = 0;
    var min = double.infinity, max = 0.0;
    for (var i = 0; i < count; i++) {
      for (var j = 0; j < count; j++) {
        for (var k = 0; k < (spatial ? count : 1); k++) {
          final point = Point3D(
            coordinate(i),
            coordinate(j),
            spatial ? coordinate(k) : 0,
          );
          final sample = evaluate(point);
          final value = sample.value;
          if (sample.uncertain) uncertain++;
          samples.add((point: point, value: value));
          if (value == null) {
            invalid++;
          } else if (value.magnitude > 0) {
            min = math.min(min, value.magnitude);
            max = math.max(max, value.magnitude);
          }
        }
      }
    }
    // Keep local iterations bounded even for a dense spatial grid.
    final seeds = samples.where((s) => s.value != null).toList()
      ..sort((a, b) => a.value!.magnitude.compareTo(b.value!.magnitude));
    final roots = <FieldSample>[];
    for (final seed in seeds.take(24)) {
      final root = _refine(seed, radius);
      if (root == null) continue;
      // A small residual near a sampled hole cannot distinguish a limit
      // from a zero inside the domain at this search tolerance.
      if (invalid > 0 &&
          samples.any(
            (s) => s.value == null && s.point.distanceTo(root.point) <= 1e-8,
          ))
        continue;
      if (!roots.any((s) => s.point.distanceTo(root.point) < 1e-7)) {
        roots.add(root);
      }
    }
    return (
      samples: samples,
      roots: roots,
      invalid: invalid,
      uncertain: uncertain,
      largeSpread: max / min > 100,
    );
  }
}
