import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/src/models/math_drawing_storage_native.dart'
    as backend;
import 'package:visual_math/visual_math.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keeps drawings usable when the legacy index is not a string', () async {
    final directory = await Directory.systemTemp.createTemp(
      'drawing-legacy-preference-',
    );
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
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
    await backend.saveDocument(
      MathDrawingDocument(name: 'Existing', drawing: drawing),
      overwrite: false,
    );

    const legacyKey = 'visual_math.documents.v1';
    SharedPreferences.setMockInitialValues({legacyKey: 42});

    const storage = MathDrawingStorage();
    expect(await storage.listNames(), ['Existing']);
    expect((await storage.load('Existing'))?.name, 'Existing');
    await storage.save(MathDrawingDocument(name: 'New', drawing: drawing));
    expect((await storage.load('New'))?.name, 'New');
    await storage.delete('Existing');
    expect(await storage.load('Existing'), isNull);
    expect(await storage.listNames(), ['New']);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.get(legacyKey), 42);
  });
}
