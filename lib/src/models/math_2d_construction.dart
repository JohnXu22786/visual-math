import 'dart:math' as math;

import 'math_2d_tool.dart';
import 'math_document_content.dart';

/// A point in either canvas logical pixels or 2D mathematical coordinates.
class Math2DPoint {
  const Math2DPoint(this.x, this.y);
  final double x;
  final double y;
  @override
  bool operator ==(Object other) =>
      other is Math2DPoint && x == other.x && y == other.y;
  @override
  int get hashCode => Object.hash(x, y);
}

/// The single aspect-correct mapping shared by 2D hit testing and painting.
class Math2DViewport {
  const Math2DViewport(
    this.xMin,
    this.yMin,
    this.xMax,
    this.yMax,
    this.width,
    this.height,
  );
  final double xMin, yMin, xMax, yMax, width, height;
  double get unitsPerPixel => (xMax - xMin) / width;
  Math2DPoint toMath(Math2DPoint point) => Math2DPoint(
    xMin + point.x * unitsPerPixel,
    yMax - point.y * unitsPerPixel,
  );
  Math2DPoint toCanvas(Math2DPoint point) => Math2DPoint(
    (point.x - xMin) / unitsPerPixel,
    (yMax - point.y) / unitsPerPixel,
  );
}

/// Constructors for portable 2D geometry stored in the document scene history.
abstract final class Math2DConstruction {
  static MathSceneRecord point(String id, Math2DPoint value, {String? label}) =>
      MathSceneRecord(
        id: id,
        kind: 'point',
        label: label,
        parameters: {'x': value.x, 'y': value.y},
        payload: const {'mode': '2D', 'geometry': 'point'},
      );

  static MathSceneRecord path({
    required String id,
    required Math2DToolId tool,
    required List<MathSceneRecord> points,
    bool rigid = false,
  }) {
    if (points.length < 2 || points.any((point) => point.kind != 'point')) {
      throw ArgumentError('A 2D path needs at least two point records.');
    }
    final polygon = const {
      Math2DToolId.polygon,
      Math2DToolId.regularPolygon,
      Math2DToolId.vectorPolygon,
      Math2DToolId.rigidPolygon,
    }.contains(tool);
    if (polygon && points.length < 3) {
      throw ArgumentError('A polygon needs at least three points.');
    }
    return MathSceneRecord(
      id: id,
      kind: polygon ? 'polygon' : 'path',
      dependencyIds: [for (final point in points) point.id],
      parameters: {
        for (var i = 0; i < points.length; i++) ...{
          'x$i': points[i].parameters['x']!,
          'y$i': points[i].parameters['y']!,
        },
      },
      style: {
        'color': 0xff2457c5,
        'strokeWidth': 2.0,
        'fillOpacity': polygon ? 0.12 : 0.0,
      },
      payload: {
        'mode': '2D',
        'tool': tool.name,
        'geometry': polygon ? 'polygon' : 'path',
        'closed': polygon,
        'rigid': rigid || tool == Math2DToolId.rigidPolygon,
      },
    );
  }

  static Math2DPoint resolvePoint(
    MathSceneRecord point,
    Iterable<MathSceneRecord> records,
  ) {
    final x = point.parameters['x'] ?? 0;
    final y = point.parameters['y'] ?? 0;
    if (point.payload['constraint'] != 'path' || point.dependencyIds.isEmpty) {
      return Math2DPoint(x, y);
    }
    final target = records
        .where((record) => record.id == point.dependencyIds.first)
        .firstOrNull;
    if (target == null || (target.kind != 'path' && target.kind != 'polygon')) {
      return Math2DPoint(x, y);
    }
    final vertices = _pathPoints(target, records);
    final segmentIndex = point.parameters['segment']?.toInt();
    final fraction = point.parameters['t'];
    if (segmentIndex != null && fraction != null && vertices.length >= 2) {
      final segmentCount = target.kind == 'polygon'
          ? vertices.length
          : vertices.length - 1;
      if (segmentIndex >= 0 && segmentIndex < segmentCount) {
        final start = vertices[segmentIndex];
        final end = vertices[(segmentIndex + 1) % vertices.length];
        return Math2DPoint(
          start.x + (end.x - start.x) * fraction,
          start.y + (end.y - start.y) * fraction,
        );
      }
    }
    return projectToPath(Math2DPoint(x, y), target, records);
  }

  static List<Math2DPoint> _pathPoints(
    MathSceneRecord path,
    Iterable<MathSceneRecord> records,
  ) {
    final byId = {for (final record in records) record.id: record};
    return [
      for (final id in path.dependencyIds)
        if (byId[id]?.kind == 'point')
          Math2DPoint(byId[id]!.parameters['x']!, byId[id]!.parameters['y']!),
    ];
  }

  static Math2DPoint projectToPath(
    Math2DPoint value,
    MathSceneRecord path,
    Iterable<MathSceneRecord> records,
  ) {
    final vertices = _pathPoints(path, records);
    if (vertices.length < 2) return value;
    var nearest = value;
    var distanceSquared = double.infinity;
    final pairs = <(Math2DPoint, Math2DPoint)>[
      for (var index = 0; index < vertices.length - 1; index++)
        (vertices[index], vertices[index + 1]),
      if (path.kind == 'polygon') (vertices.last, vertices.first),
    ];
    for (final (start, end) in pairs) {
      final dx = end.x - start.x;
      final dy = end.y - start.y;
      final lengthSquared = dx * dx + dy * dy;
      if (lengthSquared == 0) continue;
      final t =
          (((value.x - start.x) * dx + (value.y - start.y) * dy) /
                  lengthSquared)
              .clamp(0.0, 1.0);
      final candidate = Math2DPoint(start.x + dx * t, start.y + dy * t);
      final differenceX = value.x - candidate.x;
      final differenceY = value.y - candidate.y;
      final distance = differenceX * differenceX + differenceY * differenceY;
      if (distance < distanceSquared) {
        distanceSquared = distance;
        nearest = candidate;
      }
    }
    return nearest;
  }

  static MathSceneRecord? nearestPath(
    Math2DPoint canvasPoint,
    Iterable<MathSceneRecord> records,
    Math2DViewport viewport, {
    double tolerance = 12,
  }) {
    final mathPoint = viewport.toMath(canvasPoint);
    MathSceneRecord? nearest;
    var best = tolerance * viewport.unitsPerPixel;
    for (final path in records) {
      if ((path.kind != 'path' && path.kind != 'polygon') || !path.visible)
        continue;
      final candidate = projectToPath(mathPoint, path, records);
      final at = viewport.toCanvas(candidate);
      final distance = math.sqrt(
        math.pow(at.x - canvasPoint.x, 2) + math.pow(at.y - canvasPoint.y, 2),
      );
      if (distance <= tolerance && distance * viewport.unitsPerPixel < best) {
        nearest = path;
        best = distance * viewport.unitsPerPixel;
      }
    }
    return nearest;
  }

  static List<MathSceneRecord> regularPolygon({
    required String id,
    required MathSceneRecord first,
    required MathSceneRecord second,
    required int sides,
  }) {
    if (sides < 3 || sides > 64) throw ArgumentError.value(sides, 'sides');
    final start = Math2DPoint(first.parameters['x']!, first.parameters['y']!);
    final end = Math2DPoint(second.parameters['x']!, second.parameters['y']!);
    final edgeX = end.x - start.x;
    final edgeY = end.y - start.y;
    final edgeLength = math.sqrt(edgeX * edgeX + edgeY * edgeY);
    if (!edgeLength.isFinite || edgeLength == 0)
      throw ArgumentError('Regular polygon edge must be non-zero.');
    final centerDistance = edgeLength / (2 * math.tan(math.pi / sides));
    final center = Math2DPoint(
      (start.x + end.x) / 2 - edgeY / edgeLength * centerDistance,
      (start.y + end.y) / 2 + edgeX / edgeLength * centerDistance,
    );
    final startAngle = math.atan2(start.y - center.y, start.x - center.x);
    final radius = math.sqrt(
      math.pow(start.x - center.x, 2) + math.pow(start.y - center.y, 2),
    );
    final points = <MathSceneRecord>[first, second];
    for (var index = 2; index < sides; index++) {
      final angle = startAngle + index * 2 * math.pi / sides;
      points.add(
        point(
          '$id-p$index',
          Math2DPoint(
            center.x + radius * math.cos(angle),
            center.y + radius * math.sin(angle),
          ),
        ),
      );
    }
    return [
      ...points.skip(2),
      path(id: id, tool: Math2DToolId.regularPolygon, points: points),
    ];
  }

  static MathSceneRecord constrainToPath(
    String id,
    Math2DPoint value,
    MathSceneRecord path,
    Iterable<MathSceneRecord> records,
  ) {
    final projected = projectToPath(value, path, records);
    final vertices = _pathPoints(path, records);
    var segmentIndex = 0;
    var fraction = 0.0;
    var closest = double.infinity;
    for (var index = 0; index < vertices.length - 1; index++) {
      final start = vertices[index];
      final end = vertices[index + 1];
      final dx = end.x - start.x;
      final dy = end.y - start.y;
      final denominator = dx * dx + dy * dy;
      if (denominator == 0) continue;
      final t =
          (((projected.x - start.x) * dx + (projected.y - start.y) * dy) /
                  denominator)
              .clamp(0.0, 1.0);
      final x = start.x + t * dx;
      final y = start.y + t * dy;
      final differenceX = projected.x - x;
      final differenceY = projected.y - y;
      final distance = differenceX * differenceX + differenceY * differenceY;
      if (distance < closest) {
        closest = distance;
        segmentIndex = index;
        fraction = t;
      }
    }
    return MathSceneRecord(
      id: id,
      kind: 'point',
      dependencyIds: [path.id],
      parameters: {
        'x': projected.x,
        'y': projected.y,
        'segment': segmentIndex.toDouble(),
        't': fraction,
      },
      payload: const {'mode': '2D', 'geometry': 'point', 'constraint': 'path'},
    );
  }

  static MathSceneRecord detachPoint(
    MathSceneRecord point,
    Iterable<MathSceneRecord> records,
  ) {
    final resolved = resolvePoint(point, records);
    return MathSceneRecord(
      id: point.id,
      kind: 'point',
      parameters: {'x': resolved.x, 'y': resolved.y},
      style: point.style,
      visible: point.visible,
      label: point.label,
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
  }

  static MathSceneRecord? nearestPoint(
    Math2DPoint canvasPoint,
    Iterable<MathSceneRecord> records,
    Math2DViewport viewport, {
    double tolerance = 12,
  }) {
    MathSceneRecord? nearest;
    var distance = tolerance;
    for (final record in records) {
      if (record.kind != 'point' || record.payload['mode'] != '2D') continue;
      if (!record.parameters.containsKey('x') ||
          !record.parameters.containsKey('y'))
        continue;
      final resolved = resolvePoint(record, records);
      final location = viewport.toCanvas(resolved);
      final candidate = math.sqrt(
        math.pow(location.x - canvasPoint.x, 2) +
            math.pow(location.y - canvasPoint.y, 2),
      );
      if (candidate <= distance) {
        nearest = record;
        distance = candidate;
      }
    }
    return nearest;
  }
}
