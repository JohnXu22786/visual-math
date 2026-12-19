part of 'math_expression.dart';

/// Outcomes of independent integral and local curve estimates.
enum CurveStatus {
  converged,
  invalid,
  uncertain,
  didNotConverge,
  notClosed,
  stationary,
  unstable,
}

typedef _Vector = math.Point<double>;

/// Length in coordinate units, signed area in squared units and unsigned
/// curvature in reciprocal units. The normal is the left unit normal.
/// Errors estimate refinement changes and local roundoff, not rigorous bounds.
/// A resolved tangent may still be available when curvature is uncertain.
class CurveGeometry {
  final CurveStatus lengthStatus, areaStatus, localStatus;
  final double? length, signedArea, lengthError, areaError, curvature;

  /// Maximum observed changes in curvature and unit vector (Euclidean norm).
  final double? curvatureError, vectorError;
  final (double, double)? tangent;
  (double, double)? get normal =>
      tangent == null ? null : (-tangent!.$2, tangent!.$1);

  const CurveGeometry._(
    this.lengthStatus,
    this.areaStatus,
    this.localStatus, {
    this.length,
    this.signedArea,
    this.lengthError,
    this.areaError,
    this.curvature,
    this.tangent,
    this.curvatureError,
    this.vectorError,
  });
}

/// Finite sampling cannot rule out unsampled singularities. Open endpoints
/// require limits, so only the local frame is attempted for open intervals.
CurveGeometry analyzeCurve(
  MathExpression expression, {
  required double start,
  required double end,
  required double t,
  bool includeStart = true,
  bool includeEnd = true,
}) {
  final curve = expression._curve;
  final span = end - start;
  if (curve == null ||
      !expression.isParametricPair ||
      !span.isFinite ||
      span <= 0) {
    return const CurveGeometry._(
      CurveStatus.invalid,
      CurveStatus.invalid,
      CurveStatus.invalid,
    );
  }
  final values = {...expression.parameterValues};
  CurveStatus? sampleFailure;
  _Vector at(double u) {
    if (!u.isFinite ||
        u < start ||
        u > end ||
        (u == start && !includeStart) ||
        (u == end && !includeEnd)) {
      throw CurveStatus.invalid;
    }
    values['t'] = u;
    try {
      final sample = curve.evaluate(values);
      final p = _Vector(sample['x']!, sample['y']!);
      if (p.x.isFinite && p.y.isFinite) return p;
    } on UncertainEvaluation {
      sampleFailure = CurveStatus.uncertain;
      throw CurveStatus.uncertain;
    } catch (_) {
      sampleFailure = CurveStatus.invalid;
      throw CurveStatus.invalid;
    }
    sampleFailure = CurveStatus.invalid;
    throw CurveStatus.invalid;
  }

  // Even a monotone staircase can match every chord and derivative
  // stencil. Rounding and remainder operations need a continuity proof.
  final mayJump = RegExp(r'%|\b(?:floor|ceil|round)\s*\(')
      .hasMatch(expression.normalizedExpression);
  final probes = <double, _Vector>{};
  var local = CurveStatus.converged;
  (double, double)? tangent;
  double? curvature, curvatureError, vectorError;
  try {
    if (mayJump) {
      at(t);
      throw CurveStatus.uncertain;
    }
    final frame = _frameAt((u) => probes[u] = at(u), t, start, end);
    tangent = (frame.$1.x, frame.$1.y);
    curvature = frame.$2;
    if (curvature == null) local = CurveStatus.uncertain;
    curvatureError = frame.$3;
    vectorError = frame.$4;
  } on CurveStatus catch (status) {
    local = status;
  }

  try {
    if (sampleFailure != null) throw sampleFailure!;
    if (mayJump || !includeStart || !includeEnd) throw CurveStatus.uncertain;
    final origin = at(start);
    final gap = origin.distanceTo(at(end));
    // Midpoint speed from the secant gives |Δr| per panel. The same
    // panel integrates (x dy - y dx)/2 relative to a nearby origin.
    (double, double) integrate(int n, {bool skew = false}) {
      var p = const _Vector(0, 0);
      var length = 0.0, area = 0.0, previous = start;
      for (var i = 1; i <= n; i++) {
        final f = i / n;
        final fraction = skew ? f * (1 - (1 - f) * 0.3819660112501051) : f;
        final u = i == n ? end : start + span * fraction;
        if (u <= previous) throw CurveStatus.uncertain;
        final q = at(u) - origin;
        length += p.distanceTo(q);
        area += (p.x * q.y - p.y * q.x) / 2;
        p = q;
        previous = u;
      }
      if (!length.isFinite || !area.isFinite) throw CurveStatus.uncertain;
      return (length, area);
    }

    final initial = integrate(64);
    // Subtracting a large offset cannot recover motion already lost when
    // evaluating the coordinates. Require precision at the length scale.
    if (origin.magnitude * 2e-15 > initial.$1 * 1e-8) {
      throw CurveStatus.uncertain;
    }
    // Also probe off-grid and refuse to integrate across a sampler break.
    CurveStatus? failure;
    final runs = expression.samplePointSegments(
      xMin: start,
      xMax: end,
      numPoints: 257,
      parametricTolerance: math.max(initial.$1 * 5e-9, double.minPositive),
      onParametricGap: (_, _, reason) {
        if (reason == ParametricGap.invalid) {
          failure = CurveStatus.invalid;
        } else if (reason == ParametricGap.uncertain &&
            failure != CurveStatus.invalid) {
          failure = CurveStatus.uncertain;
        } else {
          failure ??= CurveStatus.didNotConverge;
        }
      },
    );
    if (failure != null) throw failure!;
    // Any inscribed polygon is a lower bound on length, including narrow
    // features resolved by adaptive probes but missed by a regular grid.
    var lowerBound = 0.0, polygonArea = 0.0;
    var last = origin;
    void append(_Vector next) {
      lowerBound += next.distanceTo(last);
      final p = last - origin, q = next - origin;
      polygonArea += (p.x * q.y - p.y * q.x) / 2;
      last = next;
    }

    final parameters = probes.keys.toList()..sort();
    var index = 0;
    for (final point in runs.expand((run) => run)) {
      while (index < parameters.length && parameters[index] <= point['t']!) {
        append(probes[parameters[index++]]!);
      }
      append(_Vector(point['x']!, point['y']!));
    }

    // Richardson cancellation of the leading O(h²) term. Compare estimates
    // on different grids to reduce aliasing of periodic parametrizations.
    (double, double)? previous;
    var skew = false;
    for (var n = 64; n <= 4096; n = 2 * n + 1) {
      final coarse = n == 64 ? initial : integrate(n, skew: skew);
      final fine = integrate(2 * n, skew: skew);
      lowerBound = math.max(lowerBound, math.max(coarse.$1, fine.$1));
      skew = !skew;
      final length = fine.$1 + (fine.$1 - coarse.$1) / 3;
      final area = fine.$2 + (fine.$2 - coarse.$2) / 3;
      if (!length.isFinite || !area.isFinite || length <= 0) {
        throw CurveStatus.uncertain;
      }
      if (previous != null) {
        final dl = (length - previous.$1).abs();
        // Thin features can alter signed area without measurably changing
        // length. Check the adaptive polygon too, allowing for chord error.
        final da = (area - previous.$2).abs();
        final polygonDelta = (area - polygonArea).abs();
        final areaScale = math.max(area.abs(), length * length * 1e-4);
        // Allow only a few floating-point rounding units of endpoint drift.
        final closed = gap <= 2e-15 * length;
        if (lowerBound <= length * (1 + 1e-8) &&
            dl <= 1e-8 * length &&
            (!closed ||
                da <= 1e-8 * areaScale && polygonDelta <= 1e-6 * areaScale)) {
          return CurveGeometry._(
            CurveStatus.converged,
            closed ? CurveStatus.converged : CurveStatus.notClosed,
            local,
            length: length,
            lengthError: dl,
            signedArea: closed ? area : null,
            areaError: closed ? math.max(da, polygonDelta) : null,
            curvature: curvature,
            tangent: tangent,
            curvatureError: curvatureError,
            vectorError: vectorError,
          );
        }
      }
      previous = (length, area);
    }
    throw CurveStatus.didNotConverge;
  } on CurveStatus catch (status) {
    return CurveGeometry._(
      status,
      status,
      local,
      curvature: curvature,
      tangent: tangent,
      curvatureError: curvatureError,
      vectorError: vectorError,
    );
  }
}

// Compare independently extrapolated slopes and accelerations on both
// sides. Centered differences alone can hide corners and jumps in r''.
(_Vector, double?, double?, double) _frameAt(
  _Vector Function(double) at,
  double t,
  double start,
  double end,
) {
  final p = at(t);
  final h = math.min(
    math.min((end - start) / 1024, 0.001),
    math.min(
      t == start ? double.infinity : (t - start) / 4,
      t == end ? double.infinity : (end - t) / 4,
    ),
  );
  (_Vector, _Vector) estimate(double step) {
    if (t + step == t || step == 0) throw CurveStatus.uncertain;
    final a = at(t + step) - p,
        b = at(t + 2 * step) - p,
        c = at(t + 3 * step) - p;
    return (
      (a * 18 - b * 9 + c * 2) * (1 / (6 * step)),
      (b * 4 - a * 5 - c) * (1 / (step * step)),
    );
  }

  final direction = t == end ? -h : h;
  final (v, a) = estimate(direction / 2);
  final speed = v.magnitude;
  // A velocity that can vanish within a small fraction of the stencil
  // cannot reliably determine a direction near a cusp.
  if (speed < 1e-8 || speed <= h * a.magnitude * 0.01) {
    throw CurveStatus.stationary;
  }
  double signedCurvature(_Vector velocity, _Vector acceleration) {
    final s = velocity.magnitude;
    return (velocity.x / s * acceleration.y - velocity.y / s * acceleration.x) /
        s /
        s;
  }

  final curvature = signedCurvature(v, a);
  final tangent = v * (1 / speed);
  var vectorError = 0.0, curvatureError = 0.0;
  void compare((_Vector, _Vector) estimate) {
    final (otherV, otherA) = estimate;
    vectorError = math.max(
      vectorError,
      tangent.distanceTo(otherV * (1 / otherV.magnitude)),
    );
    curvatureError = math.max(
      curvatureError,
      (curvature - signedCurvature(otherV, otherA)).abs(),
    );
    if (!(curvatureError <= 1e-5 * math.max(1, curvature.abs())) ||
        !(v.distanceTo(otherV) <= 1e-5 * speed) ||
        !(a.distanceTo(otherA) <= 1e-5 * math.max(speed, a.magnitude))) {
      throw CurveStatus.unstable;
    }
  }

  final coarse = estimate(direction);
  compare(coarse);
  compare(estimate(direction * math.sqrt1_2));
  if (t != start && t != end) {
    final left = estimate(-direction / 2);
    final leftCoarse = estimate(-direction);
    compare(left);
    compare(leftCoarse);
    // A small but persistent corner can be masked by the other coordinate.
    // Compare each jump against same-side refinement and roundoff.
    bool jump(
      double right,
      double left,
      double r0,
      double l0,
      double coordinate,
      double step,
    ) =>
        (right - left).abs() >
        4 * ((right - r0).abs() + (left - l0).abs()) +
            1e-13 * (coordinate.abs() / step + right.abs() + left.abs());
    if (jump(v.x, left.$1.x, coarse.$1.x, leftCoarse.$1.x, p.x, h) ||
        jump(v.y, left.$1.y, coarse.$1.y, leftCoarse.$1.y, p.y, h) ||
        jump(a.x, left.$2.x, coarse.$2.x, leftCoarse.$2.x, p.x, h * h) ||
        jump(a.y, left.$2.y, coarse.$2.y, leftCoarse.$2.y, p.y, h * h)) {
      throw CurveStatus.unstable;
    }
  }
  // First differences remain useful below the resolution for acceleration.
  // Check for narrow corners down to the scale where roundoff dominates.
  final coarseError = curvatureError;
  final minStep = math.max(t.abs(), math.max(1, p.magnitude) / speed) * 1e-9;
  for (var step = direction / 4; step.abs() > minStep; step /= 2) {
    for (final side in [step, if (t != start && t != end) -step]) {
      final (velocity, acceleration) = estimate(side);
      // Only the normal component of acceleration contributes to curvature.
      // A large tangential displacement must not hide resolved normal motion.
      final scaleX =
          p.x.abs() + v.x.abs() * step.abs() + a.x.abs() * step * step;
      final scaleY =
          p.y.abs() + v.y.abs() * step.abs() + a.y.abs() * step * step;
      final projectedScale =
          tangent.x.abs() * scaleY + tangent.y.abs() * scaleX;
      final noise = (projectedScale + t.abs() * speed) * 1e-14 / step / step;
      final difference = (signedCurvature(velocity, acceleration) - curvature)
          .abs();
      final curvatureNoise = noise / speed / speed;
      if (difference > curvatureNoise) {
        curvatureError = math.max(curvatureError, difference);
      }
      if (difference > 4 * coarseError + curvatureNoise + 1e-10) {
        throw CurveStatus.unstable;
      }
      if (!(velocity.distanceTo(v) <= 1e-5 * speed)) throw CurveStatus.unstable;
      vectorError = math.max(
        vectorError,
        tangent.distanceTo(velocity * (1 / velocity.magnitude)),
      );
    }
  }
  // Cancellation in the second difference amplifies coordinate roundoff
  // by O(1/h²), even when both stencils agree on exactly zero.
  final accelerationNoise = math.max(1, p.magnitude) * 4e-14 / h / h;
  curvatureError = math.max(curvatureError, accelerationNoise / speed / speed);
  vectorError = math.max(vectorError, accelerationNoise * h / speed);
  if (!speed.isFinite || !curvature.isFinite || vectorError > 1e-5) {
    throw CurveStatus.uncertain;
  }
  if (curvatureError > 1e-5 * math.max(1, curvature.abs())) {
    return (tangent, null, null, vectorError);
  }
  return (tangent, curvature.abs(), curvatureError, vectorError);
}
