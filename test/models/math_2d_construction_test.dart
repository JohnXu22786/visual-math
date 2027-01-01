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
}
