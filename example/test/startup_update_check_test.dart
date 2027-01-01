import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart';
import 'package:visual_math_example/update_checker.dart';

GithubReleaseInfo _release(String version) => GithubReleaseInfo.parse({
  'tag_name': 'v$version',
  'html_url':
      'https://github.com/JohnXu22786/visual-math/releases/tag/v$version',
  'body': 'Release notes',
});

Future<void> _pumpToShell(WidgetTester tester, VisualMathExampleApp app) async {
  await tester.pumpWidget(app);
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 300));
}

const _previewKey = 'flutter.visual_math_accept_preview_updates';
const _previewLabel = 'Preview Updates';
const _checkLabel = 'Check for updates';

Finder _tile(String label) => find.widgetWithText(ListTile, label);
Finder _previewSwitch() =>
    find.descendant(of: _tile(_previewLabel), matching: find.byType(Switch));

Future<void> _settings(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text('Settings'),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _reveal(WidgetTester tester, String label) async {
  final scrollable = find.descendant(
    of: find.byType(ListView).hitTestable(),
    matching: find.byType(Scrollable),
  );
  expect(scrollable, findsOneWidget);
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pump();
  await tester.scrollUntilVisible(
    _tile(label),
    250,
    scrollable: scrollable,
    maxScrolls: 40,
  );
  await tester.ensureVisible(_tile(label));
  await tester.pump();
  expect(_tile(label).hitTestable(), findsOneWidget);
}

Future<void> _toggle(WidgetTester tester, {bool switchControl = false}) async {
  await _reveal(tester, _previewLabel);
  await tester.tap(switchControl ? _previewSwitch() : find.text(_previewLabel));
  await tester.pump();
  await tester.pump();
}

Future<void> _check(WidgetTester tester) async {
  await _reveal(tester, _checkLabel);
  expect(tester.widget<ListTile>(_tile(_checkLabel)).onTap, isNotNull);
  await tester.tap(find.text(_checkLabel));
  await tester.pump();
}

Future<void> _expectChecking(WidgetTester tester, bool checking) async {
  await _reveal(tester, _checkLabel);
  expect(
    tester.widget<ListTile>(_tile(_checkLabel)).onTap,
    checking ? isNull : isNotNull,
  );
  expect(
    find.descendant(
      of: _tile(_checkLabel),
      matching: find.byType(CircularProgressIndicator),
    ),
    checking ? findsOneWidget : findsNothing,
  );
}

http.Response _releaseListResponse({
  String stableVersion = visualMathVersion,
}) => http.Response(
  '[{"tag_name":"v$stableVersion","prerelease":false,'
  '"html_url":"https://github.com/JohnXu22786/visual-math/releases/tag/v$stableVersion"},'
  '{"tag_name":"v99.0.0-beta","prerelease":true,'
  '"html_url":"https://github.com/JohnXu22786/visual-math/releases/tag/v99.0.0-beta"}]',
  200,
);

class _PreviewStore extends InMemorySharedPreferencesStore {
  _PreviewStore(bool enabled, {String language = 'en'})
    : super.withData({
        'flutter.visual_math_app_language': language,
        _previewKey: enabled,
        'flutter.preview_control': 'unchanged',
      });

  final calls = <bool>[];
  final gates = <Completer<bool>>[];
  bool gateInitialRead = false;
  bool failReads = false;
  int reads = 0;
  final readGate = Completer<void>();

  @override
  Future<Map<String, Object>> getAll() async {
    if (failReads) throw StateError('Read failed');
    final snapshot = await super.getAll();
    if (++reads >= 3 && gateInitialRead) await readGate.future;
    return snapshot;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == _previewKey) {
      expect(valueType, 'Bool');
      calls.add(value as bool);
      final gate = Completer<bool>();
      gates.add(gate);
      if (!await gate.future) return false;
    }
    return super.setValue(valueType, key, value);
  }

  Future<Map<String, Object>> persisted() => super.getAll();
}

void _bindPreviewStore(_PreviewStore store) {
  final original = SharedPreferencesStorePlatform.instance;
  SharedPreferences.resetStatic();
  SharedPreferencesStorePlatform.instance = store;
  addTearDown(() {
    SharedPreferencesStorePlatform.instance = original;
    SharedPreferences.resetStatic();
  });
}

void main() {
  final previousWebViewPlatform = InAppWebViewPlatform.instance;
  InAppWebViewPlatform.instance = _NoopWebViewPlatform();
  tearDown(() {
    InAppWebViewPlatform.instance =
        previousWebViewPlatform ?? _NoopWebViewPlatform();
  });

  setUp(
    () => SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
    }),
  );

  for (final failed in [false, true]) {
    testWidgets(
      'background completion notice appears once after resume, failed=$failed',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final release = GithubReleaseInfo.parse({
          'tag_name': 'v99.0.0',
          'html_url':
              'https://github.com/JohnXu22786/visual-math/releases/tag/v99.0.0',
          'body': 'Release notes',
          'assets': [
            {
              'name': 'visual-math-linux-x64-release-v99.0.0.zip',
              'browser_download_url': 'https://github.com/JohnXu22786/visual-math/releases/download/v99.0.0/visual-math-linux-x64-release-v99.0.0.zip',
              'size': 1,
              'digest': 'sha256:${'0' * 64}',
            },
          ],
        });
        final download = _BackgroundDownload(release.assets.single);
        await _pumpToShell(
          tester,
          VisualMathExampleApp(
            startupAudit: (_) async =>
                const MathDrawingStoreAudit(documents: [], findings: []),
            releaseFetcher: () async => release,
            downloadFactory: (_) => download,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Download update'));
        await tester.pump();
        await tester.tap(find.text('Background download'));
        await tester.pumpAndSettle();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        download.finish(failed);
        await tester.pump();
        final action = find.text(failed ? 'Retry' : 'View');
        expect(action, findsNothing);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(action, findsOneWidget);
        expect(
          find.text(
            failed ? 'Update 99.0.0 download failed' : 'Update 99.0.0 is ready',
          ),
          findsOneWidget,
        );
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.text(failed ? 'Retry' : 'Open package'), findsOneWidget);
        await tester.tap(
          failed ? find.text('Later').last : find.text('Install later'),
        );
        await tester.pumpAndSettle();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(action, findsNothing);
        await _settings(tester);
        await _check(tester);
        await tester.pumpAndSettle();
        expect(find.text(failed ? 'Retry' : 'Open package'), findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets('cancelled foreground download never emits a completion notice', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final release = GithubReleaseInfo.parse({
      'tag_name': 'v99.0.0',
      'html_url':
          'https://github.com/JohnXu22786/visual-math/releases/tag/v99.0.0',
      'body': 'Release notes',
      'assets': [
        {
          'name': 'visual-math-linux-x64-release-v99.0.0.zip',
          'browser_download_url': 'https://github.com/JohnXu22786/visual-math/releases/download/v99.0.0/visual-math-linux-x64-release-v99.0.0.zip',
          'size': 1,
          'digest': 'sha256:${'0' * 64}',
        },
      ],
    });
    final download = _BackgroundDownload(release.assets.single);
    await _pumpToShell(
      tester,
      VisualMathExampleApp(
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        releaseFetcher: () async => release,
        downloadFactory: (_) => download,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download update'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(download.error, isNull);
    expect(download.localPath, isNull);
    expect(find.text('View'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'new release without a matching asset drops the previous package',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final releaseWithAsset = GithubReleaseInfo.parse({
        'tag_name': 'v99.0.0',
        'html_url':
            'https://github.com/JohnXu22786/visual-math/releases/tag/v99.0.0',
        'body': 'Release notes',
        'assets': [
          {
            'name': 'visual-math-linux-x64-release-v99.0.0.zip',
            'browser_download_url': 'https://github.com/JohnXu22786/visual-math/releases/download/v99.0.0/visual-math-linux-x64-release-v99.0.0.zip',
            'size': 1,
            'digest': 'sha256:${'0' * 64}',
          },
        ],
      });
      final releaseWithoutAsset = GithubReleaseInfo.parse({
        'tag_name': 'v99.1.0',
        'html_url':
            'https://github.com/JohnXu22786/visual-math/releases/tag/v99.1.0',
        'body': 'New release notes',
      });
      var calls = 0;
      await _pumpToShell(
        tester,
        VisualMathExampleApp(
          startupAudit: (_) async =>
              const MathDrawingStoreAudit(documents: [], findings: []),
          releaseFetcher: () async =>
              ++calls <= 2 ? releaseWithAsset : releaseWithoutAsset,
          downloadFactory: (_) =>
              _ReadyDownload(releaseWithAsset.assets.single),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download update'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install later'));
      await tester.pumpAndSettle();
      await _settings(tester);
      await _reveal(tester, _checkLabel);
      await tester.tap(find.byTooltip('Check again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Open package'), findsOneWidget);
      await tester.tap(find.text('Install later'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Check again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Open release page'), findsOneWidget);
      expect(find.text('Open package'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'refresh keeps an active background package attached to its release',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      GithubReleaseInfo release(String version) => GithubReleaseInfo.parse({
        'tag_name': 'v$version',
        'html_url':
            'https://github.com/JohnXu22786/visual-math/releases/tag/v$version',
        'body': 'Release notes',
        'assets': [
          {
            'name': 'visual-math-linux-x64-release-v$version.zip',
            'browser_download_url':
                'https://github.com/JohnXu22786/visual-math/releases/download/v$version/visual-math-linux-x64-release-v$version.zip',
            'size': 1,
            'digest': 'sha256:${'0' * 64}',
          },
        ],
      });
      final downloads = <_BackgroundDownload>[];
      var checks = 0;
      await _pumpToShell(
        tester,
        VisualMathExampleApp(
          startupAudit: (_) async =>
              const MathDrawingStoreAudit(documents: [], findings: []),
          releaseFetcher: () async =>
              ++checks == 1 ? release('99.0.0') : release('99.1.0'),
          downloadFactory: (asset) {
            final controller = _BackgroundDownload(asset);
            downloads.add(controller);
            return controller;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download update'));
      await tester.pump();
      await tester.tap(find.text('Background download'));
      await tester.pumpAndSettle();
      await _settings(tester);
      await _reveal(tester, _checkLabel);
      await tester.tap(find.byTooltip('Check again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(downloads, hasLength(1));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.textContaining('still in progress'), findsOneWidget);
      downloads.single.cancel();
      await tester.pump();
      expect(find.textContaining('still in progress'), findsNothing);
      expect(downloads, hasLength(1));
      expect(downloads.single.localPath, isNull);
      expect(find.text('View'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'reopening an active background download suppresses its later notice',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final release = GithubReleaseInfo.parse({
        'tag_name': 'v99.0.0',
        'html_url':
            'https://github.com/JohnXu22786/visual-math/releases/tag/v99.0.0',
        'body': 'Release notes',
        'assets': [
          {
            'name': 'visual-math-linux-x64-release-v99.0.0.zip',
            'browser_download_url': 'https://github.com/JohnXu22786/visual-math/releases/download/v99.0.0/visual-math-linux-x64-release-v99.0.0.zip',
            'size': 1,
            'digest': 'sha256:${'0' * 64}',
          },
        ],
      });
      late _BackgroundDownload download;
      await _pumpToShell(
        tester,
        VisualMathExampleApp(
          startupAudit: (_) async =>
              const MathDrawingStoreAudit(documents: [], findings: []),
          releaseFetcher: () async => release,
          downloadFactory: (asset) => download = _BackgroundDownload(asset),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download update'));
      await tester.pump();
      await tester.tap(find.text('Background download'));
      await tester.pumpAndSettle();
      await _settings(tester);
      await _reveal(tester, 'Preview Updates');
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _reveal(tester, _checkLabel);
      await tester.tap(find.text(_checkLabel));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Downloading update'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      download.finish(false);
      await tester.pumpAndSettle();
      expect(find.text('Update ready'), findsOneWidget);
      expect(find.text('Open package'), findsOneWidget);
      expect(find.text('View'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('cached preview opt-out clears badge and permits stable check', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'visual_math_accept_preview_updates': true,
      'visual_math_skipped_update_version': '99.0.0-beta',
    });
    var requests = 0;
    var stableRequests = 0;
    await http.runWithClient(
      () async {
        await _pumpToShell(
          tester,
          VisualMathExampleApp(
            startupAudit: (_) async =>
                const MathDrawingStoreAudit(documents: [], findings: []),
          ),
        );
        expect(requests, 1);
        await _settings(tester);
        await _reveal(tester, _checkLabel);
        expect(find.text('Update 99.0.0-beta available'), findsOneWidget);
        await _toggle(tester, switchControl: true);
        expect(tester.widget<Switch>(_previewSwitch()).value, isFalse);
        await _reveal(tester, _checkLabel);
        expect(find.text('Update 99.0.0-beta available'), findsNothing);
        expect(find.text('You are using the latest version.'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 300));
        expect(stableRequests, 1);
        expect(find.text('Update available'), findsNothing);
        expect(find.text('You are using the latest version.'), findsOneWidget);
      },
      () => MockClient((request) async {
        expect(request.url.path, endsWith('/releases'));
        requests++;
        if (requests > 1) stableRequests++;
        return _releaseListResponse();
      }),
    );
  });

  testWidgets('pending startup preview is discarded after opt-out', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'visual_math_accept_preview_updates': true,
    });
    final old = Completer<http.Response>();
    final stable = Completer<http.Response>();
    var previewRequests = 0;
    var stableRequests = 0;
    await http.runWithClient(
      () async {
        await _pumpToShell(
          tester,
          VisualMathExampleApp(
            startupAudit: (_) async =>
                const MathDrawingStoreAudit(documents: [], findings: []),
          ),
        );
        expect(previewRequests, 1);
        await _settings(tester);
        await _expectChecking(tester, true);
        await _toggle(tester);
        expect(stableRequests, 1);
        old.complete(_releaseListResponse());
        await tester.pump();
        await _expectChecking(tester, true);
        expect(find.text('Update available'), findsNothing);
        stable.complete(_releaseListResponse());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await _expectChecking(tester, false);
        expect(find.text('Update 99.0.0-beta available'), findsNothing);
        expect(find.text('You are using the latest version.'), findsOneWidget);
      },
      () => MockClient((request) {
        expect(request.url.path, endsWith('/releases'));
        if (++previewRequests == 1) return old.future;
        stableRequests++;
        return stable.future;
      }),
    );
  });

  for (final staleFirst in [true, false]) {
    for (final staleError in [true, false]) {
      testWidgets(
        'preview opt-out ignores stale ${staleError ? 'error' : 'release'} '
        '${staleFirst ? 'before' : 'after'} stable result',
        (tester) async {
          final old = Completer<http.Response>();
          final fresh = Completer<http.Response>();
          var stableCalls = 0;
          var previewCalls = 0;
          var totalCalls = 0;
          await http.runWithClient(
            () async {
              await _pumpToShell(
                tester,
                VisualMathExampleApp(
                  startupAudit: (_) async =>
                      const MathDrawingStoreAudit(documents: [], findings: []),
                ),
              );
              await _settings(tester);
              await _toggle(tester);
              expect(previewCalls, 1);
              await _expectChecking(tester, true);
              await _toggle(tester, switchControl: true);
              await _expectChecking(tester, true);
              expect(stableCalls, 2);
              void finishOld() {
                if (staleError) {
                  old.completeError(StateError('stale preview failed'));
                } else {
                  old.complete(_releaseListResponse());
                }
              }

              if (staleFirst) {
                finishOld();
                await tester.pump();
                await _expectChecking(tester, true);
              }
              fresh.complete(_releaseListResponse(stableVersion: '98.0.0'));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 300));
              expect(find.text('Update available'), findsOneWidget);
              if (!staleFirst) {
                finishOld();
                await tester.pump();
                expect(find.text('Update available'), findsOneWidget);
              }
              expect(find.text('99.0.0-beta'), findsNothing);
              expect(
                find.text(
                  'Could not check for updates. Please try again later.',
                ),
                findsNothing,
              );
              await tester.tap(find.text('Later'));
              await tester.pump(const Duration(milliseconds: 300));
              await _expectChecking(tester, false);
              expect(find.text('Update 98.0.0 available'), findsOneWidget);
              expect(find.text('Update 99.0.0-beta available'), findsNothing);
            },
            () => MockClient((request) {
              expect(request.url.path, endsWith('/releases'));
              if (totalCalls++ == 0) {
                stableCalls++;
                return Future.value(_releaseListResponse());
              }
              if (previewCalls == 0) {
                previewCalls++;
                return old.future;
              }
              stableCalls++;
              return fresh.future;
            }),
          );
        },
      );
    }
  }

  testWidgets('preview opt-in ignores stale stable response', (tester) async {
    final old = Completer<http.Response>();
    final preview = Completer<http.Response>();
    var requests = 0;
    var previewRequests = 0;
    await http.runWithClient(
      () async {
        await _pumpToShell(
          tester,
          VisualMathExampleApp(
            startupAudit: (_) async =>
                const MathDrawingStoreAudit(documents: [], findings: []),
          ),
        );
        await _settings(tester);
        await _toggle(tester);
        expect(previewRequests, 1);
        old.complete(_releaseListResponse(stableVersion: '98.0.0'));
        await tester.pump();
        await _expectChecking(tester, true);
        expect(find.text('Update available'), findsNothing);
        preview.complete(_releaseListResponse());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Update available'), findsOneWidget);
        await tester.tap(find.text('Later'));
        await tester.pump(const Duration(milliseconds: 300));
        await _expectChecking(tester, false);
        expect(find.text('Update 99.0.0-beta available'), findsOneWidget);
      },
      () => MockClient((request) {
        expect(request.url.path, endsWith('/releases'));
        if (requests++ == 0) return old.future;
        previewRequests++;
        return preview.future;
      }),
    );
  });

  testWidgets('preview writes serialize and rollback to confirmed value', (
    tester,
  ) async {
    final store = _PreviewStore(false);
    _bindPreviewStore(store);
    Future<void> open() async {
      await _pumpToShell(
        tester,
        VisualMathExampleApp(
          startupAudit: (_) async =>
              const MathDrawingStoreAudit(documents: [], findings: []),
          releaseFetcher: () async => _release(visualMathVersion),
        ),
      );
      await _settings(tester);
    }

    await open();
    await _toggle(tester);
    await _toggle(tester, switchControl: true);
    await _toggle(tester);
    expect(tester.widget<Switch>(_previewSwitch()).value, isTrue);
    expect(store.calls, [true]);
    store.gates[0].complete(false);
    await tester.pump();
    await tester.pump();
    expect(store.calls, [true, false]);
    expect(tester.widget<Switch>(_previewSwitch()).value, isTrue);
    store.gates[1].completeError(StateError('write failed'));
    await tester.pump();
    await tester.pump();
    expect(store.calls, [true, false, true]);
    expect(tester.widget<Switch>(_previewSwitch()).value, isTrue);
    expect((await store.persisted())[_previewKey], isFalse);
    store.gates[2].complete(true);
    await tester.pump();
    await tester.pump();
    expect((await store.persisted())[_previewKey], isTrue);
    expect(tester.widget<Switch>(_previewSwitch()).value, isTrue);

    await _toggle(tester);
    await _toggle(tester, switchControl: true);
    expect(store.calls, [true, false, true, false]);
    store.gates[3].complete(false);
    await tester.pump();
    await tester.pump();
    expect(store.calls, [true, false, true, false, true]);
    store.gates[4].completeError(StateError('write failed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<Switch>(_previewSwitch()).value, isTrue);
    expect((await store.persisted())[_previewKey], isTrue);
    expect((await store.persisted())['flutter.preview_control'], 'unchanged');
    expect(
      find.text('Could not save this setting. Please try again.'),
      findsOneWidget,
    );
    await _toggle(tester);
    expect(store.calls.last, isFalse);
    store.gates[5].complete(true);
    await tester.pump();
    await tester.pump();
    expect((await store.persisted())[_previewKey], isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    SharedPreferences.resetStatic();
    await open();
    await _reveal(tester, _previewLabel);
    expect(tester.widget<Switch>(_previewSwitch()).value, isFalse);
    expect(store.calls, [true, false, true, false, true, false]);
    expect((await store.persisted())['flutter.preview_control'], 'unchanged');
  });

  testWidgets('late initial preview read cannot overwrite new intent', (
    tester,
  ) async {
    final store = _PreviewStore(true)..gateInitialRead = true;
    _bindPreviewStore(store);
    await _pumpToShell(
      tester,
      VisualMathExampleApp(
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        releaseFetcher: () async => _release(visualMathVersion),
      ),
    );
    await _settings(tester);
    expect(store.reads, greaterThanOrEqualTo(3));
    await _toggle(tester);
    await _toggle(tester, switchControl: true);
    expect(tester.widget<Switch>(_previewSwitch()).value, isFalse);
    expect(store.calls, isEmpty);
    store.gateInitialRead = false;
    store.readGate.complete();
    await tester.pump();
    await tester.pump();
    expect(store.calls, [true]);
    expect(tester.widget<Switch>(_previewSwitch()).value, isFalse);
    store.gates[0].complete(true);
    await tester.pump();
    await tester.pump();
    expect(store.calls, [true, false]);
    store.gates[1].complete(false);
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Switch>(_previewSwitch()).value, isTrue);
    expect((await store.persisted())[_previewKey], isTrue);
    expect((await store.persisted())['flutter.preview_control'], 'unchanged');
    // A later successful change remains possible after the failed intent.
    await _toggle(tester);
    store.gates[2].complete(true);
    await tester.pump();
    await tester.pump();
    expect((await store.persisted())[_previewKey], isFalse);
    expect(tester.widget<Switch>(_previewSwitch()).value, isFalse);
  });

  testWidgets(
    'preview failure keeps confirmed value with Chinese feedback even if reload fails',
    (tester) async {
      final store = _PreviewStore(false, language: 'zh');
      _bindPreviewStore(store);
      await _pumpToShell(
        tester,
        VisualMathExampleApp(
          startupAudit: (_) async =>
              const MathDrawingStoreAudit(documents: [], findings: []),
          releaseFetcher: () async => _release(visualMathVersion),
        ),
      );
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('设置'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await _reveal(tester, '接收预览版');
      final toggle = find.descendant(
        of: _tile('接收预览版'),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<Switch>(toggle).value, isTrue);
      expect(store.calls, [true]);
      store.failReads = true;
      store.gates.single.complete(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect((await store.persisted())[_previewKey], isFalse);
      expect(find.text('无法保存此设置，请重试。'), findsOneWidget);
      store.failReads = false;
      await tester.tap(toggle);
      await tester.pump();
      expect(store.calls, [true, true]);
      store.gates[1].complete(true);
      await tester.pump();
      await tester.pump();
      expect((await store.persisted())[_previewKey], isTrue);
    },
  );

  for (final throws in [false, true]) {
    testWidgets(
      'fast preview waits for durable opt-in, then ${throws ? 'throw' : 'false'} rolls back',
      (tester) async {
        final store = _PreviewStore(false);
        _bindPreviewStore(store);
        var totalRequests = 0;
        var previewRequests = 0;
        await http.runWithClient(
          () async {
            await _pumpToShell(
              tester,
              VisualMathExampleApp(
                startupAudit: (_) async =>
                    const MathDrawingStoreAudit(documents: [], findings: []),
              ),
            );
            await _settings(tester);
            await _toggle(tester);
            expect(store.calls, [true]);
            expect(previewRequests, 1);
            await _expectChecking(tester, true);
            expect(find.text('Update available'), findsNothing);
            expect(find.text('Update 99.0.0-beta available'), findsNothing);
            expect((await store.persisted())[_previewKey], isFalse);

            if (throws) {
              store.gates[0].completeError(StateError('write failed'));
            } else {
              store.gates[0].complete(false);
            }
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            await _expectChecking(tester, false);
            expect(find.text('Update available'), findsNothing);
            expect(find.text('Update 99.0.0-beta available'), findsNothing);
            expect(
              find.text('Current version v$visualMathVersion'),
              findsOneWidget,
            );
            expect((await store.persisted())[_previewKey], isFalse);
            await _reveal(tester, _previewLabel);
            expect(tester.widget<Switch>(_previewSwitch()).value, isFalse);

            await _toggle(tester, switchControl: true);
            expect(store.calls, [true, true]);
            expect(previewRequests, 2);
            await _expectChecking(tester, true);
            expect(find.text('Update available'), findsNothing);
            store.gates[1].complete(true);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            expect((await store.persisted())[_previewKey], isTrue);
            expect(find.text('Update available'), findsOneWidget);
            await tester.tap(find.text('Later'));
            await tester.pump(const Duration(milliseconds: 300));
            await _expectChecking(tester, false);
            expect(find.text('Update 99.0.0-beta available'), findsOneWidget);
          },
          () => MockClient((request) async {
            expect(request.url.path, endsWith('/releases'));
            if (++totalRequests > 1) previewRequests++;
            return _releaseListResponse();
          }),
        );
      },
    );
  }

  testWidgets('checks once after startup and keeps the result across tabs', (
    tester,
  ) async {
    var checks = 0;
    await _pumpToShell(
      tester,
      VisualMathExampleApp(
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        releaseFetcher: () async {
          checks++;
          return _release('99.0.0');
        },
      ),
    );

    expect(find.text('Update available'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Settings'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(checks, 1);
  });

  testWidgets('latest version startup check is silent', (tester) async {
    var checks = 0;
    await _pumpToShell(
      tester,
      VisualMathExampleApp(
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        releaseFetcher: () async {
          checks++;
          return _release(visualMathVersion);
        },
      ),
    );

    expect(checks, 1);
    expect(find.text('Update available'), findsNothing);
    expect(find.text('You are using the latest version.'), findsNothing);
  });

  testWidgets(
    'startup check failure does not interrupt startup or show a message',
    (tester) async {
      await _pumpToShell(
        tester,
        VisualMathExampleApp(
          startupAudit: (_) async =>
              const MathDrawingStoreAudit(documents: [], findings: []),
          releaseFetcher: () async => throw StateError('offline'),
        ),
      );

      expect(find.byType(Scaffold), findsWidgets);
      expect(
        find.text('Could not check for updates. Please try again later.'),
        findsNothing,
      );
    },
  );

  testWidgets('manual checks cannot overlap the startup request', (
    tester,
  ) async {
    final pending = Completer<GithubReleaseInfo>();
    var checks = 0;
    await tester.pumpWidget(
      VisualMathExampleApp(
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        releaseFetcher: () {
          checks++;
          return checks == 1
              ? pending.future
              : Future.value(_release(visualMathVersion));
        },
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(checks, 1);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Settings'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(
      find.text('Check for updates'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Check for updates'));
    await tester.pump();
    final checkTile = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('Check for updates'),
        matching: find.byType(ListTile),
      ),
    );
    expect(checkTile.onTap, isNull);
    expect(checks, 1);

    pending.complete(_release(visualMathVersion));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Check for updates'));
    await tester.pump();
    expect(checks, 2);
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('startup does not offer a persistently skipped version', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'visual_math_skipped_update_version': '99.0.0',
    });
    await _pumpToShell(
      tester,
      VisualMathExampleApp(
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        releaseFetcher: () async => _release('99.0.0'),
      ),
    );

    expect(find.text('Update available'), findsNothing);
  });

  testWidgets('manual check can show a startup-skipped version', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'visual_math_skipped_update_version': '99.0.0',
    });
    var checks = 0;
    await _pumpToShell(
      tester,
      VisualMathExampleApp(
        startupAudit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        releaseFetcher: () async {
          checks++;
          return _release('99.0.0');
        },
      ),
    );
    expect(checks, 1);
    expect(find.text('Update available'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Settings'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(
      find.text('Check for updates'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Check for updates'));
    await tester.pump();
    await tester.tap(find.text('Check for updates'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(checks, 1);
    expect(find.text('Update available'), findsOneWidget);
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

class _BackgroundDownload extends UpdateDownloadController {
  _BackgroundDownload(super.asset);

  @override
  Future<void> download() async {
    downloading = true;
    notifyListeners();
  }

  @override
  void cancel() {
    downloading = false;
    notifyListeners();
  }

  void finish(bool failed) {
    downloading = false;
    if (failed) {
      error = 'failure';
    } else {
      localPath = '/verified';
    }
    notifyListeners();
  }
}

class _ReadyDownload extends UpdateDownloadController {
  _ReadyDownload(super.asset);

  @override
  Future<void> download() async {
    localPath = '/verified';
    notifyListeners();
  }
}
