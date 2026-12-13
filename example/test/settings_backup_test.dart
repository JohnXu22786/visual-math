import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:visual_math/visual_math.dart';

import '../lib/settings_backup.dart';

class _FailingRestoreStorage extends MathDrawingStorage {
  final drawings = <String, MathDrawingDocument>{};
  var saves = 0;
  bool failOnSecondSave = true;

  @override
  Future<List<String>> listNames() async => drawings.keys.toList();

  @override
  Future<MathDrawingDocument?> load(String name) async => drawings[name];

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    if (failOnSecondSave && ++saves == 2) {
      throw StateError('Storage unavailable');
    }
    drawings[document.name] = document;
  }

  @override
  Future<void> delete(String name) async => drawings.remove(name);
}

class _FailingClearStorage extends MathDrawingStorage {
  final drawings = <String, MathDrawingDocument>{};
  final unreadableNames = <String>{};
  var deletes = 0;
  bool failOnSecondDelete = true;

  @override
  Future<List<String>> listNames() async => [
    ...drawings.keys,
    ...unreadableNames,
  ];

  @override
  Future<MathDrawingDocument?> load(String name) async {
    if (unreadableNames.contains(name)) {
      throw const FormatException('Malformed drawing');
    }
    return drawings[name];
  }

  @override
  Future<void> save(
    MathDrawingDocument document, {
    bool overwrite = false,
  }) async {
    if (!overwrite && drawings.containsKey(document.name)) {
      throw DuplicateDrawingException(document.name);
    }
    drawings[document.name] = document;
  }

  @override
  Future<void> delete(String name) async {
    if (failOnSecondDelete && ++deletes == 2) {
      throw StateError('Storage unavailable');
    }
    drawings.remove(name);
    unreadableNames.remove(name);
  }
}

void main() {
  final document = MathDrawingDocument(
    name: 'Quadratic',
    drawing: MathDrawingSnapshot(
      formulas: [FormulaEntry(rawExpression: 'x^2')],
      parameters: const {},
      activeView: ViewMode.mode2D,
      activeTool: ConstructionTool.move,
      viewport2D: Viewport.defaultViewport(),
      camera3D: const Camera3D(),
      projection3D: ProjectionType.parallel,
      scene3D: const [],
    ),
  );

  test('backup ZIP preserves settings and .vm drawings', () async {
    final bytes = VisualMathSettingsBackup.encode(
      settings: const VisualMathAppSettings(
        language: 'en',
        theme: 'dark',
        mathematicalInput: false,
      ),
      drawings: [document],
    );

    final backup = VisualMathSettingsBackup.decode(bytes);

    expect(backup.settings.language, 'en');
    expect(backup.settings.theme, 'dark');
    expect(backup.settings.mathematicalInput, isFalse);
    expect(backup.drawings.single.encode(), document.encode());
  });

  test(
    'backup decoder rejects unsupported versions and malformed contents',
    () {
      List<int> zip(Map<String, Object?> manifest, {String? drawing}) {
        final archive = Archive();
        final source = utf8.encode(jsonEncode(manifest));
        archive.addFile(ArchiveFile('manifest.json', source.length, source));
        if (drawing case final content?) {
          final bytes = utf8.encode(content);
          archive.addFile(
            ArchiveFile('drawings/000000.vm', bytes.length, bytes),
          );
        }
        return ZipEncoder().encode(archive);
      }

      Map<String, Object?> manifest({int version = 1}) => {
        'format': VisualMathSettingsBackup.format,
        'version': version,
        'settings': {
          'language': 'en',
          'theme': 'dark',
          'mathematicalInput': true,
        },
        'drawings': [
          {'name': 'Quadratic', 'path': 'drawings/000000.vm'},
        ],
      };

      expect(
        () => VisualMathSettingsBackup.decode(zip(manifest(version: 2))),
        throwsFormatException,
      );
      expect(
        () => VisualMathSettingsBackup.decode(
          zip(manifest(), drawing: '{"format":"broken"}'),
        ),
        throwsFormatException,
      );
    },
  );

  test('restore names avoid overwriting same-name drawings', () {
    expect(
      restoredDrawingNames(
        ['Quadratic', 'Quadratic (restored 1)'],
        ['Quadratic', 'New'],
      ),
      ['Quadratic (restored 2)', 'New'],
    );
  });

  test(
    'mobile export reports success only after a share action is selected',
    () {
      expect(
        backupShareSucceeded(
          const ShareResult('messages', ShareResultStatus.success),
        ),
        isTrue,
      );
      expect(
        backupShareSucceeded(
          const ShareResult('', ShareResultStatus.dismissed),
        ),
        isFalse,
      );
      expect(backupShareSucceeded(ShareResult.unavailable), isFalse);
    },
  );

  test('mobile export preserves the backup filename in share metadata', () {
    final params = backupShareParams(XFile.fromData(Uint8List(0)));

    expect(params.fileNameOverrides, ['visual-math-backup.zip']);
  });

  test(
    'restore removes its earlier writes when a later drawing save fails',
    () async {
      final storage = _FailingRestoreStorage();
      final second = MathDrawingDocument(
        name: 'Line',
        drawing: document.drawing,
      );

      await expectLater(
        restoreBackupData(
          storage: storage,
          drawings: [document, second],
          settings: const VisualMathAppSettings(
            language: 'en',
            theme: 'dark',
            mathematicalInput: true,
          ),
          previousSettings: const VisualMathAppSettings(
            language: 'zh',
            theme: 'system',
            mathematicalInput: false,
          ),
          applySettings: (_) async {},
        ),
        throwsStateError,
      );

      expect(storage.drawings, isEmpty);
    },
  );

  test(
    'restore rolls back drawings and settings when a preference write fails',
    () async {
      final storage = _FailingRestoreStorage()..failOnSecondSave = false;
      const previous = VisualMathAppSettings(
        language: 'zh',
        theme: 'system',
        mathematicalInput: false,
      );
      const target = VisualMathAppSettings(
        language: 'en',
        theme: 'dark',
        mathematicalInput: true,
      );
      var current = previous;
      Future<void> apply(VisualMathAppSettings value) async {
        if (value.language == target.language && value.theme == target.theme) {
          current = value;
          throw StateError('Preferences unavailable');
        }
        current = value;
      }

      await expectLater(
        restoreBackupData(
          storage: storage,
          drawings: [document],
          settings: target,
          previousSettings: previous,
          applySettings: apply,
        ),
        throwsStateError,
      );

      expect(storage.drawings, isEmpty);
      expect(current.language, previous.language);
      expect(current.theme, previous.theme);
      expect(current.mathematicalInput, previous.mathematicalInput);
    },
  );

  test('restore writes all drawings and settings on success', () async {
    final storage = _FailingRestoreStorage()..failOnSecondSave = false;
    const target = VisualMathAppSettings(
      language: 'en',
      theme: 'dark',
      mathematicalInput: true,
    );
    VisualMathAppSettings? current;

    final names = await restoreBackupData(
      storage: storage,
      drawings: [document],
      settings: target,
      previousSettings: const VisualMathAppSettings(
        language: 'zh',
        theme: 'system',
        mathematicalInput: false,
      ),
      applySettings: (settings) async {
        current = settings;
      },
    );

    expect(names, ['Quadratic']);
    expect(storage.drawings.keys, ['Quadratic']);
    expect(current?.language, 'en');
    expect(current?.theme, 'dark');
    expect(current?.mathematicalInput, isTrue);
  });

  test('clear restores deleted drawings when a later delete fails', () async {
    final storage = _FailingClearStorage()
      ..drawings.addAll({
        'Quadratic': document,
        'Line': MathDrawingDocument(name: 'Line', drawing: document.drawing),
        'Circle': MathDrawingDocument(
          name: 'Circle',
          drawing: document.drawing,
        ),
      });
    final before = Map<String, MathDrawingDocument>.of(storage.drawings);

    await expectLater(
      clearBackupData(
        storage: storage,
        resetSettings: () async {},
        restoreSettings: () async {},
      ),
      throwsStateError,
    );

    expect(storage.drawings.keys.toSet(), before.keys.toSet());
    for (final entry in before.entries) {
      expect(storage.drawings[entry.key]?.encode(), entry.value.encode());
    }
  });

  test('clear deletes drawings whose contents cannot be decoded', () async {
    final storage = _FailingClearStorage()
      ..failOnSecondDelete = false
      ..drawings['Quadratic'] = document
      ..unreadableNames.add('Malformed');
    var settingsReset = false;

    await clearBackupData(
      storage: storage,
      resetSettings: () async {
        settingsReset = true;
      },
      restoreSettings: () async {},
    );

    expect(settingsReset, isTrue);
    expect(await storage.listNames(), isEmpty);
  });

  test(
    'clear restores settings and drawings when settings reset fails',
    () async {
      final storage = _FailingClearStorage()
        ..failOnSecondDelete = false
        ..drawings['Quadratic'] = document;
      const previous = VisualMathAppSettings(
        language: 'en',
        theme: 'dark',
        mathematicalInput: false,
      );
      const reset = VisualMathAppSettings(
        language: 'zh',
        theme: 'system',
        mathematicalInput: true,
      );
      var current = previous;

      await expectLater(
        clearBackupData(
          storage: storage,
          resetSettings: () async {
            current = reset;
            throw StateError('Preferences unavailable');
          },
          restoreSettings: () async {
            current = previous;
          },
        ),
        throwsStateError,
      );

      expect(storage.drawings, contains('Quadratic'));
      expect(current.language, previous.language);
      expect(current.theme, previous.theme);
      expect(current.mathematicalInput, previous.mathematicalInput);
    },
  );
}
