import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';

import 'startup_test_utils.dart';

class MemoryDrawings extends MathDrawingStorage
    implements MathDrawingFileManagement {
  final items = <String, MathDrawingDocument>{};
  bool failSaving = false;
  Completer<void>? renameGate;
  Completer<void>? loadGate;
  Completer<void>? deleteGate;
  Object saveError = StateError('Storage unavailable');

  @override
  Future<List<String>> listNames() async => items.keys.toList();

  @override
  Future<MathDrawingDocument?> load(String name) async {
    await loadGate?.future;
    return items[name];
  }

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
    await deleteGate?.future;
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
    await renameGate?.future;
    if (!await copy(name, newName)) return false;
    items.remove(name);
    return true;
  }
}

class _GatedDiskFiles extends MathDrawingStorage
    implements MathDrawingFileManagement {
  final gates = <String, Completer<void>>{};
  final started = <String>[];
  final _platform = const MathDrawingStorage();

  Future<void> _wait(String operation) async {
    started.add(operation);
    await gates[operation]?.future;
  }

  @override
  Future<void> delete(String name) async {
    await _wait('delete');
    await super.delete(name);
  }

  @override
  Future<bool> copy(String name, String newName) async {
    await _wait('copy');
    return _platform.fileManagement!.copy(name, newName);
  }

  @override
  Future<bool> rename(String name, String newName) async {
    await _wait('rename');
    return _platform.fileManagement!.rename(name, newName);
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
  testWidgets('Selection actions stay reachable deep in Files', (tester) async {
    setScreen(tester, const Size(390, 640));
    final storage = MemoryDrawings();
    for (var i = 0; i < 40; i++) {
      final name = 'Drawing ${i + 10}';
      storage.items[name] = document(name);
    }
    await tester.pumpWidget(
      MaterialApp(home: FilesPage(documentStorage: storage, isEnglish: true)),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.text('Drawing 12'), const Offset(0, -1200));
    await tester.pumpAndSettle();
    final drawings = find
        .textContaining(RegExp(r'^Drawing [0-9]+$'))
        .hitTestable();
    await tester.longPress(drawings.at(2));
    await tester.pumpAndSettle();
    expect(find.text('1 selected').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    await tester.drag(drawings.last, const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(find.text('40 selected').hitTestable(), findsOneWidget);
    expect(find.text('Delete selected').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel selection'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('File actions').hitTestable(), findsWidgets);
    expect(find.text('Drawing 10').hitTestable(), findsNothing);
  });

  testWidgets(
    'Files restores creation after the last selected drawing disappears',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': 'en',
      });
      setScreen(tester, const Size(390, 844));
      final storage = MemoryDrawings()..items['Alpha'] = document('Alpha');
      await tester.pumpWidget(await buildTestExampleApp(storage));
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('Files'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Alpha'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.text('Draw'));
      await tester.pumpAndSettle();
      storage.items.clear();
      await tester.tap(find.text('Files'));
      await tester.pumpAndSettle();
      expect(find.text('No saved drawings yet'), findsOneWidget);
      expect(find.byTooltip('New drawing').hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  for (final en in [false, true]) {
    testWidgets('compact Files clears a failed search en=$en', (tester) async {
      setScreen(tester, const Size(240, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final storage = MemoryDrawings()..items['Alpha'] = document('Alpha');
      await tester.pumpWidget(
        MaterialApp(
          home: FilesPage(documentStorage: storage, isEnglish: en),
        ),
      );
      await tester.pumpAndSettle();
      final create = find.byTooltip(en ? 'New drawing' : '新建绘图');
      expect(tester.getSize(create), const Size.square(48));
      await tester.tap(find.byTooltip(en ? 'More' : '更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en ? 'Grid view' : '网格视图'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsOneWidget);
      await tester.enterText(find.byType(SearchBar), 'missing');
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      await tester.tap(find.byTooltip(en ? 'Clear search' : '清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha').hitTestable(), findsOneWidget);
      expect(
        tester.widget<SearchBar>(find.byType(SearchBar)).controller!.text,
        isEmpty,
      );
    });
  }

  testWidgets(
    'startup warning leaves room for view switching and source focus',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': 'en',
        'math_drawing_mathematical_input': false,
      });
      setScreen(tester, const Size(240, 360));
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        VisualMathExampleApp(
          documentStorage: MemoryDrawings(),
          startupAudit: (_) async => const MathDrawingStoreAudit(
            documents: [DrawingDocumentAudit(name: 'Broken', isValid: false)],
            findings: [],
          ),
        ),
      );
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      expect(find.byType(MathCanvas3D).hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_outlined), findsOneWidget);
      tester.view.physicalSize = const Size(844, 390);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add formula'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 262);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText).last.hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );
  for (final bottom in [0.0, 16.0]) {
    testWidgets('short narrow 3D canvas with bottom inset $bottom', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'math_drawing_mathematical_input': false,
      });
      setScreen(tester, const Size(240, 240));
      tester.view.padding = FakeViewPadding(top: 24, bottom: bottom);
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(await buildTestExampleApp(MemoryDrawings()));
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      final canvas = find.byType(MathCanvas3D);
      expect(tester.getSize(canvas).height, greaterThan(40));
      expect(canvas.hitTestable(), findsOneWidget);
    }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  }
  testWidgets(
    'landscape source input remains visible with a tall system keyboard',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'math_drawing_mathematical_input': false,
      });
      setScreen(tester, const Size(844, 390));
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(await buildTestExampleApp(MemoryDrawings()));
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.byTooltip('添加公式'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 262);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final field = find.byType(EditableText).last;
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(390 - 262));
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );
  testWidgets('narrow landscape polygon controls stay beside the canvas', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(320, 240));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      await buildTestExampleApp(
        MemoryDrawings(),
        runtimeAvailable: false,
        runtimePreference: LinuxWebKitPreference.automatic,
      ),
    );
    await pumpStartupToWorkspace(tester);
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    controller.setActiveTool(ConstructionTool.regularPolygon);
    await tester.pumpAndSettle();
    final selector = find.byType(DropdownButton<int>);
    await tester.ensureVisible(selector);
    await tester.pumpAndSettle();
    expect(tester.getTopRight(selector).dx, lessThanOrEqualTo(320));
    expect(
      tester.getBottomLeft(selector).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(MathCanvas3D)).dy),
    );
    expect(selector.hitTestable(), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets('short 3D canvas supports a drag after keyboard dismissal', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'math_drawing_mathematical_input': true,
    });
    setScreen(tester, const Size(480, 240));
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(await buildTestExampleApp(MemoryDrawings()));
    await pumpStartupToWorkspace(tester);
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加公式'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MathFormulaField).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'WebKitGTK 4.1 is missing. Source editing and preview remain available.',
      ),
      findsNothing,
    );
    final canvas = find.byType(MathCanvas3D);
    expect(tester.getSize(canvas).height, greaterThanOrEqualTo(48));
    final controller = tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    final before = controller.snapshot!.camera3D.theta;
    await tester.drag(canvas, const Offset(64, 0));
    await tester.pumpAndSettle();
    expect(controller.snapshot!.camera3D.theta, isNot(before));
    final distance = controller.snapshot!.camera3D.distance;
    await tester.tap(find.byTooltip('3D 绘图工具'));
    await tester.pumpAndSettle();
    expect(find.text('缩放至适合'), findsOneWidget);
    expect(find.text('缩小'), findsOneWidget);
    await tester.tap(find.text('放大'));
    await tester.pumpAndSettle();
    expect(controller.snapshot!.camera3D.distance, lessThan(distance));
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets('pending open blocks file commands on the previous drawing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(390, 844));
    final storage = MemoryDrawings()
      ..items['A'] = document('A')
      ..loadGate = Completer<void>();
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Files'));
    await tap(find.text('A'));
    await tap(find.byTooltip('More'));
    expect(find.text('Save as'), findsNothing);
    await tap(find.byTooltip('Save drawing'));
    expect(find.byType(AlertDialog), findsNothing);
    storage.loadGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
    await tap(find.byTooltip('More'));
    expect(find.text('Save as'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets('Back cancels Files selection before exiting the app', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(390, 844));
    final storage = MemoryDrawings()..items['Alpha'] = document('Alpha');
    var exits = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Alpha'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(exits, 0);
    expect(find.byTooltip('New drawing').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Cancel selection'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(exits, 1);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('Back waits for current drawing deletion before allowing exit', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(390, 844));
    final storage = MemoryDrawings()
      ..items['A'] = document('A')
      ..deleteGate = Completer<void>();
    var exits = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Files'));
    await tap(find.text('A'));
    await tap(find.text('Files'));
    await tap(find.byTooltip('File actions'));
    await tap(find.text('Delete'));
    await tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(exits, 0);
    storage.deleteGate!.complete();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets('dirty marker follows viewport edits and reversals', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(390, 844));
    await tester.pumpWidget(await buildTestExampleApp(MemoryDrawings()));
    await pumpStartupToWorkspace(tester);
    final controller = tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    final original = controller.snapshot!.viewport2D;
    final marker = find.bySemanticsLabel('有未保存的更改');
    expect(marker, findsNothing);
    controller.setViewport2D(
      const Viewport(xMin: -2, yMin: -2, xMax: 2, yMax: 2),
    );
    await tester.pump();
    await tester.pump();
    expect(marker, findsOneWidget);
    controller.setViewport2D(original);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(marker, findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets('compact landscape bounds the math keyboard', (tester) async {
    SharedPreferences.setMockInitialValues({
      'math_drawing_mathematical_input': true,
    });
    setScreen(tester, const Size(390, 844));
    await tester.pumpWidget(
      await buildTestExampleApp(
        MemoryDrawings(),
        runtimeAvailable: false,
        runtimePreference: LinuxWebKitPreference.automatic,
      ),
    );
    await pumpStartupToWorkspace(tester);
    await tester.tap(find.byTooltip('添加公式'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(480, 240);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(
      tester.getBottomLeft(find.byType(MathKeyboard)).dy,
      lessThanOrEqualTo(240),
    );
    void expectActiveRowVisible() {
      final field = find.byType(MathFormulaField).last;
      final list = find.ancestor(of: field, matching: find.byType(ListView));
      expect(
        tester.getTopLeft(field).dy,
        greaterThanOrEqualTo(tester.getTopLeft(list).dy),
      );
      expect(
        tester.getBottomLeft(field).dy,
        lessThanOrEqualTo(tester.getBottomLeft(list).dy),
      );
    }

    expectActiveRowVisible();
    await tester.tap(find.byTooltip('添加公式'));
    await tester.pumpAndSettle();
    expectActiveRowVisible();
    final key = find.byTooltip('x');
    await tester.ensureVisible(key);
    await tester.pumpAndSettle();
    await tester.tap(key);
    await tester.pumpAndSettle();
    final controller = tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    expect(controller.snapshot!.formulas.last.rawExpression, 'x');
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('Back in Files guards drafts after leaving the math keyboard', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'math_drawing_mathematical_input': true,
    });
    setScreen(tester, const Size(390, 844));
    await tester.pumpWidget(await buildTestExampleApp(MemoryDrawings()));
    await pumpStartupToWorkspace(tester);
    await tester.tap(find.byTooltip('添加公式'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('delayed toolbar rename blocks overlapping file commands', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(390, 844));
    final storage = MemoryDrawings()
      ..items['A'] = document('A')
      ..renameGate = Completer<void>();
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Files'));
    await tap(find.text('A'));
    await tap(find.byTooltip('More'));
    await tap(find.text('Rename'));
    await tester.enterText(find.byType(TextFormField), 'C');
    await tap(find.text('OK'));
    await tap(find.byTooltip('More'));
    expect(find.text('Save as'), findsNothing);
    storage.renameGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('C'), findsOneWidget);
    await tap(find.byTooltip('More'));
    expect(find.text('Save as'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets(
    'wide drawing bar keeps Save as and rename targets across Settings',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': 'en',
        'math_drawing_mathematical_input': true,
      });
      setScreen(tester, const Size(1080, 720));
      final storage = MemoryDrawings()..items['A'] = document('A');
      await tester.pumpWidget(await buildTestExampleApp(storage));
      await pumpStartupToWorkspace(tester);
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('More'));
      await tap(find.text('Open drawing'));
      await tap(find.text('A'));
      await tap(find.text('Add formula'));
      expect(find.byType(MathKeyboard), findsOneWidget);
      await tap(find.text('Settings'));
      await tap(find.text('Draw'));
      await tap(find.byTooltip('More'));
      await tap(find.text('Save as'));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'B',
      );
      await tap(find.text('Continue'));
      expect(storage.items['A']!.drawing.formulas.length, 1);
      expect(storage.items['B']!.drawing.formulas.length, 2);
      await tap(find.byTooltip('More'));
      await tap(find.text('Rename'));
      await tester.enterText(find.byType(TextFormField), 'C');
      await tap(find.text('OK'));
      expect(find.text('C'), findsOneWidget);
      expect(storage.items.keys, unorderedEquals(['A', 'C']));
      await tap(find.text('Add formula'));
      await tap(find.text('Save drawing'));
      expect(storage.items['C']!.drawing.formulas.length, 3);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );
  for (final en in [true, false]) {
    testWidgets('compact editor appends and focuses a formula en=$en', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': en ? 'en' : 'zh',
        'math_drawing_mathematical_input': false,
      });
      setScreen(tester, const Size(240, 700));
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(await buildTestExampleApp(MemoryDrawings()));
      await pumpStartupToWorkspace(tester);
      final add = find.byTooltip(en ? 'Add formula' : '添加公式');
      expect(tester.getSize(add), const Size(48, 48));
      for (var i = 0; i < 6; i++) {
        await tester.tap(add);
        await tester.pumpAndSettle();
      }
      final field = find.byType(EditableText).hitTestable().last;
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'x+5');
      await tester.pumpAndSettle();
      final controller = tester
          .widget<MathDrawingPage>(find.byType(MathDrawingPage))
          .controller!;
      expect(controller.snapshot!.formulas.length, 7);
      expect(controller.snapshot!.formulas.last.rawExpression, 'x+5');
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(740, 320);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(controller.snapshot!.activeView, ViewMode.mode3D);
      expect(controller.snapshot!.formulas.length, 8);
      expect(tester.takeException(), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  }

  testWidgets('current file follows rename and delete without losing edits', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(390, 844));
    final storage = MemoryDrawings()..items['A'] = document('A');
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Files'));
    await tap(find.text('A'));
    final controller = tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    controller.setFormulas(const [FormulaEntry(rawExpression: 'x+7')]);
    await tester.pumpAndSettle();
    await tap(find.text('Files'));
    await tap(find.byTooltip('File actions'));
    await tap(find.text('Rename'));
    await tester.enterText(find.byType(TextFormField), 'B');
    await tap(find.text('OK'));
    await tap(find.byTooltip('File actions'));
    await tap(find.text('Copy'));
    await tap(find.text('OK'));
    expect(find.widgetWithText(ListTile, 'B copy'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'B'),
        matching: find.text('Editing'),
      ),
      findsOneWidget,
    );
    expect(find.text('Editing'), findsOneWidget);
    await tap(find.text('B'));
    expect(controller.snapshot!.formulas.single.rawExpression, 'x+7');
    await tap(find.byTooltip('Save drawing'));
    expect(storage.items['B']!.drawing.formulas.single.rawExpression, 'x+7');
    await tap(find.text('Files'));
    await tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'B'),
        matching: find.byTooltip('File actions'),
      ),
    );
    await tap(find.text('Delete'));
    await tap(find.widgetWithText(TextButton, 'Delete'));
    await tap(find.text('Draw'));
    expect(find.text('Untitled'), findsOneWidget);
    expect(controller.snapshot!.formulas.single.rawExpression, 'x+7');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('failed save and cancellation keep the original drawing on new', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    setScreen(tester, const Size(390, 844));
    final storage = MemoryDrawings()
      ..items['A'] = document('A')
      ..failSaving = true;
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Files'));
    await tap(find.text('A'));
    final controller = tester
        .widget<MathDrawingPage>(find.byType(MathDrawingPage))
        .controller!;
    controller.setFormulas(const [FormulaEntry(rawExpression: 'x+7')]);
    await tester.pumpAndSettle();
    for (final choice in ['Cancel', 'Save', 'Discard']) {
      await tap(find.byTooltip('More'));
      await tap(find.text('New drawing'));
      await tap(find.text(choice));
      expect(
        controller.snapshot!.formulas.single.rawExpression,
        choice == 'Discard' ? '' : 'x+7',
      );
    }
    expect(storage.items['A']!.drawing.formulas.single.rawExpression, 'x^2');
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('Files search and results scroll above a landscape keyboard', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storage = MemoryDrawings()..items['Alpha'] = document('Alpha');
    setScreen(tester, const Size(844, 390));
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(await buildTestExampleApp(storage));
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
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网格视图'));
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

  testWidgets('Files returns to the examples menu via Back', (tester) async {
    setScreen(tester, const Size(320, 640));
    final storage = MemoryDrawings()..items['Saved'] = document('Saved');
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('root-files'),
        home: FilesPage(documentStorage: storage, isEnglish: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BackButtonIcon), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('examples'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: ExampleMenu(documentStorage: storage, isEnglish: true),
      ),
    );
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.byType(FilesPage), findsOneWidget);
    final back = find.ancestor(
      of: find.byType(BackButtonIcon),
      matching: find.byType(IconButton),
    );
    expect(back.hitTestable(), findsOneWidget);
    expect(find.byTooltip('New drawing').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.longPress(find.text('Saved'));
    await tester.pumpAndSettle();
    expect(back, findsNothing);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel selection'));
    await tester.pumpAndSettle();
    expect(back.hitTestable(), findsOneWidget);
    expect(find.byTooltip('New drawing').hitTestable(), findsOneWidget);

    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(ExampleMenu), findsOneWidget);
    expect(find.byType(FilesPage), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  testWidgets('standalone Files Back waits for a file operation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('vm-files-back-');
    final files = Directory('${root.path}/visual_math')..createSync();
    File('${files.path}/.legacy-documents-migrated-v1').writeAsStringSync('');
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProvider, (_) async => root.path);
    addTearDown(() {
      messenger.setMockMethodCallHandler(pathProvider, null);
      root.deleteSync(recursive: true);
    });
    final storage = _GatedDiskFiles();
    final alpha = document('Alpha');
    final control = document('Control');
    await tester.runAsync(() async {
      for (final drawing in [alpha, control, document('Delete me')]) {
        await storage.save(drawing);
      }
    });

    Future<void> waitUntil(
      bool Function() ready, {
      String state = 'its expected state',
    }) async {
      for (var i = 0; i < 250 && !ready(); i++) {
        await tester.pump(const Duration(milliseconds: 25));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 4)),
        );
      }
      if (ready()) return;
      final listError = find
          .text('Could not load drawings. Please try again.')
          .evaluate()
          .isNotEmpty;
      final loading = find
          .byType(CircularProgressIndicator)
          .evaluate()
          .isNotEmpty;
      fail(
        'Files did not reach $state (loading: $loading, list error: $listError)',
      );
    }

    Map<String, String> disk() {
      final drawings = <String, String>{};
      for (final file in files.listSync().whereType<File>()) {
        if (!file.path.endsWith('.vm')) continue;
        final drawing = MathDrawingDocument.decode(file.readAsStringSync());
        drawings[drawing.name] = drawing.encode();
      }
      return drawings;
    }

    await tester.pumpWidget(
      MaterialApp(home: ExampleMenu(documentStorage: storage, isEnglish: true)),
    );
    final filesPage = find.byType(FilesPage);
    final filesBack = find.descendant(
      of: filesPage,
      matching: find.ancestor(
        of: find.byType(BackButtonIcon),
        matching: find.byType(IconButton),
      ),
    );
    Finder fileRow(String name) => find.descendant(
      of: filesPage,
      matching: find.widgetWithText(ListTile, name),
    );
    Finder fileActionsFor(String name) => find.descendant(
      of: fileRow(name),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is PopupMenuButton<dynamic> &&
            widget.tooltip == 'File actions',
      ),
    );
    bool filesReady() {
      final pages = filesPage.evaluate().toList();
      return pages.length == 1 &&
          pages.single.mounted &&
          ModalRoute.of(pages.single)?.isCurrent == true &&
          filesBack.hitTestable().evaluate().length == 1 &&
          tester.widget<IconButton>(filesBack).onPressed != null;
    }

    bool fileActionReady(String name) {
      final action = fileActionsFor(name).hitTestable();
      return action.evaluate().length == 1 &&
          tester.widget<PopupMenuButton<dynamic>>(action).enabled;
    }

    await tester.tap(find.text('Files'));
    await waitUntil(
      () => filesReady() && fileActionReady('Delete me'),
      state: 'the active Files page with Delete me ready',
    );
    expect(filesBack, findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);

    Future<void> openAction(String name, String action) async {
      await waitUntil(
        () => filesReady() && fileActionReady(name),
        state: 'the active Files page with actions ready for $name',
      );
      await tester.tap(fileActionsFor(name).hitTestable());
      await tester.pumpAndSettle();
      final item = find.text(action).hitTestable();
      expect(item, findsOneWidget);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    Future<void> expectBlocked(String operation) async {
      await waitUntil(() => storage.started.contains(operation));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.widget<IconButton>(filesBack).onPressed, isNull);
      await tester.tap(filesBack, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(FilesPage), findsOneWidget);
      expect(find.byType(ExampleMenu), findsNothing);
    }

    storage.gates['delete'] = Completer<void>();
    await openAction('Delete me', 'Delete');
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await expectBlocked('delete');
    expect(disk().keys, contains('Delete me'));
    storage.gates['delete']!.complete();
    await waitUntil(
      () =>
          filesReady() &&
          fileRow('Delete me').evaluate().isEmpty &&
          fileActionReady('Alpha') &&
          fileActionReady('Control'),
      state: 'refreshed survivors with Alpha and Control actions ready',
    );
    final survivors = {'Alpha': alpha.encode(), 'Control': control.encode()};
    expect(disk(), survivors);

    for (final operation in ['Copy', 'Rename']) {
      final key = operation.toLowerCase();
      storage.gates[key] = Completer<void>();
      await openAction('Alpha', operation);
      await tester.enterText(find.byType(TextFormField), 'Control');
      await tester.tap(find.widgetWithText(TextButton, 'OK'));
      await expectBlocked(key);
      const error = 'A drawing with that name already exists.';
      expect(find.text(error), findsNothing);
      storage.gates[key]!.complete();
      await waitUntil(() => find.text(error).evaluate().isNotEmpty);
      expect(disk(), survivors);
      final field = tester.widget<EditableText>(
        find.descendant(
          of: find.byType(TextFormField),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.controller.text, 'Control');
      expect(field.focusNode.hasFocus, isTrue);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await waitUntil(filesReady, state: 'Files after cancelling $operation');
      await tester.pumpAndSettle();
      expect(find.text(error), findsNothing);
    }
    expect(storage.started, ['delete', 'copy', 'rename']);
    expect(tester.takeException(), isNull);

    await tester.tap(filesBack);
    await tester.pumpAndSettle();
    expect(find.byType(ExampleMenu), findsOneWidget);
    expect(find.byType(FilesPage), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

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
      await tester.pumpWidget(await buildTestExampleApp(storage));
      await pumpStartupToWorkspace(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(labels.settings),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(labels.examples),
        250,
        scrollable: find.byType(Scrollable).last,
      );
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
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Files'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BackButtonIcon), findsNothing);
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
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New graph'));
    await tester.pumpAndSettle();
    expect(controller().snapshot!.formulas.single.rawExpression, 'x^2');

    controller().setFormulas(const [FormulaEntry(rawExpression: 'x+10')]);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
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
    await tester.pumpWidget(await buildTestExampleApp(storage));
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
    expect(find.text('Could not delete 1 of 3 drawings.'), findsOneWidget);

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
    expect(find.text('No saved drawings yet'), findsOneWidget);
    expect(find.byTooltip('Cancel selection'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('Files can reveal filtered-out copy and rename results', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'visual_math_app_language': 'en'});
    setScreen(tester, const Size(1100, 780));
    final storage = MemoryDrawings()..items['Alpha'] = document('Alpha');
    for (var i = 0; i < 30; i++) {
      storage.items['$i Beta'] = document('$i Beta');
    }
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Files'),
      ),
    );
    await tester.enterText(find.byType(SearchBar), 'ALP');
    await tester.pumpAndSettle();
    for (final (action, name, message) in [
      ('Copy', 'Beta', 'Copied as Beta'),
      ('Rename', 'Gamma', 'Renamed to Gamma'),
    ]) {
      await tap(find.byTooltip('File actions'));
      await tap(find.text(action));
      await tester.enterText(find.byType(TextFormField), name);
      await tap(find.text('OK'));
      expect(find.text(message), findsOneWidget);
      expect(find.text(name), findsNothing);
      await tap(find.text('Show'));
      expect(find.widgetWithText(Card, name), findsOneWidget);
      expect(find.text('Alpha'), findsNothing);
    }
    await tester.enterText(find.byType(SearchBar), 'bet');
    await tester.pumpAndSettle();
    expect(find.text('0 Beta'), findsOneWidget);
    await tap(find.byTooltip('File actions').first);
    await tap(find.text('Copy'));
    await tester.enterText(find.byType(TextFormField), 'Epsilon');
    await tap(find.text('OK'));
    expect(find.text('Copied as Epsilon'), findsOneWidget);
    await tap(find.byTooltip('Clear search'));
    expect(find.text('Copied as Epsilon'), findsNothing);

    await tester.enterText(find.byType(SearchBar), 'bet');
    await tester.pumpAndSettle();
    await tap(find.byTooltip('File actions').first);
    await tap(find.text('Copy'));
    await tester.enterText(find.byType(TextFormField), 'Delta');
    ScaffoldMessenger.of(tester.element(find.byType(SearchBar)))
        .showSnackBar(const SnackBar(content: Text('Previous message')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Copied as Delta'), findsOneWidget);
    await tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Settings'),
      ),
    );
    expect(find.text('Copied as Delta'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('wide production Files sorts, copies, renames and deletes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'visual_math_app_language': 'en'});
    setScreen(tester, const Size(1100, 780));
    final storage = MemoryDrawings()
      ..items.addAll({'Beta': document('Beta'), 'Alpha': document('Alpha')});
    await tester.pumpWidget(await buildTestExampleApp(storage));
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
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('Name descending'),
        matching: find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem,
        ),
      ),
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
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grid view'));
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
    await tester.enterText(find.byType(TextFormField), ' Draft ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(storage.items['Draft']?.extensions, {'example': 42});
    await action('Draft', 'Rename');
    await tester.enterText(find.byType(TextFormField), ' Revised ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(storage.items.containsKey('Draft'), isFalse);
    expect(storage.items['Revised']?.extensions, {'example': 42});
    await action('Revised', 'Delete');
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();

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

    expect(name, findsOneWidget);
    await tester.enterText(name, 'Gamma');
    await tester.pumpAndSettle();
    expect(find.text('A drawing with that name already exists.'), findsNothing);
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
    expect(find.text('Delete selected'), findsNothing);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete selected'));
    await tester.pumpAndSettle();
    final confirmation = find.byType(AlertDialog);
    expect(
      find.descendant(of: confirmation, matching: find.text('Alpha')),
      findsNothing,
    );
    expect(
      find.descendant(of: confirmation, matching: find.text('Beta')),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(storage.items.keys, ['Alpha']);
    expect(find.text('No matching drawings'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
}
