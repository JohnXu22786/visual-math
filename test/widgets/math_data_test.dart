import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math/src/models/worksheet_analysis.dart';
import 'package:visual_math/src/widgets/math_data_panel.dart';
import 'package:visual_math/src/widgets/math_worksheet.dart'
    show worksheetRowIds;

void main() {
  testWidgets('short enlarged data view counts only usable samples per view', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 180),
            textScaler: TextScaler.linear(1.8),
          ),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              height: 180,
              child: MathDataPanel(
                sheet: evaluateWorksheet(
                  MathWorksheetData(
                    mode: '2d',
                    rawSources: {
                      'x': ['1', '', '3'],
                      'y': ['1', '2', ''],
                    },
                  ),
                ),
                spatial: false,
                label: (s) => s,
                options: const {},
                capped: false,
                undo: null,
                redo: null,
                onSelect: (_) {},
                onApply: (_, _) {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2 个样本'), findsOneWidget);
    await tester.tap(find.byKey(const Key('data-scatter')));
    await tester.pumpAndSettle();
    expect(find.text('1 个样本'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'overflow rows promoted after deletion respect the ID high-water mark',
    () {
      final oldIds = List.generate(2000, (index) => index);
      MathWorksheetData sheet(List<int> ids) => MathWorksheetData(
        mode: '3d',
        analysisOptions: {'rowIds3D': ids, 'nextRowId3D': 2000},
      );
      final deleted = sheet(oldIds.take(1999).toList());
      expect(worksheetRowIds(deleted, 2000).last, 2000);
      expect(worksheetRowIds(sheet(oldIds), 2000).last, 1999);
    },
  );
  test(
    'finite statistics and exact frequency counts survive extreme values',
    () {
      final s = Distribution([
        double.nan,
        double.infinity,
        1e308,
        1e308,
        -1e308,
        1e308,
      ]);
      expect(
        Distribution([-1e308, 3e-100, 1e308]).mean,
        closeTo(1e-100, 1e-114),
      );
      expect(Distribution([-1e20, 3, 1e20]).mean, closeTo(1, 1e-12));
      expect(s.mean, closeTo(5e307, 1e293));
      expect(s.median, 1e308);
      expect(
        Distribution([double.minPositive, 2 * double.minPositive]).median,
        2 * double.minPositive,
      );
      expect(s.counts, {-1e308: 1, 1e308: 3});
    },
  );
  test(
    'normalized fits reproduce line, parabola, plane and quadratic surface',
    () {
      final tight = fitData(Fit.line, [
        [2.999999999999999e-8, -1],
        [3.0000000000000004e-8, 1],
      ])!;
      expect(
        MathExpression.fromInput(tight.expression)
            .evaluator(3.0000000000000004e-8),
        closeTo(1, 1e-9),
      );
      final tiny = fitData(Fit.line, [
        [-double.minPositive, -1],
        [double.minPositive, 1],
      ])!;
      expect(
        MathExpression.fromInput(tiny.expression).evaluator(double.minPositive),
        closeTo(1, 1e-9),
      );
      for (final scale in [1e-160, 1.0, 1e160]) {
        for (final kind in [Fit.line, Fit.quadratic, Fit.plane, Fit.surface]) {
          final rows = [
            for (double x = -2; x <= 2; x++)
              for (double y = -2; y <= 2; y++)
                [
                  scale * x,
                  if (kind.spatial) scale * y,
                  scale *
                      (1 +
                          2 * x +
                          (kind.spatial ? 3 * y : 0) +
                          (kind == Fit.quadratic || kind == Fit.surface
                              ? x * x
                              : 0) +
                          (kind == Fit.surface ? x * y - y * y : 0)),
                ],
          ];
          final result = fitData(kind, rows)!;
          final expression = result.expression;
          final surface = kind.spatial
              ? Expression3D.surface(expression)
              : null;
          final graph = kind.spatial
              ? null
              : MathExpression.fromInput(expression);
          for (final p in rows) {
            final actual =
                surface?.evaluateSurface(p[0], p[1]) ?? graph!.evaluator(p[0]);
            expect(
              actual / scale,
              closeTo(p.last / scale, 1e-8),
              reason: expression,
            );
          }
        }
      }
    },
  );
  test('orthogonal line is vertical or follows principal direction', () {
    final skewed = fitData(Fit.spaceLine, [
      for (var i = 0; i < 19; i++) [0, 0, 0],
      [2, 2, 2],
    ])!;
    final curve = Expression3D.parametricCurve(skewed.expression);
    final ends = [
      curve.evaluateCurve(0).x,
      curve.evaluateCurve(6.283185307179586).x,
    ]..sort();
    expect(ends.first, lessThan(0));
    expect(ends.last, greaterThan(2));
    final mixed = fitData(Fit.spaceLine, [
      [0, 0, 0],
      [1e16, 2, 0],
    ])!;
    final mixedCurve = Expression3D.parametricCurve(mixed.expression);
    for (final side in [-1.0, 1.0]) {
      final p = mixedCurve.evaluateCurve(
        3.141592653589793 + side / mixed.direction!.first,
      );
      expect(p.y, closeTo(1 + side, 1e-12));
    }
    final huge = fitData(Fit.spaceLine, [
      [0, 0, -1.5e308],
      [0, 0, 1.5e308],
      [0, 0, 1.5e308],
    ]);
    expect(huge?.direction?.last.abs(), closeTo(1, 1e-10));
    final translated = fitData(Fit.spaceLine, [
      [1e16, 0, 0],
      [1e16 + 2, 2, 0],
    ])!.direction!;
    expect(translated[1] / translated[0], closeTo(1, 1e-10));
    for (final scale in [1e-150, 1.0, 1e150]) {
      final line = fitData(Fit.spaceLine, [
        [1, 2, -scale],
        [1, 2, scale],
      ])!;
      final curve = Expression3D.parametricCurve(line.expression);
      expect(curve.isValid, isTrue, reason: line.expression);
      expect(
        curve.evaluateCurve(3).z / scale,
        closeTo(3 - 3.141592653589793, 1e-10),
      );
      expect(line.direction!.last.abs(), closeTo(1, 1e-10));
      final oblique = fitData(Fit.spaceLine, [
        [0, 0, 0],
        [scale, 2 * scale, 3 * scale],
        [2 * scale, 4 * scale, 6 * scale],
      ])!.direction!;
      expect(oblique.last / oblique.first, closeTo(3, 1e-9));
    }
  });
  test(
    'singular, insufficient and non-unique fits do not produce formulas',
    () {
      expect(
        fitData(Fit.line, [
          [1, 2],
          [1, 3],
        ]),
        isNull,
      );
      expect(
        fitData(Fit.surface, [
          [1, 2, 3],
        ]),
        isNull,
      );
      expect(
        fitData(Fit.plane, [
          [1, 2, 3],
          [2, 4, 6],
          [3, 6, 9],
        ]),
        isNull,
      );
      expect(
        fitData(Fit.spaceLine, [
          [1, 0, 0],
          [-1, 0, 0],
          [0, 1, 0],
          [0, -1, 0],
        ]),
        isNull,
      );
    },
  );
  testWidgets('apply, undo, redo and restore linked worksheet fit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.reset);
    final c = MathDrawingController();
    Future<void> open(MathDrawingDocument doc) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            key: UniqueKey(),
            controller: c,
            initialShowWebView: false,
            initialDocument: doc,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('数据').first);
      await tester.pumpAndSettle();
    }

    await open(
      MathDrawingDocument(
        name: 'data',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
          worksheets: {
            '2d': MathWorksheetData(
              mode: '2d',
              rawSources: {
                'x': ['0', '1', '2'],
                'y': ['1', '3', '5'],
              },
            ),
          },
        ),
      ),
    );
    Future<void> tap(String key) async {
      final f = find.byKey(Key(key));
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap('data-fit');
    await tap('data-apply');
    final source = c.formulas.last.rawExpression;
    expect(MathExpression.fromInput(source).evaluator(3), closeTo(7, 1e-8));
    c.setFormulas([
      c.formulas.last.copyWith(
        domainStartExpression: '0',
        includeDomainStart: false,
      ),
    ]);
    await tester.pumpAndSettle();
    await tap('data-undo');
    expect(c.formulas.last.rawExpression, isEmpty);
    await tap('data-redo');
    expect(c.formulas.last.rawExpression, source);
    expect(c.formulas.last.domainStartExpression, '0');
    expect(c.formulas.last.includeDomainStart, isFalse);
    await open(
      MathDrawingDocument.decode(
        MathDrawingDocument(name: 'saved', drawing: c.snapshot!).encode(),
      ),
    );
    expect(c.formulas.last.rawExpression, source);
    Future<void> press(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    c.setFormulas([
      c.formulas.last.copyWith(
        domainStartExpression: '0',
        domainEndExpression: '2',
        includeDomainStart: false,
      ),
    ]);
    await c.plot();
    await tester.pumpAndSettle();
    await press(find.text('公式').first);
    await press(find.byTooltip('公式操作').last);
    await press(find.text('隐藏公式'));
    await tester.tap(find.text('表格').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('2d:0:0:1')), '7');
    await tester.pumpAndSettle();
    expect(
      MathExpression.fromInput(c.formulas.last.rawExpression).evaluator(0),
      closeTo(6, 1e-8),
    );
    await press(find.text('3D'));
    await press(find.byTooltip('公式操作').last);
    await press(find.text('显示公式'));
    await press(find.text('2D'));
    final points = tester
        .state<MathCanvasState>(find.byType(MathCanvas))
        .curvePoints;
    expect(points, isNotEmpty);
    final p = points.first;
    expect(p['y'], closeTo(6 - p['x']!, 1e-7));
    expect(points.every((p) => p['x']! >= 0 && p['x']! <= 2), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '3D scatter and fit preserve geometry and replace the linked output',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final c = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MathDrawingPage(
            controller: c,
            initialShowWebView: false,
            initialDocument: MathDrawingDocument(
              name: 'cloud',
              drawing: MathDrawingSnapshot(
                formulas: const [],
                parameters: const {},
                activeView: ViewMode.mode3D,
                activeTool: ConstructionTool.move,
                viewport2D: Viewport.defaultViewport(),
                camera3D: const Camera3D(),
                projection3D: ProjectionType.parallel,
                scene3D: [Object3D.point(const Point3D(2, 4, 6), label: 'P')],
                worksheets: {
                  '3d': MathWorksheetData(
                    mode: '3d',
                    rawSources: {
                      'x': ['-1', '0', '1', '-1', '0', '1', '-1', '0', '1'],
                      'y': ['-1', '-1', '-1', '0', '0', '0', '1', '1', '1'],
                      'z': ['-2', '-1', '0', '-1', '0', '1', '0', '1', '2'],
                    },
                  ),
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await press(find.text('数据').first);
      await press(find.byKey(const Key('data-scatter')));
      await press(find.byKey(const Key('data-apply')));
      expect(
        c.scene3D.where((o) => o.documentId.startsWith('worksheet-p09:')),
        hasLength(9),
      );
      await press(find.byKey(const Key('data-fit')));
      await press(find.byKey(const Key('data-apply')));
      final id = c.formulas.last.id;
      expect(c.scene3D.where((o) => o.formulaRowId == id), hasLength(1));
      final source = c.formulas.last.rawExpression;
      await press(find.text('平面拟合'));
      await press(find.byKey(const Key('data-apply')));
      expect(
        Expression3D.surface(c.formulas.last.rawExpression)
            .evaluateSurface(3, 4),
        closeTo(7, 1e-8),
      );
      await press(find.byKey(const Key('data-undo')));
      expect(c.formulas.last.rawExpression, source);
      expect(c.scene3D.where((o) => o.label == 'P'), hasLength(1));
      expect(c.activeTool, ConstructionTool.move);
      await press(find.text('表格').first);
      await tester.enterText(find.byKey(const ValueKey('3d:0:0:0')), '');
      await tester.pumpAndSettle();
      expect(
        c.scene3D.where((o) => o.documentId == 'worksheet-p09:0'),
        isEmpty,
      );
      expect(
        c.scene3D.firstWhere((o) => o.documentId == 'worksheet-p09:1').point.x,
        0,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'selecting a preview axis and undoing scatter leaves no worksheet',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: controller,
            initialExpression: 'x^2',
            initialShowWebView: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await press(find.text('数据'));
      await press(find.byKey(const Key('data-axis-y')));
      await press(find.text('y ← f1').last);
      expect(controller.snapshot!.worksheets, isEmpty);
      await press(find.byKey(const Key('data-scatter')));
      await press(find.byKey(const Key('data-apply')));
      expect(
        controller.snapshot!.worksheets['2d']!.analysisOptions['scatterAxes'],
        ['x', 'f1'],
      );
      await press(find.byKey(const Key('data-undo')));
      expect(controller.snapshot!.worksheets, isEmpty);
      await press(find.byKey(const Key('data-redo')));
      expect(
        controller.snapshot!.worksheets['2d']!.analysisOptions['scatterAxes'],
        ['x', 'f1'],
      );
      await press(find.byKey(const Key('data-fit')));
      await press(find.byKey(const Key('data-apply')));
      controller.setFormulas([controller.formulas.first]);
      await tester.pumpAndSettle();
      await press(find.byKey(const Key('data-undo')));
      expect(
        controller.snapshot!.worksheets['2d']?.analysisOptions['scatterAxes'],
        isNull,
      );
      expect(controller.formulas, hasLength(1));
      await press(find.byKey(const Key('data-redo')));
      expect(controller.formulas, hasLength(1));
      await press(find.byKey(const Key('data-scatter')));
      await press(find.byKey(const Key('data-apply')));
      await press(find.byKey(const Key('data-undo')));
      expect(
        controller.snapshot!.worksheets['2d']?.analysisOptions['scatterAxes'],
        ['x', 'f1'],
      );
    },
  );

  testWidgets(
    'missing axis requires an explicit column before applying a fit',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathDataPanel(
              sheet: evaluateWorksheet(
                MathWorksheetData(
                  mode: '2d',
                  rawSources: {
                    'x': ['1', '2', '3'],
                  },
                ),
              ),
              spatial: false,
              label: (s) => s,
              options: const {},
              capped: false,
              undo: null,
              redo: null,
              onSelect: (_) {},
              onApply: (_, _) {},
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('data-fit')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('data-apply')))
            .onPressed,
        isNull,
      );
      expect(find.textContaining('请选择坐标列'), findsOneWidget);
    },
  );

  testWidgets(
    'a surface outside the finite plot range cannot replace a valid fit',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathDataPanel(
              sheet: evaluateWorksheet(
                MathWorksheetData(
                  mode: '3d',
                  rawSources: {
                    'x': ['10', '11', '10'],
                    'y': ['0', '0', '1'],
                    'z': ['0', '1e308', '0'],
                  },
                ),
              ),
              spatial: true,
              label: (s) => s,
              options: const {
                'fitId': 'applied',
                'fitKind': 'plane',
                'fitSource': '',
              },
              capped: false,
              undo: null,
              redo: null,
              onSelect: (_) {},
              onApply: (_, _) {},
            ),
          ),
        ),
      );
      expect(find.textContaining('已关联的拟合'), findsOneWidget);
      await tester.tap(find.byKey(const Key('data-fit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(Fit.plane.label));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('data-apply')))
            .onPressed,
        isNull,
      );
      expect(find.textContaining('请调整样本量级'), findsOneWidget);
    },
  );

  testWidgets(
    'deleting earlier formulas preserves the selected formula row identity',
    (tester) async {
      final c = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(controller: c, initialShowWebView: false),
        ),
      );
      await tester.pumpAndSettle();
      c.setFormulas([
        for (var i = 1; i <= 3; i++)
          FormulaEntry(
            id: 'source-$i',
            rawExpression: '$i*x',
            color: Colors.blue,
          ),
      ]);
      await tester.pumpAndSettle();
      Future<void> press(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await press(find.text('数据'));
      await press(find.byKey(const Key('data-axis-y')));
      await press(find.text('y ← f2').last);
      await press(find.byKey(const Key('data-fit')));
      await press(find.byKey(const Key('data-apply')));
      expect(
        MathExpression.fromInput(c.formulas.last.rawExpression).evaluator(3),
        closeTo(6, 1e-8),
      );
      await press(find.byKey(const Key('data-undo')));
      c.setFormulas(c.formulas.skip(1).toList());
      await tester.pumpAndSettle();
      await press(find.byKey(const Key('data-redo')));
      expect(
        MathExpression.fromInput(c.formulas.last.rawExpression).evaluator(3),
        closeTo(6, 1e-8),
      );
      c.setFormulas(c.formulas.skip(1).toList());
      await tester.pumpAndSettle();
      expect(c.formulas.last.rawExpression, isEmpty);
    },
  );

  testWidgets(
    'restored missing formula IDs stay reserved when adding a formula',
    (tester) async {
      final c = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(controller: c, initialShowWebView: false),
        ),
      );
      await tester.pumpAndSettle();
      final next = int.parse(c.formulas.first.id.split('-').last) + 1;
      final missing = 'row-$next';
      c.restore(
        MathDrawingSnapshot(
          formulas: c.formulas,
          parameters: const {},
          activeView: ViewMode.mode2D,
          activeTool: ConstructionTool.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: const [],
          worksheets: {
            '2d': MathWorksheetData(
              mode: '2d',
              rawSources: {
                'x': ['1', '2'],
              },
              analysisOptions: {
                'formulaColumnIds': {'f2': missing},
                'scatterAxes': ['x', 'f2'],
              },
            ),
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加公式'));
      await tester.pumpAndSettle();
      expect(c.formulas, hasLength(2));
      expect(c.formulas.last.id, isNot(missing));
    },
  );

  testWidgets(
    'changing scatter points retains the first intersection selection',
    (tester) async {
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathCanvas3D(
              key: key,
              currentTool: ConstructionTool.intersectionPoint,
            ),
          ),
        ),
      );
      final state = key.currentState!;
      Offset screen(Point3D point) {
        final p = worldToScreen(
          point,
          state.camera,
          Projection3D.parallel(
            width: 800,
            height: 600,
            scale: state.camera.distance * .6,
          ),
        );
        return Offset(p.x, p.y);
      }

      Object3D sample(double y) =>
          Object3D.point(Point3D(5, y, 5))
              .copyWith(documentId: 'worksheet-p09:0');
      state.setObjects([
        sample(5),
        const Object3D.line(Point3D(0, 0, -1), Point3D(1, 0, 1)),
      ]);
      await tester.pump();
      await tester.tapAt(screen(const Point3D(.5, 0, 0)));
      await tester.pump();
      state.replaceWorksheetPoints([sample(6)]);
      state.setObjects([...state.objects, const Object3D.plane(c: 1, d: 0)]);
      await tester.pump();
      await tester.tapAt(screen(const Point3D(0, 2, 0)));
      await tester.pump();
      expect(
        state.objects.where(
          (o) => o.type == Object3DType.point && o.point.x == .5,
        ),
        hasLength(1),
      );
    },
  );

  testWidgets('moving a worksheet source refreshes completed constructions', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MathCanvas3D(key: key)),
      ),
    );
    final state = key.currentState!;
    const a = Point3D(0, 0, 0),
        b = Point3D(2, 0, 0),
        changed = Point3D(0, 2, 0);
    const id = 'worksheet-p09:0';
    state.setObjects([
      const Object3D.point(a).copyWith(documentId: id),
      const Object3D.line(a, b).copyWith(documentId: 'line'),
    ]);
    state.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'line',
          tool: ConstructionTool.line,
          inputPoints: [a, b],
          sourcePointIds: [id, null],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 3,
        ),
      ],
    );
    state.replaceWorksheetPoints([
      const Object3D.point(changed).copyWith(documentId: id),
    ]);
    expect(
      state.documentConstructionDependencies.single.inputPoints.first,
      changed,
    );
  });

  testWidgets(
    'restoring a worksheet with skipped rows retains both legacy construction inputs',
    (tester) async {
      final c = MathDrawingController();
      const a = Point3D(1, 2, 3), b = Point3D(4, 5, 6);
      final snapshot = MathDrawingSnapshot(
        formulas: const [],
        parameters: const {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: Viewport.defaultViewport(),
        camera3D: const Camera3D(),
        projection3D: ProjectionType.parallel,
        scene3D: [
          const Object3D.point(a).copyWith(documentId: 'worksheet-p09:0'),
          const Object3D.point(b).copyWith(documentId: 'worksheet-p09:1'),
          const Object3D.line(a, b).copyWith(documentId: 'line'),
        ],
        constructionDependencies3D: [
          ConstructionDependency(
            objectId: 'line',
            tool: ConstructionTool.line,
            inputPoints: [a, b],
            sourcePointIds: ['worksheet-p09:0', 'worksheet-p09:1'],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 3,
          ),
        ],
        worksheets: {
          '3d': MathWorksheetData(
            mode: '3d',
            rawSources: {
              'x': ['', '1', '4'],
              'y': ['', '2', '5'],
              'z': ['', '3', '6'],
              'other': ['', '', '6'],
            },
          ),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: c,
            initialShowWebView: false,
            initialDocument: MathDrawingDocument(
              name: 'legacy',
              drawing: snapshot,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var attempt = 0; attempt < 2; attempt++) {
        expect(c.snapshot!.constructionDependencies3D.single.sourcePointIds, [
          'worksheet-p09:1',
          'worksheet-p09:2',
        ]);
        c.restore(c.snapshot!);
        await tester.pumpAndSettle();
      }
      Future<void> press(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await press(find.text('数据'));
      await press(find.byKey(const Key('data-scatter')));
      await press(find.byKey(const Key('data-axis-z')));
      await press(find.text('z ← other').last);
      await press(find.byKey(const Key('data-apply')));
      expect(c.snapshot!.constructionDependencies3D, isEmpty);
      await press(find.byKey(const Key('data-undo')));
      expect(c.snapshot!.constructionDependencies3D.single.sourcePointIds, [
        'worksheet-p09:1',
        'worksheet-p09:2',
      ]);
    },
  );

  testWidgets('worksheet deletion and undo keep surviving sample IDs', (
    tester,
  ) async {
    final c = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: c,
          initialShowWebView: false,
          options: const MathWorkspaceOptions(initialView: ViewMode.mode3D),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('表格'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('3d:0:0:0')), '42');
    await tester.pumpAndSettle();
    Future<void> press(String text) async {
      final f = find.byTooltip(text);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    final scene = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    const a = Point3D(42, 0, 0), b = Point3D(-4, 0, 0);
    scene.setObjects([
      ...scene.objects,
      const Object3D.line(a, b).copyWith(documentId: 'line'),
    ]);
    scene.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'line',
          tool: ConstructionTool.line,
          inputPoints: [a, b],
          sourcePointIds: ['worksheet-p09:0', 'worksheet-p09:1'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 3,
        ),
      ],
    );
    await press('删除第 1 行');
    expect(c.scene3D.where((o) => o.documentId == 'worksheet-p09:0'), isEmpty);
    expect(
      c.scene3D.firstWhere((o) => o.documentId == 'worksheet-p09:1').point.x,
      -4,
    );
    await press('撤销');
    expect(
      c.scene3D.firstWhere((o) => o.documentId == 'worksheet-p09:0').point.x,
      42,
    );
    expect(
      scene.documentConstructionDependencies.single.sourcePointIds.first,
      'worksheet-p09:0',
    );
    await press('重做');
    expect(
      c.scene3D.firstWhere((o) => o.documentId == 'worksheet-p09:1').point.x,
      -4,
    );
    await press('撤销');
    await tester.enterText(find.byKey(const ValueKey('3d:4:0:0')), '23');
    await tester.pumpAndSettle();
    expect(
      scene.documentConstructionDependencies.single.inputPoints.first.x,
      23,
    );
    await tester.enterText(find.byKey(const ValueKey('3d:4:0:0')), '');
    await tester.pumpAndSettle();
    String? label() =>
        c.scene3D.firstWhere((o) => o.documentId == 'worksheet-p09:1').label;
    expect(label(), 'W2');
    await press('删除第 1 行');
    expect(label(), 'W1');
    await press('撤销');
    expect(label(), 'W2');
  });
  testWidgets('a missing formula name cannot be claimed by a new raw column', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathWorksheet(
            mode: '2d',
            data: MathWorksheetData(
              mode: '2d',
              analysisOptions: {
                'formulaColumnIds': {'f1': 'source'},
              },
            ),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('添加列'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'f1',
    );
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(find.text('列名称已存在。'), findsOneWidget);
  });

  testWidgets(
    'first worksheet edit keeps preview axes and undo respects deleted sources',
    (tester) async {
      final c = MathDrawingController();
      await tester.pumpWidget(
        MaterialApp(
          home: MathDrawingPage(
            controller: c,
            initialExpression: 'x^2',
            initialShowWebView: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await press(find.text('数据'));
      await press(find.byKey(const Key('data-axis-y')));
      await press(find.text('y ← f1').last);
      await press(find.text('表格'));
      await tester.enterText(find.byKey(const ValueKey('2d:0:0:0')), '42');
      await tester.pumpAndSettle();
      expect(c.snapshot!.worksheets['2d']!.analysisOptions['dataAxes'], [
        'x',
        'f1',
      ]);
      c.setFormulas(const []);
      await tester.pumpAndSettle();
      await press(find.byTooltip('撤销'));
      expect(
        c.snapshot!.worksheets['2d']!.calculatedColumns.containsKey('f1'),
        isFalse,
      );
      expect(find.text('f1'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(MathWorksheet),
          matching: find.byIcon(Icons.link),
        ),
        findsNothing,
      );
    },
  );

  testWidgets('deleting a raw axis prevents a new formula taking it over', (
    tester,
  ) async {
    final c = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: c,
          initialShowWebView: false,
          initialDocument: MathDrawingDocument(
            name: 'raw',
            drawing: MathDrawingSnapshot(
              formulas: const [],
              parameters: const {},
              activeView: ViewMode.mode2D,
              activeTool: ConstructionTool.move,
              viewport2D: Viewport.defaultViewport(),
              camera3D: const Camera3D(),
              projection3D: ProjectionType.parallel,
              scene3D: const [],
              worksheets: {
                '2d': MathWorksheetData(
                  mode: '2d',
                  rawSources: {
                    'x': ['1', '2'],
                    'f1': ['2', '4'],
                    'f2': ['3', '5'],
                  },
                  analysisOptions: {
                    'dataAxes': ['x', 'f1'],
                    'scatterAxes': ['x', 'f1'],
                  },
                ),
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await press(find.text('表格'));
    await press(find.byTooltip('删除 f1 列'));
    await press(find.byTooltip('删除 f2 列'));
    c.setFormulas([
      c.formulas.first.copyWith(rawExpression: 'x^2'),
      c.formulas.first.copyWith(id: 'other', rawExpression: 'x+1'),
    ]);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MathWorksheet>(find.byType(MathWorksheet))
          .data
          .calculatedColumns
          .containsKey('f2'),
      isFalse,
    );
    await press(find.text('数据'));
    expect(find.textContaining('请选择坐标列'), findsOneWidget);
    await press(find.text('表格'));
    await press(find.byTooltip('撤销'));
    expect(c.snapshot!.worksheets['2d']!.rawSources['f2'], ['3', '5']);
    await press(find.byTooltip('撤销'));
    expect(c.snapshot!.worksheets['2d']!.rawSources['f1'], ['2', '4']);
  });
}
