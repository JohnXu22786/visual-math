import 'dart:math' as math;

import 'formula_entry.dart';
import 'math_2d_construction.dart';
import 'math_2d_tool.dart';
import 'math_document_content.dart';
import 'math_expression.dart';

part 'math_2d_conics.dart';
part 'math_2d_analysis.dart';

typedef _P = Math2DPoint;
typedef _R = MathSceneRecord;
typedef _T = Math2DToolId;
const _eps = 1e-10;
const _tau = 2 * math.pi;
const _origin = _P(0, 0);

extension _Vector on _P {
  _P operator +(_P other) => _P(x + other.x, y + other.y);
  _P operator -(_P other) => _P(x - other.x, y - other.y);
  _P operator *(double k) => _P(x * k, y * k);
  double dot(_P p) => x * p.x + y * p.y;
  double cross(_P p) => x * p.y - y * p.x;
  double get norm => math.sqrt(dot(this));
  _P get unit => this * (1 / norm);
  _P get normal => _P(-y, x);
  double get angle => math.atan2(y, x);
  bool get finite => x.isFinite && y.isFinite;
}

/// Geometry evaluated from the current scene. Only construction inputs persist.
class AdvancedShape {
  AdvancedShape({
    this.paths = const [],
    this.parts = const [],
    this.lines = const [],
    this.points = const [],
    this.closed = false,
    this.fill = true,
    this.ray = false,
    this.excluded = const [],
    this.value,
    this.area,
    this.length,
    this.radius,
    this.center,
    this.anchor,
    this.equation,
    this.accepts,
  });
  final List<List<_P>> paths, lines;
  final List<AdvancedShape> parts;
  Iterable<AdvancedShape> get components sync* {
    if (parts.isEmpty) {
      yield this;
    } else {
      for (final part in parts) {
        yield* part.components;
      }
    }
  }

  final List<_P> points;
  final bool closed, ray, fill;
  final List<_P> excluded;
  final double? value, area, length, radius;
  final _P? center, anchor;
  final _Quad? equation;
  final bool Function(_P)? accepts;
  bool get isConic => equation != null;
  bool get valid =>
      [value, area, length, radius].every((n) => n == null || n.isFinite) &&
      [...paths, ...lines, points].expand((v) => v).every((p) => p.finite) &&
      (parts.isNotEmpty && parts.every((p) => p.valid) ||
          paths.isNotEmpty ||
          lines.isNotEmpty ||
          points.isNotEmpty ||
          value != null);
  String get summary {
    String n(double v) => v.abs() < 1e-12 ? '0' : v.toStringAsPrecision(5);
    if (value != null) return n(value!);
    if (points.isNotEmpty)
      return points.map((p) => '(${n(p.x)}, ${n(p.y)})').join(', ');
    if (lines.isNotEmpty)
      return lines
          .map((l) {
            final d = l.last - l.first;
            if (d.x.abs() <= _eps * d.norm) return 'x = ${n(l.first.x)}';
            final m = d.y / d.x, b = l.first.y - m * l.first.x;
            return 'y = ${n(m)}x ${b < 0 ? "−" : "+"} ${n(b.abs())}';
          })
          .join(', ');
    if (radius != null) return 'r = ${n(radius!)}';
    if (area != null) return 'A ≈ ${n(area!)}';
    return '';
  }

  double distanceTo(_P p) {
    var distance = double.infinity;
    for (final part in parts) {
      distance = math.min(distance, part.distanceTo(p));
    }
    for (final q in points) {
      distance = math.min(distance, (p - q).norm);
    }
    for (final path in [...paths, ...lines]) {
      for (var i = 1; i < path.length; i++) {
        final a = path[i - 1], d = path[i] - a;
        if (d.norm == 0) continue;
        var t = (p - a).dot(d) / d.dot(d);
        if (!lines.contains(path)) t = ray ? math.max(0, t) : t.clamp(0, 1);
        distance = math.min(distance, (p - a - d * t).norm);
      }
    }
    if (anchor != null) distance = math.min(distance, (p - anchor!).norm);
    return distance;
  }
}

class AdvancedScene {
  AdvancedScene(
    Iterable<_R> records, {
    Iterable<FormulaEntry> formulas = const [],
    this.left = -10,
    this.right = 10,
    this.bottom = -10,
    this.top = 10,
  }) : _byId = {for (final r in records) r.id: r} {
    for (final row in formulas) {
      var f = row.resolveDomainBounds();
      final parsed = f.parsed;
      if (parsed != null &&
          parsed.parameters.any(
            (name) =>
                f.parameterValues.containsKey(name) &&
                f.parameterValues[name] != parsed.parameterValues[name],
          )) {
        f = f.copyWith(
          parsed: parsed.withParameters({
            ...parsed.parameterValues,
            ...f.parameterValues,
          }),
        );
      }
      if (!f.visible ||
          !f.isValid ||
          f.hasInvalidDomain ||
          f.parsed?.type != MathExpressionType.explicit)
        continue;
      final key = f.id.isNotEmpty ? f.id : f.identity ?? f.rawExpression;
      final ref = _R(
        id: 'function-${functions.length}',
        kind: 'function',
        parameters: {'left': left, 'right': right},
        payload: {'formulaKey': key},
      );
      functions.add(ref);
      _formulas[key] = f;
    }
  }
  final double left, right, bottom, top;
  final Map<String, _R> _byId;
  final _formulas = <String, FormulaEntry>{};
  final functions = <_R>[];
  final _cache = <String, AdvancedShape?>{};
  static bool supports(_T? t) =>
      t != null &&
      (const {
            _T.intersectionPoint,
            _T.zero,
            _T.extremum,
            _T.bestFitLine,
            _T.tangent,
            _T.locus,
            _T.polarDiameter,
          }.contains(t) ||
          const {
            Math2DToolGroup.circles,
            Math2DToolGroup.conics,
            Math2DToolGroup.transforms,
            Math2DToolGroup.measurement,
          }.contains(Math2DToolCatalog.all[t]?.group));

  /// A point selected from a live multi-solution construction.
  static _R solution(_R source, int index) =>
      source.copyWith(payload: {...source.payload, 'solution': index});
  static _R record(String id, _T t, List<_R> inputs, double? value) => _R(
    id: id,
    kind: 'advanced',
    label: Math2DToolCatalog.all[t]!.name,
    dependencyIds: [
      for (final r in inputs)
        if (r.kind != 'function') r.id,
    ],
    parameters: {
      if (value != null) 'input': value,
      for (final input in inputs)
        if (input.kind == 'function') ...input.parameters,
    },
    payload: {
      'mode': '2D',
      'geometry': 'advanced',
      'tool': t.name,
      for (var i = 0; i < inputs.length; i++)
        if (inputs[i].kind == 'function')
          'function$i': inputs[i].payload['formulaKey'],
      for (var i = 0; i < inputs.length; i++)
        if (inputs[i].payload['solution'] case final int index)
          'solution$i': index,
      for (var i = 0; i < inputs.length; i++)
        if (inputs[i].payload['lineIndex'] case final int index)
          'line$i': index,
    },
  );
  _P _point(_R r) => r.payload['solution'] != null
      ? _P(r.parameters['x']!, r.parameters['y']!)
      : Math2DConstruction.resolvePoint(r, _byId.values);
  List<_P> _vertices(_R r) => [
    for (final id in r.dependencyIds)
      if (_byId[id]?.kind == 'point') _point(_byId[id]!),
  ];
  AdvancedShape? resolve(_R r) {
    if (r.payload['lineIndex'] case final int index) {
      final parent = _byId[r.id];
      if (parent == null || parent.payload.containsKey('lineIndex'))
        return null;
      final lines = resolve(parent)?.lines;
      return lines == null || index < 0 || index >= lines.length
          ? null
          : AdvancedShape(lines: [lines[index]]);
    }
    if (_cache.containsKey(r.id)) return _cache[r.id];
    _cache[r.id] = null;
    final shape = _evaluate(r);
    return _cache[r.id] = shape?.valid == true ? shape : null;
  }

  AdvancedShape? _evaluate(_R r) {
    if (r.kind == 'point') return AdvancedShape(points: [_point(r)]);
    if (r.kind == 'path' || r.kind == 'polygon' || r.kind == 'point-list') {
      final v = _vertices(r);
      if (v.length < 2) return null;
      if (r.kind == 'point-list') return AdvancedShape(points: v);
      if (r.payload['tool'] == 'line') return _line(v.first, v.last - v.first);
      final closed = r.kind == 'polygon';
      if (closed) v.add(v.first);
      var area = 0.0, length = 0.0;
      for (var i = 1; i < v.length; i++) {
        length += (v[i] - v[i - 1]).norm;
        area += (v[i - 1] - v.first).cross(v[i] - v.first);
      }
      return AdvancedShape(
        paths: [v],
        closed: closed,
        ray: r.payload['tool'] == 'ray',
        area: closed ? area.abs() / 2 : null,
        length: r.payload['tool'] == 'ray' ? null : length,
      );
    }
    final t = _T.values.where((t) => t.name == r.payload['tool']).firstOrNull;
    if (t == null || !supports(t)) return null;
    final inputs = <_R>[];
    for (final id in r.dependencyIds) {
      final item = _byId[id];
      if (item == null) return null;
      inputs.add(item);
    }
    for (var i = 0; i < 2; i++) {
      final key = r.payload['function$i'];
      if (key == null) continue;
      final f = functions
          .where((v) => v.payload['formulaKey'] == key)
          .firstOrNull;
      if (f == null || i > inputs.length) return null;
      // Freeze the selected search interval, not the sampled output. A pan
      // must never renumber the solutions referenced by other records.
      inputs.insert(i, f.copyWith(parameters: r.parameters));
    }
    if (t == _T.locus) {
      if (inputs.length != 2) return null;
      final index = r.payload['solution0'];
      if (index is int && index < 0) return null;
      return _locus(
        index is int ? solution(inputs.first, index) : inputs.first,
        inputs.last,
      );
    }
    for (var i = 0; i < inputs.length; i++) {
      if (r.payload['line$i'] case final int branch) {
        inputs[i] = inputs[i].copyWith(
          payload: {...inputs[i].payload, 'lineIndex': branch},
        );
      }
      final index = r.payload['solution$i'];
      if (index is! int) continue;
      final input = inputs[i], points = resolve(input)?.points;
      if (points == null || index < 0 || index >= points.length) return null;
      final p = points[index];
      inputs[i] = _R(
        id: input.id,
        kind: 'point',
        dependencyIds: input.dependencyIds,
        parameters: {'x': p.x, 'y': p.y},
        payload: {'solution': index},
      );
    }
    if (inputs.isEmpty) return null;
    final a = inputs.first;
    final n = r.parameters['input'];
    final p = [
      for (final input in inputs)
        if (input.kind == 'point') _point(input),
    ];
    final group = Math2DToolCatalog.all[t]!.group;
    if (group == Math2DToolGroup.circles) return _circle(t, p, n);
    if (group == Math2DToolGroup.conics)
      return _conic(t, p, n, _straight(inputs.last));
    if (t == _T.zero ||
        t == _T.extremum ||
        t == _T.intersectionPoint ||
        t == _T.tangent ||
        t == _T.polarDiameter) {
      return _analysis(t, inputs);
    }

    if (t == _T.bestFitLine) {
      final v = _vertices(a);
      if (v.length < 2) return null;
      final origin = v.first;
      final mean =
          origin +
          v.map((p) => p - origin).reduce((a, b) => a + b) * (1 / v.length);
      var xx = 0.0, xy = 0.0, yy = 0.0;
      for (final q in v) {
        final d = q - mean;
        xx += d.x * d.x;
        xy += d.x * d.y;
        yy += d.y * d.y;
      }
      if (xx + yy <= _eps * _eps) return null;
      return _line(mean, xx == 0 ? const _P(0, 1) : _P(1, xy / xx));
    }
    if (group == Math2DToolGroup.transforms || t == _T.fixedAngle) {
      if (inputs.length != 2) return null;
      return _transform(t, a, inputs.last, n);
    }
    if (t == _T.angle && p.length == 3) {
      final u = p.first - p[1], v = p.last - p[1];
      if (u.norm <= _eps || v.norm <= _eps) return null;
      return AdvancedShape(
        value: math.atan2(u.cross(v).abs(), u.dot(v)) * 180 / math.pi,
        anchor: p[1],
        paths: [p],
      );
    }
    if (t == _T.distance && p.length == 2)
      return AdvancedShape(
        value: (p.last - p.first).norm,
        anchor: (p.last + p.first) * .5,
        paths: [p],
      );
    final source = a.payload['solution'] != null
        ? AdvancedShape(points: [_point(a)])
        : resolve(a);
    if (source == null) return null;
    if (t == _T.slope) {
      final l = _straight(a);
      if (l == null) return null;
      final d = l.last - l.first;
      if (d.x.abs() <= _eps * d.norm) return null;
      return AdvancedShape(value: d.y / d.x, anchor: (l.first + l.last) * .5);
    }
    final value = t == _T.area ? source.area : source.length;
    return value == null
        ? null
        : AdvancedShape(
            value: value,
            anchor: source.center ?? source.paths.first.first,
          );
  }

  List<_P>? _straight(_R r) {
    final shape = resolve(r);
    if (shape == null) return null;
    if (shape.lines.length == 1) return shape.lines.single;
    if (shape.paths.length == 1 &&
        shape.paths.single.length == 2 &&
        shape.paths.single.first != shape.paths.single.last)
      return shape.paths.single;
    return null;
  }

  AdvancedShape? _transform(
    _T t,
    _R a,
    _R b,
    double? n, {
    AdvancedShape? sweep,
  }) {
    final source =
        sweep ??
        (a.payload['solution'] != null
            ? AdvancedShape(points: [_point(a)])
            : resolve(a));
    if (source == null) return null;
    final axis = t == _T.translation || t == _T.axialSymmetry;
    final l = axis ? _straight(b) : null;
    if (axis ? l == null : b.kind != 'point') return null;
    final center = l?.first ?? _point(b);
    final d = l == null ? _origin : l.last - l.first;
    if ((t == _T.inversion ||
            t == _T.dilation ||
            t == _T.rotation ||
            t == _T.fixedAngle) &&
        n == null)
      return null;
    if (t == _T.inversion && n! <= 0 || t == _T.dilation && n == 0) return null;
    final angle = ((n ?? 0) % 360) * math.pi / 180;
    _P linear(_P v) => switch (t) {
      _T.translation => v,
      _T.axialSymmetry => d * (2 * v.dot(d) / d.dot(d)) - v,
      _T.centralSymmetry => v * -1,
      _T.dilation => v * n!,
      _T.inversion => v * (n! * n / v.dot(v)),
      _ => v * math.cos(angle) + v.normal * math.sin(angle),
    };
    _P map(_P q) => t == _T.translation ? q + d : center + linear(q - center);

    final excluded = [
      for (final q in source.excluded)
        if (t != _T.inversion || (q - center).norm > _eps) map(q),
    ];
    final points = source.points.map(map).toList();
    if (t == _T.fixedAngle) {
      if (points.length != 1 || (_point(a) - center).norm <= _eps) return null;
      return AdvancedShape(
        points: points,
        paths: [
          [_point(a), center, points.single],
        ],
        anchor: center,
        value: n,
      );
    }
    if (source.parts.isNotEmpty ||
        t == _T.inversion && source.ray && source.paths.length > 1) {
      final pieces = source.parts.isNotEmpty
          ? source.parts
          : [
              for (final path in source.paths)
                AdvancedShape(
                  ray: true,
                  paths: [path],
                  excluded: source.excluded,
                ),
            ];
      final mapped = <AdvancedShape>[];
      for (final piece in pieces) {
        final image = _transform(t, a, b, n, sweep: piece);
        if (image != null) mapped.add(image);
      }
      return AdvancedShape(parts: mapped);
    }
    if (t == _T.inversion) {
      if (source.ray ||
          source.paths.length == 1 && source.paths.single.length == 2) {
        if (source.paths.length != 1) return null;
        final path = source.paths.single, a = path.first;
        if (a == path.last) return null;
        final u = (path.last - a).unit, v = a - center;
        final foot = v - u * v.dot(u);
        if (foot.norm <= _eps) {
          if (!source.ray) {
            final w = path.last - center;
            final through = v.dot(w) <= 0;
            if (through) {
              return AdvancedShape(
                excluded: excluded,
                ray: true,
                paths: [
                  if (v.norm > _eps) [map(a), map(a) - u],
                  if (w.norm > _eps) [map(path.last), map(path.last) + u],
                ],
              );
            }
            final p = map(a), q = map(path.last);
            return AdvancedShape(
              paths: [
                [p, q],
              ],
              excluded: excluded,
              length: (q - p).norm,
            );
          }
          if (v.norm <= _eps)
            return AdvancedShape(
              ray: true,
              paths: [
                [center, center + u],
              ],
              excluded: [...excluded, center],
            );
          final start = map(a);
          if (v.dot(u) > 0)
            return AdvancedShape(
              paths: [
                [center, start],
              ],
              excluded: [...excluded, center],
              length: (start - center).norm,
            );
          return AdvancedShape(
            ray: true,
            paths: [
              [start, start - u],
              [center, center + u],
            ],
            excluded: [...excluded, center],
          );
        }
        final c = (map(center + foot) + center) * .5;
        final start = (map(a) - c).angle;
        final end = source.ray ? center : map(path.last);
        final middle = source.ray ? a + u * v.norm : (a + path.last) * .5;
        var sweep = ((end - c).angle - start) % _tau;
        if (((map(middle) - c).angle - start) % _tau > sweep) sweep -= _tau;
        return _round(
          c,
          (center - c).norm,
          start: start,
          sweep: sweep,
          excluded: [...excluded, if (source.ray) center],
        );
      }
      if (source.radius != null &&
          source.isConic &&
          (source.accepts == null || !source.closed)) {
        final v = source.center! - center;
        final k = v.dot(v) - source.radius! * source.radius!;
        final arc = source.paths.first;
        final middle = arc[arc.length ~/ 2];
        if (v.norm > 0 &&
            k.abs() <= _eps * (v.dot(v) + source.radius! * source.radius!)) {
          if (source.accepts == null)
            return _line(
              center + v * (n! * n / (2 * v.dot(v))),
              v.normal,
              excluded: excluded,
            );
          // On the supporting circle the pole separates the image
          // into outward rays. At an endpoint only one ray survives.
          final ends = [
            for (final p in [arc.first, arc.last])
              if ((p - center).norm > _eps * source.radius!) map(p),
          ];
          if (ends.isEmpty) return null;
          if (ends.length == 1)
            return AdvancedShape(
              ray: true,
              paths: [
                [ends.first, map(middle)],
              ],
              excluded: excluded,
            );
          final delta = ends.last - ends.first;
          if (source.accepts!(center))
            return AdvancedShape(
              ray: true,
              paths: [
                [ends.first, ends.first - delta],
                [ends.last, ends.last + delta],
              ],
              excluded: excluded,
            );
          return AdvancedShape(
            paths: [ends],
            length: delta.norm,
            excluded: excluded,
          );
        }
        final c = center + v * (n! * n / k),
            r = source.radius! * (n * n / k).abs();
        if (source.accepts == null)
          return _round(c, r, fill: k > 0 && source.fill, excluded: excluded);
        final start = (map(arc.first) - c).angle;
        var sweep = ((map(arc.last) - c).angle - start) % _tau;
        if (((map(middle) - c).angle - start) % _tau > sweep) sweep -= _tau;
        return _round(c, r, start: start, sweep: sweep, excluded: excluded);
      }
      final conic = source.equation;
      if (conic != null && source.radius == null) {
        final through =
            conic.at(center).abs() <=
            _eps *
                (conic.f.abs() +
                    conic.gradient(center).norm * (center - conic.origin).norm);
        // Sweep directions through a fixed vertex. With w=dᵀQd the
        // other intersection is center + v/w. Inverting it in homogeneous
        // form covers both tails continuously, even when w vanishes.
        final path = source.paths.first,
            p = through ? center : path[path.length ~/ 2];
        final gradient = conic.gradient(p);
        final curve = _sample((s) {
          // If the pole is on the conic, make the tangent direction
          // the open seam so no chord bridges its two infinite ends.
          final angle = through
              ? gradient.normal.angle + _eps + (math.pi - 2 * _eps) * s
              : math.pi * s;
          final d = _direction(angle);
          final w = d.dot(conic.apply(d));
          final v = (p - center) * w - d * (2 * d.dot(gradient));
          return center + v * (n! * n * w / v.dot(v));
        }, 2048);
        return AdvancedShape(
          paths: [curve],
          closed: source.closed && !through,
          fill: false,
          excluded: [...excluded, if (!source.closed) center],
        );
      }
      if (source.lines.length > 1) return null;
      if (source.lines.length == 1) {
        final line = source.lines.first, u = (line.last - line.first).unit;
        final v = line.first - center;
        final foot = v - u * v.dot(u);
        if (foot.norm <= _eps)
          return AdvancedShape(
            lines: source.lines,
            excluded: [...excluded, center],
          );
        final diameter = map(center + foot) - center;
        return _round(
          center + diameter * .5,
          diameter.norm / 2,
          excluded: [...excluded, center],
        );
      }
      final poleOnArc =
          source.radius != null &&
          source.accepts != null &&
          source.accepts!(center) &&
          ((center - source.center!).norm - source.radius!).abs() <=
              _eps * source.radius!;
      if (poleOnArc || source.distanceTo(center) <= _eps) {
        // Keep defined pieces when an edge crosses the pole.
        final pieces = <AdvancedShape>[];
        for (final path in source.paths) {
          final sector = source.radius != null && source.closed;
          for (var i = 1; i < path.length; i++) {
            if (sector && i != 1 && i != path.length - 1) continue;
            pieces.add(
              AdvancedShape(
                paths: [
                  [path[i - 1], path[i]],
                ],
                excluded: source.excluded,
              ),
            );
          }
          if (sector)
            pieces.add(
              AdvancedShape(
                paths: [path.sublist(1, path.length - 1)],
                center: source.center,
                radius: source.radius,
                equation: source.equation,
                accepts: source.accepts,
                excluded: source.excluded,
              ),
            );
        }
        if (pieces.isEmpty) return null;
        return _transform(t, a, b, n, sweep: AdvancedShape(parts: pieces));
      }
    }
    final scale = t == _T.dilation ? n!.abs() : 1.0;
    _Quad? equation;
    bool Function(_P)? accepts;
    final q = source.equation;
    if (t != _T.inversion && q != null) {
      // All affine tools here are similarities, so M^-1 = Mᵀ / scale².
      final i = linear(const _P(1, 0)), j = linear(const _P(0, 1));
      _P inverse(_P v) => _P(v.dot(i), v.dot(j)) * (1 / (scale * scale));
      final u = inverse(const _P(1, 0)), v = inverse(const _P(0, 1));
      final g = _P(q.d, q.e), origin = map(q.origin);
      equation = _Quad(
        origin,
        u.dot(q.apply(u)),
        u.dot(q.apply(v)),
        v.dot(q.apply(v)),
        u.dot(g),
        v.dot(g),
        q.f,
      );
      if (source.radius == null) return _traceConic(equation);
      if (source.accepts != null)
        accepts = (p) => source.accepts!(q.origin + inverse(p - origin));
    }
    List<_P> mapPath(List<_P> path) {
      if (t != _T.inversion) return path.map(map).toList();
      final output = [map(path.first)];
      void edge(_P a, _P b, _P start, _P end, int depth) {
        final m = (a + b) * .5, mid = map(m);
        final error = (mid - (start + end) * .5).norm;
        if (depth < 12 && error > 1e-4 * (1 + (end - start).norm)) {
          edge(a, m, start, mid, depth + 1);
          edge(m, b, mid, end, depth + 1);
        } else {
          output.add(end);
        }
      }

      for (var i = 1; i < path.length; i++) {
        edge(path[i - 1], path[i], output.last, map(path[i]), 0);
      }
      return output;
    }

    return AdvancedShape(
      equation: equation,
      accepts: accepts,
      center: equation != null && source.center != null
          ? map(source.center!)
          : null,
      radius: equation != null && source.radius != null
          ? source.radius! * scale
          : null,
      area: t != _T.inversion && source.area != null
          ? source.area! * scale * scale
          : null,
      length: t != _T.inversion && source.length != null
          ? source.length! * scale
          : null,
      points: points,
      // A bounded outline can invert to an exterior region. The sampled
      // boundary already repeats its start, so draw it without interior fill.
      closed: source.closed,
      fill: source.fill && t != _T.inversion,
      ray: source.ray,
      excluded: excluded,
      lines: [for (final l in source.lines) l.map(map).toList()],
      paths: [for (final v in source.paths) mapPath(v)],
    );
  }

  AdvancedShape? _locus(_R dependent, _R driver) {
    if (driver.payload['constraint'] != 'path' ||
        driver.dependencyIds.isEmpty ||
        !Math2DConstruction.dependsOn(dependent, driver.id, _byId.values))
      return null;
    final path = _byId[driver.dependencyIds.first];
    if (path == null) return null;
    // A point transformed against a fixed reference sweeps the exact
    // image of the entire driver path, including its unbounded portions.
    final image = _byId[dependent.id];
    if (image != null &&
        image.dependencyIds.length == 2 &&
        image.kind == 'advanced' &&
        image.payload['solution1'] == null) {
      final reference = _byId[image.dependencyIds.last];
      final tool = _T.values
          .where((t) => t.name == image.payload['tool'])
          .firstOrNull;
      if (reference != null &&
          reference.id != driver.id &&
          !Math2DConstruction.dependsOn(reference, driver.id, _byId.values) &&
          (Math2DToolCatalog.all[tool]?.group == Math2DToolGroup.transforms ||
              tool == _T.fixedAngle)) {
        final input = _byId[image.dependencyIds.first];
        if (input == null) return null;
        final branch = image.payload['solution0'];
        final sweep = input.id == driver.id
            ? resolve(path)
            : _locus(branch is int ? solution(input, branch) : input, driver);
        if (sweep == null) return null;
        return _transform(
          tool == _T.fixedAngle ? _T.rotation : tool!,
          path,
          image.payload['line1'] == null
              ? reference
              : reference.copyWith(
                  payload: {
                    ...reference.payload,
                    'lineIndex': image.payload['line1'],
                  },
                ),
          image.parameters['input'],
          sweep: sweep,
        );
      }
    }
    _P? at(_P q) {
      final moved = Math2DConstruction.point(driver.id, q);
      final records = [..._byId.values, moved];
      if (dependent.payload['solution'] case final int index) {
        final locations = AdvancedScene(
          records,
          formulas: _formulas.values,
          left: left,
          right: right,
          bottom: bottom,
          top: top,
        ).resolve(_byId[dependent.id]!)?.points;
        if (locations == null || index >= locations.length) return null;
        return locations[index];
      } else {
        return Math2DConstruction.resolvePoint(dependent, records);
      }
    }

    final vertices = _vertices(path);
    if (vertices.length < 2) return null;
    if (path.kind == 'polygon') vertices.add(vertices.first);
    // An affine image of each edge is determined by its endpoints.
    final affine = <String, bool>{};
    bool isAffine(_R r) => affine.putIfAbsent(r.id, () {
      if (r.id == driver.id ||
          !Math2DConstruction.dependsOn(r, driver.id, _byId.values))
        return true;
      final linear =
          const {
            'midpoint',
            'equalVector',
            'regularPolygonVertex',
          }.contains(r.payload['rule']) ||
          const {
            'dilation',
            'centralSymmetry',
            'rotation',
            'fixedAngle',
            'translation',
            'vector',
            'equalVector',
          }.contains(r.payload['tool']);
      return linear &&
          r.dependencyIds.every(
            (id) => _byId[id] != null && isAffine(_byId[id]!),
          );
    });
    if (isAffine(image ?? dependent)) {
      final mapped = vertices.map(at).whereType<_P>().toList();
      if (mapped.length == vertices.length) {
        if (mapped.every((p) => p == mapped.first))
          return AdvancedShape(points: [mapped.first]);
        if (path.payload['tool'] == 'line')
          return _line(mapped.first, mapped.last - mapped.first);
        return AdvancedShape(
          ray: path.payload['tool'] == 'ray',
          paths: [mapped],
        );
      }
    }
    if (path.payload['tool'] == 'line' || path.payload['tool'] == 'ray') {
      final a = vertices.first, d = vertices.last - a;
      if (d.norm <= _eps) return null;
      final span =
          math.max(right - left, top - bottom) +
          (a - _P((right + left) / 2, (bottom + top) / 2)).norm;
      if (path.payload['tool'] == 'line') vertices[0] = a - d.unit * span;
      vertices[1] = a + d.unit * span;
    }
    final paths = <List<_P>>[];
    var trace = <_P>[];
    void finish() {
      if (trace.length > 1) paths.add(trace);
      trace = <_P>[];
    }

    // A pole can fall between samples. On a continuous branch, midpoint
    // error decreases with refinement. Never bridge an unresolved jump.
    void connect(_P a, _P b, _P p, _P q, int depth) {
      final mid = (a + b) * .5;
      final m = at(mid);
      if (m == null || !m.finite) {
        finish();
      } else if ((m - (p + q) * .5).norm > .45 * (p - q).norm + _eps) {
        if (depth < 10) {
          connect(a, mid, p, m, depth + 1);
          connect(mid, b, m, q, depth + 1);
          return;
        }
        finish();
      }
      trace.add(q);
    }

    for (var i = 1; i < vertices.length; i++) {
      _P? previous;
      for (final q in _sample(
        (s) => vertices[i - 1] + (vertices[i] - vertices[i - 1]) * s,
        math.max(4, 160 ~/ vertices.length),
      )) {
        final point = at(q);
        if (point == null || !point.finite) {
          finish();
        } else if (previous != null && trace.isNotEmpty) {
          connect(previous, q, trace.last, point, 0);
        } else {
          trace.add(point);
        }
        previous = q;
      }
    }
    finish();
    return AdvancedShape(paths: paths);
  }
}

AdvancedShape? _line(_P p, _P d, {List<_P> excluded = const []}) =>
    d.norm <= _eps
    ? null
    : AdvancedShape(
        excluded: excluded,
        lines: [
          [p, p + d],
        ],
      );
List<_P> _sample(_P Function(double) f, [int count = 256]) => [
  for (var i = 0; i <= count; i++) f(i / count),
];
