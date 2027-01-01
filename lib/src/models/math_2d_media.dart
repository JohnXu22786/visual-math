import 'dart:math' as math;
import 'dart:ui';

import 'math_2d_construction.dart';
import 'math_2d_tool.dart';
import 'math_document_content.dart';

abstract final class Math2DMedia {
  static const tools = {
    Math2DToolId.image,
    Math2DToolId.text,
    Math2DToolId.button,
    Math2DToolId.checkbox,
    Math2DToolId.inputField,
  };

  static bool validPath(MathSceneRecord path, Set<String> pointIds) =>
      (path.kind == 'path' || path.kind == 'polygon') &&
      path.dependencyIds.toSet().length >= (path.kind == 'polygon' ? 3 : 2) &&
      path.dependencyIds.every(pointIds.contains);

  static String relation(
    MathSceneRecord first,
    MathSceneRecord second,
    List<MathSceneRecord> records,
  ) {
    final pointIds = {
      for (final r in records)
        if (r.kind == 'point') r.id,
    };
    if ([
      first,
      second,
    ].any((r) => r.kind != 'point' && !validPath(r, pointIds)))
      return '对象无效';
    const tolerance = 1e-7;
    Offset offset(Math2DPoint p) => Offset(p.x, p.y);
    Math2DPoint point(MathSceneRecord r) =>
        Math2DConstruction.resolvePoint(r, records);
    if (first.kind == 'point' || second.kind == 'point') {
      final p = point(first.kind == 'point' ? first : second);
      final other = first.kind == 'point' ? second : first;
      if (other.kind == 'point')
        return (offset(p) - offset(point(other))).distance <= tolerance
            ? '两点重合'
            : '两点不重合';
      final nearest = Math2DConstruction.projectToPath(p, other, records);
      return (offset(p) - offset(nearest)).distance <= tolerance
          ? '点在对象上'
          : '点不在对象上';
    }
    final byId = {for (final r in records) r.id: r};
    Offset? direction(MathSceneRecord r) {
      if (r.dependencyIds.length != 2) return null;
      final a = byId[r.dependencyIds.first], b = byId[r.dependencyIds.last];
      if (a == null || b == null) return null;
      final d = offset(point(b)) - offset(point(a));
      return d.distance.isFinite && d.distance > 0 ? d : null;
    }

    final a = direction(first), b = direction(second);
    if (a == null || b == null) return '请选择点或非退化的直线、射线、线段';
    final u = a / a.distance, v = b / b.distance;
    final parallel = (u.dx * v.dy - u.dy * v.dx).abs() <= tolerance;
    final perpendicular = (u.dx * v.dx + u.dy * v.dy).abs() <= tolerance;
    bool finite(MathSceneRecord r) =>
        !const {'line', 'ray'}.contains(r.payload['tool']);
    final equal =
        (a.distance - b.distance).abs() <=
        tolerance * math.max(a.distance, b.distance);
    return [
      if (parallel) '平行' else if (perpendicular) '垂直' else '既不平行也不垂直',
      if (finite(first) && finite(second)) equal ? '等长' : '不等长',
    ].join(' · ');
  }

  // Simplify in screen pixels so zoom does not change recognition thresholds.
  static List<MathSceneRecord> stroke(
    String id,
    List<Offset> samples,
    Math2DViewport viewport, {
    required bool recognize,
  }) {
    if (samples.length < 2) return [];
    Math2DPoint world(Offset p) => viewport.toMath(Math2DPoint(p.dx, p.dy));
    var bounds = Rect.fromPoints(samples.first, samples.last);
    for (final p in samples) {
      bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
    }
    final scale = bounds.longestSide;
    if (scale < 2) return [];
    final closed = (samples.last - samples.first).distance < scale * .18;
    if (recognize &&
        closed &&
        samples.length >= 9 &&
        bounds.shortestSide > scale * .75) {
      final radius = (bounds.width + bounds.height) / 4;
      if (samples.every(
        (p) => ((p - bounds.center).distance - radius).abs() < radius * .19,
      )) {
        final c = world(bounds.center);
        return [
          MathSceneRecord(
            id: id,
            kind: 'circleSketch',
            parameters: {
              'x': c.x,
              'y': c.y,
              'radius': radius * viewport.unitsPerPixel,
            },
            payload: const {'mode': '2D', 'geometry': 'media'},
          ),
        ];
      }
    }
    if (recognize) {
      final corners = <Offset>[samples.first];
      void simplify(int from, int to) {
        if (corners.length > 10) return;
        final origin = samples[from], d = samples[to] - origin;
        var maxError = scale * .055;
        var split = -1;
        for (var i = from + 1; i < to; i++) {
          final p = samples[i] - origin;
          final t = d.distanceSquared == 0
              ? 0.0
              : ((p.dx * d.dx + p.dy * d.dy) / d.distanceSquared).clamp(
                  0.0,
                  1.0,
                );
          final error = (p - d * t).distance;
          if (error > maxError) {
            maxError = error;
            split = i;
          }
        }
        if (split < 0) {
          corners.add(samples[to]);
          return;
        }
        simplify(from, split);
        simplify(split, to);
      }

      simplify(0, samples.length - 1);
      if (closed) corners.removeLast();
      if ((closed && corners.length >= 3 && corners.length <= 8) ||
          (!closed && corners.length == 2)) {
        final vertices = [
          for (var i = 0; i < corners.length; i++)
            Math2DConstruction.point('$id-$i', world(corners[i])),
        ];
        return [
          ...vertices,
          Math2DConstruction.path(
            id: id,
            tool: closed ? Math2DToolId.polygon : Math2DToolId.segment,
            points: vertices,
          ),
        ];
      }
      return [];
    }
    final start = world(samples.first);
    return [
      MathSceneRecord(
        id: id,
        kind: 'pen',
        parameters: {'x': start.x, 'y': start.y},
        payload: {
          'mode': '2D',
          'geometry': 'media',
          'points': [
            for (final p in samples)
              [
                (p.dx - samples.first.dx) * viewport.unitsPerPixel,
                (p.dy - samples.first.dy) * viewport.unitsPerPixel,
              ],
          ],
        },
      ),
    ];
  }
}
