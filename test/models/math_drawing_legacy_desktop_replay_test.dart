import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_linux/path_provider_linux.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_linux/shared_preferences_linux.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:visual_math/src/models/math_drawing_storage_native.dart'
    as backend;
import 'package:visual_math/visual_math.dart';

class _PreferencesPath extends PathProviderLinux {
  _PreferencesPath(this.path);

  final String path;
  bool temporarilyUnavailable = false;
  Future<void> Function()? beforeNextLookup;

  @override
  Future<String?> getApplicationSupportPath() async {
    if (temporarilyUnavailable) {
      temporarilyUnavailable = false;
      return null;
    }
    final callback = beforeNextLookup;
    beforeNextLookup = null;
    await callback?.call();
    return path;
  }
}

class _DrawingPaths extends PathProviderPlatform {
  _DrawingPaths(this.support, this.documents);

  final String support;
  final String documents;

  @override
  Future<String?> getApplicationSupportPath() async => support;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;
}

SharedPreferencesLinux _freshStore(String support) =>
    SharedPreferencesLinux()..pathProvider = _PreferencesPath(support);

const _prefix = 'host.';
const _legacyKey = 'visual_math.documents.v1';
const _themeKey = 'visual_math.example.theme';
const _mathModeKey = 'visual_math.example.mathMode';
const _inFlightKey = 'visual_math.example.inFlight';

void _setPreferenceNamespace() {
  SharedPreferences.setPrefix(
    _prefix,
    allowList: {
      '$_prefix$_legacyKey',
      '$_prefix$_themeKey',
      '$_prefix$_mathModeKey',
      '$_prefix$_inFlightKey',
    },
  );
}

Future<Map<String, Object>> _persistedPreferences(
  SharedPreferencesLinux store,
) => store.getAllWithParameters(
  GetAllParameters(filter: PreferencesFilter(prefix: '')),
);

Future<List<String>> _listFromNewApp(
  String support,
  String documents, {
  bool customPrefix = true,
}) => Isolate.run(() {
  PathProviderPlatform.instance = _DrawingPaths(support, documents);
  SharedPreferencesStorePlatform.instance = _freshStore(support);
  if (customPrefix) _setPreferenceNamespace();
  return const MathDrawingStorage().listNames();
});

Future<Map<String, Object>> _writeAfterColdFiles(
  String support,
  String documents,
) => Isolate.run(() async {
  PathProviderPlatform.instance = _DrawingPaths(support, documents);
  final paths = _PreferencesPath(support);
  SharedPreferencesStorePlatform.instance = SharedPreferencesLinux()
    ..pathProvider = paths;
  _setPreferenceNamespace();
  final file = File('$support/shared_preferences.json');
  final original = await file.readAsString();
  paths.beforeNextLookup = () async {
    paths.beforeNextLookup = () => file.writeAsString('').then((_) {});
  };
  try {
    await const MathDrawingStorage().listNames();
  } finally {
    paths.beforeNextLookup = null;
    await file.writeAsString(original);
  }
  final preferences = await SharedPreferences.getInstance();
  await preferences.setString(_themeKey, 'system');
  return _persistedPreferences(_freshStore(support));
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a stale desktop settings write cannot replay finished drawing imports', () async {
    final directory = await Directory.systemTemp.createTemp(
      'drawing-legacy-desktop-replay-',
    );
    final support = (await Directory(
      '${directory.path}/support',
    ).create()).path;
    final documents = (await Directory(
      '${directory.path}/documents',
    ).create()).path;
    final originalPaths = PathProviderPlatform.instance;
    final originalStore = SharedPreferencesStorePlatform.instance;
    PathProviderPlatform.instance = _DrawingPaths(support, documents);
    addTearDown(() async {
      PathProviderPlatform.instance = originalPaths;
      SharedPreferencesStorePlatform.instance = originalStore;
      SharedPreferences.resetStatic();
      await directory.delete(recursive: true);
    });

    const deleted = 'Deleted drawing';
    const renamed = 'Renamed drawing';
    const newName = 'New name';
    const matched = 'Existing exact drawing';
    const pending = 'Unmigrated drawing';
    const untouched = 'Untouched legacy drawing';
    const recovered = '$untouched (recovered 1)';
    const completed = [newName, pending, untouched, recovered];
    final drawing = MathDrawingSnapshot(
      formulas: const [FormulaEntry(rawExpression: 'x^2')],
      parameters: const {},
      activeView: ViewMode.mode2D,
      activeTool: ConstructionTool.move,
      viewport2D: Viewport.defaultViewport(),
      camera3D: const Camera3D(),
      projection3D: ProjectionType.parallel,
      scene3D: const [],
    );
    final legacyDrawing = {
      for (final name in [deleted, renamed, matched, pending, untouched])
        name: MathDrawingDocument(name: name, drawing: drawing).encode(),
    };
    final otherApp = _freshStore(support);
    const excluded = 'Excluded namespace';
    await otherApp.setValue(
      'String',
      'flutter.$_legacyKey',
      jsonEncode({
        excluded: MathDrawingDocument(
          name: excluded,
          drawing: drawing,
        ).encode(),
      }),
    );
    await otherApp.setValue('String', '$_prefix$_themeKey', 'light');
    final originalIndex = jsonEncode(legacyDrawing);
    await otherApp.setValue('String', '$_prefix$_legacyKey', originalIndex);

    final waitingPaths = _PreferencesPath(support);
    final waitingStore = SharedPreferencesLinux()..pathProvider = waitingPaths;
    SharedPreferencesStorePlatform.instance = waitingStore;
    _setPreferenceNamespace();
    final homePreferences = await SharedPreferences.getInstance();
    expect(homePreferences.getString(_legacyKey), originalIndex);
    expect(homePreferences.getString(_themeKey), 'light');

    // The other app imports two drawings, recognizes an existing exact
    // match, and then fails before publishing the next drawing.
    await backend.saveDocument(
      MathDrawingDocument(name: matched, drawing: drawing),
      overwrite: false,
    );
    final edited = MathDrawingDocument(
      name: untouched,
      drawing: drawing,
      extensions: const {'edited': true},
    );
    await backend.saveDocument(edited, overwrite: false);
    final blockedPath = Directory(
      '$support/visual_math/hash-${sha256.convert(utf8.encode(pending))}.vm.name',
    );
    await blockedPath.create();
    await expectLater(
      _listFromNewApp(support, documents),
      throwsA(isA<FileSystemException>()),
    );
    expect(await backend.listDocumentNames(), [
      deleted,
      matched,
      renamed,
      untouched,
    ]);
    await blockedPath.delete();
    // An app that already has Files open can edit the two published drawings.
    await backend.deleteDocument(deleted);
    await backend.deleteDocument(matched);
    expect(
      await backend.transferDocument(renamed, newName, move: true),
      isTrue,
    );

    // A preference write from the waiting app rewrites its whole cached index.
    expect(await homePreferences.setBool(_mathModeKey, true), isTrue);
    expect(
      await waitingStore.setValue('String', '$_prefix$_themeKey', 'system'),
      isTrue,
    );
    final latest = _freshStore(support);
    expect(
      (await _persistedPreferences(latest))['$_prefix$_legacyKey'],
      originalIndex,
    );
    expect(
      await latest.setValue('String', '$_prefix$_themeKey', 'dark'),
      isTrue,
    );
    final settingsBeforeFiles = await _persistedPreferences(latest);

    // The desktop plugin can truncate the file during a concurrent write.
    // An inconclusive Files entry must not suppress a later import attempt.
    final preferencesFile = File('$support/shared_preferences.json');
    final savedPreferences = await preferencesFile.rename(
      '${preferencesFile.path}.saved',
    );
    final blockedPreferences = await Directory(preferencesFile.path).create();
    expect(await const MathDrawingStorage().listNames(), [newName, untouched]);
    await blockedPreferences.delete();
    await savedPreferences.rename(preferencesFile.path);
    final previousContents = await preferencesFile.readAsString();
    waitingPaths.temporarilyUnavailable = true;
    expect(await const MathDrawingStorage().listNames(), [newName, untouched]);
    expect(waitingPaths.temporarilyUnavailable, isFalse);
    waitingPaths.beforeNextLookup = () async {
      throw FileSystemException('Cannot access preferences', support);
    };
    expect(await const MathDrawingStorage().listNames(), [newName, untouched]);
    for (final incomplete in ['', '{"$_prefix$_legacyKey":']) {
      await preferencesFile.writeAsString(incomplete);
      expect(await const MathDrawingStorage().listNames(), [
        newName,
        untouched,
      ]);
    }
    await preferencesFile.writeAsString(previousContents);

    // Hold an ordinary setting write inside the plugin across migration. A
    // later write must keep this update after it finishes.
    final writing = Completer<void>();
    final resumeWrite = Completer<void>();
    waitingPaths.beforeNextLookup = () async {
      writing.complete();
      await resumeWrite.future;
    };
    final write = homePreferences.setBool(_inFlightKey, true);
    await writing.future;
    try {
      const storage = MathDrawingStorage();
      expect(await storage.listNames(), completed);
      expect(await backend.loadDocumentSource(newName), legacyDrawing[renamed]);
      expect(await backend.loadDocumentSource(untouched), edited.encode());
      expect(
        await backend.loadDocumentSource(recovered),
        legacyDrawing[untouched],
      );
      expect(
        await _persistedPreferences(_freshStore(support)),
        settingsBeforeFiles,
      );
      expect(homePreferences.getString(_themeKey), 'light');
    } finally {
      resumeWrite.complete();
      await write;
    }
    expect(await homePreferences.setString(_themeKey, 'dark'), isTrue);
    expect(
      (await _persistedPreferences(
        _freshStore(support),
      ))['$_prefix$_inFlightKey'],
      isTrue,
    );

    // Files must not prime a cold platform cache from a second partial read.
    final coldSettings = await _writeAfterColdFiles(support, documents);
    expect(coldSettings['$_prefix$_inFlightKey'], isTrue);
    expect(coldSettings['$_prefix$_themeKey'], 'system');

    // A restarted app can list the completed imports without a writable lock.
    final lock = File(
      '$support/visual_math/.legacy-drawing-preferences.reserve.lock',
    );
    await lock.delete();
    await Directory(lock.path).create();
    expect(await _listFromNewApp(support, documents), completed);

    // The same name and payload in a separate preferences namespace form a
    // distinct legacy entry. The other namespace's receipt cannot hide it.
    await Directory(lock.path).delete();
    expect(
      await _freshStore(support).setValue(
        'String',
        'flutter.$_legacyKey',
        jsonEncode({deleted: legacyDrawing[deleted]}),
      ),
      isTrue,
    );
    expect(await _listFromNewApp(support, documents, customPrefix: false), [
      deleted,
      ...completed,
    ]);
  }, skip: !Platform.isLinux);
}
