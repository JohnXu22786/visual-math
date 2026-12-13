import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('missing root is a safe empty audit and is not created', () async {
    final parent = await Directory.systemTemp.createTemp('vm-audit-empty-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => parent.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await parent.exists()) await parent.delete(recursive: true);
    });

    var progressCallbacks = 0;
    final result = await const MathDrawingStoreAuditor().audit(
      onProgress: (_) {
        progressCallbacks++;
        throw StateError('presentation listener failed');
      },
    );
    expect(result.canContinue, isTrue);
    expect(result.documents, isEmpty);
    expect(progressCallbacks, 1);
    expect(Directory('${parent.path}/visual_math').existsSync(), isFalse);
  });

  test('audits legacy desktop drawings without migrating them', () async {
    final parent = await Directory.systemTemp.createTemp('vm-audit-legacy-');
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
    final legacy = Directory('${documents.path}/visual_math')..createSync();
    final data = utf8.encode('{damaged legacy drawing');
    final drawing = File('${legacy.path}/old.vm')..writeAsBytesSync(data);
    await File('${drawing.path}.name').writeAsString('Old drawing');
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await parent.exists()) await parent.delete(recursive: true);
    });

    final result = await const MathDrawingStoreAuditor().audit();

    expect(result.canContinue, isTrue);
    expect(result.documents, hasLength(1));
    expect(result.documents.single.name, 'Old drawing');
    expect(result.documents.single.isValid, isFalse);
    expect(await drawing.readAsBytes(), data);
    expect(Directory('${support.path}/visual_math').existsSync(), isFalse);
  });

  test('blocks an unsafe legacy migration marker path', () async {
    final parent = await Directory.systemTemp.createTemp('vm-audit-marker-');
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
    final store = Directory('${support.path}/visual_math')..createSync();
    Directory('${store.path}/.legacy-documents-migrated-v1').createSync();
    final legacy = Directory('${documents.path}/visual_math')..createSync();
    final data = utf8.encode('{still pending');
    await File('${legacy.path}/old.vm').writeAsBytes(data);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await parent.exists()) await parent.delete(recursive: true);
    });

    final result = await const MathDrawingStoreAuditor().audit();

    expect(result.canContinue, isFalse);
    expect(result.findings.single.code, 'store_unavailable');
  });

  test(
    'reports storage boundary lookup failure as blocking and safely',
    () async {
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(code: 'private_path_failure');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final result = await const MathDrawingStoreAuditor().audit();
      expect(result.canContinue, isFalse);
      expect(result.findings.single.severity, DrawingAuditSeverity.blocking);
      expect(
        result.findings.single.message,
        isNot(contains('private_path_failure')),
      );
    },
  );

  test('blocks when the drawing root exists as a file', () async {
    final parent = await Directory.systemTemp.createTemp('vm-audit-root-file-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => parent.path);
    await File('${parent.path}/visual_math').writeAsString('not a directory');
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await parent.exists()) await parent.delete(recursive: true);
    });

    final result = await const MathDrawingStoreAuditor().audit();
    expect(result.canContinue, isFalse);
    expect(result.findings.single.severity, DrawingAuditSeverity.blocking);
  });

  test('reports a linked drawing without following its target', () async {
    final parent = await Directory.systemTemp.createTemp('vm-audit-link-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => parent.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await parent.exists()) await parent.delete(recursive: true);
    });
    final store = Directory('${parent.path}/visual_math')..createSync();
    final target = File('${parent.path}/outside.vm')
      ..writeAsStringSync('{bad}');
    Link('${store.path}/drawing.vm').createSync(target.path);

    final result = await const MathDrawingStoreAuditor().audit();
    expect(result.canContinue, isTrue);
    expect(result.documents, hasLength(1));
    expect(result.documents.single.isValid, isFalse);
    expect(target.readAsStringSync(), '{bad}');
  });

  test('does not follow linked name metadata outside the store', () async {
    final parent = await Directory.systemTemp.createTemp('vm-audit-name-link-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => parent.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await parent.exists()) await parent.delete(recursive: true);
    });
    final store = Directory('${parent.path}/visual_math')..createSync();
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
    final document = MathDrawingDocument(
      name: 'Inside store',
      drawing: drawing,
    );
    await File('${store.path}/drawing.vm').writeAsString(document.encode());
    final external = File('${parent.path}/external-name')
      ..writeAsStringSync('Outside secret');
    Link('${store.path}/drawing.vm.name').createSync(external.path);

    final result = await const MathDrawingStoreAuditor().audit();
    expect(result.documents.single.name, 'Inside store');
    expect(result.documents.single.isValid, isFalse);
    expect(result.documents.single.finding?.code, 'unsafe_document_metadata');
    expect(external.readAsStringSync(), 'Outside secret');
  });

  test(
    'separates valid and malformed drawings without changing bytes',
    () async {
      final parent = await Directory.systemTemp.createTemp('vm-audit-files-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => parent.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await parent.exists()) await parent.delete(recursive: true);
      });
      final store = Directory('${parent.path}/visual_math')..createSync();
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
      final valid = utf8.encode(
        MathDrawingDocument(name: 'Good', drawing: drawing).encode(),
      );
      final invalid = utf8.encode('{broken');
      await File('${store.path}/good.vm').writeAsBytes(valid);
      await File('${store.path}/bad.vm').writeAsBytes(invalid);
      await File('${store.path}/good.vm.name').writeAsString('Good');
      await File('${store.path}/bad.vm.name').writeAsString('Bad');
      final before = store.listSync().map((entry) => entry.path).toSet();

      final progress = <MathDrawingStoreAuditProgress>[];
      final result = await const MathDrawingStoreAuditor().audit(
        onProgress: progress.add,
      );
      expect(result.canContinue, isTrue);
      expect(result.documents.map((document) => document.isValid), [
        false,
        true,
      ]);
      expect(result.documents.map((document) => document.name), [
        'Bad',
        'Good',
      ]);
      expect(
        progress.map(
          (event) => [event.completedDocuments, event.totalDocuments],
        ),
        [
          [0, 2],
          [1, 2],
          [2, 2],
        ],
      );
      expect(await File('${store.path}/good.vm').readAsBytes(), valid);
      expect(await File('${store.path}/bad.vm').readAsBytes(), invalid);
      expect(store.listSync().map((entry) => entry.path).toSet(), before);
    },
  );

  test(
    'flags newer drawing versions without blocking valid documents',
    () async {
      SharedPreferences.setMockInitialValues({});
      final parent = await Directory.systemTemp.createTemp('vm-audit-version-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => parent.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await parent.exists()) await parent.delete(recursive: true);
      });
      final store = Directory('${parent.path}/visual_math')..createSync();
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
      final valid = MathDrawingDocument(name: 'Current', drawing: drawing);
      final newerJson = jsonDecode(valid.encode()) as Map<String, dynamic>;
      newerJson['name'] = 'Newer';
      newerJson['version'] = MathDrawingDocument.formatVersion + 1;
      final newer = jsonEncode(newerJson);
      await File('${store.path}/current.vm').writeAsString(valid.encode());
      await File('${store.path}/newer.vm').writeAsString(newer);
      await File('${store.path}/current.vm.name').writeAsString('Current');
      await File('${store.path}/newer.vm.name').writeAsString('Newer');

      final result = await const MathDrawingStoreAuditor().audit();

      expect(result.documents.map((document) => document.name), [
        'Current',
        'Newer',
      ]);
      expect(result.documents.first.isValid, isTrue);
      expect(result.documents.last.isValid, isFalse);
      expect(
        result.documents.last.finding?.code,
        'unsupported_document_version',
      );
      expect(
        MathDrawingDocument.decode(
          await File('${store.path}/current.vm').readAsString(),
        ).name,
        'Current',
      );
      expect(await File('${store.path}/newer.vm').readAsString(), newer);
    },
  );
}
