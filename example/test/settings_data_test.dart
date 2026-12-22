import 'dart:async';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';

import '../lib/settings_backup.dart';

class _MemoryDrawingStorage extends MathDrawingStorage {
  final allowDelete = Completer<void>();
  final drawings = <String, MathDrawingDocument>{};

  @override
  Future<List<String>> listNames() async => drawings.keys.toList();

  @override
  Future<MathDrawingDocument?> load(String name) async => drawings[name];

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    if (!overwrite && drawings.containsKey(document.name)) {
      throw DuplicateDrawingException(document.name);
    }
    drawings[document.name] = document;
  }

  @override
  Future<void> delete(String name) async {
    await allowDelete.future;
    drawings.remove(name);
  }
}

MathDrawingDocument _document() => MathDrawingDocument(
  name: 'Saved',
  drawing: MathDrawingSnapshot(
    formulas: [FormulaEntry(rawExpression: 'x^2')],
    parameters: const {},
    activeView: ViewMode.mode2D,
    activeTool: ConstructionTool.move,
    viewport2D: Viewport.defaultViewport(),
    camera3D: const Camera3D(),
    projection3D: ProjectionType.parallel,
    scene3D: const [],
  ),
);

void main() {
  final previousWebViewPlatform = InAppWebViewPlatform.instance;
  InAppWebViewPlatform.instance = _NoopWebViewPlatform();
  tearDown(() {
    InAppWebViewPlatform.instance =
        previousWebViewPlatform ?? _NoopWebViewPlatform();
  });

  _diskOperationCases();

  testWidgets('clearing data requires both confirmations', (tester) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'visual_math_app_theme': 'dark',
      'math_drawing_mathematical_input': false,
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final storage = _MemoryDrawingStorage()..drawings['Saved'] = _document();
    await tester.pumpWidget(
      VisualMathExampleApp(
        documentStorage: storage,
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final clearButton = find.byKey(const ValueKey('settings-clear-data'));
    final settingsScroll = find.ancestor(
      of: clearButton,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      clearButton,
      450,
      scrollable: settingsScroll,
    );
    await tester.tap(clearButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm deletion'), findsOneWidget);
    expect(storage.drawings, contains('Saved'));

    await tester.tap(find.text('Keep data'));
    await tester.pumpAndSettle();
    expect(storage.drawings, contains('Saved'));

    await tester.scrollUntilVisible(
      clearButton,
      450,
      scrollable: settingsScroll,
    );
    await tester.tap(clearButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete everything'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    final files = find.byIcon(Icons.folder_outlined);
    await tester.tapAt(tester.getCenter(files));
    await tester.pump();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('正在清除应用数据…'), findsOneWidget);

    storage.allowDelete.complete();
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    expect(storage.drawings, isEmpty);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('visual_math_app_language'), 'zh');
    expect(preferences.getString('visual_math_app_theme'), 'system');
    expect(preferences.getBool('math_drawing_mathematical_input'), isTrue);
  });
}

class _NoopWebViewPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _NoopWebView(params);
}

class _NoopWebView extends PlatformInAppWebViewWidget {
  _NoopWebView(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;

  @override
  void dispose() {}
}

class _GatedDrawingStorage extends MathDrawingStorage {
  late Directory directory;

  Map<String, MathDrawingDocument> readDisk() {
    final documents = <String, MathDrawingDocument>{};
    for (final file in directory.listSync().whereType<File>()) {
      if (!file.path.endsWith('.vm')) continue;
      final document = MathDrawingDocument.decode(file.readAsStringSync());
      documents[document.name] = document;
    }
    return documents;
  }

  Completer<void>? saveGate;
  Completer<void>? deleteGate;
  String? failedDelete;
  int saveStarts = 0;
  int deleteStarts = 0;

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    saveStarts++;
    await saveGate?.future;
    await super.save(document, overwrite: overwrite);
  }

  @override
  Future<void> delete(String name) async {
    deleteStarts++;
    await deleteGate?.future;
    if (name == failedDelete) {
      throw StateError('delete blocked by the test fixture');
    }
    await super.delete(name);
  }
}

class _BackupPicker extends FileSelectorPlatform {
  Completer<XFile?> selection = Completer<XFile?>();

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) => selection.future;
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 250 && !ready(); attempt++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
  }
  expect(ready(), isTrue, reason: 'operation must reach its expected state');
}

Future<void> _mountWithDisk(
  WidgetTester tester,
  _GatedDrawingStorage storage,
) async {
  SharedPreferences.setMockInitialValues({
    'visual_math_app_language': 'en',
    'visual_math_app_theme': 'dark',
    'math_drawing_mathematical_input': false,
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 2000);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final directory = Directory.systemTemp.createTempSync('vm-settings-guard-');
  final storageDirectory = Directory('${directory.path}/visual_math')
    ..createSync();
  storage.directory = storageDirectory;
  File('${storageDirectory.path}/.legacy-documents-migrated-v1')
      .writeAsStringSync('');
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });
  await tester.runAsync(() async {
    await storage.save(_document());
    await storage.save(
      MathDrawingDocument(name: 'Control', drawing: _document().drawing),
    );
  });
  await tester.pumpWidget(
    VisualMathExampleApp(
      documentStorage: storage,
      startupAudit: (_) async =>
          const MathDrawingStoreAudit(documents: [], findings: []),
    ),
  );
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Files'));
  await _until(tester, () => find.text('Saved').evaluate().isNotEmpty);
  await tester.tap(find.text('Saved'));
  await tester.pump();
  final editor = tester.state<MathDrawingPageState>(
    find.byType(MathDrawingPage),
  );
  await _until(tester, () => editor.documentName == 'Saved');
  final renameGate = Completer<void>();
  var renamingName = '';
  final rename = editor.renameDrawing((name) {
    renamingName = name;
    return renameGate.future;
  });
  expect(renamingName, 'Saved');
  expect(editor.renaming, isTrue);
  await tester.tap(find.text('Settings'));
  await tester.pump();
  expect(
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
    0,
  );
  renameGate.complete();
  await rename;
  await tester.pumpAndSettle();
  editor.widget.controller!.setFormulas([FormulaEntry(rawExpression: 'x+7')]);
  await tester.pumpAndSettle();
  expect(editor.hasChanges, isTrue);
  await tester.tap(find.text('Settings'));
  await tester.pumpAndSettle();
}

Future<void> _tapSetting(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(
    target,
    450,
    scrollable: find.ancestor(of: target, matching: find.byType(Scrollable)),
  );
  await tester.tap(target);
}

Finder _operationBarrier() => find.byWidgetPredicate(
  (widget) => widget is ModalBarrier && widget.color == Colors.black54,
);

Future<void> _tryLeaveWhileBusy(WidgetTester tester) async {
  expect(_operationBarrier(), findsOneWidget);
  final nav = find.byType(NavigationBar);
  expect(tester.widget<NavigationBar>(nav).selectedIndex, 2);
  expect(
    find.ancestor(
      of: nav,
      matching: find.byWidgetPredicate(
        (widget) => widget is ExcludeFocus && widget.excluding,
      ),
    ),
    findsOneWidget,
  );
  for (final icon in [Icons.folder_outlined, Icons.draw_outlined]) {
    final target = find.descendant(of: nav, matching: find.byIcon(icon));
    if (target.evaluate().isNotEmpty) {
      await tester.tapAt(tester.getCenter(target.first));
    }
  }
  tester.widget<NavigationBar>(nav).onDestinationSelected!(0);
  tester.widget<NavigationBar>(nav).onDestinationSelected!(1);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  try {
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
  } finally {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var exited = false;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemNavigator.pop') exited = true;
    return null;
  });
  try {
    await tester.binding.handlePopRoute();
  } finally {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  }
  expect(exited, isFalse);
  await tester.pump();
  expect(tester.widget<NavigationBar>(nav).selectedIndex, 2);
  expect(_operationBarrier(), findsOneWidget);
}

void _diskOperationCases() {
  testWidgets(
    'disk-backed Settings guards restore, clear and rollback across the shell',
    (tester) async {
      final storage = _GatedDrawingStorage();
      final originalPicker = FileSelectorPlatform.instance;
      final picker = _BackupPicker();
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = originalPicker);
      await _mountWithDisk(tester, storage);
      final editor = tester.state<MathDrawingPageState>(
        find.byType(MathDrawingPage, skipOffstage: false),
      );
      final controller = editor.widget.controller!;
      void expectOriginalDraft() {
        expect(editor.documentName, 'Saved');
        expect(editor.hasChanges, isTrue);
        expect(controller.formulas.single.rawExpression, 'x+7');
      }

      Future<void> confirmClear() async {
        await _tapSetting(tester, 'settings-clear-data');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.text('Confirm deletion'), findsOneWidget);
      }

      await _tapSetting(tester, 'settings-restore-backup');
      await tester.pump();
      await _tryLeaveWhileBusy(tester);
      picker.selection.complete(null);
      await _until(tester, () => _operationBarrier().evaluate().isEmpty);
      expect(storage.readDisk().keys, unorderedEquals(['Saved', 'Control']));

      picker.selection = Completer<XFile?>();
      final imported = MathDrawingDocument(
        name: 'Saved',
        drawing: MathDrawingSnapshot(
          formulas: [FormulaEntry(rawExpression: 'x+1')],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      );
      await _tapSetting(tester, 'settings-restore-backup');
      picker.selection.complete(
        XFile.fromData(
          Uint8List.fromList(
            VisualMathSettingsBackup.encode(
              settings: const VisualMathAppSettings(
                language: 'en',
                theme: 'dark',
                mathematicalInput: false,
              ),
              drawings: [imported],
            ),
          ),
        ),
      );
      await _until(
        tester,
        () => find.text('Restore backup?').evaluate().isNotEmpty,
      );
      storage.saveGate = Completer<void>();
      await tester.tap(find.text('Restore'));
      await _until(tester, () => storage.saveStarts == 3);
      await tester.pump(const Duration(milliseconds: 350));
      await _tryLeaveWhileBusy(tester);
      expect(storage.saveStarts, 3);
      storage.saveGate!.complete();
      await _until(tester, () => _operationBarrier().evaluate().isEmpty);
      final documents = storage.readDisk();
      expect(documents['Saved']?.encode(), _document().encode());
      expect(
        documents['Saved (restored 1)']?.drawing.formulas.single.rawExpression,
        'x+1',
      );
      expect(
        documents['Control']?.drawing.formulas.single.rawExpression,
        'x^2',
      );
      await tester.tap(find.text('Files'));
      await _until(
        tester,
        () => find.text('Saved (restored 1)').evaluate().isNotEmpty,
      );
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await confirmClear();
      await tester.tap(find.text('Keep data'));
      await tester.pumpAndSettle();
      expectOriginalDraft();
      expect(storage.deleteStarts, 0);
      expect(
        storage.readDisk().map((name, value) => MapEntry(name, value.encode())),
        documents.map((name, value) => MapEntry(name, value.encode())),
      );

      storage.deleteGate = Completer<void>();
      // Control and the active Saved are deleted before this one fails.
      storage.failedDelete = 'Saved (restored 1)';
      await confirmClear();
      await tester.tap(find.text('Delete everything'));
      await _until(tester, () => storage.deleteStarts == 1);
      await tester.pump(const Duration(milliseconds: 350));
      await _tryLeaveWhileBusy(tester);
      storage.deleteGate!.complete();
      await _until(tester, () => _operationBarrier().evaluate().isEmpty);
      expect(find.textContaining('Could not clear app data'), findsOneWidget);
      expect(find.text('App data cleared.'), findsNothing);
      expect(storage.deleteStarts, 3);
      expectOriginalDraft();
      expect(
        storage.readDisk().map((name, value) => MapEntry(name, value.encode())),
        documents.map((name, value) => MapEntry(name, value.encode())),
      );
      await tester.tap(find.text('Files'));
      await _until(tester, () => find.text('Saved').evaluate().isNotEmpty);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      storage.failedDelete = null;
      await confirmClear();
      await tester.tap(find.text('Delete everything'));
      await _until(
        tester,
        () =>
            _operationBarrier().evaluate().isEmpty &&
            find.text('应用数据已清除。').evaluate().isNotEmpty,
      );
      expect(storage.readDisk(), isEmpty);
      expect(editor.documentName, isNull);
      expect(editor.hasChanges, isTrue);
      expect(controller.formulas.single.rawExpression, 'x+7');

      // Restore a document with the deleted file's exact original name.
      final replacement = MathDrawingDocument(
        name: 'Saved',
        drawing: MathDrawingSnapshot(
          formulas: [FormulaEntry(rawExpression: 'x+99')],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
        ),
      );
      final control = documents['Control']!;
      picker.selection = Completer<XFile?>();
      await _tapSetting(tester, 'settings-restore-backup');
      picker.selection.complete(
        XFile.fromData(
          Uint8List.fromList(
            VisualMathSettingsBackup.encode(
              settings: const VisualMathAppSettings(
                language: 'en',
                theme: 'dark',
                mathematicalInput: false,
              ),
              drawings: [replacement, control],
            ),
          ),
        ),
      );
      await _until(tester, () => find.text('恢复备份？').evaluate().isNotEmpty);
      await tester.tap(find.widgetWithText(FilledButton, '恢复'));
      await _until(
        tester,
        () =>
            _operationBarrier().evaluate().isEmpty &&
            find.text('Files').evaluate().isNotEmpty &&
            (find.text('Backup restored.').evaluate().isNotEmpty ||
                find.text('备份已恢复。').evaluate().isNotEmpty),
      );
      final restored = storage.readDisk();
      expect(restored.keys, unorderedEquals(['Saved', 'Control']));
      expect(restored['Saved']?.encode(), replacement.encode());
      expect(restored['Control']?.encode(), control.encode());

      Future<void> openSaved() async {
        await tester.tap(find.text('Files'));
        await _until(tester, () => find.text('Saved').evaluate().isNotEmpty);
        await tester.tap(find.text('Saved'));
        await _until(tester, () => find.text('Discard').evaluate().isNotEmpty);
      }

      await openSaved();
      await tester.tap(find.text('Cancel'));
      await _until(tester, () => find.text('Discard').evaluate().isEmpty);
      expect(editor.documentName, isNull);
      expect(editor.hasChanges, isTrue);
      expect(controller.formulas.single.rawExpression, 'x+7');

      await openSaved();
      await tester.tap(find.text('Discard'));
      await _until(
        tester,
        () =>
            editor.documentName == 'Saved' &&
            controller.formulas.singleOrNull?.rawExpression == 'x+99',
      );
      expect(editor.hasChanges, isFalse);
      expect(storage.readDisk()['Control']?.encode(), control.encode());
    },
  );
}
