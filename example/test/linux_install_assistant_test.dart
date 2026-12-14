import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/src/widgets/linux_webkit_runtime_stub.dart'
    if (dart.library.io) 'package:visual_math/src/widgets/linux_webkit_runtime.dart'
    as runtime;
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/linux_installation.dart';

import 'startup_test_utils.dart';

void main() {
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'linux.webview.preference': 'automatic',
    });
    runtime.debugLinuxWebKit = false;
    await LinuxWebKitRuntime.instance.setPreference(
      LinuxWebKitPreference.automatic,
    );
    LinuxWebKitRuntime.instance.refresh();
  });

  tearDown(() async {
    runtime.debugLinuxWebKit = null;
    await LinuxWebKitRuntime.instance.setPreference(
      LinuxWebKitPreference.automatic,
    );
    LinuxWebKitRuntime.instance.refresh();
  });

  testWidgets(
    'workspace notice can be deferred and help rechecks runtime',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          runtimeAvailable: false,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);

      expect(
        find.text(
          'WebKitGTK 4.1 is missing. Source editing and preview remain available.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'WebKitGTK 4.1 is missing. Source editing and preview remain available.',
        ),
        findsNothing,
      );

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Install help'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install help'));
      await tester.pumpAndSettle();
      expect(find.text('Linux runtime help'), findsOneWidget);
      expect(find.text('Suggested action · Debian'), findsOneWidget);
      expect(find.text('sudo apt install libwebkit2gtk-4.1-0'), findsOneWidget);
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.byTooltip('Copy command'));
      await tester.pumpAndSettle();
      expect(copiedText, 'sudo apt install libwebkit2gtk-4.1-0');
      expect(find.text('Command copied.'), findsOneWidget);

      const webkitChannel = MethodChannel('visual_math/webkit');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        webkitChannel,
        (call) async => call.method == 'evaluate' ? 'true' : null,
      );
      runtime.debugLinuxWebKit = true;
      await tester.ensureVisible(find.text('Recheck runtime'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recheck runtime'));
      await tester.pumpAndSettle();
      expect(find.text('WebKitGTK 4.1 available'), findsOneWidget);
      expect(find.byTooltip('Copy command'), findsNothing);
      await tester.ensureVisible(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draw'));
      await tester.pumpAndSettle();
      expect(find.text('Later'), findsNothing);
      // A new outage after recovery must rearm the session-only notice.
      runtime.debugLinuxWebKit = false;
      LinuxWebKitRuntime.instance.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Later'), findsOneWidget);
    },
    variant: linux,
    skip: kIsWeb,
  );

  testWidgets(
    'missing runtime notice remains visible on desktop',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          runtimeAvailable: false,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);

      expect(
        find.text(
          'WebKitGTK 4.1 is missing. Source editing and preview remain available.',
        ),
        findsOneWidget,
      );
      expect(find.text("Don't remind me"), findsOneWidget);
    },
    variant: linux,
    skip: kIsWeb,
  );

  testWidgets(
    'persistent suppression is reversible from Linux settings',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          runtimeAvailable: false,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);
      expect(find.text("Don't remind me"), findsOneWidget);

      await tester.tap(find.text("Don't remind me"));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'WebKitGTK 4.1 is missing. Source editing and preview remain available.',
        ),
        findsNothing,
      );
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getBool('linux.runtime.notice.disabled'), isTrue);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final restore = find.text('Restore notices');
      await tester.ensureVisible(restore);
      await tester.pumpAndSettle();
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(preferences.getBool('linux.runtime.notice.disabled'), isFalse);
    },
    variant: linux,
    skip: kIsWeb,
  );

  testWidgets(
    'basic runtime selection stays separate from text input',
    (tester) async {
      await SharedPreferences.getInstance().then(
        (preferences) =>
            preferences.setBool('math_drawing_mathematical_input', false),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          runtimeAvailable: false,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Basic preview').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Basic preview').first);
      await tester.pumpAndSettle();
      expect(
        LinuxWebKitRuntime.instance.preference,
        LinuxWebKitPreference.basic,
      );
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'math_drawing_mathematical_input',
        ),
        isFalse,
      );
    },
    variant: linux,
    skip: kIsWeb,
  );

  testWidgets(
    'ready runtime is not labeled in use in text input mode',
    (tester) async {
      await SharedPreferences.getInstance().then(
        (preferences) =>
            preferences.setBool('math_drawing_mathematical_input', false),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('visual_math/webkit'),
        (call) async => call.method == 'evaluate' ? 'true' : null,
      );
      runtime.debugLinuxWebKit = true;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          runtimeAvailable: true,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('text input is selected').evaluate().isNotEmpty ||
            find.textContaining('文本输入').evaluate().isNotEmpty,
        isTrue,
      );
    },
    variant: linux,
    skip: kIsWeb,
  );

  testWidgets(
    'open help dialog tracks runtime failure after a successful probe',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          runtimeAvailable: false,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Install help'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install help'));
      await tester.pumpAndSettle();
      expect(find.text('Full runtime unavailable'), findsOneWidget);

      runtime.debugLinuxWebKit = true;
      await tester.ensureVisible(find.text('Recheck runtime'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recheck runtime'));
      await tester.pumpAndSettle();
      expect(find.text('WebKitGTK 4.1 is available.'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      LinuxWebKitRuntime.instance.reportRuntimeFailure();
      await tester.pumpAndSettle();
      expect(find.text('Full runtime unavailable'), findsOneWidget);
      expect(find.text('WebKitGTK 4.1 is available.'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
    variant: linux,
    skip: kIsWeb,
  );

  testWidgets(
    'settings and help reuse the rechecked install guide',
    (tester) async {
      var aptAvailable = true;
      LinuxInstallGuide detector() => LinuxInstallGuide.fromOsRelease(
        'ID=debian',
        hasApt: aptAvailable,
        hasDnf: false,
        hasPacman: false,
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          linuxInstallGuideDetector: detector,
          runtimeAvailable: false,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Install help'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install help'));
      await tester.pumpAndSettle();
      expect(find.text('sudo apt install libwebkit2gtk-4.1-0'), findsOneWidget);

      final clipboardFinished = Completer<void>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) => call.method == 'Clipboard.setData'
            ? clipboardFinished.future
            : Future.value(null),
      );
      await tester.tap(find.byTooltip('Copy command'));
      await tester.pump();

      aptAvailable = false;
      await tester.ensureVisible(find.text('Recheck runtime'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recheck runtime'));
      await tester.pumpAndSettle();
      expect(find.text('sudo apt install libwebkit2gtk-4.1-0'), findsNothing);
      expect(
        find.textContaining('No verified command is available'),
        findsOneWidget,
      );
      clipboardFinished.complete();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('linux-command-copy-feedback')),
        findsNothing,
      );
      expect(find.byType(SnackBar), findsNothing);
    },
    variant: linux,
    skip: kIsWeb,
  );

  testWidgets(
    'help dialog stays scrollable on a narrow high-text display',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        await buildTestExampleApp(
          const MathDrawingStorage(),
          runtimeAvailable: false,
          runtimePreference: LinuxWebKitPreference.automatic,
        ),
      );
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Install help'),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install help'));
      await tester.pumpAndSettle();

      expect(find.text('sudo apt install libwebkit2gtk-4.1-0'), findsOneWidget);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      await tester.ensureVisible(find.byTooltip('Copy command'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Copy command'));
      await tester.pumpAndSettle();
      expect(find.text('Command copied.'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('linux-command-copy-feedback')),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Recheck runtime'));
      await tester.pumpAndSettle();
      expect(find.text('Recheck runtime'), findsOneWidget);
      expect(find.text('Copy release help link'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: linux,
    skip: kIsWeb,
  );
}
