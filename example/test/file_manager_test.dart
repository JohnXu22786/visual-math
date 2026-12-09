import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';

import 'startup_test_utils.dart';

class MemoryDrawings extends MathDrawingStorage
    implements MathDrawingFileManagement {
  final items = <String, MathDrawingDocument>{};
  bool failSaving = false;
  Object saveError = StateError('Storage unavailable');

  @override
  Future<List<String>> listNames() async => items.keys.toList();

  @override
  Future<MathDrawingDocument?> load(String name) async => items[name];

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    if (failSaving) throw saveError;
    if (!overwrite && items.containsKey(document.name)) {
      throw DuplicateDrawingException(document.name);
    }
    items[document.name] = document;
  }

  @override
  Future<void> delete(String name) async {
    items.remove(name);
  }

  @override
  Future<bool> copy(String name, String newName) async {
    final original = items[name];
    if (original == null) return false;
    if (items.containsKey(newName)) throw DuplicateDrawingException(newName);
    items[newName] = MathDrawingDocument(
      name: newName,
      drawing: original.drawing,
      extensions: original.extensions,
    );
    return true;
  }

  @override
  Future<bool> rename(String name, String newName) async {
    if (!await copy(name, newName)) return false;
    items.remove(name);
    return true;
  }
}

class PartiallyUnavailableDrawings extends MemoryDrawings {
  final deleteAttempts = <String>[];
  bool unavailable = true;

  @override
  Future<void> delete(String name) {
    deleteAttempts.add(name);
    if (unavailable && name == 'Beta') {
      throw StateError('Storage unavailable');
    }
    return super.delete(name);
  }
}

MathDrawingDocument document(String name) => MathDrawingDocument(
  name: name,
  extensions: const {'example': 42},
  drawing: MathDrawingSnapshot(
    formulas: const [FormulaEntry(rawExpression: 'x^2')],
    parameters: const {},
    activeView: ViewMode.mode2D,
    activeTool: ConstructionTool.move,
    viewport2D: Viewport.defaultViewport(),
    camera3D: const Camera3D(),
    projection3D: ProjectionType.parallel,
    scene3D: const [],
  ),
);

void setScreen(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

void main() {
  testWidgets('Files search and results scroll above a landscape keyboard', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storage = MemoryDrawings()..items['Alpha'] = document('Alpha');
    setScreen(tester, const Size(844, 390));
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('文件'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchBar), 'Alpha');
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final result = find.widgetWithText(ListTile, 'Alpha');
    final title = find.descendant(of: result, matching: find.text('Alpha'));
    final filesScroll = find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(title, 48, scrollable: filesScroll);
    await tester.pumpAndSettle();
    expect(title.hitTestable(), findsOneWidget);
    await tester.longPress(title);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final cancelSelection = find.byTooltip('取消选择');
    await tester.ensureVisible(cancelSelection);
    await tester.pumpAndSettle();
    await tester.tap(cancelSelection);
    await tester.pumpAndSettle();
    final action = find.descendant(
      of: result,
      matching: find.byTooltip('文件操作'),
    );
    await tester.scrollUntilVisible(action, 48, scrollable: filesScroll);
    await tester.pumpAndSettle();
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('重命名'),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final field = find.byType(TextFormField);
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Renamed');
    final confirmRename = find.widgetWithText(TextButton, '确定');
    await tester.ensureVisible(confirmRename);
    await tester.pumpAndSettle();
    await tester.tap(confirmRename);
    await tester.pumpAndSettle();
    expect(storage.items.keys, ['Renamed']);

    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();
    final newDrawing = find.byTooltip('新建绘图');
    await tester.ensureVisible(newDrawing);
    await tester.pumpAndSettle();
    await tester.tap(newDrawing);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('保存绘图'));
    await tester.pumpAndSettle();
    final saveName = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(saveName, 'Landscape');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Landscape'), findsOneWidget);
    final confirmSave = find.widgetWithText(TextButton, '继续');
    await tester.ensureVisible(confirmSave);
    await tester.pumpAndSettle();
    await tester.tap(confirmSave);
    await tester.pumpAndSettle();
    expect(storage.items.keys, unorderedEquals(['Renamed', 'Landscape']));
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('grid drawing titles fit at double text scale', (tester) async {
    final name = List.filled(8, 'Long drawing name').join(' ');
    final storage = MemoryDrawings()..items[name] = document(name);
    setScreen(tester, const Size(390, 844));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(home: FilesPage(documentStorage: storage)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('网格视图'));
    await tester.pumpAndSettle();
    expect(find.text(name).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('文件操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(390, 310);
    await tester.pumpAndSettle();
    final confirmation = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.textContaining(name),
    );
    expect(
      find.ancestor(of: confirmation, matching: find.byType(Scrollable)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final labels in [
    (
      language: 'en',
      files: 'Files',
      settings: 'Settings',
      examples: 'Developer examples',
      search: 'Search drawings',
      create: 'New drawing',
      save: 'Save drawing',
      exitTitle: 'Unsaved changes',
      discard: 'Discard',
    ),
    (
      language: 'zh',
      files: '文件',
      settings: '设置',
      examples: '开发者示例',
      search: '搜索绘图',
      create: '新建绘图',
      save: '保存绘图',
      exitTitle: '有未保存的更改',
      discard: '放弃',
    ),
  ]) {
    testWidgets('Developer Files honors ${labels.language} display language', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': labels.language,
        'math_drawing_mathematical_input': false,
      });
      setScreen(tester, const Size(390, 844));
      final storage = MemoryDrawings()
        ..items['Existing'] = document('Existing');
      await tester.pumpWidget(buildTestExampleApp(storage));
      await pumpStartupToWorkspace(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(labels.settings),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(labels.examples));
      await tester.tap(find.text(labels.examples));
      await tester.pumpAndSettle();
      await tester.tap(find.text(labels.files));
      await tester.pumpAndSettle();

      expect(
        tester.widget<SearchBar>(find.byType(SearchBar)).hintText,
        labels.search,
      );
      await tester.tap(find.byTooltip(labels.create));
      await tester.pumpAndSettle();
      expect(find.byTooltip(labels.save), findsOneWidget);

      final drawing = tester.widget<MathDrawingPage>(
        find.byType(MathDrawingPage),
      );
      drawing.controller!.setFormulas(const [
        FormulaEntry(rawExpression: 'x+1'),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text(labels.exitTitle), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, labels.discard));
      await tester.pumpAndSettle();
      expect(find.byType(SearchBar), findsOneWidget);
    }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  }

  testWidgets('production Files shares saved documents and guards dirty Back', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'math_drawing_mathematical_input': false,
      'visual_math_app_language': 'en',
    });
    setScreen(tester, const Size(390, 844));
    final storage = MemoryDrawings();
    await tester.pumpWidget(buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Files'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New drawing'));
    await tester.pumpAndSettle();

    MathDrawingController controller() => tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    final errors = <String>[];
    controller().onError = errors.add;
    controller().setFormulas(const [FormulaEntry(rawExpression: 'x^2')]);
    await tester.pumpAndSettle();
    Future<void> save() async {
      await tester.tap(find.byTooltip('Save drawing'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'New graph',
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    storage.failSaving = true;
    storage.saveError = StateError('存储不可用');
    await save();
    expect(find.text('Could not save the drawing.'), findsOneWidget);
    expect(find.textContaining('存储不可用'), findsNothing);
    expect(errors.last, 'Could not save the drawing.');
    storage.failSaving = false;
    await save();
    expect(
      storage.items['New graph']?.drawing.formulas.single.rawExpression,
      'x^2',
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New graph'));
    await tester.pumpAndSettle();
    expect(controller().snapshot!.formulas.single.rawExpression, 'x^2');

    controller().setFormulas(const [FormulaEntry(rawExpression: 'x+10')]);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 180);
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final discard = find.widgetWithText(TextButton, 'Discard');
    await tester.ensureVisible(discard);
    await tester.pumpAndSettle();
    await tester.tap(discard);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('New graph'), findsOneWidget);
    expect(
      storage.items['New graph']?.drawing.formulas.single.rawExpression,
      'x^2',
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('batch delete processes every confirmed file and allows retry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'visual_math_app_language': 'en'});
    setScreen(tester, const Size(390, 844));
    final storage = PartiallyUnavailableDrawings()
      ..items.addAll({
        for (final name in ['Alpha', 'Beta', 'Gamma']) name: document(name),
      });
    await tester.pumpWidget(buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Files'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchBar), 'Beta');
    await tester.pumpAndSettle();
    expect(find.text('Gamma'), findsNothing);

    final deleteSelected = find.text('Delete selected');
    final confirmDelete = find.widgetWithText(TextButton, 'Delete');
    final dialog = find.byType(AlertDialog);
    await tester.tap(deleteSelected);
    await tester.pumpAndSettle();
    expect(find.text('Delete 3 drawings?'), findsOneWidget);
    for (final name in ['Alpha', 'Beta', 'Gamma']) {
      expect(
        find.descendant(of: dialog, matching: find.text(name)),
        findsOneWidget,
      );
    }
    await tester.tap(confirmDelete);
    await tester.pumpAndSettle();
    expect(storage.deleteAttempts, ['Alpha', 'Beta', 'Gamma']);
    expect(storage.items.keys, ['Beta']);
    expect(find.text('1 selected'), findsOneWidget);
    expect(
      find.text('Some drawings may not have been deleted.'),
      findsOneWidget,
    );

    storage.unavailable = false;
    await tester.tap(deleteSelected);
    await tester.pumpAndSettle();
    expect(find.text('Delete 1 drawing?'), findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('Beta')),
      findsOneWidget,
    );
    await tester.tap(confirmDelete);
    await tester.pumpAndSettle();
    expect(storage.deleteAttempts, ['Alpha', 'Beta', 'Gamma', 'Beta']);
    expect(storage.items, isEmpty);
    expect(find.byTooltip('Cancel selection'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('wide production Files sorts, copies, renames and deletes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'visual_math_app_language': 'en'});
    setScreen(tester, const Size(1100, 780));
    final storage = MemoryDrawings()
      ..items.addAll({'Beta': document('Beta'), 'Alpha': document('Alpha')});
    await tester.pumpWidget(buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Files'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('Alpha')).dy,
      lessThan(tester.getCenter(find.text('Beta')).dy),
    );
    await tester.tap(find.byTooltip('Sort by name'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<bool>, 'Name descending'),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('Beta')).dy,
      lessThan(tester.getCenter(find.text('Alpha')).dy),
    );

    await tester.enterText(find.byType(SearchBar), 'beTA');
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);
    await tester.enterText(find.byType(SearchBar), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(find.byType(SliverGrid), findsOneWidget);

    Future<void> action(String name, String action) async {
      final card = find.ancestor(
        of: find.text(name),
        matching: find.byType(Card),
      );
      await tester.tap(
        find.descendant(of: card, matching: find.byTooltip('File actions')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await action('Alpha', 'Copy');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(storage.items['Alpha copy']?.extensions, {'example': 42});
    expect(
      storage.items['Alpha copy']?.drawing.formulas.single.rawExpression,
      'x^2',
    );

    await action('Alpha copy', 'Rename');
    final name = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(name, '   ');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a drawing name.'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(name, 'Beta');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      find.text('A drawing with that name already exists.'),
      findsOneWidget,
    );
    expect(
      storage.items.keys,
      unorderedEquals(['Alpha', 'Alpha copy', 'Beta']),
    );

    await action('Alpha copy', 'Rename');
    await tester.enterText(name, 'Gamma');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(storage.items.containsKey('Alpha copy'), isFalse);
    expect(storage.items['Gamma']?.extensions, {'example': 42});

    await action('Gamma', 'Delete');
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(storage.items.containsKey('Gamma'), isFalse);
    await tester.longPress(find.text('Beta'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchBar), 'Beta');
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsNothing);
    await tester.tap(find.text('Delete selected'));
    await tester.pumpAndSettle();
    final confirmation = find.byType(AlertDialog);
    expect(
      find.descendant(of: confirmation, matching: find.text('Alpha')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: confirmation, matching: find.text('Beta')),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(storage.items, isEmpty);
    await tester.enterText(find.byType(SearchBar), '');
    await tester.pumpAndSettle();
    expect(find.text('No saved drawings yet'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
}
