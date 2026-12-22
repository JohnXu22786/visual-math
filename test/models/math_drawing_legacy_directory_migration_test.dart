import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/src/models/math_drawing_storage_native.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'retries legacy directory migration after a destination write failure',
    () async {
      final parent = await Directory.systemTemp.createTemp('vm-legacy-retry-');
      SharedPreferences.setMockInitialValues({});
      final support = Directory('${parent.path}/support')..createSync();
      final documents = Directory('${parent.path}/documents')..createSync();
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            return switch (call.method) {
              'getApplicationSupportDirectory' => support.path,
              'getApplicationDocumentsDirectory' => documents.path,
              _ => null,
            };
          });
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await parent.exists()) await parent.delete(recursive: true);
      });

      const name = 'Legacy drawing';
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
      final source = MathDrawingDocument(name: name, drawing: drawing).encode();
      final encodedName = base64Url
          .encode(utf8.encode(name))
          .replaceAll('=', '');
      final legacy = Directory('${documents.path}/visual_math')..createSync();
      final legacyFile = File('${legacy.path}/doc-$encodedName.vm');
      await legacyFile.writeAsString(source);
      final destination = Directory('${support.path}/visual_math')
        ..createSync();
      final blockedTarget = Directory('${destination.path}/doc-$encodedName.vm')
        ..createSync();

      await expectLater(
        const MathDrawingStorage().listNames(),
        throwsA(isA<FileSystemException>()),
      );
      expect(await legacyFile.readAsString(), source);
      expect(
        await File('${destination.path}/.legacy-documents-migrated-v1')
            .exists(),
        isFalse,
      );

      await blockedTarget.delete();
      const storage = MathDrawingStorage();
      expect(await storage.listNames(), [name]);
      expect((await storage.load(name))?.encode(), source);
      expect(await legacyFile.readAsString(), source);
      expect(
        await File('${destination.path}/.legacy-documents-migrated-v1')
            .readAsString(),
        'done',
      );
    },
  );

  Future<void> verifyCollision({bool? reverse}) async {
    SharedPreferences.setMockInitialValues({});
    final parent = await Directory.systemTemp.createTemp(
      'vm-legacy-collision-',
    );
    final support = Directory('${parent.path}/support')..createSync();
    final documents = Directory('${parent.path}/documents')..createSync();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return switch (call.method) {
            'getApplicationSupportDirectory' => support.path,
            'getApplicationDocumentsDirectory' => documents.path,
            _ => null,
          };
        });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await parent.exists()) await parent.delete(recursive: true);
    });

    const name = 'Same name';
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
    final legacy = MathDrawingDocument(
      name: name,
      drawing: drawing,
      extensions: const {'legacy': true},
    ).encode();
    final current = MathDrawingDocument(
      name: name,
      drawing: drawing,
      extensions: const {'current': true},
    ).encode();
    final occupiedRecovery = MathDrawingDocument(
      name: '$name (recovered 1)',
      drawing: drawing,
      extensions: const {'occupied': true},
    ).encode();
    final encodedName = base64Url
        .encode(utf8.encode(name))
        .replaceAll('=', '');
    final legacyDirectory = Directory('${documents.path}/visual_math')
      ..createSync();
    final sourceFile = File('${legacyDirectory.path}/doc-$encodedName.vm');
    await sourceFile.writeAsString(legacy);
    final encodedRecoveryName = base64Url
        .encode(utf8.encode('$name (recovered 1)'))
        .replaceAll('=', '');
    final occupiedFile = File(
      '${legacyDirectory.path}/doc-$encodedRecoveryName.vm',
    );
    await occupiedFile.writeAsString(occupiedRecovery);
    final destination = Directory('${support.path}/visual_math')
      ..createSync();
    await File('${destination.path}/doc-$encodedName.vm')
        .writeAsString(current);

    final marker = File('${destination.path}/.legacy-documents-migrated-v1');
    if (reverse != null) {
      final files = reverse
          ? [occupiedFile, sourceFile]
          : [sourceFile, occupiedFile];
      await copyLegacyDirectoryFilesForTesting(files, destination, marker);
      // Re-enter the real copy routine with the same bytes, as after a crash.
      await marker.delete();
      await copyLegacyDirectoryFilesForTesting(files, destination, marker);
    }
    expect(await const MathDrawingStorage().listNames(), [
      name,
      '$name (recovered 1)',
      '$name (recovered 2)',
    ]);
    final storage = const MathDrawingStorage();
    expect((await storage.load(name))?.extensions['current'], isTrue);
    expect(
      (await storage.load('$name (recovered 1)'))?.extensions['occupied'],
      isTrue,
    );
    expect(
      (await storage.load('$name (recovered 2)'))?.extensions['legacy'],
      isTrue,
    );
    expect(await sourceFile.readAsString(), legacy);
    expect(await occupiedFile.readAsString(), occupiedRecovery);
    expect(await marker.readAsString(), 'done');
  }

  test(
    'atomically preserves colliding legacy drawings as recovered copies',
    verifyCollision,
  );
  test('reserves source names when the original collides first', () async {
    await verifyCollision(reverse: false);
  });
  test('reserves source names when the recovery sibling arrives first', () async {
    await verifyCollision(reverse: true);
  });
}
