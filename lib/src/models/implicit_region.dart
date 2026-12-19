import 'dart:math' as math;
import 'dart:ui';

import 'formula_entry.dart';
import 'math_expression.dart';
import 'math_expression_parser.dart';

enum Membership { inside, outside, undefined, uncertain }

class RegionCondition {
  final FormulaEntry formula;
  final String relation;

  RegionCondition(FormulaEntry entry, this.relation)
    : formula = entry.resolveDomainBounds();

  bool get leftClosed =>
      formula.domainStartExpression?.trim().isNotEmpty == true
      ? formula.includeDomainStart
      : formula.includeDomainMin;
  bool get rightClosed => formula.domainEndExpression?.trim().isNotEmpty == true
      ? formula.includeDomainEnd
      : formula.includeDomainMax;

  late final _sides = _compile();
  late final domainError = _checkDomain();

  // The ordinary plot accepts finite final values. Recheck the selected
  // endpoints once with the same intermediate checks as the predicate.
  Membership? _checkDomain() {
    if (!formula.isValid || formula.hasInvalidDomain)
      return Membership.undefined;
    final values = {
      ...formula.parsed!.parameterValues,
      ...formula.parameterValues,
    };
    for (final source in [
      formula.domainStartExpression?.trim().isNotEmpty == true
          ? formula.domainStartExpression!
          : formula.domainMinExpression,
      formula.domainEndExpression?.trim().isNotEmpty == true
          ? formula.domainEndExpression!
          : formula.domainMaxExpression,
    ]) {
      if (source.trim().isEmpty) continue;
      final bound = MathExpression.fromInput(source, parameterValues: values);
      try {
        MathExpressionParser.parse(
          bound.normalizedExpression,
          variables: bound.parameters,
          checked: true,
        )(bound.parameterValues);
      } on UncertainEvaluation {
        return Membership.uncertain;
      } catch (_) {
        return Membership.undefined;
      }
    }
    return null;
  }

  (double, double) Function(Offset) _compile() {
    final parsed = formula.parsed!;
    final parts = parsed.normalizedExpression.split('=');
    final implicit = parsed.implicitEvaluator != null;
    final values = <String, num>{
      ...parsed.parameterValues,
      ...formula.parameterValues,
    };
    // Compare the two sides directly to avoid overflow or absorption
    // caused by forming a residual just to determine its sign.
    double Function(Map<String, num>) side(String source) =>
        MathExpressionParser.parse(
          source,
          variables: [
            'x',
            if (implicit) 'y',
            ...parsed.parameters,
            if (implicit) ...formula.parameterValues.keys,
          ],
          checked: true,
        );
    final left = implicit ? side(parts.first) : null;
    final right = side(parts.last);
    return (point) {
      values['x'] = point.dx;
      if (implicit) values['y'] = point.dy;
      return (left?.call(values) ?? point.dy, right(values));
    };
  }

  /// The contour sampler has already refined this candidate. At a regular
  /// zero such as cos(π/2), its sign can be uncertain at the refined point
  /// even though nearby samples are well defined on both sides.
  bool canDraw(Offset p) {
    if (domainError != null) return false;
    final state = at(p, contour: true);
    if (state != Membership.uncertain) return state != Membership.undefined;
    bool resolved(Offset q) {
      final value = at(q);
      return value == Membership.inside || value == Membership.outside;
    }

    for (final delta in [
      Offset(math.max(1, p.dx.abs()) * 1e-8, 0),
      Offset(0, math.max(1, p.dy.abs()) * 1e-8),
    ]) {
      if (resolved(p - delta) && resolved(p + delta)) return true;
    }
    return false;
  }

  Membership at(Offset p, {bool contour = false}) {
    if (domainError case final error?) return error;
    final a = formula.domainMin, b = formula.domainMax;
    if ((a != null && (p.dx < a || (p.dx == a && !leftClosed))) ||
        (b != null && (p.dx > b || (p.dx == b && !rightClosed)))) {
      return Membership.outside;
    }
    try {
      final (left, right) = _sides(p);
      final inside = switch (relation) {
        '<' => left < right,
        '≤' => left <= right,
        '>' => left > right,
        '≥' => left >= right,
        _ => throw ArgumentError.value(relation),
      };
      return inside ? Membership.inside : Membership.outside;
    } on UncertainEvaluation catch (error) {
      if (contour && !error.nearZero) return Membership.undefined;
      return Membership.uncertain;
    } catch (_) {
      return Membership.undefined;
    }
  }
}

class ImplicitRegion {
  final Rect bounds;
  final List<RegionCondition> conditions;
  final bool union;

  ImplicitRegion(
    this.bounds,
    Map<FormulaEntry, String> rules, {
    this.union = false,
  }) : conditions = [
         for (final rule in rules.entries)
           RegionCondition(rule.key, rule.value),
       ];

  /// Closed view rectangle. A defined true disjunct or false conjunct
  /// determines the result even if a different expression is undefined.
  Membership at(Offset p) {
    if (!p.isFinite ||
        !bounds.isFinite ||
        bounds.isEmpty ||
        conditions.isEmpty) {
      return Membership.undefined;
    }
    if (p.dx < bounds.left ||
        p.dx > bounds.right ||
        p.dy < bounds.top ||
        p.dy > bounds.bottom)
      return Membership.outside;
    final decisive = union ? Membership.inside : Membership.outside;
    var unknown = false, uncertain = false;
    for (final condition in conditions) {
      final state = condition.at(p);
      if (state == decisive) return state;
      if (state == Membership.undefined) unknown = true;
      if (state == Membership.uncertain) uncertain = true;
    }
    if (unknown) return Membership.undefined;
    if (uncertain) return Membership.uncertain;
    return union ? Membership.outside : Membership.inside;
  }

  RegionGrid sample() {
    const n = 96;
    final dx = bounds.width / n, dy = bounds.height / n;
    final grid = RegionGrid(math.max(dx, dy));
    if (!bounds.isFinite || !grid.step.isFinite || dx <= 0 || dy <= 0) {
      return grid..undefined = true;
    }
    // Split at domain limits so even a narrow domain cannot paint beyond them.
    final limits = {
      for (final c in conditions) ...[c.formula.domainMin, c.formula.domainMax],
    }.whereType<double>().toSet();
    final xs = {
      bounds.left,
      bounds.right,
      for (var i = 1; i < n; i++) bounds.left + dx * i,
      for (final x in limits)
        if (x > bounds.left && x < bounds.right) x,
    }.toList()..sort();
    final ys = [
      bounds.top,
      for (var i = 1; i < n; i++) bounds.top + dy * i,
      bounds.bottom,
    ];
    final filled = <int>{};
    bool contains(Offset p) {
      final state = at(p);
      if (state == Membership.undefined) grid.undefined = true;
      if (state == Membership.uncertain) grid.uncertain = true;
      return state == Membership.inside;
    }

    for (var x = 0; x < xs.length - 1; x++) {
      for (var y = 0; y < n; y++) {
        final cell = Rect.fromLTRB(xs[x], ys[y], xs[x + 1], ys[y + 1]);
        if (cell.isEmpty || !contains(cell.center)) continue;
        filled.add(x * n + y);
        grid.cells.add(cell);
      }
    }

    // Four-neighbour flood fill. Test shared faces separately so an open
    // seam or an undefined line on the grid can disconnect two filled cells.
    final pending = {...filled};
    while (pending.isNotEmpty) {
      grid.components++;
      final stack = [pending.first];
      pending.remove(stack.first);
      while (stack.isNotEmpty) {
        final id = stack.removeLast(), x = id ~/ n, y = id % n;
        final cell = Rect.fromLTRB(xs[x], ys[y], xs[x + 1], ys[y + 1]);
        void visit(int next, bool limit, Offset a, Offset b) {
          if (limit) grid.clipped = true;
          if (!contains(a + (b - a) / 2) || limit || !filled.contains(next)) {
            grid.edges.add((a, b));
            if (a.dx == b.dx && limits.contains(a.dx)) {
              final state = at(a + (b - a) / 2);
              if (state == Membership.inside || state == Membership.outside) {
                grid.domainEdges.add((a, b, state == Membership.inside));
              }
            }
          } else if (pending.remove(next)) {
            stack.add(next);
          }
        }

        visit(id - n, x == 0, cell.topLeft, cell.bottomLeft);
        visit(id + n, x == xs.length - 2, cell.topRight, cell.bottomRight);
        visit(id - 1, y == 0, cell.topLeft, cell.topRight);
        visit(id + 1, y == n - 1, cell.bottomLeft, cell.bottomRight);
      }
    }
    return grid;
  }
}

/// Exposed cell edges approximate the clipped Boolean boundary. Neither
/// cell membership nor connectivity certifies a symbolic result.
class RegionGrid {
  final double step;
  final cells = <Rect>[];
  final edges = <(Offset, Offset)>[];
  final domainEdges = <(Offset, Offset, bool)>{};
  int components = 0;
  bool clipped = false;
  bool undefined = false;
  bool uncertain = false;

  RegionGrid(this.step);
}
