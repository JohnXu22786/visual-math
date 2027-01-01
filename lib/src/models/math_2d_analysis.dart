part of 'math_2d_advanced.dart';

typedef _Fn = double Function(double);

/// Refine sign changes and isolated local minima of |f|. A sign change alone
/// does not prove a root (an asymptote can bracket one too).
List<double> _solutions(
  _Fn f,
  double lo,
  double hi, {
  bool extrema = false,
  double touchTolerance = 0,
}) {
  if (!lo.isFinite || !hi.isFinite || lo >= hi) return [];
  const grid = 1024;
  final step = (hi - lo) / grid;
  // Add nested brackets at either boundary so a first-interval
  // minimum can be distinguished from a monotone endpoint.
  final xs = <double>{
    lo,
    hi,
    if (lo < 0 && hi > 0 && !extrema && f(0) == 0) 0,
    for (var i = 1; i < grid; i++) lo + i * step,
    for (var i = 1; i <= 26; i++) ...[
      lo + step / (1 << i),
      hi - step / (1 << i),
    ],
  }.toList()..sort();
  final count = xs.length - 1;
  final ys = xs.map(f).toList();
  final result = <double>[];
  void add(double x) {
    if (!extrema && f(x) == 0) {
      // A high-order contact can round to zero in a small neighborhood.
      // Test a substantial fraction of the bracket on each side.
      for (final sign in [-1, 1]) {
        if (const [.125, .25, .5].every((s) => f(x + sign * s * step) == 0))
          return;
      }
    }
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

  // A root under a fractional power may have no representable x with
  // exactly zero residual. Check convergence down to representable spacing
  // rather than accepting small nonzero plateaus.
  bool approachesZero(double x, double residual) {
    final spacing = x.abs() * 2.220446049250313e-16;
    if (spacing == 0) return false;
    var previous = residual.abs();
    for (final multiplier in [4, 16, 64, 256]) {
      final h = spacing * multiplier;
      final l = f(x - h).abs(), r = f(x + h).abs();
      final next = l.isFinite && r.isFinite
          ? math.min(l, r)
          : l.isFinite
          ? l
          : r;
      if (!next.isFinite || next <= previous * 1.15) return false;
      previous = next;
    }
    return true;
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
      if (boundary == 0 || approachesZero(finite, boundary)) add(finite);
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
    for (var k = 0; k < 100; k++) {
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
      final span = math.min(step, math.min(x - lo, hi - x));
      if (span <= 0) continue;
      for (var h = span * .8; h >= span * 1e-8; h *= .8) {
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
    } else if (a.sign == b.sign && a.sign == z.sign && approachesZero(x, z)) {
      add(x);
    } else if (a.sign == b.sign && a.sign != z.sign) {
      // A near tangency can cross twice inside a single sampling interval.
      bracket(xs[i - 1], x, a, z);
      bracket(x, xs[i + 1], z, b);
    }
  }
  return result..sort();
}

/// Estimate a slowly converging one-sided derivative by extrapolating
/// geometric changes. Require several successive estimates to agree.
class _Secants {
  double _previous = double.nan, _change = double.nan, _estimate = double.nan;
  int _agreements = 0;

  void sample(double slope) {
    final change = slope - _previous;
    final factor = change / _change;
    _previous = slope;
    _change = change;
    final limit = factor > 0 && factor < .999
        ? slope + change * factor / (1 - factor)
        : double.nan;
    _agreements = (limit - _estimate).abs() <= 1e-6 * (1 + limit.abs())
        ? _agreements + 1
        : 0;
    _estimate = limit;
  }

  double? get limit => _agreements >= 5 ? _estimate : null;
  bool get defined => _previous.isFinite;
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

  List<double> _roots(
    _Fn f,
    List<_R> inputs, {
    bool extrema = false,
    double? min,
    double? max,
  }) {
    final search = inputs.firstWhere((r) => r.kind == 'function').parameters;
    var lo = search['left'] ?? left, hi = search['right'] ?? right;
    for (final input in inputs) {
      final entry = _formulas[input.payload['formulaKey']];
      lo = math.max(lo, entry?.domainMin ?? lo);
      hi = math.min(hi, entry?.domainMax ?? hi);
    }
    if (min != null) lo = math.max(lo, min);
    if (max != null) hi = math.min(hi, max);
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
            _P(x, t == _T.zero ? 0 : f(x)),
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
      final before = _Secants(), after = _Secants();
      double? previousGap;
      var persistentGap = false;
      // Curvature creates unequal secants even at a smooth point.
      // Refine both sides, rejecting persistent jumps and cusps.
      for (var i = 0; i < 24; i++, h *= .25) {
        if (x - h == x || x + h == x) break;
        final l = (y - evaluate(last, x - h)) / h,
            r = (evaluate(last, x + h) - y) / h;
        if (!l.isFinite && !r.isFinite) continue;
        before.sample(l);
        after.sample(r);
        final both = l.isFinite && r.isFinite;
        final slope = both
            ? (l + r) / 2
            : l.isFinite
            ? l
            : r;
        final prior = previous;
        previous = slope;
        // A shifted cusp can round both increments to zero. Distinguish
        // persistent disagreement from steadily shrinking curvature.
        if (both) {
          final gap = (l - r).abs();
          if (gap > 1e-5 * (1 + l.abs() + r.abs())) {
            if (previousGap != null && gap >= .8 * previousGap) {
              persistentGap = true;
            }
            previousGap = gap;
            continue;
          }
          if (persistentGap && l == 0 && r == 0) return null;
        }
        if (prior == null) continue;
        // A vertical tangent has diverging slopes with a stable sign,
        // while the function increments approach zero (ratio below four).
        final ratio = slope / prior;
        diverging = ratio > 1.001 && ratio < 3.95 ? diverging + 1 : 0;
        if (diverging > 0) continue;
        if ((prior - slope).abs() <= 1e-5 * (1 + slope.abs()))
          return _line(_P(x, y), _P(1, slope));
      }
      final l = before.defined ? before.limit : after.limit;
      final r = after.defined ? after.limit : before.limit;
      if (l != null &&
          r != null &&
          (l - r).abs() <= 1e-5 * (1 + l.abs() + r.abs()))
        return _line(_P(x, y), _P(1, (l + r) / 2));
      if (diverging >= 6) return _line(_P(x, y), const _P(0, 1));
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

  AdvancedShape? _intersect(
    _R a,
    _R b, {
    AdvancedShape? first,
    AdvancedShape? second,
  }) {
    final points = <_P>[];
    final sa = first ?? resolve(a), sb = second ?? resolve(b);
    void add(_P p) {
      for (final excluded in [...?sa?.excluded, ...?sb?.excluded]) {
        if ((p - excluded).norm <= _eps) return;
      }
      if (p.finite && !points.any((v) => (p - v).norm < 1e-7)) points.add(p);
    }

    if (a.kind == 'function' && b.kind == 'function') {
      double difference(double x) {
        final y = evaluate(a, x), z = evaluate(b, x);
        if (!y.isFinite || !z.isFinite) return double.nan;
        final error = y - z;
        return error.abs() <= 2e-15 * (y.abs() + z.abs()) ? 0 : error;
      }

      for (final x in _roots(difference, [a, b])) {
        add(_P(x, evaluate(a, x)));
      }
      return AdvancedShape(points: points);
    }
    if (b.kind == 'function') return _intersect(b, a, first: sb, second: sa);
    if (sa != null && sa.parts.isNotEmpty ||
        sb != null && sb.parts.isNotEmpty) {
      Iterable<AdvancedShape?> components(AdvancedShape? shape) =>
          shape == null ? const [null] : shape.components;
      for (final leftPart in components(sa)) {
        for (final rightPart in components(sb)) {
          final hit = _intersect(a, b, first: leftPart, second: rightPart);
          if (hit != null) {
            for (final p in hit.points) {
              add(p);
            }
          }
        }
      }
      return AdvancedShape(points: points);
    }
    if (sb == null) return null;
    final qa = sa?.equation, qb = sb.equation;
    if (a.kind == 'function') {
      _P at(double x) => _P(x, evaluate(a, x));
      for (final line in _edges(b, sb)) {
        final d = line.last - line.first;
        if (d.x.abs() < _eps) {
          final p = at(line.first.x);
          if (_within(b, sb, line, p)) add(p);
          continue;
        }
        final bounded = !sb.lines.contains(line);
        final min = bounded && (!sb.ray || d.x > 0)
            ? math.min(line.first.x, line.last.x)
            : null;
        final max = bounded && (!sb.ray || d.x < 0)
            ? math.max(line.first.x, line.last.x)
            : null;
        double residual(double x) {
          final p = at(x);
          if (!p.finite) return double.nan;
          final error = d.cross(p - line.first);
          final scale =
              d.x.abs() * (p.y.abs() + line.first.y.abs()) +
              d.y.abs() * (p.x.abs() + line.first.x.abs());
          return error.abs() <= 2e-15 * scale ? 0 : error;
        }

        for (final x in _roots(residual, [a], min: min, max: max)) {
          if (_within(b, sb, line, at(x))) add(at(x));
        }
      }
      if (qb != null) {
        double residual(double x) {
          final p = at(x);
          if (!p.finite) return double.nan;
          final v = p - qb.origin;
          final scale =
              qb.f.abs() +
              (qb.a * v.x * v.x).abs() +
              (qb.c * v.y * v.y).abs() +
              2 *
                  ((qb.b * v.x * v.y).abs() +
                      (qb.d * v.x).abs() +
                      (qb.e * v.y).abs());
          final error = qb.at(p);
          return error.abs() <= 2e-15 * scale ? 0 : error;
        }

        for (final x in _roots(residual, [a])) {
          if (sb.accepts?.call(at(x)) ?? true) add(at(x));
        }
        // A function can follow the complementary arc of the same circle.
        // Its endpoints are isolated contacts on the selected arc.
        if (sb.accepts != null && sb.radius != null) {
          final arc = sb.paths.first;
          final inset = sb.closed ? 1 : 0;
          for (final p in [arc[inset], arc[arc.length - 1 - inset]]) {
            if (p.x >= (a.parameters['left'] ?? left) &&
                p.x <= (a.parameters['right'] ?? right) &&
                (evaluate(a, p.x) - p.y).abs() <= _eps * sb.radius!)
              add(p);
          }
          points.removeWhere((p) {
            final delta = p - sb.center!;
            if ((delta.norm - sb.radius!).abs() > _eps) return false;
            return const [-1, 1].any(
              (sign) => const [.001, .002, .004].every((h) {
                final q =
                    sb.center! +
                    _direction(delta.angle + sign * h) * sb.radius!;
                final y = evaluate(a, q.x);
                return sb.accepts!(q) && (y - q.y).abs() <= _eps * sb.radius!;
              }),
            );
          });
        }
      }
      // An adjacent edge can contribute an endpoint that belongs to
      // a shared interval. Keep only isolated function contacts.
      points.removeWhere(
        (p) => _edges(b, sb).any((edge) {
          final d = edge.last - edge.first;
          if (d.x == 0 ||
              !_within(b, sb, edge, p) ||
              d.cross(p - edge.first).abs() > _eps * d.norm)
            return false;
          for (final sign in [-1, 1]) {
            final span = math.min(
              .125,
              ((a.parameters['right'] ?? right) -
                          (a.parameters['left'] ?? left))
                      .abs() /
                  (2048 * d.x.abs()),
            );
            final q = p + d * (sign * span);
            if (!_within(b, sb, edge, q)) continue;
            bool onCurve(_P sample) {
              final y = evaluate(a, sample.x);
              return y.isFinite &&
                  (y - sample.y).abs() <= 2e-15 * (y.abs() + sample.y.abs());
            }

            if (onCurve(q) &&
                onCurve((p + q) * .5) &&
                onCurve(p * .75 + q * .25))
              return true;
          }
          return false;
        }),
      );
      return AdvancedShape(points: points);
    }
    if (sa == null) return null;
    final overlaps = <bool Function(_P)>[];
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
        final ends = <double>[];
        for (final theta in angles) {
          if (ends.isEmpty || theta - ends.last > _eps) ends.add(theta);
        }
        if (ends.length > 1 && ends.first + _tau - ends.last <= _eps)
          ends.removeLast();
        bool shared(double angle) {
          final p = sa.center! + _direction(angle) * ra;
          return sa.accepts!(p) && sb.accepts!(p);
        }

        for (var i = 0; i < ends.length; i++) {
          final prev = i == 0 ? ends.last - _tau : ends[i - 1];
          final next = i + 1 == ends.length ? ends.first + _tau : ends[i + 1];
          final theta = ends[i];
          if (shared((theta + next) / 2)) {
            overlaps.add((p) {
              final d = p - sa.center!;
              final angle = (d.angle - theta) % _tau;
              return (d.norm - ra).abs() <= tolerance &&
                  (angle <= next - theta + _eps || _tau - angle <= _eps);
            });
          }
          if (shared(theta) &&
              !shared((prev + theta) / 2) &&
              !shared((theta + next) / 2))
            add(sa.center! + _direction(theta) * ra);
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
      // The midpoint of each unbounded branch is its vertex, independent
      // of viewport clipping. Keep solution indices stable across zoom.
      final path = sa.paths.first;
      final p = path[sa.closed && sa.accepts != null ? 1 : path.length ~/ 2];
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
