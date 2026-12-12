import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'math_drawing_document.dart';
import 'math_drawing_legacy_preferences.dart';
import 'math_drawing_storage_error.dart';
import 'math_drawing_storage_native.dart'
    if (dart.library.js_interop) 'math_drawing_storage_web.dart'
    as backend;

export 'math_drawing_storage_error.dart';

/// App-private `.vm` document storage. Native platforms use files; web uses
/// IndexedDB. The API keeps list, read, atomic write, and overwrite policy common.
class MathDrawingStorage {
  static const _legacyDocumentsKey = 'visual_math.documents.v1';
  static Future<void>? _migration;

  const MathDrawingStorage();

  Future<List<String>> listNames() async {
    await _ensureDrawingReadsAvailable();
    return backend.listDocumentNames();
  }

  Future<MathDrawingDocument?> load(String name) async {
    await _ensureDrawingReadsAvailable();
    return backend.loadDocument(name);
  }

  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    document.validate();
    await _ensureLegacyDocumentsMigrated();
    await backend.saveDocument(document, overwrite: overwrite);
  }

  Future<void> delete(String name) async {
    await _ensureLegacyDocumentsMigrated();
    await backend.deleteDocument(name);
  }

  static Future<void> _ensureDrawingReadsAvailable() async {
    try {
      await _ensureLegacyDocumentsMigrated();
    } on LegacyPreferenceMigrationUnavailable {
      // Existing drawings are readable even when an import must be retried.
    }
  }

  static Future<void> _ensureLegacyDocumentsMigrated() {
    final current = _migration;
    if (current != null) return current;
    final migration = _migrateLegacyPreferences()
        .then((completed) {
          if (!completed) _migration = null;
        })
        .catchError((Object error, StackTrace stack) {
          _migration = null;
          Error.throwWithStackTrace(error, stack);
        });
    return _migration = migration;
  }

  static Future<bool> _migrateLegacyPreferences() async {
    final initial = await backend.readLegacyPreference(_legacyDocumentsKey);
    // A desktop writer can truncate its settings file mid-read. Allow a
    // later storage operation to retry after an inconclusive snapshot.
    if (initial.retry) return false;
    final documents = _decodeLegacyDocuments(initial.value);
    if (documents == null ||
        !await backend.hasPendingLegacyPreferenceDocuments(
          documents,
          initial.desktopKey,
        )) {
      return true;
    }
    var completed = true;
    await backend.withLegacyPreferencesLock(() async {
      final latest = await backend.readLegacyPreference(_legacyDocumentsKey);
      completed = !latest.retry;
      final current = _decodeLegacyDocuments(latest.value);
      if (current != null) {
        completed = await _migrateLegacyDocuments(current, latest);
      }
    });
    return completed;
  }

  static Map<String, String>? _decodeLegacyDocuments(Object? raw) {
    // Keep unexpected preference values intact for recovery.
    if (raw is! String) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      // Keep the original index intact for recovery, but do not let it block
      // access to documents already in the new store.
      return null;
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.values.any((value) => value is! String)) {
      // Keep malformed legacy data available for recovery without preventing
      // the new store from being used.
      return null;
    }
    return decoded.cast<String, String>();
  }

  static Future<bool> _migrateLegacyDocuments(
    Map<String, String> documents,
    LegacyPreferenceSnapshot snapshot,
  ) async {
    final remaining = await backend.migrateLegacyPreferenceDocuments(
      documents,
      snapshot.desktopKey,
      (pending, write, read) =>
          _importLegacyDocuments(pending, documents, write, read),
      isCurrent: () async {
        final latest = await backend.readLegacyPreference(_legacyDocumentsKey);
        return !latest.retry && latest.value == snapshot.value;
      },
    );
    if (remaining == null) return true;
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    final current = preferences.get(_legacyDocumentsKey);
    // Another writer can change the preference while the import is running.
    if (current != snapshot.value) return current == null;
    final saved = remaining.isEmpty
        ? await preferences.remove(_legacyDocumentsKey)
        : await preferences.setString(
            _legacyDocumentsKey,
            jsonEncode(remaining),
          );
    if (!saved) {
      throw StateError('Migrated drawings but could not remove the old index.');
    }
    return true;
  }

  static Future<Map<String, String>> _importLegacyDocuments(
    Map<String, String> pending,
    Map<String, String> documents,
    LegacyDrawingImport write,
    LegacyDrawingSource read,
  ) async {
    final remaining = await write(pending);
    // Reserve all original keys so a recovery cannot take another legacy name.
    for (final entry in remaining.entries.toList()) {
      if (await read(entry.key, entry) == entry.value) {
        remaining.remove(entry.key);
        continue;
      }
      var index = 1;
      while (true) {
        final name = '${entry.key} (recovered $index)';
        index++;
        if (documents.containsKey(name)) continue;
        final source = entry.value;
        final existing = await read(name, entry);
        if (existing == source) break;
        if (existing != null) continue;
        final rejected = await write({name: source}, entry.key);
        if (rejected.isEmpty) break;
      }
      remaining.remove(entry.key);
    }
    return remaining;
  }
}

/// Conditional updates without adding a requirement to host implementations.
extension MathDrawingUpdates on MathDrawingStorage {
  /// Returns false if [previous] has disappeared or changed. Built-in stores
  /// compare and write under one reservation or transaction. Custom stores
  /// support only a best-effort check immediately before the overwrite.
  Future<bool> saveIfCurrent(
    MathDrawingDocument document,
    MathDrawingDocument previous,
  ) async {
    if (previous.name != document.name) return false;
    document.validate();
    final expected = previous.encode();
    if (runtimeType == MathDrawingStorage) {
      await MathDrawingStorage._ensureLegacyDocumentsMigrated();
      return backend.saveDocument(
        document,
        overwrite: true,
        expected: expected,
      );
    }
    if ((await load(document.name))?.encode() != expected) return false;
    await save(document, overwrite: true);
    return true;
  }
}

/// File management that a host can implement alongside [MathDrawingStorage].
abstract interface class MathDrawingFileManagement {
  /// Moves the stored payload to an unused name. Returns false if missing.
  Future<bool> rename(String name, String newName);

  /// Copies the stored payload to an unused name. Returns false if missing.
  Future<bool> copy(String name, String newName);

  Future<void> delete(String name);
}

extension MathDrawingFileManagementLookup on MathDrawingStorage {
  /// Returns the manager for the built-in store or an opted-in host store.
  MathDrawingFileManagement? get fileManagement {
    final storage = this;
    if (storage case final MathDrawingFileManagement manager) return manager;
    return storage.runtimeType == MathDrawingStorage
        ? const _PlatformFileManagement()
        : null;
  }
}

class _PlatformFileManagement implements MathDrawingFileManagement {
  const _PlatformFileManagement();

  @override
  Future<bool> rename(String name, String newName) =>
      _transfer(name, newName, move: true);

  @override
  Future<bool> copy(String name, String newName) =>
      _transfer(name, newName, move: false);

  @override
  Future<void> delete(String name) => const MathDrawingStorage().delete(name);

  Future<bool> _transfer(
    String name,
    String newName, {
    required bool move,
  }) async {
    if (newName.trim().isEmpty)
      throw const FormatException('Document name is missing.');
    await MathDrawingStorage._ensureLegacyDocumentsMigrated();
    if (name == newName) {
      final exists = await backend.loadDocumentSource(name) != null;
      if (exists && !move) throw DuplicateDrawingException(newName);
      return exists;
    }
    return backend.transferDocument(name, newName, move: move);
  }
}
