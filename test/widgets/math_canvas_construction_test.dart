import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/math_2d_construction.dart';
import 'package:visual_math/src/models/math_2d_tool.dart';
import 'package:visual_math/src/models/math_document_content.dart';
import 'package:visual_math/src/widgets/math_canvas.dart';

void main() {
  testWidgets('point tool creates a persisted point in math coordinates', (
    tester,
  ) async {
    final created = <List<MathSceneRecord>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionTool: Math2DToolId.point,
              onConstructionCommitted: created.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(200, 120));
    await tester.pump();
    expect(created, hasLength(1));
    expect(created.single, hasLength(1));
    expect(created.single.single.kind, 'point');
    expect(created.single.single.payload['mode'], '2D');
    expect(created.single.single.parameters['x'], closeTo(0, 0.1));
    expect(created.single.single.parameters['y'], closeTo(0, 0.1));
  });

  testWidgets(
    'segment gesture commits both points and the dependent path atomically',
    (tester) async {
      final created = <List<MathSceneRecord>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 240,
              child: MathCanvas(
                constructionTool: Math2DToolId.segment,
                onConstructionCommitted: created.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(100, 100));
      await tester.tapAt(const Offset(300, 100));
      await tester.pump();
      expect(created, hasLength(1));
      expect(created.single.map((record) => record.kind), [
        'point',
        'point',
        'path',
      ]);
      expect(created.single.last.dependencyIds, [
        created.single[0].id,
        created.single[1].id,
      ]);
    },
  );

  testWidgets('move tool drags a hit point and commits once at gesture end', (
    tester,
  ) async {
    final original = MathSceneRecord(
      id: 'p',
      kind: 'point',
      parameters: const {'x': 0, 'y': 0},
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [original],
              constructionTool: Math2DToolId.move,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getCenter(find.byType(MathCanvas)),
      const Offset(48, 0),
    );
    await tester.pump();
    expect(updates, hasLength(1));
    expect(updates.single.parameters['x'], greaterThan(0));
    expect(updates.single.id, 'p');
  });

  testWidgets(
    'complex point and midpoint tools commit their intended records',
    (tester) async {
      final created = <List<MathSceneRecord>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 240,
              child: MathCanvas(
                constructionTool: Math2DToolId.complexPoint,
                onConstructionCommitted: created.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(140, 100));
      await tester.pump();
      expect(created.single.single.payload['representation'], 'complex');

      final first = MathSceneRecord(
        id: 'first',
        kind: 'point',
        parameters: const {'x': -2.0, 'y': 0.0},
        payload: const {'mode': '2D', 'geometry': 'point'},
      );
      final second = MathSceneRecord(
        id: 'second',
        kind: 'point',
        parameters: const {'x': 2.0, 'y': 0.0},
        payload: const {'mode': '2D', 'geometry': 'point'},
      );
      created.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 240,
              child: MathCanvas(
                constructionRecords: [first, second],
                constructionTool: Math2DToolId.midpoint,
                onConstructionCommitted: created.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(160, 120));
      await tester.tapAt(const Offset(240, 120));
      await tester.pump();
      expect(created, hasLength(1));
      expect(created.single.last.payload['rule'], 'midpoint');
      expect(created.single.last.dependencyIds, ['first', 'second']);
    },
  );

  testWidgets('canceling a pending segment drops its first point', (
    tester,
  ) async {
    final created = <List<MathSceneRecord>>[];
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              key: key,
              constructionTool: Math2DToolId.segment,
              onConstructionCommitted: created.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(100, 100));
    key.currentState!.cancelConstruction();
    await tester.tapAt(const Offset(200, 120));
    await tester.tapAt(const Offset(300, 140));
    await tester.pump();
    expect(created, hasLength(1));
    expect(created.single, hasLength(3));
    expect(created.single.first.parameters['x'], isNot(closeTo(-5, 0.2)));
  });

  testWidgets('perpendicular construction selects an existing line object', (
    tester,
  ) async {
    final first = MathSceneRecord(
      id: 'line-a',
      kind: 'point',
      parameters: const {'x': -4.0, 'y': 0.0},
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
    final second = MathSceneRecord(
      id: 'line-b',
      kind: 'point',
      parameters: const {'x': 4.0, 'y': 0.0},
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
    final line = MathSceneRecord(
      id: 'base-line',
      kind: 'path',
      dependencyIds: ['line-a', 'line-b'],
      payload: const {'mode': '2D', 'geometry': 'path', 'tool': 'line'},
    );
    final created = <List<MathSceneRecord>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [first, second, line],
              constructionTool: Math2DToolId.perpendicularLine,
              onConstructionCommitted: created.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(200, 60));
    await tester.tapAt(const Offset(250, 120));
    await tester.pump();
    expect(created, hasLength(1));
    expect(created.single.last.kind, 'path');
    final derivedEndpoint = created.single.firstWhere(
      (record) => record.payload['rule'] == 'perpendicularLine',
    );
    expect(derivedEndpoint.dependencyIds, hasLength(3));
  });

  testWidgets('attachment rejects a path that depends on the point', (
    tester,
  ) async {
    final first = MathSceneRecord(
      id: 'a',
      kind: 'point',
      parameters: const {'x': -4.0, 'y': 0.0},
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
    final second = MathSceneRecord(
      id: 'b',
      kind: 'point',
      parameters: const {'x': 4.0, 'y': 0.0},
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
    final segment = MathSceneRecord(
      id: 'segment',
      kind: 'path',
      dependencyIds: ['a', 'b'],
      payload: const {'mode': '2D', 'geometry': 'path', 'tool': 'segment'},
    );
    expect(
      Math2DConstruction.nearestPath(
        const Math2DPoint(200, 120),
        [first, second, segment],
        const Math2DViewport(-10, -6, 10, 6, 400, 240),
        includeHidden: true,
      ),
      same(segment),
    );
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [first, second, segment],
              constructionTool: Math2DToolId.attachDetachPoint,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(120, 120));
    await tester.pump();
    expect(updates, isEmpty);
  });

  testWidgets('hidden path can be shown from its geometry', (tester) async {
    final first = MathSceneRecord(
      id: 'a',
      kind: 'point',
      parameters: const {'x': -4.0, 'y': 0.0},
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
    final second = MathSceneRecord(
      id: 'b',
      kind: 'point',
      parameters: const {'x': 4.0, 'y': 0.0},
      payload: const {'mode': '2D', 'geometry': 'point'},
    );
    final segment = MathSceneRecord(
      id: 'segment',
      kind: 'path',
      dependencyIds: ['a', 'b'],
      visible: false,
      payload: const {'mode': '2D', 'geometry': 'path', 'tool': 'segment'},
    );
    expect(
      Math2DConstruction.nearestPath(
        const Math2DPoint(200, 120),
        [first, second, segment],
        const Math2DViewport(-10, -6, 10, 6, 400, 240),
        includeHidden: true,
      ),
      same(segment),
    );
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [first, second, segment],
              constructionTool: Math2DToolId.toggleObject,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(200, 120),
    );
    await tester.pump();
    expect(updates, hasLength(1));
    expect(updates.single.id, 'segment');
    expect(updates.single.visible, isTrue);
  });

  testWidgets('vector polygon drag translates its vertices as a rigid shape', (
    tester,
  ) async {
    final first = Math2DConstruction.point('a', const Math2DPoint(-4, 0));
    final second = Math2DConstruction.point('b', const Math2DPoint(0, 0));
    final third = Math2DConstruction.point('c', const Math2DPoint(-2, 3));
    final polygon = Math2DConstruction.path(
      id: 'vectors',
      tool: Math2DToolId.vectorPolygon,
      points: [first, second, third],
    );
    final updates = <List<MathSceneRecord>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [first, second, third, polygon],
              constructionTool: Math2DToolId.move,
              onConstructionCommitted: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(120, 120),
      const Offset(20, 0),
    );
    await tester.pump();
    expect(updates, hasLength(1));
    expect(updates.single, hasLength(3));
    final moved = {for (final point in updates.single) point.id: point};
    expect(moved['a']!.parameters['x'], closeTo(-3, 0.05));
    expect(moved['b']!.parameters['x'], closeTo(1, 0.05));
    expect(moved['c']!.parameters['x'], closeTo(-1, 0.05));
  });

  testWidgets('generated regular polygon vertex drag moves its defining edge', (
    tester,
  ) async {
    final first = Math2DConstruction.point('a', const Math2DPoint(-4, 0));
    final second = Math2DConstruction.point('b', const Math2DPoint(0, 0));
    final regular = Math2DConstruction.regularPolygon(
      id: 'square',
      first: first,
      second: second,
      sides: 4,
    );
    final records = [first, second, ...regular];
    final generated = records.firstWhere((record) => record.id == 'square-p2');
    final location = Math2DConstruction.resolvePoint(generated, records);
    const viewport = Math2DViewport(-10, -6, 10, 6, 400, 240);
    final canvasPoint = viewport.toCanvas(location);
    final updates = <List<MathSceneRecord>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: records,
              constructionTool: Math2DToolId.move,
              onConstructionCommitted: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(MathCanvas)) +
          Offset(canvasPoint.x, canvasPoint.y),
      const Offset(20, 0),
    );
    await tester.pump();
    expect(updates, hasLength(1));
    final moved = {for (final point in updates.single) point.id: point};
    expect(moved['a']!.parameters['x'], closeTo(-3, 0.05));
    expect(moved['b']!.parameters['x'], closeTo(1, 0.05));
  });

  testWidgets('edit callbacks alone do not enable point creation', (
    tester,
  ) async {
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionTool: Math2DToolId.point,
              onConstructionUpdated: updates.add,
              onConstructionDeleted: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(100, 100),
    );
    await tester.pump();
    expect(updates, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared rigid polygon vertices move all polygons together', (
    tester,
  ) async {
    final shared = Math2DConstruction.point('shared', const Math2DPoint(-4, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(-1, 0));
    final c = Math2DConstruction.point('c', const Math2DPoint(-3, 3));
    final d = Math2DConstruction.point('d', const Math2DPoint(1, 0));
    final e = Math2DConstruction.point('e', const Math2DPoint(-1, -3));
    final first = Math2DConstruction.path(
      id: 'first',
      tool: Math2DToolId.rigidPolygon,
      points: [shared, b, c],
    );
    final second = Math2DConstruction.path(
      id: 'second',
      tool: Math2DToolId.rigidPolygon,
      points: [shared, d, e],
    );
    final updates = <List<MathSceneRecord>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [shared, b, c, d, e, first, second],
              constructionTool: Math2DToolId.move,
              onConstructionCommitted: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(180, 120),
      const Offset(20, 0),
    );
    await tester.pump();
    expect(updates, hasLength(1));
    final moved = {for (final point in updates.single) point.id: point};
    expect(moved.keys, containsAll(['shared', 'b', 'c', 'd', 'e']));
    for (final id in ['shared', 'b', 'c', 'd', 'e']) {
      final original = [
        shared,
        b,
        c,
        d,
        e,
      ].firstWhere((point) => point.id == id);
      expect(
        moved[id]!.parameters['x'],
        closeTo(original.parameters['x']! + 1, 0.05),
      );
    }
  });

  testWidgets('undo removal cancels a pending reused point gesture', (
    tester,
  ) async {
    final point = Math2DConstruction.point('existing', const Math2DPoint(0, 0));
    final commits = <List<MathSceneRecord>>[];
    Widget canvas(List<MathSceneRecord> records) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 240,
          child: MathCanvas(
            key: const ValueKey('pending-segment-canvas'),
            constructionRecords: records,
            constructionTool: Math2DToolId.segment,
            onConstructionCommitted: commits.add,
          ),
        ),
      ),
    );
    await tester.pumpWidget(canvas([point]));
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(200, 120),
    );
    await tester.pump();
    await tester.pumpWidget(canvas(const []));
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(300, 120),
    );
    await tester.pump();
    expect(commits, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('attachment and constrained drag preserve point metadata', (
    tester,
  ) async {
    final first = Math2DConstruction.point('a', const Math2DPoint(-4, 0));
    final second = Math2DConstruction.point('b', const Math2DPoint(4, 0));
    final segment = Math2DConstruction.path(
      id: 'segment',
      tool: Math2DToolId.segment,
      points: [first, second],
    );
    final styled = MathSceneRecord(
      id: 'complex',
      kind: 'point',
      parameters: const {'x': 0, 'y': 0},
      style: const {'color': 0xff123456, 'radius': 8.0},
      label: 'z',
      payload: const {
        'mode': '2D',
        'geometry': 'point',
        'representation': 'complex',
        'showLabel': true,
        'custom': 'kept',
      },
    );
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [first, second, segment, styled],
              constructionTool: Math2DToolId.attachDetachPoint,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(200, 120),
    );
    await tester.pump();
    expect(updates.single.payload['representation'], 'complex');
    expect(updates.single.payload['custom'], 'kept');
    expect(updates.single.style, styled.style);
    expect(updates.single.label, styled.label);

    final constrained = updates.single;
    updates.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [first, second, segment, constrained],
              constructionTool: Math2DToolId.move,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(200, 120),
      const Offset(20, 0),
    );
    await tester.pump();
    expect(updates.single.payload['representation'], 'complex');
    expect(updates.single.payload['custom'], 'kept');
    expect(updates.single.style, styled.style);
    expect(updates.single.label, styled.label);
  });

  testWidgets('second pointer cannot start a construction drag', (
    tester,
  ) async {
    final point = Math2DConstruction.point('p', const Math2DPoint(0, 0));
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [point],
              constructionTool: Math2DToolId.move,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final origin = tester.getTopLeft(find.byType(MathCanvas));
    final firstFinger = await tester.startGesture(
      origin + const Offset(80, 60),
    );
    await tester.pump();
    final secondFinger = await tester.startGesture(
      origin + const Offset(200, 120),
    );
    await tester.pump();
    await secondFinger.moveBy(const Offset(30, 0));
    await tester.pump();
    await secondFinger.up();
    await firstFinger.up();
    await tester.pumpAndSettle();
    expect(updates, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed-length endpoint dragging moves its direction point', (
    tester,
  ) async {
    final first = Math2DConstruction.point('start', const Math2DPoint(0, 0));
    final direction = Math2DConstruction.point(
      'direction',
      const Math2DPoint(2, 0),
    );
    final construction = Math2DConstruction.fixedLengthSegment(
      'fixed',
      first,
      direction,
    );
    final endpoint = construction.first;
    final path = construction.last;
    final fartherDirection = direction.copyWith(
      parameters: const {'x': 3, 'y': 0},
    );
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [first, endpoint, fartherDirection, path],
              constructionTool: Math2DToolId.move,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(240, 120),
      const Offset(40, 0),
    );
    await tester.pump();
    expect(updates, hasLength(1));
    expect(updates.single.id, 'direction');
    expect(updates.single.parameters['x'], greaterThan(3));
  });

  testWidgets('rigid polygon vertex cannot attach to an unrelated path', (
    tester,
  ) async {
    final a = Math2DConstruction.point('a', const Math2DPoint(0, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(4, 0));
    final c = Math2DConstruction.point('c', const Math2DPoint(2, 3));
    final rigid = Math2DConstruction.path(
      id: 'rigid',
      tool: Math2DToolId.rigidPolygon,
      points: [a, b, c],
    );
    final otherA = Math2DConstruction.point(
      'other-a',
      const Math2DPoint(-2, -2),
    );
    final otherB = Math2DConstruction.point('other-b', const Math2DPoint(2, 2));
    final unrelated = Math2DConstruction.path(
      id: 'unrelated',
      tool: Math2DToolId.segment,
      points: [otherA, otherB],
    );
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [a, b, c, unrelated, rigid, otherA, otherB],
              constructionTool: Math2DToolId.attachDetachPoint,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(200, 120),
    );
    await tester.pump();
    expect(updates, isEmpty);
  });

  testWidgets('a derived midpoint cannot attach to another path', (
    tester,
  ) async {
    final a = Math2DConstruction.point('a', const Math2DPoint(-4, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(4, 0));
    final midpoint = Math2DConstruction.midpoint('m', a, b);
    final c = Math2DConstruction.point('c', const Math2DPoint(0, 4));
    final diagonalStart = Math2DConstruction.point(
      'diagonal-start',
      const Math2DPoint(-2, -2),
    );
    final diagonalEnd = Math2DConstruction.point(
      'diagonal-end',
      const Math2DPoint(2, 2),
    );
    final unrelated = Math2DConstruction.path(
      id: 'unrelated',
      tool: Math2DToolId.segment,
      points: [diagonalStart, diagonalEnd],
    );
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: [
                a,
                b,
                c,
                midpoint,
                unrelated,
                diagonalStart,
                diagonalEnd,
              ],
              constructionTool: Math2DToolId.attachDetachPoint,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(200, 120),
    );
    await tester.pump();
    expect(updates, isEmpty);
  });

  testWidgets('one-root regular polygon vertex drag commits the root', (
    tester,
  ) async {
    final root = Math2DConstruction.point('root', const Math2DPoint(-4, 0));
    final generated = MathSceneRecord(
      id: 'offset',
      kind: 'point',
      dependencyIds: const ['root', 'root'],
      parameters: const {'x': -2, 'y': 0, 'length': 2, 'angle': 0},
      payload: const {'mode': '2D', 'geometry': 'point', 'rule': 'fixedLength'},
    );
    final regular = Math2DConstruction.regularPolygon(
      id: 'single-root',
      first: root,
      second: generated,
      sides: 4,
      records: [root, generated],
    );
    final records = [root, generated, ...regular];
    final vertex = records.firstWhere(
      (record) => record.id == 'single-root-p2',
    );
    final location = Math2DConstruction.resolvePoint(vertex, records);
    final canvasPoint = const Math2DViewport(
      -10,
      -6,
      10,
      6,
      400,
      240,
    ).toCanvas(location);
    final commits = <List<MathSceneRecord>>[];
    final updates = <MathSceneRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: records,
              constructionTool: Math2DToolId.move,
              onConstructionCommitted: commits.add,
              onConstructionUpdated: updates.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(MathCanvas)) +
          Offset(canvasPoint.x, canvasPoint.y),
      const Offset(20, 0),
    );
    await tester.pump();
    expect(commits, hasLength(1));
    expect(commits.single, hasLength(1));
    expect(commits.single.single.id, 'root');
    expect(updates, isEmpty);
  });

  testWidgets('free vertex drag translates a regular polygon with a midpoint', (
    tester,
  ) async {
    final a = Math2DConstruction.point('a', const Math2DPoint(-4, 0));
    final b = Math2DConstruction.point('b', const Math2DPoint(0, -2));
    final c = Math2DConstruction.point('c', const Math2DPoint(0, 2));
    final midpoint = Math2DConstruction.midpoint('midpoint', b, c);
    final regular = Math2DConstruction.regularPolygon(
      id: 'mixed',
      first: a,
      second: midpoint,
      sides: 4,
      records: [a, b, c, midpoint],
    );
    final records = [a, b, c, midpoint, ...regular];
    final commits = <List<MathSceneRecord>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(
              constructionRecords: records,
              constructionTool: Math2DToolId.move,
              onConstructionCommitted: commits.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(MathCanvas)) + const Offset(120, 120),
      const Offset(20, 0),
    );
    await tester.pump();
    expect(commits, hasLength(1));
    final moved = {for (final record in commits.single) record.id: record};
    expect(moved.keys, containsAll(['a', 'b', 'c']));
    for (final id in ['a', 'b', 'c']) {
      final original = [a, b, c].firstWhere((record) => record.id == id);
      expect(
        moved[id]!.parameters['x'],
        closeTo(original.parameters['x']! + 1, 0.05),
      );
    }
  });
  testWidgets('unsupported scene style values use safe paint defaults', (
    tester,
  ) async {
    final first = Math2DConstruction.point('style-a', const Math2DPoint(-2, 0));
    final second = Math2DConstruction.point('style-b', const Math2DPoint(2, 0));
    final path = Math2DConstruction.path(
      id: 'style-path',
      tool: Math2DToolId.segment,
      points: [first, second],
    ).copyWith(style: const {'strokeWidth': '2', 'fillOpacity': '0.4'});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 240,
            child: MathCanvas(constructionRecords: [first, second, path]),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
