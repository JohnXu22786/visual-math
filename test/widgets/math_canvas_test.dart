import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math/src/models/math_2d_construction.dart';

ScaleGestureRecognizer canvasScaleRecognizer(WidgetTester tester) {
  final factory = tester
      .widgetList<RawGestureDetector>(
        find.descendant(
          of: find.byType(MathCanvas),
          matching: find.byType(RawGestureDetector),
        ),
      )
      .expand((widget) => widget.gestures.values)
      .whereType<GestureRecognizerFactory<ScaleGestureRecognizer>>()
      .single;
  final recognizer = factory.constructor();
  factory.initializer(recognizer);
  addTearDown(recognizer.dispose);
  return recognizer;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('grid tick labels preserve enough precision to distinguish ticks', () {
    final canvas = TestRecordingCanvas();
    const size = Size(400, 400);
    const xMin = 0.9;
    const xMax = 1.3;
    const GraphPainter(
      xMin: xMin,
      xMax: xMax,
      yMin: -0.2,
      yMax: 0.2,
    ).paint(canvas, size);

    final labels = <double, double>{};
    for (final record in canvas.invocations) {
      final call = record.invocation;
      if (call.memberName != #drawParagraph) continue;
      final paragraph = call.positionalArguments[0] as ui.Paragraph;
      final offset = call.positionalArguments[1] as Offset;
      if ((offset.dy - 204).abs() > 0.01) continue;
      final centerX = offset.dx + paragraph.longestLine / 2;
      labels[centerX] = paragraph.longestLine;
    }

    double labelWidthAt(double value) {
      final centerX = (value - xMin) / (xMax - xMin) * size.width;
      return labels.entries
          .singleWhere((entry) => (entry.key - centerX).abs() < 0.01)
          .value;
    }

    expect(labelWidthAt(1.05), isNot(labelWidthAt(1.1)));
  });

  test('very fine grid labels preserve adjacent tick values', () {
    final canvas = TestRecordingCanvas();
    const size = Size(400, 400);
    const xMin = 1.1e-10 - 1e-24;
    const xMax = xMin + 8e-21;
    const GraphPainter(
      xMin: xMin,
      xMax: xMax,
      yMin: -4e-21,
      yMax: 4e-21,
    ).paint(canvas, size);

    final labels = <(double, double)>[];
    for (final record in canvas.invocations) {
      final call = record.invocation;
      if (call.memberName != #drawParagraph) continue;
      final paragraph = call.positionalArguments[0] as ui.Paragraph;
      final offset = call.positionalArguments[1] as Offset;
      if ((offset.dy - 204).abs() > 0.01) continue;
      final centerX = offset.dx + paragraph.longestLine / 2;
      if (centerX >= 0 && centerX <= 100) {
        labels.add((centerX, paragraph.longestLine));
      }
    }
    labels.sort((a, b) => a.$1.compareTo(b.$1));

    expect(labels, hasLength(2));
    expect(labels[0].$2, isNot(labels[1].$2));
  });

  test('near-zero fine grid labels preserve nonzero ticks', () {
    final canvas = TestRecordingCanvas();
    const size = Size(400, 400);
    const GraphPainter(
      xMin: -2e-20,
      xMax: 2e-20,
      yMin: -2e-20,
      yMax: 2e-20,
    ).paint(canvas, size);

    final labels = <(double, double)>[];
    for (final record in canvas.invocations) {
      final call = record.invocation;
      if (call.memberName != #drawParagraph) continue;
      final paragraph = call.positionalArguments[0] as ui.Paragraph;
      final offset = call.positionalArguments[1] as Offset;
      if ((offset.dy - 204).abs() > 0.01) continue;
      final centerX = offset.dx + paragraph.longestLine / 2;
      if (centerX >= 0 && centerX <= 100) {
        labels.add((centerX, paragraph.longestLine));
      }
    }
    labels.sort((a, b) => a.$1.compareTo(b.$1));

    expect(labels, hasLength(2));
    expect(labels[0].$2, isNot(labels[1].$2));
  });

  test('large integral grid labels do not overflow through int conversion', () {
    final canvas = TestRecordingCanvas();
    const GraphPainter(
      xMin: 1e20,
      xMax: 1e20 + 2e16,
      yMin: -1e15,
      yMax: 1e15,
    ).paint(canvas, const Size(400, 400));

    final expectedLabel = TextPainter(
      text: const TextSpan(
        text: '100000000000000000000',
        style: TextStyle(fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelWidths = canvas.invocations
        .where((record) => record.invocation.memberName == #drawParagraph)
        .map(
          (record) => (record.invocation.positionalArguments[0] as ui.Paragraph)
              .longestLine,
        );

    expect(labelWidths, contains(expectedLabel.width));
  });

  test('zero grid lines remain visible when axes are hidden', () {
    for (final showAxes in [false, true]) {
      for (final showGrid in [false, true]) {
        final canvas = TestRecordingCanvas();
        GraphPainter(
          xMin: -10,
          xMax: 10,
          yMin: -10,
          yMax: 10,
          showAxes: showAxes,
          showGrid: showGrid,
          gridColor: Colors.red.shade500,
          axisColor: Colors.blue.shade500,
        ).paint(canvas, const Size(200, 200));
        for (final endpoints in [
          (const Offset(100, 0), const Offset(100, 200)),
          (const Offset(0, 100), const Offset(200, 100)),
        ]) {
          final lines = canvas.invocations
              .map((record) => record.invocation)
              .where(
                (call) =>
                    call.memberName == #drawLine &&
                    call.positionalArguments[0] == endpoints.$1 &&
                    call.positionalArguments[1] == endpoints.$2,
              )
              .toList();
          expect(lines, hasLength(showAxes || showGrid ? 1 : 0));
          if (lines.isNotEmpty) {
            expect(
              (lines.single.positionalArguments[2] as Paint).color.toARGB32(),
              (showAxes ? Colors.blue.shade500 : Colors.red.shade500)
                  .toARGB32(),
            );
          }
        }
      }
    }
  });

  test('offscreen axes keep fallback tick labels inside the canvas', () {
    const size = Size(200, 200);
    final narrow = TestRecordingCanvas();
    const GraphPainter(
      xMin: 1000000000,
      xMax: 1000000020,
      yMin: 1000000000,
      yMax: 1000000020,
    ).paint(narrow, const Size(50, 50));
    for (final record in narrow.invocations) {
      final call = record.invocation;
      if (call.memberName != #drawParagraph) continue;
      final paragraph = call.positionalArguments[0] as ui.Paragraph;
      final offset = call.positionalArguments[1] as Offset;
      expect(offset.dx + paragraph.longestLine, lessThanOrEqualTo(50));
      expect(offset.dy + paragraph.height, lessThanOrEqualTo(50));
    }
    final mixed = TestRecordingCanvas();
    const GraphPainter(
      xMin: -10,
      xMax: 10,
      yMin: 1000001,
      yMax: 1000021,
    ).paint(mixed, size);
    final mixedBounds = <Rect>[];
    for (final record in mixed.invocations) {
      final call = record.invocation;
      if (call.memberName != #drawParagraph) continue;
      final paragraph = call.positionalArguments[0] as ui.Paragraph;
      final offset = call.positionalArguments[1] as Offset;
      final bounds = offset & Size(paragraph.longestLine, paragraph.height);
      expect(mixedBounds.any(bounds.overlaps), isFalse);
      mixedBounds.add(bounds);
    }
    for (final xMin in [-30.0, 10.0]) {
      for (final yMin in [-30.0, 10.0]) {
        final painter = GraphPainter(
          xMin: xMin,
          xMax: xMin + 20,
          yMin: yMin,
          yMax: yMin + 20,
          showGrid: false,
        );
        final canvas = TestRecordingCanvas();
        painter.paint(canvas, size);
        expect(
          canvas.invocations.where(
            (record) => record.invocation.memberName == #drawLine,
          ),
          isEmpty,
        );
        final labels = canvas.invocations
            .map((record) => record.invocation)
            .where((call) => call.memberName == #drawParagraph)
            .toList();
        expect(labels, isNotEmpty);
        final bounds = <Rect>[];
        for (final label in labels) {
          final paragraph = label.positionalArguments[0] as ui.Paragraph;
          final offset = label.positionalArguments[1] as Offset;
          expect(offset.dx, greaterThanOrEqualTo(0));
          expect(offset.dy, greaterThanOrEqualTo(0));
          expect(
            offset.dx + paragraph.longestLine,
            lessThanOrEqualTo(size.width),
          );
          expect(offset.dy + paragraph.height, lessThanOrEqualTo(size.height));
          final rect = offset & Size(paragraph.longestLine, paragraph.height);
          expect(bounds.any(rect.overlaps), isFalse);
          bounds.add(rect);
        }
      }
    }
  });

  test('origin label stays inside the canvas at right and bottom edges', () {
    const size = Size(200, 200);
    for (final testCase in [
      (
        bounds: (xMin: -10.0, xMax: 0.0, yMin: -10.0, yMax: 10.0),
        onRight: true,
      ),
      (
        bounds: (xMin: -10.0, xMax: 10.0, yMin: 5.0, yMax: 15.0),
        onRight: false,
      ),
    ]) {
      final canvas = TestRecordingCanvas();
      GraphPainter(
        xMin: testCase.bounds.xMin,
        xMax: testCase.bounds.xMax,
        yMin: testCase.bounds.yMin,
        yMax: testCase.bounds.yMax,
      ).paint(canvas, size);

      final labels = canvas.invocations
          .map((record) => record.invocation)
          .where((call) => call.memberName == #drawParagraph)
          .where((call) {
            final paragraph = call.positionalArguments[0] as ui.Paragraph;
            final offset = call.positionalArguments[1] as Offset;
            return testCase.onRight
                ? (offset.dx + paragraph.longestLine - size.width).abs() <
                          0.01 &&
                      (offset.dy - 104).abs() < 0.01
                : (offset.dx - 104).abs() < 0.01 &&
                      (offset.dy + paragraph.height - size.height).abs() < 0.01;
          });
      expect(labels, hasLength(1));
    }
  });

  test('paints large finite viewport coordinates at the visible center', () {
    final canvas = TestRecordingCanvas();
    const GraphPainter(
      xMin: -5e307,
      xMax: 5e307,
      yMin: 1e308,
      yMax: 1.1e308,
      showGrid: false,
      showAxes: false,
      characteristicPoints: [(0, 1.05e308, Colors.red)],
    ).paint(canvas, const Size(400, 200));
    final circles = canvas.invocations
        .where((record) => record.invocation.memberName == #drawCircle)
        .toList();
    expect(circles, isNotEmpty);
    final center = circles.first.invocation.positionalArguments.first as Offset;
    expect(center.dx, closeTo(200, 1e-8));
    expect(center.dy, closeTo(100, 1e-8));
  });

  group('GraphPainter - shouldRepaint', () {
    test('returns false when nothing changes', () {
      final painter1 = const GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
      );
      final painter2 = const GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
      );
      expect(painter1.shouldRepaint(painter2), isFalse);
    });

    test('returns true when viewport changes', () {
      final painter1 = const GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
      );
      final painter2 = const GraphPainter(
        xMin: -20,
        yMin: -10,
        xMax: 20,
        yMax: 10,
      );
      expect(painter1.shouldRepaint(painter2), isTrue);
    });

    test('returns true when curves change', () {
      final painter1 = const GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
        curves: [
          [
            {'x': 0.0, 'y': 0.0},
          ],
        ],
      );
      final painter2 = const GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
      );
      expect(painter1.shouldRepaint(painter2), isTrue);
    });

    test('returns true when construction geometry or selection changes', () {
      const baseline = GraphPainter(xMin: -10, yMin: -10, xMax: 10, yMax: 10);
      final point = Math2DConstruction.point(
        'paint-point',
        const Math2DPoint(1, 2),
      );
      final updated = GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
        constructionRecords: [point],
        previewPoints: [point],
        selectedConstructionId: point.id,
      );
      expect(updated.shouldRepaint(baseline), isTrue);
      expect(baseline.shouldRepaint(updated), isTrue);
    });

    test('returns true when colors change', () {
      final painter1 = const GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
        gridColor: Colors.grey,
      );
      final painter2 = const GraphPainter(
        xMin: -10,
        yMin: -10,
        xMax: 10,
        yMax: 10,
        gridColor: Colors.blue,
      );
      expect(painter1.shouldRepaint(painter2), isTrue);
    });
  });

  testWidgets(
    'zero markers include touching roots but exclude nearby extrema',
    (tester) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MathCanvas(key: key)),
        ),
      );
      await tester.pump();
      key.currentState!.setDisplaySettings(
        showAxes: true,
        showGrid: true,
        showZeros: true,
        showExtrema: false,
      );
      Future<List<(double, double, Color)>> zeros(String expression) async {
        await key.currentState!.setExpression(expression, null);
        await tester.pump();
        return tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((widget) => widget.painter)
            .whereType<GraphPainter>()
            .single
            .characteristicPoints;
      }

      for (final expression in ['x^2', '-(x-1.23)^2']) {
        final points = await zeros(expression);
        expect(points, hasLength(1), reason: expression);
        expect(points.single.$1, closeTo(expression == 'x^2' ? 0 : 1.23, 1e-5));
      }
      final irrational = await zeros('(x^2-2)^2');
      expect(irrational, hasLength(2));
      expect(irrational[0].$1, closeTo(-1.4142135623730951, 1e-5));
      expect(irrational[1].$1, closeTo(1.4142135623730951, 1e-5));
      expect(await zeros('(x^2-2)^2+0'), hasLength(2));
      expect(await zeros('(x^2-2)^2+1e-30'), isEmpty);
      expect(await zeros('(x^2-2)^2+1e-100'), isEmpty);
      expect(await zeros('(x^2-2)^8'), hasLength(2));
      expect(await zeros('2*(x^2-2)^2'), hasLength(2));
      expect(await zeros('((x^2-2)^2)'), hasLength(2));
      expect(await zeros('(x^2-a)^2'), hasLength(2));
      expect(await zeros('(x^2-2)*(x^2-2)'), hasLength(2));
      expect(await zeros('(x^2-2)^2*(x^2+1)'), hasLength(2));
      expect(await zeros('(x^2-2)^2*(x^2-3)^2'), hasLength(4));
      final closeRoots = await zeros('(x-0.1)^2*(x-0.104)^2');
      expect(closeRoots, hasLength(2));
      expect(closeRoots.any((point) => (point.$1 - 0.1).abs() < 1e-5), isTrue);
      expect(
        closeRoots.any((point) => (point.$1 - 0.104).abs() < 1e-5),
        isTrue,
      );
      final adjacent = await zeros('((x-0.1)^2+1e-30)*(x-0.104)^2');
      expect(adjacent, isNotEmpty);
      expect(
        adjacent.every((point) => (point.$1 - 0.104).abs() < 1e-5),
        isTrue,
      );
      final nearby = await zeros('((x-0.3)^2+1e-30)*(x-0.32)^2');
      expect(nearby, isNotEmpty);
      expect(nearby.every((point) => (point.$1 - 0.32).abs() < 1e-5), isTrue);
      expect(await zeros('abs(x^2-2)'), hasLength(2));
      expect(await zeros('abs(x^2-2)+1e-100'), isEmpty);
      final sineRoots = await zeros('(sin(x))^2');
      expect(
        sineRoots.any((p) => (p.$1 - 3.141592653589793).abs() < 1e-5),
        isTrue,
      );
      expect(
        sineRoots.any((p) => (p.$1 + 3.141592653589793).abs() < 1e-5),
        isTrue,
      );
      expect(
        await zeros('(((x^2-2)^2+1e-30)*(2*floor(x-1.4142135623730951)+1))^2'),
        isEmpty,
      );
      expect(await zeros('(x-1.23)^2+0.0001'), isEmpty);
      expect(await zeros('(x-1.23)^2+0.000000000000001'), isEmpty);
      expect(await zeros('(x-1.23)^2+1e-30'), isEmpty);
      expect(await zeros('(x-1.23)^2+1e-100'), isEmpty);
      expect(await zeros('abs(x-1.23)+1e-16'), isEmpty);
      expect(await zeros('-(x-1.23)^2-1e-100'), isEmpty);
      expect((await zeros('x')).single.$1, closeTo(0, 1e-5));
      await key.currentState!.setViewport(
        1.4142134623730951,
        -1,
        1.4142136623730951,
        1,
      );
      final zoomed = await zeros('abs(x^2-2)');
      expect(zoomed, hasLength(1));
      expect(zoomed.single.$1, closeTo(1.4142135623730951, 1e-10));
    },
  );

  testWidgets('touching zero markers use merged formula parameters', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MathCanvas(key: key)),
      ),
    );
    await tester.pump();
    key.currentState!.setDisplaySettings(
      showAxes: true,
      showGrid: true,
      showZeros: true,
      showExtrema: false,
    );

    Future<List<(double, double, Color)>> zeros(FormulaEntry formula) async {
      await key.currentState!.setFormulas([formula]);
      await tester.pump();
      return tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<GraphPainter>()
          .single
          .characteristicPoints;
    }

    final parsedOnly = await zeros(
      FormulaEntry(
        rawExpression: '(x-a)^2',
        parsed: MathExpression.fromInput(
          '(x-a)^2',
          parameterValues: {'a': 5.123456},
        ),
      ),
    );
    expect(
      parsedOnly.any((point) => (point.$1 - 5.123456).abs() < 1e-5),
      isTrue,
    );

    final entryOverride = await zeros(
      FormulaEntry(
        rawExpression: '(x-a)^2',
        parsed: MathExpression.fromInput(
          '(x-a)^2',
          parameterValues: {'a': 5.123456},
        ),
        parameterValues: {'a': 2.123456},
      ),
    );
    expect(
      entryOverride.any((point) => (point.$1 - 2.123456).abs() < 1e-5),
      isTrue,
    );
    expect(
      entryOverride.any((point) => (point.$1 - 5.123456).abs() < 1e-5),
      isFalse,
    );
  });

  testWidgets('publishes initial and resized curve samples after layout', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    final updates = <List<Map<String, double>>>[];
    final events = <String>[];
    Widget canvas(double height) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 300,
          height: height,
          child: MathCanvas(
            key: key,
            initialExpression: 'x^2+y^2=25',
            onCoordinateUpdate: (points) {
              expect(
                WidgetsBinding.instance.schedulerPhase,
                isNot(SchedulerPhase.persistentCallbacks),
              );
              updates.add(points);
              events.add('coordinates');
            },
            onReady: () => events.add('ready'),
          ),
        ),
      ),
    );

    await tester.pumpWidget(canvas(300));
    expect(updates, hasLength(1));
    expect(events, ['coordinates', 'ready']);
    expect(updates.last, isNotEmpty);
    expect(updates.last, key.currentState!.curvePoints);
    final initial = updates.last;

    await tester.pumpWidget(canvas(150));
    expect(updates, hasLength(2));
    expect(events, ['coordinates', 'ready', 'coordinates']);
    expect(updates.last, key.currentState!.curvePoints);
    expect(updates.last, isNot(equals(initial)));
  });

  group('MathCanvas - initial state', () {
    testWidgets(
      'invalid initial expression reports an error and remains usable',
      (tester) async {
        final key = GlobalKey<MathCanvasState>();
        final errors = <String>[];
        final events = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            home: MathCanvas(
              key: key,
              initialExpression: 'x ^^ 2',
              onError: (message) {
                errors.add(message);
                events.add('error');
              },
              onReady: () => events.add('ready'),
            ),
          ),
        );
        await tester.pump();

        expect(errors, hasLength(1));
        expect(errors.single, isNotEmpty);
        expect(events, ['error', 'ready']);
        await key.currentState!.setExpression('x', null);
        expect(key.currentState!.curvePoints, isNotEmpty);
      },
    );

    testWidgets('canvas is ready callback fires', (tester) async {
      bool ready = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(onReady: () => ready = true),
            ),
          ),
        ),
      );
      await tester.pump();
      // The ready callback fires after first frame via addPostFrameCallback
      await tester.pump();
      expect(ready, isTrue);
    });
  });

  group('MathCanvas - expression handling', () {
    testWidgets('setExpression renders a valid function', (tester) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.setExpression('x^2', null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Should have sampled points
      final points = key.currentState!.curvePoints;
      expect(points.length, greaterThan(0));
    });

    testWidgets('setExpression with parameters works', (tester) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.setExpression('a*x^2', {'a': 2});
      await tester.pump();

      final points = key.currentState!.curvePoints;
      expect(points.length, greaterThan(0));
    });

    testWidgets('setFormulas samples current parameter values', (tester) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      Future<List<Map<String, double>>> sample(
        String expression,
        double value,
      ) async {
        await key.currentState!.setFormulas([
          FormulaEntry(
            rawExpression: expression,
            parsed: MathExpression.fromInput(expression),
            parameterValues: {'a': value},
          ),
        ]);
        return key.currentState!.curvePoints;
      }

      for (final expression in ['a*x', 'a*x+y=0']) {
        final atOne = await sample(expression, 1);
        final atTwo = await sample(expression, 2);

        expect(atOne, isNotEmpty);
        expect(atTwo, isNotEmpty);
        expect(atTwo, isNot(equals(atOne)), reason: expression);
      }
    });

    testWidgets('parameter updates reuse unchanged sampled curves', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.setFormulas([
        FormulaEntry(rawExpression: 'x^2 + y^2 = 1'),
        FormulaEntry(
          rawExpression: 'y = a*x',
          parsed: MathExpression.fromInput('y = a*x'),
          parameterValues: {'a': 1},
        ),
      ]);
      final samplesBeforeUpdate =
          key.currentState!.curveSamplingCountForTesting;

      await key.currentState!.setParameters({'a': 2});

      expect(
        key.currentState!.curveSamplingCountForTesting,
        samplesBeforeUpdate + 1,
        reason: 'only the parameter-dependent curve should be resampled',
      );
    });

    testWidgets('parameter updates resample domain-only parameters', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'y = x',
          parsed: MathExpression.fromInput('y = x'),
          parameterValues: {'a': 0},
          domainStartExpression: 'a',
          domainEndExpression: 'a + 2',
          identity: 'domain-only-parameter',
        ),
      ]);
      final samplesBeforeUpdate =
          key.currentState!.curveSamplingCountForTesting;

      await key.currentState!.setParameters({'a': 2});

      expect(
        key.currentState!.curveSamplingCountForTesting,
        samplesBeforeUpdate + 1,
        reason: 'changing a parameter used only by domain bounds must resample',
      );
    });

    testWidgets('implicit drag preview is resampled fully when settled', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      Future<void> update(double radius, {bool preview = false}) =>
          key.currentState!.setFormulas([
            FormulaEntry(
              rawExpression: 'x^2 + y^2 = a^2 + 1',
              parsed: MathExpression.fromInput('x^2 + y^2 = a^2 + 1'),
              parameterValues: {'a': radius},
              identity: 'moving-circle',
            ),
            const FormulaEntry(
              rawExpression: 'x^2 + y^2 = 1',
              identity: 'static-circle',
            ),
          ], isParameterDragPreview: preview);

      await update(1);
      final fullPoints = key.currentState!.curvePoints;
      final fullSampleCount = key.currentState!.curveSamplingCountForTesting;
      expect(fullPoints, isNotEmpty);

      await update(2, preview: true);
      final previewPoints = key.currentState!.curvePoints;
      expect(
        key.currentState!.curveSamplingCountForTesting,
        fullSampleCount + 1,
        reason: 'the static implicit curve should keep its existing sample',
      );
      expect(previewPoints, isNotEmpty);

      await update(2);
      expect(
        key.currentState!.curveSamplingCountForTesting,
        fullSampleCount + 2,
        reason: 'the preview sample cannot stand in for the final contour',
      );
      await update(2);
      expect(
        key.currentState!.curveSamplingCountForTesting,
        fullSampleCount + 2,
      );
    });

    testWidgets(
      'implicit preview retains small contours and removes no roots',
      (tester) async {
        final key = GlobalKey<MathCanvasState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 300,
                child: MathCanvas(key: key),
              ),
            ),
          ),
        );
        await tester.pump();

        await key.currentState!.setFormulas([
          FormulaEntry(
            rawExpression: '(x-k)^2+(y-0.2)^2=0.0225',
            parsed: MathExpression.fromInput('(x-k)^2+(y-0.2)^2=0.0225'),
            parameterValues: {'k': -1},
            identity: 'small-moving-circle',
          ),
        ], isParameterDragPreview: true);
        expect(key.currentState!.curvePoints, isNotEmpty);

        await key.currentState!.setFormulas([
          FormulaEntry(
            rawExpression: 'x^2+y^2=k',
            parsed: MathExpression.fromInput('x^2+y^2=k'),
            parameterValues: {'k': -1},
            identity: 'circle-with-no-real-root',
          ),
        ], isParameterDragPreview: true);
        expect(key.currentState!.curvePoints, isEmpty);
      },
    );

    testWidgets('implicit preview keeps settled density in a narrow domain', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      Future<void> sample(double radius, {bool preview = false}) =>
          key.currentState!.setFormulas([
            FormulaEntry(
              rawExpression: 'x^2+y^2=a^2',
              parsed: MathExpression.fromInput('x^2+y^2=a^2'),
              parameterValues: {'a': radius},
              domainMin: -0.1,
              domainMax: 0.1,
              identity: 'narrow-domain-circle',
            ),
          ], isParameterDragPreview: preview);

      await sample(1);
      final initialCount = key.currentState!.curveSamplingCountForTesting;
      await sample(2, preview: true);
      final previewPoints = key.currentState!.curvePoints;
      expect(key.currentState!.curveSamplingCountForTesting, initialCount + 1);
      expect(previewPoints, isNotEmpty);

      await sample(2);
      final settledPoints = key.currentState!.curvePoints;
      expect(key.currentState!.curveSamplingCountForTesting, initialCount + 2);
      expect(previewPoints.length, settledPoints.length);
    });

    testWidgets('sample reuse rejects changed domain and viewport size', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      Widget canvas(double width, double height) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: height,
            child: MathCanvas(key: key),
          ),
        ),
      );
      await tester.pumpWidget(canvas(300, 300));
      await tester.pump();

      FormulaEntry boundedCurve({required double domainMax}) => FormulaEntry(
        rawExpression: 'y = a*x',
        parsed: MathExpression.fromInput('y = a*x'),
        parameterValues: {'a': 1},
        domainMin: 0,
        domainMax: domainMax,
        identity: 'bounded-curve',
      );
      await key.currentState!.setFormulas([boundedCurve(domainMax: 1)]);
      final initialCount = key.currentState!.curveSamplingCountForTesting;

      await key.currentState!.setFormulas([boundedCurve(domainMax: 2)]);
      expect(key.currentState!.curveSamplingCountForTesting, initialCount + 1);

      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'y = a*x + 1',
          parsed: MathExpression.fromInput('y = a*x + 1'),
          parameterValues: {'a': 1},
          domainMin: 0,
          domainMax: 2,
          identity: 'bounded-curve',
        ),
      ]);
      expect(key.currentState!.curveSamplingCountForTesting, initialCount + 2);

      await tester.pumpWidget(canvas(500, 280));
      await tester.pump();
      final resizedCount = key.currentState!.curveSamplingCountForTesting;
      expect(resizedCount, greaterThan(initialCount + 1));

      final beforePanCount = key.currentState!.curveSamplingCountForTesting;
      final viewport = key.currentState!.viewport;
      await key.currentState!.setViewport(
        viewport.$1 + 1,
        viewport.$2,
        viewport.$3 + 1,
        viewport.$4,
      );
      expect(
        key.currentState!.curveSamplingCountForTesting,
        beforePanCount + 1,
        reason: 'a pan must invalidate the old viewport sample',
      );

      await key.currentState!.setParameters({'a': 2});
      expect(
        key.currentState!.curveSamplingCountForTesting,
        beforePanCount + 2,
        reason: 'a valid sample from the panned viewport should be reused',
      );
    });

    testWidgets('setFormulas with multiple formulas works', (tester) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      // Set two formulas
      final parsed1 = MathExpression.fromInput('x^2');
      final parsed2 = MathExpression.fromInput('x');
      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'x^2',
          parsed: parsed1,
          color: Colors.blue,
          autoColor: true,
        ),
        FormulaEntry(
          rawExpression: 'x',
          parsed: parsed2,
          color: Colors.red,
          autoColor: true,
        ),
      ]);
      await tester.pump();

      // Should have points from both expressions
      expect(key.currentState!.curvePoints.length, greaterThanOrEqualTo(2));
    });

    testWidgets('setFormulas plots and reports only visible formulas', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      List<Map<String, double>>? reportedPoints;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(
                key: key,
                onCoordinateUpdate: (points) => reportedPoints = points,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.setFormulas([
        FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
        FormulaEntry(
          rawExpression: 'x^2',
          parsed: MathExpression.fromInput('x^2'),
          visible: false,
        ),
      ]);
      await tester.pump();

      final plottedPoints = key.currentState!.curvePoints;
      expect(plottedPoints, isNotEmpty);
      expect(
        plottedPoints.every(
          (point) => (point['y']! - point['x']!).abs() < 1e-10,
        ),
        isTrue,
        reason: 'only the visible y=x formula should be plotted',
      );
      expect(reportedPoints, plottedPoints);
    });

    testWidgets('domain expressions clip curves and exclude open endpoints', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();
      await key.currentState!.setViewport(-2, -2, 2, 2);
      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'x',
          parsed: MathExpression.fromInput('x'),
          domainStartExpression: '-1',
          domainEndExpression: '1',
          includeDomainStart: false,
          includeDomainEnd: false,
        ),
      ]);

      final xs = key.currentState!.curvePoints.map((point) => point['x']!);
      expect(xs, isNotEmpty);
      expect(xs.every((x) => x > -1 && x < 1), isTrue);
    });

    testWidgets('domain expressions use effective formula parameters', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();
      await key.currentState!.setViewport(-5, -5, 5, 5);

      Future<List<Map<String, double>>> sample({
        required double parsedValue,
        Map<String, double> overrides = const {},
      }) async {
        await key.currentState!.setFormulas([
          FormulaEntry(
            rawExpression: 'a*x',
            parsed: MathExpression.fromInput(
              'a*x',
              parameterValues: {'a': parsedValue},
            ),
            parameterValues: overrides,
            domainStartExpression: 'a',
            domainEndExpression: 'a+1',
          ),
        ]);
        return key.currentState!.curvePoints;
      }

      final parsedParameterPoints = await sample(parsedValue: 2);
      expect(parsedParameterPoints, isNotEmpty);
      expect(
        parsedParameterPoints.map((point) => point['x']!).reduce(math.min),
        closeTo(2, 1e-10),
      );

      final overriddenPoints = await sample(
        parsedValue: 2,
        overrides: {'a': 3},
      );
      expect(overriddenPoints, isNotEmpty);
      expect(
        overriddenPoints.map((point) => point['x']!).reduce(math.min),
        closeTo(3, 1e-10),
      );

      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'x',
          parsed: MathExpression.fromInput('x'),
          parameterValues: {'b': 4},
          domainStartExpression: 'b',
          domainEndExpression: 'b+1',
        ),
      ]);
      final domainOnlyOverridePoints = key.currentState!.curvePoints;
      expect(domainOnlyOverridePoints, isNotEmpty);
      expect(
        domainOnlyOverridePoints.map((point) => point['x']!).reduce(math.min),
        closeTo(4, 1e-10),
      );
    });

    testWidgets('coordinate-dependent bounds do not plot curves', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MathCanvas(key: key)),
        ),
      );
      await tester.pump();
      for (final bound in ['x+1', r'\frac{y}{2}']) {
        await key.currentState!.setFormulas([
          FormulaEntry(
            rawExpression: 'x',
            parsed: MathExpression.fromInput('x'),
            domainStartExpression: bound,
            parameterValues: {'y': 2},
          ),
        ]);
        expect(key.currentState!.curvePoints, isEmpty);
      }
    });

    testWidgets('implicit open domains keep clipped contour segments intact', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();
      await key.currentState!.setViewport(-2, -2, 2, 2);
      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'x^2+y^2=1',
          parsed: MathExpression.fromInput('x^2+y^2=1'),
          domainStartExpression: '0',
          domainEndExpression: '1',
          includeDomainStart: false,
          includeDomainEnd: false,
        ),
      ]);

      final segments = key.currentState!.curveSegments;
      expect(segments, isNotEmpty);
      expect(segments.every((segment) => segment.length >= 2), isTrue);
      expect(
        segments
            .expand((segment) => segment)
            .every((point) => point['x']! > 0 && point['x']! < 1),
        isTrue,
      );
    });
  });

  group('MathCanvas - viewport', () {
    testWidgets('fitToView centers finite constants near double max', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await key.currentState!.setExpression('1e308', null);
      await key.currentState!.fitToView();

      final (_, yMin, _, yMax) = key.currentState!.viewport;
      expect(yMin.isFinite, isTrue);
      expect(yMax.isFinite, isTrue);
      expect(yMin, greaterThan(0));
      expect(yMax, greaterThan(yMin));
      expect(yMin, lessThan(1e308));
      expect(yMax, greaterThan(1e308));
      expect(yMax - yMin, greaterThanOrEqualTo(1e308 * 7.105427357601002e-15));
    });

    testWidgets('fitToView keeps large constant bounds distinct', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await key.currentState!.setExpression('1000000000000000000', null);
      await key.currentState!.fitToView();

      final (_, yMin, _, yMax) = key.currentState!.viewport;
      expect(yMin.isFinite, isTrue);
      expect(yMax.isFinite, isTrue);
      expect(yMax, greaterThan(yMin));
      expect(yMin, lessThanOrEqualTo(1e18));
      expect(yMax, greaterThanOrEqualTo(1e18));
    });

    testWidgets('reports visible bounds for a non-square canvas', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      (double, double, double, double)? reported;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: MathCanvas(
                key: key,
                onViewportChange: (xMin, yMin, xMax, yMax) {
                  reported = (xMin, yMin, xMax, yMax);
                },
              ),
            ),
          ),
        ),
      );
      expect(key.currentState!.viewport, (-10.0, -5.0, 10.0, 5.0));
      await key.currentState!.setViewport(-4, 10, 4, 30);
      expect(key.currentState!.viewport, (-4.0, 18.0, 4.0, 22.0));
      expect(reported, key.currentState!.viewport);
      await key.currentState!.resetView();
      expect(reported, (-10.0, -5.0, 10.0, 5.0));
    });

    testWidgets('publishes the visible bounds after resizing', (tester) async {
      final key = GlobalKey<MathCanvasState>();
      (double, double, double, double)? reported;
      Widget canvas(double height) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: height,
            child: MathCanvas(
              key: key,
              onViewportChange: (a, b, c, d) {
                reported = (a, b, c, d);
              },
            ),
          ),
        ),
      );
      await tester.pumpWidget(canvas(200));
      await key.currentState!.resetView();
      await tester.pumpWidget(canvas(400));
      expect(key.currentState!.viewport, (-10.0, -10.0, 10.0, 10.0));
      expect(reported, key.currentState!.viewport);
    });

    testWidgets('smallest finite viewport paints with axes enabled', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );

      await key.currentState!.setViewport(
        -double.minPositive,
        -double.minPositive,
        double.minPositive,
        double.minPositive,
      );
      await tester.pump();

      final viewport = key.currentState!.viewport;
      expect(viewport.$1.isFinite, isTrue);
      expect(viewport.$2.isFinite, isTrue);
      expect(viewport.$3.isFinite, isTrue);
      expect(viewport.$4.isFinite, isTrue);
      expect(viewport.$3, greaterThan(viewport.$1));
      expect(viewport.$4, greaterThan(viewport.$2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('opposite wheel steps restore the viewport', (tester) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.square(dimension: 300, child: MathCanvas(key: key)),
          ),
        ),
      );
      final start = key.currentState!.viewport;
      final point =
          tester.getCenter(find.byType(MathCanvas)) + const Offset(75, -75);
      Future<void> scroll(double delta) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(position: point, scrollDelta: Offset(0, delta)),
        );
        await tester.pump();
      }

      for (var i = 0; i < 10; i++) {
        await scroll(-120);
        final zoomed = key.currentState!.viewport;
        expect(zoomed.$3 - zoomed.$1, lessThan(start.$3 - start.$1));
        await scroll(120);
      }
      final end = key.currentState!.viewport;
      expect(end.$1, closeTo(start.$1, 1e-10));
      expect(end.$2, closeTo(start.$2, 1e-10));
      expect(end.$3, closeTo(start.$3, 1e-10));
      expect(end.$4, closeTo(start.$4, 1e-10));
    });

    testWidgets('deep zoom keeps a recoverable viewport', (tester) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 300,
              height: 150,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await key.currentState!.setViewport(90, 90, 110, 110);
      for (var i = 0; i < 300; i++) {
        key.currentState!.zoomIn();
      }
      final deep = key.currentState!.viewport;
      expect(deep.$3, greaterThan(deep.$1));
      expect(deep.$4, greaterThan(deep.$2));
      await key.currentState!.setViewport(100, -1, 100 + 1e-13, 1);
      final detector = canvasScaleRecognizer(tester);
      detector.onStart!(
        ScaleStartDetails(localFocalPoint: const Offset(150, 75)),
      );
      final pinchPanStart = key.currentState!.viewport;
      for (var i = 1; i <= 60; i++) {
        detector.onUpdate!(
          ScaleUpdateDetails(
            localFocalPoint: Offset(150 + i.toDouble(), 75),
            scale: 1,
            pointerCount: 2,
          ),
        );
      }
      detector.onEnd!(ScaleEndDetails());
      expect(key.currentState!.viewport.$1, lessThan(pinchPanStart.$1));

      await key.currentState!.setViewport(90, 90, 110, 110);
      for (var i = 0; i < 300; i++) {
        key.currentState!.zoomIn();
      }
      final fineDrag = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await fineDrag.moveBy(const Offset(30, 0));
      final fineStart = key.currentState!.viewport;
      for (var i = 0; i < 30; i++) {
        await fineDrag.moveBy(const Offset(1, 0));
      }
      await fineDrag.up();
      expect(key.currentState!.viewport.$1, lessThan(fineStart.$1));
      key.currentState!.zoomOut();
      final recovered = key.currentState!.viewport;
      expect(recovered.$3 - recovered.$1, greaterThan(deep.$3 - deep.$1));

      await key.currentState!.setViewport(100, 100, 100 + 1e-13, 100 + 1e-13);
      final narrow = key.currentState!.viewport;
      key.currentState!.zoomIn();
      final afterZoomIn = key.currentState!.viewport;
      expect(
        afterZoomIn.$3 - afterZoomIn.$1,
        lessThanOrEqualTo(narrow.$3 - narrow.$1),
      );
      key.currentState!.zoomOut();
      expect(
        key.currentState!.viewport.$3 - key.currentState!.viewport.$1,
        greaterThan(afterZoomIn.$3 - afterZoomIn.$1),
      );

      await key.currentState!.setViewport(
        100,
        100,
        100.00000000000001,
        100.00000000000001,
      );
      final oneUlp = key.currentState!.viewport;
      final drag = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(150, 0));
      await drag.up();
      final afterDrag = key.currentState!.viewport;
      expect(afterDrag.$3, greaterThan(afterDrag.$1));
      key.currentState!.zoomOut();
      expect(
        key.currentState!.viewport.$3 - key.currentState!.viewport.$1,
        greaterThan(oneUlp.$3 - oneUlp.$1),
      );

      await key.currentState!.setViewport(100, -1, 100.00000000000001, 1);
      final diagonalStart = key.currentState!.viewport;
      final diagonalDrag = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await diagonalDrag.moveBy(const Offset(30, 0));
      await diagonalDrag.moveBy(const Offset(150, 150));
      await diagonalDrag.up();
      expect(key.currentState!.viewport.$2, greaterThan(diagonalStart.$2));

      await key.currentState!.setViewport(-10, 100, 10, 100.00000000000001);
      final panStart = key.currentState!.viewport;
      final verticalDrag = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await verticalDrag.moveBy(const Offset(0, 30));
      await verticalDrag.moveBy(const Offset(0, 420));
      await verticalDrag.up();
      expect(key.currentState!.viewport.$2 - panStart.$2, greaterThan(20));

      await key.currentState!.setViewport(
        100,
        100,
        100.00000000000004,
        100.00000000000003,
      );
      final horizontalBoundary = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await horizontalBoundary.moveBy(const Offset(30, 0));
      await horizontalBoundary.moveBy(const Offset(150, 0));
      await horizontalBoundary.up();
      expect(
        key.currentState!.viewport.$4,
        greaterThan(key.currentState!.viewport.$2),
      );

      await key.currentState!.setViewport(
        -2,
        9999999999999996,
        2,
        10000000000000000,
      );
      final boundaryDrag = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await boundaryDrag.moveBy(const Offset(0, 30));
      await boundaryDrag.moveBy(const Offset(0, 150));
      await boundaryDrag.up();
      expect(
        key.currentState!.viewport.$4,
        greaterThan(key.currentState!.viewport.$2),
      );

      await key.currentState!.setViewport(-10, -10, 10, 10);
      final focalPoint =
          tester.getTopLeft(find.byType(MathCanvas)) + const Offset(225, 75);
      for (var i = 0; i < 300; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: focalPoint,
            scrollDelta: const Offset(0, -900),
          ),
        );
      }
      final wheelDeep = key.currentState!.viewport;
      expect(wheelDeep.$3, greaterThan(wheelDeep.$1));
      expect(wheelDeep.$4, greaterThan(wheelDeep.$2));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: focalPoint,
          scrollDelta: const Offset(0, 200),
        ),
      );
      final wheelRecovered = key.currentState!.viewport;
      expect(
        wheelRecovered.$3 - wheelRecovered.$1,
        greaterThan(wheelDeep.$3 - wheelDeep.$1),
      );

      await key.currentState!.setViewport(
        -double.minPositive,
        -double.minPositive,
        double.minPositive,
        double.minPositive,
      );
      final smallest = key.currentState!.viewport;
      key.currentState!.zoomOut();
      expect(
        key.currentState!.viewport.$3 - key.currentState!.viewport.$1,
        greaterThan(smallest.$3 - smallest.$1),
      );

      await key.currentState!.setViewport(-1e-310, -1e-310, 1e-310, 1e-310);
      final tiny = key.currentState!.viewport;
      key.currentState!.zoomOut();
      final tinyZoomed = key.currentState!.viewport;
      expect(
        (tinyZoomed.$3 - tinyZoomed.$1) / (tiny.$3 - tiny.$1),
        closeTo(1.2, 1e-8),
      );

      await key.currentState!.setViewport(-1, 1e308 - 5e293, 1, 1e308 + 5e293);
      final offset = key.currentState!.viewport;
      expect(offset.$4, greaterThan(offset.$2));
      key.currentState!.zoomOut();
      expect(
        key.currentState!.viewport.$3 - key.currentState!.viewport.$1,
        greaterThan(offset.$3 - offset.$1),
      );

      await key.currentState!.setViewport(
        -1e294,
        1e308 - 5e293,
        1e294,
        1e308 + 5e293,
      );
      final large = key.currentState!.viewport;
      key.currentState!.zoomOut();
      expect(
        key.currentState!.viewport.$3 - key.currentState!.viewport.$1,
        greaterThan(large.$3 - large.$1),
      );

      await key.currentState!.setViewport(-1e-13, 100, 1e-13, 110);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(width: 600, height: 6, child: MathCanvas(key: key)),
          ),
        ),
      );
      final resized = key.currentState!.viewport;
      expect(resized.$4, greaterThan(resized.$2));
      final resizeDrag = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await resizeDrag.moveBy(const Offset(30, 0));
      await resizeDrag.moveBy(const Offset(100, 0));
      await resizeDrag.up();
      expect(key.currentState!.viewport.$1, lessThan(resized.$1));

      await key.currentState!.setViewport(
        -double.minPositive,
        -double.minPositive,
        double.minPositive,
        double.minPositive,
      );
      final wide = key.currentState!.viewport;
      expect(wide.$4, greaterThan(wide.$2));
      key.currentState!.zoomOut();
      expect(
        key.currentState!.viewport.$3 - key.currentState!.viewport.$1,
        greaterThan(wide.$3 - wide.$1),
      );
    });

    testWidgets('setViewport ignores invalid bounds', (tester) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.setViewport(10, -10, -10, 10);
      // Viewport should not change (xMax <= xMin)
      final vp = key.currentState!.viewport;
      expect(vp.$1, closeTo(-10, 1e-10));
    });
  });

  group('MathCanvas - extended sampling margin', () {
    testWidgets(
      'explicit curve falls back to finite viewport bounds when pan margin overflows',
      (tester) async {
        final key = GlobalKey<MathCanvasState>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 300,
                child: MathCanvas(key: key),
              ),
            ),
          ),
        );
        await tester.pump();

        await key.currentState!.setViewport(-5e307, -10, 5e307, 10);
        await key.currentState!.setExpression('x', null);
        await tester.pump();

        final points = key.currentState!.curvePoints;
        expect(points, isNotEmpty);
        expect(
          points.every((point) => point['x']!.isFinite && point['y']!.isFinite),
          isTrue,
        );
      },
    );

    testWidgets(
      'explicit function sampling extends well beyond viewport bounds',
      (tester) async {
        final key = GlobalKey<MathCanvasState>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 300,
                child: MathCanvas(key: key),
              ),
            ),
          ),
        );
        await tester.pump();

        // Set a specific viewport
        await key.currentState!.setViewport(-5, -5, 5, 5);
        await tester.pump();

        // Set a simple linear formula
        await key.currentState!.setExpression('x', null);
        await tester.pump();

        final points = key.currentState!.curvePoints;
        expect(points.length, greaterThanOrEqualTo(2));

        // With 100% margin on each side, sampling range is [-15, 15].
        // The actual margin is 1.0 × (xMax - xMin) = 1.0 × 10 = 10.
        // Verify points extend well beyond the viewport bounds (-5, 5).
        final firstX = points.first['x']!;
        final lastX = points.last['x']!;
        expect(
          firstX,
          lessThanOrEqualTo(-7.0),
          reason:
              'First sampled x ($firstX) should extend ~100% beyond xMin=-5',
        );
        expect(
          lastX,
          greaterThanOrEqualTo(7.0),
          reason: 'Last sampled x ($lastX) should extend ~100% beyond xMax=5',
        );
      },
    );

    testWidgets(
      'sampled point count scales proportionally with extended range',
      (tester) async {
        final key = GlobalKey<MathCanvasState>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 300,
                child: MathCanvas(key: key),
              ),
            ),
          ),
        );
        await tester.pump();

        // Set viewport [-10, 10] (default) — range = 20, margin = 20,
        // so sampling range = 60, scalePoints = 60/20 = 3.0.
        // numPoints = 300 * 3.0 = 900.
        await key.currentState!.setExpression('x', null);
        await tester.pump();

        final points = key.currentState!.curvePoints;
        // For f(x)=x over [-30, 30], all 900 points are finite.
        expect(
          points.length,
          greaterThanOrEqualTo(500),
          reason: 'With 3× range scaling, point count should be ~900, not the base 300',
        );
      },
    );

    testWidgets(
      'implicit equation sampling with extended bounds works correctly',
      (tester) async {
        final key = GlobalKey<MathCanvasState>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 300,
                child: MathCanvas(key: key),
              ),
            ),
          ),
        );
        await tester.pump();

        // Set viewport and an implicit equation whose contour extends
        // beyond the viewport (e.g., x^2 - y = 0 is a broad parabola).
        await key.currentState!.setViewport(-5, -5, 5, 5);
        await key.currentState!.setExpression('x^2-y=0', null);
        await tester.pump();

        final points = key.currentState!.curvePoints;
        // The implicit should produce contour segments
        expect(
          points.length,
          greaterThan(0),
          reason: 'Implicit equation should produce contour segments',
        );

        // Verify all points have finite coordinates (no NaN/infinity)
        for (final p in points) {
          expect(
            p['x']!.isFinite,
            isTrue,
            reason: 'All implicit segment x values should be finite',
          );
          expect(
            p['y']!.isFinite,
            isTrue,
            reason: 'All implicit segment y values should be finite',
          );
        }

        // With 100% margin (y bounds [-15, 15]), the parabola y=x^2 at x=±3
        // has y=9, which should be within the extended y bounds.
        // Verify y-values extend beyond the original viewport yMax=5.
        final ys = points.map((p) => p['y']!).toList();
        final maxY = ys.reduce((a, b) => a > b ? a : b);
        expect(
          maxY,
          greaterThan(5.0),
          reason:
              'Implicit contour y-values should extend beyond yMax=5 with extended bounds, got maxY=$maxY',
        );
      },
    );
  });

  group('MathCanvas - drag coverage', () {
    testWidgets('extended sampling range accommodates half-viewport pan', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      // Set initial viewport [-10, -10, 10, 10] with a simple function
      await key.currentState!.setViewport(-10, -10, 10, 10);
      await key.currentState!.setExpression('x', null);
      await tester.pump();

      final points = key.currentState!.curvePoints;
      final xs = points.map((p) => p['x']!).toList()..sort();

      // With 100% margin (= 20 units on each side), sampling range is [-30, 30].
      // Verify the data extends well beyond the original viewport [-10, 10].
      expect(
        xs.first,
        lessThanOrEqualTo(-19.0),
        reason:
            'First sampled x (${xs.first}) should extend ~100% beyond viewport xMin=-10',
      );
      expect(
        xs.last,
        greaterThanOrEqualTo(19.0),
        reason:
            'Last sampled x (${xs.last}) should extend ~100% beyond viewport xMax=10',
      );

      // This confirms that if the user pans 50% of viewport width (from [-10,10]
      // to roughly [0,20]), the already-sampled data at [-30,30] still fully
      // covers the visible area — curves stay visible without needing a resample.
    });
  });

  group('MathCanvas - curve continuity', () {
    testWidgets('formula renders without gaps from boundary issues', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      // Set a simple continuous function
      await key.currentState!.setExpression('x^2', null);
      await tester.pump();

      final points = key.currentState!.curvePoints;
      expect(points.length, greaterThan(0));

      // All points should have finite coordinates
      for (final p in points) {
        expect(p['x']!.isFinite, isTrue);
        expect(p['y']!.isFinite, isTrue);
      }
    });

    testWidgets('extreme zoom levels render without crash', (tester) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      // Set a very tight viewport (deep zoom)
      await key.currentState!.setViewport(-0.1, -0.1, 0.1, 0.1);
      await key.currentState!.setExpression('x^2', null);
      await tester.pump();

      final points = key.currentState!.curvePoints;
      expect(points.length, greaterThan(0));
    });
  });

  group('MathCanvas - callbacks', () {
    testWidgets('onError fires for invalid expression', (tester) async {
      String? errorMsg;
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key, onError: (msg) => errorMsg = msg),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.setExpression('x ^^ 2', null);
      await tester.pump();

      // Should have fired error callback
      expect(errorMsg, isNot(isNull));
    });

    testWidgets('onViewportChange fires after resetView', (tester) async {
      bool viewportChanged = false;
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(
                key: key,
                onViewportChange: (_, __, ___, ____) => viewportChanged = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await key.currentState!.resetView();
      await tester.pump();

      expect(viewportChanged, isTrue);
    });
  });

  group('MathCanvas - multiple formulas (Bug 2: formula limit)', () {
    testWidgets('setFormulas with 8 explicit formulas produces data for all', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      // Create 8 formula entries
      final formulas = <FormulaEntry>[];
      for (int i = 0; i < 8; i++) {
        final parsed = MathExpression.fromInput('${i + 1}x');
        formulas.add(
          FormulaEntry(
            rawExpression: '${i + 1}x',
            parsed: parsed,
            color: Colors.primaries[i % Colors.primaries.length],
          ),
        );
      }

      await key.currentState!.setFormulas(formulas);
      await tester.pump();

      final points = key.currentState!.curvePoints;
      for (var slope = 1; slope <= 8; slope++) {
        expect(
          points.any((point) {
            final x = point['x']!;
            return x.abs() > 1e-6 && ((point['y']! / x) - slope).abs() < 1e-9;
          }),
          isTrue,
          reason: 'y = ${slope}x should produce curve data',
        );
      }
    });

    testWidgets('setFormulas with 10 implicit formulas produces data for all', (
      tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      // Create 10 different implicit formula entries
      final formulas = <FormulaEntry>[
        FormulaEntry(
          rawExpression: 'y^2=4x',
          parsed: MathExpression.fromInput('y^2=4x'),
          color: Colors.red,
        ),
        FormulaEntry(
          rawExpression: 'x^2+y^2=1',
          parsed: MathExpression.fromInput('x^2+y^2=1'),
          color: Colors.blue,
        ),
        FormulaEntry(
          rawExpression: 'x^2=y',
          parsed: MathExpression.fromInput('x^2=y'),
          color: Colors.green,
        ),
        FormulaEntry(
          rawExpression: '4x=y^3',
          parsed: MathExpression.fromInput('4x=y^3'),
          color: Colors.orange,
        ),
        FormulaEntry(
          rawExpression: 'y=x^2+2',
          parsed: MathExpression.fromInput('y=x^2+2'),
          color: Colors.purple,
        ),
        FormulaEntry(
          rawExpression: 'x^2+2y^2=1',
          parsed: MathExpression.fromInput('x^2+2y^2=1'),
          color: Colors.teal,
        ),
        FormulaEntry(
          rawExpression: 'x^3=y',
          parsed: MathExpression.fromInput('x^3=y'),
          color: Colors.pink,
        ),
        FormulaEntry(
          rawExpression: 'x+y=2',
          parsed: MathExpression.fromInput('x+y=2'),
          color: Colors.indigo,
        ),
        FormulaEntry(
          rawExpression: 'x-y=1',
          parsed: MathExpression.fromInput('x-y=1'),
          color: Colors.cyan,
        ),
        FormulaEntry(
          rawExpression: 'y=x^3+2',
          parsed: MathExpression.fromInput('y=x^3+2'),
          color: Colors.amber,
        ),
      ];

      await key.currentState!.setFormulas(formulas);
      await tester.pump();

      final points = key.currentState!.curvePoints;
      const tolerance = 0.1;
      final expectedCurves = <bool Function(double, double)>[
        (x, y) => (y * y - 4 * x).abs() < tolerance,
        (x, y) => (x * x + y * y - 1).abs() < tolerance,
        (x, y) => (y - x * x).abs() < tolerance,
        (x, y) => (4 * x - y * y * y).abs() < tolerance,
        (x, y) => (y - x * x - 2).abs() < tolerance,
        (x, y) => (x * x + 2 * y * y - 1).abs() < tolerance,
        (x, y) => (y - x * x * x).abs() < tolerance,
        (x, y) => (x + y - 2).abs() < tolerance,
        (x, y) => (x - y - 1).abs() < tolerance,
        (x, y) => (y - x * x * x - 2).abs() < tolerance,
      ];
      for (final curve in expectedCurves) {
        expect(
          points.where((point) => curve(point['x']!, point['y']!)).length,
          greaterThan(10),
          reason: 'each submitted formula should contribute its own curve data',
        );
      }
    });

    testWidgets('setFormulas replaces old formulas completely', (tester) async {
      final key = GlobalKey<MathCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();

      // Set 3 formulas first
      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'x',
          parsed: MathExpression.fromInput('x'),
          color: Colors.red,
        ),
        FormulaEntry(
          rawExpression: 'x^2',
          parsed: MathExpression.fromInput('x^2'),
          color: Colors.blue,
        ),
        FormulaEntry(
          rawExpression: 'x^3',
          parsed: MathExpression.fromInput('x^3'),
          color: Colors.green,
        ),
      ]);
      await tester.pump();

      // Now replace with just 1 formula (simulating deletion)
      await key.currentState!.setFormulas([
        FormulaEntry(
          rawExpression: 'x^4',
          parsed: MathExpression.fromInput('x^4'),
          color: Colors.purple,
        ),
      ]);
      await tester.pump();

      final pointsAfter = key.currentState!.curvePoints;
      expect(
        pointsAfter.length,
        greaterThan(0),
        reason: 'Single replacement formula should produce curve data',
      );
      // Every returned point must belong to x^4; stale data from x, x^2, or
      // x^3 would violate this relation even when it contains large y values.
      expect(
        pointsAfter.every((point) {
          final x = point['x']!;
          final expectedY = math.pow(x, 4).toDouble();
          final tolerance = math.max(1, expectedY.abs()) * 1e-10;
          return (point['y']! - expectedY).abs() <= tolerance;
        }),
        isTrue,
        reason: 'replacing formulas should remove every point from old curves',
      );
    });
  });

  group('MathCanvas - pan tracks the finger 1:1', () {
    // The canvas will shift its viewport in math units by
    // fingerDelta * (xRange / canvasWidth) so the drawn graph moves
    // exactly as far on screen as the finger does.
    const canvasWidth = 400.0;
    const canvasHeight = 300.0;

    Future<(GlobalKey<MathCanvasState>, double)> pumpCanvas(
      WidgetTester tester,
    ) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            // Non-square canvas on purpose: the painter renders both
            // axes with the same pixels-per-unit scale (derived from
            // xRange / width), so the pan math must too.
            body: SizedBox(
              width: canvasWidth,
              height: canvasHeight,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      );
      await tester.pump();
      final vp = key.currentState!.viewport;
      return (key, vp.$3 - vp.$1);
    }

    testWidgets(
      'horizontal drag moves the graph exactly as far as the finger',
      (tester) async {
        final (key, xRange) = await pumpCanvas(tester);

        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(MathCanvas)),
        );
        await tester.pump();
        // Move well past the pan slop first so the scale recognizer accepts
        // the gesture and starts emitting updates; only the tracked move
        // below is measured.
        await gesture.moveBy(const Offset(150, 0));
        await tester.pump();

        final vp0 = key.currentState!.viewport;

        // Tracked move: exactly 30 logical pixels to the right.
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        final vp1 = key.currentState!.viewport;

        // 1:1 tracking: viewport shifts by 30 * (xRange / width) math units,
        // which renders as exactly 30 pixels of graph movement.
        final expectedShift = 30 * xRange / canvasWidth;
        expect(
          vp1.$1 - vp0.$1,
          closeTo(-expectedShift, 1e-9),
          reason: 'xMin should track the finger at 1x, not half speed',
        );
        expect(
          vp1.$3 - vp0.$3,
          closeTo(-expectedShift, 1e-9),
          reason: 'xMax should track the finger at 1x, not half speed',
        );
        // A pure horizontal drag must leave the y viewport untouched.
        expect(vp1.$2, closeTo(vp0.$2, 1e-9));
        expect(vp1.$4, closeTo(vp0.$4, 1e-9));

        await gesture.up();
        await tester.pump();
      },
    );

    testWidgets('vertical drag moves the graph exactly as far as the finger', (
      tester,
    ) async {
      final (key, xRange) = await pumpCanvas(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(MathCanvas)),
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, 150));
      await tester.pump();

      final vp0 = key.currentState!.viewport;

      // Tracked move: exactly 30 logical pixels downward.
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      final vp1 = key.currentState!.viewport;

      // Dragging down moves the graph down, so yMin/yMax must increase.
      // The painter renders the y axis with the same pixels-per-unit
      // scale as the x axis (xRange / width), so the same conversion
      // applies here.
      final expectedShift = 30 * xRange / canvasWidth;
      expect(
        vp1.$2 - vp0.$2,
        closeTo(expectedShift, 1e-9),
        reason: 'yMin should track the finger at 1x on a non-square canvas',
      );
      expect(
        vp1.$4 - vp0.$4,
        closeTo(expectedShift, 1e-9),
        reason: 'yMax should track the finger at 1x on a non-square canvas',
      );
      // A pure vertical drag must leave the x viewport untouched.
      expect(vp1.$1, closeTo(vp0.$1, 1e-9));
      expect(vp1.$3, closeTo(vp0.$3, 1e-9));

      await gesture.up();
      await tester.pump();
    });
  });

  testWidgets('trackpad pinch follows the mouse navigation setting', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    Future<void> pinch({required bool enabled}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathCanvas(key: key, allowMouseGestures: enabled),
          ),
        ),
      );
      final center = tester.getCenter(find.byType(MathCanvas));
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(center);
      await pad.panZoomUpdate(center, scale: 1.5);
      await pad.panZoomUpdate(center, scale: 2);
      await pad.panZoomEnd();
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MathCanvas(key: key)),
      ),
    );
    final before = key.currentState!.viewport;
    await pinch(enabled: true);
    final zoomed = key.currentState!.viewport;
    expect(zoomed.$3 - zoomed.$1, lessThan(before.$3 - before.$1));
    await pinch(enabled: false);
    expect(key.currentState!.viewport, zoomed);

    await tester.drag(find.byType(MathCanvas), const Offset(80, 0));
    await tester.pump();
    expect(key.currentState!.viewport.$1, lessThan(zoomed.$1));
  });

  testWidgets('resting touch cannot enable disabled trackpad zoom', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MathCanvas(key: key, allowMouseGestures: false)),
      ),
    );
    final center = tester.getCenter(find.byType(MathCanvas));
    final before = key.currentState!.viewport;
    final finger = await tester.startGesture(center);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(center);
    await pad.panZoomUpdate(center, scale: 1.5);
    await pad.panZoomUpdate(center, scale: 2);
    await pad.panZoomEnd();
    await finger.up();
    await tester.pump();
    expect(key.currentState!.viewport, before);
  });

  testWidgets('moving pinch keeps the original focal point under the fingers', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 300,
              child: MathCanvas(key: key),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final detector = canvasScaleRecognizer(tester);
    final before = key.currentState!.viewport;
    const oldFocal = Offset(170, 120);
    const newFocal = Offset(210, 140);
    final oldX = before.$1 + oldFocal.dx / 400 * (before.$3 - before.$1);
    final oldY =
        (before.$2 + before.$4) / 2 +
        (150 - oldFocal.dy) / 400 * (before.$3 - before.$1);
    detector.onStart!(ScaleStartDetails(localFocalPoint: oldFocal));
    detector.onUpdate!(
      ScaleUpdateDetails(
        localFocalPoint: newFocal,
        scale: 1.5,
        pointerCount: 2,
      ),
    );
    final after = key.currentState!.viewport;
    final screenX = (oldX - after.$1) / (after.$3 - after.$1) * 400;
    final screenY =
        150 - (oldY - (after.$2 + after.$4) / 2) / (after.$3 - after.$1) * 400;
    expect(screenX, closeTo(newFocal.dx, 1e-9));
    expect(screenY, closeTo(newFocal.dy, 1e-9));
    expect(after.$3 - after.$1, closeTo((before.$3 - before.$1) / 1.5, 1e-9));

    await key.currentState!.setViewport(0, -10, 20, 10);
    detector.onStart!(
      ScaleStartDetails(localFocalPoint: const Offset(200, 150)),
    );
    final update = ScaleUpdateDetails(
      localFocalPoint: const Offset(400, 150),
      scale: 2,
      pointerCount: 2,
    );
    detector.onUpdate!(update);
    final firstZoom = key.currentState!.viewport;
    detector.onUpdate!(update);
    expect(key.currentState!.viewport, firstZoom);
  });
}
