import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('polar signed radii preserve units, parameters and repeated turns', () {
    final rose = MathExpression.fromInput(
      r'r\left(\theta\right)=a*cos(3\theta)',
    );
    expect(rose.parameters, {'a'});
    final points = rose
        .withParameters({'a': 2})
        .immutableCopy()
        .samplePoints(xMin: 0, xMax: 4 * math.pi, numPoints: 25);
    expect(points.first['x'], 2);
    expect(points.last['x'], closeTo(2, 1e-10));
    expect(points.last['y'], closeTo(0, 1e-10));
    final negative = points.firstWhere((p) => p['t'] == math.pi);
    expect(negative['r'], -2);
    expect(negative['x'], closeTo(2, 1e-10));
    expect(points.any((p) => p['r']!.abs() < 1e-10), isTrue);
    final spiral = MathExpression.fromInput('r(deg)=deg/90+sin(theta)');
    expect(spiral.parameters, isEmpty);
    expect(spiral.parametricPoint(90)!.$2, closeTo(2, 1e-10));
    expect(spiral.parametricPoint(450)!.$2, closeTo(6, 1e-10));
    expect(
      MathExpression.fromInput('r=1+cos(θ)').parametricPoint(math.pi)!.$1,
      0,
    );
  });

  test('polar sampling rejects malformed radii and splits at poles', () {
    for (final source in [
      'r(theta)=x',
      'r(theta)=y',
      'r(theta)=',
      'r(theta)=r+1',
    ]) {
      expect(MathExpression.fromInput(source).isValid, isFalse, reason: source);
    }
    for (final op in [r'\le', r'\leq', r'\ge', r'\geq']) {
      final region = MathExpression.fromInput(
        r'r\left(\theta\right)' + op + '2',
      );
      expect(region.polarRelation, op.contains('l') ? '≤' : '≥');
      expect(region.parametricPoint(0)!.$1, 2);
    }
    final gaps = <ParametricGap>{};
    final runs = MathExpression.fromInput('r(theta)=1/(theta-0.33)')
        .samplePointSegments(
          xMin: 0,
          xMax: 1,
          onParametricGap: (a, b, reason) => gaps.add(reason),
        );
    expect(gaps, isNotEmpty);
    expect(runs.length, greaterThan(1));
    for (final run in runs) {
      expect(run.first['t']! > 0.33 || run.last['t']! < 0.33, isTrue);
    }
  });

  Future<GraphPainter> plot(WidgetTester tester, FormulaEntry row) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SizedBox.square(dimension: 300, child: MathCanvas()),
        ),
      ),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setViewport(-2, -2, 2, 2);
    await canvas.setFormulas([row, const FormulaEntry(rawExpression: 'x')]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<GraphPainter>()
        .single;
  }

  Path region(GraphPainter graph) {
    final recording = TestRecordingCanvas();
    graph.paint(recording, const Size.square(300));
    return recording.invocations
        .map((r) => r.invocation)
        .where(
          (i) =>
              i.memberName == #drawPath &&
              (i.positionalArguments[1] as Paint).style == PaintingStyle.fill &&
              (i.positionalArguments[1] as Paint).color.a < 1,
        )
        .map((i) => i.positionalArguments.first as Path)
        .single;
  }

  testWidgets('polar regions union multiple turns and ignore negative radii', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(
        rawExpression: r'r(\theta)\leq cos(\theta)',
        domainMaxExpression: '4*pi',
      ),
    );
    expect(graph.curves.any((line) => !line.first.containsKey('t')), isTrue);
    final path = region(graph);
    expect(path.contains(const Offset(180, 150)), isTrue);
    expect(path.contains(const Offset(120, 150)), isFalse);
    expect(path.contains(const Offset(240, 150)), isFalse);
  });

  testWidgets('polar exterior uses degree bounds and strict edges', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(
        rawExpression: 'r(deg)>1',
        domainMin: 270,
        includeDomainMin: false,
      ),
    );
    final path = region(graph);
    expect(path.contains(const Offset(240, 180)), isTrue);
    expect(path.contains(const Offset(180, 180)), isFalse);
    expect(path.contains(const Offset(240, 120)), isFalse);
    expect(graph.dashedCurves.single.first['t'], greaterThan(270));
    expect(graph.dashedCurves.single.last['t'], 360);
  });

  Future<int Function(int, int)> redChannel(
    WidgetTester tester,
    GraphPainter graph,
  ) async {
    final picture = ui.PictureRecorder();
    GraphPainter(
      xMin: -2,
      xMax: 2,
      yMin: -2,
      yMax: 2,
      showAxes: false,
      showGrid: false,
      curves: graph.curves,
      curveColors: graph.curveColors,
      polarRegions: graph.polarRegions,
    ).paint(Canvas(picture), const Size.square(300));
    final snapshot = picture.endRecording();
    final pixels = await tester.runAsync(() async {
      final image = await snapshot.toImage(300, 300);
      final bytes = await image.toByteData();
      image.dispose();
      return bytes!;
    });
    snapshot.dispose();
    int red(int x, int y) => pixels!.getUint8((y * 300 + x) * 4);
    return red;
  }

  testWidgets('polar inward jump restores an excluded ray', (tester) async {
    final graph = await plot(
      tester,
      const FormulaEntry(rawExpression: 'r(deg)<=1-floor(1/(1+abs(deg-180)))'),
    );
    final red = await redChannel(tester, graph);
    expect(
      [for (var x = 84; x < 135; x++) red(x, 150)].reduce(math.min),
      lessThan(150),
    );
    final hole = await plot(
      tester,
      const FormulaEntry(rawExpression: 'r(deg)<=(deg-180)/(deg-180)'),
    );
    final faded = await redChannel(tester, hole);
    expect(faded(100, 150), inInclusiveRange(100, 190));
    final wrap = await plot(
      tester,
      const FormulaEntry(rawExpression: 'r(deg)<=1-floor(abs(deg-180)/180)'),
    );
    final seam = await redChannel(tester, wrap);
    expect(
      [for (var x = 165; x < 212; x++) seam(x, 150)].reduce(math.min),
      lessThan(150),
    );
  });

  testWidgets('polar spiral union strokes only exposed edges and its cut', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(
        rawExpression: 'r(deg)<=0.5+deg/720',
        domainMax: 720,
        color: Colors.blue,
      ),
    );
    final red = await redChannel(tester, graph);
    expect(
      red(94, 150),
      greaterThan(150),
      reason: 'the first spiral is interior',
    );
    expect(
      [red(244, 149), red(244, 150)].reduce(math.min),
      lessThan(150),
      reason: 'exposed radial segment',
    );
  });

  testWidgets(
    'polar open circle leaves a hole only without an interior visit',
    (tester) async {
      for (final upper in [360.0, 720.0]) {
        final graph = await plot(
          tester,
          FormulaEntry(
            rawExpression: 'r(deg)=1',
            domainMax: upper,
            includeDomainMin: false,
            includeDomainMax: false,
          ),
        );
        final recording = TestRecordingCanvas();
        graph.paint(recording, const Size.square(300));
        final holes = recording.invocations
            .map((r) => r.invocation)
            .where(
              (i) =>
                  i.memberName == #drawCircle &&
                  i.positionalArguments[1] == 2.5,
            );
        expect(holes, upper == 360 ? isNotEmpty : isEmpty);
      }
      final missing = await plot(
        tester,
        const FormulaEntry(
          rawExpression: 'r(deg)=(deg-360)/(deg-360)',
          domainMax: 540,
          includeDomainMin: false,
        ),
      );
      expect(missing.curves.first.first.containsKey('revisited'), isFalse);
    },
  );

  List<double> originMarkers(GraphPainter graph) {
    final recording = TestRecordingCanvas();
    graph.paint(recording, const Size.square(300));
    return [
      for (final r in recording.invocations)
        if (r.invocation.memberName == #drawCircle &&
            ((r.invocation.positionalArguments[0] as Offset) -
                        const Offset(150, 150))
                    .distance <
                0.01)
          r.invocation.positionalArguments[1] as double,
    ];
  }

  testWidgets('polar open origin can be revisited on a different ray', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(
        rawExpression: 'r(deg)=deg*(deg-91)/8100',
        domainMax: 120,
        includeDomainMin: false,
      ),
    );
    expect(originMarkers(graph), [4.5]);
  });

  testWidgets(
    'polar regions distinguish singleton, empty, and punctured origin',
    (tester) async {
      for (final (source, expected) in [
        ('r<=0', [4.5]),
        ('r<0', <double>[]),
        ('r>0', [4.5, 2.5]),
        ('r>-1', <double>[]),
      ]) {
        final graph = await plot(tester, FormulaEntry(rawExpression: source));
        expect(originMarkers(graph), expected, reason: source);
      }
    },
  );

  testWidgets('polar midpoint contact retains the origin', (tester) async {
    final graph = await plot(
      tester,
      const FormulaEntry(rawExpression: 'r(deg)<=0-(deg-2.8125)^2'),
    );
    expect(originMarkers(graph), [4.5]);
  });

  testWidgets('polar region marks the exposed cut at a sampled jump', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(
        rawExpression: 'r(deg)<=1+floor(deg/180)',
        domainMax: 270,
      ),
    );
    final recording = TestRecordingCanvas();
    graph.paint(recording, const Size.square(300));
    expect(
      recording.invocations.any((r) {
        final i = r.invocation;
        if (i.memberName != #drawLine) return false;
        final a = i.positionalArguments[0] as Offset,
            b = i.positionalArguments[1] as Offset;
        return (a - const Offset(0, 150)).distance < 0.01 &&
            (b - const Offset(150, 150)).distance < 0.01;
      }),
      isTrue,
    );
  });

  testWidgets('polar downward jump has an uncertain angular cut', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(
        rawExpression: 'r(deg)<=2-floor(deg/180)',
        domainMax: 270,
      ),
    );
    final recording = TestRecordingCanvas();
    graph.paint(recording, const Size.square(300));
    final jump = recording.invocations
        .map((r) => r.invocation)
        .firstWhere(
          (i) =>
              i.memberName == #drawLine &&
              ((i.positionalArguments[0] as Offset) - const Offset(0, 150))
                      .distance <
                  0.01 &&
              ((i.positionalArguments[1] as Offset) - const Offset(150, 150))
                      .distance <
                  0.01,
        );
    expect((jump.positionalArguments[2] as Paint).color.a, lessThan(1));
  });
  testWidgets('polar fit includes the entire narrow sector', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: MathCanvas())),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setFormulas([
      const FormulaEntry(rawExpression: 'r(deg)<=2', domainMax: 10),
    ]);
    await canvas.fitToView();
    await tester.pumpAndSettle();
    expect(canvas.visibleBounds.$1, lessThan(0));
    expect(canvas.visibleBounds.$3, greaterThan(2));
    await canvas.setViewport(-2, -2, 2, 2);
    await canvas.setFormulas([
      const FormulaEntry(rawExpression: 'r(deg)<=100+900/(1+(deg-2.8125)^2)'),
    ]);
    await canvas.fitToView();
    await tester.pumpAndSettle();
    expect(canvas.visibleBounds.$3, greaterThan(999));
  });
  testWidgets('polar empty rays do not intercept taps', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: MathCanvas())),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setFormulas([const FormulaEntry(rawExpression: 'r<-1')]);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MathCanvas));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('polar repeated slit retains only uncovered radial distances', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(
        rawExpression: 'r(deg)<=1+cos(theta/2)',
        domainMax: 720,
        includeDomainMin: false,
        includeDomainMax: false,
      ),
    );
    final recording = TestRecordingCanvas();
    graph.paint(recording, const Size.square(300));
    final restore = recording.invocations.lastIndexWhere(
      (r) => r.invocation.memberName == #saveLayer,
    );
    final after = recording.invocations.indexWhere(
      (r) => r.invocation.memberName == #restore,
      restore,
    );
    expect(
      recording.invocations
          .skip(after + 1)
          .any(
            (r) =>
                r.invocation.memberName == #drawPath &&
                (r.invocation.positionalArguments.first as Path)
                        .getBounds()
                        .height <
                    0.01 &&
                (r.invocation.positionalArguments.first as Path)
                        .getBounds()
                        .width >
                    100,
          ),
      isTrue,
    );
  });
  testWidgets('polar hidden turn does not intercept inspection', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox.square(dimension: 300, child: MathCanvas()),
        ),
      ),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setViewport(-2, -2, 2, 2);
    await canvas.setFormulas([
      const FormulaEntry(rawExpression: 'r(deg)<=0.5+deg/720', domainMax: 720),
    ]);
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.byType(MathCanvas));
    await tester.tapAt(center - const Offset(56.25, 0));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tapAt(center - const Offset(93.75, 0));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  test(
    'polar strict edges keep a visible dash pitch across repeated turns',
    () {
      for (final turns in [1, 512]) {
        final run = [
          for (var i = 0; i <= turns * 16; i++)
            {'theta': i * math.pi / 8, 'r': 1.0},
        ];
        final recorder = TestRecordingCanvas();
        GraphPainter(
          xMin: -2,
          xMax: 2,
          yMin: -2,
          yMax: 2,
          showGrid: false,
          showAxes: false,
          polarRegions: [
            ([run], Colors.blue, '<'),
          ],
        ).paint(recorder, const Size.square(300));
        final strokes = recorder.invocations
            .map((i) => i.invocation)
            .firstWhere(
              (i) =>
                  i.memberName == #drawPath &&
                  (i.positionalArguments[1] as Paint).style ==
                      PaintingStyle.stroke,
            );
        final metrics = (strokes.positionalArguments.first as Path)
            .computeMetrics();
        expect(
          metrics.take(40).every((m) => m.length <= 9),
          isTrue,
          reason: '$turns turns',
        );
      }
    },
  );

  testWidgets('polar exterior fit ignores hidden limits', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: MathCanvas())),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setFormulas([
      const FormulaEntry(
        rawExpression: 'r(deg)>=1+100*floor(deg/360)',
        domainMax: 719,
      ),
    ]);
    await canvas.fitToView();
    await tester.pumpAndSettle();
    expect(canvas.visibleBounds.$3, lessThan(3));
    expect(canvas.visibleBounds.$1, lessThan(-1));
  });

  testWidgets('polar exterior coverage suppresses puncture inspection', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: MathCanvas())),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setFormulas([
      const FormulaEntry(rawExpression: 'r(deg)>-deg', domainMax: 720),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MathCanvas));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('polar full zero exterior has no origin boundary', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: MathCanvas())),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    for (final row in const [
      FormulaEntry(rawExpression: 'r>=0'),
      FormulaEntry(rawExpression: 'r(deg)>=max(0,1-deg/360)', domainMax: 720),
    ]) {
      await canvas.setFormulas([row]);
      await canvas.fitToView();
      await tester.pumpAndSettle();
      expect(canvas.visibleBounds.$3, greaterThan(1));
      await tester.tap(find.byType(MathCanvas));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    }
  });

  test('polar long runs reuse angular samples across revolutions', () {
    final points = MathExpression.fromInput('r(deg)>=1')
        .samplePointSegments(
          xMin: 0,
          xMax: 360 * 73 + 1,
          parametricTolerance: 0.01,
        )
        .single;
    final rays = points.map((p) => ((p['t']! % 360) * 1e6).round()).toSet();
    expect(rays.length, lessThanOrEqualTo(65));
    expect(points.last['t'], 360 * 73 + 1);
  });

  testWidgets('polar microscopic boundaries use the viewport scale', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox.square(dimension: 300, child: MathCanvas()),
        ),
      ),
    );
    final canvas = tester.state<MathCanvasState>(find.byType(MathCanvas));
    await canvas.setViewport(-5e-10, -5e-10, 5e-10, 5e-10);
    await canvas.setFormulas([
      const FormulaEntry(
        rawExpression: 'r(deg)=deg/1000000000000',
        includeDomainMin: false,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(canvas.curvePoints.first.containsKey('revisited'), isFalse);
    await canvas.setFormulas([
      const FormulaEntry(
        rawExpression: 'r(deg)<=deg/2000000000000',
        domainMax: 720,
      ),
    ]);
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getCenter(find.byType(MathCanvas)) - const Offset(27, 0),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('polar isolated finite sample survives two rejected edges', (
    tester,
  ) async {
    for (final op in ['=', '<=']) {
      final graph = await plot(
        tester,
        FormulaEntry(rawExpression: 'r(deg)${op}1+floor(1/(1+abs(deg-180)))'),
      );
      final point = graph.curves
          .singleWhere((line) => line.length == 1 && line.first['t'] == 180)
          .single;
      expect(point['r'], 2);
      final recording = TestRecordingCanvas();
      graph.paint(recording, const Size.square(300));
      expect(
        recording.invocations.any((r) {
          final i = r.invocation;
          if (i.memberName != (op == '=' ? #drawCircle : #drawLine))
            return false;
          return ((i.positionalArguments.first as Offset) -
                      const Offset(0, 150))
                  .distance <
              0.01;
        }),
        isTrue,
      );
    }
  });

  testWidgets('polar offscreen disk fills without exhausted spokes', (
    tester,
  ) async {
    final graph = await plot(
      tester,
      const FormulaEntry(rawExpression: 'r(deg)<=1000000'),
    );
    expect(graph.polarRegions.single.$1.length, 1);
    expect(region(graph).contains(const Offset(20, 20)), isTrue);
    await tester.tap(find.byTooltip('视图设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('特征点显示'));
    await tester.pumpAndSettle();
    expect(find.textContaining('抽查误差达标'), findsNothing);
    expect(find.textContaining('视口外'), findsWidgets);
  });

  test('polar global sampling budget reports the unrefined tail', () {
    final gaps = <(double, double, ParametricGap)>[];
    const end = 72 * 360.0;
    final runs = MathExpression.fromInput('r(deg)=1000').samplePointSegments(
      xMin: 0,
      xMax: end,
      parametricTolerance: 0.005,
      onParametricGap: (a, b, reason) => gaps.add((a, b, reason)),
    );
    expect(gaps, isNotEmpty);
    expect(gaps.last.$2, end);
    expect(gaps.last.$3, ParametricGap.unresolved);
    expect(runs.last.single['t'], end);
    expect(runs.first.last['t'], lessThan(end));
  });

  testWidgets('polar partial exterior leaves excluded sector clear', (
    tester,
  ) async {
    for (final radius in [0, -1]) {
      final graph = await plot(
        tester,
        FormulaEntry(rawExpression: 'r(deg)>=$radius', domainMax: 270),
      );
      final red = await redChannel(tester, graph);
      expect(red(200, 200), 255);
    }
  });

  testWidgets('polar isolated ray has a strict or included radial endpoint', (
    tester,
  ) async {
    for (final op in ['<', '<=']) {
      final graph = await plot(
        tester,
        FormulaEntry(rawExpression: 'r(deg)${op}1+sqrt(0-deg)'),
      );
      final recording = TestRecordingCanvas();
      graph.paint(recording, const Size.square(300));
      final marks = [
        for (final r in recording.invocations)
          if (r.invocation.memberName == #drawCircle &&
              ((r.invocation.positionalArguments.first as Offset) -
                          const Offset(225, 150))
                      .distance <
                  0.01)
            r.invocation.positionalArguments[1],
      ];
      expect(marks, op == '<' ? [4.5, 2.5] : [4.5]);
    }
  });
}
