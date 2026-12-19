import 'dart:math' as math;

import 'math_3d_object.dart';
import 'math_expression_parser.dart';

enum CubatureStatus { converged, didNotConverge, invalidDomain, uncertain }

/// Refinement evidence, not a rigorous error bound. Finite sampling cannot
/// exclude missed discontinuities, oscillations or small disconnected regions.
class CubatureResult {
  final double? value;
  final double estimatedAbsoluteError;
  final int sampleCount;
  final CubatureStatus status;

  const CubatureResult._(
    this.value,
    this.estimatedAbsoluteError,
    this.sampleCount,
    this.status,
  );
}

typedef _Bounds = (double, double);

/// Integrate a numeric expression over closed x/y bounds and optionally z.
/// [region] intersects this box with one inequality, e.g. x^2+y^2<=1.
/// Masked estimates always remain uncertain: samples cannot establish that
/// the boundary is resolved or that the box encloses the entire region.
CubatureResult calculateMultipleIntegral(
  String integrand, {
  required _Bounds x,
  required _Bounds y,
  _Bounds? z,
  String region = '',
  double absoluteTolerance = 1e-5,
}) {
  final grid = _Grid({'x': x, 'y': y, if (z != null) 'z': z});
  return grid.refine(absoluteTolerance, () {
    final evaluate = grid.compile(integrand);
    final masked = region.trim().isNotEmpty;
    bool Function()? mask;
    if (masked) {
      grid.uncertain = true;
      final match = RegExp(r'^(.+?)(<=|>=|[<>≤≥])(.+)$')
          .firstMatch(region.trim());
      if (match == null) throw const FormatException();
      final left = grid.compile(match[1]!);
      final right = grid.compile(match[3]!);
      final operator = match[2]!;
      final less = operator.startsWith('<') || operator == '≤';
      final strict = operator == '<' || operator == '>';
      mask = () {
        final a = left(), b = right();
        if (a == b) return !strict;
        return (a < b) == less;
      };
    }
    return (int n) {
      // Tensor Simpson quadrature for smooth boxes. For discontinuous
      // masks stagger interior samples in y and z to reduce diagonal ties.
      final count = masked ? n : n + 1;
      double weight(int i) => masked
          ? 1
          : i == 0 || i == n
          ? 1
          : i.isOdd
          ? 4
          : 2;
      var sum = 0.0;
      var hits = 0;
      for (var i = 0; i < count; i++) {
        grid.set('x', i, n, masked ? .5 : 0);
        for (var j = 0; j < count; j++) {
          grid.set('y', j, n, masked ? (i.isEven ? .25 : .75) : 0);
          for (var k = 0; k < (z == null ? 1 : count); k++) {
            if (z != null) {
              grid.set('z', k, n, masked ? (j.isEven ? .375 : .625) : 0);
            }
            grid.samples++;
            if (mask != null && !mask()) continue;
            hits++;
            sum +=
                evaluate() *
                weight(i) *
                weight(j) *
                (z == null ? 1 : weight(k));
          }
        }
      }
      if (hits == 0) return null;
      // Balance extreme widths against the running product. Dividing
      // a tiny width by the grid size first could itself round it to zero.
      if (sum == 0) return sum;
      final scales = [
        for (final (a, b) in grid.bounds.values) ...[
          b - a,
          1 / (masked ? n : 3 * n),
        ],
      ]..sort();
      while (scales.isNotEmpty) {
        sum *= sum.abs() < 1 ? scales.removeLast() : scales.removeAt(0);
        if (sum == 0) return null;
      }
      return sum;
    };
  });
}

/// Area of a rectangular parametric patch counted with multiplicity.
/// Each grid cell is split into two triangles in physical space.
CubatureResult estimateSurfaceArea(
  String x,
  String y,
  String z, {
  required _Bounds u,
  required _Bounds v,
  double absoluteTolerance = 1e-3,
}) {
  final grid = _Grid({'u': u, 'v': v}, surface: true);
  return grid.refine(absoluteTolerance, () {
    final fx = grid.compile(x), fy = grid.compile(y), fz = grid.compile(z);
    var previousDensity = 0.0;
    return (int n) {
      var smallest = double.infinity;
      var area = 0.0;
      var previous = <Point3D>[];
      final above = List<Vector3D?>.filled(n + 1, null);
      for (var i = 0; i <= n; i++) {
        grid.set('u', i, n, 0);
        final row = <Point3D>[];
        Vector3D? left;
        for (var j = 0; j <= n; j++) {
          grid.set('v', j, n, 0);
          grid.samples++;
          final p = Point3D(fx(), fy(), fz());
          row.add(p);
          if (i == 0 || j == 0) continue;
          final diagonal = previous[j - 1] - p;
          // Use consistent winding to catch folds even when both
          // triangles have positive unsigned area.
          final first = diagonal.cross(previous[j] - p);
          final second = (row[j - 1] - p).cross(diagonal);
          final a = first.normalized(), b = second.normalized();
          if (a.dot(b) <= 0 ||
              (above[j]?.dot(a) ?? 1) <= 0 ||
              (left?.dot(b) ?? 1) <= 0) {
            grid.uncertain = true;
          }
          above[j] = b;
          left = a;
          final areaA = first.magnitude, areaB = second.magnitude;
          smallest = math.min(smallest, math.min(areaA, areaB));
          area += (areaA + areaB) / 2;
        }
        previous = row;
      }
      // Compare area per parameter cell across refinements. At a cusp
      // this density can collapse even without a normal reversal.
      final density = smallest * n * n;
      if (density < previousDensity * 0.75) grid.uncertain = true;
      previousDensity = density;
      return area;
    };
  });
}

class _Grid {
  final Map<String, _Bounds> bounds;
  final point = <String, double>{};
  final rangeChecks = <bool Function()>[];
  int samples = 0;
  bool uncertain = false;

  final bool surface;
  _Grid(this.bounds, {this.surface = false});

  double Function() compile(String source) {
    final evaluate = MathExpressionParser.parse(source, variables: bounds.keys);
    final range = MathExpressionParser.continuousRange(
      source,
      variables: bounds.keys,
      substitutions: const {},
      intervals: bounds,
      forQuadrature: true,
    );
    var low = double.infinity;
    var high = double.negativeInfinity;
    if (range == null) {
      uncertain = true;
    } else {
      rangeChecks.add(() {
        // Flat samples can hide underflow. A much wider interval than
        // observed spread also suggests a missed peak or aliasing.
        if (low == 0 && high == 0) {
          return MathExpressionParser.isIdenticallyZeroAfterSubstitution(
            source,
            variables: bounds.keys,
            substitutions: const {},
            intervals: bounds,
          );
        }
        // Missing a coordinate extremum can hide a fold entirely
        // between two rows, even if every sampled normal agrees.
        if (surface) {
          final slack = (high - low) * 1e-12;
          return low - range.$1 <= slack && range.$2 - high <= slack;
        }
        return range.$2 - range.$1 <= 8 * (high - low);
      });
    }
    return () {
      final value = evaluate(point);
      if (!value.isFinite) throw const FormatException();
      low = math.min(low, value);
      high = math.max(high, value);
      return value;
    };
  }

  void set(String axis, int index, int n, double offset) {
    final (a, b) = bounds[axis]!;
    point[axis] = index == n ? b : a + (b - a) * ((index + offset) / n);
  }

  CubatureResult refine(
    double tolerance,
    double? Function(int) Function() prepare,
  ) {
    CubatureResult failure(CubatureStatus status) =>
        CubatureResult._(null, double.infinity, samples, status);
    if (!tolerance.isFinite || tolerance <= 0) {
      return failure(CubatureStatus.invalidDomain);
    }
    final sizes = bounds.length == 3 ? [12, 22, 40] : [24, 50, 96];
    for (final (a, b) in bounds.values) {
      if (!(b - a).isFinite || a >= b) {
        return failure(CubatureStatus.invalidDomain);
      }
      final step = (b - a) / sizes.last;
      if (a + step == a || b - step == b) {
        return failure(CubatureStatus.uncertain);
      }
    }
    try {
      final estimate = prepare();
      double? previous;
      var delta = double.infinity;
      var error = double.infinity;
      for (final n in sizes) {
        final current = estimate(n);
        if (current != null && !current.isFinite) {
          return failure(CubatureStatus.uncertain);
        }
        final change = current == null || previous == null
            ? double.infinity
            : (current - previous).abs();
        error = math.max(delta, change);
        delta = change;
        previous = current;
      }
      final status =
          uncertain || !error.isFinite || !rangeChecks.every((check) => check())
          ? CubatureStatus.uncertain
          : error <= tolerance
          ? CubatureStatus.converged
          : CubatureStatus.didNotConverge;
      return CubatureResult._(previous, error, samples, status);
    } on ArgumentError {
      return failure(CubatureStatus.invalidDomain);
    } on FormatException {
      return failure(CubatureStatus.invalidDomain);
    }
  }
}
