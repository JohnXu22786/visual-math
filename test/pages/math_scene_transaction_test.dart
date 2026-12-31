import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('controller scene transactions update active document state', (
    tester,
  ) async {
    final controller = MathDrawingController();
    final pageKey = GlobalKey<MathDrawingPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          key: pageKey,
          controller: controller,
          initialShowWebView: false,
          initialDocument: MathDrawingDocument(
            name: 'working',
            drawing: MathDrawingSnapshot(
              formulas: const [],
              parameters: const {},
              activeView: ViewMode.mode2D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
              sceneRecords: [MathSceneRecord(id: 'loaded', kind: 'media')],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    controller.setSceneRecord(MathSceneRecord(id: 'asset', kind: 'media'));
    controller.setSceneRecord(
      MathSceneRecord(
        id: 'binding',
        kind: 'interaction',
        dependencyIds: const ['asset'],
      ),
    );
    await tester.pump();
    expect(controller.sceneRecords.map((record) => record.id), [
      'loaded',
      'asset',
      'binding',
    ]);
    expect(controller.canUndoScene, isTrue);

    expect(controller.deleteSceneRecord('asset'), ['asset', 'binding']);
    expect(controller.sceneRecords.map((record) => record.id), ['loaded']);
    expect(controller.undoScene(), isTrue);
    await tester.pump();
    expect(pageKey.currentState!.hasChanges, isTrue);
    final stored = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'working',
        drawing: controller.snapshot!,
      ).encode(),
    );
    expect(stored.drawing.sceneRecords.map((record) => record.id), [
      'loaded',
      'asset',
      'binding',
    ]);

    expect(controller.redoScene(), isTrue);
    await tester.pump();
    expect(controller.sceneRecords.map((record) => record.id), ['loaded']);
    expect(controller.canRedoScene, isFalse);
  });
}
