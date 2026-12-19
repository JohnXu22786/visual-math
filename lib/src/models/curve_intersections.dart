import 'dart:math' as math;
import 'dart:ui';

import 'formula_entry.dart';
import 'math_expression.dart';
import 'math_expression_parser.dart';

/// Local numerical evidence, never a proof of uniqueness or completeness.
enum IntersectionStatus {
  transverse,
  sharedEndpoint,
  possibleTangency,
  unconfirmed,
  notConverged,
  invalidDomain,
}

/// Last estimate of a local search. The signed residual is (F, G), using
/// y - f(x) for explicit curves. Undefined values have no residual.
class IntersectionCandidate {
  final Offset point;
  final Offset? residual;
  final IntersectionStatus status;

  const IntersectionCandidate._(this.point, this.residual, this.status);

  bool get converged =>
      status == IntersectionStatus.transverse ||
      status == IntersectionStatus.sharedEndpoint ||
      status == IntersectionStatus.possibleTangency;
}

/// Results for a closed rectangle in math coordinates (top is minimum y).
class CurveIntersections {
  final Rect bounds;
  final List<IntersectionCandidate> candidates;

  Iterable<IntersectionCandidate> get roots =>
      candidates.where((c) => c.converged);

  CurveIntersections._(this.bounds, this.candidates);

  static const iterationLimit = 48;
  static const residualTolerance = 1e-8;
  static const mergeTolerance = 1e-7;

  /// Runs damped Newton iterations from [seeds], or from a 7 × 7 grid in
  /// the common domain. Finite starts can miss intersections, especially
  /// at singularities. Both residuals and the Newton correction must be small.
  static CurveIntersections solve(
    FormulaEntry first,
    FormulaEntry second,
    Rect bounds, {
    List<Offset>? seeds,
  }) {
    final system = _System(
      first.resolveDomainBounds(),
      second.resolveDomainBounds(),
      bounds,
    );
    if (!system.valid) {
      return CurveIntersections._(bounds, [
        IntersectionCandidate._(
          bounds.center,
          null,
          IntersectionStatus.invalidDomain,
        ),
      ]);
    }
    final results = <IntersectionCandidate>[];
    for (final seed in seeds ?? system.grid()) {
      final next = system.iterate(seed);
      final index = results.indexWhere(
        (old) =>
            old.converged == next.converged &&
            (old.status == next.status || next.converged) &&
            (old.point - next.point).distance <= mergeTolerance,
      );
      if (index == -1) {
        results.add(next);
      } else if (next.residual != null &&
          next.residual!.distance < results[index].residual!.distance) {
        results[index] = next;
      }
    }
    return CurveIntersections._(bounds, List.unmodifiable(results));
  }
}

double _norm(Offset v) => math.max(v.dx.abs(), v.dy.abs());

class _System {
  final FormulaEntry first, second;
  final Rect box;
  _System(this.first, this.second, this.box);

  late final formulas = [first, second];
  late final expressions = [
    for (final f in formulas)
      MathExpression.fromInput(
        f.rawExpression,
        parameterValues: {...?f.parsed?.parameterValues, ...f.parameterValues},
      ),
  ];
  late final left = formulas.fold(
    box.left,
    (x, f) => math.max(x, f.domainMin ?? x),
  );
  late final right = formulas.fold(
    box.right,
    (x, f) => math.min(x, f.domainMax ?? x),
  );
  late final openLeft = formulas.any(
    (f) =>
        f.domainMin == left &&
        !(f.domainStartExpression?.trim().isNotEmpty == true
            ? f.includeDomainStart
            : f.includeDomainMin),
  );
  late final openRight = formulas.any(
    (f) =>
        f.domainMax == right &&
        !(f.domainEndExpression?.trim().isNotEmpty == true
            ? f.includeDomainEnd
            : f.includeDomainMax),
  );

  bool get valid =>
      box.isFinite &&
      !box.isEmpty &&
      box.width.isFinite &&
      box.height.isFinite &&
      formulas.every((f) => !f.hasInvalidDomain) &&
      expressions.every((e) => e.isValid) &&
      (left < right || (left == right && !openLeft && !openRight));

  Iterable<Offset> grid() sync* {
    double sample(double a, double b, int i) =>
        i == 6 ? b : a + (b - a) * (i / 6);
    for (var i = 0; i <= (left == right ? 0 : 6); i++) {
      for (var j = 0; j <= 6; j++) {
        yield Offset(sample(left, right, i), sample(box.top, box.bottom, j));
      }
    }
  }

  Offset? evaluate(Offset p) {
    if (!p.isFinite ||
        p.dx < left ||
        p.dx > right ||
        (openLeft && p.dx == left) ||
        (openRight && p.dx == right) ||
        p.dy < box.top ||
        p.dy > box.bottom)
      return null;
    double value(MathExpression e) =>
        e.implicitEvaluator?.call(p.dx, p.dy) ?? p.dy - e.evaluator(p.dx);
    try {
      final r = Offset(value(expressions.first), value(expressions.last));
      return r.isFinite ? r : null;
    } catch (_) {
      return null;
    }
  }

  double spacing(Offset p, Offset axis) {
    if (axis.dx != 0 && axis.dy != 0) {
      return math.min(
        spacing(p, const Offset(1, 0)),
        spacing(p, const Offset(0, 1)),
      );
    }
    final x = axis.dx != 0;
    return math.min(
      1e-5 * math.max(1, (x ? p.dx : p.dy).abs()),
      (x ? right - left : box.height) / 4,
    );
  }

  // Check each available side separately. A centered difference can
  // conceal a cusp, and a jump can produce a tiny Newton correction.
  bool stable(
    Offset p,
    Offset r,
    Offset axis,
    Offset x,
    Offset y,
    double s,
    double t,
  ) {
    final h = spacing(p, axis);
    var checked = false;
    // Include a noncommensurate, smaller spacing so equally spaced jumps
    // cannot masquerade as a linear slope at both regular samples.
    final small = h * math.sqrt(2) / 1000;
    for (final delta in [h, -h, small, -small]) {
      final full = p + axis * delta;
      final half = p + axis * (delta / 2);
      final a = evaluate(full);
      final b = evaluate(half);
      if (a == null) continue;
      if (b == null) return false;
      // Rounding a small diagonal step can move x and y by different
      // amounts. Compare against the actual displacements in each axis.
      final displacement = ((half - p) * 4 - (full - p)) / delta;
      final slope = x * displacement.dx + y * displacement.dy;
      final fine = ((b - r) * 4 - (a - r)) / delta;
      // Subtracting a large function value from y also rounds the
      // residual before differencing. Allow for those input ulps.
      final rounding = p.dy.abs() * 2e-15 / delta.abs();
      double tolerance(MathExpression e, double scale) =>
          scale * 1e-6 + (e.implicitEvaluator == null ? rounding : 0);
      if (!fine.isFinite ||
          (fine.dx - slope.dx).abs() > tolerance(expressions.first, s) ||
          (fine.dy - slope.dy).abs() > tolerance(expressions.last, t))
        return false;
      checked = true;
    }
    // A diagonal through a corner may lie entirely outside the rectangle.
    return checked || (axis.dx != 0 && axis.dy != 0);
  }

  // Use a one-sided difference at bounds or where one sample is undefined.
  Offset? partial(Offset p, Offset r, Offset axis) {
    final h = spacing(p, axis);
    if (h <= 0) return null;
    final delta = axis * h;
    final a = evaluate(p - delta), b = evaluate(p + delta);
    if (a != null && b != null) return (b - a) / (2 * h);
    if (a == null && b == null) return null;
    final step = b == null ? -delta : delta;
    final next = evaluate(p + step * 2);
    final diff = (b ?? a!) - r;
    return (next == null ? diff : diff * 2 - (next - r) / 2) /
        (b == null ? -h : h);
  }

  // Compare on the first curve, since arbitrary off-curve residuals can
  // differ even for equivalent equations.
  bool separates(Offset p, Offset normal, double s, double t) {
    double? separation(Offset q) {
      for (var i = 0; i < 8; i++) {
        final probe = evaluate(q);
        if (probe == null) break;
        final distance = probe.dx / s;
        if (distance.abs() < 1e-13) return (probe.dy / t).abs();
        q -= normal * (distance / normal.distanceSquared);
      }
      return null;
    }

    // Separation should taper toward the candidate, not remain constant
    // across a nearby discontinuity or vanish on a coincident segment.
    final tangent = Offset(-normal.dy, normal.dx);
    // Rounded residuals can vanish on a whole plateau. Estimate the
    // offset of its quadratic contact from symmetric probes, cancelling
    // the leading cubic bias with a second scale.
    double? contactOffset(double h) {
      final plus = separation(p + tangent * h);
      final minus = separation(p - tangent * h);
      if (plus != null && minus != null && plus + minus > 0) {
        return h * (plus - minus) / (2 * (plus + minus));
      }
      // Near an edge fit the parabola through 0, h/2 and h instead.
      final span = plus == null ? -h : h;
      final end = plus ?? minus;
      final mid = separation(p + tangent * (span / 2));
      if (end == null || mid == null || end <= 2 * mid) return null;
      return span * (4 * mid - end) / (4 * (end - 2 * mid));
    }

    final coarse = contactOffset(1e-3);
    final fine = contactOffset(5e-4);
    if (coarse == null ||
        fine == null ||
        ((4 * fine - coarse) / 3).abs() * tangent.distance >
            CurveIntersections.mergeTolerance / 2) {
      return false;
    }
    var separated = false;
    for (final direction in [tangent, -tangent]) {
      final far = separation(p + direction * 1e-3);
      final near = separation(p + direction * 1e-4);
      final local = separation(p + direction * 1e-5);
      if (local == null) continue;
      if (local <= 1e-13) return false;
      // A narrow coincident segment can end before the first probe.
      // Check at the merge scale when quadratic separation is resolvable.
      final radius = CurveIntersections.mergeTolerance / tangent.distance;
      final expected = local * math.pow(radius / 1e-5, 2);
      final rounding = p.dy.abs() * 2.22e-16 * (1 / s + 1 / t);
      if (expected > rounding && separation(p + direction * radius) == 0)
        return false;
      // With tenfold changes in spacing, a shallow linear crossing has
      // a ratio of ten. Require stronger evidence of higher-order contact.
      if (far != null && near != null && far > 20 * near && near > 20 * local) {
        separated = true;
      }
    }
    return separated;
  }

  // Residuals can round to zero next to a removable hole. Require
  // interval evidence before classifying the contact.
  bool continuousNear(Offset p) {
    const radius = CurveIntersections.mergeTolerance;
    for (final e in expressions) {
      final source = e.normalizedExpression;

      for (final side in source.split('=')) {
        if (!MathExpressionParser.isContinuousOn(
          side,
          variables: ['x', 'y', ...e.parameters],
          substitutions: e.parameterValues,
          intervals: {
            'x': (
              math.max(left, p.dx - radius),
              math.min(right, p.dx + radius),
            ),
            'y': (
              math.max(box.top, p.dy - radius),
              math.min(box.bottom, p.dy + radius),
            ),
          },
        ))
          return false;
      }
    }
    return true;
  }

  IntersectionCandidate iterate(Offset p) {
    final initial = evaluate(p);
    if (initial == null)
      return IntersectionCandidate._(p, null, IntersectionStatus.invalidDomain);
    var r = initial;
    IntersectionCandidate result(IntersectionStatus status) =>
        IntersectionCandidate._(p, r, status);
    for (var i = 0; i <= CurveIntersections.iterationLimit; i++) {
      final x = partial(p, r, const Offset(1, 0));
      final y = partial(p, r, const Offset(0, 1));
      if (y == null || !y.isFinite) break;
      // When the domains share just one x value, solve along y only.
      if (left == right) {
        if (_norm(y) == 0) break;
        bool matches(double value, double slope) =>
            value == 0 ||
            (value.abs() <= CurveIntersections.residualTolerance &&
                slope != 0 &&
                (value / slope).abs() <= math.min(1e-10, p.dy.abs() * 4e-16) &&
                p.dy - value / slope >= box.top &&
                p.dy - value / slope <= box.bottom);
        final dy = y.dx.abs() > y.dy.abs() ? r.dx / y.dx : r.dy / y.dy;
        final trial = p - Offset(0, dy);
        final next = evaluate(trial);
        if (next == null ||
            _norm(next) >= _norm(r) ||
            i == CurveIntersections.iterationLimit) {
          if (next != null &&
              _norm(next) <= CurveIntersections.residualTolerance &&
              continuousNear(p) &&
              matches(r.dx, y.dx) &&
              matches(r.dy, y.dy) &&
              stable(
                p,
                r,
                const Offset(0, 1),
                Offset.zero,
                y,
                y.dx.abs(),
                y.dy.abs(),
              )) {
            return result(IntersectionStatus.sharedEndpoint);
          }
          break;
        }
        p = trial;
        r = next;
        continue;
      }
      if (x == null || !x.isFinite) break;

      // Normalize each Jacobian row so equation scaling does not determine
      // the angle between the gradients or overflow the determinant.
      final f = Offset(x.dx, y.dx), g = Offset(x.dy, y.dy);
      final s = _norm(f), t = _norm(g);
      if (s == 0 || t == 0) break;
      final a = f / s, b = g / t;
      final det = a.dx * b.dy - a.dy * b.dx;
      final u = r.dx / s, v = r.dy / t;
      final step = Offset(a.dy * v - b.dy * u, b.dx * u - a.dx * v) / det;
      final exact = r == Offset.zero;
      if (exact ||
          (step.isFinite &&
              _norm(step) <= 1e-10 &&
              _norm(r) <= CurveIntersections.residualTolerance)) {
        // A cusp or a shared ray can be invisible on the coordinate
        // axes. Check the inferred tangent directions as well.
        final directions = {
          const Offset(1, 0),
          const Offset(0, 1),
          const Offset(1, 1),
          const Offset(1, -1),
          Offset(-a.dy, a.dx),
          Offset(-b.dy, b.dx),
        };
        if (!continuousNear(p) ||
            directions.any((axis) => !stable(p, r, axis, x, y, s, t))) {
          return result(IntersectionStatus.unconfirmed);
        }
        // Do not promote a limiting value at an excluded endpoint.
        final corrected = exact ? r : evaluate(p + step);
        // A root between adjacent doubles can oscillate with equal and
        // opposite residuals. Only accept roundoff relative to each
        // coordinate, so approach toward a hole at zero is not convergence.
        final roundoff =
            step.dx.abs() <= p.dx.abs() * 4e-16 &&
            step.dy.abs() <= p.dy.abs() * 4e-16 &&
            corrected != null &&
            _norm(corrected) <= CurveIntersections.residualTolerance;
        if ((openLeft && p.dx - left <= CurveIntersections.mergeTolerance) ||
            (openRight && right - p.dx <= CurveIntersections.mergeTolerance) ||
            corrected == null ||
            (!exact && !roundoff && _norm(corrected) >= _norm(r))) {
          return result(IntersectionStatus.unconfirmed);
        }
        if (!exact && corrected == Offset.zero) {
          p += step;
          r = Offset.zero;
        }
        if (det.abs() > 1e-5) {
          // Propagate rounding of the explicit heights through the inverse
          // Jacobian. A zero residual may mask a whole interval of roots.
          final heightError = p.dy.abs() * 2.22e-16;
          final errorF = expressions.first.implicitEvaluator == null
              ? heightError / s
              : 0;
          final errorG = expressions.last.implicitEvaluator == null
              ? heightError / t
              : 0;
          if ((errorF + errorG) / det.abs() >
              CurveIntersections.mergeTolerance / 2) {
            return result(IntersectionStatus.unconfirmed);
          }
          // Refine until the limiting point itself has been evaluated. A
          // decreasing but nonzero residual can still approach a hole.
          if (r == Offset.zero || roundoff) {
            return result(IntersectionStatus.transverse);
          }
          if (i == CurveIntersections.iterationLimit) break;
          p += step;
          r = corrected;
          continue;
        }

        // A double root has first-order Newton correction about half its
        // remaining distance. Check the extrapolated limit itself, including
        // axis crossings, to avoid reporting a removable hole as a contact.
        if (r != Offset.zero) {
          final limit = p + step * 2;
          double snap(double x) => x.abs() <= 1e-10 ? 0 : x;
          final q = Offset(snap(limit.dx), snap(limit.dy));
          final atLimit = evaluate(q);
          if (atLimit == null) return result(IntersectionStatus.unconfirmed);
          if (atLimit == Offset.zero) {
            p = q;
            r = atLimit;
          } else if (p + step != p) {
            return result(IntersectionStatus.unconfirmed);
          }
        }
        return result(
          separates(p, a, s, t)
              ? IntersectionStatus.possibleTangency
              : IntersectionStatus.unconfirmed,
        );
      }
      if (!step.isFinite || i == CurveIntersections.iterationLimit) break;
      var accepted = false;
      for (var scale = 1.0; scale >= 1 / 256; scale /= 2) {
        final q = p + step * scale;
        final trial = Offset(
          q.dx.clamp(left, right),
          q.dy.clamp(box.top, box.bottom),
        );
        final next = evaluate(trial);
        if (next != null &&
            math.max(next.dx.abs() / s, next.dy.abs() / t) <
                math.max(u.abs(), v.abs())) {
          p = trial;
          r = next;
          accepted = true;
          break;
        }
      }
      if (!accepted) break;
    }
    return result(
      r == Offset.zero
          ? IntersectionStatus.unconfirmed
          : IntersectionStatus.notConverged,
    );
  }
}
