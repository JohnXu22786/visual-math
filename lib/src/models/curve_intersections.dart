import 'dart:math' as math;
import 'dart:ui';

import 'formula_entry.dart';
import 'math_expression.dart';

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
    Offset slope,
    double s,
    double t,
  ) {
    final h = spacing(p, axis);
    var checked = false;
    // Include a noncommensurate, smaller spacing so equally spaced jumps
    // cannot masquerade as a linear slope at both regular samples.
    final small = h * math.sqrt(2) / 1000;
    for (final delta in [h, -h, small, -small]) {
      final a = evaluate(p + axis * delta);
      final b = evaluate(p + axis * (delta / 2));
      if (a == null) continue;
      if (b == null) return false;
      final fine = ((b - r) * 4 - (a - r)) / delta;
      if (!fine.isFinite ||
          (fine.dx - slope.dx).abs() > s * 1e-6 ||
          (fine.dy - slope.dy).abs() > t * 1e-6)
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
    for (final direction in [tangent, -tangent]) {
      final far = separation(p + direction * 1e-3);
      final near = separation(p + direction * 1e-4);
      final local = separation(p + direction * 1e-5);
      if (far != null &&
          near != null &&
          local != null &&
          far > near &&
          near > local &&
          local > 1e-13)
        return true;
    }
    return false;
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
                (value / slope).abs() <= 1e-10);
        final dy = y.dx.abs() > y.dy.abs() ? r.dx / y.dx : r.dy / y.dy;
        final trial = p - Offset(0, dy);
        final next = evaluate(trial);
        if (next == null ||
            _norm(next) >= _norm(r) ||
            i == CurveIntersections.iterationLimit) {
          if (trial == p &&
              matches(r.dx, y.dx) &&
              matches(r.dy, y.dy) &&
              stable(p, r, const Offset(0, 1), y, y.dx.abs(), y.dy.abs())) {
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
        if (!stable(p, r, const Offset(1, 0), x, s, t) ||
            !stable(p, r, const Offset(0, 1), y, s, t) ||
            // Axis derivatives alone do not establish differentiability.
            !stable(p, r, const Offset(1, 1), x + y, s, t) ||
            !stable(p, r, const Offset(1, -1), x - y, s, t)) {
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
        if (!exact &&
            ((openLeft && p.dx - left <= CurveIntersections.mergeTolerance) ||
                (openRight &&
                    right - p.dx <= CurveIntersections.mergeTolerance) ||
                corrected == null ||
                (!roundoff && _norm(corrected) >= _norm(r)))) {
          return result(IntersectionStatus.unconfirmed);
        }
        if (!exact && corrected == Offset.zero) {
          p += step;
          r = Offset.zero;
        }
        if (det.abs() > 1e-5) {
          // Refine until the limiting point itself has been evaluated. A
          // decreasing but nonzero residual can still approach a hole.
          if (r == Offset.zero || roundoff) {
            return result(IntersectionStatus.transverse);
          }
          if (i == CurveIntersections.iterationLimit) break;
          p += step;
          r = corrected!;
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
