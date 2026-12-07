import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'preserves a saved drawing when an overwrite has invalid opacity',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'visual-math-storage-opacity-',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => directory.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await directory.delete(recursive: true);
      });
      SharedPreferences.setMockInitialValues({});
      const storage = MathDrawingStorage();

      MathDrawingDocument document(double opacity) => MathDrawingDocument(
        name: 'Drawing',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode3D,
          activeTool: ConstructionTool.point,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: [Object3D.point(const Point3D(1, 2, 3), opacity: opacity)],
        ),
      );

      final original = document(0.5);
      await storage.save(original);
      final target = Directory('${directory.path}/visual_math')
          .listSync()
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('.vm'));
      final savedBytes = await target.readAsBytes();

      await expectLater(
        storage.save(document(1.01), overwrite: true),
        throwsFormatException,
      );

      expect(await target.readAsBytes(), savedBytes);
      final restored = await storage.load(original.name);
      expect(restored?.drawing.scene3D.single.opacity, 0.5);
    },
  );
}
