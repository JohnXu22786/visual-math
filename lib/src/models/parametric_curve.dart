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
  final double Function(Map<String, num>) x;
  final double Function(Map<String, num>) y;

  _ParametricCurve(String xSource, String ySource, Set<String> names)
    : x = MathExpressionParser.parse(
        xSource,
        variables: {'t', ...names},
        requireFinite: true,
      ),
      y = MathExpressionParser.parse(
        ySource,
        variables: {'t', ...names},
        requireFinite: true,
      );

  List<List<_Sample>> sample(
    Map<String, double> bindings,
    double start,
    double end,
    int seeds,
    double tolerance,
    void Function(double, double, ParametricGap)? onGap,
  ) {
    final values = {...bindings};
    final uncertain = <double>{};
    _Sample? at(double t) {
      values['t'] = t;
      try {
        final px = x(values), py = y(values);
        if (px.isFinite && py.isFinite) return {'t': t, 'x': px, 'y': py};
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
          for (final axis in const ['x', 'y']) {
            final estimate = p[axis]! * (1 - fraction) + q[axis]! * fraction;
            if ((probe[axis]! - estimate).abs() > tolerance) return false;
          }
          return true;
        }

        const fraction = 0.3819660112501051;
        final probe = a + (b - a) * fraction;
        if (nearChord(m, 0.5)) {
          // Preserve the actual failing probe through both child intervals.
          split = probe;
          m = at(split);
          if (nearChord(m, fraction)) {
            if (line.isEmpty) {
              line = [p];
              lines.add(line);
            }
            line.add(q);
            return;
          }
        }
      }
      // Cap work independently per seed so a pole can't starve later runs.
      // Drop unresolved edges instead of connecting across a possible jump.
      if (depth == 16 || --remaining < 0 || split <= a || split >= b) {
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
      remaining = 128;
      final b = i == seeds ? end : start + (end - start) * (i / seeds);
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
