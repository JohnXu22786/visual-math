import 'dart:async';

import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

class _MemoryDrawingStorage extends MathDrawingStorage {
  final Map<String, MathDrawingDocument> documents = {};
  Object? listFailure;
  Object? saveFailure;

  @override
  Future<List<String>> listNames() async {
    if (listFailure case final failure?) throw failure;
    return documents.keys.toList()..sort();
  }

  @override
  Future<MathDrawingDocument?> load(String name) async => documents[name];

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    if (saveFailure case final failure?) throw failure;
    if (documents.containsKey(document.name) && !overwrite) {
      throw DuplicateDrawingException(document.name);
    }
    documents[document.name] = document;
  }
}

class _SerializedDrawingStorage extends MathDrawingStorage {
  final Map<String, String> files = {};

  @override
  Future<List<String>> listNames() async => files.keys.toList()..sort();

  @override
  Future<MathDrawingDocument?> load(String name) async {
    final source = files[name];
    return source == null ? null : MathDrawingDocument.decode(source);
  }

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    if (files.containsKey(document.name) && !overwrite) {
      throw DuplicateDrawingException(document.name);
    }
    files[document.name] = document.encode();
  }
}

class _DelayedLoadStorage extends _MemoryDrawingStorage {
  final loadResult = Completer<MathDrawingDocument?>();
  bool loadStarted = false;

  @override
  Future<MathDrawingDocument?> load(String name) {
    loadStarted = true;
    return loadResult.future;
  }
}

class _DelayedSaveStorage extends _MemoryDrawingStorage {
  final saveStarted = Completer<MathDrawingDocument>();
  final saveResult = Completer<void>();
  bool delaySaves = true;

  @override
  Future<void> save(MathDrawingDocument document, {bool overwrite = false}) {
    if (!delaySaves) {
      documents[document.name] = document;
      return Future.value();
    }
    saveStarted.complete(document);
    return saveResult.future.then((_) {
      documents[document.name] = document;
    });
  }
}

class _QueuedLoadStorage extends _MemoryDrawingStorage {
  final loads = <Completer<MathDrawingDocument?>>[];

  @override
  Future<MathDrawingDocument?> load(String name) {
    final load = Completer<MathDrawingDocument?>();
    loads.add(load);
    return load.future;
  }
}

class _DelayedSaveAndLoadStorage extends _DelayedSaveStorage {
  final loadStarted = Completer<String>();
  final loadResult = Completer<MathDrawingDocument?>();

  @override
  Future<MathDrawingDocument?> load(String name) {
    loadStarted.complete(name);
    return loadResult.future;
  }
}

Future<void> _pumpWorkspace(WidgetTester tester) async {
  // Keep pumping deterministic frames for the canvas' active animation ticker.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('only the latest concurrent drawing load can be applied', (
    tester,
  ) async {
    final storage = _QueuedLoadStorage();
    final controller = MathDrawingController();
    MathDrawingSnapshot drawing(double xMin) => MathDrawingSnapshot(
      formulas: const [],
      parameters: const {},
      activeView: ViewMode.mode2D,
      activeTool: ConstructionTool.move,
      viewport2D: Viewport(xMin: xMin, yMin: -10, xMax: 10, yMax: 10),
      camera3D: const Camera3D(),
      projection3D: ProjectionType.parallel,
      scene3D: const [],
    );
    final older = MathDrawingDocument(name: 'Older', drawing: drawing(-20));
    final newer = MathDrawingDocument(name: 'Newer', drawing: drawing(-30));
    storage.documents.addAll({'Older': older, 'Newer': newer});
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Older'));
    await _pumpWorkspace(tester);
    expect(storage.loads, hasLength(1));

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Newer'));
    await _pumpWorkspace(tester);
    expect(storage.loads, hasLength(2));

    storage.loads[1].complete(newer);
    await tester.pump();
    await _pumpWorkspace(tester);
    storage.loads[0].complete(older);
    await tester.pump();
    await _pumpWorkspace(tester);

    expect(controller.snapshot!.viewport2D.xMin, -30);
    expect(find.textContaining('无法打开绘图'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ignores errors from an obsolete drawing load', (tester) async {
    final storage = _QueuedLoadStorage();
    final errors = <String>[];
    final controller = MathDrawingController()..onError = errors.add;
    storage.documents.addAll({
      'Older': MathDrawingDocument(
        name: 'Older',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      ),
      'Newer': MathDrawingDocument(
        name: 'Newer',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: const Viewport(xMin: -30, yMin: -10, xMax: 10, yMax: 10),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      ),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Older'));
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Newer'));
    await _pumpWorkspace(tester);

    storage.loads[1].complete(storage.documents['Newer']);
    await tester.pump();
    await _pumpWorkspace(tester);
    storage.loads[0].completeError(Exception('obsolete load failed'));
    await tester.pump();
    await _pumpWorkspace(tester);

    expect(controller.snapshot!.viewport2D.xMin, -30);
    expect(errors, isEmpty);
    expect(find.textContaining('无法打开绘图'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('canceling a newer open attempt invalidates a pending load', (
    tester,
  ) async {
    final storage = _QueuedLoadStorage();
    final controller = MathDrawingController();
    storage.documents['Older'] = MathDrawingDocument(
      name: 'Older',
      drawing: MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.move,
        viewport2D: const Viewport(xMin: -30, yMin: -10, xMax: 10, yMax: 10),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: const [],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Older'));
    await _pumpWorkspace(tester);
    expect(storage.loads, hasLength(1));

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tapAt(const Offset(1, 1));
    await _pumpWorkspace(tester);
    storage.loads.single.complete(storage.documents['Older']);
    await tester.pump();
    await _pumpWorkspace(tester);

    expect(controller.snapshot!.viewport2D.xMin, -10);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'canceling a newer open while saving keeps the current workspace',
    (tester) async {
      final storage = _DelayedSaveStorage();
      MathDrawingSnapshot drawing(double xMin) => MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport(xMin: xMin, yMin: -10, xMax: 10, yMax: 10),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: const [],
      );
      storage.documents.addAll({
        'A': MathDrawingDocument(name: 'A', drawing: drawing(-20)),
        'B': MathDrawingDocument(name: 'B', drawing: drawing(-30)),
      });
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            initialExpression: 'x^2',
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            controller: controller,
            options: const MathWorkspaceOptions(
              show3D: false,
              showFormulaEditor: false,
              showKeyboard: false,
            ),
          ),
        ),
      );
      await _pumpWorkspace(tester);

      await tester.tap(find.byTooltip('添加公式'));
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('A'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField), 'Current edits');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      final saved = await storage.saveStarted.future;
      expect(saved.drawing.formulas, hasLength(2));

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('B'));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);

      storage.saveResult.complete();
      await tester.pump();
      await _pumpWorkspace(tester);

      expect(controller.snapshot!.viewport2D.xMin, -10);
      expect(controller.snapshot!.formulas, hasLength(2));
      expect(
        storage.documents['Current edits']!.drawing.formulas,
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'canceling a newer open invalidates an older open saving after its load',
    (tester) async {
      final storage = _DelayedSaveAndLoadStorage();
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            initialExpression: 'x^2',
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            controller: controller,
            options: const MathWorkspaceOptions(
              show3D: false,
              showFormulaEditor: false,
              showKeyboard: false,
            ),
          ),
        ),
      );
      await _pumpWorkspace(tester);
      final target = MathDrawingDocument(
        name: 'Target',
        drawing: controller.snapshot!,
      );
      storage.documents[target.name] = target;

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Target'));
      await _pumpWorkspace(tester);
      expect(storage.loadStarted.isCompleted, isTrue);
      expect(await storage.loadStarted.future, 'Target');
      expect(find.text('有未保存的更改'), findsNothing);

      await tester.tap(find.byTooltip('添加公式'));
      await _pumpWorkspace(tester);
      storage.loadResult.complete(target);
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField), 'Current edits');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);
      final saved = await storage.saveStarted.future;
      expect(saved.drawing.formulas, hasLength(2));

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      expect(find.text('Target'), findsOneWidget);
      await tester.tapAt(const Offset(1, 1));
      await _pumpWorkspace(tester);
      expect(find.text('Target'), findsNothing);

      storage.saveResult.complete();
      await _pumpWorkspace(tester);
      expect(controller.snapshot!.formulas, hasLength(2));
      expect(storage.documents['Current edits'], same(saved));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a pending save does not rename a newly opened drawing', (
    tester,
  ) async {
    final storage = _DelayedSaveStorage();
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);
    final target = MathDrawingDocument(
      name: 'Target',
      drawing: controller.snapshot!,
    );
    storage.documents[target.name] = target;

    await tester.tap(find.byTooltip('添加公式'));
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Older workspace');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    expect(storage.saveStarted.isCompleted, isTrue);
    final saved = await storage.saveStarted.future;
    expect(saved.drawing.formulas, hasLength(2));

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Target'));
    await _pumpWorkspace(tester);
    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await _pumpWorkspace(tester);

    storage.saveResult.complete();
    await _pumpWorkspace(tester);
    expect(storage.documents['Older workspace'], same(saved));
    expect(controller.snapshot!.formulas, hasLength(1));
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).decoration!.hintText,
      'Target',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saves a named drawing and reopens it from the Files list', (
    tester,
  ) async {
    final storage = _MemoryDrawingStorage();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Quadratic');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    expect(
      storage.documents['Quadratic']!.drawing.formulas.single.rawExpression,
      'x^2',
    );

    storage.documents['Quadratic'] = MathDrawingDocument(
      name: 'Quadratic',
      drawing: storage.documents['Quadratic']!.drawing,
      extensions: const {
        'vendor': {'flag': true},
      },
    );
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    expect(find.text('Quadratic'), findsOneWidget);
    await tester.tap(find.text('Quadratic'));
    await _pumpWorkspace(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Quadratic');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('覆盖'));
    await _pumpWorkspace(tester);
    expect(storage.documents['Quadratic']!.extensions, {
      'vendor': {'flag': true},
    });

    await tester.tap(find.byTooltip('添加公式'));
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Quadratic updated');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    final updated = storage.documents['Quadratic updated'];
    expect(updated!.extensions, {
      'vendor': {'flag': true},
    });
    final ids = updated.drawing.formulas.map((formula) => formula.id).toSet();
    expect(ids.length, updated.drawing.formulas.length);
  });

  testWidgets(
    'saved blank formula keeps or removes its 3D surface based on Draw action',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final storage = _SerializedDrawingStorage();
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            initialExpression: 'x+y',
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            controller: controller,
          ),
        ),
      );
      await _pumpWorkspace(tester);
      await tester.tap(find.text('3D'));
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('绘制').first);
      await _pumpWorkspace(tester);
      final canvas3D = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      final construction = Object3D.point(const Point3D(1, 2, 3))
          .copyWith(documentId: 'construction-point');
      canvas3D.setObjects([...canvas3D.objects, construction]);

      Future<void> saveAs(String name) async {
        await tester.tap(find.byTooltip('保存绘图'));
        await _pumpWorkspace(tester);
        await tester.enterText(find.byType(TextField).last, name);
        await tester.tap(find.text('继续'));
        await _pumpWorkspace(tester);
        if (find.text('覆盖').evaluate().isNotEmpty) {
          await tester.tap(find.text('覆盖'));
          await _pumpWorkspace(tester);
        }
      }

      Future<void> reopen(String name) async {
        await tester.tap(find.byTooltip('打开绘图'));
        await _pumpWorkspace(tester);
        await tester.tap(find.text(name));
        await _pumpWorkspace(tester);
      }

      await saveAs('Source');
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      await saveAs('Blank');

      await reopen('Blank');
      var canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        hasLength(1),
      );

      await tester.tap(find.byTooltip('绘制').first);
      await _pumpWorkspace(tester);
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );
      await saveAs('Blank');
      expect(
        MathDrawingDocument.decode(storage.files['Blank']!)
            .drawing
            .formulas
            .single
            .hiddenPlot3D,
        isNull,
      );
      expect(
        MathDrawingDocument.decode(storage.files['Blank']!).drawing.scene3D
            .where((object) => object.formulaRowId != null),
        isEmpty,
      );
      await reopen('Blank');

      canvas = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D, skipOffstage: false),
      );
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );

      // The built-in keyboard's Draw command is another explicit plotting
      // entry point and must commit the same removal as the row action.
      await reopen('Source');
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.calculate_outlined).first);
      await _pumpWorkspace(tester);
      expect(find.text('绘图'), findsOneWidget);
      await tester.tap(find.text('绘图'));
      await _pumpWorkspace(tester);
      canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );
      await saveAs('Keyboard Removed');
      await reopen('Keyboard Removed');
      canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );

      await reopen('Source');
      await tester.tap(find.byIcon(Icons.keyboard).first);
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('添加公式'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField).last, 'x+');
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制').first);
      await _pumpWorkspace(tester);
      canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );
      await saveAs('Invalid Other');
      await reopen('Invalid Other');
      canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );

      await reopen('Source');
      await tester.tap(find.text('2D'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      await saveAs('2D Blank');
      await reopen('2D Blank');
      canvas = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D, skipOffstage: false),
      );
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        hasLength(1),
      );
      await tester.tap(find.byTooltip('绘制').first);
      await _pumpWorkspace(tester);
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );
      expect(
        canvas.objects.where(
          (object) => object.documentId == 'construction-point',
        ),
        hasLength(1),
      );
      await saveAs('2D Blank');
      await reopen('2D Blank');
      canvas = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D, skipOffstage: false),
      );
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );
      await tester.tap(find.text('3D'));
      await _pumpWorkspace(tester);
      canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(
        canvas.objects.where((object) => object.formulaRowId != null),
        isEmpty,
      );
      expect(
        canvas.objects.where(
          (object) => object.documentId == 'construction-point',
        ),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'archived blank row cannot restore a plot missing from the scene',
    (tester) async {
      final storage = _SerializedDrawingStorage();
      final controller = MathDrawingController();
      final surface = Object3D.surface(
        vertices: const [Point3D(0, 0, 0), Point3D(1, 0, 0), Point3D(0, 1, 0)],
        indices: const [0, 1, 2],
        label: 'x+y',
      );
      final savedSurface = surface.copyWith(
        documentId: 'saved-surface',
        formulaRowId: 'invalid-draft',
      );
      final hiddenSurface = surface.copyWith(
        documentId: 'hidden-surface',
        formulaRowId: 'hidden',
      );
      final document = MathDrawingDocument(
        name: 'Archived drawing',
        drawing: MathDrawingSnapshot(
          formulas: [
            FormulaEntry(
              id: 'blank',
              rawExpression: ' ',
              hiddenPlot3D: surface.copyWith(
                documentId: 'removed-surface',
                formulaRowId: 'blank',
              ),
            ),
            const FormulaEntry(id: 'invalid-draft', rawExpression: 'x+'),
            FormulaEntry(
              id: 'hidden',
              rawExpression: 'x+y',
              visible: false,
              hiddenPlot3D: hiddenSurface,
            ),
          ],
          parameters: const {},
          activeView: ViewMode.mode3D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: [
            savedSurface,
            Object3D.point(const Point3D(0, 0, 0))
                .copyWith(documentId: 'attached-point'),
          ],
          pointAttachments3D: const [
            PointAttachment(
              pointId: 'attached-point',
              targetId: 'saved-surface',
            ),
          ],
        ),
      );
      storage.files[document.name] = document.encode();

      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: controller,
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            options: const MathWorkspaceOptions(showFormulaEditor: false),
          ),
        ),
      );
      await _pumpWorkspace(tester);

      Future<void> reopen(String name) async {
        await tester.tap(find.byTooltip('打开绘图'));
        await _pumpWorkspace(tester);
        await tester.tap(find.text(name));
        await _pumpWorkspace(tester);
      }

      void expectRestoredPlots(MathDrawingSnapshot snapshot) {
        expect(
          snapshot.scene3D.map((object) => object.documentId),
          unorderedEquals(['saved-surface', 'attached-point']),
        );
        expect(snapshot.pointAttachments3D.single.targetId, 'saved-surface');
        expect(snapshot.formulas.first.rawExpression.trim(), isEmpty);
        expect(snapshot.formulas.first.hiddenPlot3D, isNull);
        expect(snapshot.formulas.last.visible, isFalse);
        expect(
          snapshot.formulas.last.hiddenPlot3D?.documentId,
          'hidden-surface',
        );
      }

      await reopen(document.name);
      expectRestoredPlots(controller.snapshot!);
      await tester.tap(find.text('2D'));
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField), 'Archived round trip');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      final saved = (await storage.load('Archived round trip'))!.drawing;
      expect(saved.activeView, ViewMode.mode2D);
      expectRestoredPlots(saved);

      await reopen('Archived round trip');
      await tester.tap(find.text('3D'));
      await _pumpWorkspace(tester);
      expectRestoredPlots(controller.snapshot!);
    },
  );

  testWidgets(
    'deferred invalid 3D replot cannot restore a removed surface from style',
    (tester) async {
      final controller = MathDrawingController();
      final document = MathDrawingDocument(
        name: 'Blank draft in 2D',
        drawing: MathDrawingSnapshot(
          formulas: const [FormulaEntry(id: 'draft', rawExpression: '')],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: [
            Object3D.surface(
              vertices: const [
                Point3D(0, 0, 0),
                Point3D(1, 0, 0),
                Point3D(0, 1, 0),
              ],
              indices: const [0, 1, 2],
              color: 0xff123456,
              label: 'x+y',
            ).copyWith(documentId: 'prior-surface', formulaRowId: 'draft'),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: controller,
            initialDocument: document,
            initialMathematicalMode: false,
            initialShowWebView: false,
          ),
        ),
      );
      await _pumpWorkspace(tester);
      expect(controller.scene3D.single.documentId, 'prior-surface');

      await controller.plot();
      await _pumpWorkspace(tester);
      expect(controller.scene3D, isEmpty);
      await tester.enterText(find.byType(TextField), 'x+');
      await tester.tap(find.text('3D'));
      await _pumpWorkspace(tester);
      expect(controller.scene3D, isEmpty);

      await tester.enterText(find.byType(TextField), 'x-y');
      await controller.plot();
      await _pumpWorkspace(tester);
      final replacement = controller.scene3D.single;
      expect(replacement.label, 'x-y');
      expect(replacement.color, 0xff123456);
    },
  );

  testWidgets(
    'legacy triangle-free surface and attachment survive Files 2D/3D save reopen',
    (tester) async {
      final storage = _SerializedDrawingStorage();
      final initial = MathDrawingSnapshot(
        formulas: const [FormulaEntry(id: 'old-row-id', rawExpression: '')],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: const Viewport(xMin: -10, yMin: -10, xMax: 10, yMax: 10),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: [
          Object3D.surface(
            vertices: const [Point3D(1, 2, 3)],
            indices: const [],
            label: 'legacy surface',
          ).copyWith(
            documentId: 'legacy-surface-id',
            formulaRowId: 'old-row-id',
          ),
          Object3D.point(const Point3D(1, 2, 4))
              .copyWith(documentId: 'legacy-point-id'),
        ],
        pointAttachments3D: const [
          PointAttachment(
            pointId: 'legacy-point-id',
            targetId: 'legacy-surface-id',
          ),
        ],
      );
      // Seed the Files list with serialized .vm content. The zero-index surface
      // reproduces an older saved mesh that contains a surface vertex but no
      // triangles, while retaining the persisted object and attachment IDs.
      final legacyDocument = MathDrawingDocument(
        name: 'Legacy',
        drawing: initial,
      );
      storage.files['Legacy'] = legacyDocument.encode();
      expect(
        MathDrawingDocument.decode(storage.files['Legacy']!).drawing.scene3D,
        hasLength(2),
      );

      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: controller,
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            options: const MathWorkspaceOptions(
              show2D: true,
              show3D: true,
              initialView: ViewMode.mode3D,
              showFormulaEditor: false,
              showKeyboard: false,
            ),
          ),
        ),
      );
      await _pumpWorkspace(tester);

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Legacy'));
      await _pumpWorkspace(tester);
      expect(
        controller.snapshot!.scene3D.map((object) => object.documentId),
        containsAll(['legacy-surface-id', 'legacy-point-id']),
      );

      await tester.tap(find.text('2D'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('3D'));
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField), 'Legacy round trip');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Legacy round trip'));
      await _pumpWorkspace(tester);

      final reopened = controller.snapshot!;
      final surface = reopened.scene3D.singleWhere(
        (object) => object.documentId == 'legacy-surface-id',
      );
      expect(surface.type, Object3DType.surface);
      expect(surface.indices, isEmpty);
      expect(surface.formulaRowId, 'old-row-id');
      expect(
        reopened.scene3D.map((object) => object.documentId),
        containsAll(['legacy-surface-id', 'legacy-point-id']),
      );
      expect(reopened.pointAttachments3D, hasLength(1));
      expect(reopened.pointAttachments3D.single.pointId, 'legacy-point-id');
      expect(reopened.pointAttachments3D.single.targetId, 'legacy-surface-id');
      expect(tester.takeException(), isNull);
    },
  );

  for (final failLoad in [false, true]) {
    testWidgets(
      'ignores a ${failLoad ? 'failed' : 'successful'} drawing load after disposal',
      (tester) async {
        final storage = _DelayedLoadStorage();
        final errors = <String>[];
        final controller = MathDrawingController()..onError = errors.add;
        await tester.pumpWidget(
          MaterialApp(
            home: MathDrawingPage(
              initialMathematicalMode: false,
              initialShowWebView: false,
              documentStorage: storage,
              controller: controller,
              options: const MathWorkspaceOptions(
                show3D: false,
                showFormulaEditor: false,
                showKeyboard: false,
              ),
            ),
          ),
        );
        await _pumpWorkspace(tester);
        await tester.tap(find.byTooltip('保存绘图'));
        await _pumpWorkspace(tester);
        await tester.enterText(find.byType(TextField), 'Delayed');
        await tester.tap(find.text('继续'));
        await _pumpWorkspace(tester);
        final document = storage.documents['Delayed']!;

        await tester.tap(find.byTooltip('打开绘图'));
        await _pumpWorkspace(tester);
        await tester.tap(find.text('Delayed'));
        await _pumpWorkspace(tester);
        expect(storage.loadStarted, isTrue);
        await tester.pumpWidget(const SizedBox());
        if (failLoad) {
          storage.loadResult.completeError(Exception('load failed'));
        } else {
          storage.loadResult.complete(document);
        }
        await tester.pump();
        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('does not prompt again after saving edits during load', (
    tester,
  ) async {
    final storage = _DelayedLoadStorage();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Target');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    final target = storage.documents['Target']!;

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Target'));
    await _pumpWorkspace(tester);
    expect(storage.loadStarted, isTrue);

    await tester.tap(find.byTooltip('添加公式'));
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Saved during load');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);

    storage.loadResult.complete(target);
    await tester.pump();
    await _pumpWorkspace(tester);

    expect(find.text('有未保存的更改'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not re-prompt for changes already discarded before load', (
    tester,
  ) async {
    final storage = _DelayedLoadStorage();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Target');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    final target = storage.documents['Target']!;

    await tester.tap(find.byTooltip('添加公式'));
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Target'));
    await _pumpWorkspace(tester);
    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await _pumpWorkspace(tester);
    expect(storage.loadStarted, isTrue);

    storage.loadResult.complete(target);
    await tester.pump();
    await _pumpWorkspace(tester);

    expect(find.text('有未保存的更改'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'rechecks edits made while saving before opening another drawing',
    (tester) async {
      final storage = _DelayedSaveStorage();
      final target = MathDrawingDocument(
        name: 'Target',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      );
      storage.documents['Target'] = target;
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            initialExpression: 'x^2',
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            controller: controller,
            options: const MathWorkspaceOptions(
              show3D: false,
              showFormulaEditor: false,
              showKeyboard: false,
            ),
          ),
        ),
      );
      await _pumpWorkspace(tester);

      storage.delaySaves = false;
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField), 'Baseline');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      storage.delaySaves = true;

      await tester.tap(find.byTooltip('添加公式'));
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Target'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField), 'Draft');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      final persisted = await storage.saveStarted.future;
      expect(persisted.drawing.formulas, hasLength(2));

      await tester.tap(find.byTooltip('添加公式'));
      await _pumpWorkspace(tester);
      storage.saveResult.complete();
      await tester.pump();
      await _pumpWorkspace(tester);

      expect(find.text('有未保存的更改'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);
      expect(controller.snapshot!.formulas, hasLength(3));
      expect(storage.documents['Draft']!.drawing.formulas, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('rechecks unsaved edits made while a drawing loads', (
    tester,
  ) async {
    final storage = _DelayedLoadStorage();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Target');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    final target = storage.documents['Target']!;

    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('Target'));
    await _pumpWorkspace(tester);
    expect(storage.loadStarted, isTrue);

    await tester.tap(find.byTooltip('添加公式'));
    await _pumpWorkspace(tester);
    storage.loadResult.complete(target);
    await tester.pump();
    await _pumpWorkspace(tester);

    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Preserved');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);

    expect(storage.documents['Preserved']!.drawing.formulas, hasLength(2));
    expect(
      storage.documents['Preserved']!.drawing.formulas.first.rawExpression,
      'x^2',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saving preserves the unavailable view of an opened document', (
    tester,
  ) async {
    for (final show2D in [true, false]) {
      final drawing = MathDrawingSnapshot(
        formulas: [],
        parameters: {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.move,
        viewport2D: const Viewport(xMin: -3, yMin: -4, xMax: 5, yMax: 6),
        camera3D: const Camera3D(target: Point3D(1, 2, 3), distance: 17),
        projection3D: ProjectionType.perspective,
        showAxes2D: false,
        showGrid2D: false,
        showZeros2D: true,
        showExtrema2D: true,
        showAxes3D: false,
        showPlane3D: false,
        showGrid3D: true,
        showLabels3D: false,
        scene3D: [
          Object3D.point(const Point3D(1, 2, 3)).copyWith(documentId: 'p'),
          Object3D.sphere(
            center: const Point3D(0, 0, 0),
            radius: 3,
          ).copyWith(documentId: 's'),
        ],
        pointAttachments3D: const [
          PointAttachment(pointId: 'p', targetId: 's'),
        ],
        constructionDependencies3D: [
          ConstructionDependency(
            objectId: 's',
            tool: ConstructionTool.sphere,
            inputPoints: const [Point3D(1, 2, 3)],
            sourcePointIds: const ['p'],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 5,
          ),
        ],
      );
      final storage = _MemoryDrawingStorage()
        ..documents['Original'] = MathDrawingDocument(
          name: 'Original',
          drawing: drawing,
        );
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            options: MathWorkspaceOptions(
              show2D: show2D,
              show3D: !show2D,
              initialView: show2D ? ViewMode.mode2D : ViewMode.mode3D,
              showFormulaEditor: false,
              showKeyboard: false,
            ),
          ),
        ),
      );
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Original'));
      await _pumpWorkspace(tester);
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      final saved =
          storage.documents['Saved']!.toJson()['drawing']
              as Map<String, dynamic>;
      final original =
          storage.documents['Original']!.toJson()['drawing']
              as Map<String, dynamic>;
      expect(
        saved[show2D ? 'view3D' : 'view2D'],
        original[show2D ? 'view3D' : 'view2D'],
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('shows storage errors when saving and listing fail', (
    tester,
  ) async {
    final storage = _MemoryDrawingStorage()
      ..saveFailure = Exception('disk unavailable')
      ..listFailure = Exception('storage unavailable');
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField), 'Unavailable');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    expect(find.textContaining('无法保存绘图'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2100));
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    expect(find.textContaining('无法读取绘图列表'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
