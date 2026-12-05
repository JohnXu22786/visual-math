import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';
import 'package:visual_math_example/orbiting_math_splash.dart';

class MemoryStorage extends MathDrawingStorage {
  MemoryStorage(this.document);
  MathDrawingDocument document;

  @override
  Future<void> save(MathDrawingDocument value, {bool overwrite = false}) async {
    if (!overwrite && value.name == document.name) {
      throw DuplicateDrawingException(value.name);
    }
    document = value;
  }

  @override
  Future<List<String>> listNames() async => [document.name];

  @override
  Future<MathDrawingDocument?> load(String name) async => document;
}

class SerializedStorage extends MathDrawingStorage {
  final files = <String, String>{};

  @override
  Future<List<String>> listNames() async => files.keys.toList()..sort();

  @override
  Future<MathDrawingDocument?> load(String name) async {
    final source = files[name];
    return source == null ? null : MathDrawingDocument.decode(source);
  }

  @override
  Future<void> save(MathDrawingDocument value, {bool overwrite = false}) async {
    if (!overwrite && files.containsKey(value.name)) {
      throw DuplicateDrawingException(value.name);
    }
    files[value.name] = value.encode();
  }
}

class EmptyStorage extends MathDrawingStorage {
  @override
  Future<List<String>> listNames() async => [];
}

void main() {
  testWidgets('startup splash blocks menu taps until its exit completes', (
    tester,
  ) async {
    var transitionComplete = false;
    final storage = EmptyStorage();
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            ExampleMenu(documentStorage: storage),
            OrbitingMathSplash(
              progress: 1,
              onTransitionComplete: () => transitionComplete = true,
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Files'), warnIfMissed: false);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(transitionComplete, isTrue);
    expect(find.byType(FilesPage), findsNothing);

    await tester.pumpWidget(
      MaterialApp(home: ExampleMenu(documentStorage: storage)),
    );
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(FilesPage), findsOneWidget);
  });

  testWidgets('customized workspace can save a drawing for Files', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final storage = MemoryStorage(
      MathDrawingDocument(
        name: 'Existing',
        drawing: MathDrawingSnapshot(
          formulas: const [FormulaEntry(rawExpression: 'x')],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: const Viewport(xMin: -4, yMin: -3, xMax: 4, yMax: 3),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: ExampleMenu(documentStorage: storage)),
    );
    await tester.tap(find.text('Customized workspace'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byTooltip('保存绘图'));
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'New graph',
    );
    await tester.tap(find.text('继续'));
    await tester.pump();
    expect(storage.document.name, 'New graph');
    expect(storage.document.drawing.formulas.single.rawExpression, 'x^2');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.text('New graph'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Files navigation opens the saved drawing with its state', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final document = MathDrawingDocument(
      name: 'Saved graph',
      extensions: const {
        'vendor': {'setting': 42},
      },
      drawing: MathDrawingSnapshot(
        formulas: const [FormulaEntry(rawExpression: 'x^2')],
        parameters: const {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.move,
        viewport2D: const Viewport(xMin: -4, yMin: -3, xMax: 4, yMax: 3),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: const [],
      ),
    );
    final storage = MemoryStorage(document);
    await tester.pumpWidget(
      MaterialApp(home: ExampleMenu(documentStorage: storage)),
    );
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.text('Saved graph'), findsOneWidget);
    await tester.tap(find.text('Saved graph'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final page = tester.widget<MathDrawingPage>(find.byType(MathDrawingPage));
    expect(page.controller!.snapshot!.formulas.single.rawExpression, 'x^2');
    expect(page.controller!.snapshot!.viewport2D.xMin, -4);
    await tester.tap(find.byTooltip('保存绘图'));
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Saved graph',
    );
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('覆盖'));
    await tester.pump();
    expect(storage.document.extensions, {
      'vendor': {'setting': 42},
    });
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'Files round trip keeps detached legacy plots and an attachment',
    (tester) async {
      final storage = SerializedStorage();
      final legacySurface = Object3D.surface(
        vertices: const [Point3D(1, 2, 3)],
        indices: const [],
        label: 'deleted surface formula',
      ).copyWith(documentId: 'legacy-surface', formulaRowId: 'deleted-surface');
      final legacyCurve = Object3D.curve(
        points: const [],
        label: 'deleted curve formula',
      ).copyWith(documentId: 'legacy-curve', formulaRowId: 'deleted-curve');
      final attachment = PointAttachment(
        pointId: 'attached-point',
        targetId: legacySurface.documentId,
      );
      final legacy = MathDrawingDocument(
        name: 'Archived',
        drawing: MathDrawingSnapshot(
          formulas: const [FormulaEntry(id: 'current', rawExpression: 'x+y')],
          parameters: const {},
          activeView: ViewMode.mode3D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: [
            legacySurface,
            legacyCurve,
            Object3D.point(const Point3D(1, 2, 3))
                .copyWith(documentId: attachment.pointId),
            Object3D.surface(
              vertices: const [Point3D(42, 42, 42)],
              indices: const [],
              label: 'old plot',
            ).copyWith(documentId: 'current-surface', formulaRowId: 'current'),
          ],
          pointAttachments3D: [attachment],
        ),
      ).toJson();
      final drawing = legacy['drawing'] as Map<String, dynamic>;
      final view3D = drawing['view3D'] as Map<String, dynamic>;
      for (final object in view3D['objects'] as List<Map<String, dynamic>>) {
        object.remove('formulaRowDetached');
      }
      storage.files['Archived'] = jsonEncode(legacy);

      Future<void> settle() async {
        for (var frame = 0; frame < 10; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      void expectRestored(MathDrawingSnapshot drawing) {
        final objects = {
          for (final object in drawing.scene3D) object.documentId: object,
        };
        expect(objects['legacy-surface']?.vertices, legacySurface.vertices);
        expect(objects['legacy-surface']?.indices, isEmpty);
        expect(objects['legacy-curve']?.type, Object3DType.curve);
        expect(objects['legacy-curve']?.vertices, isEmpty);
        expect(objects['attached-point']?.type, Object3DType.point);
        expect(drawing.pointAttachments3D.single.pointId, attachment.pointId);
        expect(drawing.pointAttachments3D.single.targetId, attachment.targetId);
        expect(objects['current-surface']?.formulaRowId, 'current');
        expect(objects['current-surface']?.label, 'x+y');
        expect(objects['current-surface']?.indices, isNotEmpty);
      }

      MathDrawingSnapshot workspace() => tester
          .widget<MathDrawingPage>(find.byType(MathDrawingPage))
          .controller!
          .snapshot!;

      await tester.pumpWidget(
        MaterialApp(home: FilesPage(documentStorage: storage)),
      );
      await settle();
      await tester.tap(find.text('Archived'));
      await settle();
      expectRestored(workspace());

      await tester.tap(find.text('2D'));
      await settle();
      expect(workspace().activeView, ViewMode.mode2D);
      await tester.tap(find.text('3D'));
      await settle();
      expect(workspace().activeView, ViewMode.mode3D);
      await tester.tap(find.byTooltip('保存绘图'));
      await settle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Roundtrip',
      );
      await tester.tap(find.text('继续'));
      await settle();
      expectRestored((await storage.load('Roundtrip'))!.drawing);

      await tester.pageBack();
      await settle();
      await tester.tap(find.text('Roundtrip'));
      await settle();
      expectRestored(workspace());
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );
}
