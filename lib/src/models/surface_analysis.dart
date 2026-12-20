part of 'math_expression_3d.dart';

enum SurfaceStatus { estimated, undefined, unstable, offSurface, singular }

enum SurfaceCriticalKind { minimum, maximum, saddle, uncertain }

typedef _Hessian = ({double xx, double xy, double yy, double error});

/// Local estimates at (x,y,f(x,y)) or at the supplied implicit point.
/// Stability describes agreement over finite probes, not proof of differentiability.
/// A missing [kind] means the test for interior stationarity did not pass.
class SurfaceEstimate {
  final Point3D point;
  final SurfaceStatus status;
  final double step;
  final bool oneSided;

  /// Absolute equation residual for implicit data only.
  final double? residual;

  /// Explicit gradients use z=0. Unreliable estimates are withheld.
  final Vector3D? gradient;

  /// Largest slope discrepancy including an allowance for roundoff.
  final double? error;
  final _Hessian? _hessian;

  /// Unit directional derivative, absent for zero or outward directions.
  final double? directional;
  final bool _stationary;

  const SurfaceEstimate._(
    this.point,
    this.status,
    this.step,
    this.oneSided,
    this.residual, [
    this.gradient,
    this.error,
    this._hessian,
    this.directional,
    this._stationary = false,
  ]);

  Vector3D? get normal {
    final g = gradient;
    if (g == null || status != SurfaceStatus.estimated) return null;
    return residual == null ? Vector3D(-g.x, -g.y, 1) : g;
  }

  double? tangentHeight(double x, double y) {
    if (gradient == null || residual != null) return null;
    final value =
        point.z + gradient!.x * (x - point.x) + gradient!.y * (y - point.y);
    return value.isFinite ? value : null;
  }

  SurfaceCriticalKind? get kind {
    if (gradient == null || oneSided || residual != null) return null;
    final h = _hessian;
    if (!_stationary) return null;
    if (h == null) return SurfaceCriticalKind.uncertain;
    // Require separation of both eigenvalues from the estimated noise.
    final mid = (h.xx + h.yy) / 2;
    final radius = Vector3D((h.xx - h.yy) / 2, h.xy, 0).magnitude;
    if (!mid.isFinite ||
        !radius.isFinite ||
        (mid.abs() - radius).abs() <= math.max(4 * h.error, 1e-8) ||
        gradient!.magnitude > 1e-7 * (1 + mid.abs() + radius)) {
      return SurfaceCriticalKind.uncertain;
    }
    if (radius > mid.abs()) return SurfaceCriticalKind.saddle;
    return mid > 0 ? SurfaceCriticalKind.minimum : SurfaceCriticalKind.maximum;
  }
}

/// Estimates on a sampling box (closed by default). Explicit surfaces use only x and y.
/// Parameters must be supplied explicitly. Samples never prove completeness.
class SurfaceAnalysis {
  final bool implicit, includeBoundary;
  final double dx, dy;
  final Point3D minimum, maximum;
  final double step;
  late final (double, double) Function(Point3D) _evaluate;

  late final bool Function(Point3D, Point3D) _continuous;

  SurfaceAnalysis(
    String expression, {
    this.implicit = false,
    this.includeBoundary = true,
    this.dx = 1,
    this.dy = 0,
    this.minimum = const Point3D(-2, -2, -2),
    this.maximum = const Point3D(2, 2, 2),
    this.step = 0.0005,
    Map<String, double> parameters = const {},
  }) {
    for (final (lo, hi) in _bounds) {
      if (!lo.isFinite ||
          !hi.isFinite ||
          lo < -10000 ||
          hi > 10000 ||
          hi - lo < 1e-7) {
        throw const FormatException('各轴范围须在 ±10000 内，跨度至少为 1e-7。');
      }
    }
    if (!step.isFinite || step <= 0) throw const FormatException('步长须为正有限数。');
    if (expression.length > 256) throw const FormatException('表达式最长为 256 个字符。');
    final params = Map<String, double>.of(parameters);
    for (final e in params.entries) {
      if (!RegExp(r'^[a-df-w]$').hasMatch(e.key) || !e.value.isFinite)
        throw const FormatException('请输入有限参数值，例如 a=2,b=3。');
    }
    final variables = ['x', 'y', if (implicit) 'z', ...params.keys];
    try {
      final sides =
          (implicit
                  ? expression
                  : Expression3D._stripSurfacePrefix(expression.trim()))
              .split('=')
              .map(Expression3D._normalizeExpression)
              .toList();
      if (sides.length > (implicit ? 2 : 1)) throw const FormatException();
      // Evaluate each side as a complete expression so F and F=0 apply
      // identical precision checks to F, including its final residual.
      var scale = 0.0;
      final evaluators = sides
          .map(
            (side) => MathExpressionParser.parse(
              side,
              variables: variables,
              checked: true,
              allowApproximateZeros: true,
              onCancellation: (value) => scale = math.max(scale, value),
            ),
          )
          .toList();
      final source = sides.length == 1
          ? sides.first
          : '(${sides.first})-(${sides.last})';
      _evaluate = (p) {
        scale = 0;
        try {
          final values = {
            ...params,
            'x': p.x,
            'y': p.y,
            if (implicit) 'z': p.z,
          };
          final left = evaluators.first(values);
          if (evaluators.length == 1) return (left, scale);
          final right = evaluators.last(values);
          return (
            left - right,
            math.max(scale, math.max(left.abs(), right.abs())),
          );
        } on UncertainEvaluation {
          return (double.infinity, 0.0);
        } catch (_) {
          return (double.nan, 0.0);
        }
      };
      _continuous = (a, b) => MathExpressionParser.isContinuousOn(
        source,
        variables: variables,
        substitutions: params,
        intervals: {
          'x': (a.x, b.x),
          'y': (a.y, b.y),
          if (implicit) 'z': (a.z, b.z),
        },
      );
    } catch (_) {
      throw const FormatException('请检查曲面表达式与参数。');
    }
  }

  List<(double, double)> get _bounds => [
    (minimum.x, maximum.x),
    (minimum.y, maximum.y),
    if (implicit) (minimum.z, maximum.z),
  ];

  SurfaceEstimate at(double x, double y, [double z = 0]) {
    final p = Point3D(x, y, z);
    final coords = [x, y, if (implicit) z];
    final bounds = _bounds;
    var h = step;
    final sides = <int>[];
    for (final (i, v) in coords.indexed) {
      final (lo, hi) = bounds[i];
      if (!v.isFinite ||
          v < lo ||
          v > hi ||
          (!includeBoundary && (v == lo || v == hi)))
        return SurfaceEstimate._(p, SurfaceStatus.undefined, 0, false, null);
      sides.add(
        v == lo
            ? 1
            : v == hi
            ? -1
            : 0,
      );
      h = math.min(
        h,
        (v == lo || v == hi ? hi - lo : math.min(v - lo, hi - v)) /
            (includeBoundary ? 2 : 3),
      );
    }
    final (center, cancellationScale) = _evaluate(p);
    final point = implicit ? p : Point3D(x, y, center);
    final edge = sides.any((s) => s != 0);
    final residual = implicit && center.isFinite ? center.abs() : null;
    SurfaceEstimate fail(SurfaceStatus status) =>
        SurfaceEstimate._(point, status, h, edge, residual);
    if (center.isInfinite) return fail(SurfaceStatus.unstable);
    if (!center.isFinite) return fail(SurfaceStatus.undefined);
    if (coords.any((v) => h <= 1e-12 * math.max(1, v.abs())))
      return fail(SurfaceStatus.unstable);
    double offset(int i, int side) => sides[i] == -side ? 0 : side * 2 * h;
    Point3D corner(int s) => Point3D(
      x + offset(0, s),
      y + offset(1, s),
      implicit ? z + offset(2, s) : 0,
    );
    if (!_continuous(corner(-1), corner(1)))
      return fail(SurfaceStatus.unstable);

    // Compare second-order slopes on each available side at h and h/2.
    // Opposite slopes catch cusps that cancel in centered differences.
    final slopes = <double>[];
    var error = 0.0;
    var stationary = true;
    var refinedError = 0.0;
    var coordinateNoise = 0.0;
    var valueScale = math.max(center.abs(), cancellationScale);
    double sample(Point3D p) {
      final (value, scale) = _evaluate(p);
      valueScale = math.max(valueScale, scale);
      return value;
    }

    final curvature = <double>[];
    // Cancellation can leave a zero center even when intermediate values
    // are order one. Retain a roundoff floor before dividing by h².
    var curvatureError = math.max(1.0, valueScale) * 3.2e-14 / (h * h);
    for (final (i, side) in sides.indexed) {
      double delta(double t) =>
          sample(
            Point3D(
              x + (i == 0 ? t : 0),
              y + (i == 1 ? t : 0),
              z + (i == 2 ? t : 0),
            ),
          ) -
          center;
      final estimates = <double>[];
      final seconds = <double>[];
      final extra = <double>[];
      for (final sign in [-1, 1]) {
        if (side == -sign) continue;
        final t = sign * h;
        final a = delta(t / 2), b = delta(t), c = delta(2 * t);
        // An independent scale catches periodic aliasing on the dyadic grid.
        final u = t / math.sqrt2, small = delta(u / 2), big = delta(u);
        extra.add((4 * small - big) / u);
        seconds.add((big - 2 * small) * 4 / (u * u));
        estimates.addAll([(4 * a - b) / t, (4 * b - c) / (2 * t)]);
        seconds.addAll([(b - 2 * a) * 4 / (t * t), (c - 2 * b) / (t * t)]);
      }
      final slope = side == 0
          ? (estimates[0] + estimates[2]) / 2
          : estimates.first;
      // Rounding x ± h changes the one-sided slopes by approximately
      // the coordinate error times local curvature, even at a zero.
      final coordinateError =
          coords[i].abs() *
          2e-15 *
          (seconds.map((v) => v.abs()).reduce(math.max) + slope.abs() / h);
      coordinateNoise = math.max(coordinateNoise, coordinateError);
      final roundoff = valueScale * 4e-15 / h;
      final noise =
          estimates
              .followedBy(extra)
              .map((v) => (v - slope).abs())
              .reduce(math.max) +
          roundoff;
      if (!noise.isFinite || noise > 1e-5 * (1 + slope.abs()))
        return fail(SurfaceStatus.unstable);
      if (side == 0) {
        // A persistent jump between one-sided slopes signals a kink even
        // when the jump is smaller than the absolute slope tolerance.
        // Extrapolate the signed jump twice to remove O(h²) terms
        // that can otherwise hide a smaller persistent discontinuity.
        final fine = estimates[0] - estimates[2];
        final coarse = estimates[1] - estimates[3];
        final first = (4 * fine - coarse) / 3;
        final second = 2 * (extra[0] - extra[1]) - fine;
        // A large intermediate may be scaled down before the result.
        // Do not let its error budget excuse a jump resolved at every
        // scale with the same sign and magnitude.
        final variation = math.max(
          (coarse - fine).abs(),
          (extra[0] - extra[1] - fine).abs(),
        );
        if (fine.abs() >
            4 * variation +
                8 * coordinateError +
                center.abs() * 1.8e-15 / h +
                1.5e-14 * slope.abs())
          return fail(SurfaceStatus.unstable);
        final resolution = roundoff + coordinateError + 2e-15 * slope.abs();
        if (second.abs() > 2 * (first - second).abs() + 8 * resolution)
          return fail(SurfaceStatus.unstable);
      }
      // Compare directions after canceling the same O(h²) truncation
      // term on every axis. One axis must not mask a kink on another.
      final coarse = side == 0
          ? (estimates[1] + estimates[3]) / 2
          : estimates[1];
      final independent = side == 0 ? (extra[0] + extra[1]) / 2 : extra[0];
      final refined = (4 * slope - coarse) / 3;
      final uncertainty =
          (refined - (2 * independent - slope)).abs() + roundoff;
      if (!uncertainty.isFinite) return fail(SurfaceStatus.unstable);
      refinedError = math.max(refinedError, uncertainty + coordinateError);
      slopes.add(refined);
      error = math.max(error, noise);
      if (!edge && !implicit) {
        final second = (seconds[1] + seconds[4]) / 2;
        curvature.add(second);
        if (refined.abs() > 2 * uncertainty) stationary = false;
        for (final v in seconds) {
          curvatureError = math.max(curvatureError, (v - second).abs());
        }
      }
    }
    final g = Vector3D(slopes.first, slopes[1], implicit ? slopes[2] : 0);
    if (!g.magnitude.isFinite) return fail(SurfaceStatus.unstable);
    // Partial derivatives alone do not guarantee a linear approximation.
    // Probe diagonals on all available sides, including the box corners.
    final axisError = error;
    final directionalCurvatures = <(double, double, double)>[];
    bool agrees(double vx, double vy, double vz) {
      double delta(double t) =>
          sample(Point3D(x + t * vx, y + t * vy, z + t * vz)) - center;
      final expected = g.x * vx + g.y * vy + g.z * vz;
      final middle = delta(h);
      final half = delta(h / 2);
      final fine = (4 * half - middle) / h;
      if (!implicit && !edge) {
        directionalCurvatures.add((vx, vy, 4 * (middle - 2 * half) / (h * h)));
      }
      final coarse = (4 * middle - delta(2 * h)) / (2 * h);
      final u = h / math.sqrt2;
      final refined = 2 * (4 * delta(u / 2) - delta(u)) / u - fine;
      if (!refined.isFinite ||
          (refined - expected).abs() >
              2 * (refined - (4 * fine - coarse) / 3).abs() +
                  8 * refinedError +
                  1.5e-14 * g.magnitude)
        return false;
      final diff = (fine - expected).abs();
      // A mismatch persisting across resolutions must not be hidden by
      // the more conservative error allowance on the coordinate axes.
      if (diff >
          4 * (fine - coarse).abs() +
              8 * coordinateNoise +
              center.abs() * 1.8e-15 / h +
              1.5e-14 * g.magnitude)
        return false;
      error = math.max(error, diff);
      return diff.isFinite &&
          coarse.isFinite &&
          diff <=
              2 * (fine - coarse).abs() +
                  8 * axisError +
                  1.5e-14 * g.magnitude &&
          diff <= 1e-5 * (1 + expected.abs()) + 8 * axisError;
    }

    List<double> directions(int side) => [
      if (side != 1) -1,
      0,
      if (side != -1) 1,
    ];
    for (final vx in directions(sides[0])) {
      for (final vy in directions(sides[1])) {
        for (final vz in implicit ? directions(sides[2]) : <double>[0]) {
          if (vx.abs() + vy.abs() + vz.abs() < 2) continue;
          // Also probe oblique rays. A folded surface can vanish on the
          // axes and bisectors while retaining a kink between them.
          if (!agrees(vx, vy, vz) ||
              (vx != 0 && !agrees(vx / 2, vy, vz)) ||
              (vy != 0 && !agrees(vx, vy / 2, vz)) ||
              (vz != 0 && !agrees(vx, vy, vz / 2)))
            return fail(SurfaceStatus.unstable);
        }
      }
    }
    error = math.max(error, valueScale * 4e-15 / h);
    if (!error.isFinite || error > 1e-5 * (1 + g.magnitude))
      return fail(SurfaceStatus.unstable);
    if (implicit) {
      final status = residual! > 1e-7 * g.magnitude
          ? SurfaceStatus.offSurface
          : g.magnitude <= 4 * error
          ? SurfaceStatus.singular
          : SurfaceStatus.estimated;
      return SurfaceEstimate._(point, status, h, edge, residual, g, error);
    }

    double? directional;
    if (dx.isFinite &&
        dy.isFinite &&
        (dx != 0 || dy != 0) &&
        dx * sides[0] >= 0 &&
        dy * sides[1] >= 0) {
      final v = Vector3D(dx, dy, 0).normalized();
      final reverse = dx * sides[0] <= 0 && dy * sides[1] <= 0;
      if (!agrees(v.x, v.y, 0) || (reverse && !agrees(-v.x, -v.y, 0)))
        return fail(SurfaceStatus.unstable);
      directional = g.dot(v);
    }
    _Hessian? hessian;
    if (!edge) {
      // A centered mixed difference alone misses changes of curvature
      // across quadrants, for instance abs(x*y) at the origin.
      final mixed = <double>[];
      for (final (u, v) in [
        (h / 2, h / 2),
        (h, h),
        (h / math.sqrt2, h / math.sqrt2),
        (h / 2, h),
        (h, h / 2),
      ]) {
        for (final dx in [-u, u]) {
          final fx = sample(Point3D(x + dx, y, 0));
          for (final dy in [-v, v]) {
            final fy = sample(Point3D(x, y + dy, 0));
            final fxy = sample(Point3D(x + dx, y + dy, 0));
            mixed.add(((fxy - fx) - (fy - center)) / (dx * dy));
          }
        }
      }
      final xy = mixed.take(4).reduce((a, b) => a + b) / 4;
      for (final v in mixed) {
        curvatureError = math.max(curvatureError, (v - xy).abs());
      }
      // A Hessian must also explain the curvature along every sampled
      // ray, particularly the direction chosen by the caller.
      for (final (vx, vy, observed) in directionalCurvatures) {
        final predicted =
            curvature[0] * vx * vx + 2 * xy * vx * vy + curvature[1] * vy * vy;
        curvatureError = math.max(
          curvatureError,
          (observed - predicted).abs() / (vx * vx + vy * vy),
        );
      }
      curvatureError = math.max(curvatureError, valueScale * 3.2e-14 / (h * h));
      if (curvatureError.isFinite && xy.isFinite) {
        hessian = (
          xx: curvature[0],
          xy: xy,
          yy: curvature[1],
          error: curvatureError,
        );
      }
    }
    return SurfaceEstimate._(
      point,
      SurfaceStatus.estimated,
      h,
      edge,
      null,
      g,
      error,
      hessian,
      directional,
      stationary,
    );
  }

  /// Refine 7×7 interior seeds with at most 12 Newton updates per seed.
  /// Counts refer to seeds. Nearby candidates may be combined.
  ({List<SurfaceEstimate> points, int invalid, int failed}) search() {
    if (implicit) throw StateError('仅支持显式曲面临界点搜索。');
    final found = <SurfaceEstimate>[];
    var invalid = 0, failed = 0;
    final width = maximum.x - minimum.x, height = maximum.y - minimum.y;
    for (var i = 1; i < 8; i++) {
      for (var j = 1; j < 8; j++) {
        var x = minimum.x + width * i / 8, y = minimum.y + height * j / 8;
        for (var n = 0; ; n++) {
          final local = at(x, y);
          if (local.status == SurfaceStatus.undefined) {
            invalid++;
            break;
          }
          if (local.kind != null) {
            if (!found.any(
              (other) =>
                  (other.point.x - x).abs() <= local.step &&
                  (other.point.y - y).abs() <= local.step,
            ))
              found.add(local);
            break;
          }
          final h = local._hessian;
          if (n == 12 || h == null) {
            failed++;
            break;
          }
          final det = h.xx * h.yy - h.xy * h.xy;
          final g = local.gradient!;
          final dx = (h.yy * g.x - h.xy * g.y) / det;
          final dy = (h.xx * g.y - h.xy * g.x) / det;
          x -= dx;
          y -= dy;
          if (!x.isFinite ||
              !y.isFinite ||
              x <= minimum.x ||
              x >= maximum.x ||
              y <= minimum.y ||
              y >= maximum.y) {
            failed++;
            break;
          }
        }
      }
    }
    return (
      points: List<SurfaceEstimate>.unmodifiable(found),
      invalid: invalid,
      failed: failed,
    );
  }
}
