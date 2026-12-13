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
}
