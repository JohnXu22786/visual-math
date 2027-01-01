import 'dart:math' as math;

double _midpoint(double a, double b) {
  final sum = a + b;
  return sum.isFinite ? sum / 2 : a / 2 + b / 2;
}

class Distribution {
  Distribution(Iterable<double> source)
    : values = source.where((v) => v.isFinite).toList()..sort() {
    for (final value in values) {
      counts[value] = (counts[value] ?? 0) + 1;
    }
  }
  final List<double> values;
  final counts = <double, int>{};
  double get mean {
    // Cancel opposite signs before resorting to scaling. Normalizing too
    // early would discard tiny residuals in a mixed-magnitude sample.
    double compensatedSum(double scale) {
      var lo = 0, hi = values.length - 1;
      var sum = 0.0, correction = 0.0;
      while (lo <= hi) {
        final term = (sum > 0 ? values[lo++] : values[hi--]) / scale;
        final next = sum + term;
        if (!next.isFinite) return next;
        correction += sum.abs() >= term.abs()
            ? (sum - next) + term
            : (term - next) + sum;
        sum = next;
      }
      return sum + correction;
    }

    final sum = compensatedSum(1);
    if (sum.isFinite) return sum / values.length;
    final scale = math.max(values.first.abs(), values.last.abs());
    return (compensatedSum(scale) / values.length).clamp(-1, 1) * scale;
  }

  double get median {
    final i = values.length ~/ 2;
    final a = values[(values.length - 1) ~/ 2], b = values[i];
    return _midpoint(a, b);
  }
}

enum Fit {
  line('最佳拟合直线', 2),
  quadratic('二次回归', 3),
  spaceLine('空间最佳拟合直线', 2),
  plane('平面拟合', 3),
  surface('二次曲面拟合', 6);

  const Fit(this.label, this.minimum);
  final String label;
  final int minimum;
  bool get spatial => this == spaceLine || this == plane || this == surface;
}

class DataFit {
  DataFit(this.expression, {this.direction});
  final String expression;
  final List<double>? direction;
}

double _dot(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

// Keep each coefficient as a single round-trippable parser token.
String _literal(double v) => v.toString().replaceFirst(RegExp(r'\.0$'), '');

DataFit? fitData(Fit kind, List<List<double>> points) {
  if (points.length < kind.minimum ||
      points.any(
        (p) => p.length != (kind.spatial ? 3 : 2) || p.any((v) => !v.isFinite),
      ))
    return null;
  if (kind == Fit.spaceLine) return _principalLine(points);
  final dimensions = points.first.length;
  final scales = <double>[], centers = <double>[];
  for (var j = 0; j < dimensions; j++) {
    final values = Distribution(points.map((p) => p[j]));
    final center = values.midpoint;
    final scale = math.max(
      (values.values.first - center).abs(),
      (values.values.last - center).abs(),
    );
    if (scale == 0 && j < dimensions - 1) return null;
    centers.add(center);
    scales.add(scale == 0 ? 1 : scale);
  }
  List<double> basis(List<double> point) {
    final x = (point[0] - centers[0]) / scales[0];
    final y = kind.spatial ? (point[1] - centers[1]) / scales[1] : 0.0;
    return [
      1,
      x,
      if (kind.spatial) y,
      if (kind == Fit.quadratic || kind == Fit.surface) x * x,
      if (kind == Fit.surface) ...[x * y, y * y],
    ];
  }

  final rows = points.map(basis).toList();
  final target = [
    for (final point in points) (point.last - centers.last) / scales.last,
  ];
  // Modified Gram-Schmidt with reorthogonalization avoids squaring the
  // condition number as the normal equations would.
  final n = kind.minimum;
  final q = <List<double>>[];
  final r = List.generate(n, (_) => List.filled(n, 0.0));
  final coefficients = <double>[];
  for (var j = 0; j < n; j++) {
    final v = [for (final row in rows) row[j]];
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i < j; i++) {
        final projection = _dot(q[i], v);
        r[i][j] += projection;
        for (var k = 0; k < v.length; k++) {
          v[k] -= projection * q[i][k];
        }
      }
    }
    final norm = math.sqrt(_dot(v, v));
    if (!norm.isFinite || norm < 1e-11 * math.sqrt(rows.length)) return null;
    r[j][j] = norm;
    q.add([for (final value in v) value / norm]);
    coefficients.add(_dot(q.last, target));
  }
  for (var i = n - 1; i >= 0; i--) {
    for (var j = i + 1; j < n; j++) {
      coefficients[i] -= r[i][j] * coefficients[j];
    }
    coefficients[i] /= r[i][i];
  }
  String variable(int i, String name) {
    if (centers[i] != 0) name = '($name-(${_literal(centers[i])}))';
    return scales[i] == 1 ? name : '($name/${_literal(scales[i])})';
  }

  final x = variable(0, 'x'), y = variable(1, 'y');
  final terms = [
    '',
    '*$x',
    if (kind.spatial) '*$y',
    '*$x^2',
    '*$x*$y',
    '*$y^2',
  ];
  final polynomial = [
    for (var i = 0; i < n; i++)
      if (coefficients[i] != 0) '(${_literal(coefficients[i])})${terms[i]}',
  ].join('+');
  final source = polynomial.isEmpty
      ? _literal(centers.last)
      : '${_literal(centers.last)}+${_literal(scales.last)}*($polynomial)';
  return DataFit(source);
}

extension on Distribution {
  double get midpoint {
    final a = values.first, b = values.last;
    return _midpoint(a, b);
  }
}

// Jacobi eigensolver for the symmetric 3x3 scatter matrix. One shared
// scale preserves Euclidean distances, including for vertical lines.
DataFit? _principalLine(List<List<double>> points) {
  // Compute the centroid relative to a nearby origin. A rounded absolute
  // midpoint can otherwise shift the direction of tightly clustered points.
  final origin = [
    for (var j = 0; j < 3; j++) Distribution(points.map((p) => p[j])).midpoint,
  ];
  final local = [
    for (final p in points) [for (var i = 0; i < 3; i++) p[i] - origin[i]],
  ];
  final scale = local.expand((p) => p).map((v) => v.abs()).reduce(math.max);
  if (scale == 0 || !scale.isFinite) return null;
  final center = [
    for (var j = 0; j < 3; j++)
      Distribution(local.map((p) => p[j] / scale)).mean,
  ];
  final a = List.generate(3, (_) => List.filled(3, 0.0));
  final v = List.generate(
    3,
    (i) => List.generate(3, (j) => i == j ? 1.0 : 0.0),
  );
  for (final p in local) {
    final d = [for (var i = 0; i < 3; i++) p[i] / scale - center[i]];
    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 3; j++) {
        a[i][j] += d[i] * d[j];
      }
    }
  }
  for (var step = 0; step < 32; step++) {
    var i = 0, j = 1;
    for (final (p, q) in [(0, 2), (1, 2)]) {
      if (a[p][q].abs() > a[i][j].abs()) {
        i = p;
        j = q;
      }
    }
    if (a[i][j] == 0) break;
    // Use the smaller rotation so nearly axis-aligned lines retain their
    // small components instead of rounding the angle to a right angle.
    final angle = math.atan(2 * a[i][j] / (a[j][j] - a[i][i])) / 2;
    final c = math.cos(angle), s = math.sin(angle);
    for (final row in [...a, ...v]) {
      final x = row[i], y = row[j];
      row[i] = c * x - s * y;
      row[j] = s * x + c * y;
    }
    for (var k = 0; k < 3; k++) {
      final x = a[i][k], y = a[j][k];
      a[i][k] = c * x - s * y;
      a[j][k] = s * x + c * y;
    }
    a[i][j] = a[j][i] = 0;
  }
  final order = [0, 1, 2]..sort((i, j) => a[j][j].compareTo(a[i][i]));
  final best = order.first, next = order[1];
  if (a[best][best] - a[next][next] < 1e-11 * a[best][best]) return null;
  final direction = [for (final row in v) row[best]];
  // The canvas samples t in [0, 2π]. Extend the segment for skewed clouds.
  var stretch = 1.0;
  for (final p in local) {
    final offset = [for (var i = 0; i < 3; i++) p[i] / scale - center[i]];
    stretch = math.max(stretch, _dot(offset, direction).abs() * 1.05 / math.pi);
  }
  final parts = [
    for (var i = 0; i < 3; i++)
      '${_literal(origin[i])}+(${_literal(center[i])}+(${_literal(direction[i] * stretch)})*(t-pi))*${_literal(scale)}',
  ];
  return DataFit('(${parts.join(',')})', direction: direction);
}
