import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math/src/models/math_drawing_file_reservation.dart';

Future<void> _reserveFromIsolate(List<Object?> arguments) async {
  final path = arguments[0]! as String;
  final sendPort = arguments[1]! as SendPort;
  final reservation = await MathDrawingFileReservation.acquire(path);
  sendPort.send(reservation != null);
  await reservation?.release();
}

Future<void> _holdReservationUntilKilled(List<Object?> arguments) async {
  final path = arguments[0]! as String;
  final sendPort = arguments[1]! as SendPort;
  final reservation = await MathDrawingFileReservation.acquire(path);
  sendPort.send(reservation != null);
  if (reservation != null) await ReceivePort().first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'atomically reserves paths across isolates and recovers stale markers',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'visual-math-reservation-',
      );
      final reservationPath =
          '${directory.path}${Platform.pathSeparator}drawing.reserve';
      final results = ReceivePort();
      final responses = StreamIterator<Object?>(results);
      final exits = ReceivePort();
      await File(reservationPath).writeAsString('');
      final recoveredPartial = await MathDrawingFileReservation.acquire(
        reservationPath,
      );
      expect(recoveredPartial, isNotNull);
      await recoveredPartial!.release();
      final reservation = await MathDrawingFileReservation.acquire(
        reservationPath,
      );
      expect(reservation, isNotNull);
      addTearDown(() async {
        await reservation?.release();
        results.close();
        exits.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      });

      await Isolate.spawn(_reserveFromIsolate, [
        reservationPath,
        results.sendPort,
      ]);
      expect(await responses.moveNext(), isTrue);
      expect(responses.current, isFalse);
      await reservation!.release();
      expect(await File(reservationPath).exists(), isFalse);

      final owner = await Isolate.spawn(_holdReservationUntilKilled, [
        reservationPath,
        results.sendPort,
      ], onExit: exits.sendPort);
      expect(await responses.moveNext(), isTrue);
      expect(responses.current, isTrue);
      owner.kill(priority: Isolate.immediate);
      await exits.first.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await responses.cancel();
      final recovered = await MathDrawingFileReservation.acquire(
        reservationPath,
      );
      expect(recovered, isNotNull);
      await recovered!.release();
    },
  );

  test(
    'does not save documents with dangling 3D relationship references',
    () async {
      const storage = MathDrawingStorage();
      final scene = [
        Object3D.point(const Point3D(0, 0, 0)).copyWith(documentId: 'point'),
        Object3D.sphere(
          center: const Point3D(0, 0, 0),
          radius: 1,
        ).copyWith(documentId: 'sphere'),
      ];
      MathDrawingSnapshot drawing({
        List<PointAttachment> attachments = const [],
        List<ConstructionDependency> dependencies = const [],
      }) => MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.sphere,
        viewport2D: Viewport.defaultViewport(),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: scene,
        pointAttachments3D: attachments,
        constructionDependencies3D: dependencies,
      );

      await expectLater(
        storage.save(
          MathDrawingDocument(
            name: 'dangling attachment',
            drawing: drawing(
              attachments: const [
                PointAttachment(pointId: 'point', targetId: 'missing-target'),
              ],
            ),
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        storage.save(
          MathDrawingDocument(
            name: 'dangling dependency',
            drawing: drawing(
              dependencies: [
                ConstructionDependency(
                  objectId: 'sphere',
                  tool: ConstructionTool.sphere,
                  inputPoints: const [Point3D(0, 0, 0)],
                  sourcePointIds: const ['missing-point'],
                  workingPlaneNormal: Vector3D.unitZ,
                  polygonSides: 6,
                ),
              ],
            ),
          ),
        ),
        throwsFormatException,
      );
    },
  );

  test('migrates legacy preference documents into app-private files', () async {
    final directory = await Directory.systemTemp.createTemp(
      'visual-math-storage-migration-',
    );
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => directory.path);
    const legacyDocumentKey = 'visual_math.documents.v1';
    SharedPreferences.setMockInitialValues({
      legacyDocumentKey: jsonEncode({
        'Legacy': MathDrawingDocument(
          name: 'Legacy',
          drawing: MathDrawingSnapshot(
            formulas: const [],
            parameters: const {},
            activeView: ViewMode.mode2D,
            activeTool: ConstructionTool.move,
            viewport2D: Viewport.defaultViewport(),
            camera3D: const Camera3D(),
            projection3D: ProjectionType.parallel,
            scene3D: const [],
          ),
        ).encode(),
      }),
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    const storage = MathDrawingStorage();
    expect(await storage.listNames(), ['Legacy']);
    expect((await storage.load('Legacy'))?.name, 'Legacy');
    expect(
      (await SharedPreferences.getInstance()).getString(legacyDocumentKey),
      isNull,
    );
  });

  test(
    'migrates old filenames and keeps case-folding collisions separate',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'visual-math-casefold-',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => directory.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await directory.exists()) await directory.delete(recursive: true);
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
      SharedPreferences.setMockInitialValues({});
      final oldDir = Directory('${directory.path}/visual_math');
      await oldDir.create();
      await File('${oldDir.path}/doc-QUFB.vm').writeAsString(
        MathDrawingDocument(name: 'AAA', drawing: drawing).encode(),
      );
      const storage = MathDrawingStorage();
      expect((await storage.load('AAA'))?.name, 'AAA');
      await storage.save(MathDrawingDocument(name: 'AA[', drawing: drawing));
      expect(await storage.listNames(), ['AAA', 'AA[']);
      final paths = oldDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.vm'))
          .map((f) => f.path.toLowerCase())
          .toSet();
      expect(paths, hasLength(2));
      expect((await storage.load('AA['))?.name, 'AA[');
      // A legacy case collision can leave a mismatched encoded filename.
      await File('${oldDir.path}/doc-QUFB.vm').writeAsString(
        MathDrawingDocument(name: 'AA[', drawing: drawing).encode(),
      );
      await storage.delete('AA[');
      expect((await storage.load('AAA'))?.name, 'AAA');
      expect(await storage.load('AA['), isNull);
      final remaining = oldDir.listSync().whereType<File>().singleWhere(
        (file) => file.path.endsWith('.vm'),
      );
      await remaining.writeAsString('damaged');
      expect(await storage.listNames(), ['AAA']);
      await expectLater(storage.load('AAA'), throwsFormatException);
      await storage.delete('AAA');
      expect(await storage.listNames(), isEmpty);
      final longName = 'a' * 180;
      final oldName = base64Url
          .encode(utf8.encode(longName))
          .replaceAll('=', '');
      await File('${oldDir.path}/doc-$oldName.vm').writeAsString(
        MathDrawingDocument(name: longName, drawing: drawing).encode(),
      );
      expect((await storage.load(longName))?.name, longName);
      await File('${oldDir.path}/doc-$oldName.vm').writeAsString(
        MathDrawingDocument(
          name: longName,
          drawing: drawing,
          extensions: const {'older': true},
        ).encode(),
      );
      final recoveredName = '$longName (recovered 1)';
      expect(await storage.listNames(), [longName, recoveredName]);
      expect((await storage.load(recoveredName))?.extensions['older'], isTrue);
      await File('${oldDir.path}/doc-$oldName.vm').writeAsString('damaged');
      final damagedName = '$longName (recovered 2)';
      expect(await storage.listNames(), [longName, recoveredName, damagedName]);
      await expectLater(storage.load(damagedName), throwsFormatException);
      await storage.delete(longName);
      expect((await storage.load(recoveredName))?.extensions['older'], isTrue);
      await storage.save(MathDrawingDocument(name: 'AAA', drawing: drawing));
      final aaaFile = oldDir.listSync().whereType<File>().firstWhere(
        (f) =>
            f.path.endsWith('.vm') &&
            f.readAsStringSync().contains('\"name\": \"AAA\"'),
      );
      await aaaFile.writeAsBytes([255]);
      await File('${oldDir.path}/doc-QUFB.vm').writeAsString(
        MathDrawingDocument(name: 'AAA', drawing: drawing).encode(),
      );
      expect(
        await storage.listNames(),
        containsAll(['AAA', 'AAA (recovered 1)']),
      );
      expect(
        (await storage.load('AAA (recovered 1)'))?.name,
        'AAA (recovered 1)',
      );
    },
  );

  test(
    'recovers interrupted overwrites without replacing completed writes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'drawing-recovery-',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => directory.path);
      SharedPreferences.setMockInitialValues({});
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      const storage = MathDrawingStorage();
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
      final original = MathDrawingDocument(name: 'Alpha', drawing: drawing);
      await storage.save(original);
      final folder = Directory('${directory.path}/visual_math');
      final target = folder.listSync().whereType<File>().singleWhere(
        (file) => file.path.endsWith('.vm'),
      );
      final backup = await target.rename('${target.path}.backup');
      expect(await storage.listNames(), ['Alpha']);
      expect((await storage.load('Alpha'))?.name, 'Alpha');
      expect(await backup.exists(), isFalse);

      await target.copy(backup.path);
      final replacement = MathDrawingDocument(
        name: 'Alpha',
        drawing: drawing,
        extensions: const {'updated': true},
      );
      await target.writeAsString(replacement.encode());
      expect((await storage.load('Alpha'))?.extensions['updated'], isTrue);
      await storage.delete('Alpha');
      expect(await storage.listNames(), isEmpty);
    },
  );

  test(
    'writes app-private .vm files and requires explicit overwrite',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'visual-math-storage-',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => directory.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await directory.exists()) await directory.delete(recursive: true);
      });

      const storage = MathDrawingStorage();
      final drawing = MathDrawingSnapshot(
        formulas: [],
        parameters: {},
        activeView: ViewMode.mode2D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: const [],
      );
      await storage.save(MathDrawingDocument(name: 'Alpha', drawing: drawing));
      expect(await storage.listNames(), ['Alpha']);
      expect((await storage.load('Alpha'))!.name, 'Alpha');
      final files = Directory('${directory.path}/visual_math')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.vm'));
      expect(files.single.path, endsWith('.vm'));
      expect(
        await files.single.readAsString(),
        contains('visual-math-drawing'),
      );
      final reservation = await MathDrawingFileReservation.acquire(
        '${files.single.path}.reserve',
      );
      expect(reservation, isNotNull);
      await reservation!.release();
      await expectLater(
        storage.save(MathDrawingDocument(name: 'Alpha', drawing: drawing)),
        throwsStateError,
      );
      final afterDuplicate = await MathDrawingFileReservation.acquire(
        '${files.single.path}.reserve',
      );
      expect(afterDuplicate, isNotNull);
      await afterDuplicate!.release();
      await storage.save(
        MathDrawingDocument(name: 'Alpha', drawing: drawing),
        overwrite: true,
      );

      final beta = MathDrawingDocument(name: 'Beta', drawing: drawing);
      Future<Object?> saveWithoutOverwrite() async {
        try {
          await storage.save(beta);
          return null;
        } catch (error) {
          return error;
        }
      }

      final concurrentResults = await Future.wait([
        saveWithoutOverwrite(),
        saveWithoutOverwrite(),
      ]);
      expect(concurrentResults.where((result) => result == null), hasLength(1));
      expect(
        concurrentResults.whereType<DuplicateDrawingException>(),
        hasLength(1),
      );
    },
  );

  test(
    'renames a drawing without changing its payload or replacing a target',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'visual-math-rename-',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await directory.delete(recursive: true);
      });
      SharedPreferences.setMockInitialValues({});
      const storage = MathDrawingStorage();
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
      await storage.save(
        MathDrawingDocument(
          name: 'Source',
          drawing: drawing,
          extensions: const {'source': true},
        ),
      );
      await storage.save(
        MathDrawingDocument(name: 'Existing', drawing: drawing),
      );
      await expectLater(
        storage.fileManagement!.rename('Source', 'Existing'),
        throwsA(isA<DuplicateDrawingException>()),
      );
      expect((await storage.load('Source'))?.extensions, {'source': true});
      expect((await storage.load('Existing'))?.extensions, isEmpty);
      final sourceFile = Directory('${directory.path}/visual_math')
          .listSync()
          .whereType<File>()
          .singleWhere(
            (f) =>
                f.path.endsWith('.vm') &&
                f.readAsStringSync().contains('Source'),
          );
      final source = sourceFile.readAsStringSync().replaceFirst(
        '{',
        '{"opaque":900719925474099312345,',
      );
      await sourceFile.writeAsString(source);

      expect(await storage.fileManagement!.copy('Source', 'Copied'), isTrue);
      await expectLater(
        storage.fileManagement!.copy('Source', 'Copied'),
        throwsA(isA<DuplicateDrawingException>()),
      );
      expect((await storage.load('Copied'))?.name, 'Copied');
      expect(await storage.listNames(), ['Copied', 'Existing', 'Source']);
      final copiedPayloads = Directory('${directory.path}/visual_math')
          .listSync()
          .whereType<File>()
          .where(
            (f) => f.path.endsWith('.vm') && f.readAsStringSync() == source,
          );
      expect(copiedPayloads, hasLength(2));

      final copy = copiedPayloads.singleWhere(
        (file) => File('${file.path}.name').readAsStringSync() == 'Copied',
      );
      await Directory('${copy.path}.reserve').create();
      await storage.delete('Copied');
      expect(await storage.load('Copied'), isNull);
      final lock = File('${copy.path}.reserve.lock');
      await lock.delete();
      await Directory(lock.path).create();
      await copy.writeAsString(source);
      await File('${copy.path}.name').writeAsString('Copied');
      await storage.delete('Copied');
      expect(await storage.load('Copied'), isNull);

      expect(await storage.fileManagement!.rename('Source', 'Renamed'), isTrue);
      expect(
        await storage.fileManagement!.rename('Source', 'Another'),
        isFalse,
      );
      expect(await storage.listNames(), ['Existing', 'Renamed']);
      final renamed = await storage.load('Renamed');
      expect(renamed?.name, 'Renamed');
      expect(renamed?.extensions, {'source': true});
      expect(renamed?.drawing.formulas.single.rawExpression, 'x^2');
      expect(
        Directory('${directory.path}/visual_math')
            .listSync()
            .whereType<File>()
            .any(
              (f) => f.path.endsWith('.vm') && f.readAsStringSync() == source,
            ),
        isTrue,
      );
    },
  );

  test('rejects blank document names before touching storage', () async {
    final directory = await Directory.systemTemp.createTemp(
      'visual-math-invalid-name-',
    );
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => directory.path);
    SharedPreferences.setMockInitialValues({});
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    const storage = MathDrawingStorage();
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
    for (final name in ['', '   ']) {
      await expectLater(
        storage.save(MathDrawingDocument(name: name, drawing: drawing)),
        throwsFormatException,
      );
    }
    expect(Directory('${directory.path}/visual_math').existsSync(), isFalse);
  });
}
