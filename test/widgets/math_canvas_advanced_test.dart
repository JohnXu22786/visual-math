import 'dart:math' as math;

import 'package:flutter/material.dart' hide Viewport;
import 'package:visual_math/visual_math.dart'
    show
        Camera3D,
        ConstructionTool,
        FormulaEntry,
        MathExpression,
        MathDrawingDocument,
        MathDrawingSnapshot,
        ProjectionType,
        ViewMode,
        Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/math_2d_advanced.dart';
import 'package:visual_math/src/models/math_2d_construction.dart';
import 'package:visual_math/src/models/math_2d_tool.dart';
import 'package:visual_math/src/models/math_document_content.dart';
import 'package:visual_math/src/widgets/math_canvas.dart';

typedef T = Math2DToolId;
typedef R = MathSceneRecord;
typedef C = Math2DConstruction;
void main() {
  final batches = <List<R>>[];
  final deleted = <String>[];
  Future<void> open(
    WidgetTester tester,
    T t, [
    List<R> records = const [],
    String? fn,
  ]) async {
    batches.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 400,
            child: MathCanvas(
              key: ValueKey(t),
              initialExpression: fn,
              constructionRecords: records,
              constructionTool: t,
              onConstructionDeleted: deleted.add,
              onConstructionCommitted: batches.add,
              onConstructionUpdated: (r) => batches.add([r]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  MathDrawingSnapshot reopen(T t, List<R> records, [String? fn]) {
    final document = MathDrawingDocument(
      name: t.name,
      drawing: MathDrawingSnapshot(
        formulas: [
          if (fn != null)
            FormulaEntry(
              id: 'initial:$fn',
              rawExpression: fn,
              color: Colors.blue,
            ),
        ],
        parameters: const {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: const [],
        sceneRecords: records,
      ),
    );
    return MathDrawingDocument.decode(document.encode()).drawing;
  }

  const o = Offset(160, 200),
      x = Offset(208, 200),
      w = Offset(112, 200),
      y = Offset(160, 152),
      s = Offset(160, 248),
      edge = Offset(240, 200);
  testWidgets('an exact rotated point wins over a nearby source', (
    tester,
  ) async {
    final a = C.point('a', const Math2DPoint(3, 0));
    final center = C.point('center', const Math2DPoint(0, 0));
    final rotated = AdvancedScene.record('rotated', T.rotation, [
      a,
      center,
    ], 10);
    await open(tester, T.circleCenterPoint, [a, center, rotated]);
    await tester.tapAt(o + Offset.fromDirection(-math.pi / 18, 48));
    await tester.pumpAndSettle();
    await tester.tapAt(y);
    await tester.pumpAndSettle();
    expect(batches.single.last.dependencyIds.first, rotated.id);
  });

  testWidgets('basic gestures reopen with live endpoints and complete paths', (
    tester,
  ) async {
    final a = C.point('a', const Math2DPoint(-3, 0)),
        b = C.point('b', const Math2DPoint(3, 0));
    final line = C.path(id: 'line', tool: T.line, points: [a, b]);
    for (final (tools, taps, inputs) in <(List<T>, List<Offset>, List<R>)>[
      ([T.complexPoint], [y], []),
      ([T.pointOnObject], [o], [a, b, line]),
      ([T.perpendicularLine, T.parallelLine], [y, o], [a, b, line]),
      (
        [
          T.midpoint,
          T.perpendicularBisector,
          T.segment,
          T.line,
          T.ray,
          T.vector,
          T.fixedLengthSegment,
          T.regularPolygon,
        ],
        [w, x],
        [],
      ),
      ([T.angleBisector, T.equalVector], [w, o, y], []),
      (
        [T.polyline, T.list, T.polygon, T.vectorPolygon, T.rigidPolygon],
        [w, x, y, w],
        [],
      ),
    ]) {
      for (final t in tools) {
        await open(tester, t, inputs);
        for (final at in taps) {
          await tester.tapAt(at);
          await tester.pumpAndSettle();
        }
        expect(batches, hasLength(1), reason: t.name);
        final restored = reopen(t, [...inputs, ...batches.single]).sceneRecords;
        final output = restored.last;
        final byId = {for (final r in restored) r.id: r};
        if (t == T.complexPoint) {
          expect(output.payload['representation'], 'complex');
          expect(C.resolvePoint(output, restored), const Math2DPoint(0, 3));
        } else if (t == T.pointOnObject || t == T.midpoint) {
          expect(output.dependencyIds, hasLength(t == T.midpoint ? 2 : 1));
          expect(C.resolvePoint(output, restored), const Math2DPoint(0, 0));
        } else {
          final vertices = C.resolvePoints(
            output.dependencyIds.map((id) => byId[id]!),
            restored,
          );
          final count = switch (t) {
            T.regularPolygon => 6,
            T.polyline ||
            T.list ||
            T.polygon ||
            T.vectorPolygon ||
            T.rigidPolygon => 3,
            _ => 2,
          };
          expect(vertices.toSet(), hasLength(count), reason: t.name);
          if (t == T.equalVector)
            expect(vertices.last, const Math2DPoint(3, 3));
          if (t == T.perpendicularLine)
            expect(vertices.first.x, vertices.last.x);
          if (t == T.parallelLine) expect(vertices.first.y, vertices.last.y);
          if (t == T.list) expect(output.kind, 'point-list');
        }
        await open(tester, T.move, restored);
      }
    }
  });

  testWidgets(
    'style copy, label and visibility edits persist on the target alone',
    (tester) async {
      final a = C
          .point('a', const Math2DPoint(-3, 0))
          .copyWith(style: {'color': 0xff112233});
      final b = C.point('b', const Math2DPoint(3, 0), label: 'B');
      var records = [a, b];
      for (final t in [T.copyStyle, T.toggleLabels, T.toggleObject]) {
        await open(tester, t, records);
        if (t == T.copyStyle) await tester.tapAt(w);
        await tester.tapAt(x);
        await tester.pumpAndSettle();
        expect(batches.single.single.id, 'b');
        records = reopen(t, [a, batches.single.single]).sceneRecords;
      }
      expect(records.last.style, a.style);
      expect(records.last.parameters, b.parameters);
      expect(records.last.label, 'B');
      expect(records.last.payload['showLabel'], isFalse);
      expect(records.last.visible, isFalse);
      expect(records.first.visible, isTrue);
    },
  );

  testWidgets('detaching a reopened point preserves its moved coordinates', (
    tester,
  ) async {
    const tool = T.attachDetachPoint;
    final a = C.point('a', const Math2DPoint(-3, 0));
    final b = C.point('b', const Math2DPoint(3, 0));
    final edge = C.path(id: 'edge', tool: T.segment, points: [a, b]);
    final base = [a, b, edge];
    await open(tester, tool, [...base, C.point('p', const Math2DPoint(0, 0))]);
    await tester.tapAt(o);
    await tester.pumpAndSettle();
    final attached = reopen(tool, [
      ...base,
      batches.single.single,
    ]).sceneRecords;
    expect(attached.last.dependencyIds, ['edge']);
    await open(tester, T.move, attached);
    await tester.dragFrom(o, const Offset(32, 0));
    await tester.pumpAndSettle();
    final moved = reopen(T.move, [...base, batches.single.single]).sceneRecords;
    final location = C.resolvePoint(moved.last, moved);
    expect(location.x, greaterThan(0));
    expect(location.y, 0);
    await open(tester, tool, moved);
    await tester.tapAt(o + Offset(location.x * 16, 0));
    await tester.pumpAndSettle();
    final detached = reopen(tool, [
      ...base,
      batches.single.single,
    ]).sceneRecords;
    expect(detached.last.id, 'p');
    expect(detached.last.dependencyIds, isEmpty);
    expect(detached.last.payload, isNot(contains('constraint')));
    expect(C.resolvePoint(detached.last, detached), location);
  });

  testWidgets('selection and view pan leave the point intact until deletion', (
    tester,
  ) async {
    final records = [C.point('p', const Math2DPoint(3, 0))];
    GraphPainter painter() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<GraphPainter>()
        .single;
    await open(tester, T.selectObject, records);
    await tester.tapAt(x);
    await tester.pumpAndSettle();
    expect(painter().selectedConstructionId, 'p');
    await open(tester, T.panView, records);
    final start = painter().xMin;
    await tester.dragFrom(x, const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(painter().xMin, lessThan(start));
    expect(batches, isEmpty);
    await open(tester, T.deleteObject, records);
    await tester.tapAt(x);
    await tester.pumpAndSettle();
    expect(deleted, ['p']);
    final history = MathSceneHistory(records)..delete(deleted.single);
    expect(reopen(T.deleteObject, history.records).sceneRecords, isEmpty);
  });

  testWidgets('dragging a radius recomputes area through undo and restore', (
    tester,
  ) async {
    await open(tester, T.circleCenterPoint);
    await tester.tapAt(o);
    await tester.pumpAndSettle();
    expect(find.textContaining('选择圆周点'), findsOneWidget);
    await tester.tapAt(x);
    await tester.pumpAndSettle();
    final history = MathSceneHistory(batches.single);
    await open(tester, T.area, history.records);
    await tester.tapAt(y);
    await tester.pumpAndSettle();
    history.putAll(batches.single);
    final area = history.records.last;
    double value() =>
        AdvancedScene(history.records.map((r) => R.fromJson(r.toJson())))
            .resolve(area)!
            .value!;
    expect(value(), closeTo(9 * math.pi, 1e-7));
    await open(tester, T.move, history.records);
    await tester.dragFrom(x, const Offset(32, 0));
    await tester.pumpAndSettle();
    history.putAll(batches.single);
    expect(value(), closeTo(25 * math.pi, 1e-7));
    expect(history.undo(), isTrue);
    expect(value(), closeTo(9 * math.pi, 1e-7));
    expect(history.redo(), isTrue);
    expect(value(), closeTo(25 * math.pi, 1e-7));
  });

  testWidgets(
    'all 31 advanced gestures commit their selected dependencies on a narrow canvas',
    (tester) async {
      final a = C.point('a', const Math2DPoint(-3, 0)),
          b = C.point('b', const Math2DPoint(3, 0)),
          p = C.point('p', const Math2DPoint(0, 3)),
          center = C.point('o', const Math2DPoint(0, 0));
      final line = C.path(id: 'line', tool: T.line, points: [a, b]);
      final circle = AdvancedScene.record('circle', T.circleCenterPoint, [
        center,
        b,
      ], null);
      final driver = C.constrainToPath(
        'driver',
        const Math2DPoint(0, 0),
        line,
        [a, b, line],
      );
      final mid = C.midpoint('mid', driver, p);
      final done = <T>{};
      Future<void> play(
        T t,
        List<Offset> taps, {
        String? number,
        List<R> records = const [],
        String? fn,
      }) async {
        await open(tester, t, records, fn);
        for (final at in taps) {
          await tester.tapAt(at);
          await tester.pumpAndSettle();
        }
        if (number != null) {
          await tester.enterText(find.byType(TextField), number);
          await tester.tap(find.text('确定'));
          await tester.pumpAndSettle();
        }
        expect(batches, hasLength(1), reason: t.name);
        expect(batches.single.last.payload['tool'], t.name);
        final history = MathSceneHistory(records)..putAll(batches.single);
        expect(history.undo(), isTrue);
        expect(history.records, records);
        expect(history.redo(), isTrue);
        final saved = reopen(t, history.records, fn);
        final restored = saved.sceneRecords;
        // The document stores source only. Reparse on open as the page does.
        final formulas = saved.formulas.map(
          (row) =>
              row.copyWith(parsed: MathExpression.fromInput(row.rawExpression)),
        );
        final result = AdvancedScene(
          restored,
          formulas: formulas,
        ).resolve(restored.last);
        expect(result, isNotNull, reason: t.name);
        if (fn != null) {
          expect(result!.points.single.x, closeTo(0, 1e-5));
          expect(result.points.single.y, closeTo(0, 1e-5));
        }
        await open(tester, T.move, restored, fn);
        done.add(t);
      }

      for (final t in [T.circleCenterPoint, T.semicircle, T.distance]) {
        await play(t, [o, x]);
      }
      for (final t in [
        T.circleByRadius,
        T.circleThreePoints,
        T.arc,
        T.circumcircleArc,
        T.circularSector,
        T.circumcircleSector,
        T.angle,
      ]) {
        await play(t, [o, x, y]);
      }
      await play(T.circleCenterRadius, [o], number: '3');
      await play(T.fixedAngle, [x, o], number: '90');
      await play(T.ellipse, [w, x, y]);
      final ellipse = AdvancedScene.record('ellipse', T.ellipse, [
        a,
        b,
        p,
      ], null);
      await open(tester, T.distance, [a, b, p, ellipse]);
      await tester.tapAt(s);
      await tester.pumpAndSettle();
      expect(batches.single.single.dependencyIds, ['ellipse']);
      await play(T.hyperbola, [w, x], number: '2');
      await play(T.conic, [w, y, x, s, const Offset(189, 162)]);
      await play(T.parabola, [y, edge], records: [a, b, line]);
      await play(T.slope, [edge], records: [a, b, line]);
      final tangent = AdvancedScene.record('tangent', T.tangent, [
        p,
        circle,
      ], null);
      await open(tester, T.slope, [center, b, p, circle, tangent]);
      await tester.tapAt(const Offset(240, 152));
      await tester.pumpAndSettle();
      final slope = batches.single.single;
      expect(
        AdvancedScene([
          center,
          b,
          p.copyWith(parameters: {'x': 0, 'y': 5}),
          circle,
          tangent,
          slope,
        ]).resolve(slope)?.value,
        isNotNull,
      );
      await play(T.area, [y], records: [center, b, circle]);
      await play(
        T.bestFitLine,
        [y],
        records: [
          a,
          b,
          p,
          C.pointList('list', [a, b, p]),
        ],
      );
      for (final t in [T.tangent, T.polarDiameter]) {
        await play(t, [edge, y], records: [center, b, circle]);
      }
      await play(
        T.intersectionPoint,
        [edge, y],
        records: [a, b, center, line, circle],
      );
      await play(
        T.locus,
        [const Offset(160, 176), o],
        records: [a, b, line, p, driver, mid],
      );
      await play(T.axialSymmetry, [y, edge], records: [a, b, p, line]);
      await play(
        T.translation,
        [y, o],
        records: [
          a,
          b,
          p,
          C.path(id: 'v', tool: T.vector, points: [a, b]),
        ],
      );
      final measuredSlope = AdvancedScene.record('slope', T.slope, [
        line,
      ], null);
      await play(
        T.rotation,
        [o, y],
        records: [a, b, p, line, measuredSlope],
        number: '90',
      );
      await play(T.centralSymmetry, [y, o], records: [p]);
      for (final t in [T.inversion, T.rotation, T.dilation]) {
        await play(t, [y, o], records: [p], number: '2');
      }
      await open(tester, T.intersectionPoint, [
        a,
        b,
        center,
        line,
        circle,
      ], '0.5');
      await tester.tapAt(const Offset(160, 192));
      await tester.pumpAndSettle();
      await tester.tapAt(y);
      await tester.pumpAndSettle();
      expect(batches.single.single.dependencyIds, ['circle']);
      await play(T.zero, [const Offset(160, 175)], fn: '100*x');
      for (final t in [T.zero, T.extremum]) {
        await play(t, [o], fn: 'x^2');
      }
      expect(done, hasLength(31));
    },
  );
  testWidgets(
    'radius validation retains dialog and cancellation discards pending center',
    (tester) async {
      await open(tester, T.circleCenterRadius);
      await tester.tapAt(o);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '-1');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(batches, isEmpty);
      await tester.tapAt(x);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
    },
  );
}
