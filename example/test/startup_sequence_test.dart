import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';

import '../lib/main.dart';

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
      await tester.pumpWidget(
        VisualMathExampleApp(
          startupAudit: (onProgress) async {
            onProgress(
              MathDrawingStoreAuditProgress(
                completedDocuments: total,
                totalDocuments: total,
              ),
            );
            return const MathDrawingStoreAudit(documents: [], findings: []);
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('准备完成'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        1.0,
      );
      expect(
        find.text('$total/$total'),
        total == 0 ? findsNothing : findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1500));
    });
  }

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
