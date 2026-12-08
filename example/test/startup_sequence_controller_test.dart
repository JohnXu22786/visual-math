import 'package:flutter_test/flutter_test.dart';

import 'dart:async';

import 'package:visual_math/visual_math.dart';

import '../lib/startup_sequence_controller.dart';

void main() {
  test(
    'successful checks wait for the remaining minimum presentation time',
    () async {
      final waitGate = Completer<void>();
      final waitStarted = Completer<Duration>();
      final controller = StartupSequenceController(
        loadPreferences: () async {},
        audit: (_) async =>
            const MathDrawingStoreAudit(documents: [], findings: []),
        wait: (duration) {
          waitStarted.complete(duration);
          return waitGate.future;
        },
      );

      final startup = controller.run();
      final requestedWait = await waitStarted.future;

      expect(requestedWait, greaterThan(Duration.zero));
      expect(
        requestedWait,
        lessThanOrEqualTo(const Duration(milliseconds: 1500)),
      );
      expect(controller.state.phase, StartupSequencePhase.completionPending);
      expect(controller.state.audit, isNotNull);
      expect(controller.state.canEnterShell, isFalse);

      waitGate.complete();
      await startup;
      expect(controller.state.phase, StartupSequencePhase.ready);
      expect(controller.state.canEnterShell, isTrue);
      controller.dispose();
    },
  );

  test('concurrent run requests are ignored', () async {
    final preferencesGate = Completer<void>();
    var preferencesCalls = 0;
    var auditCalls = 0;
    final controller = StartupSequenceController(
      loadPreferences: () {
        preferencesCalls++;
        return preferencesGate.future;
      },
      audit: (_) async {
        auditCalls++;
        return const MathDrawingStoreAudit(documents: [], findings: []);
      },
      minimumPresentationDuration: Duration.zero,
    );
    final first = controller.run();
    await controller.run();
    expect(preferencesCalls, 1);
    preferencesGate.complete();
    await first;
    expect(auditCalls, 1);
    controller.dispose();
  });

  test(
    'loads preferences before audit and preserves ordered progress',
    () async {
      final order = <String>[];
      final progress = <MathDrawingStoreAuditProgress>[];
      final controller = StartupSequenceController(
        loadPreferences: () async => order.add('preferences'),
        audit: (onProgress) async {
          order.add('audit');
          onProgress(
            const MathDrawingStoreAuditProgress(
              completedDocuments: 1,
              totalDocuments: 2,
            ),
          );
          return const MathDrawingStoreAudit(documents: [], findings: []);
        },
        minimumPresentationDuration: Duration.zero,
      );
      controller.addListener(() {
        if (controller.state.totalDocuments > 0)
          progress.add(
            MathDrawingStoreAuditProgress(
              completedDocuments: controller.state.completedDocuments,
              totalDocuments: controller.state.totalDocuments,
            ),
          );
      });
      await controller.run();
      expect(order, ['preferences', 'audit']);
      expect(progress.single.completedDocuments, 1);
      expect(controller.state.canEnterShell, isTrue);
      expect(controller.state.phase, StartupSequencePhase.ready);
      controller.dispose();
    },
  );

  test(
    'blocking store findings prevent shell entry; document warnings do not',
    () async {
      final blocked = StartupSequenceController(
        loadPreferences: () async {},
        audit: (_) async => const MathDrawingStoreAudit(
          documents: [],
          findings: [
            DrawingAuditFinding(
              'store_unavailable',
              'unavailable',
              DrawingAuditSeverity.blocking,
            ),
          ],
        ),
      );
      await blocked.run();
      expect(blocked.state.canEnterShell, isFalse);
      final warning = StartupSequenceController(
        loadPreferences: () async {},
        audit: (_) async => const MathDrawingStoreAudit(
          documents: [DrawingDocumentAudit(name: 'broken', isValid: false)],
          findings: [],
        ),
        minimumPresentationDuration: Duration.zero,
      );
      await warning.run();
      expect(warning.state.canEnterShell, isTrue);
      expect(warning.state.audit!.documents.single.isValid, isFalse);
      blocked.dispose();
      warning.dispose();
    },
  );
}
