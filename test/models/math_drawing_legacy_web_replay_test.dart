@TestOn('browser')
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_browser.dart';
import 'package:visual_math/src/models/math_drawing_storage_web.dart'
    as backend;

void main() {
  test('a cached legacy index cannot restore a renamed drawing', () async {
    final run = Random.secure().nextInt(1 << 31);
    final original = 'Old drawing $run';
    final renamed = 'Renamed drawing $run';
    const source = '{"opaque":900719925474099312345}';
    final index = {original: source};

    addTearDown(() async {
      await backend.deleteDocument(original);
      await backend.deleteDocument(renamed);
    });

    // The second tab has already read the same preference when the first tab
    // commits the migration and renames the drawing on another connection.
    final staleIndex = Map.of(index);
    Future<bool> isCurrent() async => true;
    await backend.migrateLegacyPreferenceDocuments(
      index,
      null,
      (pending, write, _) => write(pending),
      isCurrent: isCurrent,
    );
    expect(
      await backend.transferDocument(original, renamed, move: true),
      isTrue,
    );
    // LocalStorage may still report the old value after IndexedDB has
    // committed the rename.
    await backend.migrateLegacyPreferenceDocuments(
      staleIndex,
      null,
      (pending, write, _) => write(pending),
      isCurrent: isCurrent,
    );

    // An open tab from the previous release can still use the version 1
    // database and find exactly the drawing that was renamed.
    final olderConnection = await idbFactoryBrowser.open(
      'visual_math_documents',
      version: 1,
    );
    addTearDown(olderConnection.close);
    final read = olderConnection.transaction('drawings', idbModeReadOnly);
    expect(await read.objectStore('drawings').getObject(renamed), source);
    await read.completed;
    expect(await backend.loadDocumentSource(original), isNull);
    expect(await backend.loadDocumentSource(renamed), source);
    expect(await backend.listDocumentNames(), contains(renamed));
  });

  test('an interrupted import rolls back and can retry', () async {
    final run = Random.secure().nextInt(1 << 31);
    final name = 'Interrupted drawing $run';
    const source = '{"opaque":900719925474099312346}';
    final index = {name: source};

    addTearDown(() => backend.deleteDocument(name));

    await expectLater(
      backend.migrateLegacyPreferenceDocuments(index, null, (
        pending,
        write,
        _,
      ) async {
        await write(pending);
        throw StateError('Migration interrupted');
      }, isCurrent: () async => true),
      throwsStateError,
    );
    expect(await backend.loadDocumentSource(name), isNull);

    await backend.migrateLegacyPreferenceDocuments(
      index,
      null,
      (pending, write, _) => write(pending),
      isCurrent: () async => true,
    );
    expect(await backend.loadDocumentSource(name), source);
  });
}
