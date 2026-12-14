import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';
import 'package:visual_math_example/orbiting_math_splash.dart';

import 'startup_test_utils.dart';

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

class SerializedStorage implements MathDrawingStorage {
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

  @override
  Future<void> delete(String name) async {
    files.remove(name);
  }
}

class EmptyStorage extends MathDrawingStorage {
  @override
  Future<List<String>> listNames() async => [];
}

class UnavailableStorage extends MathDrawingStorage {
  UnavailableStorage({this.failListing = false});

  final bool failListing;

  @override
  Future<List<String>> listNames() async {
    if (failListing) throw StateError('Internal database error');
    return ['Unavailable drawing'];
  }

  @override
  Future<MathDrawingDocument?> load(String name) async {
    throw StateError('Internal database error');
  }
}

void main() {
  for (final (language, source, message) in [
    (
      'zh',
      '{"format":"visual-math-drawing"}',
      '绘图文件的版本无效或不受支持。请使用兼容版本打开，或从备份恢复。',
    ),
    (
      'en',
      '{"format":"visual-math-drawing","version":1,"requiredFeatures":false}',
      'The drawing has invalid or unsupported feature information. Open it with a compatible version or restore a backup.',
    ),
  ]) {
    testWidgets('shell explains malformed metadata in $language', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': language,
        'math_drawing_mathematical_input': false,
      });
      final storage = SerializedStorage()..files['Malformed'] = source;
      await tester.pumpWidget(await buildTestExampleApp(storage));
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text(language == 'en' ? 'Files' : '文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Malformed'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(
        find.byTooltip(language == 'en' ? 'Untitled' : '未命名'),
        findsOneWidget,
      );
    }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  }
  testWidgets('mobile startup exposes the drawing manager in Files', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(await buildTestExampleApp(EmptyStorage()));
    await pumpStartupToWorkspace(tester);
    expect(find.byType(MathDrawingPage), findsOneWidget);
    final navigation = find.byType(NavigationBar);
    await tester.tap(
      find.descendant(of: navigation, matching: find.text('文件')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SearchBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('Files can create two drawings with a four-method store', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'math_drawing_mathematical_input': false,
      'visual_math_app_language': 'en',
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final storage = SerializedStorage();
    await tester.pumpWidget(await buildTestExampleApp(storage));
    await pumpStartupToWorkspace(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Files'),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> saveAndReturn(String name) async {
      await tester.tap(find.byTooltip('Save drawing'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        name,
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Files'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('New drawing'));
    await tester.pumpAndSettle();
    await saveAndReturn('First drawing');
    expect(storage.files.keys, ['First drawing']);
    expect(find.text('First drawing'), findsOneWidget);

    final newDrawing = find.byTooltip('New drawing').hitTestable();
    expect(newDrawing, findsOneWidget);
    await tester.tap(newDrawing);
    await tester.pumpAndSettle();
    await saveAndReturn('Second drawing');
    expect(storage.files.keys, ['First drawing', 'Second drawing']);
    expect(find.text('Second drawing'), findsOneWidget);
    expect(find.byTooltip('File actions'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets(
    'Files explains an unsupported version and lets another drawing open',
    (tester) async {
      final document = MathDrawingDocument(
        name: 'Saved drawing',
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
      final storage = SerializedStorage();
      storage.files.addAll({
        'Future drawing': '{"format":"visual-math-drawing","version":2}',
        document.name: document.encode(),
      });
      await tester.pumpWidget(
        MaterialApp(home: FilesPage(documentStorage: storage)),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('文件操作'), findsNothing);
      await tester.tap(find.text('Future drawing'));
      await tester.pumpAndSettle();
      expect(find.text('绘图文件的版本无效或不受支持。请使用兼容版本打开，或从备份恢复。'), findsOneWidget);

      await tester.tap(find.text(document.name));
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final page = tester.widget<MathDrawingPage>(find.byType(MathDrawingPage));
      expect(page.controller!.snapshot!.formulas.single.rawExpression, 'x^2');
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  for (final (description, source, message) in [
    (
      'unsupported required features',
      '{"format":"visual-math-drawing","version":1,"requiredFeatures":["new"]}',
      '绘图文件的功能信息无效，或包含当前版本不支持的内容。请使用兼容版本打开，或从备份恢复。',
    ),
    (
      'missing version metadata',
      '{"format":"visual-math-drawing"}',
      '绘图文件的版本无效或不受支持。请使用兼容版本打开，或从备份恢复。',
    ),
    (
      'malformed required-feature metadata',
      '{"format":"visual-math-drawing","version":1,"requiredFeatures":false}',
      '绘图文件的功能信息无效，或包含当前版本不支持的内容。请使用兼容版本打开，或从备份恢复。',
    ),
    ('malformed JSON', '{bad JSON', '绘图文件格式无效或已损坏。请重新选择文件，或从备份恢复。'),
  ]) {
    testWidgets('Files explains $description', (tester) async {
      final storage = SerializedStorage();
      storage.files['Unreadable drawing'] = source;
      await tester.pumpWidget(
        MaterialApp(home: FilesPage(documentStorage: storage)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unreadable drawing'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
    });
  }

  testWidgets('Files explains when a listed drawing disappears', (
    tester,
  ) async {
    final storage = SerializedStorage();
    storage.files['Missing drawing'] = '';
    await tester.pumpWidget(
      MaterialApp(home: FilesPage(documentStorage: storage)),
    );
    await tester.pumpAndSettle();
    storage.files.remove('Missing drawing');
    await tester.tap(find.text('Missing drawing'));
    await tester.pumpAndSettle();
    expect(find.text('找不到此绘图文件。请选择其他绘图。'), findsOneWidget);
  });

  testWidgets('Files explains an unexpected drawing open failure', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: FilesPage(documentStorage: UnavailableStorage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unavailable drawing'));
    await tester.pumpAndSettle();
    expect(find.text('无法打开绘图。请重试，或选择其他绘图。'), findsOneWidget);
  });

  testWidgets('Files shows localized guidance when listing fails', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FilesPage(documentStorage: UnavailableStorage(failListing: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法读取绘图列表。请返回后重试。'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('无法读取绘图列表。请返回后重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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

    await tester.tap(find.text('文件'), warnIfMissed: false);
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
    await tester.tap(find.text('自定义工作区'));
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
    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();
    expect(find.text('New graph'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Files navigation opens the saved drawing with its state', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();
    expect(find.text('Saved graph'), findsOneWidget);
    await tester.tap(find.text('Saved graph'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final page = tester.widget<MathDrawingPage>(find.byType(MathDrawingPage));
    expect(page.controller!.snapshot!.formulas.single.rawExpression, 'x^2');
    expect(page.controller!.snapshot!.viewport2D.xMin, -4);
    page.controller!.setFormulas(const [FormulaEntry(rawExpression: 'x+2')]);
    await tester.pump();
    await tester.tap(find.byTooltip('保存绘图'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(storage.document.name, 'Saved graph');
    expect(storage.document.drawing.formulas.single.rawExpression, 'x+2');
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
      await tester.tap(find.byTooltip('另存为'));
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
