@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_browser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_web/shared_preferences_web.dart';
import 'package:visual_math/src/models/math_drawing_storage_web.dart'
    as backend;
import 'package:visual_math/visual_math.dart';
import 'package:web/web.dart' as web;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'IndexedDB rename preserves the latest revision from a second connection',
    () async {
      final database = await idbFactoryBrowser.open(
        'visual_math_documents',
        version: 1,
        onUpgradeNeeded: (event) =>
            event.database.createObjectStore('drawings'),
      );
      addTearDown(() async {
        final clear = database.transaction('drawings', idbModeReadWrite);
        await clear.objectStore('drawings').clear();
        await clear.completed;
        database.close();
      });
      final drawing = MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: const [],
      );
      const storage = MathDrawingStorage();
      const legacyKey = 'visual_math.documents.v1';
      SharedPreferencesPlugin.registerWith(null);
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        legacyKey,
        jsonEncode({
          'Removed by another tab': MathDrawingDocument(
            name: 'Removed by another tab',
            drawing: drawing,
          ).encode(),
        }),
      );
      // Another tab finished migration and removed the legacy index while
      // this app still has the previous SharedPreferences value cached.
      web.window.localStorage.removeItem('flutter.$legacyKey');
      expect(preferences.getString(legacyKey), isNotNull);
      expect(await storage.listNames(), isEmpty);
      await storage.save(
        MathDrawingDocument(name: 'Original', drawing: drawing),
      );
      await storage.save(
        MathDrawingDocument(name: 'Existing', drawing: drawing),
      );
      await expectLater(
        storage.fileManagement!.rename('Original', 'Existing'),
        throwsA(isA<DuplicateDrawingException>()),
      );
      final edited = MathDrawingDocument(
        name: 'Original',
        drawing: drawing,
        extensions: const {'revision': 2},
      ).encode().replaceFirst('{', '{"opaque":900719925474099312345,');
      final transaction = database.transaction('drawings', idbModeReadWrite);
      final updated = transaction
          .objectStore('drawings')
          .put(edited, 'Original');
      final renamed = storage.fileManagement!.rename('Original', 'Renamed');
      await updated;
      await transaction.completed;
      expect(await renamed, isTrue);
      expect(await storage.listNames(), ['Existing', 'Renamed']);
      expect((await storage.load('Renamed'))?.name, 'Renamed');
      expect((await storage.load('Renamed'))?.extensions, {'revision': 2});
      expect(await backend.loadDocumentSource('Renamed'), edited);
      expect(await storage.fileManagement!.copy('Renamed', 'Copied'), isTrue);
      await expectLater(
        storage.fileManagement!.copy('Renamed', 'Existing'),
        throwsA(isA<DuplicateDrawingException>()),
      );
      expect(await storage.listNames(), ['Copied', 'Existing', 'Renamed']);
      expect((await storage.load('Copied'))?.name, 'Copied');
      expect(await backend.loadDocumentSource('Copied'), edited);
      final previous = (await storage.load('Copied'))!;
      final changed = MathDrawingDocument(name: 'Copied', drawing: drawing);
      expect(await storage.saveIfCurrent(changed, previous), isTrue);
      expect(await storage.saveIfCurrent(previous, previous), isFalse);
      expect((await storage.load('Copied'))!.extensions, isEmpty);
    },
  );
}
