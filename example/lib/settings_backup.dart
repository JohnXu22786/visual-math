import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart';
import 'package:share_plus/share_plus.dart';
import 'package:visual_math/visual_math.dart';

const visualMathLanguagePreference = 'visual_math_app_language';
const visualMathThemePreference = 'visual_math_app_theme';
const visualMathInputPreference = 'math_drawing_mathematical_input';

bool backupShareSucceeded(ShareResult result) =>
    result.status == ShareResultStatus.success;

ShareParams backupShareParams(XFile file, {Rect? sharePositionOrigin}) =>
    ShareParams(
      files: [file],
      fileNameOverrides: ['visual-math-backup.zip'],
      subject: 'Visual Math backup',
      sharePositionOrigin: sharePositionOrigin,
    );

class VisualMathAppSettings {
  const VisualMathAppSettings({
    required this.language,
    required this.theme,
    required this.mathematicalInput,
  });

  final String language;
  final String theme;
  final bool mathematicalInput;

  Map<String, Object> toJson() => {
    'language': language,
    'theme': theme,
    'mathematicalInput': mathematicalInput,
  };

  factory VisualMathAppSettings.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Backup settings are missing or malformed.');
    }
    final language = value['language'];
    final theme = value['theme'];
    final mathematicalInput = value['mathematicalInput'];
    if ((language != 'en' && language != 'zh') ||
        (theme != 'system' && theme != 'light' && theme != 'dark') ||
        mathematicalInput is! bool) {
      throw const FormatException('Backup settings contain invalid values.');
    }
    return VisualMathAppSettings(
      language: language as String,
      theme: theme as String,
      mathematicalInput: mathematicalInput,
    );
  }
}

class VisualMathSettingsBackup {
  const VisualMathSettingsBackup({
    required this.settings,
    required this.drawings,
  });

  static const format = 'visual-math-settings-backup';
  static const version = 1;

  final VisualMathAppSettings settings;
  final List<MathDrawingDocument> drawings;

  static List<int> encode({
    required VisualMathAppSettings settings,
    required List<MathDrawingDocument> drawings,
  }) {
    final archive = Archive();
    final entries = <Map<String, String>>[];
    for (final (index, drawing) in drawings.indexed) {
      drawing.validate();
      final path = 'drawings/${index.toString().padLeft(6, '0')}.vm';
      final bytes = utf8.encode(drawing.encode());
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
      entries.add({'name': drawing.name, 'path': path});
    }
    final manifest = utf8.encode(
      const JsonEncoder.withIndent('  ').convert({
        'format': format,
        'version': version,
        'settings': settings.toJson(),
        'drawings': entries,
      }),
    );
    archive.addFile(ArchiveFile('manifest.json', manifest.length, manifest));
    return ZipEncoder().encode(archive);
  }

  static VisualMathSettingsBackup decode(List<int> bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } on Object catch (error) {
      throw FormatException('Backup is not a valid ZIP archive: $error');
    }
    final files = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile) {
        if (file.name == 'drawings/') continue;
        throw const FormatException('Backup contains an invalid directory.');
      }
      if (files.containsKey(file.name)) {
        throw const FormatException(
          'Backup contains duplicate or invalid files.',
        );
      }
      files[file.name] = file;
    }
    final manifestFile = files.remove('manifest.json');
    if (manifestFile == null) {
      throw const FormatException('Backup manifest is missing.');
    }
    final Object? manifest;
    try {
      manifest = jsonDecode(utf8.decode(manifestFile.content as List<int>));
    } on Object catch (error) {
      throw FormatException('Backup manifest is invalid: $error');
    }
    if (manifest is! Map<String, dynamic> || manifest['format'] != format) {
      throw const FormatException('This is not a Visual Math settings backup.');
    }
    if (manifest['version'] != version) {
      throw FormatException(
        'Unsupported backup version: ${manifest['version']}.',
      );
    }
    final settings = VisualMathAppSettings.fromJson(manifest['settings']);
    final records = manifest['drawings'];
    if (records is! List) {
      throw const FormatException(
        'Backup drawing list is missing or malformed.',
      );
    }
    final names = <String>{};
    final paths = <String>{};
    final drawings = <MathDrawingDocument>[];
    for (final record in records) {
      if (record is! Map<String, dynamic> ||
          record['name'] is! String ||
          record['path'] is! String) {
        throw const FormatException('Backup drawing entry is malformed.');
      }
      final name = record['name'] as String;
      final path = record['path'] as String;
      if (name.trim().isEmpty ||
          !paths.add(path) ||
          !names.add(name) ||
          !RegExp(r'^drawings/[0-9]{6}\.vm$').hasMatch(path)) {
        throw const FormatException('Backup drawing entry is invalid.');
      }
      final file = files.remove(path);
      if (file == null) {
        throw FormatException('Backup drawing content is missing: $name.');
      }
      final MathDrawingDocument document;
      try {
        document = MathDrawingDocument.decode(
          utf8.decode(file.content as List<int>),
        );
      } on Object catch (error) {
        throw FormatException('Backup drawing "$name" is invalid: $error');
      }
      if (document.name != name) {
        throw FormatException('Backup drawing name does not match: $name.');
      }
      drawings.add(document);
    }
    if (files.isNotEmpty) {
      throw FormatException(
        'Backup contains unexpected files: ${files.keys.join(', ')}.',
      );
    }
    return VisualMathSettingsBackup(
      settings: settings,
      drawings: List.unmodifiable(drawings),
    );
  }
}

List<String> restoredDrawingNames(
  Iterable<String> existingNames,
  Iterable<String> importedNames,
) {
  final used = existingNames.toSet();
  return [
    for (final name in importedNames)
      if (used.add(name)) name else _nextRestoredName(name, used),
  ];
}

String _nextRestoredName(String name, Set<String> used) {
  for (var suffix = 1; ; suffix++) {
    final candidate = '$name (restored $suffix)';
    if (used.add(candidate)) return candidate;
  }
}

Future<List<String>> restoreBackupData({
  required MathDrawingStorage storage,
  required List<MathDrawingDocument> drawings,
  required VisualMathAppSettings settings,
  required VisualMathAppSettings previousSettings,
  required Future<void> Function(VisualMathAppSettings) applySettings,
}) async {
  final names = restoredDrawingNames(
    await storage.listNames(),
    drawings.map((drawing) => drawing.name),
  );
  final written = <MathDrawingDocument>[];
  var settingsStarted = false;
  try {
    for (final (index, drawing) in drawings.indexed) {
      final restored = MathDrawingDocument(
        name: names[index],
        drawing: drawing.drawing,
        extensions: drawing.extensions,
      );
      await storage.save(restored);
      written.add(restored);
    }
    settingsStarted = true;
    await applySettings(settings);
  } on Object catch (error, stackTrace) {
    final rollbackErrors = <Object>[];
    if (settingsStarted) {
      try {
        await applySettings(previousSettings);
      } on Object catch (rollbackError) {
        rollbackErrors.add(rollbackError);
      }
    }
    for (final drawing in written.reversed) {
      try {
        if ((await storage.load(drawing.name))?.encode() == drawing.encode()) {
          await storage.delete(drawing.name);
        }
      } on Object catch (rollbackError) {
        rollbackErrors.add(rollbackError);
      }
    }
    if (rollbackErrors.isNotEmpty) {
      Error.throwWithStackTrace(
        StateError(
          'Restore failed ($error); rollback also failed: $rollbackErrors',
        ),
        stackTrace,
      );
    }
    Error.throwWithStackTrace(error, stackTrace);
  }
  return names;
}

Future<List<String>> clearBackupData({
  required MathDrawingStorage storage,
  required Future<void> Function() resetSettings,
  required Future<void> Function() restoreSettings,
}) async {
  final drawings = <MathDrawingDocument>[];
  final unreadableNames = <String>[];
  final names = await storage.listNames();
  for (final name in names) {
    try {
      final drawing = await storage.load(name);
      if (drawing == null) {
        unreadableNames.add(name);
      } else {
        drawings.add(drawing);
      }
    } on FormatException {
      unreadableNames.add(name);
    }
  }
  var settingsStarted = false;
  try {
    settingsStarted = true;
    await resetSettings();
    for (final drawing in drawings) {
      await storage.delete(drawing.name);
    }
    // Remove unreadable documents after every reversible operation has
    // succeeded. They cannot be snapshotted through the typed storage API.
    for (final name in unreadableNames) {
      await storage.delete(name);
    }
  } on Object catch (error, stackTrace) {
    final rollbackErrors = <Object>[];
    if (settingsStarted) {
      try {
        await restoreSettings();
      } on Object catch (rollbackError) {
        rollbackErrors.add(rollbackError);
      }
    }
    for (final drawing in drawings.reversed) {
      try {
        final current = await storage.load(drawing.name);
        if (current == null) {
          await storage.save(drawing);
        } else if (current.encode() != drawing.encode()) {
          rollbackErrors.add(
            StateError(
              'Could not restore "${drawing.name}" because another drawing now uses that name.',
            ),
          );
        }
      } on Object catch (rollbackError) {
        rollbackErrors.add(rollbackError);
      }
    }
    if (unreadableNames.isNotEmpty) {
      try {
        final remainingNames = await storage.listNames();
        for (final name in unreadableNames) {
          if (!remainingNames.contains(name)) {
            rollbackErrors.add(
              StateError(
                'Could not restore unreadable drawing "$name" after clear failed.',
              ),
            );
          }
        }
      } on Object catch (rollbackError) {
        rollbackErrors.add(rollbackError);
      }
    }
    if (rollbackErrors.isNotEmpty) {
      Error.throwWithStackTrace(
        StateError(
          'Clear failed ($error); rollback also failed: $rollbackErrors',
        ),
        stackTrace,
      );
    }
    Error.throwWithStackTrace(error, stackTrace);
  }
  return names;
}
