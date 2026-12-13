import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
        expect(errors.single, contains('不可用'));
        expect(find.text(errors.single), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }, skip: kIsWeb);
  }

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
      expect(find.text('独立画布不可用，请安装 WebKitGTK 4.1'), findsOneWidget);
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
      expect(find.text(errors.single), findsOneWidget);
    }, variant: linux);

    testWidgets('process loss retires the live controller', (tester) async {
      final errors = <String>[];
      final key = GlobalKey<MathCanvasWebViewState>();
      var ready = false;
      await tester.pumpWidget(
        MaterialApp(
          home: MathCanvasWebView(
            key: key,
            onError: errors.add,
            onReady: () => ready = true,
          ),
        ),
      );
      await tester.pump();
      await event('loaded');
      await tester.pump();
      expect(ready, isTrue);
      await event('failed');
      await tester.pump();
      expect(find.text(errors.single), findsOneWidget);
      calls.clear();
      await key.currentState!.resetView();
      expect(calls, isEmpty);
    }, variant: linux);
  }, skip: kIsWeb);
}
