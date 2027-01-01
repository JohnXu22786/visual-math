part of 'math_2d_advanced.dart';

/// Local quadratic form ax² + 2bxy + cy² + 2dx + 2ey + f.
class _Quad {
  const _Quad(this.origin, this.a, this.b, this.c, this.d, this.e, this.f);
  final _P origin;
  final double a, b, c, d, e, f;
  _P apply(_P v) => _P(a * v.x + b * v.y, b * v.x + c * v.y);
  _P gradient(_P p) => apply(p - origin) + _P(d, e);
  double at(_P p) {
    final v = p - origin;
    return v.dot(apply(v)) + 2 * _P(d, e).dot(v) + f;
  }

  List<_P> cut(_P p, _P v) {
    final u = v.unit;
    final aa = u.dot(apply(u)), bb = u.dot(gradient(p)), cc = at(p);
    if (aa.abs() <= _eps * math.max(a.abs() + b.abs(), c.abs())) {
      if (bb.abs() <= _eps) return [];
      return [p - u * (cc / (2 * bb))];
    }
    // Work from the vertex of the restricted quadratic, avoiding
    // cancellation when the line starts far from the conic.
    final foot = p - u * (bb / aa);
    final disc = -aa * at(foot);
    final tol =
        _eps *
        aa.abs() *
        (f.abs() + gradient(foot).norm * (foot - origin).norm);
    if (disc < -tol) return [];
    if (disc.abs() <= tol) return [foot];
    final shift = u * (math.sqrt(disc) / aa);
    return [foot - shift, foot + shift];
  }
}

_P _direction(double angle) => _P(math.cos(angle), math.sin(angle));

AdvancedShape? _round(
  _P center,
  double radius, {
  double start = 0,
  double sweep = _tau,
  bool sector = false,
  bool fill = true,
  List<_P> excluded = const [],
}) {
  if (radius <= _eps || sweep.abs() <= _eps) return null;
  final arc = _sample((t) => center + _direction(start + t * sweep) * radius);
  final full = sweep.abs() == _tau;
  final closed = full || sector;
  return AdvancedShape(
    paths: [
      sector ? [center, ...arc, center] : arc,
    ],
    center: center,
    radius: radius,
    excluded: excluded,
    closed: closed,
    fill: fill,
    length: radius * (sweep.abs() + (sector ? 2 : 0)),
    area: closed ? 0.5 * radius * radius * sweep.abs() : null,
    equation: _Quad(center, 1, 0, 1, 0, 0, -radius * radius),
    accepts: full
        ? null
        : (q) {
            final angle = (((q - center).angle - start) * sweep.sign) % _tau;
            return angle <= sweep.abs() + _eps || _tau - angle <= _eps;
          },
  );
}

AdvancedShape? _circle(_T t, List<_P> p, double? n) {
  if (p.isEmpty) return null;
  final a = p.first;
  if (t == _T.circleCenterRadius) return n == null ? null : _round(a, n);
  if (p.length < 2) return null;
  final b = p[1], u = b - a;
  if (u.norm <= _eps) return null;
  if (t == _T.circleCenterPoint) return _round(a, u.norm);
  if (t == _T.semicircle)
    return _round((a + b) * .5, u.norm / 2, start: u.angle, sweep: math.pi);
  if (p.length != 3) return null;
  final c = p.last, v = c - a;
  if (t == _T.circleByRadius) return _round(c, u.norm);
  if (t == _T.arc || t == _T.circularSector) {
    if (v.norm <= _eps) return null;
    final sweep = (v.angle - u.angle) % _tau;
    if (_tau - sweep <= _eps) return null;
    return _round(
      a,
      u.norm,
      start: u.angle,
      sweep: sweep,
      sector: t == _T.circularSector,
    );
  }
  final det = u.cross(v);
  if (det.abs() <= _eps * u.norm * v.norm) return null;
  final center = a + (u.normal * v.dot(v) - v.normal * u.dot(u)) * (.5 / det);
  final radius = (center - a).norm;
  if (t == _T.circleThreePoints) return _round(center, radius);
  final start = (a - center).angle;
  var sweep = ((c - center).angle - start) % _tau;
  if (((b - center).angle - start) % _tau > sweep) sweep -= _tau;
  return _round(
    center,
    radius,
    start: start,
    sweep: sweep,
    sector: t == _T.circumcircleSector,
  );
}

/// Solve the homogeneous five-point system in centered, scaled coordinates.
/// The free column need not be the constant (the curve may pass through zero).
_Quad? _fivePoints(List<_P> p) {
  if (p.length != 5) return null;
  final origin = p.reduce((a, b) => a + b) * .2;
  final scale = p.map((v) => (v - origin).norm).reduce(math.max);
  if (scale <= _eps) return null;
  final rows = <List<double>>[];
  for (final q in p) {
    final v = (q - origin) * (1 / scale);
    rows.add([v.x * v.x, 2 * v.x * v.y, v.y * v.y, 2 * v.x, 2 * v.y, 1]);
  }
  final pivots = <int>[];
  for (var j = 0; j < 6 && pivots.length < 5; j++) {
    final i = pivots.length;
    var best = i;
    for (var k = i + 1; k < 5; k++) {
      if (rows[k][j].abs() > rows[best][j].abs()) best = k;
    }
    if (rows[best][j].abs() < _eps) continue;
    final pivot = rows[best];
    rows[best] = rows[i];
    rows[i] = pivot;
    final divisor = pivot[j];
    for (var k = 0; k < 6; k++) {
      pivot[k] /= divisor;
    }
    for (var k = 0; k < 5; k++) {
      if (k == i) continue;
      final factor = rows[k][j];
      for (var l = 0; l < 6; l++) {
        rows[k][l] -= factor * pivot[l];
      }
    }
    pivots.add(j);
  }
  if (pivots.length != 5) return null;
  final free = 15 - pivots.reduce((a, b) => a + b);
  final v = List.filled(6, 1.0);
  for (var i = 0; i < 5; i++) {
    v[pivots[i]] = -rows[i][free];
  }
  final max = v.map((x) => x.abs()).reduce(math.max);
  for (var i = 0; i < 6; i++) {
    v[i] /= max;
  }
  return _Quad(
    origin,
    v[0],
    v[1],
    v[2],
    v[3] * scale,
    v[4] * scale,
    v[5] * scale * scale,
  );
}

extension _Conics on AdvancedScene {
  AdvancedShape? _conic(_T t, List<_P> p, double? n, List<_P>? l) {
    _Quad? q;
    if (t == _T.conic) {
      q = _fivePoints(p);
    } else if (t == _T.parabola) {
      if (p.isEmpty || l == null) return null;
      final axis = (l.last - l.first).unit;
      final delta = axis.normal.dot(p.first - l.first);
      if (delta.abs() <= _eps) return null;
      final vertex = p.first - axis.normal * (delta / 2);
      q = _Quad(
        vertex,
        axis.x * axis.x,
        axis.x * axis.y,
        axis.y * axis.y,
        -delta * axis.normal.x,
        -delta * axis.normal.y,
        0,
      );
    } else {
      if (p.length < 2) return null;
      final center = (p.first + p[1]) * .5;
      final focus = p.first - center;
      if (focus.norm <= _eps) return null;
      final axis = focus.unit;
      final ellipse = t == _T.ellipse;
      if (ellipse ? p.length != 3 : n == null || n <= 0) return null;
      final a = ellipse
          ? ((p.last - p.first).norm + (p.last - p[1]).norm) / 2
          : n! / 2;
      final b2 = a * a - focus.dot(focus);
      if ((ellipse ? b2 : -b2) <= _eps * a * a) return null;
      final k = 1 / (a * a), h = 1 / b2;
      q = _Quad(
        center,
        k * axis.x * axis.x + h * axis.y * axis.y,
        (k - h) * axis.x * axis.y,
        k * axis.y * axis.y + h * axis.x * axis.x,
        0,
        0,
        -1,
      );
    }
    return q == null ? null : _traceConic(q);
  }

  AdvancedShape? _traceConic(_Quad q) {
    // Diagonalize the symmetric quadratic part and complete the squares.
    var u = _direction(math.atan2(2 * q.b, q.a - q.c) / 2);
    var v = u.normal;
    var a = u.dot(q.apply(u)), b = v.dot(q.apply(v));
    if (a.abs() < b.abs()) {
      (u, v) = (v, u);
      (a, b) = (b, a);
    }
    if (a == 0) return null;
    final g = _P(q.d, q.e);
    final span = (right - left).abs() + (top - bottom).abs();
    final view = _P((left + right) / 2, (top + bottom) / 2);
    if (b.abs() <= a.abs() * _eps) {
      if (g.dot(v).abs() <= _eps * g.norm) return null;
      final h = q.origin - u * (g.dot(u) / a);
      final vertex = h - v * (q.at(h) / (2 * g.dot(v)));
      final k = -a / (2 * g.dot(v));
      final extent = math.sqrt(((vertex - view).norm + span) / k.abs());
      return AdvancedShape(
        equation: q,
        paths: [
          _sample((s) {
            final x = (s * 2 - 1) * extent;
            return vertex + u * x + v * (k * x * x);
          }),
        ],
      );
    }
    final center = q.origin - u * (g.dot(u) / a) - v * (g.dot(v) / b);
    final f = -q.at(center);
    if (f.abs() <= _eps * (q.f.abs() + g.norm * (center - q.origin).norm))
      return null;
    if (f / a < 0) {
      (u, v) = (v, u);
      (a, b) = (b, a);
    }
    if (f / a <= 0) return null;
    final rx = math.sqrt(f / a), ry = math.sqrt((f / b).abs());
    if (f / b > 0) {
      // Integrate one quadrant of the exact parametric speed, independently
      // of the coarser display polyline.
      const count = 512;
      final step = math.pi / (2 * count);
      var sum = rx + ry;
      for (var i = 1; i < count; i++) {
        final dx = rx * math.sin(i * step), dy = ry * math.cos(i * step);
        sum += (i.isOdd ? 4 : 2) * math.sqrt(dx * dx + dy * dy);
      }
      return AdvancedShape(
        length: 4 * step * sum / 3,
        center: center,
        equation: q,
        area: math.pi * rx * ry,
        closed: true,
        paths: [
          _sample(
            (s) =>
                center +
                u * (rx * math.cos(_tau * s)) +
                v * (ry * math.sin(_tau * s)),
          ),
        ],
      );
    }
    final limit = math.log(
      2 + 2 * ((center - view).norm + span) / math.max(rx, ry),
    );
    return AdvancedShape(
      center: center,
      equation: q,
      paths: [
        for (final sign in [-1, 1])
          _sample((s) {
            final z = math.exp((2 * s - 1) * limit);
            return center +
                u * (sign * rx * (z + 1 / z) / 2) +
                v * (ry * (z - 1 / z) / 2);
          }),
      ],
    );
  }
}
