import 'dart:math' as math;

import 'formula_entry.dart';
import 'math_expression.dart';

/// A finite scan can miss roots even when it returns [found].
enum RootSearchStatus {
  found,
  noCandidate,
  unconverged,
  invalidInterval,
  invalidExpression,
  invalidDomain,
}

/// Why refinement of a root candidate stopped.
enum RootStop {
  sampledZero,
  endpointResidual,
  residual,
  precision,
  iterationLimit,
  invalidValue,
}

/// The original search bracket (or local neighborhood for a tangency)
/// and the best observed point within it.
class RootCandidate {
  final double lower;
  final double upper;
  final double x;
  final double residual;
  final RootStop stop;

  const RootCandidate._(
    this.lower,
    this.upper,
    this.x,
    this.residual,
    this.stop,
  );

  bool get converged =>
      stop == RootStop.sampledZero ||
      stop == RootStop.endpointResidual ||
      stop == RootStop.residual;
}

/// Candidates in increasing x order. Invalid samples split the scan.
class RootSearchResult {
  final RootSearchStatus status;
  final List<RootCandidate> candidates;
  final bool skippedInvalid;

  const RootSearchResult._(
    this.status, [
    this.candidates = const [],
    this.skippedInvalid = false,
  ]);
}

typedef _Sample = ({double x, double y});

/// Search [lower] through [upper], intersected with the formula's current
/// domain. Finite sampling and small residuals do not prove existence or
/// completeness, particularly near discontinuities and closely spaced roots.
RootSearchResult findRoots(FormulaEntry formula, double lower, double upper) {
  if (!lower.isFinite || !upper.isFinite || lower >= upper) {
    return const RootSearchResult._(RootSearchStatus.invalidInterval);
  }
  final entry = formula.resolveDomainBounds();
  final expression = MathExpression.fromInput(
    entry.rawExpression,
    parameterValues: {
      ...?entry.parsed?.parameterValues,
      ...entry.parameterValues,
    },
  );
  if (!expression.isValid || expression.type != MathExpressionType.explicit) {
    return const RootSearchResult._(RootSearchStatus.invalidExpression);
  }
  final start = math.max(lower, entry.domainMin ?? lower);
  final end = math.min(upper, entry.domainMax ?? upper);
  if (entry.hasInvalidDomain || start > end) {
    return const RootSearchResult._(RootSearchStatus.invalidDomain);
  }

  var skippedInvalid = false;
  _Sample? sample(double x) {
    if (x == entry.domainMin &&
            (!entry.includeDomainMin || !entry.includeDomainStart) ||
        x == entry.domainMax &&
            (!entry.includeDomainMax || !entry.includeDomainEnd)) {
      return null;
    }
    try {
      final y = expression.evaluator(x);
      if (y.isFinite) return (x: x, y: y);
    } catch (_) {
      // A throwing evaluator breaks the bracket just like a non-finite value.
    }
    skippedInvalid = true;
    return null;
  }

  final candidates = <RootCandidate>[];
  // sin(pi), for example, need not evaluate to exactly zero. Require
  // one-sided evidence on the included endpoint, never just a tiny value.
  void checkEndpoint(_Sample edge, _Sample neighbor) {
    if (edge.y.abs() <= math.min(1e-14, neighbor.y.abs() * 1e-8)) {
      candidates.add(
        RootCandidate._(
          math.min(edge.x, neighbor.x),
          math.max(edge.x, neighbor.x),
          edge.x,
          edge.y.abs(),
          RootStop.endpointResidual,
        ),
      );
    }
  }

  var anyFinite = false;
  _Sample? previous;
  _Sample? before;
  const steps = 512;
  for (var i = 0; i <= steps; i++) {
    final x = i == 0
        ? start
        : i == steps
        ? end
        : _between(start, end, i / steps);
    if (previous?.x == x) continue;
    final current = sample(x);
    if (current != null) {
      anyFinite = true;
      if (current.y == 0) {
        // Coalesce flat zero runs, but keep adjacent isolated roots.
        if (previous == null ||
            previous.y != 0 ||
            sample(_between(previous.x, current.x, 0.5))?.y != 0) {
          candidates.add(RootCandidate._(x, x, x, 0, RootStop.sampledZero));
        }
      } else if (previous != null && previous.y != 0) {
        if (previous.x == start && previous.y.sign == current.y.sign) {
          checkEndpoint(previous, current);
        }
        if (previous.y.sign != current.y.sign) {
          candidates.add(_refine(previous, current, sample));
        } else if (before != null &&
            before.y.sign == current.y.sign &&
            previous.y.abs() < before.y.abs() &&
            previous.y.abs() <= current.y.abs()) {
          final result = _refine(before, current, sample, center: previous);
          // Most local minima of |f| have no evidence of a root.
          if (result.residual <= 1e-9 &&
              result.residual <=
                  math.max(before.y.abs(), current.y.abs()) * 0.01) {
            candidates.add(result);
          }
        }
        if (current.x == end && previous.y.sign == current.y.sign) {
          checkEndpoint(current, previous);
        }
      }
    }
    before = previous;
    previous = current;
  }
  final status = !anyFinite
      ? RootSearchStatus.invalidDomain
      : candidates.isEmpty
      ? RootSearchStatus.noCandidate
      : candidates.any((c) => !c.converged)
      ? RootSearchStatus.unconverged
      : RootSearchStatus.found;
  return RootSearchResult._(
    status,
    List.unmodifiable(candidates),
    skippedInvalid,
  );
}

// Avoid overflowing the difference when the bounds have opposite signs.
double _between(double a, double b, double t) =>
    a < 0 && b > 0 ? a * (1 - t) + b * t : a + (b - a) * t;

RootCandidate _refine(
  _Sample left,
  _Sample right,
  _Sample? Function(double) sample, {
  _Sample? center,
}) {
  final lower = left.x;
  final upper = right.x;
  var best = center ?? (left.y.abs() < right.y.abs() ? left : right);
  final scale = math.max(left.y.abs(), right.y.abs());
  RootCandidate finish(RootStop stop) =>
      RootCandidate._(lower, upper, best.x, best.y.abs(), stop);

  for (var iteration = 0; iteration < 96; iteration++) {
    if (best.y == 0) return finish(RootStop.sampledZero);
    final width = right.x - left.x;
    // A narrow interval alone can also indicate a pole or jump. Require
    // absolute accuracy and substantial improvement over the sampled scale.
    if (width <= 1e-12 * math.max(1, best.x.abs()) &&
        best.y.abs() <= math.min(1e-9, scale * 1e-6) &&
        (center != null ||
            math.max(left.y.abs(), right.y.abs()) <= scale * 1e-6)) {
      return finish(RootStop.residual);
    }
    if (center == null) {
      final x = _between(left.x, right.x, 0.5);
      if (x == left.x || x == right.x) return finish(RootStop.precision);
      final mid = sample(x);
      if (mid == null) return finish(RootStop.invalidValue);
      if (mid.y == 0) {
        best = mid;
        return finish(RootStop.sampledZero);
      }
      if (mid.y.sign == left.y.sign) {
        left = mid;
      } else {
        right = mid;
      }
      best = left.y.abs() < right.y.abs() ? left : right;
    } else {
      // Minimize |f| around a same-sign local extremum.
      final a = sample(_between(left.x, best.x, 0.5));
      final b = sample(_between(best.x, right.x, 0.5));
      if (a == null || b == null) return finish(RootStop.invalidValue);
      if (a.y.abs() < best.y.abs() && a.y.abs() <= b.y.abs()) {
        right = best;
        best = a;
      } else if (b.y.abs() < best.y.abs()) {
        left = best;
        best = b;
      } else {
        if (a.x == left.x && b.x == right.x) return finish(RootStop.precision);
        left = a;
        right = b;
      }
    }
  }
  return finish(RootStop.iterationLimit);
}
