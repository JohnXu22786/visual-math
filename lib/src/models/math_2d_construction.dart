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

  static MathSceneRecord complexPoint(String id, Math2DPoint value) =>
      MathSceneRecord(
        id: id,
        kind: 'point',
        parameters: {'x': value.x, 'y': value.y},
        payload: const {
          'mode': '2D',
          'geometry': 'point',
          'representation': 'complex',
        },
      );

  static MathSceneRecord midpoint(
    String id,
    MathSceneRecord first,
    MathSceneRecord second,
  ) => MathSceneRecord(
    id: id,
    kind: 'point',
    dependencyIds: [first.id, second.id],
    parameters: {
      'x': ((first.parameters['x'] ?? 0) + (second.parameters['x'] ?? 0)) / 2,
      'y': ((first.parameters['y'] ?? 0) + (second.parameters['y'] ?? 0)) / 2,
    },
    payload: const {'mode': '2D', 'geometry': 'point', 'rule': 'midpoint'},
  );

  static MathSceneRecord pointList(String id, List<MathSceneRecord> points) {
    if (points.length < 2 || points.any((point) => point.kind != 'point')) {
      throw ArgumentError('A point list needs at least two point records.');
    }
    return MathSceneRecord(
      id: id,
      kind: 'point-list',
      dependencyIds: [for (final point in points) point.id],
      parameters: {
        for (var index = 0; index < points.length; index++) ...{
          'x$index': points[index].parameters['x']!,
          'y$index': points[index].parameters['y']!,
        },
      },
      payload: const {'mode': '2D', 'geometry': 'point-list'},
    );
  }

  static MathSceneRecord slider(
    String id, {
    required String name,
    required double value,
    required double min,
    required double max,
    required double step,
  }) => MathSceneRecord(
    id: id,
    kind: 'slider',
    label: name,
    parameters: {'value': value, 'min': min, 'max': max, 'step': step},
    payload: {'mode': '2D', 'geometry': 'slider', 'parameter': name},
  );

  static List<MathSceneRecord> fixedLengthSegment(
    String id,
    MathSceneRecord first,
    MathSceneRecord directionPoint,
  ) {
    final dx = directionPoint.parameters['x']! - first.parameters['x']!;
    final dy = directionPoint.parameters['y']! - first.parameters['y']!;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length == 0)
      throw ArgumentError('A fixed segment must have non-zero length.');
    final endpoint = MathSceneRecord(
      id: '$id-end',
      kind: 'point',
      dependencyIds: [first.id, directionPoint.id],
      parameters: {
        'x': directionPoint.parameters['x']!,
        'y': directionPoint.parameters['y']!,
        'length': length,
      },
      payload: const {'mode': '2D', 'geometry': 'point', 'rule': 'fixedLength'},
    );
    final pathRecord = path(
      id: id,
      tool: Math2DToolId.segment,
      points: [first, endpoint],
    );
    return [
      endpoint,
      pathRecord.copyWith(
        payload: {
          ...pathRecord.payload,
          'tool': Math2DToolId.fixedLengthSegment.name,
          'fixedLength': length,
        },
      ),
    ];
  }

  static List<MathSceneRecord> equalVector(
    String id,
    MathSceneRecord sourceStart,
    MathSceneRecord sourceEnd,
    MathSceneRecord destinationStart,
  ) {
    final endpoint = MathSceneRecord(
      id: '$id-end',
      kind: 'point',
      dependencyIds: [sourceStart.id, sourceEnd.id, destinationStart.id],
      parameters: {
        'x':
            destinationStart.parameters['x']! +
            sourceEnd.parameters['x']! -
            sourceStart.parameters['x']!,
        'y':
            destinationStart.parameters['y']! +
            sourceEnd.parameters['y']! -
            sourceStart.parameters['y']!,
      },
      payload: const {'mode': '2D', 'geometry': 'point', 'rule': 'equalVector'},
    );
    final pathRecord = path(
      id: id,
      tool: Math2DToolId.vector,
      points: [destinationStart, endpoint],
    );
    return [
      endpoint,
      pathRecord.copyWith(
        payload: {...pathRecord.payload, 'tool': Math2DToolId.equalVector.name},
      ),
    ];
  }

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
    if (point.payload['rule'] == 'midpoint' &&
        point.dependencyIds.length == 2) {
      final byId = {for (final record in records) record.id: record};
      final first = byId[point.dependencyIds.first];
      final second = byId[point.dependencyIds.last];
      if (first != null && second != null) {
        return Math2DPoint(
          ((first.parameters['x'] ?? 0) + (second.parameters['x'] ?? 0)) / 2,
          ((first.parameters['y'] ?? 0) + (second.parameters['y'] ?? 0)) / 2,
        );
      }
    }
    final rule = point.payload['rule'];
    if (rule == 'fixedLength' && point.dependencyIds.length == 2) {
      final byId = {for (final record in records) record.id: record};
      final start = byId[point.dependencyIds.first];
      final direction = byId[point.dependencyIds.last];
      if (start != null && direction != null) {
        final dx =
            (direction.parameters['x'] ?? 0) - (start.parameters['x'] ?? 0);
        final dy =
            (direction.parameters['y'] ?? 0) - (start.parameters['y'] ?? 0);
        final length = math.sqrt(dx * dx + dy * dy);
        final fixed = point.parameters['length'] ?? 0;
        if (length > 0)
          return Math2DPoint(
            (start.parameters['x'] ?? 0) + dx / length * fixed,
            (start.parameters['y'] ?? 0) + dy / length * fixed,
          );
      }
    }
    if (rule == 'equalVector' && point.dependencyIds.length == 3) {
      final byId = {for (final record in records) record.id: record};
      final first = byId[point.dependencyIds[0]];
      final last = byId[point.dependencyIds[1]];
      final destination = byId[point.dependencyIds[2]];
      if (first != null && last != null && destination != null) {
        return Math2DPoint(
          (destination.parameters['x'] ?? 0) +
              (last.parameters['x'] ?? 0) -
              (first.parameters['x'] ?? 0),
          (destination.parameters['y'] ?? 0) +
              (last.parameters['y'] ?? 0) -
              (first.parameters['y'] ?? 0),
        );
      }
    }
    if (rule == Math2DToolId.parallelLine.name ||
        rule == Math2DToolId.perpendicularLine.name ||
        rule == Math2DToolId.perpendicularBisector.name ||
        rule == Math2DToolId.angleBisector.name) {
      final byId = {for (final record in records) record.id: record};
      final dependencies = [
        for (final id in point.dependencyIds)
          if (byId[id] != null) byId[id]!,
      ];
      if (dependencies.length >= 2) {
        final start = dependencies[0];
        final end = dependencies[1];
        var dx = (end.parameters['x'] ?? 0) - (start.parameters['x'] ?? 0);
        var dy = (end.parameters['y'] ?? 0) - (start.parameters['y'] ?? 0);
        var anchorX = 0.0;
        var anchorY = 0.0;
        if (rule == Math2DToolId.perpendicularBisector.name) {
          anchorX =
              ((start.parameters['x'] ?? 0) + (end.parameters['x'] ?? 0)) / 2;
          anchorY =
              ((start.parameters['y'] ?? 0) + (end.parameters['y'] ?? 0)) / 2;
          final oldX = dx;
          dx = -dy;
          dy = oldX;
        } else if (rule == Math2DToolId.angleBisector.name &&
            dependencies.length == 3) {
          final vertex = dependencies[1];
          final firstX =
              (dependencies[0].parameters['x'] ?? 0) -
              (vertex.parameters['x'] ?? 0);
          final firstY =
              (dependencies[0].parameters['y'] ?? 0) -
              (vertex.parameters['y'] ?? 0);
          final lastX =
              (dependencies[2].parameters['x'] ?? 0) -
              (vertex.parameters['x'] ?? 0);
          final lastY =
              (dependencies[2].parameters['y'] ?? 0) -
              (vertex.parameters['y'] ?? 0);
          final firstLength = math.sqrt(firstX * firstX + firstY * firstY);
          final lastLength = math.sqrt(lastX * lastX + lastY * lastY);
          if (firstLength == 0 || lastLength == 0) return Math2DPoint(x, y);
          dx = firstX / firstLength + lastX / lastLength;
          dy = firstY / firstLength + lastY / lastLength;
          final length = math.sqrt(dx * dx + dy * dy);
          if (length == 0) return Math2DPoint(x, y);
          dx /= length;
          dy /= length;
          anchorX = vertex.parameters['x'] ?? 0;
          anchorY = vertex.parameters['y'] ?? 0;
        } else {
          final anchor = dependencies.last;
          anchorX = anchor.parameters['x'] ?? 0;
          anchorY = anchor.parameters['y'] ?? 0;
          if (rule == Math2DToolId.perpendicularLine.name) {
            final oldX = dx;
            dx = -dy;
            dy = oldX;
          }
        }
        final length = math.sqrt(dx * dx + dy * dy);
        if (length == 0) return Math2DPoint(x, y);
        final sign = (point.payload['direction'] as num?)?.toDouble() ?? 1;
        return Math2DPoint(
          anchorX + dx / length * sign * 1000,
          anchorY + dy / length * sign * 1000,
        );
      }
    }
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

  static List<MathSceneRecord> constructionLine({
    required String id,
    required Math2DToolId tool,
    required List<MathSceneRecord> inputs,
  }) {
    final expected = tool == Math2DToolId.perpendicularBisector ? 2 : 3;
    if (inputs.length != expected)
      throw ArgumentError('Unexpected construction points.');
    final a = Math2DPoint(
      inputs[0].parameters['x']!,
      inputs[0].parameters['y']!,
    );
    final b = Math2DPoint(
      inputs[1].parameters['x']!,
      inputs[1].parameters['y']!,
    );
    final anchor = tool == Math2DToolId.perpendicularBisector
        ? Math2DPoint((a.x + b.x) / 2, (a.y + b.y) / 2)
        : Math2DPoint(inputs[2].parameters['x']!, inputs[2].parameters['y']!);
    var dx = b.x - a.x;
    var dy = b.y - a.y;
    if (dx == 0 && dy == 0)
      throw ArgumentError('Construction line needs distinct defining points.');
    if (tool == Math2DToolId.perpendicularLine ||
        tool == Math2DToolId.perpendicularBisector) {
      final swap = dx;
      dx = -dy;
      dy = swap;
    }
    if (tool == Math2DToolId.angleBisector) {
      final vertex = Math2DPoint(
        inputs[1].parameters['x']!,
        inputs[1].parameters['y']!,
      );
      final first = Math2DPoint(a.x - vertex.x, a.y - vertex.y);
      final last = Math2DPoint(
        inputs[2].parameters['x']! - vertex.x,
        inputs[2].parameters['y']! - vertex.y,
      );
      final firstLength = math.sqrt(first.x * first.x + first.y * first.y);
      final lastLength = math.sqrt(last.x * last.x + last.y * last.y);
      if (firstLength == 0 || lastLength == 0)
        throw ArgumentError('Angle needs distinct points.');
      dx = first.x / firstLength + last.x / lastLength;
      dy = first.y / firstLength + last.y / lastLength;
      if (dx.abs() + dy.abs() < 1e-10)
        throw ArgumentError(
          'Angle bisector is undefined for a straight angle.',
        );
      final distance = math.sqrt(dx * dx + dy * dy);
      dx /= distance;
      dy /= distance;
      final idBase = id;
      final firstEndpoint = MathSceneRecord(
        id: '$idBase-a',
        kind: 'point',
        dependencyIds: [inputs[0].id, inputs[1].id, inputs[2].id],
        parameters: {'x': vertex.x - dx * 1000, 'y': vertex.y - dy * 1000},
        payload: const {
          'mode': '2D',
          'geometry': 'point',
          'rule': 'angleBisector',
          'direction': -1,
        },
      );
      final secondEndpoint = MathSceneRecord(
        id: '$idBase-b',
        kind: 'point',
        dependencyIds: [inputs[0].id, inputs[1].id, inputs[2].id],
        parameters: {'x': vertex.x + dx * 1000, 'y': vertex.y + dy * 1000},
        payload: const {
          'mode': '2D',
          'geometry': 'point',
          'rule': 'angleBisector',
          'direction': 1,
        },
      );
      return [
        firstEndpoint,
        secondEndpoint,
        path(
          id: id,
          tool: Math2DToolId.line,
          points: [firstEndpoint, secondEndpoint],
        ),
      ];
    }
    final length = math.sqrt(dx * dx + dy * dy);
    dx /= length;
    dy /= length;
    final endpoints = <MathSceneRecord>[
      for (final sign in [-1, 1])
        MathSceneRecord(
          id: '$id-${sign < 0 ? 'a' : 'b'}',
          kind: 'point',
          dependencyIds: [for (final input in inputs) input.id],
          parameters: {
            'x': anchor.x + dx * sign * 1000,
            'y': anchor.y + dy * sign * 1000,
          },
          payload: {
            'mode': '2D',
            'geometry': 'point',
            'rule': tool.name,
            'direction': sign,
          },
        ),
    ];
    return [
      ...endpoints,
      path(id: id, tool: Math2DToolId.line, points: endpoints),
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
