import 'dart:math' as math;

import 'formula_entry.dart';
import 'math_expression.dart';
import 'math_expression_parser.dart';
import 'root_search.dart';

typedef XInterval = (double, bool, double, bool);
typedef Sample = (double, double);

class InequalityResult {
  final List<XInterval> intervals = [];
  final List<XInterval> uncertainRanges = [];
  final List<List<Sample>> branches = [];
  XInterval? domain;
  bool invalidDomain = true;
  bool uncertain = false;
  double? residual;
  double step = 0;
}

/// Estimates visible x intervals, or continuous pieces of the boundary y=f(x).
/// The grid is finite. Even a small residual cannot certify completeness.
InequalityResult sampleInequality(
  FormulaEntry f,
  String relation,
  double lower,
  double upper, {
  FormulaEntry? g,
  bool plane = false,
}) {
  final result = InequalityResult();
  var start = lower, end = upper;
  final entries = [
    f.resolveDomainBounds(),
    if (g != null) g.resolveDomainBounds(),
  ];
  for (final e in entries) {
    if (e.hasInvalidDomain || !e.isValid) return result;
    start = math.max(start, e.domainMin ?? start);
    end = math.min(end, e.domainMax ?? end);
  }
  final leftClosed = entries.every(
    (e) =>
        start != e.domainMin ||
        (e.domainStartExpression?.trim().isNotEmpty == true
            ? e.includeDomainStart
            : e.includeDomainMin),
  );
  final rightClosed = entries.every(
    (e) =>
        end != e.domainMax ||
        (e.domainEndExpression?.trim().isNotEmpty == true
            ? e.includeDomainEnd
            : e.includeDomainMax),
  );
  if (start > end || (start == end && !(leftClosed && rightClosed)))
    return result;
  result.domain = (start, leftClosed, end, rightClosed);
  // Keep the plotted boundary coordinate but approach excluded ends
  // from inside the domain, so an external jump cannot remove a cell.
  double inside(double edge, double other) {
    var near = other;
    for (var i = 0; i < 80; i++) {
      final mid = edge + (near - edge) / 2;
      if (mid == edge || mid == near) break;
      near = mid;
    }
    return near;
  }

  final first = leftClosed ? start : inside(start, end);
  final last = rightClosed ? end : inside(end, start);
  if (first > last) return result;
  double probe(double x) => x == start
      ? first
      : x == end
      ? last
      : x;
  double evaluate(double x) =>
      f.parsed!.evaluator(probe(x)) - (g?.parsed!.evaluator(probe(x)) ?? 0);
  const steps = 512;
  result.step = (end - start) / steps;
  final cache = <double, double?>{};
  double? value(double x) => cache.putIfAbsent(x, () {
    try {
      final y = evaluate(x);
      if (y.isFinite) return y;
    } catch (_) {
      // Treat evaluation failures as holes.
    }
    result.uncertain = true;
    return null;
  });
  final nodes = <double>{
    start,
    end,
    for (var i = 1; i < steps; i++) start + (end - start) * (i / steps),
  };
  final roots = <double>{};
  final gaps = <RootCandidate>[];
  final uncertainEnds = <double>{};
  bool included(double x) =>
      (x != start || leftClosed) && (x != end || rightClosed);
  final expression = f.parsed!;
  final reference = g?.parsed;
  final source = reference == null
      ? expression.normalizedExpression
      : '(${expression.normalizedExpression})-(${reference.normalizedExpression})';
  final variables = {'x', ...expression.parameters, ...?reference?.parameters};
  final bindings = {
    ...expression.parameterValues,
    ...?reference?.parameterValues,
  };
  final sharedBindings = expression.parameterValues.entries.every(
    (entry) => bindings[entry.key] == entry.value,
  );
  late final factors =
      MathExpressionParser.touchingRootFactors(source, variables: variables)
          .map(
            (factor) =>
                MathExpression.fromInput(factor, parameterValues: bindings),
          )
          .where((e) => e.isValid)
          .toList();
  final knownZero =
      !plane &&
      sharedBindings &&
      (f.rawExpression == g?.rawExpression ||
          MathExpressionParser.isIdenticallyZeroAfterSubstitution(
            source,
            variables: variables,
            substitutions: bindings,
            intervals: {'x': (start, end)},
          ));
  if (!plane && !knownZero && start < end) {
    final search = scanRoots(
      (x) => value(x) ?? double.nan,
      // Refine midpoint hits too, including tangencies in the outer cells.
      start,
      end,
      // Probe excluded ends for one-sided bracketing only. Membership
      // is always checked separately, including at refined roots.
      steps: steps * 2,
      includeStart: true,
      includeEnd: true,
      requireZeroAtTangency: true,
    );
    result.uncertain =
        search.skippedInvalid || search.status == RootSearchStatus.unconverged;
    double rootX(RootCandidate hit) =>
        hit.residual > 0 &&
            hit.x.abs() <= 1e-12 &&
            hit.lower <= 0 &&
            hit.upper >= 0 &&
            value(0) == 0
        ? 0.0
        : hit.x;
    for (final hit in search.candidates) {
      if (hit.stop == RootStop.endpointResidual) {
        result.uncertain = true;
        uncertainEnds.add(hit.x);
        if (included(hit.x))
          result.uncertainRanges.add((hit.x, true, hit.x, true));
      } else if (hit.converged) {
        final x = rootX(hit);
        // A tiny residual next to a confirmed hole cannot establish
        // equality (for example x²/x at zero).
        if (hit.residual > 0 &&
            cache.entries.any(
              (sample) =>
                  sample.value == null &&
                  sample.key >= hit.lower &&
                  sample.key <= hit.upper &&
                  (sample.key - x).abs() <= 1e-12 * math.max(1, x.abs()),
            )) {
          result.uncertain = true;
          continue;
        }
        roots.add(x);
        nodes.add(x);
        result.residual = math.max(result.residual ?? 0.0, hit.residual);
      } else if (hit.stop == RootStop.zeroInterval) {
        // A run of floating-point zeros can be caused by underflow.
        gaps.add(hit);
        nodes.addAll([hit.lower, hit.upper]);
        result.uncertainRanges.add((
          hit.lower,
          included(hit.lower),
          hit.upper,
          included(hit.upper),
        ));
      } else {
        final a = value(hit.lower), b = value(hit.upper);
        // A continuous factor changing sign verifies a touching zero
        // even when the closest representable sample misses it.
        if (a != null &&
            b != null &&
            a.sign == b.sign &&
            sharedBindings &&
            hit.stop != RootStop.invalidValue &&
            factors.any((factor) {
              try {
                final l = factor.evaluator(hit.lower),
                    r = factor.evaluator(hit.upper);
                return l.isFinite && r.isFinite && l.sign * r.sign < 0;
              } catch (_) {
                return false;
              }
            })) {
          final x = rootX(hit);
          nodes.add(x);
          roots.add(x);
          result.residual = math.max(result.residual ?? 0.0, value(x)!.abs());
          continue;
        }
        // A tangency at an unrepresentable x (for instance sin(x)^2
        // at π) may stop at roundoff. Don't join through that bracket.
        if (a == null ||
            b == null ||
            a.sign != b.sign ||
            hit.stop == RootStop.invalidValue ||
            hit.residual <= 2.22e-16 * math.max(a.abs(), b.abs())) {
          gaps.add(hit);
          nodes.addAll([hit.lower, hit.upper]);
        }
      }
    }
  }
  // Refinement may find a hole even when its root candidate is rejected.
  nodes.addAll(cache.keys.where((x) => cache[x] == null));
  // A narrow valid island can have only a midpoint sample. Keep that
  // evidence even when a neighboring grid node is outside the domain.
  final grid = nodes.toList()..sort();
  for (var i = 1; i < grid.length; i++) {
    final a = grid[i - 1], b = grid[i];
    if (value(a) != null && value(b) != null) continue;
    final mid = a + (b - a) / 2;
    if (value(mid) != null) nodes.add(mid);
  }
  final xs = nodes.toList()..sort();
  bool matches(double y) => switch (relation) {
    '>' => y > 0,
    '<' => y < 0,
    '≥' => y >= 0,
    _ => y <= 0,
  };
  bool unresolvedZero(double x, double y) =>
      y == 0 && result.uncertainRanges.any((p) => x >= p.$1 && x <= p.$3);
  bool accepted(double x, double y) =>
      !uncertainEnds.contains(x) &&
      !unresolvedZero(x, y) &&
      included(x) &&
      matches(roots.contains(x) ? 0 : y);
  void add(XInterval next) {
    final previous = result.intervals.lastOrNull;
    if (previous != null &&
        previous.$3 == next.$1 &&
        (previous.$4 || next.$2)) {
      result.intervals.last = (previous.$1, previous.$2, next.$3, next.$4);
    } else {
      result.intervals.add(next);
    }
  }

  for (var i = 0; i < xs.length; i++) {
    final x = xs[i], y = value(x);
    if (y == null) continue;
    if (included(x)) result.invalidDomain = false;
    if (plane && included(x) && result.branches.lastOrNull?.last.$1 != x) {
      result.branches.add([(x, y)]);
    }
    if (!plane &&
        accepted(x, y) &&
        !gaps.any((gap) => x > gap.lower && x < gap.upper))
      add((x, true, x, true));
    if (i == xs.length - 1) break;
    final b = xs[i + 1], z = value(b);
    if (z == null || gaps.any((gap) => x >= gap.lower && b <= gap.upper))
      continue;
    final mid = x + (b - x) / 2;
    final m = value(mid);
    if (m == null) continue;
    // A large unresolved bend (especially across a pole) is not a line.
    final steep = _steep(y, m, z);
    final jump = steep && _persistentJump(x, y, b, z, value);
    // Subtraction may cancel a shared pole, but the original operands
    // still have to be defined on the comparison interval.
    bool broken(FormulaEntry entry) {
      try {
        final eval = entry.parsed!.evaluator;
        final l = eval(probe(x)), r = eval(probe(b));
        return _steep(l, eval(mid), r) && _persistentJump(x, l, b, r, eval);
      } catch (_) {
        return true;
      }
    }

    bool reversed(double at, double v) =>
        !roots.contains(at) && v != 0 && m != 0 && v.sign != m.sign;
    final missedCrossing = !plane && (reversed(x, y) || reversed(b, z));
    if (jump || missedCrossing || (g != null && entries.any(broken))) {
      result.uncertain = true;
      continue;
    }
    if (plane) {
      if (result.branches.lastOrNull?.last.$1 != x)
        result.branches.add([(x, y)]);
      if (steep) result.branches.last.add((mid, m));
      result.branches.last.add((b, z));
    } else if (m == 0 && !knownZero) {
      result.uncertain = true;
    } else if (matches(m)) {
      add((x, accepted(x, y), b, accepted(b, z)));
    }
  }
  return result;
}

bool _steep(double y, double m, double z) {
  final scale = math.max(y.abs(), z.abs());
  final bend = (m - (y / 2 + z / 2)).abs();
  return (z - y).abs() > scale * 0.5 ||
      bend > math.max(scale * 1e-12, (z - y).abs() * 0.01);
}

// Bisect the steeper half of a suspicious cell. Smooth extrema flatten
// with refinement, while a step or pole retains a large vertical change.
bool _persistentJump(
  double a,
  double y,
  double b,
  double z,
  double? Function(double) value,
) {
  var original = (z - y).abs();
  var change = original;
  var previous = original;
  var shrinking = true;
  var initialRate = 0.0;
  for (var i = 0; i < 8; i++) {
    final x = a + (b - a) / 2;
    final m = value(x);
    if (m == null || !m.isFinite) return true;
    if ((m - y).abs() > (z - m).abs()) {
      b = x;
      z = m;
    } else {
      a = x;
      y = m;
    }
    // A continuous fractional power can shrink slowly but regularly.
    final delta = (z - y).abs();
    if (i == 1) initialRate = 1 - delta / previous;
    if (i > 0 &&
        (delta >= previous || 1 - delta / previous < initialRate * 0.5))
      shrinking = false;
    previous = delta;
    if (i == 0) original = math.max(original, delta);
    if (i == 5) change = (z - y).abs();
  }
  return !shrinking && (z - y).abs() > math.min(change * 0.75, original * 0.5);
}
