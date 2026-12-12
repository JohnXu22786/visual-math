import 'dart:convert';
import 'dart:js_interop';

import 'package:crypto/crypto.dart';
import 'package:idb_shim/idb_browser.dart';
import 'package:web/web.dart' as web;

import 'math_drawing_document.dart';
import 'math_drawing_legacy_preferences.dart';
import 'math_drawing_storage_error.dart';

const _databaseName = 'visual_math_documents';
const _storeName = 'drawings';
const _legacyImportsStore = 'imports';

@JS('navigator.locks')
external web.LockManager? get _locks;

Future<LegacyPreferenceSnapshot> readLegacyPreference(String key) =>
    readCachedLegacyPreference(key);

Future<bool> hasPendingLegacyPreferenceDocuments(
  Map<String, String> documents,
  String? desktopKey,
) async => true;

Future<Map<String, String>?> migrateLegacyPreferenceDocuments(
  Map<String, String> documents,
  String? desktopKey,
  LegacyPreferenceMigration migrate, {
  required Future<bool> Function() isCurrent,
}) async {
  if (documents.isEmpty) return {};
  Database? drawingDatabase;
  Database? state;
  try {
    // Open both connections before taking the migration lock. Opening a
    // drawing connection can wait, and must not leave a delayed write behind.
    drawingDatabase = await _open();
    // Keep the drawing database at version 1 so tabs running the previous
    // release can still use it.
    state = await idbFactoryBrowser.open(
      'visual_math_legacy_preference_imports',
      version: 1,
      onUpgradeNeeded: (event) =>
          event.database.createObjectStore(_legacyImportsStore),
    );
    final transaction = state.transaction(
      _legacyImportsStore,
      idbModeReadWrite,
    );
    final completed = transaction.completed;
    completed.ignore();
    final receipts = transaction.objectStore(_legacyImportsStore);
    final pending = <String, String>{};
    final receiptKeys = <String, String>{};
    for (final entry in documents.entries) {
      final key = sha256
          .convert(utf8.encode(jsonEncode([entry.key, entry.value])))
          .toString();
      if (await receipts.getObject(key) != null) continue;
      pending[entry.key] = entry.value;
      receiptKeys[entry.key] = key;
    }

    Map<String, String> remaining = {};
    if (pending.isNotEmpty &&
        await _whileHoldingMigrationLock(receipts, isCurrent())) {
      final drawingTransaction = drawingDatabase.transaction(
        _storeName,
        idbModeReadWrite,
      );
      try {
        remaining = await _whileHoldingMigrationLock(
          receipts,
          _migratePendingLegacyDocuments(drawingTransaction, pending, migrate),
        );
      } catch (_) {
        _abortMigrationTransaction(drawingTransaction);
        rethrow;
      }
      // The drawings are committed. Record their import before a waiting
      // peer can run migration or this tab can rename or delete them.
      for (final entry in receiptKeys.entries) {
        if (!remaining.containsKey(entry.key)) {
          await receipts.put(true, entry.value);
        }
      }
    }
    await completed;
    return remaining;
  } on DatabaseError catch (error, stack) {
    Error.throwWithStackTrace(
      LegacyPreferenceMigrationUnavailable(error),
      stack,
    );
  } finally {
    state?.close();
    drawingDatabase?.close();
  }
}

Future<T> _whileHoldingMigrationLock<T>(
  ObjectStore receipts,
  Future<T> operation,
) async {
  // IndexedDB would commit this lock transaction between the requests made
  // to the separate drawing database. Keep a request queued until it settles.
  var settled = false;
  final result = operation.whenComplete(() => settled = true);
  result.ignore();
  while (!settled) {
    await receipts.getObject('');
  }
  return result;
}

Future<Map<String, String>> _migratePendingLegacyDocuments(
  Transaction transaction,
  Map<String, String> documents,
  LegacyPreferenceMigration migrate,
) async {
  final completed = transaction.completed;
  completed.ignore();
  final store = transaction.objectStore(_storeName);
  final Map<String, String> remaining;
  try {
    remaining = await migrate(
      documents,
      (batch, [_]) => _importLegacyDocuments(store, batch),
      (name, _) => store.getObject(name),
    );
  } catch (_) {
    _abortMigrationTransaction(transaction);
    rethrow;
  }
  await completed;
  return remaining;
}

void _abortMigrationTransaction(Transaction transaction) {
  try {
    transaction.abort();
  } on DatabaseError {
    // A failed request may already have ended the transaction.
  }
}

Future<void> withLegacyPreferencesLock(Future<void> Function() migrate) async {
  final locks = _locks;
  if (locks == null) return migrate();
  Future<void>? work;
  await locks
      .request(
        'visual-math-legacy-drawing-preferences',
        ((web.Lock _) {
          final migration = migrate();
          work = migration;
          return migration
              .then<JSAny?>(
                (_) => null,
                onError: (Object _, StackTrace _) => null,
              )
              .toJS;
        }).toJS,
      )
      .toDart;
  // Read the original Dart error after the JavaScript lock is released.
  await work;
}

Future<Database> _open() => idbFactoryBrowser.open(
  _databaseName,
  version: 1,
  onUpgradeNeeded: (event) => event.database.createObjectStore(_storeName),
);

/// Enumerates only an already-existing database. `indexedDB.databases()` does
/// not create the database, unlike opening it through [_open].
Future<List<Map<String, Object?>>> readAuditDocuments() async {
  final known = await web.window.indexedDB.databases().toDart;
  final exists = known.toDart.any((database) => database.name == _databaseName);
  if (!exists) return const [];
  Database? database;
  try {
    database = await idbFactoryBrowser.open(
      _databaseName,
      version: 1,
      onUpgradeNeeded: (event) => event.transaction.abort(),
    );
    final transaction = database.transaction(_storeName, idbModeReadOnly);
    final store = transaction.objectStore(_storeName);
    final keys = await store.getAllKeys();
    final records = <Map<String, Object?>>[];
    for (final key in keys) {
      records.add({
        'name': key is String ? key : null,
        'source': await store.getObject(key),
      });
    }
    await transaction.completed;
    return records;
  } finally {
    database?.close();
  }
}

Future<List<String>> listDocumentNames() async {
  final database = await _open();
  try {
    final transaction = database.transaction(_storeName, idbModeReadOnly);
    final keys = await transaction.objectStore(_storeName).getAllKeys();
    await transaction.completed;
    return keys.cast<String>()..sort();
  } finally {
    database.close();
  }
}

Future<Object?> loadDocumentSource(String name) async {
  final database = await _open();
  try {
    final transaction = database.transaction(_storeName, idbModeReadOnly);
    final value = await transaction.objectStore(_storeName).getObject(name);
    await transaction.completed;
    return value;
  } finally {
    database.close();
  }
}

Future<MathDrawingDocument?> loadDocument(String name) async {
  final database = await _open();
  try {
    final transaction = database.transaction(_storeName, idbModeReadOnly);
    final value = await transaction.objectStore(_storeName).getObject(name);
    await transaction.completed;
    return _decodeDocument(name, value);
  } finally {
    database.close();
  }
}

MathDrawingDocument? _decodeDocument(String name, Object? value) {
  if (value is! String) return null;
  final document = MathDrawingDocument.decode(value);
  return document.name == name
      ? document
      : MathDrawingDocument(
          name: name,
          drawing: document.drawing,
          extensions: document.extensions,
        );
}

Future<bool> saveDocument(
  MathDrawingDocument document, {
  required bool overwrite,
  String? expected,
}) async {
  final source = document.encode();
  final database = await _open();
  try {
    final transaction = database.transaction(_storeName, idbModeReadWrite);
    final store = transaction.objectStore(_storeName);
    final existing = await store.getObject(document.name);
    if (existing != null && !overwrite) {
      transaction.abort();
      throw DuplicateDrawingException(document.name);
    }
    if (expected != null &&
        _decodeDocument(document.name, existing)?.encode() != expected) {
      await transaction.completed;
      return false;
    }
    await store.put(source, document.name);
    await transaction.completed;
    return true;
  } finally {
    database.close();
  }
}

Future<void> deleteDocument(String name) async {
  final database = await _open();
  try {
    final transaction = database.transaction(_storeName, idbModeReadWrite);
    await transaction.objectStore(_storeName).delete(name);
    await transaction.completed;
  } finally {
    database.close();
  }
}

Future<bool> transferDocument(
  String name,
  String newName, {
  required bool move,
}) async {
  final database = await _open();
  try {
    final transaction = database.transaction(_storeName, idbModeReadWrite);
    final store = transaction.objectStore(_storeName);
    final source = await store.getObject(name);
    if (source == null || await store.getObject(newName) != null) {
      await transaction.completed;
      if (source == null) return false;
      throw DuplicateDrawingException(newName);
    }
    await store.put(source, newName);
    if (move) await store.delete(name);
    await transaction.completed;
    return true;
  } finally {
    database.close();
  }
}

Future<Map<String, String>> _importLegacyDocuments(
  ObjectStore store,
  Map<String, String> documents,
) async {
  final remaining = <String, String>{};
  for (final entry in documents.entries) {
    if (await store.getObject(entry.key) == null) {
      await store.put(entry.value, entry.key);
    } else {
      remaining[entry.key] = entry.value;
    }
  }
  return remaining;
}
