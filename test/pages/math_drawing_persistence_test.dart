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

class _DelayedListAndSaveStorage extends _DelayedSaveStorage {
  final listResult = Completer<List<String>>();

  @override
  Future<List<String>> listNames() => listResult.future;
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

Future<void> _plotWithKeyboard(WidgetTester tester) async {
  final apply = find.byTooltip('绘制');
  if (apply.evaluate().isEmpty) {
    await tester.tap(find.byTooltip('公式操作').first);
    await _pumpWorkspace(tester);
    await tester.tap(find.text('打开数学键盘'));
    await _pumpWorkspace(tester);
  }
  await tester.ensureVisible(apply.first);
  await tester.tap(apply.first);
  await _pumpWorkspace(tester);
  final hide = find.byTooltip('收起数学键盘');
  if (hide.evaluate().isNotEmpty) {
    await tester.tap(hide);
    await _pumpWorkspace(tester);
  }
  final menu = find.byTooltip('公式操作').first;
  await tester.ensureVisible(menu);
  await tester.tap(menu);
  await _pumpWorkspace(tester);
  final sourceMode = find.text('切换到 LaTeX 输入');
  if (sourceMode.evaluate().isNotEmpty) {
    await tester.tap(sourceMode);
    await _pumpWorkspace(tester);
  }
}

Future<NavigatorState> _pushWorkspace(
  WidgetTester tester,
  MathDrawingPage page, {
  bool hostCanPop = true,
  bool nested = false,
  Future<bool> Function()? hostWillPop,
  VoidCallback? beforeFirstPostFrame,
}) async {
  final key = GlobalKey<NavigatorState>();
  const files = Scaffold(body: Text('Files'));
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: nested ? null : key,
      home: nested
          ? Navigator(
              key: key,
              onGenerateRoute: (_) =>
                  MaterialPageRoute<void>(builder: (_) => files),
            )
          : files,
    ),
  );
  final navigator = key.currentState!;
  unawaited(
    navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) {
          if (beforeFirstPostFrame != null) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => beforeFirstPostFrame(),
            );
          }
          final workspace = PopScope<void>(
            canPop: hostCanPop,
            child: page.options.showScaffold ? page : Scaffold(body: page),
          );
          if (hostWillPop == null) return workspace;
          // ignore: deprecated_member_use
          return WillPopScope(onWillPop: hostWillPop, child: workspace);
        },
      ),
    ),
  );
  await _pumpWorkspace(tester);
  return navigator;
}

void main() {
  Future<void> startNamed(
    WidgetTester tester,
    _MemoryDrawingStorage storage,
  ) async {
    await _pushWorkspace(
      tester,
      MathDrawingPage(
        initialMathematicalMode: false,
        initialShowWebView: false,
        documentStorage: storage,
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'x+1');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.widgetWithText(TextField, '名称'), 'A');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
  }

  testWidgets('Done validates and submits Save and Save As names', (
    tester,
  ) async {
    final storage = _MemoryDrawingStorage();
    await _pushWorkspace(
      tester,
      MathDrawingPage(
        initialMathematicalMode: false,
        initialShowWebView: false,
        documentStorage: storage,
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'x+1');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    final field = find.widgetWithText(TextField, '名称');
    await tester.enterText(field, '  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _pumpWorkspace(tester);
    expect(find.text('请输入绘图名称后继续。'), findsOneWidget);
    expect(storage.documents, isEmpty);
    await tester.enterText(field, ' A ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _pumpWorkspace(tester);
    expect(storage.documents.keys, ['A']);
    await tester.tap(find.byTooltip('另存为'));
    await _pumpWorkspace(tester);
    await tester.enterText(field, ' B ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _pumpWorkspace(tester);
    expect(storage.documents.keys, unorderedEquals(['A', 'B']));
  });

  testWidgets('Save As switches the active file only after success', (
    tester,
  ) async {
    final storage = _MemoryDrawingStorage();
    await startNamed(tester, storage);
    final original = storage.documents['A']!;
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(storage.documents['A'], same(original));
    await tester.enterText(find.byType(TextField).first, 'x+2');
    storage.documents['B'] = MathDrawingDocument(
      name: 'B',
      drawing: original.drawing,
    );
    Future<void> saveAs() async {
      await tester.tap(find.byTooltip('另存为'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'B');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
    }

    await saveAs();
    await tester.tap(find.text('取消'));
    await _pumpWorkspace(tester);
    storage.saveFailure = StateError('full');
    await saveAs();
    expect(find.text('无法保存绘图。'), findsOneWidget);
    storage.saveFailure = null;
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+2',
    );
    expect(
      storage.documents['B']!.drawing.formulas.single.rawExpression,
      'x+1',
    );
    await saveAs();
    await tester.tap(find.text('覆盖'));
    await _pumpWorkspace(tester);
    expect(
      storage.documents['B']!.drawing.formulas.single.rawExpression,
      'x+2',
    );
    await tester.enterText(find.byType(TextField).first, 'x+3');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(
      storage.documents['B']!.drawing.formulas.single.rawExpression,
      'x+3',
    );
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+2',
    );
  });

  testWidgets('Save refuses missing or replaced files and keeps edits dirty', (
    tester,
  ) async {
    final storage = _MemoryDrawingStorage();
    await startNamed(tester, storage);
    final original = storage.documents.remove('A')!;
    await tester.enterText(find.byType(TextField).first, 'x+2');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(find.text('原绘图已被移除或更改，请另存为。'), findsOneWidget);
    expect(storage.documents, isEmpty);
    final replacement = MathDrawingDocument(
      name: 'A',
      drawing: original.drawing,
      extensions: const {'revision': 2},
    );
    storage.documents['A'] = replacement;
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(storage.documents['A'], same(replacement));
    await tester.tap(find.byType(BackButton));
    await _pumpWorkspace(tester);
    expect(find.text('有未保存的更改'), findsOneWidget);
  });

  testWidgets('reopening the pending save target waits for the write', (
    tester,
  ) async {
    final storage = _DelayedSaveStorage()..delaySaves = false;
    await startNamed(tester, storage);
    storage.delaySaves = true;
    await tester.enterText(find.byType(TextField).first, 'x+2');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(storage.saveStarted.isCompleted, isTrue);
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('A'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('放弃'));
    await _pumpWorkspace(tester);
    storage.saveResult.complete();
    await _pumpWorkspace(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'x+2',
    );
    storage.delaySaves = false;
    await tester.enterText(find.byType(TextField).first, 'x+3');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+3',
    );
  });

  for (final updatedExternally in [false, true]) {
    testWidgets(
      updatedExternally
          ? 'a delayed open respects an external update after an overlapping save'
          : 'a delayed open retains its target save across another Save As',
      (tester) async {
        final storage = _QueuedLoadStorage();
        await startNamed(tester, storage);
        final original = storage.documents['A'];
        await tester.tap(find.byTooltip('打开绘图'));
        await _pumpWorkspace(tester);
        await tester.tap(find.text('A'));
        await _pumpWorkspace(tester);
        await tester.enterText(find.byType(TextField).first, 'x+2');
        await tester.tap(find.byTooltip('保存绘图'));
        await _pumpWorkspace(tester);
        storage.loads.last.complete(original);
        await _pumpWorkspace(tester);
        expect(
          storage.documents['A']!.drawing.formulas.single.rawExpression,
          'x+2',
        );
        await tester.tap(find.byTooltip('另存为'));
        await _pumpWorkspace(tester);
        await tester.enterText(find.widgetWithText(TextField, '名称'), 'B');
        await tester.tap(find.text('继续'));
        await _pumpWorkspace(tester);
        if (updatedExternally) storage.documents['A'] = original!;
        storage.loads.first.complete(original);
        await _pumpWorkspace(tester);
        expect(storage.loads, hasLength(3));
        storage.loads.last.complete(storage.documents['A']);
        await _pumpWorkspace(tester);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          updatedExternally ? 'x+1' : 'x+2',
        );
      },
    );
  }
  testWidgets('Open protects a revert during an in-place save', (tester) async {
    final storage = _DelayedSaveStorage()..delaySaves = false;
    await startNamed(tester, storage);
    storage.documents['B'] = MathDrawingDocument(
      name: 'B',
      drawing: storage.documents['A']!.drawing,
    );
    storage.delaySaves = true;
    await tester.enterText(find.byType(TextField).first, 'x+2');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    await tester.enterText(find.byType(TextField).first, 'x+1');
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('B'));
    await _pumpWorkspace(tester);
    storage.saveResult.complete();
    await _pumpWorkspace(tester);
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+2',
    );
  });

  testWidgets('reopening after Save respects a newer stored version', (
    tester,
  ) async {
    final storage = _QueuedLoadStorage();
    await startNamed(tester, storage);
    final original = storage.documents['A'];
    await tester.enterText(find.byType(TextField).first, 'x+2');
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('A'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('保存'));
    await _pumpWorkspace(tester);
    storage.loads.single.complete(original);
    await _pumpWorkspace(tester);
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+2',
    );
    // Another writer restores the original after the local write.
    storage.documents['A'] = original!;
    storage.loads.last.complete(original);
    await _pumpWorkspace(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'x+1',
    );
  });

  testWidgets('returning through another file waits for an older save', (
    tester,
  ) async {
    final storage = _DelayedSaveStorage()..delaySaves = false;
    await startNamed(tester, storage);
    storage.documents['B'] = MathDrawingDocument(
      name: 'B',
      drawing: storage.documents['A']!.drawing,
    );
    storage.delaySaves = true;
    await tester.enterText(find.byType(TextField).first, 'x+2');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    Future<void> open(String name) async {
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text(name));
      await _pumpWorkspace(tester);
    }

    await open('B');
    await tester.tap(find.text('放弃'));
    await _pumpWorkspace(tester);
    await open('A');
    storage.saveResult.complete();
    await _pumpWorkspace(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'x+2',
    );
    storage.delaySaves = false;
    await tester.enterText(find.byType(TextField).first, 'x+3');
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+3',
    );
  });

  testWidgets('repeated Save taps share a write without clearing newer edits', (
    tester,
  ) async {
    final storage = _DelayedSaveStorage()..delaySaves = false;
    await startNamed(tester, storage);
    storage.delaySaves = true;
    await tester.enterText(find.byType(TextField).first, 'x+2');
    await tester.tap(find.byTooltip('保存绘图'));
    await tester.tap(find.byTooltip('保存绘图'));
    await _pumpWorkspace(tester);
    expect(storage.saveStarted.isCompleted, isTrue);
    await tester.enterText(find.byType(TextField).first, 'x+3');
    storage.saveResult.complete();
    await _pumpWorkspace(tester);
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+2',
    );
    await tester.tap(find.byType(BackButton));
    await _pumpWorkspace(tester);
    expect(find.text('有未保存的更改'), findsOneWidget);
  });

  testWidgets('local analysis toggles and restores on a narrow canvas', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialMathematicalMode: false,
          initialShowWebView: false,
          options: const MathWorkspaceOptions(
            show3D: false,
            showFormulaEditor: false,
            showKeyboard: false,
          ),
          initialDocument: MathDrawingDocument(
            name: 'Constant',
            drawing: MathDrawingSnapshot(
              formulas: [FormulaEntry(rawExpression: '2')],
              parameters: const {},
              activeView: ViewMode.mode2D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
            ),
          ),
        ),
      ),
    );
    await _pumpWorkspace(tester);
    final panel = find.text('选择函数与分析位置');
    MathCanvas canvas() => tester.widget<MathCanvas>(find.byType(MathCanvas));
    Future<void> toggle() async {
      await tester.tap(find.byTooltip('绘图工具'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('局部分析'));
      await _pumpWorkspace(tester);
      await tester.tap(find.byType(CloseButton));
      await _pumpWorkspace(tester);
    }

    expect(panel, findsNothing);
    expect(canvas().localAnalysis, isNull);
    await toggle();
    expect(canvas().localAnalysis!.y, 2);
    await tester.tap(panel);
    await _pumpWorkspace(tester);
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    final editable = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    expect(field.hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(720, 360);
    await _pumpWorkspace(tester);
    expect(field.hitTestable(), findsOneWidget);
    await tester.tap(field);
    await _pumpWorkspace(tester);
    final editingController = tester.widget<EditableText>(editable).controller;
    final focus = tester.widget<EditableText>(editable).focusNode;
    expect(focus.hasFocus, isTrue);
    expect(editingController.text, '0');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '0',
        selection: TextSelection(baseOffset: 0, extentOffset: 1),
      ),
    );
    await tester.pump();
    final selection = editingController.selection;
    expect(selection, const TextSelection(baseOffset: 0, extentOffset: 1));

    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await _pumpWorkspace(tester);
    expect(
      tester.widget<EditableText>(editable).controller,
      same(editingController),
    );
    expect(tester.widget<EditableText>(editable).focusNode, same(focus));
    expect(focus.hasFocus, isTrue);
    expect(editingController.selection, selection);
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(180));
    final renderEditable = tester
        .state<EditableTextState>(editable)
        .renderEditable;
    final caret = renderEditable.getLocalRectForCaret(selection.extent);
    expect(
      renderEditable.localToGlobal(caret.bottomLeft).dy,
      lessThanOrEqualTo(180),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(field);
    await tester.enterText(field, '3');
    await _pumpWorkspace(tester);
    expect(editingController.text, '3');
    expect(canvas().localAnalysis!.x, 3);
    expect(canvas().localAnalysis!.y, 2);
    final done = find.text('完成');
    expect(done.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(done).dy, lessThanOrEqualTo(180));
    expect(tester.takeException(), isNull);
    await tester.tap(done);
    await _pumpWorkspace(tester);
    expect(find.byType(AlertDialog), findsNothing);
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(320, 640);
    await _pumpWorkspace(tester);
    expect(canvas().localAnalysis!.x, 3);
    expect(canvas().localAnalysis!.y, 2);
    expect(controller.snapshot!.showLocalAnalysis2D, isTrue);
    final saved = MathDrawingDocument(
      name: 'Enabled',
      drawing: controller.snapshot!,
    ).encode();
    await toggle();
    expect(panel, findsNothing);
    expect(canvas().localAnalysis, isNull);
    await toggle();
    expect(canvas().localAnalysis!.x, 3);
    await toggle();
    final decoded = MathDrawingDocument.decode(saved).drawing;
    expect(decoded.showLocalAnalysis2D, isTrue);
    controller.restore(decoded);
    await _pumpWorkspace(tester);
    expect(panel, findsOneWidget);
    expect(canvas().localAnalysis!.x, 3);
    expect(canvas().localAnalysis!.y, 2);
  });

  group('workspace Back', () {
    testWidgets('toolbar Back cancels or discards an edited loaded drawing', (
      tester,
    ) async {
      final controller = MathDrawingController();
      final storage = _MemoryDrawingStorage();
      final document = MathDrawingDocument(
        name: 'Drawing',
        drawing: MathDrawingSnapshot(
          formulas: [FormulaEntry(rawExpression: 'x^2')],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: const Viewport(xMin: -10, yMin: -10, xMax: 10, yMax: 10),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      );
      storage.documents[document.name] = document;
      final page = MathDrawingPage(
        initialDocument: document,
        initialMathematicalMode: false,
        initialShowWebView: false,
        controller: controller,
        documentStorage: storage,
      );
      final navigator = await _pushWorkspace(tester, page);
      await tester.enterText(find.byType(TextField).first, 'x+100');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);
      expect(controller.formulas.single.rawExpression, 'x+100');

      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      controller.setFormulas(const [FormulaEntry(rawExpression: 'x+200')]);
      await tester.tap(find.text('放弃'));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(controller.formulas.single.rawExpression, 'x+200');
      await tester.tap(find.text('放弃'));
      await _pumpWorkspace(tester);
      expect(find.text('Files'), findsOneWidget);

      unawaited(
        navigator.push<void>(MaterialPageRoute<void>(builder: (_) => page)),
      );
      await _pumpWorkspace(tester);
      expect(controller.formulas.single.rawExpression, 'x^2');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('Files'), findsOneWidget);
    });

    for (final callback in ['plot', 'viewport', 'selection', 'error']) {
      testWidgets(
        'host edits in a restore $callback notification remain unsaved',
        (tester) async {
          final controller = MathDrawingController();
          final drawing = MathDrawingDocument(
            name: 'Original',
            drawing: MathDrawingSnapshot(
              formulas: [
                FormulaEntry(rawExpression: callback == 'error' ? 'x+' : 'x^2'),
              ],
              parameters: const {},
              activeView: ViewMode.mode2D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
            ),
          );
          var edited = false;
          void edit() {
            if (edited) return;
            edited = true;
            expect(
              controller.formulas.single.rawExpression,
              drawing.drawing.formulas.single.rawExpression,
            );
            controller.setFormulas(const [
              FormulaEntry(rawExpression: 'x+100'),
            ]);
          }

          switch (callback) {
            case 'plot':
              controller.onPlotted = (_) => edit();
            case 'viewport':
              controller.onViewportChanged = (_) => edit();
            case 'selection':
              controller.onSelectionChanged = (_) => edit();
            case 'error':
              controller.onError = (_) => edit();
          }
          await _pushWorkspace(
            tester,
            MathDrawingPage(
              initialDocument: drawing,
              initialMathematicalMode: false,
              initialShowWebView: false,
              controller: controller,
            ),
          );
          expect(controller.formulas.single.rawExpression, 'x+100');
          await tester.tap(find.byType(BackButton));
          await _pumpWorkspace(tester);
          expect(find.text('有未保存的更改'), findsOneWidget);
        },
      );
    }

    testWidgets('an untitled workspace keeps a first-frame host edit dirty', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          controller: controller,
        ),
        beforeFirstPostFrame: () {
          controller.setFormulas(const [FormulaEntry(rawExpression: 'x+100')]);
        },
      );
      expect(controller.formulas.single.rawExpression, 'x+100');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
    });

    for (final restoreAll in [true, false]) {
      testWidgets(
        restoreAll
            ? 'a superseded saved restore cannot mark a newer draft saved'
            : 'a first-frame formula replacement remains unsaved',
        (tester) async {
          final controller = MathDrawingController();
          MathDrawingSnapshot drawing(String source) => MathDrawingSnapshot(
            formulas: [FormulaEntry(rawExpression: source)],
            parameters: const {},
            activeView: ViewMode.mode2D,
            activeTool: ConstructionTool.move,
            viewport2D: Viewport.defaultViewport(),
            camera3D: const Camera3D(),
            projection3D: ProjectionType.parallel,
            scene3D: const [],
          );
          await _pushWorkspace(
            tester,
            MathDrawingPage(
              initialDocument: MathDrawingDocument(
                name: 'Original',
                drawing: drawing('x^2'),
              ),
              initialMathematicalMode: false,
              initialShowWebView: false,
              controller: controller,
            ),
            beforeFirstPostFrame: () {
              if (restoreAll) {
                controller.restore(drawing('x+100'));
              } else {
                controller.setFormulas(drawing('x+100').formulas);
              }
            },
          );
          expect(controller.formulas.single.rawExpression, 'x+100');
          await tester.tap(find.byType(BackButton));
          await _pumpWorkspace(tester);
          expect(find.text('有未保存的更改'), findsOneWidget);
        },
      );
    }

    testWidgets('a first-frame parameter edit remains unsaved', (tester) async {
      late MathWorkspaceRegionActions actions;
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialDocument: MathDrawingDocument(
            name: 'Original',
            drawing: MathDrawingSnapshot(
              formulas: const [FormulaEntry(rawExpression: 'a*x')],
              parameters: {'a': MathParameter()},
              activeView: ViewMode.mode2D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
            ),
          ),
          options: MathWorkspaceOptions(
            formulaEditorBuilder: (_, body, regionActions) {
              actions = regionActions;
              return body;
            },
          ),
          initialMathematicalMode: false,
          initialShowWebView: false,
          controller: controller,
        ),
        beforeFirstPostFrame: () =>
            actions.setParameter('a', MathParameter(value: 2)),
      );
      expect(controller.snapshot!.parameters['a']!.value, 2);
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
    });

    testWidgets('a 3D-only restore reports its camera to the host', (
      tester,
    ) async {
      final controller = MathDrawingController();
      final observedCameras = <Camera3D>[];
      controller.onViewportChanged = (snapshot) {
        observedCameras.add(snapshot.camera3D);
      };
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialDocument: MathDrawingDocument(
            name: '3D drawing',
            drawing: MathDrawingSnapshot(
              formulas: const [FormulaEntry(rawExpression: '')],
              parameters: const {},
              activeView: ViewMode.mode3D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(distance: 42),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
            ),
          ),
          initialMathematicalMode: false,
          initialShowWebView: false,
          options: const MathWorkspaceOptions(
            show2D: false,
            initialView: ViewMode.mode3D,
          ),
          controller: controller,
        ),
      );
      expect(observedCameras.lastOrNull?.distance, 42);
    });

    testWidgets(
      'restoring derived parameters leaves an unedited drawing clean',
      (tester) async {
        final controller = MathDrawingController();
        await _pushWorkspace(
          tester,
          MathDrawingPage(
            controller: controller,
            initialMathematicalMode: false,
            initialShowWebView: false,
            initialDocument: MathDrawingDocument(
              name: 'Unplotted',
              drawing: MathDrawingSnapshot(
                formulas: const [FormulaEntry(rawExpression: 'a*x')],
                parameters: const {},
                activeView: ViewMode.mode2D,
                activeTool: ConstructionTool.move,
                viewport2D: const Viewport(
                  xMin: -10,
                  yMin: -10,
                  xMax: 10,
                  yMax: 10,
                ),
                camera3D: const Camera3D(),
                projection3D: ProjectionType.parallel,
                scene3D: const [],
              ),
            ),
          ),
        );
        expect(controller.snapshot!.parameters.keys, contains('a'));
        await tester.tap(find.byType(BackButton));
        await _pumpWorkspace(tester);
        expect(find.text('Files'), findsOneWidget);
        expect(find.text('有未保存的更改'), findsNothing);
      },
    );

    testWidgets('clean and embedded workspaces preserve host navigation', (
      tester,
    ) async {
      await _pushWorkspace(
        tester,
        const MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
      );
      await tester.binding.handlePopRoute();
      await _pumpWorkspace(tester);
      expect(find.text('Files'), findsOneWidget);

      final navigator = await _pushWorkspace(
        tester,
        const MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          options: MathWorkspaceOptions(showScaffold: false),
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      expect(await navigator.maybePop(), isTrue);
      await _pumpWorkspace(tester);
      expect(find.text('Files'), findsOneWidget);
      expect(find.text('有未保存的更改'), findsNothing);
    });

    testWidgets(
      'system Back dismisses the keypad before guarding canvas edits',
      (tester) async {
        final controller = MathDrawingController();
        await _pushWorkspace(
          tester,
          MathDrawingPage(
            initialExpression: 'x^2',
            initialMathematicalMode: true,
            initialShowWebView: false,
            controller: controller,
          ),
        );
        controller.setViewport2D(
          const Viewport(xMin: -20, yMin: -20, xMax: 20, yMax: 20),
        );
        await tester.tap(find.byType(MathFormulaField).first);
        await _pumpWorkspace(tester);
        expect(find.byType(MathKeyboard), findsOneWidget);

        await tester.binding.handlePopRoute();
        await _pumpWorkspace(tester);
        expect(find.byType(MathKeyboard), findsNothing);
        expect(find.text('有未保存的更改'), findsNothing);

        await tester.binding.handlePopRoute();
        await _pumpWorkspace(tester);
        expect(find.text('有未保存的更改'), findsOneWidget);
        expect(controller.snapshot!.viewport2D.xMin, -20);
      },
    );

    testWidgets('Back waits for save and asks again about newer edits', (
      tester,
    ) async {
      final storage = _DelayedSaveStorage();
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);
      expect(find.byType(MathDrawingPage), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'x+20');
      storage.saveResult.complete();
      await _pumpWorkspace(tester);
      expect(
        storage.documents['Saved']!.drawing.formulas.single.rawExpression,
        'x+10',
      );
      expect(controller.formulas.single.rawExpression, 'x+20');
      expect(find.text('有未保存的更改'), findsOneWidget);

      storage.delaySaves = false;
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      expect(
        storage.documents['Saved']!.drawing.formulas.single.rawExpression,
        'x+20',
      );
      expect(find.text('Files'), findsOneWidget);
    });

    testWidgets('canceling or failing an exit save leaves the draft open', (
      tester,
    ) async {
      final storage = _MemoryDrawingStorage()
        ..saveFailure = StateError('write failed');
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);
      expect(controller.formulas.single.rawExpression, 'x+10');

      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(find.text('无法保存绘图。'), findsOneWidget);
      expect(controller.formulas.single.rawExpression, 'x+10');
      expect(storage.documents, isEmpty);

      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
    });

    testWidgets('Back keeps storage errors from an in-flight open save', (
      tester,
    ) async {
      final storage = _DelayedSaveAndLoadStorage();
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
        ),
      );
      final target = MathDrawingDocument(
        name: 'Target',
        drawing: controller.snapshot!,
      );
      storage.documents[target.name] = target;
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text(target.name));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);

      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      storage.saveResult.completeError(StateError('write failed'));
      await _pumpWorkspace(tester);
      expect(find.text('无法保存绘图。'), findsOneWidget);
      expect(controller.formulas.single.rawExpression, 'x+10');
      expect(storage.loadStarted.isCompleted, isFalse);
    });

    testWidgets(
      'a new drawing can save and leave while its old save finishes',
      (tester) async {
        final storage = _DelayedSaveStorage();
        final controller = MathDrawingController();
        await _pushWorkspace(
          tester,
          MathDrawingPage(
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
            controller: controller,
          ),
        );
        final target = MathDrawingDocument(
          name: 'Target',
          drawing: controller.snapshot!,
        );
        storage.documents[target.name] = target;
        await tester.enterText(find.byType(TextField).first, 'x+10');
        await tester.tap(find.byTooltip('保存绘图'));
        await _pumpWorkspace(tester);
        await tester.enterText(find.widgetWithText(TextField, '名称'), 'Older');
        await tester.tap(find.text('继续'));
        await _pumpWorkspace(tester);
        expect(storage.saveStarted.isCompleted, isTrue);

        await tester.tap(find.byTooltip('打开绘图'));
        await _pumpWorkspace(tester);
        await tester.tap(find.text(target.name));
        await _pumpWorkspace(tester);
        await tester.tap(find.text('放弃'));
        await _pumpWorkspace(tester);
        expect(controller.formulas.single.rawExpression, isEmpty);

        storage.delaySaves = false;
        await tester.enterText(find.byType(TextField).first, 'x+20');
        await tester.tap(find.byTooltip('另存为'));
        await _pumpWorkspace(tester);
        expect(find.widgetWithText(TextField, '名称'), findsOneWidget);
        await tester.enterText(find.widgetWithText(TextField, '名称'), 'Newer');
        await tester.tap(find.text('继续'));
        await _pumpWorkspace(tester);
        expect(
          storage.documents['Newer']!.drawing.formulas.single.rawExpression,
          'x+20',
        );
        await tester.tap(find.byType(BackButton));
        await _pumpWorkspace(tester);
        expect(find.text('Files'), findsOneWidget);
        storage.saveResult.complete();
        await _pumpWorkspace(tester);
        expect(storage.documents['Older'], isNotNull);
      },
    );

    testWidgets('a drawing list does not swallow an in-flight storage error', (
      tester,
    ) async {
      final storage = _DelayedSaveStorage();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      expect(find.byType(SimpleDialog), findsOneWidget);
      storage.saveResult.completeError(StateError('write failed'));
      await tester.pump(const Duration(seconds: 5));
      await tester.tapAt(const Offset(1, 1));
      await _pumpWorkspace(tester);

      expect(find.text('无法保存绘图。'), findsOneWidget);
      expect(find.byType(MathDrawingPage), findsOneWidget);
    });

    testWidgets('Back stays open if the keypad reopens during storage', (
      tester,
    ) async {
      final storage = _DelayedSaveStorage();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: true,
          initialShowWebView: false,
          documentStorage: storage,
        ),
      );
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);
      expect(
        tester
            .widget<IconButton>(
              find
                  .ancestor(
                    of: find.byTooltip('保存绘图'),
                    matching: find.byType(IconButton),
                  )
                  .first,
            )
            .onPressed,
        isNull,
      );

      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.byType(MathFormulaField).first);
      await _pumpWorkspace(tester);
      expect(find.byType(MathKeyboard), findsOneWidget);
      await tester.tap(find.byTooltip('收起数学键盘'));
      await _pumpWorkspace(tester);
      storage.saveResult.complete();
      await _pumpWorkspace(tester);
      expect(find.byType(MathDrawingPage), findsOneWidget);
      expect(find.byType(MathKeyboard), findsNothing);
    });

    testWidgets('a newer Open Save can retry after an invalidated save', (
      tester,
    ) async {
      final storage = _DelayedSaveStorage();
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
        ),
      );
      final snapshot = controller.snapshot!;
      storage.documents.addAll({
        for (final name in ['Older', 'Newer'])
          name: MathDrawingDocument(name: name, drawing: snapshot),
      });

      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Older'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Newer'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      storage.delaySaves = false;
      storage.saveResult.completeError(DuplicateDrawingException('Saved'));
      await _pumpWorkspace(tester);
      expect(find.widgetWithText(TextField, '名称'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Retry');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(
        storage.documents['Retry']!.drawing.formulas.single.rawExpression,
        'x+10',
      );
      expect(controller.formulas.single.rawExpression, isEmpty);
    });

    testWidgets('a pending drawing list survives a toolbar overwrite dialog', (
      tester,
    ) async {
      final storage = _DelayedListAndSaveStorage();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
        ),
      );
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      storage.saveResult.completeError(DuplicateDrawingException('Saved'));
      await _pumpWorkspace(tester);
      expect(find.text('同名绘图已存在'), findsOneWidget);
      storage.listResult.complete(['Target']);
      await _pumpWorkspace(tester);
      expect(find.text('Target'), findsNothing);

      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);
      expect(find.text('Target'), findsOneWidget);
    });

    testWidgets('an Open selection survives a pending toolbar overwrite', (
      tester,
    ) async {
      final storage = _DelayedSaveStorage();
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
        ),
      );
      storage.documents['Target'] = MathDrawingDocument(
        name: 'Target',
        drawing: MathDrawingSnapshot(
          formulas: const [FormulaEntry(rawExpression: 'x+100')],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      );
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);

      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      storage.saveResult.completeError(DuplicateDrawingException('Saved'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Target'));
      await _pumpWorkspace(tester);
      expect(find.text('同名绘图已存在'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);
      expect(controller.formulas.single.rawExpression, 'x+100');
    });

    testWidgets('a delayed Open resumes after a workspace dialog closes', (
      tester,
    ) async {
      final storage = _DelayedLoadStorage();
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialExpression: 'x^2',
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
        ),
      );
      final target = MathDrawingDocument(
        name: 'Target',
        drawing: MathDrawingSnapshot(
          formulas: const [FormulaEntry(rawExpression: 'x+100')],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      );
      storage.documents[target.name] = target;
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Target'));
      await _pumpWorkspace(tester);
      expect(storage.loadStarted, isTrue);

      final row = find
          .ancestor(
            of: find.byType(TextField).first,
            matching: find.byType(Row),
          )
          .first;
      await tester.tap(
        find.descendant(of: row, matching: find.byType(GestureDetector)).first,
      );
      await _pumpWorkspace(tester);
      expect(find.text('选择颜色'), findsOneWidget);
      storage.loadResult.complete(target);
      await _pumpWorkspace(tester);
      expect(controller.formulas.single.rawExpression, 'x^2');
      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);
      expect(controller.formulas.single.rawExpression, 'x+100');
    });

    testWidgets('Back supersedes a delayed open without overlapping dialogs', (
      tester,
    ) async {
      final storage = _DelayedLoadStorage();
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
          controller: controller,
        ),
      );
      final target = MathDrawingDocument(
        name: 'Target',
        drawing: controller.snapshot!,
      );
      storage.documents[target.name] = target;
      await tester.tap(find.byTooltip('打开绘图'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Target'));
      await _pumpWorkspace(tester);
      expect(storage.loadStarted, isTrue);

      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
      storage.loadResult.complete(target);
      await _pumpWorkspace(tester);
      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);

      expect(find.text('有未保存的更改'), findsNothing);
      expect(controller.formulas.single.rawExpression, 'x+10');
    });

    testWidgets('discard approval respects a host route veto', (tester) async {
      await _pushWorkspace(
        tester,
        const MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
        hostCanPop: false,
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('放弃'));
      await _pumpWorkspace(tester);
      expect(find.byType(MathDrawingPage), findsOneWidget);
      expect(find.text('有未保存的更改'), findsNothing);
    });

    testWidgets('discard rechecks a host legacy Back veto', (tester) async {
      var hostAllowsBack = true;
      await _pushWorkspace(
        tester,
        const MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
        hostWillPop: () async => hostAllowsBack,
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);

      hostAllowsBack = false;
      await tester.tap(find.text('放弃'));
      await _pumpWorkspace(tester);
      expect(find.byType(MathDrawingPage), findsOneWidget);
    });

    testWidgets(
      'Back waits for a clean workspace’s deferred viewport restore',
      (tester) async {
        final controller = MathDrawingController();
        final navigator = await _pushWorkspace(
          tester,
          MathDrawingPage(
            initialMathematicalMode: false,
            initialShowWebView: false,
            controller: controller,
          ),
        );
        final current = controller.snapshot!;
        controller.restore(
          MathDrawingSnapshot(
            formulas: current.formulas,
            parameters: current.parameters,
            activeView: current.activeView,
            activeTool: current.activeTool,
            viewport2D: const Viewport(
              xMin: -30,
              yMin: -10,
              xMax: 30,
              yMax: 10,
            ),
            camera3D: current.camera3D,
            projection3D: current.projection3D,
            scene3D: current.scene3D,
          ),
        );

        expect(await navigator.maybePop(), isTrue);
        await _pumpWorkspace(tester);
        expect(find.text('有未保存的更改'), findsOneWidget);
        expect(controller.snapshot!.viewport2D.xMin, -30);
      },
    );

    testWidgets('a deferred host viewport restore cancels discard approval', (
      tester,
    ) async {
      final controller = MathDrawingController();
      var hostCalls = 0;
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          controller: controller,
        ),
        hostWillPop: () async {
          if (++hostCalls == 2) {
            final current = controller.snapshot!;
            controller.restore(
              MathDrawingSnapshot(
                formulas: current.formulas,
                parameters: current.parameters,
                activeView: current.activeView,
                activeTool: current.activeTool,
                viewport2D: const Viewport(
                  xMin: -30,
                  yMin: -10,
                  xMax: 30,
                  yMax: 10,
                ),
                camera3D: current.camera3D,
                projection3D: current.projection3D,
                scene3D: current.scene3D,
              ),
            );
          }
          return true;
        },
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('放弃'));
      await _pumpWorkspace(tester);
      expect(hostCalls, 2);
      expect(find.byType(MathDrawingPage), findsOneWidget);
      expect(controller.snapshot!.viewport2D.xMin, -30);
    });

    testWidgets('new edits after invalid-draft discard keep the route open', (
      tester,
    ) async {
      final controller = MathDrawingController();
      final finalHostDecision = Completer<bool>();
      var hostCalls = 0;
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          controller: controller,
        ),
        hostWillPop: () async {
          return ++hostCalls == 1 ? true : finalHostDecision.future;
        },
      );
      controller.setScene3D([
        Object3D.point(const Point3D(1, 2, 3)).copyWith(opacity: double.nan),
      ]);
      await _pumpWorkspace(tester);
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('放弃'));
      await _pumpWorkspace(tester);
      expect(hostCalls, 2);
      await tester.enterText(find.byType(TextField).first, 'x+100');
      finalHostDecision.complete(true);
      await _pumpWorkspace(tester);

      expect(find.byType(MathDrawingPage), findsOneWidget);
      expect(controller.formulas.single.rawExpression, 'x+100');
    });

    testWidgets('a host-owned dialog cannot strand a nested save', (
      tester,
    ) async {
      final storage = _DelayedSaveStorage();
      final navigator = await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
        ),
        nested: true,
      );
      await tester.tap(find.byTooltip('保存绘图'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);

      unawaited(
        showDialog<void>(
          context: navigator.context,
          builder: (context) => AlertDialog(
            content: const Text('Host dialog'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close host dialog'),
              ),
            ],
          ),
        ),
      );
      await _pumpWorkspace(tester);
      storage.saveResult.completeError(DuplicateDrawingException('Saved'));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('Close host dialog'));
      await _pumpWorkspace(tester);
      expect(find.text('同名绘图已存在'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await _pumpWorkspace(tester);
    });

    testWidgets(
      'a same-navigator dialog closed before layout cannot strand Save',
      (tester) async {
        final storage = _DelayedSaveStorage();
        final navigator = await _pushWorkspace(
          tester,
          MathDrawingPage(
            initialMathematicalMode: false,
            initialShowWebView: false,
            documentStorage: storage,
          ),
        );
        await tester.tap(find.byTooltip('保存绘图'));
        await _pumpWorkspace(tester);
        await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
        await tester.tap(find.text('继续'));
        await _pumpWorkspace(tester);
        expect(storage.saveStarted.isCompleted, isTrue);

        unawaited(
          showDialog<void>(
            context: navigator.context,
            builder: (_) => const AlertDialog(content: Text('Host dialog')),
          ),
        );
        storage.saveResult.completeError(DuplicateDrawingException('Saved'));
        await tester.idle();
        navigator.pop();
        await _pumpWorkspace(tester);

        expect(find.text('同名绘图已存在'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await _pumpWorkspace(tester);
      },
    );

    testWidgets('replacing a nested workspace removes only its exit prompt', (
      tester,
    ) async {
      final navigator = await _pushWorkspace(
        tester,
        const MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
        nested: true,
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);

      unawaited(
        showDialog<void>(
          context: navigator.context,
          builder: (context) => AlertDialog(
            content: const Text('Host dialog'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close host dialog'),
              ),
            ],
          ),
        ),
      );
      unawaited(
        navigator.pushReplacement<void, void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Replacement')),
          ),
        ),
      );
      await _pumpWorkspace(tester);
      expect(find.text('Host dialog'), findsOneWidget);
      await tester.tap(find.text('Close host dialog'));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsNothing);
      expect(find.text('Replacement'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('system Back closes a nested workspace exit prompt', (
      tester,
    ) async {
      final navigator = await _pushWorkspace(
        tester,
        const MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
        nested: true,
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsNothing);
      expect(navigator.canPop(), isTrue);
      expect(find.byType(MathDrawingPage), findsOneWidget);
    });

    testWidgets('Back can discard an unsavable drawing snapshot', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          controller: controller,
        ),
      );
      controller.setScene3D([
        Object3D.point(const Point3D(1, 2, 3)).copyWith(opacity: double.nan),
      ]);
      await _pumpWorkspace(tester);
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('放弃'));
      await _pumpWorkspace(tester);
      expect(find.text('Files'), findsOneWidget);
    });

    for (final duplicate in [false, true]) {
      testWidgets(
        duplicate
            ? 'Back defers overwrite until after the nested workspace color picker'
            : 'Back waits safely beneath a nested workspace color picker',
        (tester) async {
          final storage = _DelayedSaveStorage();
          final navigator = await _pushWorkspace(
            tester,
            MathDrawingPage(
              initialMathematicalMode: false,
              initialShowWebView: false,
              documentStorage: storage,
            ),
            nested: true,
          );
          await tester.enterText(find.byType(TextField).first, 'x+10');
          await tester.tap(find.byType(BackButton));
          await _pumpWorkspace(tester);
          await tester.tap(find.text('保存'));
          await _pumpWorkspace(tester);
          await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
          await tester.tap(find.text('继续'));
          await _pumpWorkspace(tester);
          expect(storage.saveStarted.isCompleted, isTrue);

          final row = find
              .ancestor(
                of: find.byType(TextField).first,
                matching: find.byType(Row),
              )
              .first;
          await tester.tap(
            find
                .descendant(of: row, matching: find.byType(GestureDetector))
                .first,
          );
          await _pumpWorkspace(tester);
          expect(find.text('选择颜色'), findsOneWidget);

          if (duplicate) {
            storage.saveResult.completeError(
              DuplicateDrawingException('Saved'),
            );
          } else {
            storage.saveResult.complete();
          }
          await _pumpWorkspace(tester);
          expect(navigator.canPop(), isTrue);
          expect(find.byType(MathDrawingPage), findsOneWidget);
          expect(find.text('同名绘图已存在'), findsNothing);
          await tester.tap(find.bySemanticsLabel('公式颜色 2'));
          await _pumpWorkspace(tester);
          if (duplicate) {
            expect(find.text('同名绘图已存在'), findsOneWidget);
            await tester.tap(find.text('取消'));
            await _pumpWorkspace(tester);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('a late exit save cannot pop a replacement route', (
      tester,
    ) async {
      final storage = _DelayedSaveStorage();
      final navigator = await _pushWorkspace(
        tester,
        MathDrawingPage(
          initialMathematicalMode: false,
          initialShowWebView: false,
          documentStorage: storage,
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'x+10');
      await tester.tap(find.byType(BackButton));
      await _pumpWorkspace(tester);
      await tester.tap(find.text('保存'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.widgetWithText(TextField, '名称'), 'Saved');
      await tester.tap(find.text('继续'));
      await _pumpWorkspace(tester);
      expect(storage.saveStarted.isCompleted, isTrue);

      unawaited(
        navigator.pushReplacement<void, void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Replacement')),
          ),
        ),
      );
      await _pumpWorkspace(tester);
      storage.saveResult.complete();
      await _pumpWorkspace(tester);
      expect(find.text('Replacement'), findsOneWidget);
      expect(storage.documents['Saved'], isNotNull);
      expect(tester.takeException(), isNull);
    });
  });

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
    await tester.tap(find.byTooltip('另存为'));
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

    await tester.tap(find.byTooltip('另存为'));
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
    await tester.tap(find.byTooltip('另存为'));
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
      await _plotWithKeyboard(tester);
      await _pumpWorkspace(tester);
      final canvas3D = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      final construction = Object3D.point(const Point3D(1, 2, 3))
          .copyWith(documentId: 'construction-point');
      canvas3D.setObjects([...canvas3D.objects, construction]);

      Future<void> saveAs(String name) async {
        await tester.tap(find.byTooltip('另存为'));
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

      await _plotWithKeyboard(tester);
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
      await _plotWithKeyboard(tester);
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
      await tester.tap(find.byTooltip('添加公式'));
      await _pumpWorkspace(tester);
      await tester.enterText(find.byType(TextField).last, 'x+');
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      await _plotWithKeyboard(tester);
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
      await _plotWithKeyboard(tester);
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
      await tester.tap(find.byTooltip('另存为'));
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
      await tester.tap(find.byTooltip('另存为'));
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

  testWidgets('saving when reopening the same file supersedes a stale load', (
    tester,
  ) async {
    final storage = _QueuedLoadStorage();
    await startNamed(tester, storage);
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    await tester.tap(find.text('A'));
    await _pumpWorkspace(tester);
    expect(storage.loads, hasLength(1));
    await tester.enterText(find.byType(TextField).first, 'x+2');
    storage.loads.single.complete(storage.documents['A']);
    await _pumpWorkspace(tester);
    await tester.tap(find.text('保存'));
    await _pumpWorkspace(tester);
    storage.loads.last.complete(storage.documents['A']);
    await _pumpWorkspace(tester);
    storage.loads.last.complete(storage.documents['A']);
    await _pumpWorkspace(tester);
    expect(
      storage.documents['A']!.drawing.formulas.single.rawExpression,
      'x+2',
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'x+2',
    );
  });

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
    await tester.tap(find.byTooltip('另存为'));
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
      expect(storage.documents['Baseline']!.drawing.formulas, hasLength(2));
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
    await tester.tap(find.byTooltip('另存为'));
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
      await tester.tap(find.byTooltip('另存为'));
      await _pumpWorkspace(tester);
      final nameField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(nameField, 'Saved');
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
    final errors = <String>[];
    final controller = MathDrawingController()..onError = errors.add;
    final storage = _MemoryDrawingStorage()
      ..saveFailure = Exception('disk unavailable')
      ..listFailure = Exception('storage unavailable');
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
    await tester.enterText(find.byType(TextField), 'Unavailable');
    await tester.tap(find.text('继续'));
    await _pumpWorkspace(tester);
    expect(find.text('无法保存绘图。'), findsOneWidget);
    expect(find.textContaining('disk unavailable'), findsNothing);
    expect(errors.last, '无法保存绘图。');

    await tester.pump(const Duration(milliseconds: 2100));
    await tester.tap(find.byTooltip('打开绘图'));
    await _pumpWorkspace(tester);
    expect(find.text('无法读取绘图列表。'), findsOneWidget);
    expect(find.textContaining('storage unavailable'), findsNothing);
    expect(errors.last, '无法读取绘图列表。');
    expect(tester.takeException(), isNull);
  });
}
