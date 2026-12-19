part of 'math_expression.dart';

/// Separate only a top-level coordinate comma, preserving e.g. max(a,b).
(String, String)? _coordinatePair(String input) {
  if (!input.contains(',')) return null;
  final pair = input
      .replaceAll(r'\,', ' ')
      .replaceFirst(
        RegExp(r'^r\s*(?:\\left\s*)?\(\s*t\s*(?:\\right\s*)?\)\s*=\s*'),
        '',
      )
      .replaceFirst(RegExp(r'^\\left\s*\('), '(')
      .replaceFirst(RegExp(r'\\right\s*\)$'), ')');
  if (!pair.startsWith('(') || !pair.endsWith(')')) return null;
  var depth = 0;
  for (var i = 1; i < pair.length - 1; i++) {
    switch (pair[i]) {
      case '(' || '{':
        depth++;
      case ')' || '}':
        if (--depth < 0) return null;
      case ',' when depth == 0:
        return (pair.substring(1, i), pair.substring(i + 1, pair.length - 1));
    }
  }
  return null;
}

/// Why the adaptive sampler omitted a t interval.
enum ParametricGap { invalid, uncertain, unresolved }

typedef _Sample = Map<String, double>;

/// Compile once per set of slider bindings. Keep t local to the curve.
class _ParametricCurve {
  final String? relation;
  final bool degrees;
  late final _Sample Function(Map<String, double>) evaluate;

  _ParametricCurve.polar(this.relation, this.degrees, this.evaluate);

  _ParametricCurve(String xSource, String ySource, Set<String> names)
    : relation = null,
      degrees = false {
    double Function(Map<String, num>) compile(String source) =>
        MathExpressionParser.parse(
          source,
          variables: {'t', ...names},
          requireFinite: true,
        );
    final x = compile(xSource), y = compile(ySource);
    evaluate = (values) => {'t': values['t']!, 'x': x(values), 'y': y(values)};
  }

  List<List<_Sample>> sample(
    Map<String, double> bindings,
    double start,
    double end,
    int seeds,
    double tolerance,
    double clipRadius,
    void Function(double, double, ParametricGap)? onGap,
  ) {
    double? angularStep;
    if (relation != null) {
      // Keep sector edges short even for a zero radius or repeated turns.
      final turns = (end - start) / (degrees ? 360 : 2 * math.pi);
      if (turns > 4096) {
        onGap?.call(start, end, ParametricGap.unresolved);
        return [];
      }
      // Align long repetitions to the same rays. Otherwise a fixed total
      // seed count can create a distinct envelope query for every point.
      final perTurn = turns > 128 ? 32 : 64;
      final count = (turns * perTurn).ceil();
      if (turns > 64 && count >= seeds)
        angularStep = (degrees ? 360 : 2 * math.pi) / perTurn;
      seeds = math.max(seeds, count);
    }
    final values = {...bindings};
    final uncertain = <double>{};
    var evaluations = 0;
    _Sample? at(double t) {
      evaluations++;
      values['t'] = t;
      try {
        final point = evaluate(values);
        if (point['x']!.isFinite && point['y']!.isFinite) return point;
      } on UncertainEvaluation {
        uncertain.add(t);
      } catch (_) {
        // Domain errors such as non-integral factorials also break the path.
      }
      return null;
    }

    final lines = <List<_Sample>>[];
    var line = <_Sample>[];
    var remaining = 0;
    void refine(double a, _Sample? p, double b, _Sample? q, int depth) {
      if (a >= b) return;
      var split = a + (b - a) / 2;
      var m = at(split);
      ParametricGap reason() {
        if (uncertain.contains(a) ||
            uncertain.contains(b) ||
            uncertain.contains(split)) {
          return ParametricGap.uncertain;
        }
        return p == null || q == null || m == null
            ? ParametricGap.invalid
            : ParametricGap.unresolved;
      }

      if (p == null && q == null && m == null) {
        onGap?.call(a, b, reason());
        line = [];
        return;
      }
      // Probe away from the midpoint too, to catch symmetric inflections
      // and periodic curves that alias a uniformly spaced seed grid.
      if (p != null && q != null && m != null) {
        bool nearChord(_Sample? probe, double fraction) {
          if (probe == null) return false;
          if (relation != null && (q['theta']! - p['theta']!) > math.pi / 8)
            return false;
          // A region's visible radial extent saturates outside the viewport.
          if (relation != null &&
              relation != '=' &&
              clipRadius > 0 &&
              p['r']! > clipRadius &&
              q['r']! > clipRadius &&
              probe['r']! > clipRadius)
            return true;
          for (final axis in const ['x', 'y']) {
            final estimate = p[axis]! * (1 - fraction) + q[axis]! * fraction;
            if ((probe[axis]! - estimate).abs() > tolerance) return false;
          }
          return true;
        }

        const fraction = 0.3819660112501051;
        final probe = a + (b - a) * fraction;
        final midpoint = m;
        if (nearChord(m, 0.5)) {
          // Preserve the actual failing probe through both child intervals.
          split = probe;
          m = at(split);
          if (nearChord(m, fraction)) {
            if (line.isEmpty) {
              line = [p];
              lines.add(line);
            }
            // A clamped radial chord at the origin can hide the only
            // observed contact or change of sign in a whole interval.
            if (relation != null) {
              for (final sample in [m!, midpoint]) {
                final r = sample['r']!;
                final contact =
                    r.sign != p['r']!.sign && r.sign != q['r']!.sign;
                // Fitting still needs observed extrema outside the current viewport.
                final extremum =
                    r > clipRadius &&
                    (r > math.max(p['r']!, q['r']!) ||
                        r < math.min(p['r']!, q['r']!));
                if ((contact || extremum) &&
                    sample['t']! > line.last['t']! &&
                    sample['t']! < b)
                  line.add(sample);
              }
            }
            line.add(q);
            return;
          }
        }
      }
      // Cap work independently per seed so a pole can't starve later runs.
      // Drop unresolved edges instead of connecting across a possible jump.
      if (depth == 16 || --remaining < 0 || split <= a || split >= b) {
        // Two rejected edges can share a valid isolated polar sample.
        if (relation != null &&
            remaining >= 0 &&
            p != null &&
            a != start &&
            line.isEmpty)
          lines.add([p]);
        onGap?.call(a, b, reason());
        line = [];
        return;
      }
      refine(a, p, split, m, depth + 1);
      refine(split, m, b, q, depth + 1);
    }

    var a = start;
    final first = at(a);
    var p = first;
    for (var i = 1; i <= seeds; i++) {
      // Finish the current seed, then stop before a long or highly
      // curved interval can monopolize the UI thread. Retain the far end.
      if (relation != null && evaluations >= 131072) {
        onGap?.call(a, end, ParametricGap.unresolved);
        p = at(end);
        break;
      }
      remaining = 128;
      final b = i == seeds
          ? end
          : angularStep != null
          ? math.min(end, start + i * angularStep)
          : start + (end - start) * (i / seeds);
      final q = at(b);
      refine(a, p, b, q, 0);
      a = b;
      p = q;
    }
    // A jump can leave a finite boundary point without an accepted edge.
    if (first != null && (lines.isEmpty || lines.first.first['t'] != start)) {
      lines.insert(0, [first]);
    }
    if (p != null && (lines.isEmpty || lines.last.last['t'] != end)) {
      lines.add([p]);
    }
    return lines;
  }
}
