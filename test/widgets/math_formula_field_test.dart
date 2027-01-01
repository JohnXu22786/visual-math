import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

Future<void> _withTargetPlatformOverride(
  TargetPlatform targetPlatform,
  Future<void> Function() body,
) async {
  final previous = foundation.debugDefaultTargetPlatformOverride;
  foundation.debugDefaultTargetPlatformOverride = targetPlatform;
  try {
    await body();
  } finally {
    foundation.debugDefaultTargetPlatformOverride = previous;
  }
}

void main() {
  testWidgets('Android without INTERNET permission keeps local WebView loads', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    final channel = const MethodChannel('visual_math/android');
    InAppWebViewPlatform.instance = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => false);
    addTearDown(() {
      InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    final source = TextEditingController(text: 'x');

    await _withTargetPlatformOverride(TargetPlatform.android, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              controller: source,
              mathematical: true,
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'Formula',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    });

    expect(platform.editor, isNotNull);
    expect(platform.editor!.params.initialSettings?.blockNetworkLoads, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('Android with INTERNET permission leaves network loads open', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    final channel = const MethodChannel('visual_math/android');
    InAppWebViewPlatform.instance = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => true);
    addTearDown(() {
      InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    final source = TextEditingController(text: 'x');
    await _withTargetPlatformOverride(TargetPlatform.android, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              controller: source,
              mathematical: true,
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'Formula',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    });

    expect(platform.editor, isNotNull);
    expect(platform.editor!.params.initialSettings?.blockNetworkLoads, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('editor retries once then exposes a manual recovery action', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    final statuses = <MathEditorStatus>[];
    await _withTargetPlatformOverride(TargetPlatform.iOS, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: source,
              mathematical: true,
              editorConfig: MathEditorConfig(
                loadTimeout: const Duration(seconds: 1),
                onStatusChanged: statuses.add,
              ),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'Formula',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(platform.editors, hasLength(2));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(key.currentState!.failed, isTrue);
      expect(find.text('重试公式编辑器'), findsOneWidget);
      await tester.tap(find.text('重试公式编辑器'));
      await tester.pump();
      expect(platform.editors, hasLength(3));
    });
    expect(statuses, contains(MathEditorStatus.failed));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('host insertion updates source while the native editor starts', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    await _withTargetPlatformOverride(TargetPlatform.iOS, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: source,
              mathematical: true,
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'Formula',
            ),
          ),
        ),
      );
      expect(platform.editors, hasLength(1));
      await key.currentState!.insertLatex('+1');
      expect(source.text, 'x+1');
    });
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('host insertion follows source selection in source mode', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x+y');
    source.selection = const TextSelection(baseOffset: 2, extentOffset: 3);
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: source,
            mathematical: false,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: 'Formula',
          ),
        ),
      ),
    );
    final native = platform.editor!;
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    native.params.onLoadStop!(controller, null);
    native.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pumpAndSettle();
    await key.currentState!.insertLatex('z');
    expect(source.text, 'x+z');
    expect(
      native.controller.scripts.where((script) => script.contains('.command(')),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('callback-only config rebuild preserves the native editor', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final firstStatuses = <MathEditorStatus>[];
    final nextStatuses = <MathEditorStatus>[];
    var useNextCallback = false;
    late StateSetter update;
    await _withTargetPlatformOverride(TargetPlatform.iOS, () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return MathFormulaField(
                  controller: source,
                  mathematical: true,
                  editorConfig: MathEditorConfig(
                    onStatusChanged: useNextCallback
                        ? nextStatuses.add
                        : firstStatuses.add,
                  ),
                  onModeChanged: (_) {},
                  onActivate: () {},
                  onChanged: () {},
                  onSubmitted: () {},
                  label: 'Formula',
                );
              },
            ),
          ),
        ),
      );
      expect(platform.editors, hasLength(1));
      update(() => useNextCallback = true);
      await tester.pump();
      expect(platform.editors, hasLength(1));
    });
    expect(firstStatuses, contains(MathEditorStatus.loading));
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('fallback preview follows edits and controller replacement', (
    tester,
  ) async {
    final original = TextEditingController(text: 'x');
    final replacement = TextEditingController(text: 'y');
    Widget app(TextEditingController controller, {bool mathematical = true}) =>
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              controller: controller,
              showWebView: false,
              mathematical: mathematical,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'invalid formula',
            ),
          ),
        );

    await tester.pumpWidget(app(original));
    expect(tester.widget<Math>(find.byType(Math)).parseError, isNull);
    original.text = r'\invalidcommand';
    await tester.pump();
    expect(tester.widget<Math>(find.byType(Math)).parseError, isNotNull);
    expect(find.text('invalid formula'), findsOneWidget);

    await tester.pumpWidget(app(replacement, mathematical: false));
    expect(
      tester.widget<Math>(find.byType(Math, skipOffstage: false)).parseError,
      isNull,
    );
    original.text = 'old';
    await tester.enterText(find.byType(TextField), r'\invalidcommand');
    await tester.pump();
    expect(
      tester.widget<Math>(find.byType(Math, skipOffstage: false)).parseError,
      isNotNull,
    );
    replacement.text = '';
    await tester.pump();
    expect(
      tester.widget<Math>(find.byType(Math, skipOffstage: false)).parseError,
      isNull,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    replacement.text = 'after disposal';
    original.dispose();
    replacement.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'math input row keeps the regular source height for a tall rendered formula',
    (tester) async {
      final source = TextEditingController(text: r'\frac{x}{2}');
      final key = GlobalKey<MathFormulaFieldState>();
      Widget app(bool mathematical) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: MathFormulaField(
              key: key,
              controller: source,
              showWebView: false,
              mathematical: mathematical,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );

      await tester.pumpWidget(app(false));
      final sourceHeight = tester.getSize(find.byKey(key)).height;
      await tester.pumpWidget(app(true));
      key.currentState!.acceptSnapshot({
        'revision': key.currentState!.revision,
        'height': 132,
        'type': 'selection',
      });
      await tester.pump();

      expect(
        tester.getSize(find.byKey(key)).height,
        closeTo(sourceHeight, 0.01),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    },
  );

  testWidgets('fallback formula is vertically centered in its input row', (
    tester,
  ) async {
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MathFormulaField(
              key: key,
              controller: source,
              showWebView: false,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      ),
    );

    final fieldRect = tester.getRect(find.byKey(key));
    final formulaRect = tester.getRect(find.byType(Math));
    expect(formulaRect.left, closeTo(fieldRect.left + 9, 1));
    expect(formulaRect.center.dy, closeTo(fieldRect.center.dy, 1));

    source.text = List.filled(30, r'\frac{x}{2}').join('+');
    await tester.pump();
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    await tester.drag(find.byType(Scrollable), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));

    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('missing native creation times out and ignores a late callback', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: source,
            mathematical: true,
            editorConfig: const MathEditorConfig(
              blockNetworkLoads: true,
              autoRetryCount: 0,
            ),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: 'formula',
          ),
        ),
      ),
    );
    final native = platform.editor!;
    await tester.pump(const Duration(seconds: 9));
    expect(key.currentState!.failed, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(key.currentState!.failed, isTrue);
    await key.currentState!.command('insert', '+y');
    expect(source.text, 'x+y');
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    expect(native.controller.handler, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('visibility resets the native creation deadline', (tester) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    Widget app(bool show) => MaterialApp(
      home: Scaffold(
        body: MathFormulaField(
          key: key,
          controller: source,
          showWebView: show,
          mathematical: true,
          editorConfig: const MathEditorConfig(
            blockNetworkLoads: true,
            autoRetryCount: 0,
          ),
          onModeChanged: (_) {},
          onActivate: () {},
          onChanged: () {},
          onSubmitted: () {},
          label: 'formula',
        ),
      ),
    );
    await tester.pumpWidget(app(true));
    final old = platform.editor!;
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(app(false));
    await tester.pump(const Duration(seconds: 20));
    expect(key.currentState!.failed, isFalse);
    await tester.pumpWidget(app(true));
    final oldController = old.controllerFromPlatform<InAppWebViewController>(
      old.controller,
    );
    old.params.onWebViewCreated!(oldController);
    await tester.pump(const Duration(seconds: 9));
    expect(key.currentState!.failed, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(key.currentState!.failed, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets(
    'document load without MathLive mount stays pending and falls back on timeout',
    (tester) async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final source = TextEditingController(text: 'x');
      final key = GlobalKey<MathFormulaFieldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: source,
              mathematical: true,
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
              editorConfig: const MathEditorConfig(
                blockNetworkLoads: true,
                autoRetryCount: 0,
              ),
            ),
          ),
        ),
      );
      final native = platform.editor!;
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.params.onWebViewCreated!(controller);
      native.params.onLoadStop!(controller, null);
      await tester.pump();
      final editor = key.currentState!;

      expect(editor.ready, isFalse);
      await editor.command('insert', '+y');
      expect(source.text, 'x');
      expect(
        native.controller.scripts.where(
          (script) => script.contains('.command('),
        ),
        isEmpty,
      );

      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(editor.failed, isTrue);
      expect(editor.ready, isTrue);
      await editor.command('insert', '+y');
      expect(source.text, 'x+y');

      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    },
  );

  testWidgets('native bridge failure follows host language changes', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    const failure = '公式编辑器加载失败，可切换到源码继续编辑。';
    var english = true;
    late StateSetter update;
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    String resolve(String text) => text == failure && english
        ? 'The formula editor failed to load. Switch to source mode to continue editing.'
        : text;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return MathFormulaField(
                key: key,
                controller: source,
                mathematical: true,
                onModeChanged: (_) {},
                onActivate: () {},
                onChanged: () {},
                onSubmitted: () {},
                label: '公式 1',
                editorConfig: const MathEditorConfig(
                  blockNetworkLoads: true,
                  autoRetryCount: 0,
                ),
                labelResolver: resolve,
              );
            },
          ),
        ),
      ),
    );
    final native = platform.editor!;
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    native.params.onLoadStop!(controller, null);
    await tester.pump();

    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(key.currentState!.failed, isTrue);
    expect(
      find.text(
        'The formula editor failed to load. Switch to source mode to continue editing.',
      ),
      findsOneWidget,
    );

    english = false;
    update(() {});
    await tester.pump();
    expect(key.currentState!.failed, isTrue);
    expect(find.text(failure), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets(
    'initial MathLive synchronization timeout falls back to usable keyboard',
    (tester) async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final source = TextEditingController(text: 'x');
      final key = GlobalKey<MathFormulaFieldState>();
      bool? switchedMode;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: source,
              mathematical: true,
              onModeChanged: (mode) => switchedMode = mode,
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
              editorConfig: const MathEditorConfig(
                blockNetworkLoads: true,
                autoRetryCount: 0,
              ),
            ),
          ),
        ),
      );
      final native = platform.editor!;
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.params.onWebViewCreated!(controller);
      native.params.onLoadStop!(controller, null);
      await tester.pump();
      final editor = key.currentState!;
      final stalledEvaluation = Completer<void>();
      native.controller.evaluationBlocker = stalledEvaluation;
      native.controller.evaluationResponse = {'revision': editor.revision};

      native.controller.sendMessage({'type': 'ready', 'revision': -1});
      await tester.pump();

      expect(editor.ready, isFalse);
      expect(editor.failed, isFalse);
      expect(
        native.controller.scripts.where(
          (script) => script.contains('setSource'),
        ),
        hasLength(1),
      );

      var switchCompleted = false;
      final switching = editor.switchToSourceMode().then((_) {
        switchCompleted = true;
      });
      await tester.pump();
      expect(switchCompleted, isFalse);

      await tester.pump(const Duration(seconds: 10));
      await tester.pump();

      expect(editor.failed, isTrue);
      expect(switchCompleted, isTrue);
      expect(switchedMode, isFalse);
      expect(editor.ready, isTrue);
      stalledEvaluation.complete();
      await tester.pump();
      expect(editor.failed, isTrue);
      await editor.clipboard('paste', clipboardReader: () async => '\n+y');
      await editor.command('insert', '+z');
      await tester.pump();
      expect(source.text, 'x\n+y+z');
      expect(find.text('x ↵ +y+z').hitTestable(), findsOneWidget);
      expect(find.text('公式编辑器加载失败，可切换到源码继续编辑。'), findsOneWidget);

      await switching;
      expect(source.text, 'x\n+y+z');

      source.text = 'x+' * 100;
      await tester.pump();
      final scrollable = find.byType(Scrollable);
      final position = tester.state<ScrollableState>(scrollable).position;
      await tester.drag(
        scrollable,
        const Offset(100, 0),
        kind: PointerDeviceKind.mouse,
      );
      expect(position.pixels, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    },
  );

  testWidgets('recreated MathLive editor initializes and accepts commands', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    Widget app(bool showWebView) => MaterialApp(
      home: Scaffold(
        body: MathFormulaField(
          key: key,
          controller: source,
          showWebView: showWebView,
          mathematical: true,
          editorConfig: const MathEditorConfig(blockNetworkLoads: true),
          onModeChanged: (_) {},
          onActivate: () {},
          onChanged: () {},
          onSubmitted: () {},
          label: '公式 1',
        ),
      ),
    );

    await tester.pumpWidget(app(true));
    final first = platform.editor!;
    final firstController = first
        .controllerFromPlatform<InAppWebViewController>(first.controller);
    first.params.onWebViewCreated!(firstController);
    first.params.onLoadStop!(firstController, null);
    await tester.pump();
    first.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pumpAndSettle();
    expect(key.currentState!.ready, isTrue);
    final state = key.currentState;
    final stalledCommand = Completer<void>();
    first.controller.evaluationBlocker = stalledCommand;
    first.controller.evaluationResponse = {
      'revision': key.currentState!.revision,
      'latex': 'stale result',
      'edited': true,
      'sequence': 1,
    };
    final oldCommand = key.currentState!.command('insert', '+old');
    await tester.pump();

    await tester.pumpWidget(app(false));
    expect(key.currentState, same(state));
    expect(key.currentState!.ready, isTrue);
    stalledCommand.complete();
    await oldCommand;
    expect(source.text, 'x');
    await key.currentState!.command('insert', '+fallback');
    expect(source.text, 'x+fallback');

    await tester.pumpWidget(app(true));
    final replacement = platform.editor!;
    expect(replacement, isNot(same(first)));
    final replacementController = replacement
        .controllerFromPlatform<InAppWebViewController>(replacement.controller);
    replacement.params.onWebViewCreated!(replacementController);
    replacement.params.onLoadStop!(replacementController, null);
    await tester.pump();
    expect(key.currentState!.ready, isFalse);

    first.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pump();
    expect(key.currentState!.ready, isFalse);

    replacement.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pumpAndSettle();
    expect(key.currentState!.ready, isTrue);
    expect(
      replacement.controller.scripts.where(
        (script) =>
            script.contains('setSource') && script.contains('x+fallback'),
      ),
      hasLength(1),
    );
    expect(
      replacement.controller.scripts.where(
        (script) => script.contains('.theme('),
      ),
      hasLength(1),
    );
    await key.currentState!.command('insert', '+native');
    expect(
      replacement.controller.scripts.where(
        (script) => script.contains('.command('),
      ),
      hasLength(1),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('initial synchronization uses the latest source revision', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: source,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      ),
    );
    final native = platform.editor!;
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    native.params.onLoadStop!(controller, null);
    await tester.pump();
    final stalledEvaluation = Completer<void>();
    native.controller.evaluationBlocker = stalledEvaluation;

    native.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pump();
    source.text = 'x+y';
    stalledEvaluation.complete();
    await tester.pumpAndSettle();

    expect(key.currentState!.ready, isTrue);
    expect(
      native.controller.scripts.where(
        (script) => script.contains('setSource') && script.contains('x+y'),
      ),
      hasLength(1),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('late WebView creation cannot replace the current instance', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    Widget app(bool showWebView) => MaterialApp(
      home: Scaffold(
        body: MathFormulaField(
          key: key,
          controller: source,
          showWebView: showWebView,
          mathematical: true,
          editorConfig: const MathEditorConfig(blockNetworkLoads: true),
          onModeChanged: (_) {},
          onActivate: () {},
          onChanged: () {},
          onSubmitted: () {},
          label: '公式 1',
        ),
      ),
    );

    await tester.pumpWidget(app(true));
    final oldEditor = platform.editor!;
    await tester.pumpWidget(app(false));
    await tester.pumpWidget(app(true));
    final currentEditor = platform.editor!;
    expect(currentEditor, isNot(same(oldEditor)));

    final oldController = oldEditor
        .controllerFromPlatform<InAppWebViewController>(oldEditor.controller);
    oldEditor.params.onWebViewCreated!(oldController);
    oldEditor.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pump();
    expect(key.currentState!.ready, isFalse);
    expect(oldEditor.controller.scripts, isEmpty);

    final currentController = currentEditor
        .controllerFromPlatform<InAppWebViewController>(
          currentEditor.controller,
        );
    currentEditor.params.onWebViewCreated!(currentController);
    currentEditor.params.onLoadStop!(currentController, null);
    currentEditor.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pumpAndSettle();

    expect(key.currentState!.ready, isTrue);
    expect(
      currentEditor.controller.scripts.where(
        (script) => script.contains('setSource'),
      ),
      hasLength(1),
    );
    expect(
      currentEditor.controller.scripts.where(
        (script) => script.contains('.theme('),
      ),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('initial synchronization uses the latest theme', (tester) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    final light = ColorScheme.fromSeed(seedColor: Colors.blue);
    final dark = ColorScheme.fromSeed(
      seedColor: Colors.red,
      brightness: Brightness.dark,
    );
    Widget app(ColorScheme colors) => MaterialApp(
      theme: ThemeData(colorScheme: colors),
      home: Scaffold(
        body: MathFormulaField(
          key: key,
          controller: source,
          mathematical: true,
          editorConfig: const MathEditorConfig(blockNetworkLoads: true),
          onModeChanged: (_) {},
          onActivate: () {},
          onChanged: () {},
          onSubmitted: () {},
          label: '公式 1',
        ),
      ),
    );

    await tester.pumpWidget(app(light));
    final native = platform.editor!;
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    native.params.onLoadStop!(controller, null);
    await tester.pump();
    final stalledEvaluation = Completer<void>();
    native.controller.blockedEvaluationSource = '.theme(';
    native.controller.evaluationBlocker = stalledEvaluation;

    native.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pump();
    expect(key.currentState!.ready, isFalse);
    expect(
      native.controller.scripts.where((script) => script.contains('.theme(')),
      hasLength(1),
    );
    expect(native.controller.scripts.last, contains(_css(light.onSurface)));
    expect(native.controller.scripts.last, contains(_css(light.primary)));
    await tester.pumpWidget(app(dark));
    await tester.pump(const Duration(seconds: 1));
    stalledEvaluation.complete();
    await tester.pump();

    expect(key.currentState!.ready, isTrue);
    final themeScripts = native.controller.scripts.where(
      (script) => script.contains('.theme('),
    );
    expect(themeScripts, isNotEmpty);
    expect(themeScripts.last, contains(_css(dark.onSurface)));
    expect(themeScripts.last, contains(_css(dark.primary)));

    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('MathLive mount message enables native keyboard routing', (
    tester,
  ) async {
    final originalPlatform = InAppWebViewPlatform.instance;
    final platform = _EditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(
      () =>
          InAppWebViewPlatform.instance = originalPlatform ?? _EditorPlatform(),
    );
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: source,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      ),
    );
    final native = platform.editor!;
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    native.params.onLoadStop!(controller, null);
    await tester.pump();
    expect(key.currentState!.ready, isFalse);

    native.controller.sendMessage({'type': 'ready', 'revision': -1});
    await tester.pumpAndSettle();
    expect(key.currentState!.ready, isTrue);
    expect(
      native.controller.scripts.where((script) => script.contains('setSource')),
      hasLength(1),
    );
    expect(
      native.controller.scripts.where((script) => script.contains('.theme(')),
      hasLength(1),
    );
    await key.currentState!.command('insert', '+y');
    expect(
      native.controller.scripts.where((script) => script.contains('.command(')),
      hasLength(1),
    );
    expect(source.text, 'x');

    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets(
    'theme changes recolor the retained native editor without reimport',
    (tester) async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final source = TextEditingController(text: r'\frac{x}{2}');
      final key = GlobalKey<MathFormulaFieldState>();
      final light = ColorScheme.fromSeed(seedColor: Colors.blue);
      final dark = ColorScheme.fromSeed(
        seedColor: Colors.red,
        brightness: Brightness.dark,
      );
      Widget app(ColorScheme colors) => MaterialApp(
        theme: ThemeData(colorScheme: colors),
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: source,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      );
      await tester.pumpWidget(app(light));
      final native = platform.editor!;
      expect(
        native.params.initialFile,
        'packages/visual_math/assets/vendor/mathlive/editor.html',
      );
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.params.onWebViewCreated!(controller);
      native.params.onLoadStop!(controller, null);
      native.controller.sendMessage({'type': 'ready', 'revision': -1});
      await tester.pumpAndSettle();
      final state = key.currentState;
      final element = tester.element(find.byType(InAppWebView));
      expect(native.controller.scripts.last, contains(_css(light.onSurface)));
      await tester.pumpWidget(app(dark));
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(InAppWebView)), same(element));
      expect(key.currentState, same(state));
      expect(native.controller.scripts.last, contains(_css(dark.onSurface)));
      expect(native.controller.scripts.last, contains(_css(dark.primary)));
      expect(
        native.controller.scripts.where((s) => s.contains('setSource')),
        hasLength(1),
      );
      expect(source.text, r'\frac{x}{2}');
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    },
  );

  testWidgets('replacing the native editor resets its lifecycle', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.android, () async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final source = TextEditingController(text: 'x');
      final key = GlobalKey<MathFormulaFieldState>();
      var readinessNotifications = 0;
      Widget app(bool showWebView) => MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: source,
            showWebView: showWebView,
            onReadyChanged: () => readinessNotifications++,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: 'formula',
          ),
        ),
      );
      await tester.pumpWidget(app(true));
      final old = platform.editor!;
      final oldController = old.controllerFromPlatform<InAppWebViewController>(
        old.controller,
      );
      old.params.onWebViewCreated!(oldController);
      old.params.onLoadStop!(oldController, null);
      await tester.pump();
      final pending = Completer<dynamic>();
      old.controller.commandResult = pending;
      final command = key.currentState!.command('insert', 'z');
      await tester.pump();
      final oldScriptCount = old.controller.scripts.length;
      final notificationsBeforeToggle = readinessNotifications;
      await tester.pumpWidget(app(false));
      expect(readinessNotifications, notificationsBeforeToggle + 1);
      source.text = 'y';
      await tester.pump();
      expect(old.controller.scripts.length, oldScriptCount);
      await tester.pumpWidget(app(true));
      expect(readinessNotifications, notificationsBeforeToggle + 2);
      expect(key.currentState!.ready, isFalse);
      final current = platform.editor!;
      final currentController = current
          .controllerFromPlatform<InAppWebViewController>(current.controller);
      current.params.onWebViewCreated!(currentController);
      current.params.onLoadStop!(
        current.controllerFromPlatform<InAppWebViewController>(
          current.controller,
        ),
        null,
      );
      current.controller.sendMessage({'type': 'ready', 'revision': -1});
      await tester.pump();
      expect(key.currentState!.ready, isTrue);
      pending.complete({
        'revision': key.currentState!.revision,
        'sequence': 1,
        'edited': true,
        'latex': 'stale',
      });
      await command;
      expect(source.text, 'y');
      expect(
        current.controller.scripts.any((s) => s.contains('setSource("y"')),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('native clipboard writer errors leave MathLive ready', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.android, () async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final source = TextEditingController(text: 'x');
      final key = GlobalKey<MathFormulaFieldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );
      final native = platform.editor!;
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.controller.cutSelectionResponse =
          '{"latex":"x","selection":"selection-1"}';
      native.params.onWebViewCreated!(controller);
      native.params.onLoadStop!(controller, null);
      native.controller.sendMessage({'type': 'ready', 'revision': -1});
      await tester.pumpAndSettle();
      final editor = key.currentState!;

      await expectLater(
        editor.clipboard(
          'copy',
          clipboardWriter: (_) async => throw StateError('host clipboard'),
        ),
        throwsStateError,
      );

      expect(editor.ready, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('queued native cut does not delete from an inactive formula', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.android, () async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final source = TextEditingController(text: 'x');
      final key = GlobalKey<MathFormulaFieldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );
      final native = platform.editor!;
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.controller.cutSelectionResponse =
          '{"latex":"x","selection":"selection-1"}';
      native.params.onWebViewCreated!(controller);
      native.params.onLoadStop!(controller, null);
      native.controller.sendMessage({'type': 'ready', 'revision': -1});
      await tester.pumpAndSettle();

      final block = Completer<void>();
      var active = true;
      late Future<void> flush;
      final cut = key.currentState!.clipboard(
        'cut',
        isTargetActive: () => active,
        clipboardWriter: (_) async {
          native.controller.snapshotBlock = block.future;
          flush = key.currentState!.flush();
        },
      );
      await tester.pump();
      expect(native.controller.scripts.last, contains('snapshot()'));
      active = false;
      block.complete();
      await flush;
      await cut;
      expect(
        native.controller.scripts.where((s) => s.contains('deleteSelection')),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('native cut does not delete from a replacement controller', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.android, () async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final initialValue = const TextEditingValue(
        text: 'x+y',
        selection: TextSelection(baseOffset: 0, extentOffset: 1),
      );
      final original = TextEditingController.fromValue(initialValue);
      final replacement = TextEditingController.fromValue(initialValue);
      final key = GlobalKey<MathFormulaFieldState>();
      Widget app(TextEditingController controller) => MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: controller,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      );

      await tester.pumpWidget(app(original));
      final native = platform.editor!;
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.controller.cutSelectionResponse =
          '{"latex":"x","selection":"selection-1"}';
      native.params.onWebViewCreated!(controller);
      native.params.onLoadStop!(controller, null);
      native.controller.sendMessage({'type': 'ready', 'revision': -1});
      await tester.pumpAndSettle();

      final clipboardWrite = Completer<void>();
      final copied = <String>[];
      final cut = key.currentState!.clipboard(
        'cut',
        clipboardWriter: (text) async {
          copied.add(text);
          await clipboardWrite.future;
        },
      );
      await tester.pump();
      expect(copied, ['x']);

      await tester.pumpWidget(app(replacement));
      clipboardWrite.complete();
      await cut;

      expect(copied, ['x']);
      expect(replacement.value, initialValue);
      expect(
        native.controller.scripts.where((s) => s.contains('deleteSelection')),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      original.dispose();
      replacement.dispose();
    });
  });

  testWidgets(
    'unsupported or disabled editor hosts keep the built-in formula editor usable',
    (tester) async {
      await _withTargetPlatformOverride(TargetPlatform.linux, () async {
        final source = TextEditingController(text: 'x');
        final editorKey = GlobalKey<MathFormulaFieldState>();
        var mathematical = false;
        var activated = false;

        Widget app() => MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: editorKey,
              controller: source,
              showWebView: !foundation.kIsWeb,
              mathematical: mathematical,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (value) => mathematical = value,
              onActivate: () => activated = true,
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        );

        await tester.pumpWidget(app());

        expect(MathFormulaField.supported, foundation.kIsWeb);
        expect(find.byType(InAppWebView), findsNothing);
        expect(find.byTooltip('切换到数学键盘（内置公式预览）'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);

        await tester.tap(find.byTooltip('切换到数学键盘（内置公式预览）'));
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        expect(mathematical, isTrue);
        expect(editorKey.currentState!.ready, isTrue);
        expect(find.byType(Math), findsOneWidget);
        expect(find.byType(InAppWebView), findsNothing);

        final previewGesture = find
            .ancestor(
              of: find.byType(Math),
              matching: find.byType(GestureDetector),
            )
            .last;
        await tester.tap(previewGesture);
        await tester.pump();
        expect(activated, isTrue);
        await editorKey.currentState!.command('insert', '+y');
        expect(source.text, 'x+y');
        await editorKey.currentState!.command('navigate', 'left');
        await editorKey.currentState!.command('insert', 'z');
        expect(source.text, 'x+zy');
        await editorKey.currentState!.command('command', 'deleteBackward');
        expect(source.text, 'x+y');
        await editorKey.currentState!.command('command', 'undo');
        expect(source.text, 'x+zy');
        await editorKey.currentState!.command('command', 'redo');
        expect(source.text, 'x+y');

        source.value = const TextEditingValue(
          text: 'x😀',
          selection: TextSelection.collapsed(offset: 3),
        );
        await editorKey.currentState!.command('navigate', 'left');
        expect(source.selection.extentOffset, 1);
        await editorKey.currentState!.command('navigate', 'right');
        expect(source.selection.extentOffset, 3);
        await editorKey.currentState!.command('command', 'deleteBackward');
        expect(source.text, 'x');

        source.value = const TextEditingValue(
          text: 'word',
          selection: TextSelection(baseOffset: 0, extentOffset: 4),
        );
        await editorKey.currentState!.command('insert', 'word');
        expect(source.text, 'word');
        expect(source.selection, const TextSelection.collapsed(offset: 4));
        await editorKey.currentState!.command('insert', '!');
        expect(source.text, 'word!');

        await tester.tap(find.byTooltip('切换到 LaTeX 源码输入'));
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        expect(mathematical, isFalse);
        expect(find.byType(TextField), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        source.dispose();
      });
    },
  );

  testWidgets('switching modes keeps draft and rendered editor identity', (
    tester,
  ) async {
    final source = TextEditingController(text: r'y=\frac{x^{2}+1}{2}');
    final editorKey = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: editorKey,
            controller: source,
            showWebView: false,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      ),
    );
    final state = editorKey.currentState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: editorKey,
            controller: source,
            showWebView: false,
            mathematical: false,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      ),
    );
    expect(source.text, r'y=\frac{x^{2}+1}{2}');
    expect(editorKey.currentState, same(state));
    await tester.enterText(find.byType(TextField), r'\sqrt{x+1}');
    expect(source.text, r'\sqrt{x+1}');
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('fallback keyboard separates TeX commands from letters', (
    tester,
  ) async {
    final source = TextEditingController();
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MathFormulaField(
                key: key,
                controller: source,
                showWebView: false,
                mathematical: true,
                editorConfig: const MathEditorConfig(blockNetworkLoads: true),
                onModeChanged: (_) {},
                onActivate: () {},
                onChanged: () {},
                onSubmitted: () {},
                label: '公式 1',
              ),
              SizedBox(
                width: 320,
                height: 400,
                child: MathKeyboard(
                  activeLabel: '公式 1',
                  persistenceEnabled: false,
                  supportsStructuredEditing: false,
                  onDismiss: () {},
                  onPlot: () {},
                  onCommand: (kind, value) =>
                      key.currentState!.command(kind, value),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    for (final label in ['2', '乘法', 'x']) {
      await tester.tap(find.byTooltip(label));
      await tester.pump();
    }
    expect(source.text, r'2\times x');
    expect(MathExpression.fromInput(source.text).evaluator(3), 6);
    final editor = key.currentState!;
    await editor.command('command', 'undo');
    expect(source.text, r'2\times');
    await editor.command('insert', '3');
    expect(source.text, r'2\times3');

    source.value = const TextEditingValue(
      text: '2+x',
      selection: TextSelection(baseOffset: 1, extentOffset: 2),
    );
    await tester.tap(find.byTooltip('除法'));
    await tester.pump();
    expect(source.text, r'2\div x');
    expect(MathExpression.fromInput(source.text).evaluator(4), 0.5);

    for (final symbol in [r'\pi', r'\alpha']) {
      source.text = symbol;
      await editor.command('insert', 'x');
      expect(source.text, '$symbol x');
    }
    source.text = r'\pi';
    await editor.command('command', 'deleteBackward');
    await editor.command('insert', 'i');
    expect(source.text, r'\pi');

    source.value = const TextEditingValue(
      text: r'\infty',
      selection: TextSelection.collapsed(offset: 4),
    );
    await editor.command('command', 'deleteBackward');
    await editor.command('insert', 'f');
    expect(source.text, r'\infty');

    source.text = r'\pi';
    await editor.clipboard('paste', clipboardReader: () async => 'x');
    expect(source.text, r'\pix');

    source.text = '2';
    await editor.command('insert', r'\cdot');
    await editor.command('insert', 's');
    expect(source.text, r'2\cdot s');

    source.text = r'\cdots';
    await editor.command('command', 'deleteBackward');
    await editor.command('insert', 's');
    expect(source.text, r'\cdots');

    source.text = r'\subseteq';
    await editor.command('command', 'deleteBackward');
    await editor.command('command', 'deleteBackward');
    await editor.command('insert', 'e');
    await editor.command('insert', 'q');
    expect(source.text, r'\subseteq');

    source.selection = const TextSelection(baseOffset: 7, extentOffset: 9);
    await editor.command('command', 'deleteBackward');
    await editor.command('insert', 'e');
    await editor.command('insert', 'q');
    expect(source.text, r'\subseteq');

    source.value = const TextEditingValue(
      text: r'2\cdots+3',
      selection: TextSelection(baseOffset: 1, extentOffset: 9),
    );
    await editor.command('insert', r'\cdot');
    await editor.command('insert', 's');
    expect(source.text, r'2\cdot s');

    source.value = const TextEditingValue(
      text: r'\int_{0}^{1}x',
      selection: TextSelection.collapsed(offset: 4),
    );
    await editor.command('command', 'deleteBackward');
    await editor.command('insert', 't');
    expect(source.text, r'\int_{0}^{1}x');

    source.text = r'\al';
    await editor.clipboard('paste', clipboardReader: () async => 'pha');
    expect(source.text, r'\alpha');

    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('formula fallback copies only a nonempty selection', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.linux, () async {
      final copiedText = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          copiedText.add(arguments['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final source = TextEditingController(text: 'x+y');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              showWebView: !foundation.kIsWeb,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );
      final editor = tester.state<MathFormulaFieldState>(
        find.byType(MathFormulaField),
      );

      source.selection = const TextSelection.collapsed(offset: 3);
      await editor.clipboard('copy');
      source.selection = const TextSelection(baseOffset: 0, extentOffset: 1);
      await editor.clipboard('copy');

      expect(copiedText, ['x']);
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('host clipboard callbacks preserve fallback selection handling', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.linux, () async {
      final writes = <String>[];
      final source = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'x+y',
          selection: TextSelection(baseOffset: 0, extentOffset: 1),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              showWebView: !foundation.kIsWeb,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );
      final editor = tester.state<MathFormulaFieldState>(
        find.byType(MathFormulaField),
      );

      await editor.clipboard(
        'copy',
        clipboardWriter: (text) async => writes.add(text),
      );
      await editor.clipboard('paste', clipboardReader: () async => 'z');

      expect(writes, ['x']);
      expect(source.text, 'z+y');
      expect(source.selection, const TextSelection.collapsed(offset: 1));
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('formula fallback paste inserts at the current selection', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.linux, () async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': 'z'};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final source = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'x+y',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              showWebView: !foundation.kIsWeb,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );
      final editor = tester.state<MathFormulaFieldState>(
        find.byType(MathFormulaField),
      );

      await editor.clipboard('paste');

      expect(source.text, 'xz+y');
      expect(source.selection, const TextSelection.collapsed(offset: 2));
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('formula fallback paste does not edit a replacement controller', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.linux, () async {
      final clipboardRead = Completer<void>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          await clipboardRead.future;
          return {'text': ' pasted'};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final original = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'x+y',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      final replacement = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'a+b',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      Widget app(TextEditingController controller) => MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            showWebView: !foundation.kIsWeb,
            controller: controller,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      );

      await tester.pumpWidget(app(original));
      final editor = tester.state<MathFormulaFieldState>(
        find.byType(MathFormulaField),
      );
      final paste = editor.clipboard('paste');
      await tester.pumpWidget(app(replacement));
      clipboardRead.complete();
      await paste;

      expect(original.text, 'x+y');
      expect(original.selection, const TextSelection.collapsed(offset: 3));
      expect(replacement.text, 'a+b');
      expect(replacement.selection, const TextSelection.collapsed(offset: 1));

      await tester.pumpWidget(const SizedBox.shrink());
      original.dispose();
      replacement.dispose();
    });
  });

  testWidgets('formula fallback vertical navigation preserves the column', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.linux, () async {
      final source = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'abc\nx\n12345',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              showWebView: !foundation.kIsWeb,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );
      final editor = tester.state<MathFormulaFieldState>(
        find.byType(MathFormulaField),
      );

      await editor.command('navigate', 'down');
      expect(source.selection.extentOffset, 5);
      await editor.command('navigate', 'down');
      expect(source.selection.extentOffset, 8);
      await editor.command('navigate', 'up');
      expect(source.selection.extentOffset, 5);
      await editor.command('navigate', 'up');
      expect(source.selection.extentOffset, 2);

      source.value = const TextEditingValue(
        text: 'a\n😀b\nxy',
        selection: TextSelection.collapsed(offset: 1),
      );
      await editor.command('navigate', 'down');
      expect(source.selection.extentOffset, 4);
      await editor.command('navigate', 'down');
      expect(source.selection.extentOffset, 7);
      await editor.command('navigate', 'up');
      expect(source.selection.extentOffset, 4);

      source.value = const TextEditingValue(
        text: 'a\ne\u0301b\nxy',
        selection: TextSelection.collapsed(offset: 1),
      );
      await editor.command('navigate', 'down');
      expect(source.selection.extentOffset, 4);

      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('formula fallback cut leaves a changed selection untouched', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.linux, () async {
      final clipboardWrite = Completer<void>();
      final copiedText = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          copiedText.add(arguments['text'] as String);
          await clipboardWrite.future;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final source = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'x+y',
          selection: TextSelection(baseOffset: 0, extentOffset: 1),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              showWebView: !foundation.kIsWeb,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: '公式 1',
            ),
          ),
        ),
      );
      final editor = tester.state<MathFormulaFieldState>(
        find.byType(MathFormulaField),
      );

      final cut = editor.clipboard('cut');
      source.selection = const TextSelection.collapsed(offset: 3);
      clipboardWrite.complete();
      await cut;

      expect(copiedText, ['x']);
      expect(source.text, 'x+y');
      expect(source.selection, const TextSelection.collapsed(offset: 3));

      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });

  testWidgets('formula fallback cut does not edit a replacement controller', (
    tester,
  ) async {
    await _withTargetPlatformOverride(TargetPlatform.linux, () async {
      final clipboardWrite = Completer<void>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') await clipboardWrite.future;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final original = TextEditingController.fromValue(
        const TextEditingValue(
          text: 'x+y',
          selection: TextSelection(baseOffset: 0, extentOffset: 1),
        ),
      );
      final replacement = TextEditingController.fromValue(original.value);
      Widget app(TextEditingController controller) => MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            showWebView: !foundation.kIsWeb,
            controller: controller,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      );

      await tester.pumpWidget(app(original));
      final editor = tester.state<MathFormulaFieldState>(
        find.byType(MathFormulaField),
      );
      final cut = editor.clipboard('cut');
      await tester.pumpWidget(app(replacement));
      clipboardWrite.complete();
      await cut;

      expect(original.text, 'x+y');
      expect(replacement.text, 'x+y');
      expect(
        replacement.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      original.dispose();
      replacement.dispose();
    });
  });

  testWidgets('late rendered messages cannot overwrite a new source draft', (
    tester,
  ) async {
    final source = TextEditingController(text: 'x');
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: source,
            showWebView: false,
            mathematical: true,
            editorConfig: const MathEditorConfig(blockNetworkLoads: true),
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: '公式 1',
          ),
        ),
      ),
    );
    final oldRevision = key.currentState!.revision;
    source.text = 'x+1';
    key.currentState!.acceptSnapshot({'revision': oldRevision, 'latex': 'x+2'});
    expect(source.text, 'x+1');
    key.currentState!.acceptSnapshot({
      'revision': key.currentState!.revision,
      'latex': r'\frac{x}{2}',
      'edited': true,
      'sequence': 2,
    });
    expect(source.text, r'\frac{x}{2}');
    key.currentState!.acceptSnapshot({
      'revision': key.currentState!.revision,
      'latex': 'old',
      'edited': true,
      'sequence': 1,
    });
    expect(source.text, r'\frac{x}{2}');
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('native editor ignores stale submit messages', (tester) async {
    await _withTargetPlatformOverride(TargetPlatform.android, () async {
      final originalPlatform = InAppWebViewPlatform.instance;
      final platform = _EditorPlatform();
      InAppWebViewPlatform.instance = platform;
      addTearDown(
        () => InAppWebViewPlatform.instance =
            originalPlatform ?? _EditorPlatform(),
      );
      final source = TextEditingController(text: 'x');
      final key = GlobalKey<MathFormulaFieldState>();
      var submissions = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: source,
              mathematical: true,
              editorConfig: const MathEditorConfig(blockNetworkLoads: true),
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () => submissions++,
              label: 'formula',
            ),
          ),
        ),
      );
      final native = platform.editor!;
      final controller = native.controllerFromPlatform<InAppWebViewController>(
        native.controller,
      );
      native.params.onWebViewCreated!(controller);
      native.params.onLoadStop!(controller, null);
      native.controller.handler!([
        {'type': 'ready', 'revision': -1},
      ]);
      await tester.pumpAndSettle();

      final staleRevision = key.currentState!.revision;
      source.text = 'x+1';
      await tester.pump();
      native.controller.handler!([
        {'type': 'submit', 'revision': staleRevision},
      ]);
      expect(submissions, 0);

      native.controller.handler!([
        {'type': 'submit', 'revision': key.currentState!.revision},
      ]);
      expect(submissions, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    });
  });
}

String _css(Color color) =>
    '#${color.toARGB32().toRadixString(16).substring(2)}';

class _EditorPlatform extends InAppWebViewPlatform {
  _NativeEditor? editor;
  final editors = <_NativeEditor>[];

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) {
    editor = _NativeEditor(params);
    editors.add(editor!);
    return editor!;
  }
}

class _NativeEditor extends PlatformInAppWebViewWidget {
  final controller = _EditorController();
  _NativeEditor(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;

  @override
  void dispose() {}
}

class _EditorController extends PlatformInAppWebViewController {
  final scripts = <String>[];
  JavaScriptHandlerCallback? handler;
  String? cutSelectionResponse;
  Completer<dynamic>? commandResult;
  Future<void>? snapshotBlock;
  String? blockedEvaluationSource;
  Completer<void>? evaluationBlocker;
  dynamic evaluationResponse;
  _EditorController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 0),
      );

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    scripts.add(source);
    if (evaluationBlocker != null &&
        (blockedEvaluationSource == null ||
            source.contains(blockedEvaluationSource!))) {
      await evaluationBlocker!.future;
    }
    if (source.contains('command(') && commandResult != null) {
      return commandResult!.future;
    }
    if (source.contains('cutSelection')) return cutSelectionResponse;
    if (source.contains('snapshot()')) await snapshotBlock;
    return evaluationResponse;
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) => handler = callback;

  void sendMessage(Map<String, dynamic> message) => handler?.call([message]);

  @override
  void dispose({bool isKeepAlive = false}) {}
}
