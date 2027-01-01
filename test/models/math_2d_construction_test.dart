import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/math_2d_construction.dart';
import 'package:visual_math/src/models/math_2d_tool.dart';
import 'package:visual_math/src/models/math_document_content.dart';

void main() {
  test(
    'maps logical canvas coordinates to an aspect-correct math viewport',
    () {
      const viewport = Math2DViewport(-10, -5, 10, 5, 400, 200);
      expect(
        viewport.toMath(const Math2DPoint(200, 100)),
        const Math2DPoint(0, 0),
      );
      expect(
        viewport.toCanvas(const Math2DPoint(5, -2.5)),
        const Math2DPoint(300, 150),
      );
    },
  );

  test('creates stable 2D records with referenced point IDs', () {
    final first = Math2DConstruction.point('p1', const Math2DPoint(1, 2));
    final second = Math2DConstruction.point('p2', const Math2DPoint(4, 6));
    final segment = Math2DConstruction.path(
      id: 's1',
      tool: Math2DToolId.segment,
      points: [first, second],
    );
    expect(segment.payload['mode'], '2D');
    expect(segment.dependencyIds, ['p1', 'p2']);
    expect(segment.payload.containsKey('vertices'), isFalse);
  });

  test('snaps to an existing point within logical pixel tolerance', () {
    final point = Math2DConstruction.point('p1', const Math2DPoint(1, 1));
    const viewport = Math2DViewport(0, 0, 10, 10, 100, 100);
    expect(
      Math2DConstruction.nearestPoint(
        const Math2DPoint(11, 89),
        [point],
        viewport,
        tolerance: 12,
      )?.id,
      'p1',
    );
    expect(
      Math2DConstruction.nearestPoint(
        const Math2DPoint(20, 80),
        [point],
        viewport,
        tolerance: 12,
      ),
      isNull,
    );
  });

  test('path references resolve through current point records after edits', () {
    final a = Math2DConstruction.point('a', const Math2DPoint(0, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(4, 0));
    final path = Math2DConstruction.path(
      id: 's',
      tool: Math2DToolId.segment,
      points: [a, b],
    );
    final attached = Math2DConstruction.constrainToPath(
      'q',
      const Math2DPoint(2, 3),
      path,
      [a, b, path],
    );
    expect(
      Math2DConstruction.resolvePoint(attached, [a, b, path]),
      const Math2DPoint(2, 0),
    );
    final movedB = b.copyWith(parameters: {'x': 4, 'y': 4});
    final movedPath = Math2DConstruction.path(
      id: 's',
      tool: Math2DToolId.segment,
      points: [a, movedB],
    );
    expect(
      Math2DConstruction.resolvePoint(attached, [a, movedB, movedPath]).y,
      closeTo(2, 1e-8),
    );
    expect(
      Math2DConstruction.detachPoint(attached, [
        a,
        movedB,
        movedPath,
      ]).dependencyIds,
      isEmpty,
    );
  });

  test('regular polygon respects requested side count and equal edges', () {
    final first = Math2DConstruction.point('a', const Math2DPoint(0, 0));
    final second = Math2DConstruction.point('b', const Math2DPoint(2, 0));
    final records = Math2DConstruction.regularPolygon(
      id: 'hex',
      first: first,
      second: second,
      sides: 6,
    );
    final points = [
      first,
      second,
      ...records.where((record) => record.kind == 'point'),
    ];
    expect(points, hasLength(6));
    final lengths = [
      for (var i = 0; i < points.length; i++)
        math.sqrt(
          math.pow(
                points[i].parameters['x']! -
                    points[(i + 1) % points.length].parameters['x']!,
                2,
              ) +
              math.pow(
                points[i].parameters['y']! -
                    points[(i + 1) % points.length].parameters['y']!,
                2,
              ),
        ),
    ];
    expect(lengths.every((length) => (length - 2).abs() < 1e-8), isTrue);
  });

  test('multiple record edits make one undo step', () {
    final history = MathSceneHistory();
    history.putAll([
      Math2DConstruction.point('a', const Math2DPoint(0, 0)),
      Math2DConstruction.point('b', const Math2DPoint(1, 1)),
    ]);
    expect(history.records, hasLength(2));
    expect(history.undo(), isTrue);
    expect(history.records, isEmpty);
    expect(history.undo(), isFalse);
  });

  test(
    'dependent points, lists, fixed segments, and equal vectors persist refs',
    () {
      final a = Math2DConstruction.point('a', const Math2DPoint(0, 0));
      final b = Math2DConstruction.point('b', const Math2DPoint(3, 0));
      final c = Math2DConstruction.point('c', const Math2DPoint(5, 4));
      final midpoint = Math2DConstruction.midpoint('m', a, b);
      expect(
        Math2DConstruction.resolvePoint(midpoint, [a, b]),
        const Math2DPoint(1.5, 0),
      );
      expect(Math2DConstruction.pointList('list', [a, b, c]).dependencyIds, [
        'a',
        'b',
        'c',
      ]);

      final fixed = Math2DConstruction.fixedLengthSegment('fixed', a, b);
      final fixedEnd = fixed.first;
      expect(fixedEnd.dependencyIds, ['a', 'b']);
      expect(
        Math2DConstruction.resolvePoint(fixedEnd, [a, b]).x,
        closeTo(3, 1e-8),
      );
      final movedDirection = b.copyWith(parameters: {'x': 0, 'y': 3});
      final rotated = Math2DConstruction.resolvePoint(fixedEnd, [
        a,
        movedDirection,
      ]);
      expect(rotated.x, closeTo(0, 1e-8));
      expect(rotated.y, closeTo(3, 1e-8));

      final vector = Math2DConstruction.equalVector('v', a, b, c);
      expect(vector.first.dependencyIds, ['a', 'b', 'c']);
      expect(
        Math2DConstruction.resolvePoint(vector.first, [a, b, c]),
        const Math2DPoint(8, 4),
      );
      expect(vector.last.payload['tool'], Math2DToolId.equalVector.name);
    },
  );

  test('line constructions retain dependencies and resolve live endpoints', () {
    final a = Math2DConstruction.point('a', const Math2DPoint(0, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(4, 0));
    final through = Math2DConstruction.point('c', const Math2DPoint(2, 3));
    for (final tool in [
      Math2DToolId.perpendicularLine,
      Math2DToolId.perpendicularBisector,
      Math2DToolId.parallelLine,
      Math2DToolId.angleBisector,
    ]) {
      final inputs = tool == Math2DToolId.perpendicularBisector
          ? [a, b]
          : [a, b, through];
      final result = Math2DConstruction.constructionLine(
        id: tool.name,
        tool: tool,
        inputs: inputs,
      );
      final path = result.last;
      expect(path.dependencyIds, hasLength(2));
      expect(
        result.take(2).map((endpoint) => endpoint.dependencyIds),
        everyElement(orderedEquals(inputs.map((p) => p.id))),
      );
      expect(
        Math2DConstruction.resolvePoint(result.first, inputs).x.isFinite,
        isTrue,
      );
    }
  });

  test('path projection handles extensions and a polygon closing edge', () {
    final a = Math2DConstruction.point('a', const Math2DPoint(0, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(2, 0));
    final line = Math2DConstruction.path(
      id: 'line',
      tool: Math2DToolId.line,
      points: [a, b],
    );
    final ray = Math2DConstruction.path(
      id: 'ray',
      tool: Math2DToolId.ray,
      points: [a, b],
    );
    expect(
      Math2DConstruction.projectToPath(const Math2DPoint(5, 3), line, [
        a,
        b,
        line,
      ]),
      const Math2DPoint(5, 0),
    );
    expect(
      Math2DConstruction.projectToPath(const Math2DPoint(-5, 3), ray, [
        a,
        b,
        ray,
      ]),
      const Math2DPoint(0, 0),
    );

    final c = Math2DConstruction.point('c', const Math2DPoint(2, 2));
    final polygon = Math2DConstruction.path(
      id: 'poly',
      tool: Math2DToolId.polygon,
      points: [a, b, c],
    );
    final attached = Math2DConstruction.constrainToPath(
      'attached',
      const Math2DPoint(0.4, 1.5),
      polygon,
      [a, b, c, polygon],
    );
    expect(attached.parameters['segment'], 2);
    expect(
      Math2DConstruction.resolvePoint(attached, [a, b, c, polygon]).x,
      closeTo(0.95, 1e-8),
    );
    expect(
      Math2DConstruction.resolvePoint(attached, [a, b, c, polygon]).y,
      closeTo(0.95, 1e-8),
    );
  });

  test(
    'degenerate paths hit only at their vertex and vector polygons are rigid',
    () {
      final first = Math2DConstruction.point('a', const Math2DPoint(1, 1));
      final second = Math2DConstruction.point('b', const Math2DPoint(1, 1));
      final segment = Math2DConstruction.path(
        id: 'zero',
        tool: Math2DToolId.segment,
        points: [first, second],
      );
      expect(
        Math2DConstruction.nearestPath(const Math2DPoint(200, 120), [
          first,
          second,
          segment,
        ], const Math2DViewport(-10, -6, 10, 6, 400, 240)),
        isNull,
      );
      final third = Math2DConstruction.point('c', const Math2DPoint(2, 3));
      final vectorPolygon = Math2DConstruction.path(
        id: 'vectors',
        tool: Math2DToolId.vectorPolygon,
        points: [
          first,
          Math2DConstruction.point('d', const Math2DPoint(3, 1)),
          third,
        ],
      );
      expect(vectorPolygon.payload['rigid'], isTrue);
    },
  );

  test('derived points resolve dependency chains and regular polygons stay regular', () {
    final a = Math2DConstruction.point('a', const Math2DPoint(0, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(2, 0));
    final c = Math2DConstruction.point('c', const Math2DPoint(0, 2));
    final middle = Math2DConstruction.midpoint('m', a, b);
    final nested = Math2DConstruction.midpoint('n', middle, c);
    final movedA = a.copyWith(parameters: {'x': 2, 'y': 0});
    expect(
      Math2DConstruction.resolvePoint(nested, [movedA, b, c, middle, nested]),
      const Math2DPoint(1, 1),
    );

    final regular = Math2DConstruction.regularPolygon(
      id: 'r',
      first: a,
      second: b,
      sides: 5,
    );
    final movedB = b.copyWith(parameters: {'x': 0, 'y': 2});
    final regularPoints = [
      a,
      movedB,
      ...regular.where((record) => record.kind == 'point'),
    ];
    final resolvedPoints = [
      for (final point in regularPoints)
        Math2DConstruction.resolvePoint(point, regularPoints),
    ];
    final lengths = [
      for (var index = 0; index < resolvedPoints.length; index++)
        math.sqrt(
          math.pow(
                resolvedPoints[index].x -
                    resolvedPoints[(index + 1) % resolvedPoints.length].x,
                2,
              ) +
              math.pow(
                resolvedPoints[index].y -
                    resolvedPoints[(index + 1) % resolvedPoints.length].y,
                2,
              ),
        ),
    ];
    expect(lengths.every((length) => (length - 2).abs() < 1e-8), isTrue);
    expect(
      Math2DConstruction.dependsOn(regular.last, a.id, [a, b, ...regular]),
      isTrue,
    );
  });

  test('line clipping handles offscreen infinite lines and rays', () {
    final clipped = Math2DConstruction.clipLineToRect(
      const Math2DPoint(500, 120),
      const Math2DPoint(600, 120),
      400,
      240,
    );
    expect(clipped, const [Math2DPoint(0, 120), Math2DPoint(400, 120)]);
    expect(
      Math2DConstruction.clipLineToRect(
        const Math2DPoint(500, 120),
        const Math2DPoint(600, 120),
        400,
        240,
        ray: true,
      ),
      isNull,
    );
  });

  test('path and point list reject vertex counts above the scene limit', () {
    final points = [
      for (var index = 0; index < 129; index++)
        Math2DConstruction.point('p$index', Math2DPoint(index.toDouble(), 0)),
    ];
    expect(
      () => Math2DConstruction.path(
        id: 'too-many',
        tool: Math2DToolId.polyline,
        points: points,
      ),
      throwsArgumentError,
    );
    expect(
      () => Math2DConstruction.pointList('too-many', points),
      throwsArgumentError,
    );
  });

  test(
    'detaching a point keeps complex representation and custom metadata',
    () {
      final point = MathSceneRecord(
        id: 'complex',
        kind: 'point',
        dependencyIds: const ['path'],
        parameters: const {'x': 2, 'y': 3, 'segment': 0, 't': 0.5},
        style: const {'color': 0xff123456, 'radius': 8.0},
        label: 'z',
        payload: const {
          'mode': '2D',
          'geometry': 'point',
          'constraint': 'path',
          'representation': 'complex',
          'showLabel': true,
          'custom': 'kept',
        },
      );
      final path = Math2DConstruction.path(
        id: 'path',
        tool: Math2DToolId.segment,
        points: [
          Math2DConstruction.point('a', const Math2DPoint(0, 0)),
          Math2DConstruction.point('b', const Math2DPoint(4, 0)),
        ],
      );
      final detached = Math2DConstruction.detachPoint(point, [
        Math2DConstruction.point('a', const Math2DPoint(0, 0)),
        Math2DConstruction.point('b', const Math2DPoint(4, 0)),
        path,
        point,
      ]);
      expect(detached.label, 'z');
      expect(detached.style, point.style);
      expect(detached.payload['representation'], 'complex');
      expect(detached.payload['custom'], 'kept');
      expect(detached.payload.containsKey('constraint'), isFalse);
    },
  );

  test('segment clipping bounds very large preview coordinates', () {
    expect(
      Math2DConstruction.clipSegmentToRect(
        const Math2DPoint(-1e12, 120),
        const Math2DPoint(1e12, 120),
        400,
        240,
      ),
      const [Math2DPoint(0, 120), Math2DPoint(400, 120)],
    );
    expect(
      Math2DConstruction.clipSegmentToRect(
        const Math2DPoint(double.nan, 0),
        const Math2DPoint(1, 1),
        400,
        240,
      ),
      isNull,
    );
  });

  test('fixed-length endpoint retains its direction if inputs coincide', () {
    final start = Math2DConstruction.point('start', const Math2DPoint(0, 0));
    final direction = Math2DConstruction.point(
      'direction',
      const Math2DPoint(2, 0),
    );
    final construction = Math2DConstruction.fixedLengthSegment(
      'fixed',
      start,
      direction,
    );
    final endpoint = construction.first;
    final coincidentDirection = direction.copyWith(
      parameters: const {'x': 0, 'y': 0},
    );
    final resolved = Math2DConstruction.resolvePoint(endpoint, [
      start,
      coincidentDirection,
      endpoint,
    ]);
    expect(resolved, const Math2DPoint(2, 0));
  });
}
