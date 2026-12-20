import 'dart:math' as math;

import 'formula_entry.dart';
import 'math_expression.dart';
import 'math_expression_parser.dart';
import 'root_search.dart';

enum IntervalStatus {
  estimated,
  invalidInterval,
  invalidExpression,
  invalidDomain,
  insufficient,
}

/// Signs of f, f′ and f″ on the interior, from finite differences.
/// Zero denotes a numerically flat signal, not proof of equality.
typedef PropertyInterval = ({
  double lower,
  double upper,
  bool includeLower,
  bool includeUpper,
  int sign,
  int slope,
  int curvature,
});

/// Sampled properties restricted to the intersection with the plot domain.
class IntervalAnalysis {
  final IntervalStatus status;
  final List<PropertyInterval> intervals;
  final List<double> inflections;

  /// Nominal spatial resolution, not a rigorous bound on undetected features.
  final double step;
  final bool discontinuous;
  final bool uncertain;
  final bool unconverged;

  const IntervalAnalysis._(
    this.status, {
    this.intervals = const [],
    this.inflections = const [],
    this.step = 0,
    this.discontinuous = false,
    this.uncertain = false,
    this.unconverged = false,
  });
}

/// Classify sampled subintervals. A zero is excluded from strict sign
/// intervals, even when the graph only touches the axis.
IntervalAnalysis analyzeIntervals(
  FormulaEntry formula,
  double lower,
  double upper,
) {
  final roots = findRoots(formula, lower, upper);
  switch (roots.status) {
    case RootSearchStatus.invalidInterval:
      return const IntervalAnalysis._(IntervalStatus.invalidInterval);
    case RootSearchStatus.invalidDomain:
      return const IntervalAnalysis._(IntervalStatus.invalidDomain);
    case RootSearchStatus.invalidExpression:
      return const IntervalAnalysis._(IntervalStatus.invalidExpression);
    default:
      break;
  }
  final entry = formula.resolveDomainBounds();
  final start = math.max(lower, entry.domainMin ?? lower);
  final end = math.min(upper, entry.domainMax ?? upper);
  const count = 512;
  final step = (end - start) / count;
  if (!step.isFinite || start + step / 8 <= start || end - step / 8 >= end) {
    return const IntervalAnalysis._(IntervalStatus.insufficient);
  }
  final includeStart =
      start != entry.domainMin ||
      (entry.domainStartExpression?.trim().isNotEmpty == true
          ? entry.includeDomainStart
          : entry.includeDomainMin);
  final includeEnd =
      end != entry.domainMax ||
      (entry.domainEndExpression?.trim().isNotEmpty == true
          ? entry.includeDomainEnd
          : entry.includeDomainMax);
  final expression = MathExpression.fromInput(
    entry.rawExpression,
    parameterValues: {
      ...?entry.parsed?.parameterValues,
      ...entry.parameterValues,
    },
  );
  // Check intermediate operations too. A finite outer result can hide
  // a domain hole, for example when dividing by an infinite reciprocal.
  var uncertain = false;
  final evaluate = MathExpressionParser.parse(
    expression.normalizedExpression,
    variables: ['x', ...expression.parameters],
    checked: true,
    allowApproximateZeros: true,
    onCancellation: (scale) {
      if (scale > 0) uncertain = true;
    },
  );
  var discontinuous = roots.skippedInvalid;
  var hasValidSample = false;
  double? value(double x) {
    if (x < start ||
        x > end ||
        x == start && !includeStart ||
        x == end && !includeEnd)
      return null;
    try {
      final y = evaluate({...expression.parameterValues, 'x': x});
      if (y.isFinite) {
        hasValidSample = true;
        return y;
      }
      discontinuous = true;
      return null;
    } on UncertainEvaluation {
      uncertain = true;
      return null;
    } catch (_) {
      discontinuous = true;
      return null;
    }
  }

  final zeros = {
    for (final r in roots.candidates)
      if (r.converged) r.x,
  };
  final boundaries = {start, end, ...zeros, ...roots.invalidSamples};
  for (var i = 1; i < count; i++) {
    final x = start + i * step;
    final resolution = math.max(step * 1e-10, x.abs() * 2e-15);
    if (zeros.any((z) => (z - x).abs() <= resolution)) continue;
    // Opposite bounds can round a removable hole to a finite neighbor.
    // Preserve failed probes without adding nearly identical grid cuts.
    if (start < 0 && end > 0) {
      final weighted = start * (1 - i / count) + end * (i / count);
      if (weighted != x && value(weighted) == null) boundaries.add(weighted);
    }
    boundaries.add(x);
  }
  final cuts = boundaries.toList()..sort();
  final intervals = <PropertyInterval>[];

  final inflections = <double>[];
  var refinements = 0;
  for (var i = 1; i < cuts.length; i++) {
    final a = cuts[i - 1], b = cuts[i];
    final h = (b - a) / 8;
    if (a + h <= a || b - h >= b) {
      uncertain = true;
      continue;
    }
    final xs = [for (var j = 1; j < 8; j++) a + j * h];
    final ys = <double>[];
    for (final x in xs) {
      final y = value(x);
      if (y == null) break;
      ys.add(y);
    }
    if (ys.length != 7) continue;
    final left = value(a), right = value(b);
    final scale = ys.map((y) => y.abs()).reduce(math.max);
    // Allow a few rounding units per subtraction. When adjacent
    // differences are too small, also compare the full six-substep span.
    final tolerance = scale * 5e-16;
    final curvatureTolerance = 2 * tolerance;
    // Normalize each increment to its nominal span. Rounded probe
    // coordinates need not be equally spaced, even for a straight line.
    double increment(int from, int to) =>
        (ys[to] - ys[from]) * ((to - from) * h / (xs[to] - xs[from]));
    final differences = [
      for (var j = 1; j < ys.length; j++) increment(j - 1, j),
    ];
    final changes = [
      for (var j = 1; j < differences.length; j++)
        differences[j] - differences[j - 1],
    ];
    final peak = differences.map((d) => d.abs()).reduce(math.max);
    if (!peak.isFinite || changes.any((d) => !d.isFinite)) {
      uncertain = true;
      continue;
    }
    double? sampledZero;
    if (ys.where((y) => y == 0).length == 1) {
      sampledZero = xs[ys.indexOf(0)];
    }
    // A genuine jump retains most of its height under subdivision.
    // Subdivide both sides of a nonlinear increment. A jump against
    // the overall trend may be hiding in the smaller half.
    var signConflict = false;
    var rises = false, falls = false;
    bool jump(
      double x,
      double y,
      double nextX,
      double nextY, [
      int depth = 0,
      double? previousMismatch,
    ]) {
      final midX = x + (nextX - x) / 2;
      if (midX == x || midX == nextX) return false;
      final mid = value(midX);
      if (mid == null) return true;
      if (mid == 0 && y != 0 && nextY != 0) sampledZero = midX;
      if (mid != 0 && mid.sign != ys[3].sign) signConflict = true;
      rises |= mid - y > tolerance || nextY - mid > tolerance;
      falls |= y - mid > tolerance || mid - nextY > tolerance;
      final l = (mid - y).abs(), r = (nextY - mid).abs();
      final peakHalf = math.max(l, r);
      final ratio = (midX - x) / (nextX - midX);
      final mismatch = ((mid - y) - (nextY - mid) * ratio).abs();
      // Smooth second differences shrink under subdivision. A jump
      // survives even when its height is small compared with the slope.
      if (mismatch <= tolerance * 2) return false;
      if (previousMismatch != null &&
          mismatch < previousMismatch * 0.5 &&
          mismatch <= peakHalf * 0.05) {
        return false;
      }
      if (depth >= 5) return mismatch >= previousMismatch! * 0.8;
      return jump(x, y, midX, mid, depth + 1, mismatch) ||
          jump(midX, mid, nextX, nextY, depth + 1, mismatch);
    }

    if ((left != null && jump(a, left, xs.first, ys.first)) ||
        (right != null && jump(xs.last, ys.last, b, right)) ||
        differences.asMap().keys.any(
          (j) => jump(xs[j], ys[j], xs[j + 1], ys[j + 1]),
        )) {
      discontinuous = true;
      uncertain = true;
      continue;
    }
    final hit = sampledZero;
    if (hit != null && hit > a && hit < b) {
      if (refinements >= count) {
        uncertain = true;
        continue;
      }
      zeros.add(hit);
      cuts.insert(i, hit);
      refinements++;
      i--;
      continue;
    }
    if (signConflict) {
      uncertain = true;
      continue;
    }
    // Differences live half a substep between probes. Interpolate a
    // single sign transition and resample both sides before labeling it.
    double? crossing(List<double> samples, double offset, double tolerance) {
      if (samples.first.sign == samples.last.sign ||
          samples.first.abs() <= tolerance ||
          samples.last.abs() <= tolerance)
        return null;
      for (var j = 1; j < samples.length; j++) {
        final before = samples[j - 1], after = samples[j];
        if (before.sign != after.sign) {
          final fraction = before / (before - after);
          return a + (offset + j - 1 + fraction) * h;
        }
      }
      return null;
    }

    final slopes = [
      if (left != null) ys.first - left,
      ...differences,
      if (right != null) right - ys.last,
    ];
    final turn = crossing(slopes, left == null ? 1.5 : 0.5, tolerance);
    final bend = crossing(changes, 2, curvatureTolerance);
    if (turn != null && bend != null) {
      // A pole or a rapid oscillation can reverse both within one cell.
      discontinuous = true;
      uncertain = true;
      continue;
    }
    final split = turn ?? bend;
    if (split != null &&
        split > a &&
        split < b &&
        b - a > step / 16 &&
        refinements < count) {
      cuts.insert(i, split);
      refinements++;
      i--;
      continue;
    }
    // An unresolved reversal in any finer probe contradicts monotonicity
    // even if the endpoints and coarser differences agree.
    if (rises && falls) {
      uncertain = true;
      continue;
    }
    int classify(List<double> samples, double tolerance, double wide) {
      final up = samples.any((d) => d > tolerance);
      final down = samples.any((d) => d < -tolerance);
      if (up && down) {
        uncertain = true;
        return 0;
      }
      if (!up && !down && wide.isFinite && wide.abs() > tolerance)
        return wide.sign.toInt();
      return up
          ? 1
          : down
          ? -1
          : 0;
    }

    final sign = ys[3].sign.toInt();
    if (ys.any((y) => y.sign != sign) ||
        roots.candidates.any(
          (r) =>
              !r.converged &&
              r.stop != RootStop.zeroInterval &&
              r.lower < b &&
              r.upper > a,
        )) {
      discontinuous = true;
      uncertain = true;
      continue;
    }
    final slope = classify(differences, tolerance, ys.last - ys.first);
    final curvature = classify(
      changes,
      curvatureTolerance,
      increment(3, 6) - increment(0, 3),
    );
    if (slope == 0 && peak > tolerance) {
      // An unresolved turn may instead be a singularity (even-order pole).
      if (changes.any((d) => d > tolerance) &&
          changes.any((d) => d < -tolerance)) {
        discontinuous = true;
      }
      continue;
    }
    // Checked trigonometric zeros can have a large absolute residual
    // in the unchecked root search when the function is scaled.
    if (sign != 0) {
      if (left == 0) zeros.add(a);
      if (right == 0) zeros.add(b);
    }
    final previous = intervals.lastOrNull;
    final adjacent = previous != null && previous.upper == a && left != null;
    if (adjacent &&
        previous.curvature * curvature < 0 &&
        previous.slope == slope) {
      inflections.add(a);
    }
    final merge =
        adjacent &&
        !zeros.contains(a) &&
        previous.sign == sign &&
        previous.slope == slope &&
        previous.curvature == curvature;
    if (merge) intervals.removeLast();
    intervals.add((
      lower: merge ? previous.lower : a,
      upper: b,
      includeLower: merge
          ? previous.includeLower
          : a == start && left != null && !zeros.contains(a),
      includeUpper: b == end && right != null && !zeros.contains(b),
      sign: sign,
      slope: slope,
      curvature: curvature,
    ));
  }
  // An unchecked root scan can miss a division by zero hidden inside
  // another operation. Numerical uncertainty alone cannot rule out a domain.
  if (!hasValidSample && discontinuous && !uncertain) {
    return const IntervalAnalysis._(IntervalStatus.invalidDomain);
  }
  if (intervals.length > count ~/ 4) uncertain = true;
  return IntervalAnalysis._(
    intervals.isEmpty ? IntervalStatus.insufficient : IntervalStatus.estimated,
    intervals: List.unmodifiable(intervals),
    inflections: List.unmodifiable(inflections),
    step: step,
    discontinuous: discontinuous,
    uncertain: uncertain,
    unconverged: roots.status == RootSearchStatus.unconverged,
  );
}
