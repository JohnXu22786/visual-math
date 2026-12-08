import 'package:flutter_test/flutter_test.dart';

void register() {
  test('IndexedDB absent-store check runs in browser tests only', () {
    markTestSkipped('IndexedDB is available only in browser tests.');
  });
}
