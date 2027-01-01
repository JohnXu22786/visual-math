import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart' hide Viewport;
import 'package:visual_math/visual_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/math_2d_construction.dart';
import 'package:visual_math/src/models/math_2d_media.dart';

class _Picker extends FileSelectorPlatform {
  XFile? file;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => file;
}

void main() {
  late MathSceneHistory scene;
  setUp(() => scene = MathSceneHistory());
  Future<void> show(
    WidgetTester t,
    Math2DToolId tool, {
    bool touch = true,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, refresh) => MathCanvas(
              allowTouchGestures: touch,
              constructionRecords: scene.records,
              constructionTool: tool,
              onConstructionCommitted: (r) => refresh(() => scene.putAll(r)),
              onConstructionUpdated: (r) => refresh(() => scene.put(r)),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> create(WidgetTester t, Offset position) async {
    await t.tapAt(position);
    await t.pumpAndSettle();
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
  }

  void reopen() {
    final file = MathDrawingDocument(
      name: 'test',
      drawing: MathDrawingSnapshot(
        formulas: [],
        parameters: {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.point,
        viewport2D: const Viewport(xMin: -10, xMax: 10, yMin: -10, yMax: 10),
        camera3D: const Camera3D(
          target: Point3D(0, 0, 0),
          distance: 10,
          theta: 0,
          phi: 1,
        ),
        projection3D: ProjectionType.perspective,
        scene3D: [],
        sceneRecords: scene.records,
      ),
    );
    scene = MathSceneHistory(
      MathDrawingDocument.decode(file.encode()).drawing.sceneRecords,
    );
  }

  testWidgets('relations respect angular tolerance and finite endpoints', (
    t,
  ) async {
    MathSceneRecord point(String id, double x, double y) =>
        Math2DConstruction.point(id, Math2DPoint(x, y));
    final a = point('a', 0, 0),
        b = point('b', 2, 0),
        c = point('c', 0, 2),
        d = point('d', 2, 2.00000001);
    MathSceneRecord segment(String id, MathSceneRecord p, MathSceneRecord q) =>
        Math2DConstruction.path(
          id: id,
          tool: Math2DToolId.segment,
          points: [p, q],
        );
    final ab = segment('ab', a, b),
        cd = segment('cd', c, d),
        ac = segment('ac', a, c);
    final records = [a, b, c, d, ab, cd, ac];
    expect(Math2DMedia.relation(ab, cd, records), contains('平行'));
    expect(Math2DMedia.relation(ab, ac, records), contains('垂直'));
    expect(Math2DMedia.relation(ab, ac, records), contains('等长'));
    expect(Math2DMedia.relation(ab, point('e', 3, 0), records), '点不在对象上');
    expect(Math2DMedia.relation(ab, a, records), '点在对象上');
    final invalid = ab.copyWith(dependencyIds: [a.id]);
    scene.putAll([a, point('second', 0, 0), invalid]);
    reopen();
    expect(Math2DMedia.relation(invalid, a, scene.records), '对象无效');
    await show(t, Math2DToolId.relation);
    await t.tapAt(const Offset(400, 300));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(400, 300));
    await t.pumpAndSettle();
    expect(find.text('两点重合'), findsOneWidget);
    await t.tapAt(const Offset(250, 250));
    await t.pumpAndSettle();
    expect(find.text('请选择点或线'), findsOneWidget);
  });
  testWidgets('ink cancels cleanly and a closed stroke becomes a polygon', (
    t,
  ) async {
    await show(t, Math2DToolId.pen);
    final gesture = await t.startGesture(const Offset(100, 100));
    await gesture.moveBy(const Offset(80, 10));
    await gesture.cancel();
    expect(scene.records, isEmpty);
    await t.dragFrom(const Offset(80, 80), const Offset(100, 30));
    await t.pump();
    reopen();
    expect(scene.records.single.kind, 'pen');
    await show(t, Math2DToolId.freehandShape);
    final shape = await t.startGesture(const Offset(100, 100));
    for (final p in const [
      Offset(200, 100),
      Offset(200, 200),
      Offset(100, 200),
      Offset(101, 100),
    ]) {
      await shape.moveTo(p);
    }
    await shape.up();
    expect(scene.records.last.kind, 'polygon');
    expect(scene.records.last.dependencyIds, hasLength(4));
    scene.undo();
    expect(scene.records, hasLength(1));
  });
  testWidgets('phone text editing and movement survive undo redo and reload', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(320, 520));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await show(t, Math2DToolId.text);
    await t.tapAt(const Offset(90, 100));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Hello');
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
    await show(t, Math2DToolId.move);
    final x = scene.records.single.parameters['x']!;
    await t.drag(find.text('Hello'), const Offset(60, 40));
    await t.pumpAndSettle();
    expect(scene.records.single.parameters['x'], greaterThan(x));
    scene.undo();
    expect(scene.records.single.parameters['x'], x);
    scene.redo();
    reopen();
    await show(t, Math2DToolId.move);
    await t.tap(find.text('Hello'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Edited');
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
    expect(find.text('Edited'), findsOneWidget);
  });
  testWidgets(
    'bound controls validate input and follow target visibility and deletion',
    (t) async {
      scene.put(
        Math2DConstruction.slider(
          's',
          name: 'a',
          value: 1,
          min: 0,
          max: 5,
          step: 1,
        ),
      );
      await show(t, Math2DToolId.inputField);
      await create(t, const Offset(100, 100));
      await show(t, Math2DToolId.move);
      for (final v in ['NaN', '6', '3']) {
        await t.enterText(find.byType(TextField), v);
        if (v == '3') {
          await t.tap(find.byIcon(Icons.check));
        } else {
          await t.testTextInput.receiveAction(TextInputAction.done);
        }
        await t.pumpAndSettle();
        expect(scene.records.first.parameters['value'], v == '3' ? 3 : 1);
      }
      await t.enterText(find.byType(TextField), 'abandoned');
      await show(t, Math2DToolId.selectObject);
      expect(find.text('abandoned'), findsNothing);
      expect(t.testTextInput.isVisible, isFalse);
      await show(t, Math2DToolId.button);
      await create(t, const Offset(380, 200));
      await show(t, Math2DToolId.move, touch: false);
      await t.tap(find.text('按钮'));
      await t.pumpAndSettle();
      expect(scene.records.first.parameters['value'], 3);
      await show(t, Math2DToolId.move);
      await t.tap(find.text('按钮'));
      await t.pumpAndSettle();
      expect(scene.records.first.parameters['value'], 4);
      await show(t, Math2DToolId.selectObject);
      await t.tapAt(t.getCenter(find.text('按钮')));
      await t.pumpAndSettle();
      expect(scene.records.first.parameters['value'], 4);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      scene.put(Math2DConstruction.point('a', const Math2DPoint(0, 0)));
      await show(t, Math2DToolId.checkbox);
      await create(t, const Offset(100, 300));
      reopen();
      await show(t, Math2DToolId.move);
      await t.tap(find.byType(Checkbox));
      await t.pumpAndSettle();
      expect(scene.records.firstWhere((r) => r.id == 'a').visible, isFalse);
      scene.delete('a');
      expect(scene.records.any((r) => r.kind == 'checkbox'), isFalse);
    },
  );
  testWidgets(
    'picker cancellation, bounded decode and restored image resizing',
    (t) async {
      final original = FileSelectorPlatform.instance;
      final picker = _Picker();
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = original);
      await show(t, Math2DToolId.image);
      Future<void> pick({bool expectImage = false}) async {
        await t.tapAt(const Offset(100, 100));
        if (expectImage) {
          // Native image decoding advances in real time, outside the fake clock.
          final watch = Stopwatch()..start();
          while (scene.records.isEmpty &&
              watch.elapsed < const Duration(seconds: 10)) {
            await t.runAsync(
              () => Future.delayed(const Duration(milliseconds: 10)),
            );
            await t.pump();
          }
          expect(
            scene.records,
            hasLength(1),
            reason: 'The PNG did not finish decoding',
          );
          expect(scene.records.single.kind, 'image');
        }
        await t.pumpAndSettle();
      }

      await pick();
      expect(scene.records, isEmpty);
      picker.file = XFile.fromData(Uint8List(2000000));
      await pick();
      expect(scene.records, isEmpty);
      expect(find.textContaining('无法读取图片'), findsOneWidget);
      picker.file = XFile.fromData(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAACAAAAAQAAQMAAABPySsHAAAAA1BMVEX/AAAZ4gk3AAABFUlEQVR42u3BMQEAAADCoPVP7WENoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAG4EPAABuImHAwAAAABJRU5ErkJggg==',
        ),
      );
      await pick(expectImage: true);
      reopen();
      await show(t, Math2DToolId.move);
      expect(scene.records.single.parameters['aspect'], .5);
      final width = scene.records.single.parameters['width']!;
      await t.drag(find.byIcon(Icons.open_in_full), const Offset(40, 40));
      await t.pumpAndSettle();
      expect(scene.records.single.parameters['width'], greaterThan(width));
      final saved = scene.records.single;
      scene.putAll([
        for (var i = 0; i < 15; i++)
          MathSceneRecord(
            id: 'image-$i',
            kind: 'image',
            parameters: saved.parameters,
            payload: saved.payload,
          ),
      ]);
      reopen();
      await show(t, Math2DToolId.move);
      expect(find.byIcon(Icons.hide_image_outlined), findsNWidgets(4));
    },
  );
}
