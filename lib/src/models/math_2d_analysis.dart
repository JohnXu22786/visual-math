part of 'math_2d_advanced.dart';

typedef _Fn = double Function(double);

/// Refine sign changes and isolated local minima of |f|. A sign change alone
/// does not prove a root (an asymptote can bracket one too).
List<double> _solutions(
  _Fn f,
  double lo,
  double hi, {
  bool extrema = false,
  double touchTolerance = 1e-13,
}) {
  if (!lo.isFinite || !hi.isFinite || lo >= hi) return [];
  const count = 1024;
  final step = (hi - lo) / count;
  final xs = [for (var i = 0; i <= count; i++) i == count ? hi : lo + i * step];
  final ys = xs.map(f).toList();
  final result = <double>[];
  void add(double x) {
    if (!extrema &&
        f(x) == 0 &&
        (f(x - step * 1e-4) == 0 || f(x + step * 1e-4) == 0))
      return;
    if (result.any((other) => (x - other).abs() <= step * 1e-6)) return;
    result.add(x);
  }

  void bracket(double l, double r, double a, double b) {
    if (!a.isFinite || !b.isFinite || a.sign == b.sign || a == 0 || b == 0)
      return;
    for (var k = 0; k < 60; k++) {
      final mid = (l + r) / 2, z = f(mid);
      if (!z.isFinite) return;
      if (z.sign == b.sign) {
        r = mid;
      } else {
        l = mid;
      }
    }
    final root = (l + r) / 2;
    if (f(root).abs() <= 1e-7 * math.max(a.abs(), b.abs())) add(root);
  }

  for (var i = 0; i <= count; i++) {
    final y = ys[i];
    if (!extrema && i > 0 && ys[i - 1].isFinite != y.isFinite) {
      var finite = y.isFinite ? xs[i] : xs[i - 1],
          invalid = y.isFinite ? xs[i - 1] : xs[i];
      for (var k = 0; k < 64; k++) {
        final mid = (finite + invalid) / 2;
        if (mid == finite || mid == invalid) break;
        if (f(mid).isFinite) {
          finite = mid;
        } else {
          invalid = mid;
        }
      }
      final boundary = f(finite);
      if (boundary == 0) add(finite);
      if (y.isFinite) {
        bracket(finite, xs[i], boundary, y);
      } else {
        bracket(xs[i - 1], finite, ys[i - 1], boundary);
      }
    }
    if (!y.isFinite) continue;
    if (!extrema &&
        y == 0 &&
        (i == 0 || ys[i - 1] != 0) &&
        (i == count || ys[i + 1] != 0))
      add(xs[i]);
    if (!extrema && i > 0) bracket(xs[i - 1], xs[i], ys[i - 1], y);
    if (i == 0 || i == count) continue;
    final a = ys[i - 1], b = ys[i + 1];
    if (!a.isFinite || !b.isFinite) continue;
    final minimum = y <= a && y < b, maximum = y >= a && y > b;
    if (!minimum && !maximum) continue;
    final sign = minimum ? 1 : -1;
    var l = xs[i - 1], r = xs[i + 1];
    for (var k = 0; k < 70; k++) {
      final u = (2 * l + r) / 3, v = (l + 2 * r) / 3;
      final fu = sign * f(u), fv = sign * f(v);
      if (fu <= fv) r = v;
      if (fu >= fv) l = u;
    }
    final x = (l + r) / 2, z = f(x);
    if (!z.isFinite) continue;
    if (extrema) {
      // Exclude discontinuities and one-sided unbounded peaks.
      var previous = (a - z).abs() + (b - z).abs();
      var shrinking = 0;
      for (var h = step * .8; h >= step * 1e-8; h *= .8) {
        final m = f(x - h), n = f(x + h);
        if (!m.isFinite ||
            !n.isFinite ||
            sign * (m - z) <= 0 ||
            sign * (n - z) <= 0)
          break;
        final gap = (m - z).abs() + (n - z).abs();
        if (gap >= previous) break;
        if (gap < .98 * previous) shrinking++;
        if (shrinking >= 3) {
          add(x);
          break;
        }
        previous = gap;
      }
    } else if (z.abs() <= touchTolerance * math.max(a.abs(), b.abs())) {
      add(x);
    } else if (a.sign == b.sign && a.sign != z.sign) {
      // A near tangency can cross twice inside a single sampling interval.
      bracket(xs[i - 1], x, a, z);
      bracket(x, xs[i + 1], z, b);
    }
  }
  return result..sort();
}

extension AdvancedAnalysis on AdvancedScene {
  double evaluate(_R r, double x) {
    final f = _formulas[r.payload['formulaKey']];
    if (f == null) return double.nan;
    final min = f.domainMin, max = f.domainMax;
    if (min != null &&
            (x < min ||
                x == min && (!f.includeDomainMin || !f.includeDomainStart)) ||
        max != null &&
            (x > max ||
                x == max && (!f.includeDomainMax || !f.includeDomainEnd)))
      return double.nan;
    try {
      return f.parsed!.evaluator(x);
    } on Exception {
      return double.nan;
    }
  }

  List<double> _roots(_Fn f, List<_R> inputs, {bool extrema = false}) {
    final search = inputs.firstWhere((r) => r.kind == 'function').parameters;
    var lo = search['left'] ?? left, hi = search['right'] ?? right;
    for (final input in inputs) {
      final entry = _formulas[input.payload['formulaKey']];
      lo = math.max(lo, entry?.domainMin ?? lo);
      hi = math.min(hi, entry?.domainMax ?? hi);
    }
    if (lo == hi && !extrema && f(lo) == 0) return [lo];
    if (lo < hi) {
      final inward = (hi - lo) * 1e-12;
      if (!f(lo).isFinite) lo += inward;
      if (!f(hi).isFinite) hi -= inward;
    }
    return _solutions(f, lo, hi, extrema: extrema);
  }

  AdvancedShape? _analysis(_T t, List<_R> inputs) {
    final first = inputs.first, last = inputs.last;
    if (t == _T.zero || t == _T.extremum) {
      double f(double x) => evaluate(first, x);
      return AdvancedShape(
        points: [
          for (final x in _roots(f, inputs, extrema: t == _T.extremum))
            _P(x, f(x)),
        ],
      );
    }
    if (inputs.length != 2 ||
        first.id == last.id &&
            first.payload['lineIndex'] == last.payload['lineIndex'])
      return null;
    if (t == _T.intersectionPoint) return _intersect(first, last);
    if (last.kind == 'function' && first.kind == 'point' && t == _T.tangent) {
      final x = _point(first).x, y = evaluate(last, x);
      if (!y.isFinite) return null;
      var h = 1e-4 * math.max(1.0, x.abs());
      double? previous;
      var diverging = 0;
      // Curvature creates unequal secants even at a smooth point.
      // Refine both sides, rejecting persistent jumps and cusps.
      for (var i = 0; i < 12; i++, h *= .25) {
        final l = (y - evaluate(last, x - h)) / h,
            r = (evaluate(last, x + h) - y) / h;
        if (!l.isFinite && !r.isFinite) continue;
        final both = l.isFinite && r.isFinite;
        final slope = both
            ? (l + r) / 2
            : l.isFinite
            ? l
            : r;
        final prior = previous;
        previous = slope;
        if (prior == null) continue;
        if (both && (l - r).abs() > 1e-5 * (1 + l.abs() + r.abs())) continue;
        // A vertical tangent has diverging slopes with a stable sign,
        // while the function increments approach zero (ratio below four).
        final ratio = slope / prior;
        diverging = ratio > 1.15 && ratio < 3.95 ? diverging + 1 : 0;
        if (diverging >= 6) return _line(_P(x, y), const _P(0, 1));
        if (diverging > 0) continue;
        if ((prior - slope).abs() <= 1e-5 * (1 + slope.abs()))
          return _line(_P(x, y), _P(1, slope));
      }
      return null;
    }
    final shape = resolve(last), q = shape?.equation;
    if (q == null) return null;
    if (first.kind != 'point') {
      final line = _straight(first);
      if (line == null || t != _T.polarDiameter) return null;
      final u = (line.last - line.first).unit;
      final n = q.apply(u);
      if (n.norm <= _eps) return null;
      return _line(
        q.origin - n * (u.dot(q.gradient(q.origin)) / n.dot(n)),
        n.normal,
      );
    }
    final p = _point(first), g = q.gradient(p);
    if (g.norm <= _eps) return null;
    final pole = p - g * (q.at(p) / g.dot(g));
    if (t == _T.polarDiameter) return _line(pole, g.normal);
    final contacts = q
        .cut(pole, g.normal)
        .where(
          (v) =>
              (shape!.accepts?.call(v) ?? true) &&
              shape.excluded.every((q) => (v - q).norm > _eps),
        );
    return AdvancedShape(
      lines: [
        for (final v in contacts) [v, v + q.gradient(v).normal.unit],
      ],
    );
  }

  AdvancedShape? _intersect(_R a, _R b) {
    final points = <_P>[];
    final sa = resolve(a), sb = resolve(b);
    void add(_P p) {
      for (final excluded in [...?sa?.excluded, ...?sb?.excluded]) {
        if ((p - excluded).norm <= _eps) return;
      }
      if (p.finite && !points.any((v) => (p - v).norm < 1e-7)) points.add(p);
    }

    if (a.kind == 'function' && b.kind == 'function') {
      for (final x in _roots((x) => evaluate(a, x) - evaluate(b, x), [a, b])) {
        add(_P(x, evaluate(a, x)));
      }
      return AdvancedShape(points: points);
    }
    if (b.kind == 'function') return _intersect(b, a);
    if (sb == null) return null;
    final qa = sa?.equation, qb = sb.equation;
    if (a.kind == 'function') {
      _P at(double x) => _P(x, evaluate(a, x));
      if (qb != null) {
        for (final x in _roots((x) => qb.at(at(x)), [a])) {
          if (sb.accepts?.call(at(x)) ?? true) add(at(x));
        }
      }
      for (final line in _edges(b, sb)) {
        final d = line.last - line.first;
        if (d.x.abs() < _eps) {
          final p = at(line.first.x);
          if (_within(b, sb, line, p)) add(p);
          continue;
        }
        for (final x in _roots((x) => d.cross(at(x) - line.first), [a])) {
          if (_within(b, sb, line, at(x))) add(at(x));
        }
      }
      return AdvancedShape(points: points);
    }
    if (sa == null) return null;
    if (sa.radius != null && sb.radius != null && qa != null && qb != null) {
      final d = sb.center! - sa.center!;
      final distance = d.norm, ra = sa.radius!, rb = sb.radius!;
      final tolerance = _eps * math.max(ra, rb);
      if (distance <= tolerance && (ra - rb).abs() <= tolerance) {
        // Partition coincident supports by arc endpoints. Only isolated
        // contacts count; a shared interval is not a finite solution set.
        if (sa.accepts == null || sb.accepts == null) return null;
        final angles = <double>[];
        for (final s in [sa, sb]) {
          final path = s.paths.first, offset = s.closed ? 1 : 0;
          for (final p in [path[offset], path[path.length - 1 - offset]]) {
            angles.add((p - sa.center!).angle % _tau);
          }
        }
        angles.sort();
        bool shared(_P p) => sa.accepts!(p) && sb.accepts!(p);
        for (var i = 0; i < angles.length; i++) {
          final next = i + 1 < angles.length
              ? angles[i + 1]
              : angles.first + _tau;
          if (next - angles[i] > _eps &&
              shared(sa.center! + _direction((angles[i] + next) / 2) * ra))
            return null;
          final end = sa.center! + _direction(angles[i]) * ra;
          if (shared(end)) add(end);
        }
      }
      if (distance > tolerance &&
          distance <= ra + rb + tolerance &&
          distance >= (ra - rb).abs() - tolerance) {
        final foot =
            sa.center! +
            d.unit *
                ((distance * distance + (ra - rb) * (ra + rb)) /
                    (2 * distance));
        for (final v in qa.cut(foot, d.normal)) {
          if ((sa.accepts?.call(v) ?? true) && (sb.accepts?.call(v) ?? true))
            add(v);
        }
      }
    } else if (qa != null && qb != null) {
      // Intersect a pencil of lines through one known point of A with A
      // again. The second point is a rational parameterization of A.
      final p = sa.paths.first[sa.closed && sa.accepts != null ? 1 : 0];
      _P at(double angle) {
        final d = _direction(angle);
        return p - d * (2 * d.dot(qa.gradient(p)) / d.dot(qa.apply(d)));
      }

      final samples = [for (var i = 0; i < 12; i++) at((i + .2) * math.pi / 12)]
          .where((v) => v.finite);
      if (samples.every(
        (v) => qb.at(v).abs() <= _eps * (1 + qb.gradient(v).norm),
      ))
        return null;
      for (final angle in _solutions(
        (t) => qb.at(at(t)),
        -.1,
        math.pi + .1,
        touchTolerance: 1e-10,
      )) {
        final v = at(angle);
        if (qb.at(v).abs() <= 1e-7 * (1 + qb.gradient(v).norm) &&
            (sa.accepts?.call(v) ?? true) &&
            (sb.accepts?.call(v) ?? true))
          add(v);
      }
    }
    void cut(_R r, AdvancedShape s, AdvancedShape other) {
      final q = other.equation;
      if (q == null) return;
      for (final edge in _edges(r, s)) {
        for (final v in q.cut(edge.first, edge.last - edge.first)) {
          if (_within(r, s, edge, v) && (other.accepts?.call(v) ?? true))
            add(v);
        }
      }
    }

    cut(a, sa, sb);
    cut(b, sb, sa);
    final overlaps = <bool Function(_P)>[];
    for (final l in _edges(a, sa)) {
      for (final m in _edges(b, sb)) {
        final u = l.last - l.first, v = m.last - m.first;
        final det = u.cross(v);
        if (det.abs() <= _eps * u.norm * v.norm) {
          // Parallel segments or rays have a unique intersection only if
          // their closed ends touch and the interiors point away.

          if ((m.first - l.first).cross(u).abs() > _eps * u.norm) continue;
          final start = (m.first - l.first).dot(u) / u.dot(u);
          final delta = v.dot(u) / u.dot(u);
          final end = sb.ray ? delta.sign * double.infinity : start + delta;
          final lower = math.max(
            sa.lines.contains(l) ? double.negativeInfinity : 0.0,
            sb.lines.contains(m)
                ? double.negativeInfinity
                : math.min(start, end),
          );
          final upper = math.min(
            sa.ray || sa.lines.contains(l) ? double.infinity : 1.0,
            sb.lines.contains(m) ? double.infinity : math.max(start, end),
          );
          if ((upper - lower).abs() <= _eps) add(l.first + u * lower);
          if (upper - lower > _eps)
            overlaps.add((p) {
              final d = p - l.first, t = d.dot(u) / u.dot(u);
              return d.cross(u).abs() <= _eps * u.norm &&
                  t >= lower - _eps &&
                  t <= upper + _eps;
            });
          continue;
        }
        final p = l.first + u * ((m.first - l.first).cross(v) / det);
        if (_within(a, sa, l, p) && _within(b, sb, m, p)) add(p);
      }
    }
    points.removeWhere((p) => overlaps.any((contains) => contains(p)));
    return AdvancedShape(points: points);
  }

  Iterable<List<_P>> _edges(_R r, AdvancedShape s) sync* {
    yield* s.lines;
    for (final path in s.paths) {
      for (var i = 1; i < path.length; i++) {
        if (s.isConic &&
            !(s.closed &&
                s.accepts != null &&
                (i == 1 || i == path.length - 1)))
          continue;
        if (path[i] != path[i - 1]) yield [path[i - 1], path[i]];
      }
    }
  }

  bool _within(_R r, AdvancedShape s, List<_P> edge, _P p) {
    if (s.lines.contains(edge)) return true;
    final d = edge.last - edge.first;
    final t = (p - edge.first).dot(d) / d.dot(d);
    return t >= -_eps && (s.ray || t <= 1 + _eps);
  }
}
