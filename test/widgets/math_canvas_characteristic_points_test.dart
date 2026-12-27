import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  Widget app(GlobalKey<MathCanvasState> key) => MaterialApp(
    home: Scaffold(
      body: SizedBox(width: 640, height: 480, child: MathCanvas(key: key)),
    ),
  );

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(find.byTooltip('绘图工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('特征点显示'));
    await tester.pumpAndSettle();
  }

  GraphPainter painter(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((widget) => widget.painter)
      .whereType<GraphPainter>()
      .single;

  Future<void> toggleCategory(WidgetTester tester, String kind) async {
    await openSettings(tester);
    await tester.tap(find.text(kind).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
  }

  testWidgets('Y intercept visibility matches the coordinate dialog', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await key.currentState!.setExpression('x+1', null);
    await tester.pumpAndSettle();

    final target =
        tester.getCenter(find.byType(MathCanvas)) - const Offset(0, 32);
    expect(key.currentState!.showZeros, isFalse);
    expect(key.currentState!.showExtrema, isFalse);
    expect(painter(tester).characteristicPoints, isEmpty);
    for (final visible in [false, true, false]) {
      expect(
        painter(tester).characteristicPoints
            .any((point) => point.$1 == 0 && (point.$2 - 1).abs() < 1e-6),
        visible,
      );
      await tester.tapAt(target);
      await tester.pumpAndSettle();
      expect(find.text('Y轴交点'), visible ? findsOneWidget : findsNothing);
      if (visible) {
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
      }
      await toggleCategory(tester, 'Y轴交点');
    }
  });

  testWidgets('nearby intercepts open the nearest coordinate dialog', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await toggleCategory(tester, 'X轴交点');
    await toggleCategory(tester, 'Y轴交点');
    await key.currentState!.setExpression('x+0.3', null);
    await tester.pumpAndSettle();

    final center = tester.getCenter(find.byType(MathCanvas));
    for (final (offset, kind) in [
      (const Offset(0, -9.6), 'Y轴交点'),
      (const Offset(-9.6, 0), 'X轴交点'),
    ]) {
      await tester.tapAt(center + offset);
      await tester.pumpAndSettle();
      expect(find.text(kind), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('coincident markers inspect the last painted intercept', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        identity: 'blue',
        color: Colors.blue,
      ),
      FormulaEntry(
        rawExpression: '-x',
        parsed: MathExpression.fromInput('-x'),
        identity: 'red',
        color: Colors.red,
      ),
    ]);
    key.currentState!.setFormulaCharacteristicForTesting('blue', 'X轴交点', true);
    key.currentState!.setFormulaCharacteristicForTesting('red', 'Y轴交点', true);
    await tester.pumpAndSettle();
    expect(painter(tester).characteristicPoints.map((point) => point.$3), [
      Colors.blue,
      Colors.red,
    ]);
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas)));
    await tester.pumpAndSettle();
    expect(find.text('Y轴交点'), findsOneWidget);
  });

  testWidgets('large viewport preserves the visible X intercept', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await key.currentState!.setViewport(-1e200, -1, 1e200, 1);
    await key.currentState!.setExpression('x', null);
    await tester.pumpAndSettle();
    await toggleCategory(tester, 'X轴交点');
    expect(painter(tester).characteristicPoints.single.$1, closeTo(0, 1e185));
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas)));
    await tester.pumpAndSettle();
    expect(find.text('X轴交点'), findsOneWidget);
  });

  testWidgets('pan reveals touching markers before pointer release', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    key.currentState!.setDisplaySettings(
      showAxes: true,
      showGrid: true,
      showZeros: true,
      showExtrema: false,
    );
    await key.currentState!.setExpression('(x-11)^2', null);
    await tester.pumpAndSettle();
    expect(painter(tester).characteristicPoints, isEmpty);
    final drag = await tester.startGesture(
      tester.getCenter(find.byType(MathCanvas)),
    );
    await drag.moveBy(const Offset(-40, 0));
    await tester.pump();
    await drag.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(painter(tester).characteristicPoints.single.$1, closeTo(11, 1e-6));
    await drag.up();
    await tester.pumpAndSettle();
    expect(painter(tester).characteristicPoints.single.$1, closeTo(11, 1e-6));
  });

  testWidgets('zero shortcut and X intercept checkbox share tap targets', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    key.currentState!.setDisplaySettings(
      showAxes: true,
      showGrid: true,
      showZeros: true,
      showExtrema: false,
    );
    await key.currentState!.setExpression('x+1', null);
    await tester.pumpAndSettle();
    final target =
        tester.getCenter(find.byType(MathCanvas)) - const Offset(32, 0);
    await toggleCategory(tester, 'X轴交点');
    expect(
      painter(tester).characteristicPoints.where((point) => point.$2 == 0),
      isEmpty,
    );
    expect(key.currentState!.showZeros, isFalse);
    await tester.tapAt(target);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.byTooltip('绘图工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('零点'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(
      painter(tester).characteristicPoints
          .singleWhere((point) => point.$2 == 0)
          .$1,
      closeTo(-1, 1e-6),
    );
    await tester.tapAt(target);
    await tester.pumpAndSettle();
    expect(find.text('X轴交点'), findsOneWidget);
  });

  Future<void> enableMarkers(WidgetTester tester) async {
    await openSettings(tester);
    for (final kind in ['极值点', 'X轴交点', 'Y轴交点', '图像交点']) {
      await tester.tap(find.text(kind).first);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
  }

  testWidgets('initial expressions receive enabled characteristic markers', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 640,
            height: 480,
            child: MathCanvas(key: key, initialExpression: 'x^2'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await enableMarkers(tester);
    final kinds = key.currentState!.characteristicPointsForTesting
        .map((point) => point.$3)
        .toSet();
    expect(kinds, isNotEmpty);
  });

  testWidgets('explicit extrema are refined between curve samples', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await enableMarkers(tester);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '(x-2)^2-3',
        parsed: MathExpression.fromInput('(x-2)^2-3'),
        color: Colors.blue,
        identity: 'precision-minimum',
      ),
    ]);
    await tester.pumpAndSettle();
    final minimum = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '极值点')
        .single;
    expect(minimum.$1, closeTo(2, 1e-5));
    expect(minimum.$2, closeTo(-3, 1e-5));
  });

  testWidgets('small curve values do not underflow marker sign checks', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await enableMarkers(tester);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '1e-200*((x-0.03337041156840925)^2+1)',
        parsed: MathExpression.fromInput(
          '1e-200*((x-0.03337041156840925)^2+1)',
        ),
        color: Colors.blue,
        identity: 'small-positive-curve',
        domainMin: -30,
        domainMax: 30,
      ),
    ]);
    await tester.pumpAndSettle();

    final markers = key.currentState!.characteristicPointsForTesting;
    expect(markers.where((point) => point.$3 == 'X轴交点'), isEmpty);
    expect(
      markers
          .where((point) => point.$3 == '极值点')
          .any(
            (point) =>
                (point.$1 - 0.03337041156840925).abs() < 1e-6 && point.$2 > 0,
          ),
      isTrue,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '1e-200*(x-0.1234567)',
        parsed: MathExpression.fromInput('1e-200*(x-0.1234567)'),
        color: Colors.blue,
        identity: 'small-crossing',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'small-crossing-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting
          .where((point) => point.$3 == '图像交点')
          .any((point) => (point.$1 - 0.1234567).abs() < 1e-5),
      isTrue,
    );
  });

  testWidgets('tiny coordinate tangency checks keep finite error bounds', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await enableMarkers(tester);
    await key.currentState!.setViewport(-1e-200, -1, 1e-200, 1);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '1e300*x*x+1e-100',
        parsed: MathExpression.fromInput('1e300*x*x+1e-100'),
        color: Colors.blue,
        identity: 'tiny-coordinate-near-miss',
        domainMin: -1e-200,
        domainMax: 1e-200,
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'tiny-coordinate-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == 'X轴交点' || point.$3 == '图像交点',
      ),
      isEmpty,
    );
  });

  testWidgets('tangent x-axis roots are found and near misses are rejected', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await enableMarkers(tester);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '(x-0.023)^2',
        parsed: MathExpression.fromInput('(x-0.023)^2'),
        color: Colors.blue,
        identity: 'tangent-x-axis',
        domainMin: -3,
        domainMax: 3,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting
          .where((point) => point.$3 == 'X轴交点')
          .any((point) => (point.$1 - 0.023).abs() < 1e-6),
      isTrue,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '(x-0.023)^2+0.000000000001',
        parsed: MathExpression.fromInput('(x-0.023)^2+0.000000000001'),
        color: Colors.red,
        identity: 'tangent-x-axis-near-miss',
        domainMin: -3,
        domainMax: 3,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == 'X轴交点',
      ),
      isEmpty,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '1e20*(x-0.023)^2+1',
        parsed: MathExpression.fromInput('1e20*(x-0.023)^2+1'),
        color: Colors.green,
        identity: 'large-scale-tangent-near-miss',
        domainMin: -3,
        domainMax: 3,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == 'X轴交点',
      ),
      isEmpty,
    );
  });

  testWidgets('implicit contour intersections scale with the viewport', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await enableMarkers(tester);
    await key.currentState!.setViewport(-1e-9, -1e-9, 1e-9, 1e-9);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x+y=0',
        parsed: MathExpression.fromInput('x+y=0'),
        color: Colors.blue,
        identity: 'small-scale-contour-one',
      ),
      FormulaEntry(
        rawExpression: 'x-y=0',
        parsed: MathExpression.fromInput('x-y=0'),
        color: Colors.red,
        identity: 'small-scale-contour-two',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting
          .where((point) => point.$3 == '图像交点')
          .any((point) => point.$1.abs() < 1e-10 && point.$2.abs() < 1e-10),
      isTrue,
    );
  });

  testWidgets('per-formula category filters and global tri-state work', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await enableMarkers(tester);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x^2-4*x+3',
        parsed: MathExpression.fromInput('x^2-4*x+3'),
        color: Colors.blue,
        identity: 'first',
      ),
      FormulaEntry(
        rawExpression: '-(x-2)^2+3',
        parsed: MathExpression.fromInput('-(x-2)^2+3'),
        color: Colors.red,
        identity: 'second',
      ),
    ]);
    await tester.pumpAndSettle();

    for (final category in ['极值点', 'X轴交点', 'Y轴交点']) {
      key.currentState!.setFormulaCharacteristicForTesting(
        'second',
        category,
        false,
      );
    }
    await tester.pumpAndSettle();

    final markers = key.currentState!.characteristicPointsForTesting;
    final extrema = markers.where((point) => point.$3 == '极值点').toList();
    final xCrossings = markers.where((point) => point.$3 == 'X轴交点').toList();
    final yCrossings = markers.where((point) => point.$3 == 'Y轴交点').toList();
    expect(extrema, hasLength(1));
    expect(extrema.single.$4, Colors.blue);
    expect(xCrossings, hasLength(2));
    expect(xCrossings.every((point) => point.$4 == Colors.blue), isTrue);
    expect(yCrossings, hasLength(1));
    expect(yCrossings.single.$4, Colors.blue);

    await openSettings(tester);
    final globalTiles = find
        .byType(CheckboxListTile)
        .evaluate()
        .map((element) => element.widget as CheckboxListTile)
        .take(4)
        .toList();
    expect(globalTiles.map((tile) => tile.value), [null, null, null, true]);

    // Tapping a partially-selected global category enables it for every row.
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '极值点',
      ),
      hasLength(2),
    );
    expect(
      (find.byType(CheckboxListTile).evaluate().first.widget
              as CheckboxListTile)
          .value,
      isTrue,
    );

    // Tapping a fully-selected global category turns it off for every row.
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '极值点',
      ),
      isEmpty,
    );
    expect(
      (find.byType(CheckboxListTile).evaluate().first.widget
              as CheckboxListTile)
          .value,
      isFalse,
    );

    // Restore the global default before checking independent duplicate rows.
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x^2',
        parsed: MathExpression.fromInput('x^2'),
        color: Colors.blue,
      ),
      FormulaEntry(
        rawExpression: 'x^2',
        parsed: MathExpression.fromInput('x^2'),
        color: Colors.blue,
      ),
    ]);
    await tester.pumpAndSettle();
    final formulaIds = key.currentState!.formulaIdentitiesForTesting;
    expect(formulaIds, hasLength(2));
    expect(formulaIds[0], isNot(formulaIds[1]));
    key.currentState!.setFormulaCharacteristicForTesting(
      formulaIds.first,
      '极值点',
      false,
    );
    await tester.pumpAndSettle();
    await openSettings(tester);
    final categoryTiles = find
        .byType(CheckboxListTile)
        .evaluate()
        .map((element) => element.widget as CheckboxListTile)
        .toList();
    expect(categoryTiles.first.value, isNull);
  });

  testWidgets('pair intersections use either formula switch and deduplicate', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(app(key));
    await tester.pumpAndSettle();
    await enableMarkers(tester);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'a',
      ),
      FormulaEntry(
        rawExpression: '2*x+1',
        parsed: MathExpression.fromInput('2*x+1'),
        color: Colors.red,
        identity: 'b',
      ),
      FormulaEntry(
        rawExpression: '-x-2',
        parsed: MathExpression.fromInput('-x-2'),
        color: Colors.green,
        identity: 'c',
      ),
    ]);
    await tester.pumpAndSettle();
    key.currentState!.setFormulaCharacteristicForTesting('b', '图像交点', false);
    key.currentState!.setFormulaCharacteristicForTesting('c', '图像交点', false);
    await tester.pumpAndSettle();

    final pairMarkers = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where(
          (point) => (point.$1 + 1).abs() < 1e-3 && (point.$2 + 1).abs() < 1e-3,
        )
        .toList();
    expect(pairMarkers, hasLength(1));
    expect(pairMarkers.single.$4, Colors.blue);

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'first-nearby-root',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'shared-zero-line',
      ),
      FormulaEntry(
        rawExpression: 'x-0.00000000000005',
        parsed: MathExpression.fromInput('x-0.00000000000005'),
        color: Colors.green,
        identity: 'second-nearby-root',
      ),
    ]);
    await tester.pumpAndSettle();
    final nearbyPairRoots = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where((point) => point.$1.abs() < 1e-12)
        .toList();
    expect(nearbyPairRoots, hasLength(2));

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'first-subfemto-root',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'subfemto-zero-line',
      ),
      FormulaEntry(
        rawExpression: 'x-0.0000000000000005',
        parsed: MathExpression.fromInput('x-0.0000000000000005'),
        color: Colors.green,
        identity: 'second-subfemto-root',
      ),
    ]);
    await tester.pumpAndSettle();
    final subfemtoPairRoots = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where((point) => point.$1.abs() < 1e-12)
        .toList();
    expect(subfemtoPairRoots, hasLength(2));

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x^2-2',
        parsed: MathExpression.fromInput('x^2-2'),
        color: Colors.blue,
        identity: 'irrational-roots',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'irrational-roots-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    final irrationalRoots = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .toList();
    expect(irrationalRoots, hasLength(2));
    expect(
      irrationalRoots.any(
        (point) => (point.$1 - 1.4142135623730951).abs() < 1e-12,
      ),
      isTrue,
    );
    expect(
      irrationalRoots.any(
        (point) => (point.$1 + 1.4142135623730951).abs() < 1e-12,
      ),
      isTrue,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'axis-first',
      ),
      FormulaEntry(
        rawExpression: '2*x',
        parsed: MathExpression.fromInput('2*x'),
        color: Colors.green,
        identity: 'axis-second',
      ),
    ]);
    await tester.pumpAndSettle();
    key.currentState!.setFormulaCharacteristicForTesting(
      'axis-first',
      '图像交点',
      false,
    );
    await tester.pumpAndSettle();

    final axisIntersection = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where((point) => point.$1.abs() < 1e-3 && point.$2.abs() < 1e-3)
        .toList();
    expect(axisIntersection, hasLength(1));
    expect(axisIntersection.single.$4, Colors.green);

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'left-domain',
        domainMax: 1,
      ),
      FormulaEntry(
        rawExpression: '2*x-1',
        parsed: MathExpression.fromInput('2*x-1'),
        color: Colors.red,
        identity: 'right-domain',
        domainMin: 1,
      ),
    ]);
    await tester.pumpAndSettle();
    final sharedEndpoint = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where((point) => (point.$1 - 1).abs() < 1e-3)
        .toList();
    expect(sharedEndpoint, hasLength(1));
    expect(sharedEndpoint.single.$2, closeTo(1, 1e-3));

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '(x-0.1234567)^2',
        parsed: MathExpression.fromInput('(x-0.1234567)^2'),
        color: Colors.blue,
        identity: 'tangent-one',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'tangent-zero',
      ),
      FormulaEntry(
        rawExpression: '2*(x-0.1234567)^2',
        parsed: MathExpression.fromInput('2*(x-0.1234567)^2'),
        color: Colors.green,
        identity: 'tangent-two',
      ),
    ]);
    await tester.pumpAndSettle();
    final sharedTangency = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where((point) => (point.$1 - 0.1234567).abs() < 1e-4)
        .toList();
    expect(sharedTangency, hasLength(1));

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '1e20*(x-0.1234567)^2+1',
        parsed: MathExpression.fromInput('1e20*(x-0.1234567)^2+1'),
        color: Colors.blue,
        identity: 'large-scale-pair-near-miss',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'large-scale-pair-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '图像交点',
      ),
      isEmpty,
    );

    await key.currentState!.setViewport(1e12 - 10, -60, 1e12 + 110, 60);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.blue,
        identity: 'large-open-domain',
        domainMin: 1e12,
        domainMax: 1e12 + 100,
        includeDomainMin: false,
      ),
      FormulaEntry(
        rawExpression: 'x-1000000000050',
        parsed: MathExpression.fromInput('x-1000000000050'),
        color: Colors.red,
        identity: 'large-domain-crossing',
        domainMin: 1e12,
        domainMax: 1e12 + 100,
      ),
    ]);
    await tester.pumpAndSettle();
    final interiorLargeIntersection = key
        .currentState!
        .characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where((point) => (point.$1 - (1e12 + 50)).abs() < 1e-3)
        .toList();
    expect(interiorLargeIntersection, hasLength(1));

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.blue,
        identity: 'large-near-open-domain',
        domainMin: 1e12,
        domainMax: 1e12 + 100,
        includeDomainMin: false,
      ),
      FormulaEntry(
        rawExpression: 'x-1000000000000.0005',
        parsed: MathExpression.fromInput('x-1000000000000.0005'),
        color: Colors.red,
        identity: 'near-open-crossing',
        domainMin: 1e12,
        domainMax: 1e12 + 100,
      ),
    ]);
    await tester.pumpAndSettle();
    final nearOpenIntersection = key
        .currentState!
        .characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .where((point) => (point.$1 - (1e12 + 0.0005)).abs() < 1e-3)
        .toList();
    expect(nearOpenIntersection, hasLength(1));

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x-1000000000000',
        parsed: MathExpression.fromInput('x-1000000000000'),
        color: Colors.blue,
        identity: 'large-open-root',
        domainMin: 1e12,
        domainMax: 1e12 + 100,
        includeDomainMin: false,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == 'X轴交点',
      ),
      isEmpty,
    );
    expect(key.currentState!.curvePoints, isNotEmpty);
    expect(
      key.currentState!.curvePoints.every((point) => point['x']! > 1e12),
      isTrue,
    );

    const narrowOpenMax = 1e12 + 0.00048828125;
    await key.currentState!.setViewport(
      1e12 - 0.001,
      -1,
      narrowOpenMax + 0.001,
      1,
    );
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'narrow-open-domain',
        domainMin: 1e12,
        domainMax: narrowOpenMax,
        includeDomainMin: false,
        includeDomainMax: false,
      ),
    ]);
    await tester.pumpAndSettle();
    final narrowOpenPoints = key.currentState!.curvePoints;
    expect(narrowOpenPoints, isNotEmpty);
    expect(
      narrowOpenPoints.every(
        (point) => point['x']! > 1e12 && point['x']! < narrowOpenMax,
      ),
      isTrue,
    );
    expect(
      narrowOpenPoints.map((point) => point['x']).toSet().length,
      greaterThanOrEqualTo(2),
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'invalid-domain',
        domainMinExpression: '1/p',
      ),
      FormulaEntry(
        rawExpression: '2*x',
        parsed: MathExpression.fromInput('2*x'),
        color: Colors.red,
        identity: 'valid-domain',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '图像交点',
      ),
      isEmpty,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'empty-domain',
        domainMin: 1,
        domainMax: 1,
      ),
      FormulaEntry(
        rawExpression: '1',
        parsed: MathExpression.fromInput('1'),
        color: Colors.red,
        identity: 'empty-domain-crossing',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '图像交点',
      ),
      isEmpty,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'coincident-a',
      ),
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.red,
        identity: 'coincident-b',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '图像交点',
      ),
      isEmpty,
    );

    await key.currentState!.setViewport(-500, 1e12 - 500, 500, 1e12 + 500);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '1000000000000',
        parsed: MathExpression.fromInput('1000000000000'),
        color: Colors.blue,
        identity: 'high-constant-a',
      ),
      FormulaEntry(
        rawExpression: '1000000000100',
        parsed: MathExpression.fromInput('1000000000100'),
        color: Colors.red,
        identity: 'high-constant-b',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '图像交点',
      ),
      isEmpty,
    );

    await key.currentState!.setViewport(-1e13, -1e13, 1e13, 1e13);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '1/(x-0.1234567)',
        parsed: MathExpression.fromInput('1/(x-0.1234567)'),
        color: Colors.blue,
        identity: 'vertical-asymptote',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'asymptote-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '图像交点',
      ),
      isEmpty,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        color: Colors.blue,
        identity: 'wide-root-line',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'wide-root-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting
          .where((point) => point.$3 == '图像交点')
          .any((point) => point.$1.abs() < 1e-6 && point.$2.abs() < 1e-6),
      isTrue,
    );

    await key.currentState!.setViewport(-2, -1, 2, 1);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x^2+0.00000000001',
        parsed: MathExpression.fromInput('x^2+0.00000000001'),
        color: Colors.blue,
        identity: 'near-miss',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'near-miss-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting.where(
        (point) => point.$3 == '图像交点',
      ),
      isEmpty,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x^2',
        parsed: MathExpression.fromInput('x^2'),
        color: Colors.blue,
        identity: 'tangent',
      ),
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.red,
        identity: 'tangent-zero',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting
          .where((point) => point.$3 == '图像交点')
          .any((point) => point.$1.abs() < 1e-6 && point.$2.abs() < 1e-6),
      isTrue,
    );

    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.blue,
        identity: 'small-tangent-zero',
      ),
      FormulaEntry(
        rawExpression: '1e-14*(x-1.234567)^2',
        parsed: MathExpression.fromInput('1e-14*(x-1.234567)^2'),
        color: Colors.red,
        identity: 'small-tangent',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      key.currentState!.characteristicPointsForTesting
          .where((point) => point.$3 == '图像交点')
          .any((point) => (point.$1 - 1.234567).abs() < 1e-4),
      isTrue,
    );

    await key.currentState!.setViewport(-0.001, -0.001, 0.002, 0.001);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.blue,
        identity: 'close-roots-zero',
        domainMin: 0,
        domainMax: 0.001,
      ),
      FormulaEntry(
        rawExpression: 'x*(x-0.0005)',
        parsed: MathExpression.fromInput('x*(x-0.0005)'),
        color: Colors.red,
        identity: 'close-roots-quadratic',
        domainMin: 0,
        domainMax: 0.001,
      ),
    ]);
    await tester.pumpAndSettle();
    final closeIntersections = key.currentState!.characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .toList();
    expect(closeIntersections, hasLength(2));
    expect(
      (closeIntersections[0].$1 - closeIntersections[1].$1).abs(),
      greaterThan(0.0004),
    );

    await key.currentState!.setViewport(-1e-9, -1e-9, 2e-9, 1e-9);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.blue,
        identity: 'subnano-zero',
        domainMin: 0,
        domainMax: 1e-9,
      ),
      FormulaEntry(
        rawExpression: 'x*(x-0.0000000005)',
        parsed: MathExpression.fromInput('x*(x-0.0000000005)'),
        color: Colors.red,
        identity: 'subnano-quadratic',
        domainMin: 0,
        domainMax: 1e-9,
      ),
    ]);
    await tester.pumpAndSettle();
    final subnanoIntersections = key
        .currentState!
        .characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .toList();
    expect(subnanoIntersections, hasLength(2));
    expect(
      (subnanoIntersections[0].$1 - subnanoIntersections[1].$1).abs(),
      greaterThan(4e-10),
    );

    await key.currentState!.setViewport(-1e-13, -1e-10, 1e-12, 1e-10);
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: '0',
        parsed: MathExpression.fromInput('0'),
        color: Colors.blue,
        identity: 'ulps-close-zero',
        domainMin: 0,
        domainMax: 1e-12,
      ),
      FormulaEntry(
        rawExpression: '1e15*x*(x-5e-14)',
        parsed: MathExpression.fromInput('1e15*x*(x-5e-14)'),
        color: Colors.red,
        identity: 'ulps-close-roots',
        domainMin: 0,
        domainMax: 1e-12,
      ),
    ]);
    await tester.pumpAndSettle();
    final ulpsCloseIntersections = key
        .currentState!
        .characteristicPointsForTesting
        .where((point) => point.$3 == '图像交点')
        .toList();
    expect(ulpsCloseIntersections, hasLength(2));
    expect(
      (ulpsCloseIntersections[0].$1 - ulpsCloseIntersections[1].$1).abs(),
      greaterThan(4e-14),
    );
  });

  testWidgets('domain interval delimiters and endpoint math keyboard work', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialExpression: 'x',
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('公式操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置定义域').last);
    await tester.pumpAndSettle();

    expect(find.text('数学键盘输入'), findsOneWidget);
    expect(find.text('点击括号切换开闭区间。'), findsOneWidget);
    expect(find.text('['), findsOneWidget);
    expect(find.text(']'), findsOneWidget);
    expect(find.text('−∞'), findsOneWidget);
    expect(find.text('+∞'), findsOneWidget);
    await tester.tap(find.text('['));
    await tester.pumpAndSettle();
    expect(find.text('('), findsOneWidget);
    await tester.tap(find.text(']'));
    await tester.pumpAndSettle();
    expect(find.text(')'), findsOneWidget);

    await tester.tap(find.text('数学键盘输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开端点数学键盘'));
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(find.text('常用'), findsOneWidget);
    expect(find.byTooltip('收起数学键盘'), findsOneWidget);
    expect(find.byTooltip('光标左移'), findsOneWidget);
    expect(find.byTooltip('光标上移 / 切换上层'), findsOneWidget);
    expect(find.byTooltip('绘图'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final endpoints = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(MathFormulaField),
    );
    Future<void> tap(Finder target) async {
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    String endpoint(Finder field) =>
        tester.widget<MathFormulaField>(field).controller.text;
    void expectActive(String label) {
      final toolbar = find.ancestor(
        of: find.text('打开端点数学键盘'),
        matching: find.byType(Wrap),
      );
      expect(toolbar, findsOneWidget);
      expect(
        find.descendant(of: toolbar, matching: find.text(label)),
        findsOneWidget,
      );
      expect(
        tester.widget<MathKeyboard>(find.byType(MathKeyboard)).activeLabel,
        label,
      );
    }

    expectActive('左端点');
    await tap(endpoints.last);
    expectActive('右端点');
    await tap(find.byTooltip('收起数学键盘'));
    expect(find.byType(MathKeyboard), findsNothing);
    await tap(find.text('打开端点数学键盘'));
    expectActive('右端点');
    await tap(find.byTooltip('2'));
    expect(endpoint(endpoints.first), '');
    expect(endpoint(endpoints.last), '2');

    tester.view.physicalSize = const Size(480, 640);
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(find.text('常用'), findsOneWidget);
    expect(find.byTooltip('收起数学键盘'), findsOneWidget);
    expect(find.byTooltip('光标左移'), findsOneWidget);
    expect(find.byTooltip('绘图'), findsOneWidget);
    expectActive('右端点');
    await tap(endpoints.first);
    expectActive('左端点');
    await tap(find.byTooltip('收起数学键盘'));
    await tap(find.text('打开端点数学键盘'));
    expectActive('左端点');
    await tap(find.byTooltip('1'));
    expect(endpoint(endpoints.first), '1');
    expect(endpoint(endpoints.last), '2');
    final lastRowKey = find.byTooltip('⌫');
    await tester.ensureVisible(lastRowKey);
    await tester.pumpAndSettle();
    final keyboardRect = tester.getRect(find.byType(MathKeyboard));
    final keyRect = tester.getRect(lastRowKey);
    expect(keyRect.top, greaterThanOrEqualTo(keyboardRect.top));
    expect(keyRect.bottom, lessThanOrEqualTo(keyboardRect.bottom));
    await tester.tap(lastRowKey);
    await tester.pumpAndSettle();
    expect(endpoint(endpoints.first), '');
    expect(endpoint(endpoints.last), '2');
    await tap(find.byTooltip('1'));
    await tap(find.byTooltip('丢弃未提交更改'));
    expect(endpoint(endpoints.first), '');
    expect(endpoint(endpoints.last), '2');
    await tap(find.byTooltip('1'));
    expect(endpoint(endpoints.first), '1');
    await tester.ensureVisible(find.text('应用'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('应用')).bottom, lessThanOrEqualTo(640));
    await tap(find.text('应用'));
    expect(find.byType(Dialog), findsNothing);
    final formula = controller.formulas.single;
    expect(formula.domainMinExpression, '1');
    expect(formula.domainMaxExpression, '2');
    expect(formula.includeDomainMin, isFalse);
    expect(formula.includeDomainMax, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'endpoint keyboard keeps the localized target on a narrow dialog',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const lowerLabel = 'Active lower interval endpoint';
      const upperLabel = 'Active upper interval endpoint';
      const openLabel = 'Open endpoint math keyboard';
      const translated = {
        '公式操作': 'Formula actions',
        '设置定义域': 'Set domain',
        '数学键盘输入': 'Math keyboard input',
        '打开端点数学键盘': openLabel,
        '左端点': lowerLabel,
        '右端点': upperLabel,
        '收起数学键盘': 'Collapse math keyboard',
        '应用': 'Apply',
      };
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: MathDrawingPage(
            controller: controller,
            initialExpression: 'x',
            initialMathematicalMode: false,
            initialShowWebView: false,
            options: MathWorkspaceOptions(
              presentation: MathWorkspacePresentation(
                labels: MathWorkspaceLabels(
                  translate: (source) => translated[source] ?? source,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        expect(target, findsOneWidget);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Formula actions').first);
      await tap(find.text('Set domain'));
      await tap(find.text('Math keyboard input'));
      final dialog = find.byType(Dialog);
      final endpoints = find.descendant(
        of: dialog,
        matching: find.byType(MathFormulaField),
      );
      final toolbar = find.ancestor(
        of: find.text(openLabel),
        matching: find.byType(Wrap),
      );
      Future<void> expectActive(String label) async {
        expect(toolbar, findsOneWidget);
        final active = find.descendant(of: toolbar, matching: find.text(label));
        expect(active, findsOneWidget);
        await tester.ensureVisible(active);
        await tester.pumpAndSettle();
        expect(active.hitTestable(), findsOneWidget);
        final rect = tester.getRect(active);
        final bounds = tester.getRect(toolbar);
        expect(rect.left, greaterThanOrEqualTo(bounds.left));
        expect(rect.right, lessThanOrEqualTo(bounds.right));
        expect(
          rect.top,
          greaterThanOrEqualTo(tester.getRect(find.text(openLabel)).bottom),
        );
        expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
        expect(
          tester.widget<MathKeyboard>(find.byType(MathKeyboard)).activeLabel,
          label,
        );
        expect(tester.takeException(), isNull);
      }

      await tap(endpoints.last);
      await expectActive(upperLabel);
      await tap(find.byTooltip('Collapse math keyboard'));
      await tap(find.text(openLabel));
      await expectActive(upperLabel);
      await tap(find.byTooltip('2'));
      expect(
        tester.widget<MathFormulaField>(endpoints.first).controller.text,
        '',
      );
      expect(
        tester.widget<MathFormulaField>(endpoints.last).controller.text,
        '2',
      );
      await tap(endpoints.first);
      await expectActive(lowerLabel);
      await tap(find.byTooltip('Collapse math keyboard'));
      await tap(find.text(openLabel));
      await expectActive(lowerLabel);
      await tap(find.byTooltip('1'));
      expect(
        tester.widget<MathFormulaField>(endpoints.last).controller.text,
        '2',
      );
      await tap(find.text('Apply'));
      expect(dialog, findsNothing);
      expect(controller.formulas.single.domainMinExpression, '1');
      expect(controller.formulas.single.domainMaxExpression, '2');
      expect(controller.formulas.single.includeDomainMin, isTrue);
      expect(controller.formulas.single.includeDomainMax, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
