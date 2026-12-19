import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';

class _MemoryDrawingStorage extends MathDrawingStorage {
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
  Future<void> delete(String name) async => drawings.remove(name);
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
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    final editor = tester.state<MathDrawingPageState>(
      find.byType(MathDrawingPage),
    );
    final controller = editor.widget.controller!;
    expect(editor.documentName, 'Saved');
    controller.setFormulas([FormulaEntry(rawExpression: 'x+1')]);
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
    expect(editor.documentName, 'Saved');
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
    await tester.pumpAndSettle();

    expect(storage.drawings, isEmpty);
    expect(editor.documentName, isNull);
    expect(editor.hasChanges, isTrue);
    expect(controller.formulas.single.rawExpression, 'x+1');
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
