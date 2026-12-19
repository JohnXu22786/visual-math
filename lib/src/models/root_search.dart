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
  zeroInterval,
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

  /// Non-finite or throwing probes, including those found during refinement.
  final Set<double> invalidSamples;
  bool get skippedInvalid => invalidSamples.isNotEmpty;

  const RootSearchResult._(
    this.status, [
    this.candidates = const [],
    this.invalidSamples = const {},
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

  final includeStart = entry.domainStartExpression?.trim().isNotEmpty == true
      ? entry.includeDomainStart
      : entry.includeDomainMin;
  final includeEnd = entry.domainEndExpression?.trim().isNotEmpty == true
      ? entry.includeDomainEnd
      : entry.includeDomainMax;
  return scanRoots(
    expression.evaluator,
    start,
    end,
    includeStart: start != entry.domainMin || includeStart,
    includeEnd: end != entry.domainMax || includeEnd,
  );
}

/// Shared refinement for explicit functions and pairwise differences.
RootSearchResult scanRoots(
  double Function(double) evaluate,
  double start,
  double end, {
  required bool includeStart,
  required bool includeEnd,
  int steps = 512,
  bool requireZeroAtTangency = false,
}) {
  final invalidSamples = <double>{};
  _Sample? sample(double x) {
    if ((x == start && !includeStart) || (x == end && !includeEnd)) {
      return null;
    }
    try {
      final y = evaluate(x);
      if (y.isFinite) return (x: x, y: y);
    } catch (_) {
      // A throwing evaluator breaks the bracket just like a non-finite value.
    }
    invalidSamples.add(x);
    return null;
  }

  final candidates = <RootCandidate>[];
  // sin(pi), for example, need not evaluate to exactly zero. Require
  // one-sided evidence on the included endpoint, never just a tiny value.
  void checkEndpoint(_Sample edge, _Sample neighbor) {
    // The outer cells have no third sample to bracket a local minimum.
    if (requireZeroAtTangency && edge.y.abs() <= neighbor.y.abs()) {
      final count = candidates.length;
      final candidate = _refine(
        edge.x < neighbor.x ? edge : neighbor,
        edge.x < neighbor.x ? neighbor : edge,
        sample,
        center: edge,
        crossings: candidates,
      );
      if (candidates.length != count ||
          candidate.x != edge.x && candidate.residual <= edge.y.abs() * 0.01) {
        candidates.add(candidate);
        return;
      }
    }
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
  for (var i = 0; i <= steps; i++) {
    final x = i == 0
        ? start
        : i == steps
        ? end
        : (end - start).isFinite
        ? start + (end - start) * (i / steps)
        : _between(start, end, i / steps);
    if (previous?.x == x) continue;
    final current = sample(x);
    if (current != null) {
      anyFinite = true;
      // A sampled zero may share a cell with a second crossing.
      if (requireZeroAtTangency &&
          previous != null &&
          (previous.y == 0) != (current.y == 0)) {
        final edge = previous.y == 0 ? previous : current;
        final other = previous.y == 0 ? current : previous;
        final near = sample(edge.x + (other.x - edge.x) * 1e-8);
        if (near != null && near.y.sign * other.y.sign < 0) {
          candidates.add(
            _refine(
              edge == previous ? near : previous,
              edge == previous ? current : near,
              sample,
            ),
          );
        }
      }
      if (current.y == 0) {
        // Coalesce flat zero runs, but keep adjacent isolated roots.
        if (previous == null ||
            previous.y != 0 ||
            sample(_between(previous.x, current.x, 0.5))?.y != 0) {
          candidates.add(RootCandidate._(x, x, x, 0, RootStop.sampledZero));
        } else {
          // Underflow and flat zero segments cannot isolate a root.
          final run = candidates.removeLast();
          candidates.add(
            RootCandidate._(
              run.lower,
              x,
              x.abs() < run.x.abs() ? x : run.x,
              0,
              RootStop.zeroInterval,
            ),
          );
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
          final count = candidates.length;
          final result = _refine(
            before,
            current,
            sample,
            center: previous,
            crossings: requireZeroAtTangency ? candidates : null,
          );
          // Most local minima of |f| have no evidence of a root.
          if (candidates.length != count ||
              (requireZeroAtTangency || result.residual <= 1e-9) &&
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
  // Even an isolated grid or refinement hit can come from underflow.
  // Probe at the requested numerical resolution before trusting it.
  for (var i = 0; i < candidates.length; i++) {
    final hit = candidates[i];
    if (hit.stop != RootStop.sampledZero) continue;
    final step = 1e-12 * math.max(1, hit.x.abs());
    final left = math.max(start, hit.x - step);
    final right = math.min(end, hit.x + step);
    bool zeroSegment(double other) {
      final mid = _between(hit.x, other, 0.5);
      return mid != other &&
          mid != hit.x &&
          sample(other)?.y == 0 &&
          sample(mid)?.y == 0;
    }

    final zeroLeft = zeroSegment(left);
    final zeroRight = zeroSegment(right);
    if (zeroLeft || zeroRight) {
      candidates[i] = RootCandidate._(
        zeroLeft ? left : hit.x,
        zeroRight ? right : hit.x,
        hit.x,
        0,
        RootStop.zeroInterval,
      );
    }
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
    Set.unmodifiable(invalidSamples),
  );
}

// Avoid overflowing the difference when the bounds have opposite signs.
double _between(double a, double b, double t) =>
    a.sign != b.sign ? a * (1 - t) + b * t : a + (b - a) * t;

RootCandidate _refine(
  _Sample left,
  _Sample right,
  _Sample? Function(double) sample, {
  _Sample? center,
  List<RootCandidate>? crossings,
}) {
  final lower = left.x;
  final upper = right.x;
  var best = center ?? (left.y.abs() < right.y.abs() ? left : right);
  final scale = math.max(left.y.abs(), right.y.abs());
  RootCandidate finish(RootStop stop) =>
      RootCandidate._(lower, upper, best.x, best.y.abs(), stop);

  for (var iteration = 0; iteration < 96; iteration++) {
    if (best.y == 0) {
      // A same-sign minimum search can land exactly on one of a pair.
      if (crossings != null) {
        for (final edge in [left, right]) {
          final near = sample(best.x + (edge.x - best.x) * 1e-8);
          if (near == null || near.y.sign * edge.y.sign >= 0) continue;
          final hit = finish(RootStop.sampledZero);
          if (edge.x < best.x) {
            crossings.add(_refine(left, near, sample));
            return hit;
          }
          crossings.add(hit);
          return _refine(near, right, sample);
        }
      }
      return finish(RootStop.sampledZero);
    }
    final width = right.x - left.x;
    // A narrow interval alone can also indicate a pole or jump. Require
    // absolute accuracy and substantial improvement over the sampled scale.
    if (crossings == null &&
        width <= 1e-12 * math.max(1, best.x.abs()) &&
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
      // An apparent tangency can enclose two crossings. Retain both
      // brackets as soon as either probe reaches the opposite sign.
      if (crossings != null) {
        for (final probe in [a, b]) {
          if (probe.y.sign * best.y.sign < 0) {
            crossings.add(
              _refine(best.x < probe.x ? best : left, probe, sample),
            );
            return _refine(probe, best.x > probe.x ? best : right, sample);
          }
        }
      }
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
