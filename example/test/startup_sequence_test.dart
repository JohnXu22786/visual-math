import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';

import '../lib/main.dart';
import '../lib/startup_sequence_controller.dart';
import '../lib/update_checker.dart';

GithubReleaseInfo _currentRelease() => GithubReleaseInfo.parse({
  'tag_name': 'v$visualMathVersion',
  'html_url': 'https://github.com/JohnXu22786/visual-math/releases',
  'body': '',
});

void _prepareWorkspace() {
  final previous = InAppWebViewPlatform.instance;
  InAppWebViewPlatform.instance = _StartupNoopWebViewPlatform();
  addTearDown(() {
    InAppWebViewPlatform.instance = previous ?? _StartupNoopWebViewPlatform();
  });
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('startup page remains until audit completes', (tester) async {
    final result = Completer<MathDrawingStoreAudit>();
    await tester.pumpWidget(
      VisualMathExampleApp(startupAudit: (_) => result.future),
    );
    await tester.pump();
    expect(find.byType(VisualMathStartupPage), findsOneWidget);
    expect(find.text('主页'), findsNothing);
    expect(find.text('偏好设置'), findsOneWidget);
    expect(
      tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration,
      const Duration(milliseconds: 240),
    );
    expect(result.isCompleted, isFalse);
  });

  testWidgets('startup progress reflects completed audit document counts', (
    tester,
  ) async {
    final result = Completer<MathDrawingStoreAudit>();
    await tester.pumpWidget(
      VisualMathExampleApp(
        startupAudit: (onProgress) {
          onProgress(
            const MathDrawingStoreAuditProgress(
              completedDocuments: 1,
              totalDocuments: 2,
            ),
          );
          return result.future;
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, 0.5);
    expect(find.text('1/2'), findsOneWidget);
  });

  for (final total in [0, 2]) {
    testWidgets('startup stays at 100% after checking $total drawings', (
      tester,
    ) async {
      _prepareWorkspace();
      final isEnglish = total > 0;
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': isEnglish ? 'en' : 'zh',
      });
      final result = Completer<MathDrawingStoreAudit>();
      var auditCalls = 0;
      await tester.pumpWidget(
        VisualMathExampleApp(
          releaseFetcher: () async => _currentRelease(),
          startupAudit: (onProgress) {
            auditCalls++;
            onProgress(
              MathDrawingStoreAuditProgress(
                completedDocuments: total == 0 ? 0 : 1,
                totalDocuments: total,
              ),
            );
            return result.future;
          },
        ),
      );
      await tester.pump();
      await tester.pump();
      double? progress() => tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value;
      expect(progress(), total == 0 ? isNull : 0.5);
      expect(find.text('100%'), findsNothing);
      expect(find.text('1/2'), total == 0 ? findsNothing : findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-shell')), findsNothing);
      expect(auditCalls, 1);

      result.complete(
        MathDrawingStoreAudit(
          documents: total == 0
              ? const []
              : const [
                  DrawingDocumentAudit(name: 'valid', isValid: true),
                  DrawingDocumentAudit(name: 'warning', isValid: false),
                ],
          findings: const [],
        ),
      );
      await tester.pump();
      for (var frame = 0; frame < 2; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text(isEnglish ? 'Ready' : '准备完成'), findsOneWidget);
        expect(find.text('100%'), findsOneWidget);
        expect(progress(), 1.0);
        expect(
          find.text('$total/$total'),
          total == 0 ? findsNothing : findsOneWidget,
        );
        expect(find.byKey(const ValueKey('workspace-shell')), findsNothing);
      }
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(VisualMathStartupPage), findsNothing);
      expect(find.byKey(const ValueKey('workspace-shell')), findsOneWidget);
      if (isEnglish) {
        expect(
          find.text(
            '1 saved drawing(s) could not be verified. Other drawings remain available.',
          ),
          findsOneWidget,
        );
      }
      expect(auditCalls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('failed and thrown audits never show completed progress', (
    tester,
  ) async {
    _prepareWorkspace();
    var calls = 0;
    await tester.pumpWidget(
      VisualMathExampleApp(
        releaseFetcher: () async => _currentRelease(),
        startupAudit: (onProgress) async {
          calls++;
          onProgress(
            const MathDrawingStoreAuditProgress(
              completedDocuments: 1,
              totalDocuments: 2,
            ),
          );
          if (calls == 2) throw StateError('audit failed');
          return calls == 1
              ? const MathDrawingStoreAudit(
                  documents: [],
                  findings: [
                    DrawingAuditFinding(
                      'store_unavailable',
                      'unavailable',
                      DrawingAuditSeverity.blocking,
                    ),
                  ],
                )
              : const MathDrawingStoreAudit(
                  documents: [
                    DrawingDocumentAudit(name: 'first', isValid: true),
                    DrawingDocumentAudit(name: 'second', isValid: true),
                  ],
                  findings: [],
                );
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    for (var attempt = 1; attempt <= 2; attempt++) {
      expect(calls, attempt);
      expect(find.text('100%'), findsNothing);
      expect(find.byKey(const ValueKey('workspace-shell')), findsNothing);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      await tester.tap(find.text('重试检查'));
      await tester.pump();
      await tester.pump();
    }
    expect(calls, 3);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(VisualMathStartupPage), findsNothing);
    expect(find.byKey(const ValueKey('workspace-shell')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'completed audit does not introduce another presentation delay',
    () async {
      final waits = <Duration>[];
      final controller = StartupSequenceController(
        loadPreferences: () async {},
        audit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        minimumPresentationDuration: Duration.zero,
        wait: (duration) async {
          waits.add(duration);
        },
      );
      await controller.run();
      expect(waits, isEmpty);
      expect(controller.state.canEnterShell, isTrue);
      controller.dispose();
    },
  );

  test('successful audit only waits once for remaining presentation', () async {
    final waitGate = Completer<void>();
    final waitStarted = Completer<Duration>();
    final controller = StartupSequenceController(
      loadPreferences: () async {},
      audit: (onProgress) async {
        onProgress(
          const MathDrawingStoreAuditProgress(
            completedDocuments: 1,
            totalDocuments: 2,
          ),
        );
        return const MathDrawingStoreAudit(
          documents: [
            DrawingDocumentAudit(name: 'first', isValid: true),
            DrawingDocumentAudit(name: 'second', isValid: true),
          ],
          findings: [],
        );
      },
      wait: (duration) {
        waitStarted.complete(duration);
        return waitGate.future;
      },
    );
    final startup = controller.run();
    final requested = await waitStarted.future;
    expect(requested, greaterThan(Duration.zero));
    expect(requested, lessThanOrEqualTo(const Duration(milliseconds: 1500)));
    expect(controller.state.phase, StartupSequencePhase.completionPending);
    expect(controller.state.progress, 1.0);
    expect(controller.state.completedDocuments, 2);
    expect(controller.state.totalDocuments, 2);
    expect(controller.state.canEnterShell, isFalse);
    await controller.run();
    waitGate.complete();
    await startup;
    expect(controller.state.canEnterShell, isTrue);
    controller.dispose();
  });

  testWidgets('saved English preference changes startup labels', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 'en',
      'math_drawing_mathematical_input': false,
    });
    await tester.pumpWidget(
      VisualMathExampleApp(
        startupAudit: (_) => Completer<MathDrawingStoreAudit>().future,
      ),
    );
    await tester.pump();
    expect(find.text('Preferences'), findsOneWidget);
    expect(find.text('偏好设置'), findsNothing);
  });

  testWidgets('saved English preference prevents Chinese first-frame labels', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'visual_math_app_language': 'en'});
    await tester.pumpWidget(
      VisualMathExampleApp(
        startupAudit: (_) => Completer<MathDrawingStoreAudit>().future,
      ),
    );

    expect(find.text('偏好设置'), findsNothing);
    await tester.pump();
    expect(find.text('Preferences'), findsOneWidget);
    expect(find.text('偏好设置'), findsNothing);
  });

  testWidgets('third-party licenses follow app language, not device locale', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'visual_math_app_language': 'en'});
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      VisualMathExampleApp(
        startupAudit: (_) => Completer<MathDrawingStoreAudit>().future,
      ),
    );
    await tester.pump();
    final exampleApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(exampleApp.locale, const Locale('en'));

    await tester.pumpWidget(
      MaterialApp(
        locale: exampleApp.locale,
        supportedLocales: exampleApp.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showLicensePage(
                context: context,
                applicationName: 'Visual Math',
              ),
              child: const Text('Third-party licenses'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Third-party licenses'));
    await tester.pumpAndSettle();

    final licensesTitle = find.text('Licenses');
    expect(licensesTitle, findsOneWidget);
    expect(
      Localizations.localeOf(tester.element(licensesTitle)),
      const Locale('en'),
    );
  });

  testWidgets('invalid preference types fall back without blocking audit', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'visual_math_app_language': 42,
      'visual_math_app_theme': true,
    });
    var auditCalls = 0;
    await tester.pumpWidget(
      VisualMathExampleApp(
        startupAudit: (_) {
          auditCalls++;
          return Completer<MathDrawingStoreAudit>().future;
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('偏好设置'), findsOneWidget);
    expect(auditCalls, 1);
    expect(find.text('重试检查'), findsNothing);
  });

  testWidgets('blocking audit stays on page and retry reruns read-only audit', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      VisualMathExampleApp(
        startupAudit: (_) async {
          calls++;
          if (calls == 1) {
            return const MathDrawingStoreAudit(
              documents: [],
              findings: [
                DrawingAuditFinding(
                  'store_unavailable',
                  'unavailable',
                  DrawingAuditSeverity.blocking,
                ),
              ],
            );
          }
          return const MathDrawingStoreAudit(
            documents: [],
            findings: [
              DrawingAuditFinding(
                'store_unavailable',
                'unavailable',
                DrawingAuditSeverity.blocking,
              ),
            ],
          );
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('主页'), findsNothing);
    expect(find.text('重试检查'), findsOneWidget);
    await tester.tap(find.text('重试检查'));
    await tester.pump();
    await tester.pump();
    expect(calls, 2);
    expect(find.byType(VisualMathStartupPage), findsOneWidget);
  });
}

class _StartupNoopWebViewPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _StartupNoopWebView(params);
}

class _StartupNoopWebView extends PlatformInAppWebViewWidget {
  _StartupNoopWebView(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;

  @override
  void dispose() {}
}
