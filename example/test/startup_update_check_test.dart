import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

  for (final pending in [false, true]) {
    testWidgets(
      'preview opt-out discards ${pending ? 'pending' : 'cached'} releases',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'visual_math_app_language': 'en',
          'visual_math_accept_preview_updates': true,
          if (!pending) 'visual_math_skipped_update_version': '99.0.0-beta',
        });
        final response = Completer<http.Response>();
        final preview = http.Response(
          '[{"tag_name":"v99.0.0-beta","prerelease":true,'
          '"html_url":"https://github.com/JohnXu22786/visual-math/releases/tag/v99.0.0-beta"}]',
          200,
        );
        if (!pending) response.complete(preview);
        var requested = false;
        await http.runWithClient(
          () => _pumpToShell(
            tester,
            VisualMathExampleApp(
              startupAudit: (_) async =>
                  const MathDrawingStoreAudit(documents: [], findings: []),
            ),
          ),
          () => MockClient((_) {
            requested = true;
            return response.future;
          }),
        );
        expect(requested, isTrue);
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationRail),
            matching: find.text('Settings'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        final toggle = find.text('Preview Updates');
        await tester.scrollUntilVisible(
          toggle,
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.ensureVisible(toggle);
        await tester.pump();
        final available = find.text('Version 99.0.0-beta is available');
        if (!pending) expect(available, findsOneWidget);
        await tester.tap(toggle);
        await tester.pump(const Duration(milliseconds: 300));
        if (pending) response.complete(preview);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Update available'), findsNothing);
        expect(available, findsNothing);
        expect(
          find.text('Current version v$visualMathVersion'),
          findsOneWidget,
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

    expect(checks, 2);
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
