import 'dart:js_interop';

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:web/web.dart' as web;

void register() {
  test('an absent IndexedDB store remains absent after audit', () async {
    final before = await web.window.indexedDB.databases().toDart;
    if (before.toDart.any(
      (database) => database.name == 'visual_math_documents',
    )) {
      markTestSkipped(
        'The drawing database already exists in this browser context.',
      );
    }

    final result = await const MathDrawingStoreAuditor().audit();
    final after = await web.window.indexedDB.databases().toDart;

    expect(result.canContinue, isTrue);
    expect(result.documents, isEmpty);
    expect(
      after.toDart.any((database) => database.name == 'visual_math_documents'),
      isFalse,
    );
  });
}
