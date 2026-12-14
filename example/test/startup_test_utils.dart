import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/linux_installation.dart';
import 'package:visual_math_example/main.dart';

VisualMathExampleApp buildTestExampleApp(
  MathDrawingStorage documentStorage, {
  LinuxInstallGuide Function()? linuxInstallGuideDetector,
}) => VisualMathExampleApp(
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

Future<void> pumpStartupToWorkspace(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pumpAndSettle();
}
