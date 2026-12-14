import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/widgets/linux_webkit_runtime_stub.dart'
    if (dart.library.io) 'package:visual_math/src/widgets/linux_webkit_runtime.dart'
    as runtime;
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/linux_installation.dart';
import 'package:visual_math_example/main.dart';

Future<VisualMathExampleApp> buildTestExampleApp(
  MathDrawingStorage documentStorage, {
  LinuxInstallGuide Function()? linuxInstallGuideDetector,
  bool runtimeAvailable = true,
  LinuxWebKitPreference runtimePreference = LinuxWebKitPreference.automatic,
}) async {
  if (!kIsWeb) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('visual_math/webkit'),
          (call) async => call.method == 'evaluate' ? 'true' : null,
        );
    runtime.debugLinuxWebKit = runtimeAvailable;
    LinuxWebKitRuntime.instance.refresh();
    await LinuxWebKitRuntime.instance.setPreference(runtimePreference);
  }
  return VisualMathExampleApp(
    documentStorage: documentStorage,
    linuxInstallGuideDetector:
        linuxInstallGuideDetector ??
        () => LinuxInstallGuide.fromOsRelease(
          'ID=debian',
          hasApt: true,
          hasDnf: false,
          hasPacman: false,
        ),
    startupAudit: (_) async =>
        const MathDrawingStoreAudit(documents: [], findings: []),
  );
}

Future<void> pumpStartupToWorkspace(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pumpAndSettle();
}
