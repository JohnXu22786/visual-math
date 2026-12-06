import 'dart:async';

import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

Widget _buildTestApp({
  String? initialExpression,
  MathDrawingController? controller,
}) {
  return MaterialApp(
    home: MathDrawingPage(
      initialExpression: initialExpression,
      controller: controller,
      initialMathematicalMode: false,
      initialShowWebView: false,
    ),
    localizationsDelegates: const [
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  editorInteractionTests();

  group('MathDrawingPage - toolbar controls', () {
    testWidgets('add action moves to app bar and keeps graph fit control', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      final addButton = find.byTooltip('添加公式');
      expect(addButton, findsOneWidget);
      expect(
        find.ancestor(of: addButton, matching: find.byType(AppBar)),
        findsOneWidget,
      );
      expect(find.byTooltip('重置视图'), findsNothing);
      expect(find.byTooltip('缩放至适合'), findsOneWidget);

      await tester.tap(addButton);
      await tester.pump();
      expect(find.byType(TextField), findsNWidgets(2));
    });
  });

  group('MathDrawingPage - adjustable parameters', () {
    MathCanvasState canvas(WidgetTester tester) =>
        tester.state<MathCanvasState>(find.byType(MathCanvas));
    MathParameterControls controls(WidgetTester tester) => tester
        .widget<MathParameterControls>(find.byType(MathParameterControls));

    testWidgets(
      'shared sliders update committed curves without submitting drafts',
      (tester) async {
        await tester.pumpWidget(_buildTestApp(initialExpression: 'A*x'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('添加公式'));
        await tester.pump();
        await tester.enterText(find.byType(TextField).at(1), '2*A*x');
        await tester.tap(find.byTooltip('绘制').first);
        await tester.pumpAndSettle();
        expect(controls(tester).parameters.keys, ['A']);
        final original = canvas(tester).curvePoints;
        expect(original, isNotEmpty);

        await tester.enterText(find.byType(TextField).first, 'A*x+100');
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(3));
        await tester.pump();
        final updated = canvas(tester).curvePoints;
        expect(updated.length, original.length);
        for (var i = 0; i < updated.length; i += 37) {
          expect(updated[i]['y'], closeTo(original[i]['y']! * 3, 1e-9));
        }
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'A*x+100',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '3D plots use and follow shared parameters without plotting drafts',
      (tester) async {
        final controller = MathDrawingController();
        await tester.pumpWidget(
          _buildTestApp(initialExpression: 'A*x', controller: controller),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(2));
        await tester.pump();
        await tester.tap(find.text('3D'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        final canvas3d = tester.state<MathCanvas3DState>(
          find.byType(MathCanvas3D),
        );
        Object3D plot() =>
            canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
        final id = plot().documentId;
        expect(
          plot().vertices.first.z,
          closeTo(2 * plot().vertices.first.x, 1e-8),
        );
        await tester.enterText(find.byType(TextField), 'A*x+100');
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(3));
        await tester.pump();
        expect(plot().documentId, id);
        expect(plot().label, 'A*x');
        expect(
          plot().vertices.first.z,
          closeTo(3 * plot().vertices.first.x, 1e-8),
        );
        final reopened = MathDrawingDocument.decode(
          MathDrawingDocument(
            name: 'plot',
            drawing: controller.snapshot!,
          ).encode(),
        );
        expect(
          reopened.drawing.scene3D
              .singleWhere((o) => o.documentId == id)
              .vertices
              .first
              .z,
          closeTo(plot().vertices.first.z, 1e-8),
        );
      },
    );

    testWidgets('3D-only parametric curves follow their parameter', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '(1/(A-1), t, 0)');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      Object3D plot() =>
          canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      expect(controls(tester).parameters.keys, contains('A'));
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(2));
      await tester.pump();
      expect(plot().vertices.last.x, closeTo(1, 1e-8));
      await tester.enterText(find.byType(TextField), '(1/A, t, 0)');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pumpAndSettle();
      final id = plot().documentId;
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(0));
      await tester.pump();
      expect(plot().documentId, id);
      expect(plot().vertices, isEmpty);
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(1));
      await tester.pump();
      expect(plot().vertices, isNotEmpty);
      expect(plot().vertices.first.x, closeTo(1, 1e-8));
    });

    testWidgets('parameter refresh preserves attached round constructions', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'A*x', controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      final plot = canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      const center = Point3D(1, 0, 1);
      const rim = Point3D(2, 0, 1);
      canvas3d.setObjects([
        ...canvas3d.objects,
        Object3D.point(center).copyWith(documentId: 'center'),
        Object3D.point(rim).copyWith(documentId: 'rim'),
        Object3D.curve(points: const [center, rim])
            .copyWith(documentId: 'circle'),
      ]);
      canvas3d.restoreDocumentRelationships(
        pointAttachments: [
          PointAttachment(pointId: 'center', targetId: plot.documentId),
        ],
        constructionDependencies: [
          ConstructionDependency(
            objectId: 'circle',
            tool: ConstructionTool.circle,
            inputPoints: [center, rim],
            sourcePointIds: ['center', 'rim'],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 3,
          ),
        ],
      );
      controls(tester)
          .onChanged('A', controls(tester).parameters['A']!.withValue(2));
      await tester.pumpAndSettle();
      final movedCenter = canvas3d.objects
          .singleWhere((o) => o.documentId == 'center')
          .point;
      expect(movedCenter, isNot(center));
      final circle = canvas3d.objects.singleWhere(
        (o) => o.documentId == 'circle',
      );
      expect(circle.vertices.length, greaterThan(2));
      expect(
        circle.vertices.every(
          (p) => p.x.isFinite && p.y.isFinite && p.z.isFinite,
        ),
        isTrue,
      );
      expect(
        canvas3d.documentPointAttachments.single.targetId,
        plot.documentId,
      );
      expect(canvas3d.documentConstructionDependencies.single.sourcePointIds, [
        'center',
        'rim',
      ]);
      final restored = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'round',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      expect(restored.pointAttachments3D.single.targetId, plot.documentId);
      expect(restored.constructionDependencies3D.single.sourcePointIds, [
        'center',
        'rim',
      ]);
      expect(
        restored.scene3D
            .singleWhere((o) => o.documentId == 'circle')
            .vertices
            .length,
        circle.vertices.length,
      );
    });

    testWidgets(
      'partial parameter replacement retains controls required by 3D plots',
      (tester) async {
        final controller = MathDrawingController();
        await tester.pumpWidget(_buildTestApp(controller: controller));
        await tester.pumpAndSettle();
        await tester.tap(find.text('3D'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'A*x+B');
        await tester.pump();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        controller.setParameters({'A': MathParameter(value: 2)});
        await tester.pumpAndSettle();
        expect(controls(tester).parameters.keys, containsAll(['A', 'B']));
        controls(tester)
            .onChanged('B', controls(tester).parameters['B']!.withValue(3));
        await tester.pump();
        final canvas3d = tester.state<MathCanvas3DState>(
          find.byType(MathCanvas3D),
        );
        final p = canvas3d.objects
            .singleWhere((o) => o.formulaRowId != null)
            .vertices
            .first;
        expect(p.z, closeTo(2 * p.x + 3, 1e-8));
      },
    );

    testWidgets('uppercase and lowercase parameters drive 3D surfaces', (
      tester,
    ) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'X*x+a');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      Object3D plot() =>
          canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      expect(controls(tester).parameters.keys, containsAll(['X', 'a']));
      controls(tester)
          .onChanged('X', controls(tester).parameters['X']!.withValue(2));
      await tester.pump();
      controls(tester)
          .onChanged('a', controls(tester).parameters['a']!.withValue(3));
      await tester.pump();
      final p = plot().vertices.first;
      expect(p.z, closeTo(2 * p.x + 3, 1e-8));
      final restored = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'case',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      expect(restored.parameters['X']!.value, 2);
      expect(restored.parameters['a']!.value, 3);
      expect(
        restored.scene3D
            .singleWhere((o) => o.formulaRowId != null)
            .vertices
            .first
            .z,
        closeTo(p.z, 1e-8),
      );
    });

    testWidgets('uppercase and lowercase parameters drive 3D curves', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '(T*t, a*t, 0)');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制'));
      await tester.pumpAndSettle();
      final canvas3d = tester.state<MathCanvas3DState>(
        find.byType(MathCanvas3D),
      );
      Object3D plot() =>
          canvas3d.objects.singleWhere((o) => o.formulaRowId != null);
      expect(controls(tester).parameters.keys, containsAll(['T', 'a']));
      controls(tester)
          .onChanged('T', controls(tester).parameters['T']!.withValue(2));
      await tester.pump();
      controls(tester)
          .onChanged('a', controls(tester).parameters['a']!.withValue(4));
      await tester.pump();
      final p = plot().vertices.last;
      expect(p.y, closeTo(2 * p.x, 1e-8));
      expect(p.x, closeTo(4 * 3.141592653589793, 1e-8));
    });

    testWidgets(
      'plotting in 3D does not expose the y coordinate as a parameter',
      (tester) async {
        await tester.pumpWidget(_buildTestApp(initialExpression: 'x+y'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('3D'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        expect(find.byType(MathParameterControls), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'parameter settings survive replot and visibility reconciliation',
      (tester) async {
        await tester.pumpWidget(_buildTestApp(initialExpression: 'A*x'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        controls(tester).onChanged(
          'A',
          controls(tester).parameters['A']!
              .reconfigure(min: 0, max: 3, step: 0.25, value: 2.5),
        );
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'A*x+2');
        await tester.pump();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        final parameter = controls(tester).parameters['A']!;
        expect(
          [parameter.value, parameter.min, parameter.max, parameter.step],
          [2.5, 0, 3, 0.25],
        );
        final point = canvas(tester).curvePoints.first;
        expect(point['y'], closeTo(2.5 * point['x']! + 2, 1e-9));

        await tester.tap(find.byTooltip('隐藏公式'));
        await tester.pumpAndSettle();
        expect(find.byType(MathParameterControls), findsNothing);
        expect(canvas(tester).curvePoints, isEmpty);
        await tester.tap(find.byTooltip('显示公式'));
        await tester.pumpAndSettle();
        expect(controls(tester).parameters['A']!.value, 2.5);
        expect(controls(tester).parameters['A']!.step, 0.25);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'implicit curves use shared parameters excluding coordinates and constants',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(initialExpression: r'x^2+y^2=A+0*e+0*\pi'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('绘制'));
        await tester.pumpAndSettle();
        expect(controls(tester).parameters.keys, ['A']);
        final before = canvas(tester).curvePoints
            .map((point) => point['x']!.abs())
            .reduce((a, b) => a > b ? a : b);
        controls(tester)
            .onChanged('A', controls(tester).parameters['A']!.withValue(4));
        await tester.pump();
        final after = canvas(tester).curvePoints
            .map((point) => point['x']!.abs())
            .reduce((a, b) => a > b ? a : b);
        expect(before, closeTo(1, 0.08));
        expect(after, closeTo(2, 0.08));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('MathDrawingPage - formula input', () {
    testWidgets('checkmark button plots formulas', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();

      await tester.tap(find.byIcon(Icons.check_circle_outline));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('MathDrawingPage - multi formula', () {
    testWidgets('add button adds another row', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      expect(find.byType(TextField), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();

      expect(find.byType(TextField), findsNWidgets(2));
    });

    testWidgets('remove button with confirmation removes formula', (
      tester,
    ) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      // Add a second formula
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      expect(find.byType(TextField), findsNWidgets(2));

      // Tap remove on first formula
      await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Confirmation dialog should appear
      expect(find.text('删除'), findsWidgets);

      // Confirm deletion
      await tester.tap(find.text('删除').last);
      await tester.pump();

      // Now 1 formula should remain
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('add button only on first row', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();

      // There should be exactly 1 add button (only on first row)
      expect(find.byIcon(Icons.add), findsOneWidget);
    });

    testWidgets('eye toggle hides formula', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();

      // Tap eye to toggle
      await tester.tap(find.byIcon(Icons.visibility));
      await tester.pump();

      // Should now show eye-off icon
      expect(find.byIcon(Icons.visibility_off), findsOneWidget);
    });

    testWidgets(
      'hide and delete remove committed plots with an invalid draft',
      (tester) async {
        for (final is3D in [false, true]) {
          for (final delete in [false, true]) {
            await tester.pumpWidget(_buildTestApp(initialExpression: 'x'));
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('添加公式'));
            await tester.pump();
            await tester.enterText(find.byType(TextField).at(1), 'x+2');
            if (is3D) {
              await tester.tap(find.text('3D'));
              await tester.pumpAndSettle();
            }
            await tester.tap(find.byTooltip('绘制').first);
            await tester.pumpAndSettle();
            final canvas2D = tester.state<MathCanvasState>(
              find.byType(MathCanvas, skipOffstage: false),
            );
            final canvas3D = tester.state<MathCanvas3DState>(
              find.byType(MathCanvas3D, skipOffstage: false),
            );
            if (is3D) {
              expect(
                canvas3D.objects.where((o) => o.formulaRowId != null),
                hasLength(2),
              );
            } else {
              expect(
                canvas2D.curvePoints.any(
                  (p) => (p['y']! - p['x']! - 2).abs() < 0.01,
                ),
                isTrue,
              );
            }
            await tester.enterText(find.byType(TextField).first, 'x+');
            if (delete) {
              await tester.tap(find.byIcon(Icons.remove_circle_outline).last);
              await tester.pumpAndSettle();
              await tester.tap(find.text('删除').last);
            } else {
              await tester.tap(find.byIcon(Icons.visibility).last);
            }
            await tester.pumpAndSettle();
            if (is3D) {
              expect(
                canvas3D.objects
                    .where((o) => o.formulaRowId != null)
                    .map((o) => o.label),
                ['x'],
              );
            } else {
              expect(canvas2D.curvePoints, isNotEmpty);
              expect(
                canvas2D.curvePoints.every(
                  (p) => (p['y']! - p['x']!).abs() < 0.01,
                ),
                isTrue,
              );
            }
            expect(
              tester
                  .widget<TextField>(find.byType(TextField).first)
                  .controller!
                  .text,
              'x+',
            );
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets('each view tracks its own plotted expression', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      bool canPlot() =>
          tester
              .widget<IconButton>(
                find
                    .ancestor(
                      of: find.byIcon(Icons.check_circle_outline),
                      matching: find.byType(IconButton),
                    )
                    .first,
              )
              .onPressed !=
          null;

      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();
      expect(canPlot(), isFalse);

      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      expect(canPlot(), isTrue);
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();
      expect(canPlot(), isFalse);

      await tester.tap(find.byIcon(Icons.visibility));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      expect(canPlot(), isTrue);
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.visibility_off));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      expect(canPlot(), isTrue);
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'x+y');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();
      expect(canPlot(), isFalse);
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      expect(canPlot(), isTrue);
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();
      expect(canPlot(), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('plotting across tabs keeps formulas alive', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      // Enter formula
      await tester.enterText(find.byType(TextField), 'x^2');
      await tester.pump();

      // Plot it
      await tester.tap(find.byIcon(Icons.check_circle_outline));
      await tester.pumpAndSettle();

      // Switch to 3D tab
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();

      // Switch back to 2D tab
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();

      // Text field should still have the formula
      final tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.controller?.text, equals('x^2'));

      // Canvas should still be present
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('3D display toggles immediately publish their snapshot', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));

    for (var i = 0; i < 2; i++) {
      canvas.toggleAxes();
      expect(controller.snapshot!.showAxes3D, canvas.showAxes);
      canvas.toggleGrid();
      expect(controller.snapshot!.showGrid3D, canvas.showGrid);
      canvas.togglePlane();
      expect(controller.snapshot!.showPlane3D, canvas.showPlane);
    }
  });

  testWidgets('3D replot retains object style through document round trip', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final original = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([
      original.copyWith(
        color: 0xff123456,
        edgeWidth: 4.5,
        showEdges: false,
        opacity: 0.4,
        visible: false,
        transformOrigin: true,
      ),
    ]);
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();

    void check(Object3D plot) {
      expect(plot.documentId, original.documentId);
      expect(plot.formulaRowId, original.formulaRowId);
      expect(plot.label, 'x-y');
      expect(
        plot.vertices.first.z,
        closeTo(plot.vertices.first.x - plot.vertices.first.y, 1e-8),
      );
      expect(plot.color, 0xff123456);
      expect(plot.edgeWidth, 4.5);
      expect(plot.showEdges, isFalse);
      expect(plot.opacity, 0.4);
      expect(plot.visible, isFalse);
      expect(plot.transformOrigin, isTrue);
    }

    check(canvas.objects.singleWhere((o) => o.formulaRowId != null));
    final reopened = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'plot', drawing: controller.snapshot!).encode(),
    );
    check(reopened.drawing.scene3D.singleWhere((o) => o.formulaRowId != null));
  });

  testWidgets('clearing a 3D formula does not restore its cached plot', (
    tester,
  ) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      hasLength(1),
    );

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      isEmpty,
    );

    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      isEmpty,
    );
  });

  testWidgets(
    'formula color picker updates existing 3D plot from either view',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(_buildTestApp(controller: controller));
      await tester.pump();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x+y');
      await tester.pump();
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();
      final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      var sceneChanges = 0;
      controller.onSceneChanged = (_) => sceneChanges++;
      for (final view in ['3D', '2D']) {
        if (view == '2D') {
          await tester.tap(find.text('2D'));
          await tester.pumpAndSettle();
        }
        final row = find
            .ancestor(
              of: find.byType(TextField).first,
              matching: find.byType(Row),
            )
            .first;
        final colorButton = find
            .descendant(of: row, matching: find.byType(GestureDetector))
            .first;
        final previousChanges = sceneChanges;
        await tester.tap(colorButton);
        await tester.pumpAndSettle();
        await tester.tap(
          find.bySemanticsLabel(view == '3D' ? '公式颜色 2' : '公式颜色 3'),
        );
        await tester.pumpAndSettle();
        final plot = canvas.objects.singleWhere((o) => o.formulaRowId != null);
        expect(plot.color, controller.formulas.first.color.toARGB32());
        expect(sceneChanges, previousChanges + 1);
      }
    },
  );

  testWidgets('3D plot style survives hiding and showing a formula', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final old = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([
      old.copyWith(
        color: 0xff123456,
        opacity: 0.4,
        edgeWidth: 4.5,
        showEdges: false,
        visible: false,
        transformOrigin: true,
      ),
    ]);
    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);
    final hiddenDocument = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'hidden',
        drawing: controller.snapshot!,
      ).encode(),
    );
    controller.restore(hiddenDocument.drawing);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();
    final plot = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(plot.documentId, old.documentId);
    expect(plot.color, 0xff123456);
    expect(plot.opacity, 0.4);
    expect(plot.edgeWidth, 4.5);
    expect(plot.showEdges, isFalse);
    expect(plot.visible, isFalse);
    expect(plot.transformOrigin, isTrue);
    final restored = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'plot', drawing: controller.snapshot!).encode(),
    );
    final saved = restored.drawing.scene3D.singleWhere(
      (o) => o.formulaRowId != null,
    );
    expect(saved.color, plot.color);
    expect(saved.opacity, plot.opacity);
    expect(saved.edgeWidth, plot.edgeWidth);
    expect(saved.showEdges, plot.showEdges);
    expect(saved.visible, plot.visible);
    expect(saved.transformOrigin, plot.transformOrigin);

    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    final replotted = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(replotted.color, plot.color);
    expect(replotted.edgeWidth, plot.edgeWidth);
    expect(replotted.showEdges, plot.showEdges);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    final formulaRow = find
        .ancestor(of: find.byType(TextField).first, matching: find.byType(Row))
        .first;
    final colorButton = find
        .descendant(of: formulaRow, matching: find.byType(GestureDetector))
        .first;
    await tester.tap(colorButton);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('公式颜色 2'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    final recreated = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(recreated.color, controller.formulas.first.color.toARGB32());
    expect(recreated.color, isNot(plot.color));
    expect(recreated.edgeWidth, plot.edgeWidth);
    expect(recreated.showEdges, plot.showEdges);
  });

  testWidgets('showing a 3D formula in 2D restores it when returning to 3D', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final original = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([original.copyWith(color: 0xff123456, opacity: 0.4)]);

    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);

    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);

    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final restored = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    expect(restored.documentId, original.documentId);
    expect(restored.color, 0xff123456);
    expect(restored.opacity, 0.4);
  });

  testWidgets('restored 3D formulas use current shared parameters', (
    tester,
  ) async {
    await tester.pumpWidget(_buildTestApp(initialExpression: 'A*x'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final original = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    canvas.setObjects([original.copyWith(color: 0xff123456, opacity: 0.4)]);

    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();

    final controls = tester.widget<MathParameterControls>(
      find.byType(MathParameterControls),
    );
    controls.onChanged('A', controls.parameters['A']!.withValue(2));
    await tester.pump();
    expect(canvas.objects.where((o) => o.formulaRowId != null), isEmpty);

    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final restored = canvas.objects.singleWhere((o) => o.formulaRowId != null);
    final nonzeroVertex = restored.vertices.firstWhere((p) => p.x.abs() > 1e-6);
    expect(nonzeroVertex.z, closeTo(2 * nonzeroVertex.x, 1e-8));
    expect(restored.documentId, original.documentId);
    expect(restored.color, 0xff123456);
    expect(restored.opacity, 0.4);
  });

  testWidgets('restoring invalid formula keeps a linked unlabeled 3D object', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pumpAndSettle();

    final current = controller.snapshot!;
    final formula = current.formulas.single.copyWith(
      rawExpression: 'x +',
      clearParsed: true,
    );
    final document = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'unlabeled saved plot',
        drawing: MathDrawingSnapshot(
          formulas: [formula],
          parameters: {},
          activeView: ViewMode.mode3D,
          activeTool: ConstructionTool.move,
          viewport2D: current.viewport2D,
          camera3D: current.camera3D,
          projection3D: current.projection3D,
          scene3D: [
            Object3D.point(const Point3D(1, 2, 3)).copyWith(
              documentId: 'saved-invalid-plot',
              formulaRowId: formula.id,
            ),
          ],
        ),
      ).encode(),
    );

    controller.restore(document.drawing);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(controller.snapshot!.scene3D, hasLength(1));
    expect(
      controller.snapshot!.scene3D.single.documentId,
      'saved-invalid-plot',
    );
    expect(controller.snapshot!.scene3D.single.formulaRowId, formula.id);
    expect(controller.snapshot!.scene3D.single.label, isNull);
  });

  testWidgets('3D replots preserve constructed objects and relationships', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(_buildTestApp(controller: controller));
    await tester.pump();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    canvas.setObjects([
      Object3D.point(const Point3D(1, 2, 3)).copyWith(documentId: 'p'),
      Object3D.sphere().copyWith(documentId: 's'),
    ]);
    canvas.restoreDocumentRelationships(
      pointAttachments: const [PointAttachment(pointId: 'p', targetId: 's')],
      constructionDependencies: const [],
    );
    await tester.enterText(find.byType(TextField), 'x+y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    expect(canvas.objects.map((o) => o.documentId), containsAll(['p', 's']));
    expect(
      canvas.objects.where((o) => o.type == Object3DType.surface),
      hasLength(1),
    );
    expect(canvas.documentPointAttachments.single.targetId, 's');
    final reopened = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'plot', drawing: controller.snapshot!).encode(),
    );
    expect(
      reopened.drawing.scene3D
          .singleWhere((o) => o.type == Object3DType.surface)
          .formulaRowId,
      controller.formulas.first.id,
    );
    final plotId = canvas.objects
        .singleWhere((o) => o.type == Object3DType.surface)
        .documentId;
    canvas.restoreDocumentRelationships(
      pointAttachments: [PointAttachment(pointId: 'p', targetId: plotId)],
      constructionDependencies: const [],
    );
    final observed = <MathDrawingSnapshot>[];
    controller.onSceneChanged = (_) => observed.add(controller.snapshot!);
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((o) => o.type == Object3DType.surface),
      hasLength(1),
    );
    expect(canvas.documentPointAttachments.single.targetId, plotId);
    final moved = canvas.objects.first.point;
    expect(moved.z, closeTo(moved.x - moved.y, 1e-8));
    expect(observed, hasLength(1));
    expect(observed.single.pointAttachments3D.single.targetId, plotId);
    expect(
      observed.single.scene3D.where((o) => o.type == Object3DType.surface),
      hasLength(1),
    );
    canvas.restoreDocumentRelationships(
      pointAttachments: const [PointAttachment(pointId: 'p', targetId: 's')],
      constructionDependencies: const [],
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    expect(canvas.objects.map((o) => o.documentId), ['p', 's']);
    expect(canvas.documentPointAttachments.single.targetId, 's');
  });

  testWidgets('restoring from 2D refreshes the 3D formula on tab change', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(initialExpression: 'x+y', controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();

    final saved = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'draft',
        drawing: controller.snapshot!,
      ).encode(),
    ).drawing;
    expect(saved.activeView, ViewMode.mode2D);
    controller.restore(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final plot = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    expect(plot.label, 'x-y');
    expect(
      plot.vertices.first.z,
      closeTo(plot.vertices.first.x - plot.vertices.first.y, 1e-8),
    );
  });

  testWidgets('2D restore retains incomplete 3D surface attachments', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(initialExpression: 'x+y', controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final surface = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    canvas.setObjects([
      ...canvas.objects,
      Object3D.point(const Point3D(1, 2, 3))
          .copyWith(documentId: 'attached-point'),
    ]);
    canvas.restoreDocumentRelationships(
      pointAttachments: [
        PointAttachment(
          pointId: 'attached-point',
          targetId: surface.documentId,
        ),
      ],
      constructionDependencies: const [],
    );
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x+');
    await tester.pump();

    final saved = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'incomplete-2d',
        drawing: controller.snapshot!,
      ).encode(),
    ).drawing;
    expect(saved.activeView, ViewMode.mode2D);
    controller.restore(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    expect(
      canvas.objects.any((object) => object.documentId == surface.documentId),
      isTrue,
    );
    expect(canvas.documentPointAttachments, hasLength(1));
    expect(canvas.documentPointAttachments.single.pointId, 'attached-point');
    expect(canvas.documentPointAttachments.single.targetId, surface.documentId);
  });

  testWidgets(
    'restoring an empty 3D draft retains its saved surface attachment',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'x+y', controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();

      final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      final surface = canvas.objects.singleWhere(
        (object) => object.formulaRowId != null,
      );
      canvas.setObjects([
        ...canvas.objects,
        Object3D.point(const Point3D(1, 2, 3))
            .copyWith(documentId: 'attached-point'),
      ]);
      canvas.restoreDocumentRelationships(
        pointAttachments: [
          PointAttachment(
            pointId: 'attached-point',
            targetId: surface.documentId,
          ),
        ],
        constructionDependencies: const [],
      );

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      final saved = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'empty-draft',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      controller.restore(saved);
      await tester.pumpAndSettle();

      expect(
        canvas.objects.any((object) => object.documentId == surface.documentId),
        isTrue,
      );
      expect(canvas.documentPointAttachments, hasLength(1));
      expect(canvas.documentPointAttachments.single.pointId, 'attached-point');
      expect(
        canvas.documentPointAttachments.single.targetId,
        surface.documentId,
      );
    },
  );

  testWidgets('2D restore retains saved 3D mesh for a 2D-only formula', (
    tester,
  ) async {
    final controller = MathDrawingController();
    await tester.pumpWidget(
      _buildTestApp(initialExpression: 'x+y', controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final savedPlot = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'x=1');
    await tester.pump();

    final saved = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: '2d-only',
        drawing: controller.snapshot!,
      ).encode(),
    ).drawing;
    expect(saved.activeView, ViewMode.mode2D);
    controller.restore(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();

    final restoredPlot = canvas.objects.singleWhere(
      (object) => object.formulaRowId != null,
    );
    expect(restoredPlot.documentId, savedPlot.documentId);
  });

  testWidgets(
    'restoring an incomplete 3D formula retains its surface attachment',
    (tester) async {
      final controller = MathDrawingController();
      await tester.pumpWidget(
        _buildTestApp(initialExpression: 'x+y', controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('绘制').first);
      await tester.pumpAndSettle();
      final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      final surface = canvas.objects.singleWhere(
        (object) => object.formulaRowId != null,
      );
      canvas.setObjects([
        ...canvas.objects,
        Object3D.point(const Point3D(1, 2, 3))
            .copyWith(documentId: 'attached-point'),
      ]);
      canvas.restoreDocumentRelationships(
        pointAttachments: [
          PointAttachment(
            pointId: 'attached-point',
            targetId: surface.documentId,
          ),
        ],
        constructionDependencies: const [],
      );
      await tester.enterText(find.byType(TextField), 'x+');
      await tester.pump();

      final saved = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: 'incomplete',
          drawing: controller.snapshot!,
        ).encode(),
      ).drawing;
      controller.restore(saved);
      await tester.pumpAndSettle();

      expect(
        canvas.objects.any((object) => object.documentId == surface.documentId),
        isTrue,
      );
      expect(canvas.documentPointAttachments, hasLength(1));
      expect(canvas.documentPointAttachments.single.pointId, 'attached-point');
      expect(
        canvas.documentPointAttachments.single.targetId,
        surface.documentId,
      );
    },
  );

  testWidgets('legacy unmarked objects and attachments survive plotting', (
    tester,
  ) async {
    final mesh = Expression3D.surface('x+y').sampleSurfaceGrid(
      xMin: -5,
      xMax: 5,
      yMin: -5,
      yMax: 5,
      gridX: 30,
      gridY: 30,
    );
    final controller = MathDrawingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MathDrawingPage(
          controller: controller,
          initialMathematicalMode: false,
          initialShowWebView: false,
        ),
      ),
    );
    await tester.pump();
    final snapshot = controller.snapshot!;
    final color = snapshot.formulas.first.color;
    controller.restore(
      MathDrawingSnapshot(
        formulas: [snapshot.formulas.first.copyWith(rawExpression: 'x+y')],
        parameters: {},
        activeView: ViewMode.mode3D,
        activeTool: ConstructionTool.move,
        viewport2D: snapshot.viewport2D,
        camera3D: snapshot.camera3D,
        projection3D: snapshot.projection3D,
        scene3D: [
          Object3D.point(const Point3D(1, 2, 3)).copyWith(
            documentId: 'formula-plot-3d:${snapshot.formulas.first.id}',
          ),
          Object3D.surface(
            vertices: mesh.vertices,
            indices: mesh.indices,
            normals: mesh.normals,
            color: color.toARGB32(),
            opacity: 0.85,
            label: 'x+y',
          ).copyWith(documentId: 'object-1'),
        ],
        pointAttachments3D: [
          PointAttachment(
            pointId: 'formula-plot-3d:${snapshot.formulas.first.id}',
            targetId: 'object-1',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    final targetId = canvas.documentPointAttachments.single.targetId;
    await tester.enterText(find.byType(TextField), 'x-y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((o) => o.type == Object3DType.surface),
      hasLength(2),
    );
    expect(
      canvas.objects.singleWhere((o) => o.documentId == 'object-1').label,
      'x+y',
    );
    expect(canvas.documentPointAttachments.single.targetId, targetId);
    await tester.enterText(find.byType(TextField), 'x+2*y');
    await tester.pump();
    await tester.tap(find.byTooltip('绘制').first);
    await tester.pumpAndSettle();
    expect(
      canvas.objects.where((o) => o.type == Object3DType.point),
      hasLength(1),
    );
    expect(canvas.documentPointAttachments.single.targetId, targetId);
  });

  group('MathDrawingPage - error handling', () {
    testWidgets('shows error for invalid expression', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'x ^^ 2');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.check_circle_outline));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.textContaining('此公式暂不能绘图'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('MathDrawingPage - UI spacing', () {
    // Helpers to measure the formula row's action buttons (the IconButtons
    // inside the row that contains the formula TextField, excluding the
    // TextField's own undo suffix icon.
    List<Rect> rowButtonRects(WidgetTester tester, {int rowIndex = 0}) {
      final row = find
          .ancestor(
            of: find.byType(TextField).at(rowIndex),
            matching: find.byType(Row),
          )
          .first;
      final buttons = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) =>
              w is IconButton &&
              ![
                Icons.undo,
                Icons.calculate_outlined,
                Icons.keyboard,
              ].contains((w.icon as Icon?)?.icon),
        ),
      );
      return [
        for (var i = 0; i < buttons.evaluate().length; i++)
          tester.getRect(buttons.at(i)),
      ];
    }

    Rect textFieldRect(WidgetTester tester, {int rowIndex = 0}) {
      return tester.getRect(find.byType(TextField).at(rowIndex));
    }

    void expectUniformSpacing(
      WidgetTester tester, {
      required int rowIndex,
      required double gap,
    }) {
      final tfRect = textFieldRect(tester, rowIndex: rowIndex);
      final rects = rowButtonRects(tester, rowIndex: rowIndex);
      expect(rects, isNotEmpty);

      // Input -> first action button
      expect(
        rects.first.left - tfRect.right,
        closeTo(gap, 0.01),
        reason: 'Gap between text field and first action button',
      );

      // Every action button is a compact 24x24 block
      for (final r in rects) {
        expect(
          r.width,
          closeTo(24, 0.01),
          reason: 'Action button should be 24 wide (compact block)',
        );
        expect(
          r.height,
          closeTo(24, 0.01),
          reason: 'Action button should be 24 tall (compact block)',
        );
      }

      // Uniform gaps between consecutive buttons
      for (var i = 0; i < rects.length - 1; i++) {
        expect(
          rects[i + 1].left - rects[i].right,
          closeTo(gap, 0.01),
          reason: 'Gap between consecutive action buttons should be uniform',
        );
      }
    }

    testWidgets(
      'action buttons are compact 24x24 blocks with uniform 12px gaps',
      (tester) async {
        await tester.pumpWidget(_buildTestApp());
        await tester.pump();

        expectUniformSpacing(tester, rowIndex: 0, gap: 12);
      },
    );
  });

  group('MathDrawingPage - initial expression', () {
    testWidgets('pre-populates expression when provided', (tester) async {
      await tester.pumpWidget(_buildTestApp(initialExpression: 'sin(x)'));
      await tester.pump();

      final tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.controller?.text, equals('sin(x)'));
    });
  });

  test('delayed editor cleanup does not replace a null original platform', () {
    final original = InAppWebViewPlatform.instance;
    final platform = _DelayedEditorPlatform();
    InAppWebViewPlatform.instance = platform;
    addTearDown(() => InAppWebViewPlatform.instance = original ?? platform);

    _delayedEditorPlatformRestoration(null)();

    expect(InAppWebViewPlatform.instance, same(platform));
  });
}

// Editing snapshots are asynchronous on native WebViews. Exercise the page
// with the bridge boundary rather than constructing a platform view in tests.
void editorInteractionTests() {
  testWidgets('a clean native-editor workspace allows iOS swipe Back', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(tester);
    expect(route.popGestureEnabled, isTrue);

    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    expect(route.popGestureEnabled, isFalse);
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.pumpAndSettle();
    expect(route.popGestureEnabled, isTrue);

    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到系统键盘 / LaTeX 源码'));
    await tester.pumpAndSettle();
    expect(route.popGestureEnabled, isTrue);

    await tester.dragFrom(const Offset(1, 300), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsOneWidget);
  });

  testWidgets('switching source mode from another row preserves iOS swipe', (
    tester,
  ) async {
    final (route, first) = await _pushNativeWorkspace(
      tester,
      formulas: const [
        FormulaEntry(rawExpression: 'x^2'),
        FormulaEntry(rawExpression: 'x'),
      ],
    );
    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    first.emit({'type': 'blur', 'revision': 0});
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到系统键盘 / LaTeX 源码').last);
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNWidgets(2));
    expect(route.popGestureEnabled, isTrue);
  });

  testWidgets('a native editor without a keypad permits iOS swipe after blur', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(
      tester,
      showKeyboard: false,
    );
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);
    expect(route.popGestureEnabled, isFalse);

    editor.emit({'type': 'blur', 'revision': 0});
    await tester.pumpAndSettle();
    expect(route.popGestureEnabled, isTrue);
  });

  testWidgets('Back reads the final edit when a keypad-free editor blurs', (
    tester,
  ) async {
    final (_, editor) = await _pushNativeWorkspace(tester, showKeyboard: false);
    editor.emit({'type': 'focus', 'revision': 0});
    editor.blurSnapshot = {'revision': 0, 'edited': true, 'latex': 'x+100'};
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(find.byType(MathDrawingPage), findsOneWidget);
  });

  testWidgets('Save keeps its request while another dialog covers the editor', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(tester);
    final snapshotGate = Completer<void>();
    editor.snapshotGate = snapshotGate.future;
    await tester.tap(find.byTooltip('保存绘图'));
    await tester.pumpAndSettle();
    expect(editor.snapshotStarted.isCompleted, isTrue);

    unawaited(
      showDialog<void>(
        context: route.navigator!.context,
        builder: (context) => AlertDialog(
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close covering dialog'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    snapshotGate.complete();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '名称'), findsNothing);
    await tester.tap(find.text('Close covering dialog'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '名称'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('Back pauses when the native editor reopens during a flush', (
    tester,
  ) async {
    final (route, editor) = await _pushNativeWorkspace(tester);
    await tester.tap(find.byTooltip('放大').first);
    await tester.pumpAndSettle();
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    final snapshotGate = Completer<void>();
    editor.snapshotGate = snapshotGate.future;

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(editor.snapshotStarted.isCompleted, isTrue);
    expect(find.byType(MathKeyboard), findsNothing);
    expect(await route.navigator!.maybePop(), isTrue);
    await tester.pump();
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsOneWidget);

    snapshotGate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(MathDrawingPage), findsOneWidget);
    expect(find.byType(MathKeyboard), findsOneWidget);
    expect(find.text('有未保存的更改'), findsNothing);
  });

  testWidgets('Back requires explicit discard when the native snapshot fails', (
    tester,
  ) async {
    final (_, editor) = await _pushNativeWorkspace(tester);
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    editor.snapshotFailure = StateError('MathLive snapshot failed');

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到系统键盘 / LaTeX 源码'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsOneWidget);
  });

  testWidgets('explicit source edits can replace an unread native draft', (
    tester,
  ) async {
    final (_, editor) = await _pushNativeWorkspace(tester);
    editor.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    editor.snapshotFailure = StateError('MathLive snapshot failed');
    await tester.tap(find.byTooltip('切换到系统键盘 / LaTeX 源码'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'x+100');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('deleting the active row keeps another unread editor protected', (
    tester,
  ) async {
    final (_, first) = await _pushNativeWorkspace(tester);
    await tester.tap(find.byTooltip('添加公式'));
    await tester.pump();
    final platform = InAppWebViewPlatform.instance! as _DelayedEditorPlatform;
    final second = platform.editors.last;
    final bridge = second.controllerFromPlatform<InAppWebViewController>(
      second.controller,
    );
    second.params.onWebViewCreated!(bridge);
    second.params.onLoadStop!(bridge, null);
    await tester.pumpAndSettle();

    first.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    second.controller.emit({'type': 'focus', 'revision': 0});
    await tester.pumpAndSettle();
    first.snapshotFailure = StateError('first row snapshot failed');

    await tester.tap(find.byIcon(Icons.remove_circle_outline).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.byType(MathKeyboard), findsNothing);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('有未保存的更改'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '保存'))
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'a tap bridge event reopens the keyboard after dismissal without a new focus event',
    (tester) async {
      final platform = await _delayedEditors(tester, rows: 1);
      final editor = platform.activeEditors.single.controller;
      editor.emit({'type': 'focus', 'revision': 0});
      await tester.pumpAndSettle();
      expect(find.text('下一项'), findsOneWidget);

      await tester.tap(find.byTooltip('收起数学键盘'));
      await tester.pumpAndSettle();
      expect(find.text('下一项'), findsNothing);

      editor.emit({'type': 'tap', 'revision': 0});
      await tester.pumpAndSettle();
      expect(find.text('下一项'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('switching a lower source row to math mode keeps it visible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    for (var i = 1; i < 6; i++) {
      await tester.tap(find.byTooltip('添加公式'));
      await tester.pumpAndSettle();
    }

    final lastField = find.byType(MathFormulaField).last;
    await tester.ensureVisible(lastField);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到数学键盘（内置公式预览）').last);
    await tester.pumpAndSettle();

    final formulaViewport = tester.getRect(find.byType(ListView).first);
    final lastRow = tester.getRect(lastField);
    expect(lastRow.top, greaterThanOrEqualTo(formulaViewport.top));
    expect(lastRow.bottom, lessThanOrEqualTo(formulaViewport.bottom));
    expect(find.text('下一项'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unsupported syntax warning stays visible in the fixed math row',
    (tester) async {
      final platform = await _delayedEditors(tester, rows: 1);
      final editor = platform.activeEditors.single.controller;
      final row = find.byType(MathFormulaField).first;
      final rowHeight = tester.getSize(row).height;

      editor.emit({
        'type': 'selection',
        'revision': 0,
        'sequence': 1,
        'errors': ['unexpected-command'],
      });
      await tester.pumpAndSettle();

      expect(find.text('暂不支持此语法，请切换源码'), findsOneWidget);
      expect(tester.getSize(row).height, closeTo(rowHeight, 0.01));
      expect(rowHeight, closeTo(48, 0.01));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending deletion keeps a later confirmation tied to its formula',
    (tester) async {
      final platform = await _delayedEditors(tester, rows: 3);
      final fields = tester
          .stateList<MathFormulaFieldState>(find.byType(MathFormulaField))
          .toList();
      final gate = Completer<void>();
      platform.activeEditors.first.controller.snapshotGate = gate.future;
      await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.remove_circle_outline).last);
      await tester.pumpAndSettle();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MathFormulaField), findsNWidgets(2));
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.state<MathFormulaFieldState>(find.byType(MathFormulaField)),
        same(fields[1]),
      );
    },
  );

  testWidgets('plot uses the view selected while editor flush is pending', (
    tester,
  ) async {
    final controller = MathDrawingController();
    final plotted = <MathDrawingSnapshot>[];
    controller.onPlotted = plotted.add;
    final platform = await _delayedEditors(
      tester,
      rows: 2,
      controller: controller,
    );
    final field = tester.state<MathFormulaFieldState>(
      find.byType(MathFormulaField).first,
    );
    field.acceptSnapshot({
      'revision': field.revision,
      'latex': 'A*x',
      'edited': true,
    });
    await tester.pump();

    final gate = Completer<void>();
    platform.activeEditors.first.controller.snapshotGate = gate.future;
    tester
        .widget<MathFormulaField>(find.byType(MathFormulaField).first)
        .onSubmitted();
    await tester.pump();
    expect(
      platform.activeEditors.first.controller.snapshotStarted.isCompleted,
      isTrue,
    );

    final snapshot = controller.snapshot!;
    controller.restore(
      MathDrawingSnapshot(
        formulas: snapshot.formulas,
        parameters: snapshot.parameters,
        activeView: ViewMode.mode3D,
        activeTool: snapshot.activeTool,
        viewport2D: snapshot.viewport2D,
        camera3D: snapshot.camera3D,
        projection3D: snapshot.projection3D,
        scene3D: snapshot.scene3D,
      ),
    );
    expect(controller.activeView, ViewMode.mode3D);
    await tester.pump();

    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(plotted, hasLength(1));
    expect(plotted.single.activeView, ViewMode.mode3D);
    expect(controller.activeView, ViewMode.mode3D);
    final canvas = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
    expect(
      canvas.objects.where((object) => object.formulaRowId != null),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('concurrent pending deletions retain the final formula', (
    tester,
  ) async {
    final platform = await _delayedEditors(tester, rows: 2);
    final gate = Completer<void>();
    platform.activeEditors.first.controller.snapshotGate = gate.future;
    await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.remove_circle_outline).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(MathFormulaField), findsOneWidget);
  });

  testWidgets('short narrow screens keep the canvas and keyboard scrollable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          initialMathematicalMode: true,
        ),
      ),
    );
    await tester.tap(find.byType(MathFormulaField));
    await tester.pump();
    await tester.tap(find.byTooltip('全部符号分类'));
    await tester.pumpAndSettle();
    final matrices = find.text('矩阵').last;
    await tester.ensureVisible(matrices);
    await tester.tap(matrices);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('收起数学键盘'));
    await tester.pump();
    expect(find.text('下一项'), findsNothing);
  });
  testWidgets('math keyboard follows row identity across deletion and tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          initialMathematicalMode: true,
        ),
      ),
    );
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pump();
    expect(find.text('下一项'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    final fields = tester
        .stateList<MathFormulaFieldState>(find.byType(MathFormulaField))
        .toList();
    fields[1].acceptSnapshot({
      'revision': fields[1].revision,
      'latex': r'\frac{x}{2}',
      'edited': true,
    });
    await tester.pump();
    await tester.tap(find.byType(MathFormulaField).last);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(
      tester.state<MathFormulaFieldState>(find.byType(MathFormulaField)),
      same(fields[1]),
    );
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(find.text('下一项'), findsNothing);
    await tester.tap(find.text('2D'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到 LaTeX 源码输入'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      r'\frac{x}{2}',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('fallback math keyboard disables structural navigation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MathDrawingPage(
          initialShowWebView: false,
          initialMathematicalMode: true,
        ),
      ),
    );
    await tester.tap(find.byType(MathFormulaField).first);
    await tester.pump();

    final previous = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '上一项'),
    );
    final next = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '下一项'),
    );
    expect(previous.onPressed, isNull);
    expect(next.onPressed, isNull);

    await tester.tap(find.byTooltip('7'));
    await tester.pump();
    expect(
      tester
          .widget<MathFormulaField>(find.byType(MathFormulaField).first)
          .controller
          .text,
      '7',
    );
    expect(tester.takeException(), isNull);
  });
}

Future<(MaterialPageRoute<void>, _DelayedEditorController)>
_pushNativeWorkspace(
  WidgetTester tester, {
  bool showKeyboard = true,
  List<FormulaEntry>? formulas,
}) async {
  final previousPlatform = InAppWebViewPlatform.instance;
  final platform = _DelayedEditorPlatform();
  InAppWebViewPlatform.instance = platform;
  addTearDown(_delayedEditorPlatformRestoration(previousPlatform));

  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      theme: ThemeData(platform: TargetPlatform.iOS),
      home: const Scaffold(body: Text('Files')),
    ),
  );
  final route = MaterialPageRoute<void>(
    builder: (_) => MathDrawingPage(
      initialExpression: 'x^2',
      initialDocument: formulas == null
          ? null
          : MathDrawingDocument(
              name: 'Drawing',
              drawing: MathDrawingSnapshot(
                formulas: formulas,
                parameters: const {},
                activeView: ViewMode.mode2D,
                activeTool: ConstructionTool.move,
                viewport2D: Viewport.defaultViewport(),
                camera3D: const Camera3D(),
                projection3D: ProjectionType.parallel,
                scene3D: const [],
              ),
            ),
      initialMathematicalMode: true,
      options: MathWorkspaceOptions(showKeyboard: showKeyboard),
    ),
  );
  unawaited(navigator.currentState!.push(route));
  await tester.pump();
  for (final editor in platform.editors) {
    final bridge = editor.controllerFromPlatform<InAppWebViewController>(
      editor.controller,
    );
    editor.params.onWebViewCreated!(bridge);
    editor.params.onLoadStop!(bridge, null);
  }
  await tester.pumpAndSettle();
  return (route, platform.editors.first.controller);
}

Future<_DelayedEditorPlatform> _delayedEditors(
  WidgetTester tester, {
  required int rows,
  MathDrawingController? controller,
}) async {
  final original = InAppWebViewPlatform.instance;
  final platform = _DelayedEditorPlatform();
  InAppWebViewPlatform.instance = platform;
  addTearDown(_delayedEditorPlatformRestoration(original));
  await tester.pumpWidget(
    MaterialApp(
      home: MathDrawingPage(
        controller: controller,
        initialMathematicalMode: true,
      ),
    ),
  );
  for (var i = 1; i < rows; i++) {
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
  }
  platform.activeEditors = platform.editors.sublist(
    platform.editors.length - rows,
  );
  for (final native in platform.activeEditors) {
    final controller = native.controllerFromPlatform<InAppWebViewController>(
      native.controller,
    );
    native.params.onWebViewCreated!(controller);
    native.params.onLoadStop!(controller, null);
  }
  await tester.pumpAndSettle();
  return platform;
}

VoidCallback _delayedEditorPlatformRestoration(
  InAppWebViewPlatform? original,
) => () {
  // The platform interface rejects null assignments; don't create a fresh
  // fixture platform when no platform was registered before this test.
  if (original != null) InAppWebViewPlatform.instance = original;
};

class _DelayedEditorPlatform extends InAppWebViewPlatform {
  final editors = <_DelayedEditor>[];
  late final List<_DelayedEditor> activeEditors;
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) {
    final editor = _DelayedEditor(params);
    editors.add(editor);
    return editor;
  }
}

class _DelayedEditor extends PlatformInAppWebViewWidget {
  final controller = _DelayedEditorController();
  _DelayedEditor(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox();
  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;
  @override
  void dispose() {}
}

class _DelayedEditorController extends PlatformInAppWebViewController {
  Future<void>? snapshotGate;
  Object? snapshotFailure;
  Map<String, Object>? blurSnapshot;
  final snapshotStarted = Completer<void>();
  JavaScriptHandlerCallback? _handler;
  _DelayedEditorController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 0),
      );

  void emit(Map<String, dynamic> message) {
    _handler?.call([message]);
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    if (source.contains('stroomMath.blur()')) {
      return blurSnapshot ?? {'revision': 0, 'edited': false};
    }
    if (source.contains('stroomMath.snapshot()')) {
      if (!snapshotStarted.isCompleted) snapshotStarted.complete();
      await snapshotGate;
      if (snapshotFailure case final failure?) throw failure;
      return {'revision': 0, 'edited': false};
    }
    return null;
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {
    _handler = callback;
  }

  @override
  void dispose({bool isKeepAlive = false}) {}
}
