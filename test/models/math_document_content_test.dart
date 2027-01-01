import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

MathDrawingSnapshot _snapshot({
  List<MathSceneRecord> records = const [],
  Map<String, MathWorksheetData> worksheets = const {},
}) => MathDrawingSnapshot(
  formulas: const [],
  parameters: const {},
  activeView: ViewMode.mode2D,
  activeTool: ConstructionTool.move,
  viewport2D: Viewport.defaultViewport(),
  camera3D: const Camera3D(),
  projection3D: ProjectionType.parallel,
  scene3D: const [],
  sceneRecords: records,
  worksheets: worksheets,
);

void main() {
  test('legacy documents still decode and new content roundtrips deterministically', () {
    final legacy = MathDrawingDocument(
      name: 'old',
      drawing: _snapshot(),
    ).toJson();
    final oldDrawing = legacy['drawing'] as Map<String, dynamic>;
    expect(oldDrawing.containsKey('sceneRecords'), isFalse);
    expect(oldDrawing.containsKey('worksheets'), isFalse);
    expect(
      MathDrawingDocument.decode(jsonEncode(legacy)).drawing.sceneRecords,
      isEmpty,
    );

    final record = MathSceneRecord(
      id: 'image-1',
      kind: 'media',
      label: 'Graph',
      parameters: const {'opacity': .7},
      payload: const {'uri': 'local:image.png'},
      style: const {'color': 'blue'},
    );
    final worksheet = MathWorksheetData(
      mode: '2d',
      rawSources: const {
        'x': ['1', '2'],
      },
      calculatedColumns: const {'y': 'x^2'},
      sampling: const {'step': .5},
      analysisOptions: const {'fit': 'line'},
    );
    final doc = MathDrawingDocument(
      name: 'new',
      drawing: _snapshot(records: [record], worksheets: {'2d': worksheet}),
    );
    final encoded = doc.encode();
    expect(MathDrawingDocument.decode(encoded).encode(), encoded);
  });

  test('graph rejects unknown references, cycles, and non-finite values', () {
    expect(
      () => MathSceneHistory([
        MathSceneRecord(id: 'a', kind: 'point', dependencyIds: ['missing']),
      ]),
      throwsFormatException,
    );
    expect(
      () => MathSceneHistory([
        MathSceneRecord(id: 'a', kind: 'a', dependencyIds: ['b']),
        MathSceneRecord(id: 'b', kind: 'b', dependencyIds: ['a']),
      ]),
      throwsFormatException,
    );
    expect(
      () => MathSceneRecord(
        id: 'bad',
        kind: 'scalar',
        parameters: {'x': double.nan},
      ),
      throwsFormatException,
    );
    final oversized = 'x' * (2 * 1024 * 1024);
    expect(
      () => MathSceneRecord(id: 'bad-label', kind: 'media', label: oversized),
      throwsFormatException,
    );
    expect(
      () => MathSceneRecord(
        id: 'bad-dependency',
        kind: 'media',
        dependencyIds: [oversized],
      ),
      throwsFormatException,
    );
    expect(
      () => MathSceneRecord(
        id: 'oversized-unicode',
        kind: 'media',
        label: '💥' * 600000,
      ),
      throwsFormatException,
    );
  });

  test(
    'snapshots reject invalid graph and worksheet mode mappings eagerly',
    () {
      expect(
        () => _snapshot(
          records: [
            MathSceneRecord(
              id: 'child',
              kind: 'derived',
              dependencyIds: ['missing'],
            ),
          ],
        ),
        throwsFormatException,
      );
      expect(
        () => _snapshot(worksheets: {'3d': MathWorksheetData(mode: '2d')}),
        throwsFormatException,
      );
    },
  );

  test('deep dependency chains validate and invalidate without recursion', () {
    final records = [
      for (var index = 0; index < 10000; index++)
        MathSceneRecord(
          id: 'node-$index',
          kind: 'derived',
          dependencyIds: index == 0 ? const [] : ['node-${index - 1}'],
        ),
    ];
    final history = MathSceneHistory(records);
    expect(history.dependencyOrder, hasLength(10000));
    expect(history.invalidationOrder('node-0'), hasLength(10000));
    expect(history.delete('node-0'), hasLength(10000));
    expect(history.records, isEmpty);
  });

  test('aggregate scene content stays within the document size budget', () {
    final payload = {'content': '💥' * 450000};
    final records = [
      for (var index = 0; index < 10; index++)
        MathSceneRecord(id: 'record-$index', kind: 'media', payload: payload),
    ];
    expect(() => MathSceneHistory(records), throwsFormatException);
  });

  test('history invalidates dependents in order and branches after undo', () {
    final history = MathSceneHistory([
      MathSceneRecord(id: 'root', kind: 'source'),
      MathSceneRecord(id: 'calc', kind: 'derived', dependencyIds: ['root']),
      MathSceneRecord(id: 'view', kind: 'display', dependencyIds: ['calc']),
    ]);
    expect(history.invalidationOrder('root'), ['view', 'calc', 'root']);
    history.put(MathSceneRecord(id: 'leaf', kind: 'independent'));
    expect(history.undo(), isTrue);
    expect(history.canRedo, isTrue);
    history.put(MathSceneRecord(id: 'branch', kind: 'independent'));
    expect(history.canRedo, isFalse);
  });

  test('editing a scene record keeps its algebra row order', () {
    final history = MathSceneHistory([
      MathSceneRecord(id: 'first', kind: 'point', label: 'A'),
      MathSceneRecord(id: 'second', kind: 'point', label: 'B'),
    ]);

    history.put(
      MathSceneRecord(id: 'first', kind: 'point', label: 'Renamed A'),
    );

    expect(history.records.map((record) => record.id), ['first', 'second']);
    expect(history.records.first.label, 'Renamed A');
    expect(history.undo(), isTrue);
    expect(history.records.first.label, 'A');
  });

  test('delete cascades atomically and undo restores records', () {
    final history = MathSceneHistory([
      MathSceneRecord(id: 'source', kind: 'source'),
      MathSceneRecord(
        id: 'dependent',
        kind: 'derived',
        dependencyIds: ['source'],
      ),
    ]);
    expect(
      () => history.delete('source', cascade: false),
      throwsFormatException,
    );
    expect(history.records, hasLength(2));
    expect(history.delete('source'), containsAll(['source', 'dependent']));
    expect(history.records, isEmpty);
    expect(history.undo(), isTrue);
    expect(history.records.map((r) => r.id), ['source', 'dependent']);
  });

  test('worksheet modes and caller data remain isolated', () {
    final source = <String, List<String>>{
      'x': ['1'],
    };
    final twoD = MathWorksheetData(mode: '2d', rawSources: source);
    source['x']!.add('2');
    final threeD = MathWorksheetData(
      mode: '3d',
      rawSources: const {
        'x': ['9'],
      },
    );
    final decoded = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'isolation',
        drawing: _snapshot(worksheets: {'2d': twoD, '3d': threeD}),
      ).encode(),
    );
    expect(decoded.drawing.worksheets['2d']!.rawSources['x'], ['1']);
    expect(decoded.drawing.worksheets['3d']!.rawSources['x'], ['9']);
    expect(() => twoD.rawSources['x']!.add('3'), throwsUnsupportedError);
  });
}
