import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/sdk_runtime_host.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('host updates, gestures, recovery, and remount work offline', (
    tester,
  ) async {
    await exerciseSdkRuntime(tester);
  });

  // The offline Linux CI runner installs WebKitGTK 4.1.
  testWidgets(
    'Linux WebKitGTK syncs formula edits and plot commands offline',
    exerciseLinuxWebKit,
    skip: !Platform.isLinux,
  );
}
