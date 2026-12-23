import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:visual_math/src/widgets/linux_webkit_runtime_stub.dart'
    if (dart.library.io) 'package:visual_math/src/widgets/linux_webkit_runtime.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  group('Linux WebKit runtime manager', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      debugLinuxWebKit = true;
      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.automatic,
      );
      LinuxWebKitRuntime.instance.refresh();
    });

    tearDown(() async {
      debugLinuxWebKit = null;
      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.automatic,
      );
      LinuxWebKitRuntime.instance.refresh();
    });

    test(
      'basic preference disables the embedded engine and persists',
      () async {
        final runtime = LinuxWebKitRuntime.instance;
        expect(runtime.canUseEmbedded, isTrue);

        await runtime.setPreference(LinuxWebKitPreference.basic);

        expect(runtime.preference, LinuxWebKitPreference.basic);
        expect(runtime.canUseEmbedded, isFalse);
        expect(
          (await SharedPreferences.getInstance()).getString(
            'linux.webview.preference',
          ),
          'basic',
        );
      },
    );

    test('runtime failure disables use until a successful recheck', () {
      final runtime = LinuxWebKitRuntime.instance;

      runtime.reportRuntimeFailure();

      expect(runtime.status, LinuxWebKitStatus.runtimeFailure);
      expect(runtime.canUseEmbedded, isFalse);
      runtime.refresh();
      expect(runtime.status, LinuxWebKitStatus.ready);
      expect(runtime.canUseEmbedded, isTrue);
    });
  }, skip: kIsWeb);

  for (final platform in [TargetPlatform.linux, TargetPlatform.fuchsia]) {
    testWidgets('$platform without a host reports unavailable once', (
      tester,
    ) async {
      if (platform == TargetPlatform.linux) {
        SharedPreferences.setMockInitialValues({});
        debugLinuxWebKit = false;
        await LinuxWebKitRuntime.instance.setPreference(
          LinuxWebKitPreference.automatic,
        );
        LinuxWebKitRuntime.instance.refresh();
        addTearDown(() {
          debugLinuxWebKit = null;
          LinuxWebKitRuntime.instance.refresh();
        });
      }
      debugDefaultTargetPlatformOverride = platform;
      try {
        final errors = <String>[];
        Widget app(bool show) => MaterialApp(
          home: MathCanvasWebView(
            initialShowWebView: show,
            onError: errors.add,
          ),
        );
        expect(MathFormulaField.supported, isFalse);
        await tester.pumpWidget(app(false));
        expect(errors, isEmpty);
        await tester.pumpWidget(app(true));
        await tester.pumpWidget(app(true));
        expect(errors.single, contains('standalone canvas is unavailable'));
        expect(find.text(errors.single), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }, skip: kIsWeb);
  }

  testWidgets('drawing page mode survives Linux runtime preference changes', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    SharedPreferences.setMockInitialValues({
      'math_drawing_mathematical_input': true,
    });
    debugLinuxWebKit = false;
    await LinuxWebKitRuntime.instance.setPreference(
      LinuxWebKitPreference.automatic,
    );
    LinuxWebKitRuntime.instance.refresh();
    final key = GlobalKey<MathDrawingPageState>();
    await tester.pumpWidget(MaterialApp(home: MathDrawingPage(key: key)));
    await tester.pump();

    MathFormulaField formulaField() =>
        tester.widget<MathFormulaField>(find.byType(MathFormulaField).first);

    expect(formulaField().mathematical, isTrue);
    debugLinuxWebKit = true;
    LinuxWebKitRuntime.instance.refresh();
    await tester.pump();
    await LinuxWebKitRuntime.instance.setPreference(
      LinuxWebKitPreference.basic,
    );
    await tester.pump();
    expect(formulaField().mathematical, isTrue);
    await LinuxWebKitRuntime.instance.setPreference(
      LinuxWebKitPreference.automatic,
    );
    await tester.pump();
    expect(formulaField().mathematical, isTrue);
    expect(find.byType(MathDrawingPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugLinuxWebKit = null;
    debugDefaultTargetPlatformOverride = null;
  }, skip: kIsWeb);

  group('Linux host lifecycle', () {
    const channel = MethodChannel('visual_math/webkit');
    final calls = <MethodCall>[];
    late TestDefaultBinaryMessenger messenger;
    late int id;
    Future<void> event(String type, [String? payload]) async {
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(type, [id, ?payload]),
        ),
        (_) {},
      );
    }

    setUp(() {
      debugLinuxWebKit = true;
      LinuxWebKitRuntime.instance.refresh();
      messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        id = call.arguments.first as int;
        return call.method == 'evaluate' ? 'true' : null;
      });
    });
    tearDown(() {
      debugLinuxWebKit = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    final linux = TargetPlatformVariant.only(TargetPlatform.linux);
    testWidgets('retained tab hides and restores the same native view', (
      tester,
    ) async {
      Widget host(int index) => MaterialApp(
        home: IndexedStack(
          index: index,
          children: const [MathCanvasWebView(), SizedBox()],
        ),
      );
      await tester.pumpWidget(host(0));
      await tester.pump();
      expect(calls.last.method, 'bounds');
      await tester.pumpWidget(host(1));
      expect(calls.last.method, 'hide');
      await tester.pumpWidget(host(0));
      expect(calls.last.method, 'bounds');
      expect(calls.where((call) => call.method == 'create'), hasLength(1));
    }, variant: linux);

    testWidgets('standalone canvas opens hostless runtime help by default', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(() => debugLinuxWebKit = null);
      SharedPreferences.setMockInitialValues({});
      debugLinuxWebKit = false;
      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.automatic,
      );
      LinuxWebKitRuntime.instance.refresh();
      await tester.pumpWidget(const MaterialApp(home: MathCanvasWebView()));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.text('Linux runtime help').evaluate().isNotEmpty ||
            find.text('Linux 运行环境帮助').evaluate().isNotEmpty,
        isTrue,
      );
      await tester.tap(
        find.text('Linux runtime help').evaluate().isNotEmpty
            ? find.text('Linux runtime help')
            : find.text('Linux 运行环境帮助'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text('Recheck runtime').evaluate().isNotEmpty ||
            find.text('重新检测').evaluate().isNotEmpty,
        isTrue,
      );
    }, variant: linux);

    testWidgets('basic mode help offers Automatic when WebKit is ready', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(() => debugLinuxWebKit = null);
      SharedPreferences.setMockInitialValues({});
      debugLinuxWebKit = true;
      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.basic,
      );
      LinuxWebKitRuntime.instance.refresh();
      await tester.pumpWidget(const MaterialApp(home: MathCanvasWebView()));
      await tester.pump(const Duration(milliseconds: 200));
      final help = find.text('Linux runtime help');
      expect(help, findsOneWidget);
      await tester.tap(help);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Basic preview disables the standalone canvas'),
        findsOneWidget,
      );
      await tester.tap(find.text('Use Automatic'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        LinuxWebKitRuntime.instance.preference,
        LinuxWebKitPreference.automatic,
      );
    }, variant: linux);

    testWidgets('runtime mode changes retire and recreate the canvas', (
      tester,
    ) async {
      await tester.pumpWidget(MaterialApp(home: MathCanvasWebView()));
      await tester.pump();
      expect(calls.where((call) => call.method == 'create'), hasLength(1));

      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.basic,
      );
      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.automatic,
      );
      await tester.pump();
      expect(calls.where((call) => call.method == 'create'), hasLength(2));

      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.basic,
      );
      await tester.pump();
      expect(
        find.textContaining('standalone canvas').evaluate().isNotEmpty ||
            find.textContaining('独立画布').evaluate().isNotEmpty,
        isTrue,
      );
      expect(calls.where((call) => call.method == 'dispose'), hasLength(2));

      await LinuxWebKitRuntime.instance.setPreference(
        LinuxWebKitPreference.automatic,
      );
      await tester.pump();
      expect(calls.where((call) => call.method == 'create'), hasLength(3));
    }, variant: linux);

    testWidgets('syntax warning temporarily hides the native editor', (
      tester,
    ) async {
      final source = TextEditingController(text: 'x');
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
              label: 'test',
            ),
          ),
        ),
      );
      await tester.pump();
      await event('message', '{"type":"ready","revision":-1}');
      await tester.pump();
      expect(calls.last.method, 'bounds');
      await event('message', '{"revision":0,"errors":["unsupported"]}');
      await tester.pump();
      expect(calls.last.method, 'hide');
      await event('message', '{"revision":0,"errors":[]}');
      await tester.pump();
      expect(calls.last.method, 'bounds');
      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
    }, variant: linux);

    testWidgets('creation failure reports unavailable and removes spinner', (
      tester,
    ) async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'create')
          throw PlatformException(code: 'unavailable');
        return null;
      });
      final errors = <String>[];
      await tester.pumpWidget(
        MaterialApp(home: MathCanvasWebView(onError: errors.add)),
      );
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining(errors.single), findsOneWidget);
    }, variant: linux);

    testWidgets('process loss retires the live controller', (tester) async {
      final errors = <String>[];
      final key = GlobalKey<MathCanvasWebViewState>();
      var ready = false;
      Widget app(String language) => MaterialApp(
        locale: Locale(language),
        supportedLocales: const [Locale('en'), Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MathCanvasWebView(
          key: key,
          onError: errors.add,
          onReady: () => ready = true,
        ),
      );
      await tester.pumpWidget(app('en'));
      await tester.pump();
      await event('loaded');
      await tester.pump();
      expect(ready, isTrue);
      await event('failed');
      await event('failed'); // The host reports this generation only once.
      await tester.pump();
      final error = errors.single;
      expect(error, contains('WebKitGTK is unavailable'));
      expect(find.text(error), findsOneWidget);
      await tester.pumpWidget(app('zh'));
      expect(find.text('独立画布不可用：WebKitGTK 不可用'), findsOneWidget);
      expect(find.text('Linux 运行环境帮助'), findsOneWidget);
      await tester.pumpWidget(app('en'));
      expect(find.text(error), findsOneWidget);
      expect(errors, [error]);
      calls.clear();
      await key.currentState!.resetView();
      expect(calls, isEmpty);
    }, variant: linux);
  }, skip: kIsWeb);
}
