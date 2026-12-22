import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_linux/shared_preferences_linux.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

import 'math_drawing_document.dart';
import 'math_drawing_file_reservation.dart';
import 'math_drawing_legacy_preferences.dart';
import 'math_drawing_storage_error.dart';

Future<Directory> _storagePath() async {
  // Documents is shared by every desktop host and, on Linux, may not exist if
  // the user's xdg-user-dir configuration is unavailable. The support paths
  // provided by path_provider are scoped to the running application.
  final app = Platform.isWindows || Platform.isLinux
      ? await getApplicationSupportDirectory()
      : await getApplicationDocumentsDirectory();
  return Directory('${app.path}${Platform.pathSeparator}visual_math');
}

/// Read the existing store without invoking the normal create/migrate/recover
/// path used by list/load. A missing root is a safe empty first run.
Future<List<Map<String, Object?>>> readAuditDocuments() async {
  final root = await _storagePath();
  final rootType = await FileSystemEntity.type(root.path, followLinks: false);
  if (rootType != FileSystemEntityType.notFound &&
      rootType != FileSystemEntityType.directory) {
    throw StateError('Drawing storage root is not a directory.');
  }
  final records = <Map<String, Object?>>[
    if (rootType == FileSystemEntityType.directory)
      ...await _readAuditDirectory(root),
  ];
  if (Platform.isWindows || Platform.isLinux) {
    final legacy = await _legacyDocumentsDirectory();
    if (legacy != null && legacy.path != root.path) {
      final marker = File(
        '${root.path}${Platform.pathSeparator}.legacy-documents-migrated-v1',
      );
      final markerType = await FileSystemEntity.type(
        marker.path,
        followLinks: false,
      );
      if (markerType == FileSystemEntityType.notFound) {
        final legacyType = await FileSystemEntity.type(
          legacy.path,
          followLinks: false,
        );
        if (legacyType == FileSystemEntityType.directory) {
          records.addAll(await _readAuditDirectory(legacy));
        } else if (legacyType != FileSystemEntityType.notFound) {
          throw StateError('Legacy drawing storage is not a directory.');
        }
      } else if (markerType != FileSystemEntityType.file) {
        throw StateError('Legacy drawing migration marker is unsafe.');
      }
    }
  }
  final unique = <String, Map<String, Object?>>{};
  for (final record in records) {
    final source = record['source'];
    final payload = source is String
        ? 'text:$source'
        : source is List<int>
        ? 'bytes:${base64Encode(source)}'
        : 'unreadable';
    final key =
        '${record['name']}\u0000$payload\u0000${record['unsafeMetadata']}';
    unique.putIfAbsent(key, () => record);
  }
  return unique.values.toList();
}

Future<List<Map<String, Object?>>> _readAuditDirectory(
  Directory directory,
) async {
  final records = <Map<String, Object?>>[];
  await for (final entity in directory.list(followLinks: false)) {
    if (!entity.path.endsWith('.vm')) continue;
    if (entity is Link) {
      records.add({
        'name': _legacyName(entity.uri.pathSegments.last),
        'source': null,
      });
      continue;
    }
    if (entity is! File) continue;
    final List<int> bytes;
    try {
      bytes = await entity.readAsBytes();
    } on FileSystemException {
      records.add({
        'name': _legacyName(entity.uri.pathSegments.last),
        'source': null,
      });
      continue;
    }
    final nameFile = File('${entity.path}.name');
    String? name;
    var unsafeMetadata = false;
    final nameFileType = await FileSystemEntity.type(
      nameFile.path,
      followLinks: false,
    );
    if (nameFileType == FileSystemEntityType.file) {
      try {
        name = utf8.decode(await nameFile.readAsBytes());
      } on FormatException {
        // Leave identity unknown; normal listing can attempt legacy recovery.
      } on FileSystemException {
        unsafeMetadata = true;
      }
    } else if (nameFileType != FileSystemEntityType.notFound) {
      unsafeMetadata = true;
    }
    Object? source;
    try {
      source = utf8.decode(bytes);
    } on FormatException {
      source = bytes;
    }
    if (source is String) {
      try {
        final document = MathDrawingDocument.decode(source);
        name ??= document.name;
      } on FormatException {
        // Keep the text so the audit can distinguish a newer version from
        // corrupt bytes without changing or hiding the stored document.
      }
    }
    name ??= _legacyName(entity.uri.pathSegments.last);
    records.add({
      'name': name,
      'source': source,
      'unsafeMetadata': unsafeMetadata,
    });
  }
  return records;
}

Future<Directory> _documentsDirectory() async {
  final directory = await _storagePath();
  await directory.create(recursive: true);
  if (Platform.isWindows || Platform.isLinux) {
    await _migrateLegacyDirectory(directory);
  }
  await _recoverOverwriteBackups(directory);
  await _migrateFileNames(directory);
  await _recoverMalformedConflicts(directory);
  return directory;
}

Future<Directory?> _legacyDocumentsDirectory() async {
  try {
    return Directory(
      '${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}visual_math',
    );
  } on Object {
    if (!Platform.isLinux) return null;
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    final configHome = Platform.environment['XDG_CONFIG_HOME'];
    final configDirectory = configHome != null && configHome.startsWith('/')
        ? configHome
        : '$home${Platform.pathSeparator}.config';
    final userDirs = File(
      '$configDirectory${Platform.pathSeparator}user-dirs.dirs',
    );
    if (await userDirs.exists()) {
      for (final line in await userDirs.readAsLines()) {
        final match = RegExp(r'^\s*XDG_DOCUMENTS_DIR\s*=\s*(.*?)\s*$')
            .firstMatch(line);
        if (match == null) continue;
        var path = match.group(1)!;
        if (path.length >= 2 &&
            ((path.startsWith('"') && path.endsWith('"')) ||
                (path.startsWith("'") && path.endsWith("'")))) {
          path = path.substring(1, path.length - 1);
        }
        path = path.replaceAll(r'${HOME}', home).replaceAll(r'$HOME', home);
        if (path.startsWith('/')) {
          return Directory('$path${Platform.pathSeparator}visual_math');
        }
      }
    }
    // Keep migration available for the conventional location when no usable
    // XDG documents directory is configured.
    return Directory('$home/Documents/visual_math');
  }
}

Future<void> _migrateLegacyDirectory(Directory destination) async {
  final marker = File(
    '${destination.path}${Platform.pathSeparator}.legacy-documents-migrated-v1',
  );
  if (await marker.exists()) return;
  final source = await _legacyDocumentsDirectory();
  if (source == null ||
      source.path == destination.path ||
      !await source.exists()) {
    return;
  }
  final reservation = await _waitForMigrationLock('${marker.path}.reserve');
  try {
    if (!await marker.exists()) {
      await _migrateLegacyDirectoryContents(source, destination, marker);
    }
  } finally {
    await reservation.release();
  }
}

Future<LegacyPreferenceSnapshot> readLegacyPreference(String key) async {
  final store = SharedPreferencesStorePlatform.instance;
  final (getSupportPath, fs) = switch (store) {
    SharedPreferencesLinux linux
        when store.runtimeType == SharedPreferencesLinux =>
      (
        // The platform plugins expose these fields as test hooks. Reading
        // through them uses the same filesystem and directory as the app.
        // ignore: invalid_use_of_visible_for_testing_member
        linux.pathProvider.getApplicationSupportPath,
        // ignore: invalid_use_of_visible_for_testing_member
        linux.fs,
      ),
    SharedPreferencesWindows windows
        when store.runtimeType == SharedPreferencesWindows =>
      (
        // ignore: invalid_use_of_visible_for_testing_member
        windows.pathProvider.getApplicationSupportPath,
        // ignore: invalid_use_of_visible_for_testing_member
        windows.fs,
      ),
    _ => (null, null),
  };
  if (getSupportPath == null || fs == null)
    return readCachedLegacyPreference(key);

  try {
    final support = await getSupportPath();
    if (support == null)
      return const LegacyPreferenceSnapshot(null, retry: true);
    // The Linux and Windows legacy stores both persist this JSON file and
    // cache it indefinitely. An empty or truncated write is inconclusive.
    final file = fs.file(
      '$support${Platform.pathSeparator}shared_preferences.json',
    );
    final Object? values;
    try {
      values = jsonDecode(utf8.decode(file.readAsBytesSync()));
    } on PathNotFoundException {
      return const LegacyPreferenceSnapshot(null);
    }
    if (values is! Map<String, dynamic>)
      return const LegacyPreferenceSnapshot(null);

    final selection = _LegacyPreferenceSelection(store, values);
    // A first getInstance() can initialize from this snapshot without making
    // the platform plugin read and cache a second copy of the file.
    final preferences = await _withLegacyPreferenceSelection(
      selection,
      SharedPreferences.getInstance,
    );
    if (selection.filter == null) {
      selection.initialValues = null;
      try {
        await _withLegacyPreferenceSelection(selection, preferences.reload);
      } on _LegacyPreferenceFilterSelected {
        // The probe stops before reload can apply a snapshot to a live cache.
      }
    }
    final filter = selection.filter!;
    final storedKey = '${filter.prefix}$key';
    if (filter.allowList?.contains(storedKey) == false) {
      return const LegacyPreferenceSnapshot(null);
    }
    return LegacyPreferenceSnapshot(values[storedKey], desktopKey: storedKey);
  } on FormatException {
    // Both this snapshot and the plugin's first load can see a partial write.
    return const LegacyPreferenceSnapshot(null, retry: true);
  } on FileSystemException {
    // Drawing storage can remain readable while preferences are unavailable.
    return const LegacyPreferenceSnapshot(null, retry: true);
  }
}

Future<T> _withLegacyPreferenceSelection<T>(
  _LegacyPreferenceSelection selection,
  Future<T> Function() read,
) {
  final store = SharedPreferencesStorePlatform.instance;
  // The preference method chooses its platform store before its first await.
  SharedPreferencesStorePlatform.instance = selection;
  try {
    return read();
  } finally {
    SharedPreferencesStorePlatform.instance = store;
  }
}

class _LegacyPreferenceFilterSelected implements Exception {
  const _LegacyPreferenceFilterSelected();
}

class _LegacyPreferenceSelection extends SharedPreferencesStorePlatform {
  _LegacyPreferenceSelection(this.store, this.initialValues);

  final SharedPreferencesStorePlatform store;
  Map<String, dynamic>? initialValues;
  PreferencesFilter? filter;

  @override
  Future<Map<String, Object>> getAll() =>
      _select(PreferencesFilter(prefix: 'flutter.'));

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) => _select(parameters.filter);

  Future<Map<String, Object>> _select(PreferencesFilter selected) {
    filter = selected;
    final values = initialValues;
    if (values == null) {
      return Future.error(const _LegacyPreferenceFilterSelected());
    }
    return Future.value({
      for (final entry in values.entries)
        if (entry.key.startsWith(selected.prefix) &&
            (selected.allowList?.contains(entry.key) ?? true) &&
            entry.value != null)
          entry.key: entry.value as Object,
    });
  }

  @override
  Future<bool> clear() => store.clear();

  @override
  Future<bool> remove(String key) => store.remove(key);

  @override
  Future<bool> setValue(String type, String key, Object value) =>
      store.setValue(type, key, value);
}

File _stagedPreferenceDrawing(File receipt) => File('${receipt.path}.pending');

Future<Directory> _legacyPreferenceProgressDirectory() async {
  final directory = await _storagePath();
  return Directory(
    '${directory.path}${Platform.pathSeparator}.legacy-preference-imports-v1',
  );
}

File _legacyPreferenceReceipt(
  Directory progress,
  String desktopKey,
  MapEntry<String, String> entry,
) {
  final digest = sha256.convert(
    utf8.encode(jsonEncode([desktopKey, entry.key, entry.value])),
  );
  return File('${progress.path}${Platform.pathSeparator}$digest');
}

Future<bool> _isLegacyPreferenceImportComplete(File receipt) async =>
    await receipt.exists() && !await _stagedPreferenceDrawing(receipt).exists();

Future<bool> hasPendingLegacyPreferenceDocuments(
  Map<String, String> documents,
  String? desktopKey,
) async {
  if (desktopKey == null) return true;
  final progress = await _legacyPreferenceProgressDirectory();
  for (final entry in documents.entries) {
    if (!await _isLegacyPreferenceImportComplete(
      _legacyPreferenceReceipt(progress, desktopKey, entry),
    )) {
      return true;
    }
  }
  return false;
}

Future<Map<String, String>?> migrateLegacyPreferenceDocuments(
  Map<String, String> documents,
  String? desktopKey,
  LegacyPreferenceMigration migrate, {
  required Future<bool> Function() isCurrent,
}) async {
  if (desktopKey == null) {
    return migrate(
      documents,
      (batch, [_]) => importLegacyDocuments(batch),
      (name, _) => loadDocumentSource(name),
    );
  }
  // Removing a key through the desktop plugin rewrites the entire settings
  // file. Track progress beside the drawings so migrating never rewrites it.
  final progress = await _legacyPreferenceProgressDirectory();
  final receipts = <String, File>{};
  final pending = <String, String>{};
  for (final entry in documents.entries) {
    final receipt = _legacyPreferenceReceipt(progress, desktopKey, entry);
    if (await _isLegacyPreferenceImportComplete(receipt)) continue;
    receipts[entry.key] = receipt;
    pending[entry.key] = entry.value;
  }
  if (pending.isEmpty) return null;

  await progress.create(recursive: true);
  await migrate(
    pending,
    (batch, [recoveredFrom]) => _locked(
      () => _importLegacyDocuments(
        batch,
        receipts: receipts,
        recoveredFrom: recoveredFrom,
      ),
    ),
    (name, original) => _locked(
      () => _readLegacyImportSource(name, original, receipts[original.key]!),
    ),
  );
  return null;
}

Future<Object?> _readLegacyImportSource(
  String name,
  MapEntry<String, String> original,
  File receipt,
) async {
  final target = await _fileFor(name);
  final reservation = await _waitForMigrationLock('${target.path}.reserve');
  try {
    final source = await _loadDocumentSource(target, name);
    if (source == original.value) await _recordLegacyPreferenceMatch(receipt);
    return source;
  } finally {
    await reservation.release();
  }
}

Future<void> _recordLegacyPreferenceMatch(File receipt) async {
  await receipt.create();
  final staged = _stagedPreferenceDrawing(receipt);
  if (await staged.exists()) await staged.delete();
}

Future<void> withLegacyPreferencesLock(Future<void> Function() migrate) async {
  final directory = await _documentsDirectory();
  final reservation = await _waitForMigrationLock(
    '${directory.path}${Platform.pathSeparator}.legacy-drawing-preferences.reserve',
  );
  try {
    await migrate();
  } finally {
    await reservation.release();
  }
}

Future<MathDrawingFileReservation> _waitForMigrationLock(String path) async {
  while (true) {
    final reservation = await MathDrawingFileReservation.acquire(
      path,
      waitForProcess: true,
    );
    if (reservation != null) return reservation;
    // The same-process registry reports an active isolate without blocking.
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> _migrateLegacyDirectoryContents(
  Directory source,
  Directory destination,
  File marker,
) async {
  final files = await source
      .list(followLinks: false)
      .where((entity) => entity is File)
      .cast<File>()
      .toList();
  await _copyLegacyDirectoryFiles(files, destination, marker);
}

@visibleForTesting
Future<void> copyLegacyDirectoryFilesForTesting(
  List<File> files,
  Directory destination,
  File marker,
) => _copyLegacyDirectoryFiles(files, destination, marker);

Future<void> _copyLegacyDirectoryFiles(
  List<File> files,
  Directory destination,
  File marker,
) async {
  // Reserve original source names before allocating any recovered copy.
  // Directory enumeration order is not guaranteed.
  final sourcePaths = <String>{};
  for (final file in files) {
    final base = file.uri.pathSegments.last;
    if (!base.endsWith('.vm')) continue;
    sourcePaths.add(base);
    final legacyName = _legacyName(base);
    if (legacyName != null) sourcePaths.add(_fileName(legacyName));
  }
  for (final entity in files) {
    final target = File(
      '${destination.path}${Platform.pathSeparator}${entity.uri.pathSegments.last}',
    );
    if (await FileSystemEntity.type(target.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      if (await _copyMigrationFileAtomically(entity, target)) continue;
    }
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException('Legacy drawing target is unsafe', target.path);
    }
    final sourceBytes = await entity.readAsBytes();
    if (base64Encode(await target.readAsBytes()) == base64Encode(sourceBytes)) {
      continue;
    }

    // A host may already have created a document with the same name since
    // upgrading. Keep both versions by importing the legacy copy under a
    // recovered name instead of overwriting the newer document.
    if (entity.path.endsWith('.vm')) {
      String? legacyName;
      try {
        legacyName = MathDrawingDocument.decode(utf8.decode(sourceBytes)).name;
      } on FormatException {
        legacyName = _legacyName(entity.uri.pathSegments.last);
        final sourceName = _nameFile(entity);
        if (legacyName == null && await sourceName.exists()) {
          try {
            legacyName = utf8.decode(await sourceName.readAsBytes());
          } on FormatException {
            // Fall back to a generic recovered name below.
          }
        }
      }
      legacyName ??= 'Recovered drawing';
      var index = 1;
      while (true) {
        final recoveredName = '$legacyName (recovered $index)';
        if (sourcePaths.contains(_fileName(recoveredName))) {
          index++;
          continue;
        }
        final recovered = File(
          '${destination.path}${Platform.pathSeparator}${_fileName(recoveredName)}',
        );
        final legacyRecovered = await _legacyFiles(destination, recoveredName);
        if (await recovered.exists()) {
          if (base64Encode(await recovered.readAsBytes()) ==
              base64Encode(sourceBytes)) {
            final reservation = await _reserve(recovered);
            try {
              await _writeMigrationTextAtomically(
                _nameFile(recovered),
                recoveredName,
              );
            } finally {
              await reservation.release();
            }
            break;
          }
          index++;
          continue;
        }
        var legacyCopyExists = false;
        for (final file in legacyRecovered) {
          if (base64Encode(await file.readAsBytes()) ==
              base64Encode(sourceBytes)) {
            legacyCopyExists = true;
            break;
          }
        }
        if (legacyCopyExists) break;
        if (legacyRecovered.isNotEmpty) {
          index++;
          continue;
        }
        final reservation = await _reserve(recovered, newName: recoveredName);
        try {
          await _writeDocument(
            recovered,
            recoveredName,
            sourceBytes,
            reservation,
            overwrite: false,
          );
        } finally {
          await reservation.release();
        }
        break;
      }
    }
  }
  final stagedMarker = File(
    '${marker.path}.${pid}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  try {
    await stagedMarker.writeAsString('done', flush: true);
    await stagedMarker.rename(marker.path);
  } finally {
    if (await stagedMarker.exists()) await stagedMarker.delete();
  }
}

Future<void> _writeMigrationTextAtomically(File target, String value) async {
  final staged = File(
    '${target.path}.${pid}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  try {
    await staged.writeAsString(value, flush: true);
    await staged.rename(target.path);
  } finally {
    if (await staged.exists()) await staged.delete();
  }
}

Future<bool> _copyMigrationFileAtomically(File source, File target) async {
  final reservation = await _waitForMigrationLock('${target.path}.reserve');
  final staged = File(
    '${target.path}.${pid}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  try {
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return false;
    }
    await source.copy(staged.path);
    if (!reservation.isOwner) {
      throw FileSystemException('Lost drawing reservation', target.path);
    }
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return false;
    }
    await staged.rename(target.path);
    return true;
  } finally {
    if (await staged.exists()) await staged.delete();
    await reservation.release();
  }
}

Future<void> _storeTail = Future<void>.value();

Future<T> _locked<T>(Future<T> Function() operation) async {
  final previous = _storeTail;
  final done = Completer<void>();
  _storeTail = done.future;
  await previous;
  try {
    return await operation();
  } finally {
    done.complete();
  }
}

File _nameFile(File file) => File('${file.path}.name');

String _fileName(String name) => 'hash-${sha256.convert(utf8.encode(name))}.vm';

String? _legacyName(String base) {
  if (!base.startsWith('doc-') || !base.endsWith('.vm')) return null;
  final encoded = base.substring(4, base.length - 3);
  try {
    final name = utf8.decode(base64Url.decode(base64Url.normalize(encoded)));
    if (base64Url.encode(utf8.encode(name)).replaceAll('=', '') == encoded) {
      return name;
    }
  } on FormatException {
    // Ignore files that do not use the legacy filename format.
  }
  return null;
}

Future<void> _recoverOverwriteBackups(Directory directory) async {
  final backupName = RegExp(r'^hash-[0-9a-f]{64}\.vm\.backup$');
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File || !backupName.hasMatch(entity.uri.pathSegments.last)) {
      continue;
    }
    final target = File(entity.path.substring(0, entity.path.length - 7));
    if (await target.exists()) {
      await entity.delete();
    } else {
      await entity.rename(target.path);
    }
  }
}

Future<void> _migrateFileNames(Directory directory) async {
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File || _legacyName(entity.uri.pathSegments.last) == null) {
      continue;
    }
    final List<int> sourceBytes;
    final String source;
    final String name;
    try {
      sourceBytes = await entity.readAsBytes();
      source = utf8.decode(sourceBytes);
      name = MathDrawingDocument.decode(source).name;
    } on FormatException {
      // Keep malformed files under their reversible legacy names.
      continue;
    }
    final target = File(
      '${directory.path}${Platform.pathSeparator}${_fileName(name)}',
    );
    if (!await target.exists()) {
      await _nameFile(target).writeAsString(name, flush: true);
      await entity.rename(target.path);
      continue;
    }
    if (base64Encode(await target.readAsBytes()) == base64Encode(sourceBytes)) {
      await entity.delete();
      continue;
    }
    // Keep a distinct, accessible copy when an older app changed the file.
    var index = 1;
    while (true) {
      final recoveredName = '$name (recovered $index)';
      final recovered = File(
        '${directory.path}${Platform.pathSeparator}${_fileName(recoveredName)}',
      );
      if (await recovered.exists()) {
        if (base64Encode(await recovered.readAsBytes()) ==
            base64Encode(sourceBytes)) {
          await _nameFile(recovered).writeAsString(recoveredName, flush: true);
          await entity.delete();
          break;
        }
      } else if ((await _legacyFiles(directory, recoveredName)).isEmpty) {
        final temp = File('${recovered.path}.migration.tmp');
        await _nameFile(recovered).writeAsString(recoveredName, flush: true);
        try {
          await temp.writeAsBytes(sourceBytes, flush: true);
          await temp.rename(recovered.path);
          await entity.delete();
        } finally {
          if (await temp.exists()) await temp.delete();
        }
        break;
      }
      index++;
    }
  }
}

Future<void> _recoverMalformedConflicts(Directory directory) async {
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = _legacyName(entity.uri.pathSegments.last);
    if (name == null) continue;
    try {
      MathDrawingDocument.decode(utf8.decode(await entity.readAsBytes()));
      continue;
    } on FormatException {
      // The original filename is the only source of this damaged file's name.
    }
    final target = File(
      '${directory.path}${Platform.pathSeparator}${_fileName(name)}',
    );
    if (!await target.exists()) continue;
    var index = 1;
    while (true) {
      final recoveredName = '$name (recovered $index)';
      final recovered = File(
        '${directory.path}${Platform.pathSeparator}${_fileName(recoveredName)}',
      );
      if (!await recovered.exists() &&
          (await _legacyFiles(directory, recoveredName)).isEmpty) {
        await _nameFile(recovered).writeAsString(recoveredName, flush: true);
        await entity.rename(recovered.path);
        break;
      }
      index++;
    }
  }
}

Future<List<File>> _legacyFiles(Directory directory, String name) async {
  final files = <File>[];
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File) continue;
    final encodedName = _legacyName(entity.uri.pathSegments.last);
    if (encodedName == null) continue;
    try {
      if (MathDrawingDocument.decode(utf8.decode(await entity.readAsBytes()))
              .name ==
          name) {
        files.add(entity);
      }
    } on FormatException {
      if (encodedName == name) files.add(entity);
    }
  }
  return files;
}

Future<List<String>> listDocumentNames() => _locked(_listDocumentNames);

Future<List<String>> _listDocumentNames() async {
  final directory = await _documentsDirectory();
  final names = <String>{};
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.vm')) continue;
    String? name;
    try {
      name = MathDrawingDocument.decode(utf8.decode(await entity.readAsBytes()))
          .name;
    } on FormatException {
      name = _legacyName(entity.uri.pathSegments.last);
    }
    final nameFile = _nameFile(entity);
    if (await nameFile.exists()) {
      try {
        final savedName = utf8.decode(await nameFile.readAsBytes());
        if (_fileName(savedName) == entity.uri.pathSegments.last) {
          name = savedName;
        }
      } on FormatException {
        // A damaged name file cannot identify the document.
      }
    }
    if (name != null) names.add(name);
  }
  return names.toList()..sort();
}

File _documentFile(Directory directory, String name) =>
    File('${directory.path}${Platform.pathSeparator}${_fileName(name)}');

Future<File> _fileFor(String name) async =>
    _documentFile(await _documentsDirectory(), name);

Future<File?> _findDocumentFile(File file, String name) async {
  if (await file.exists()) return file;
  final legacy = await _legacyFiles(file.parent, name);
  return legacy.isEmpty ? null : legacy.first;
}

Future<Object?> loadDocumentSource(String name) =>
    _locked(() async => _loadDocumentSource(await _fileFor(name), name));

Future<Object?> _loadDocumentSource(File target, String name) async {
  final source = await _findDocumentFile(target, name);
  if (source == null) return null;
  final bytes = await source.readAsBytes();
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return bytes;
  }
}

Future<MathDrawingDocument?> loadDocument(String name) =>
    _locked(() => _loadDocument(name));

Future<MathDrawingDocument?> _loadDocument(String name) async {
  final file = await _fileFor(name);
  if (await file.exists()) {
    final document = MathDrawingDocument.decode(
      utf8.decode(await file.readAsBytes()),
    );
    return document.name == name
        ? document
        : MathDrawingDocument(
            name: name,
            drawing: document.drawing,
            extensions: document.extensions,
          );
  }
  final legacy = await _legacyFiles(file.parent, name);
  if (legacy.isEmpty) return null;
  return MathDrawingDocument.decode(
    utf8.decode(await legacy.first.readAsBytes()),
  );
}

Future<MathDrawingFileReservation> _reserve(
  File file, {
  String? newName,
  bool createMarker = true,
}) async {
  final reservation = await MathDrawingFileReservation.acquire(
    '${file.path}.reserve',
    createMarker: createMarker,
  );
  if (reservation != null) return reservation;
  if (newName != null) throw DuplicateDrawingException(newName);
  throw FileSystemException('Drawing is being modified', file.path);
}

Future<bool> saveDocument(
  MathDrawingDocument document, {
  required bool overwrite,
  String? expected,
}) => _locked(() async {
  final source = utf8.encode(document.encode());
  final target = await _fileFor(document.name);
  final reservation = await _reserve(
    target,
    newName: overwrite ? null : document.name,
  );
  try {
    if (expected != null &&
        (await _loadDocument(document.name))?.encode() != expected) {
      return false;
    }
    await _writeDocument(
      target,
      document.name,
      source,
      reservation,
      overwrite: overwrite,
    );
    return true;
  } finally {
    await reservation.release();
  }
});

Future<bool> _nameSidecarMatches(File sidecar, String name) async {
  try {
    return await sidecar.readAsString() == name;
  } on FileSystemException {
    return false;
  }
}

Future<void> _writeDocument(
  File target,
  String name,
  List<int> source,
  MathDrawingFileReservation reservation, {
  required bool overwrite,
}) async {
  final legacy = await _legacyFiles(target.parent, name);
  if ((await target.exists() || legacy.isNotEmpty) && !overwrite) {
    throw DuplicateDrawingException(name);
  }
  final temp = File(
    '${target.path}.${pid}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  final sidecar = _nameFile(target);
  final tempName = await _nameSidecarMatches(sidecar, name)
      ? null
      : _nameFile(temp);
  try {
    await tempName?.writeAsString(name, flush: true);
    await temp.writeAsBytes(source, flush: true);
    if (!reservation.isOwner) {
      throw FileSystemException('Lost drawing reservation', target.path);
    }
    // Publish a complete sidecar so an interrupted write cannot hide a drawing.
    tempName?.renameSync(sidecar.path);
    try {
      temp.renameSync(target.path);
    } catch (_) {
      if (!overwrite || !await target.exists()) rethrow;
      final backup = File('${target.path}.backup');
      await target.rename(backup.path);
      try {
        await temp.rename(target.path);
        await backup.delete();
      } catch (_) {
        if (!await target.exists() && await backup.exists()) {
          await backup.rename(target.path);
        }
        rethrow;
      }
    }
  } finally {
    for (final staged in [temp, ?tempName]) {
      try {
        if (await staged.exists()) await staged.delete();
      } on FileSystemException {
        // A locked temporary file is ignored by listing and recovery.
      }
    }
  }
  for (final file in legacy) {
    if (await file.exists()) await file.delete();
  }
}

Future<bool> transferDocument(
  String name,
  String newName, {
  required bool move,
}) => _locked(() async {
  final directory = await _documentsDirectory();
  final source = _documentFile(directory, name);
  final target = _documentFile(directory, newName);
  // Opposite renames in different processes must acquire locks in the same order.
  final sourceFirst = source.path.compareTo(target.path) < 0;
  final first = await _reserve(
    sourceFirst ? source : target,
    newName: sourceFirst ? null : newName,
  );
  try {
    final second = await _reserve(
      sourceFirst ? target : source,
      newName: sourceFirst ? newName : null,
    );
    try {
      final original = await _findDocumentFile(source, name);
      if (original == null) return false;
      final targetReservation = sourceFirst ? second : first;
      if (move) {
        await _moveDocument(original, target, newName, targetReservation);
      } else {
        await _writeDocument(
          target,
          newName,
          await original.readAsBytes(),
          targetReservation,
          overwrite: false,
        );
      }
      return true;
    } finally {
      await second.release();
    }
  } finally {
    await first.release();
  }
});

Future<void> _moveDocument(
  File source,
  File target,
  String newName,
  MathDrawingFileReservation reservation,
) async {
  if (await target.exists() ||
      (await _legacyFiles(target.parent, newName)).isNotEmpty) {
    throw DuplicateDrawingException(newName);
  }
  await _nameFile(target).writeAsString(newName, flush: true);
  if (!reservation.isOwner) {
    throw FileSystemException('Lost drawing reservation', target.path);
  }
  // Both paths are in the same directory, so a failed move leaves the only
  // drawing at its old name. Its exact bytes and metadata are retained.
  source.renameSync(target.path);
  await _removeNameSidecar(source);
}

Future<void> _removeNameSidecar(File file) async {
  try {
    final sidecar = _nameFile(file);
    if (await sidecar.exists()) await sidecar.delete();
  } on FileSystemException {
    // A sidecar without a drawing is ignored by listing.
  }
}

Future<void> deleteDocument(String name) => _locked(() async {
  final file = await _fileFor(name);
  // Keep deletion available when the disk has no room for an ownership marker.
  final MathDrawingFileReservation reservation;
  try {
    reservation = await _reserve(file, createMarker: false);
  } on FileSystemException catch (error) {
    final lock = File('${file.path}.reserve.lock');
    if (error.path != lock.path || await lock.exists()) rethrow;
    // Some legacy drawings have no lock file. Unlink the drawing even if
    // the filesystem cannot create one, but leave its name sidecar alone
    // because another process can reuse that name after the unlink.
    await _deleteDocument(file, name, removeSidecar: false);
    return;
  }
  try {
    await _deleteDocument(file, name);
  } finally {
    await reservation.release();
  }
});

Future<void> _deleteDocument(
  File file,
  String name, {
  bool removeSidecar = true,
}) async {
  if (await file.exists()) await file.delete();
  final legacy = await _legacyFiles(file.parent, name);
  for (final file in legacy) {
    await file.delete();
  }
  if (removeSidecar) await _removeNameSidecar(file);
}

Future<Map<String, String>> importLegacyDocuments(
  Map<String, String> documents,
) => _locked(() => _importLegacyDocuments(documents));

Future<Map<String, String>> _importLegacyDocuments(
  Map<String, String> documents, {
  Map<String, File> receipts = const {},
  String? recoveredFrom,
}) async {
  final remaining = <String, String>{};
  for (final entry in documents.entries) {
    final target = await _fileFor(entry.key);
    final receipt = receipts[recoveredFrom ?? entry.key];
    if (!await _importLegacyDocument(target, entry, receipt)) {
      remaining[entry.key] = entry.value;
    }
  }
  return remaining;
}

Future<bool> _importLegacyDocument(
  File target,
  MapEntry<String, String> entry,
  File? receipt,
) async {
  final reservation = receipt == null
      ? null
      : await _waitForMigrationLock('${target.path}.reserve');
  try {
    if (receipt != null) {
      final existing = await _loadDocumentSource(target, entry.key);
      if (existing != null) {
        if (existing != entry.value) return false;
        await _recordLegacyPreferenceMatch(receipt);
        return true;
      }
    } else if (await target.exists() ||
        (await _legacyFiles(target.parent, entry.key)).isNotEmpty) {
      return false;
    }
    final temp = receipt == null
        ? File(
            '${target.path}.${pid}.${DateTime.now().microsecondsSinceEpoch}.migration.tmp',
          )
        : _stagedPreferenceDrawing(receipt);
    await _nameFile(target).writeAsString(entry.key, flush: true);
    await temp.writeAsString(entry.value, flush: true);
    if (receipt != null) {
      // Once the receipt exists, renaming the staged payload publishes the
      // drawing and removes its pending file in the same filesystem action.
      // A later delete or rename cannot make the import appear incomplete.
      await receipt.create();
    }
    if (reservation != null && !reservation.isOwner) {
      throw FileSystemException('Lost drawing reservation', target.path);
    }
    try {
      await temp.rename(target.path);
      return true;
    } catch (_) {
      if (!await target.exists()) rethrow;
      return false;
    } finally {
      if (receipt == null && await temp.exists()) await temp.delete();
    }
  } finally {
    await reservation?.release();
  }
}
