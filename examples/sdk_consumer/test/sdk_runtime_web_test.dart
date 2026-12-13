import 'package:flutter_test/flutter_test.dart';

import 'support/sdk_runtime_host.dart';

void main() {
  testWidgets('2D and 3D canvases update and recover in a browser', (
    tester,
  ) async {
    await exerciseSdkRuntime(tester);
  });
}
