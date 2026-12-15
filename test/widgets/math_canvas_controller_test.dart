import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('parameter edits before and during clear survive reinstatement', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('a*x', parameters: {'a': 2});
    await tester.pumpWidget(
      MaterialApp(home: MathCanvas(controller: controller)),
    );
    await tester.pumpAndSettle();
    await Future.wait([
      controller.setParameter('a', 4),
      controller.setExpression(null),
      controller.setParameter('b', 3),
    ]);
    expect(controller.parameters, {'a': 4, 'b': 3});
    await controller.setExpression('a*x+b');
    expect(controller.formulas.single.parsed!.evaluator(2), 11);
    controller.dispose();
  });

  testWidgets(
    'pending parameters survive an expression replacement and invalid domain',
    (tester) async {
      final controller = MathCanvasController();
      await controller.setExpression('a*x', parameters: {'a': 2});
      await tester.pumpWidget(
        MaterialApp(home: MathCanvas(controller: controller)),
      );
      await tester.pumpAndSettle();
      await Future.wait([
        controller.setParameter('a', 4),
        controller.setExpression('a*x+1'),
      ]);
      expect(controller.parameters['a'], 4);
      final failed = await controller.setFormulas([
        FormulaEntry(
          rawExpression: 'x',
          parsed: MathExpression.fromInput('x'),
          domainStartExpression: '1+',
        ),
      ]);
      expect(failed.isSuccess, isFalse);
      expect(controller.expression, 'a*x+1');
      controller.dispose();
    },
  );

  for (final op in ['formula', 'viewport', 'reset']) {
    test('dispose releases pending duplicate $op', () async {
      final controller = MathCanvasController();
      final gate = Completer<MathCanvasResult<void>>();
      controller.attach(
        Object(),
        (_, _) => gate.future,
        setFormulas: (_, _) => gate.future,
        setViewport: (_, _, _, _, _) => gate.future,
        resetView: (_) => gate.future,
      );
      Future<MathCanvasResult<void>> write() => switch (op) {
        'formula' => controller.setExpression('x'),
        'viewport' => controller.setViewport(-3, -2, 3, 2),
        _ => controller.resetView(),
      };
      final first = write();
      final second = write();
      controller.dispose();
      expect((await second).error?.category, MathCanvasErrorCategory.disposed);
      gate.complete(const MathCanvasResult.success(null));
      await first;
    });
  }

  test(
    'unrelated rows do not reset explicit parameters after clearing',
    () async {
      final controller = MathCanvasController();
      await controller.setParameter('a', 2);
      await controller.setFormulas([
        FormulaEntry(
          rawExpression: 'a*x',
          parsed: MathExpression.fromInput('a*x'),
          parameterValues: const {'a': 4},
        ),
        FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
      ]);
      await controller.setFormulas([]);
      await controller.setExpression('a*x');
      expect(controller.parameters['a'], 4);
      controller.dispose();
    },
  );

  testWidgets('controller swap publishes resampled retained viewport', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    await controller.setViewport(40, 40, 50, 50);
    final key = GlobalKey<MathCanvasState>();
    List<Map<String, double>>? latest;
    await tester.pumpWidget(
      MaterialApp(
        home: MathCanvas(key: key, initialExpression: "x"),
      ),
    );
    await tester.pumpAndSettle();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(controller.setExpression('2*x'));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MathCanvas(
          key: key,
          controller: controller,
          onCoordinateUpdate: (points) => latest = points,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(latest, isNotEmpty);
    expect(latest, key.currentState!.curvePoints);
    controller.dispose();
  });

  testWidgets('pre-ready plot publishes resampled retained viewport', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    await controller.setViewport(40, 40, 50, 50);
    final key = GlobalKey<MathCanvasState>();
    List<Map<String, double>>? latest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(controller.setExpression('2*x'));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MathCanvas(
          key: key,
          controller: controller,
          onCoordinateUpdate: (points) => latest = points,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(latest, isNotEmpty);
    expect(latest, key.currentState!.curvePoints);
    controller.dispose();
  });

  testWidgets('first frame sibling write publishes coordinates once', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            MathCanvas(
              controller: controller,
              onCoordinateUpdate: (_) => calls++,
            ),
            Builder(
              builder: (_) {
                unawaited(controller.setExpression('2*x'));
                return const SizedBox();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.expression, '2*x');
    expect(calls, 1);
    controller.dispose();
  });
  testWidgets('controller includes inferred domain parameters in readback', (
    tester,
  ) async {
    final controller = MathCanvasController();
    for (final attached in [false, true]) {
      if (attached)
        await tester.pumpWidget(
          MaterialApp(home: MathCanvas(controller: controller)),
        );
      final name = attached ? 'c' : 'b';
      await controller.setFormulas([
        FormulaEntry(
          rawExpression: 'x',
          parsed: MathExpression.fromInput('x'),
          domainStartExpression: name,
          domainEndExpression: '$name+1',
        ),
      ]);
      expect(controller.parameters[name], 1);
      expect(
        controller.formulas.single.parameterValues.containsKey(name),
        isFalse,
      );
    }
    controller.dispose();
  });

  testWidgets('legacy domain defaults supersede retained controller values', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    final controller = MathCanvasController();
    await controller.setParameter('b', 4);
    await tester.pumpWidget(
      MaterialApp(
        home: MathCanvas(key: key, controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        domainStartExpression: 'b',
        domainEndExpression: 'b+1',
      ),
    ]);
    for (final edit in [false, true]) {
      if (edit) await controller.setParameter('a', 2);
      expect(controller.parameters['b'], 1);
      expect(key.currentState!.curvePoints, isNotEmpty);
      expect(
        key.currentState!.curvePoints.every(
          (p) => p['x']! >= 1 && p['x']! <= 2,
        ),
        isTrue,
      );
    }
    controller.dispose();
  });

  testWidgets(
    'controller adopts the first parameter edit after swap and applies style-only updates',
    (tester) async {
      final key = GlobalKey<MathCanvasState>();
      final first = MathCanvasController();
      final next = MathCanvasController();
      await first.setExpression('a*x', parameters: {'a': 2});
      for (final controller in [first, next]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MathCanvas(key: key, controller: controller),
          ),
        );
        await tester.pumpAndSettle();
      }
      await key.currentState!.setParameter('a', 4);
      expect(next.parameters['a'], 4);
      final row = next.formulas.single;
      await next.setFormulas([row.copyWith(visible: false)]);
      expect(next.formulas.single.visible, isFalse);
      expect(key.currentState!.curvePoints, isEmpty);
      await next.setFormulas([
        row.copyWith(color: Colors.pink, autoColor: false),
      ]);
      expect(next.formulas.single.color, Colors.pink);
      expect(key.currentState!.curvePoints, isNotEmpty);
      first.dispose();
      next.dispose();
    },
  );

  test(
    '2D controller retains typed formula, parameter and viewport state',
    () async {
      final controller = MathCanvasController();
      final initial = await controller.setExpression(
        'a*x+b',
        parameters: const {'a': 2, 'b': 1},
      );
      expect(initial.isSuccess, isTrue);
      expect(controller.formulas.single.rawExpression, 'a*x+b');
      expect(controller.parameters, {'a': 2, 'b': 1});

      expect(
        (await controller.setParameters({'a': -1, 'b': 3})).isSuccess,
        isTrue,
      );
      expect(controller.parameters, {'a': -1, 'b': 3});
      expect(
        (await controller.setExpression('x +')).error?.field,
        'expression',
      );
      expect(controller.formulas.single.rawExpression, 'a*x+b');
      expect((await controller.setViewport(-8, -4, 8, 4)).isSuccess, isTrue);
      expect(controller.viewport?.requestedYMin, -4);
      expect(
        (await controller.setViewport(2, 1, 2, 3)).error?.field,
        'viewport',
      );
      expect(controller.viewport?.requestedXMin, -8);
      expect(controller.lastChange?.source, MathCanvasChangeSource.host);

      final multiple = await controller.setFormulas([
        FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
        FormulaEntry(rawExpression: 'y', parsed: MathExpression.fromInput('y')),
      ]);
      expect(multiple.isSuccess, isTrue);
      expect(controller.formulas, hasLength(2));
      expect(controller.expression, isNull);

      expect((await controller.setFormulas(const [])).isSuccess, isTrue);
      expect(controller.formulas, isEmpty);
      controller.dispose();
    },
  );

  test(
    'formula writes reject non-finite supplied parameter snapshots',
    () async {
      final controller = MathCanvasController();
      expect((await controller.setParameter('a', 3)).isSuccess, isTrue);
      final invalid = FormulaEntry(
        rawExpression: 'a*x',
        parsed: MathExpression.fromInput(
          'a*x',
          parameterValues: const {'a': double.nan},
        ),
      );
      final setResult = await controller.setFormulas([invalid]);
      expect(setResult.error?.field, 'formulas[0].parameters');
      expect(controller.formulas, isEmpty);
      expect(controller.seedFormulas([invalid])?.field, 'parameters');
      expect(controller.formulas, isEmpty);
      expect(
        controller.seedFormulas(const [FormulaEntry(rawExpression: '')])?.field,
        'formulas[0].expression',
      );
      expect(controller.formulas, isEmpty);
      controller.dispose();
    },
  );

  testWidgets('new parsed formula parameters replace retained prior values', (
    tester,
  ) async {
    final controller = MathCanvasController();
    FormulaEntry formula(double value) => FormulaEntry(
      rawExpression: 'a*x',
      parsed: MathExpression.fromInput('a*x', parameterValues: {'a': value}),
    );
    expect((await controller.setFormulas([formula(2)])).isSuccess, isTrue);
    expect((await controller.setFormulas([formula(3)])).isSuccess, isTrue);
    expect(controller.formulas.single.parsed!.parameterValues['a'], 3);
    expect(controller.formulas.single.parameterValues['a'], 3);
    expect((await controller.setFormulas([formula(1)])).isSuccess, isTrue);
    expect(controller.formulas.single.parsed!.parameterValues['a'], 1);
    expect(controller.formulas.single.parameterValues['a'], 1);
    expect(controller.formulas.single.parsed!.explicitParameterValues, {
      'a': 1,
    });
    expect(MathExpression.fromInput('a*x').explicitParameterValues, isEmpty);

    List<Map<String, double>> samples = const [];
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            controller: controller,
            onCoordinateUpdate: (points) => samples = points,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      samples.every((point) => (point['y']! - point['x']!).abs() < 1e-6),
      isTrue,
    );
    expect(controller.parameters['a'], 1);
    controller.dispose();
  });

  test(
    'withParameters provenance follows the compiled parameter map',
    () async {
      final parsed = MathExpression.fromInput(
        'a*x+b',
        parameterValues: const {'a': 2},
      ).withParameters(const {'b': 3});
      expect(parsed.parameterValues, {'a': 1, 'b': 3});
      expect(parsed.explicitParameterValues, {'b': 3});

      final controller = MathCanvasController();
      final result = await controller.setFormulas([
        FormulaEntry(rawExpression: 'a*x+b', parsed: parsed),
      ]);
      expect(result.isSuccess, isTrue);
      expect(controller.parameters, {'a': 1, 'b': 3});
      controller.dispose();
    },
  );

  testWidgets(
    'legacy expression defaults do not override controller parameters',
    (tester) async {
      final controller = MathCanvasController();
      final key = GlobalKey<MathCanvasState>();
      List<Map<String, double>> samples = const [];
      Widget canvas({MathCanvasController? attached}) => SizedBox(
        width: 400,
        height: 300,
        child: MathCanvas(
          key: key,
          controller: attached,
          onCoordinateUpdate: (points) => samples = points,
        ),
      );
      await tester.pumpWidget(MaterialApp(home: canvas()));
      await tester.pump();
      await key.currentState!.setExpression('a*x', null);
      await controller.setParameter('a', 2);
      await tester.pumpWidget(MaterialApp(home: canvas(attached: controller)));
      await tester.pump();
      await tester.pump();
      expect(controller.parameters['a'], 2);
      expect(controller.formulas.single.parameterValues['a'], 2);
      expect(
        key.currentState!.curvePoints.every(
          (point) => (point['y']! - 2 * point['x']!).abs() < 1e-6,
        ),
        isTrue,
      );
      expect(
        samples.every((point) => (point['y']! - 2 * point['x']!).abs() < 1e-6),
        isTrue,
      );
      controller.dispose();
    },
  );

  testWidgets('legacy parameter edits preserve other controller defaults', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    List<Map<String, double>> samples = const [];
    Widget canvas({MathCanvasController? attached}) => SizedBox(
      width: 400,
      height: 300,
      child: MathCanvas(
        key: key,
        controller: attached,
        onCoordinateUpdate: (points) => samples = points,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas()));
    await tester.pump();
    await key.currentState!.setExpression('a*x+b', null);
    await key.currentState!.setParameter('b', 3);
    await controller.setParameter('a', 2);
    await tester.pumpWidget(MaterialApp(home: canvas(attached: controller)));
    await tester.pump();
    await tester.pump();
    expect(controller.parameters, {'a': 2, 'b': 3});
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - (2 * point['x']! + 3)).abs() < 1e-6,
      ),
      isTrue,
    );
    expect(
      samples.every(
        (point) => (point['y']! - (2 * point['x']! + 3)).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.dispose();
  });

  testWidgets('controller replacement preserves omitted formula parameters', (
    tester,
  ) async {
    final original = MathCanvasController();
    final replacement = MathCanvasController();
    expect(
      (await original.setExpression(
        'a*x+b',
        parameters: const {'a': 2},
      )).isSuccess,
      isTrue,
    );
    expect((await replacement.setParameter('a', 2)).isSuccess, isTrue);
    final key = GlobalKey<MathCanvasState>();
    List<Map<String, double>> samples = const [];
    Widget canvas(MathCanvasController controller) => SizedBox(
      width: 400,
      height: 300,
      child: MathCanvas(
        key: key,
        controller: controller,
        initialExpression: 'a*x+b',
        onCoordinateUpdate: (points) => samples = points,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas(original)));
    await tester.pump();
    await key.currentState!.setExpression('a*x+b', null);
    expect(original.parameters, {'a': 1, 'b': 1});
    expect((await original.setFormulas(original.formulas)).isSuccess, isTrue);
    await tester.pump();
    expect(original.parameters, {'a': 1, 'b': 1});
    expect((await original.setParameter('b', 3)).isSuccess, isTrue);
    await tester.pump();
    expect(original.parameters, {'a': 1, 'b': 3});
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - (point['x']! + 3)).abs() < 1e-6,
      ),
      isTrue,
    );
    await tester.pumpWidget(MaterialApp(home: canvas(replacement)));
    await tester.pump();
    await tester.pump();
    expect(replacement.parameters, {'a': 1, 'b': 3});
    expect(replacement.formulas.single.parameterValues, {'a': 1, 'b': 3});
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - (point['x']! + 3)).abs() < 1e-6,
      ),
      isTrue,
    );
    expect(
      samples.every((point) => (point['y']! - (point['x']! + 3)).abs() < 1e-6),
      isTrue,
    );
    original.dispose();
    replacement.dispose();
  });

  testWidgets('controller replacement preserves effective parsed parameters', (
    tester,
  ) async {
    final original = MathCanvasController();
    expect(
      (await original.setFormulas([
        FormulaEntry(
          rawExpression: 'a*x',
          parsed: MathExpression.fromInput(
            'a*x',
            parameterValues: const {'a': 2},
          ).withParameters(const {'a': 2}, explicitParameterValues: const {}),
        ),
      ])).isSuccess,
      isTrue,
    );
    expect(original.formulas.single.parameterValues, isEmpty);
    expect(original.formulas.single.parsed!.parameterValues, {'a': 2});

    final key = GlobalKey<MathCanvasState>();
    Widget canvas(MathCanvasController controller) => SizedBox(
      width: 400,
      height: 300,
      child: MathCanvas(key: key, controller: controller),
    );
    await tester.pumpWidget(MaterialApp(home: canvas(original)));
    await tester.pump();
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - 2 * point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );

    final replacement = MathCanvasController();
    await tester.pumpWidget(MaterialApp(home: canvas(replacement)));
    await tester.pump();
    await tester.pump();
    expect(replacement.parameters, {'a': 2});
    expect(replacement.formulas.single.parsed!.parameterValues, {'a': 2});
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - 2 * point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );

    final replacementWithDefault = MathCanvasController();
    await replacementWithDefault.setParameter('a', 3);
    await tester.pumpWidget(MaterialApp(home: canvas(replacementWithDefault)));
    await tester.pump();
    await tester.pump();
    expect(replacementWithDefault.parameters, {'a': 3});
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - 3 * point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );

    original.dispose();
    replacement.dispose();
    replacementWithDefault.dispose();
  });

  testWidgets('legacy adoption reconciles a parameter used by one row', (
    tester,
  ) async {
    final controller = MathCanvasController();
    expect((await controller.setParameter('a', 2)).isSuccess, isTrue);
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'a*x',
        parsed: MathExpression.fromInput('a*x'),
      ),
      FormulaEntry(
        rawExpression: 'b*x',
        parsed: MathExpression.fromInput('b*x'),
      ),
    ]);
    expect(controller.parameters['a'], 1);
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    expect((await controller.setParameter('b', 3)).isSuccess, isTrue);
    await tester.pump();
    expect(controller.parameters['a'], 1);
    expect(controller.formulas.first.parsed!.parameterValues['a'], 1);
    controller.dispose();
  });

  testWidgets('attached echo preserves styles with unrelated retained values', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setParameter('b', 4);
    var callbackCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            controller: controller,
            onCoordinateUpdate: (_) {
              callbackCount++;
              unawaited(controller.setExpression('a*x'));
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      (await controller.setFormulas([
        FormulaEntry(
          rawExpression: 'a*x',
          parsed: MathExpression.fromInput('a*x'),
          color: Colors.red,
          autoColor: false,
          domainStartExpression: '1',
          domainEndExpression: '2',
        ),
      ])).isSuccess,
      isTrue,
    );
    await tester.pump();
    expect(controller.formulas.single.color, Colors.red);
    expect(controller.formulas.single.autoColor, isFalse);
    expect(controller.formulas.single.domainStartExpression, '1');
    expect(controller.formulas.single.domainEndExpression, '2');
    expect(callbackCount, 1);
    controller.dispose();
  });

  testWidgets('legacy same identity replacement updates effective readback', (
    tester,
  ) async {
    final controller = MathCanvasController();
    expect((await controller.setParameter('a', 2)).isSuccess, isTrue);
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await controller.setFormulas([
      FormulaEntry(
        rawExpression: 'a*x',
        parsed: MathExpression.fromInput('a*x'),
        identity: 'stable-row',
      ),
    ]);
    await tester.pump();
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - 2 * point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'a*x',
        parsed: MathExpression.fromInput('a*x'),
        identity: 'stable-row',
      ),
    ]);
    expect(controller.parameters['a'], 1);
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.dispose();
  });

  testWidgets('2D controller updates and retains formulas across detach', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final samples = <List<Map<String, double>>>[];
    await controller.setExpression('a*x+b', parameters: const {'a': 2, 'b': 1});
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            controller: controller,
            onCoordinateUpdate: (points) {
              samples.add([
                for (final point in points) Map<String, double>.of(point),
              ]);
              if (points.isNotEmpty) points.first['y'] = 999;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(samples, isNotEmpty);
    final updated = await controller.setParameters({'a': -1, 'b': 3});
    expect(updated.isSuccess, isTrue);
    expect(controller.formulas.single.parsed!.parameterValues, {
      'a': -1,
      'b': 3,
    });
    expect(
      samples.last.every(
        (point) => (point['y']! - (-point['x']! + 3)).abs() < 1e-6,
      ),
      isTrue,
    );
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    expect((await controller.setParameter('a', 4)).isSuccess, isTrue);
    expect(controller.parameters['a'], 4);
    controller.dispose();
  });

  testWidgets('parameter-only writes are retained for an initial formula', (
    tester,
  ) async {
    final controller = MathCanvasController();
    expect((await controller.setParameter('a', 2)).isSuccess, isTrue);
    expect(controller.formulas, isEmpty);
    expect(controller.expression, isNull);
    expect(controller.parameters['a'], 2);
    List<Map<String, double>> samples = const [];
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            controller: controller,
            initialExpression: 'a*x',
            onCoordinateUpdate: (points) => samples = points,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.formulas.single.parameterValues['a'], 2);
    expect(
      samples.every((point) => (point['y']! - 2 * point['x']!).abs() < 1e-6),
      isTrue,
    );
    controller.dispose();
  });

  test(
    'parameter-only writes override parser defaults in setFormulas',
    () async {
      final controller = MathCanvasController();
      expect((await controller.setParameter('a', 2)).isSuccess, isTrue);
      final result = await controller.setFormulas([
        FormulaEntry(
          rawExpression: 'a*x',
          parsed: MathExpression.fromInput('a*x'),
        ),
      ]);
      expect(result.isSuccess, isTrue);
      expect(controller.parameters['a'], 2);
      expect(controller.formulas.single.parsed!.parameterValues['a'], 2);
      controller.dispose();
    },
  );

  test('equal parameter-only writes do not notify echoing listeners', () async {
    final controller = MathCanvasController();
    var notifications = 0;
    var echoing = false;
    controller.addListener(() {
      notifications++;
      if (!echoing) {
        echoing = true;
        controller.setParameters(controller.parameters);
        echoing = false;
      }
    });
    expect((await controller.setParameter('a', 2)).isSuccess, isTrue);
    expect(notifications, 1);
    expect((await controller.setParameter('a', 2)).isSuccess, isTrue);
    expect(notifications, 1);
    controller.dispose();
  });

  testWidgets(
    'parameter-only controller updates an existing canvas on attach',
    (tester) async {
      final controller = MathCanvasController();
      expect((await controller.setParameter('a', 2)).isSuccess, isTrue);
      final key = GlobalKey<MathCanvasState>();
      List<Map<String, double>> samples = const [];
      Widget canvas({MathCanvasController? attached}) => SizedBox(
        width: 400,
        height: 300,
        child: MathCanvas(
          key: key,
          controller: attached,
          initialExpression: 'a*x',
          onCoordinateUpdate: (points) => samples = points,
        ),
      );
      await tester.pumpWidget(MaterialApp(home: canvas()));
      await tester.pump();
      await tester.pumpWidget(MaterialApp(home: canvas(attached: controller)));
      await tester.pump();
      await tester.pump();
      expect(controller.parameters['a'], 2);
      expect(controller.formulas.single.parameterValues['a'], 2);
      expect(
        key.currentState!.curvePoints.every(
          (point) => (point['y']! - 2 * point['x']!).abs() < 1e-6,
        ),
        isTrue,
      );
      expect(
        samples.every((point) => (point['y']! - 2 * point['x']!).abs() < 1e-6),
        isTrue,
      );
      controller.dispose();
    },
  );

  testWidgets('seeded legacy parameters survive controller formula clears', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    Widget canvas({MathCanvasController? attached}) => SizedBox(
      width: 400,
      height: 300,
      child: MathCanvas(key: key, controller: attached),
    );
    await tester.pumpWidget(MaterialApp(home: canvas()));
    await tester.pump();
    await key.currentState!.setExpression('a*x', {'a': 4});
    await tester.pumpWidget(MaterialApp(home: canvas(attached: controller)));
    await tester.pump();
    await tester.pump();
    expect(controller.parameters['a'], 4);
    expect((await controller.setExpression(null)).isSuccess, isTrue);
    expect((await controller.setExpression('a*x')).isSuccess, isTrue);
    expect(controller.parameters['a'], 4);
    controller.dispose();
  });

  testWidgets('detached formula echo keeps retained style on first replay', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setParameter('b', 4);
    expect(
      (await controller.setFormulas([
        FormulaEntry(
          rawExpression: 'a*x',
          parsed: MathExpression.fromInput('a*x'),
          color: Colors.red,
          autoColor: false,
          domainStartExpression: 'b',
          domainEndExpression: 'b+1',
        ),
      ])).isSuccess,
      isTrue,
    );
    var callbackCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            controller: controller,
            onCoordinateUpdate: (_) {
              callbackCount++;
              controller.setExpression('a*x');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.formulas.single.color, Colors.red);
    expect(controller.formulas.single.autoColor, isFalse);
    expect(controller.formulas.single.parameterValues['b'], 4);
    expect(controller.formulas.single.domainStartExpression, 'b');
    expect(controller.formulas.single.domainEndExpression, 'b+1');
    expect(callbackCount, 1);
    controller.dispose();
  });

  test('equal formula snapshots keep disjoint row parameter maps', () async {
    final controller = MathCanvasController();
    final formulas = [
      FormulaEntry(
        rawExpression: 'a*x',
        parsed: MathExpression.fromInput(
          'a*x',
          parameterValues: const {'a': 2},
        ),
        parameterValues: const {'a': 2},
      ),
      FormulaEntry(
        rawExpression: 'b*x',
        parsed: MathExpression.fromInput(
          'b*x',
          parameterValues: const {'b': 3},
        ),
        parameterValues: const {'b': 3},
      ),
    ];
    var notifications = 0;
    controller.addListener(() => notifications++);
    expect((await controller.setFormulas(formulas)).isSuccess, isTrue);
    final firstNotificationCount = notifications;
    expect(
      (await controller.setFormulas(controller.formulas)).isSuccess,
      isTrue,
    );
    expect(notifications, firstNotificationCount);
    expect(controller.formulas[0].parameterValues, {'a': 2});
    expect(controller.formulas[1].parameterValues, {'b': 3});
    controller.dispose();
  });

  test(
    'parameter validation after dispose returns disposed category',
    () async {
      final controller = MathCanvasController();
      controller.dispose();
      expect(
        (await controller.setParameters({'a': double.nan})).error?.category,
        MathCanvasErrorCategory.disposed,
      );
      expect(
        (await controller.setParameter('a', double.infinity)).error?.category,
        MathCanvasErrorCategory.disposed,
      );
    },
  );

  test('3D initialization remains suppressed after an empty adoption', () {
    final controller = MathCanvas3DController();
    controller.adoptObjects(const []);
    controller.publishInitialization(const []);
    expect(controller.lastChange, isNull);
    controller.dispose();
  });

  testWidgets(
    'detached writes made during build are rendered on first attach',
    (tester) async {
      final controller = MathCanvasController();
      var issued = false;
      final samples = <List<Map<String, double>>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              if (!issued) {
                issued = true;
                controller.setExpression('x');
                controller.setViewport(-4, -2, 4, 2);
              }
              return SizedBox(
                width: 400,
                height: 200,
                child: MathCanvas(
                  controller: controller,
                  onCoordinateUpdate: (points) {
                    samples.add([
                      for (final point in points) Map<String, double>.of(point),
                    ]);
                  },
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();
      expect(controller.formulas.single.rawExpression, 'x');
      expect(controller.viewport?.requestedXMin, -4);
      expect(controller.viewport?.requestedYMin, -2);
      expect(samples, isNotEmpty);
      expect(samples.last, isNotEmpty);
      expect(
        samples.last.every((point) => (point['y']! - point['x']!).abs() < 1e-6),
        isTrue,
      );
      controller.dispose();
    },
  );

  testWidgets('detached reset during first attach supersedes retained bounds', (
    tester,
  ) async {
    final controller = MathCanvasController();
    var issued = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            if (!issued) {
              issued = true;
              controller.setViewport(-4, -2, 4, 2);
              controller.resetView();
            }
            return SizedBox(
              width: 400,
              height: 200,
              child: MathCanvas(controller: controller),
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(controller.viewport?.requestedXMin, -10);
    expect(controller.viewport?.requestedYMin, -10);
    controller.dispose();
  });

  test(
    'throwing error callback does not replace typed input failure',
    () async {
      final controller = MathCanvasController();
      final error = controller.attach(
        Object(),
        (expression, requestId) async => const MathCanvasResult.success(null),
        onError: (_) => throw StateError('error callback failed'),
      );
      expect(error, isNull);
      final result = await controller.setExpression('x +');
      expect(result.error?.category, MathCanvasErrorCategory.invalidInput);
      expect(result.error?.field, 'expression');
      controller.dispose();
    },
  );

  test(
    'throwing formula delegate settles typed result and duplicate',
    () async {
      final controller = MathCanvasController();
      final error = controller.attach(
        Object(),
        (expression, requestId) async => const MathCanvasResult.success(null),
        setFormulas: (_, _) => throw StateError('delegate failed'),
      );
      expect(error, isNull);
      final first = controller.setExpression('x');
      final duplicate = controller.setExpression('x');
      final results = await Future.wait([first, duplicate]);
      expect(results.every((result) => !result.isSuccess), isTrue);
      expect(results.map((result) => result.error?.category).toSet(), {
        MathCanvasErrorCategory.invalidInput,
      });
      controller.dispose();
    },
  );

  testWidgets('throwing viewport callbacks keep reset and write readback', (
    tester,
  ) async {
    final controller = MathCanvasController();
    var shouldThrow = false;
    final previousErrorHandler = FlutterError.onError;
    FlutterError.onError = (_) {};
    addTearDown(() => FlutterError.onError = previousErrorHandler);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            controller: controller,
            onViewportChange: (_, _, _, _) {
              if (shouldThrow) throw StateError('viewport');
            },
            onError: (_) {
              if (shouldThrow) throw StateError('error callback');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    shouldThrow = true;
    final write = await controller.setViewport(-8, -4, 8, 4);
    expect(write.isSuccess, isTrue);
    expect(controller.viewport?.requestedXMin, -8);
    expect(
      controller.lastError?.category,
      MathCanvasErrorCategory.callbackFailure,
    );
    final reset = await controller.resetView();
    expect(reset.isSuccess, isTrue);
    expect(controller.viewport?.requestedXMin, -10);
    expect(
      controller.lastError?.category,
      MathCanvasErrorCategory.callbackFailure,
    );
    controller.dispose();
  });

  testWidgets('coordinate callback failure preserves user viewport readback', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    var shouldThrow = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            key: key,
            controller: controller,
            initialExpression: 'x',
            onCoordinateUpdate: (_) {
              if (shouldThrow) throw StateError('coordinates');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    shouldThrow = true;
    await expectLater(key.currentState!.fitToView(), throwsStateError);
    expect(controller.viewport?.requestedXMin, key.currentState!.viewport.$1);
    expect(
      controller.viewport?.visibleYMin,
      key.currentState!.visibleBounds.$2,
    );
    expect(controller.lastChange?.source, MathCanvasChangeSource.user);
    controller.dispose();
  });

  test('detach releases a pending formula write for detached replay', () async {
    final controller = MathCanvasController();
    final canvas = Object();
    final operation = Completer<MathCanvasResult<void>>();
    expect(
      controller.attach(
        canvas,
        (expression, requestId) async => operation.future,
        setFormulas: (_, _) => operation.future,
      ),
      isNull,
    );
    final attachedWrite = controller.setExpression('x');
    final duplicate = controller.setExpression('x');
    controller.detach(canvas);
    final detachedWrite = await controller.setExpression('x');
    expect(detachedWrite.isSuccess, isTrue);
    expect((await duplicate).error?.category, MathCanvasErrorCategory.notReady);
    operation.complete(const MathCanvasResult.success(null));
    expect((await attachedWrite).isSuccess, isTrue);
    expect(controller.expression, 'x');
    expect(controller.formulas.single.rawExpression, 'x');
    controller.dispose();
  });

  test('detach releases pending viewport and reset requests', () async {
    final controller = MathCanvasController();
    final firstCanvas = Object();
    final viewportGate = Completer<MathCanvasResult<void>>();
    expect(
      controller.attach(
        firstCanvas,
        (_, _) async => const MathCanvasResult.success(null),
        setViewport: (_, _, _, _, _) => viewportGate.future,
      ),
      isNull,
    );
    final oldViewport = controller.setViewport(-8, -4, 8, 4);
    final duplicateViewport = controller.setViewport(-8, -4, 8, 4);
    controller.detach(firstCanvas);
    expect(
      (await duplicateViewport).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect((await controller.setViewport(-8, -4, 8, 4)).isSuccess, isTrue);
    viewportGate.complete(const MathCanvasResult.success(null));
    expect((await oldViewport).isSuccess, isTrue);
    expect(controller.viewport?.requestedXMin, -8);

    final secondCanvas = Object();
    final resetGate = Completer<MathCanvasResult<void>>();
    expect(
      controller.attach(
        secondCanvas,
        (_, _) async => const MathCanvasResult.success(null),
        resetView: (_) => resetGate.future,
      ),
      isNull,
    );
    final oldReset = controller.resetView();
    final duplicateReset = controller.resetView();
    controller.detach(secondCanvas);
    expect(
      (await duplicateReset).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect((await controller.resetView()).isSuccess, isTrue);
    resetGate.complete(const MathCanvasResult.success(null));
    expect((await oldReset).isSuccess, isTrue);
    expect(controller.viewport?.requestedXMin, -10);
    controller.dispose();
  });

  test('formula snapshots protect retained hidden 3D plot geometry', () async {
    final controller = MathCanvasController();
    final points = [Point3D(1, 2, 3)];
    final hiddenPlot = Object3D.curve(points: points);
    FormulaEntry entry() => FormulaEntry(
      rawExpression: 'x',
      parsed: MathExpression.fromInput('x'),
      hiddenPlot3D: hiddenPlot,
    );
    expect((await controller.setFormulas([entry()])).isSuccess, isTrue);
    points.add(Point3D(4, 5, 6));
    expect(controller.formulas.single.hiddenPlot3D!.vertices, [
      Point3D(1, 2, 3),
    ]);
    expect(
      () => controller.formulas.single.hiddenPlot3D!.vertices.clear(),
      throwsUnsupportedError,
    );
    final replacement = Object3D.curve(points: [Point3D(7, 8, 9)]);
    expect(
      (await controller.setFormulas([
        entry().copyWith(hiddenPlot3D: replacement),
      ])).isSuccess,
      isTrue,
    );
    expect(controller.formulas.single.hiddenPlot3D!.vertices, [
      Point3D(7, 8, 9),
    ]);
    controller.dispose();
  });

  testWidgets(
    'formula snapshots retain parameters used only by domain bounds',
    (tester) async {
      final controller = MathCanvasController();
      expect((await controller.setParameter('b', 4)).isSuccess, isTrue);
      expect(
        (await controller.setFormulas([
          FormulaEntry(
            rawExpression: 'x',
            parsed: MathExpression.fromInput('x'),
            domainStartExpression: 'b',
            domainEndExpression: 'b+1',
          ),
        ])).isSuccess,
        isTrue,
      );
      expect(controller.formulas.single.parameterValues['b'], 4);
      List<Map<String, double>> samples = const [];
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 400,
            height: 300,
            child: MathCanvas(
              controller: controller,
              onCoordinateUpdate: (points) => samples = points,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(samples, isNotEmpty);
      expect(
        samples.map((point) => point['x']!).reduce((a, b) => a < b ? a : b),
        greaterThanOrEqualTo(4),
      );
      expect(
        samples.map((point) => point['x']!).reduce((a, b) => a > b ? a : b),
        lessThanOrEqualTo(5),
      );
      controller.dispose();
    },
  );

  test('legacy formula adoption freezes parsed parameter maps', () {
    final controller = MathCanvasController();
    controller.adoptExpression('a*x');
    expect(
      () => controller.formulas.single.parsed!.parameterValues.clear(),
      throwsUnsupportedError,
    );
    controller.dispose();
  });

  test(
    'latest active parameters survive clear and a later expression',
    () async {
      final controller = MathCanvasController();
      await controller.setParameter('a', 2);
      await controller.setExpression('a*x');
      expect((await controller.setParameter('a', 4)).isSuccess, isTrue);
      expect((await controller.setExpression(null)).isSuccess, isTrue);
      expect(controller.formulas, isEmpty);
      expect((await controller.setExpression('a*x')).isSuccess, isTrue);
      expect(controller.parameters['a'], 4);
      expect(controller.formulas.single.parameterValues['a'], 4);
      controller.dispose();
    },
  );

  test('legacy null expression adoption clears all formula rows', () async {
    final controller = MathCanvasController();
    expect(
      (await controller.setFormulas([
        FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
        FormulaEntry(rawExpression: 'y', parsed: MathExpression.fromInput('y')),
      ])).isSuccess,
      isTrue,
    );
    controller.adoptExpression(null);
    expect(controller.expression, isNull);
    expect(controller.formulas, isEmpty);
    controller.dispose();
  });

  test('2D controller snapshots formula parameter maps', () async {
    final controller = MathCanvasController();
    final values = <String, double>{'a': 2};
    final formula = FormulaEntry(
      rawExpression: 'a*x',
      parsed: MathExpression.fromInput('a*x', parameterValues: values),
      parameterValues: values,
    );
    expect((await controller.setFormulas([formula])).isSuccess, isTrue);
    values['a'] = 8;
    expect(controller.parameters['a'], 2);
    expect(controller.formulas.single.parameterValues['a'], 2);
    controller.dispose();
  });

  testWidgets(
    'first retained formula replay reports callback failure after ready',
    (tester) async {
      final controller = MathCanvasController();
      await controller.setViewport(-8, -4, 8, 4);
      await controller.setExpression('x');
      final key = GlobalKey<MathCanvasState>();
      var ready = false;
      var errors = 0;
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = (_) {};
      addTearDown(() => FlutterError.onError = previousErrorHandler);
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 400,
            height: 300,
            child: MathCanvas(
              key: key,
              controller: controller,
              onReady: () => ready = true,
              onError: (_) => errors++,
              onCoordinateUpdate: (_) => throw StateError('coordinates'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(ready, isTrue);
      expect(errors, greaterThan(0));
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.callbackFailure,
      );
      expect(controller.lastError?.field, 'onCoordinateUpdate');
      expect(key.currentState!.curvePoints, isNotEmpty);
      controller.dispose();
    },
  );

  testWidgets('retained initial samples are delivered before onReady', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    var ready = false;
    var sampledBeforeReady = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            controller: controller,
            onReady: () => ready = true,
            onCoordinateUpdate: (points) {
              if (points.isNotEmpty && !ready) sampledBeforeReady = true;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(sampledBeforeReady, isTrue);
    expect(ready, isTrue);
    controller.dispose();
  });

  testWidgets('legacy parameter updates refresh retained controller defaults', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('a*x', parameters: const {'a': 2});
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setParameter('a', 4);
    expect(controller.parameters['a'], 4);
    expect((await controller.setExpression(null)).isSuccess, isTrue);
    expect((await controller.setExpression('a*x')).isSuccess, isTrue);
    expect(controller.parameters['a'], 4);
    expect(controller.formulas.single.parameterValues['a'], 4);
    controller.dispose();
  });

  testWidgets('empty controller replay notifies cleared coordinate samples', (
    tester,
  ) async {
    final controller = MathCanvasController();
    expect((await controller.setFormulas(const [])).isSuccess, isTrue);
    final key = GlobalKey<MathCanvasState>();
    final samples = <List<Map<String, double>>>[];
    Widget canvas({MathCanvasController? attached}) => SizedBox(
      width: 400,
      height: 300,
      child: MathCanvas(
        key: key,
        controller: attached,
        initialExpression: 'x',
        onCoordinateUpdate: (points) => samples.add(points),
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas()));
    await tester.pump();
    expect(key.currentState!.curvePoints, isNotEmpty);
    await tester.pumpWidget(MaterialApp(home: canvas(attached: controller)));
    await tester.pump();
    await tester.pump();
    expect(key.currentState!.curvePoints, isEmpty);
    expect(samples, isNotEmpty);
    expect(samples.last, isEmpty);
    controller.dispose();
  });

  testWidgets('2D state parameter updates replace sampled values safely', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas(key: key)),
      ),
    );
    await tester.pump();
    await key.currentState!.setExpression('a*x+b', {'a': 2, 'b': 1});
    await key.currentState!.setParameters({'a': -1, 'b': 3});
    final points = key.currentState!.curvePoints;
    expect(points, isNotEmpty);
    expect(
      points.every((point) => (point['y']! - (-point['x']! + 3)).abs() < 1e-6),
      isTrue,
    );
    expect(() => points.first['y'] = 42, throwsUnsupportedError);
    await key.currentState!.setParameters({'a': double.infinity});
    expect(key.currentState!.curvePoints, points);
  });

  testWidgets('failed viewport replacement records actual bounds', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    await controller.setViewport(-5e307, -1, 5e307, 1);
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 400,
            child: MathCanvas(key: key, initialExpression: 'y'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 400,
            child: MathCanvas(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.requestedViewport, (-10.0, -10.0, 10.0, 10.0));
    expect(controller.viewport?.requestedXMin, -10);
    expect(controller.viewport?.requestedYMin, -10);
    controller.dispose();
  });

  testWidgets('formula rebind clears the equal-write adoption flag', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setFormulas([
      FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
      FormulaEntry(
        rawExpression: 'x^2',
        parsed: MathExpression.fromInput('x^2'),
      ),
    ]);
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    var events = 0;
    controller.addListener(() => events++);
    expect(
      (await controller.setFormulas(controller.formulas)).isSuccess,
      isTrue,
    );
    expect(events, 0);
    controller.dispose();
  });

  testWidgets('initial viewport replay does not override a newer write', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    await controller.setViewport(-20, -10, 20, 10);
    var requestedNewViewport = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              width: 400,
              height: 300,
              child: MathCanvas(controller: controller),
            ),
            Builder(
              builder: (context) {
                if (!requestedNewViewport) {
                  requestedNewViewport = true;
                  controller.setViewport(-8, -4, 8, 4);
                }
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(controller.viewport?.requestedXMin, -8);
    expect(controller.viewport?.requestedXMax, 8);
    controller.dispose();
  });

  testWidgets('duplicate failing viewport requests share their result', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 400,
            child: MathCanvas(controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final first = controller.setViewport(-5e307, -1, 5e307, 1);
    final duplicate = controller.setViewport(-5e307, -1, 5e307, 1);
    final results = await Future.wait([first, duplicate]);
    expect(results.every((result) => !result.isSuccess), isTrue);
    expect(results.map((result) => result.error?.field).toSet(), {'viewport'});
    controller.dispose();
  });

  testWidgets('initial viewport rejection restores actual readback', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    await controller.setViewport(-5e307, 1.5e308, 5e307, 1.7e308);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 300,
            child: MathCanvas(controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.viewport?.requestedXMin, -10);
    expect(controller.viewport?.requestedYMin, -10);
    expect(controller.lastError?.field, 'viewport');
    controller.dispose();
  });

  testWidgets(
    'failed pre-readiness viewport write replays the retained viewport',
    (tester) async {
      final controller = MathCanvasController();
      expect((await controller.setViewport(-8, -4, 8, 4)).isSuccess, isTrue);
      final key = GlobalKey<MathCanvasState>();
      Future<MathCanvasResult<void>>? rejectedWrite;
      var issued = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              SizedBox(
                width: 300,
                height: 400,
                child: MathCanvas(key: key, controller: controller),
              ),
              Builder(
                builder: (context) {
                  if (!issued) {
                    issued = true;
                    rejectedWrite = controller.setViewport(
                      -5e307,
                      1.5e308,
                      5e307,
                      1.7e308,
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      expect((await rejectedWrite!).isSuccess, isFalse);
      expect(key.currentState!.requestedViewport.$1, -8);
      expect(key.currentState!.requestedViewport.$2, -4);
      expect(key.currentState!.requestedViewport.$3, 8);
      expect(key.currentState!.requestedViewport.$4, 4);
      expect(controller.viewport?.requestedXMin, -8);
      expect(controller.viewport?.requestedYMin, -4);
      expect(controller.viewport?.requestedXMax, 8);
      expect(controller.viewport?.requestedYMax, 4);
      controller.dispose();
    },
  );

  testWidgets(
    'failed viewport write during controller replacement replays retained bounds',
    (tester) async {
      final controller = MathCanvasController();
      expect((await controller.setViewport(-8, -4, 8, 4)).isSuccess, isTrue);
      final key = GlobalKey<MathCanvasState>();
      var attach = false;
      var issued = false;
      Future<MathCanvasResult<void>>? rejectedWrite;
      late StateSetter updateHost;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateHost = setState;
              return Column(
                children: [
                  SizedBox(
                    width: 300,
                    height: 300,
                    child: MathCanvas(
                      key: key,
                      controller: attach ? controller : null,
                    ),
                  ),
                  Builder(
                    builder: (context) {
                      if (attach && !issued) {
                        issued = true;
                        rejectedWrite = controller.setViewport(
                          -5e307,
                          1.5e308,
                          5e307,
                          1.7e308,
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pump();
      updateHost(() => attach = true);
      await tester.pump();
      await tester.pump();
      expect((await rejectedWrite!).isSuccess, isFalse);
      expect(key.currentState!.requestedViewport.$1, -8);
      expect(key.currentState!.requestedViewport.$2, -4);
      expect(key.currentState!.requestedViewport.$3, 8);
      expect(key.currentState!.requestedViewport.$4, 4);
      expect(controller.viewport?.requestedXMin, -8);
      expect(controller.viewport?.requestedYMin, -4);
      expect(controller.viewport?.requestedXMax, 8);
      expect(controller.viewport?.requestedYMax, 4);
      controller.dispose();
    },
  );

  testWidgets('first layout refreshes viewport readback after rebind', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final firstKey = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: 200,
            child: MathCanvas(key: firstKey, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final firstVisibleYMin = controller.viewport!.visibleYMin;
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));

    final secondKey = GlobalKey<MathCanvasState>();
    double? visibleYAtReady;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 300,
            child: MathCanvas(
              key: secondKey,
              controller: controller,
              onReady: () => visibleYAtReady = controller.viewport?.visibleYMin,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(visibleYAtReady, secondKey.currentState!.visibleBounds.$2);
    expect(
      controller.viewport?.visibleYMin,
      secondKey.currentState!.visibleBounds.$2,
    );
    expect(
      controller.viewport?.visibleYMax,
      secondKey.currentState!.visibleBounds.$4,
    );
    expect(controller.viewport?.visibleYMin, isNot(firstVisibleYMin));
    controller.dispose();
  });

  testWidgets('equal detached viewport writes still replay without notifying', (
    tester,
  ) async {
    for (final reset in [false, true]) {
      final controller = MathCanvasController();
      final firstKey = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 400,
            height: 200,
            child: MathCanvas(key: firstKey, controller: controller),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      var notifications = 0;
      controller.addListener(() => notifications++);
      final result = reset
          ? await controller.resetView()
          : await controller.setViewport(-10, -10, 10, 10);
      expect(result.isSuccess, isTrue);
      expect(notifications, 0);

      final secondKey = GlobalKey<MathCanvasState>();
      Widget secondCanvas({bool attached = false}) => SizedBox(
        width: 400,
        height: 200,
        child: MathCanvas(
          key: secondKey,
          controller: attached ? controller : null,
        ),
      );
      await tester.pumpWidget(MaterialApp(home: secondCanvas()));
      await tester.pump();
      await secondKey.currentState!.setViewport(-3, -3, 3, 3);
      await tester.pumpWidget(MaterialApp(home: secondCanvas(attached: true)));
      await tester.pump();
      await tester.pump();
      expect(secondKey.currentState!.requestedViewport.$1, -10);
      expect(secondKey.currentState!.requestedViewport.$2, -10);
      expect(secondKey.currentState!.requestedViewport.$3, 10);
      expect(secondKey.currentState!.requestedViewport.$4, 10);
      expect(controller.viewport?.requestedXMin, -10);
      expect(controller.viewport?.requestedYMin, -10);
      expect(controller.viewport?.requestedXMax, 10);
      expect(controller.viewport?.requestedYMax, 10);
      controller.dispose();
    }
  });

  testWidgets(
    'invalid legacy viewport does not corrupt a valid pending write',
    (tester) async {
      final controller = MathCanvasController();
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 400,
            height: 300,
            child: MathCanvas(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();
      final validWrite = controller.setViewport(-8, -4, 8, 4);
      await key.currentState!.setViewport(2, 1, 2, 3);
      expect((await validWrite).isSuccess, isTrue);
      expect(controller.viewport?.requestedXMin, -8);
      expect(controller.viewport?.requestedXMax, 8);
      controller.dispose();
    },
  );

  test('duplicate pending resets share the same typed result', () async {
    final controller = MathCanvasController();
    final canvas = Object();
    final completion = Completer<MathCanvasResult<void>>();
    const failure = MathCanvasResult<void>.failure(
      MathCanvasError(
        MathCanvasErrorCategory.notReady,
        'Canvas detached before the deferred reset committed.',
      ),
    );
    expect(
      controller.attach(
        canvas,
        (_, _) async => const MathCanvasResult<void>.success(null),
        resetView: (_) => completion.future,
      ),
      isNull,
    );
    final first = controller.resetView();
    final duplicate = controller.resetView();
    completion.complete(failure);
    final results = await Future.wait([first, duplicate]);
    expect(results.map((result) => result.error?.category).toSet(), {
      MathCanvasErrorCategory.notReady,
    });
    controller.detach(canvas);
    controller.dispose();
  });

  test('reset joins a pending default viewport write', () async {
    final controller = MathCanvasController();
    final canvas = Object();
    final completion = Completer<MathCanvasResult<void>>();
    const failure = MathCanvasResult<void>.failure(
      MathCanvasError(
        MathCanvasErrorCategory.notReady,
        'Canvas detached before the deferred viewport committed.',
      ),
    );
    expect(
      controller.attach(
        canvas,
        (_, _) async => const MathCanvasResult<void>.success(null),
        setViewport: (_, _, _, _, _) => completion.future,
      ),
      isNull,
    );
    final viewport = controller.setViewport(-10, -10, 10, 10);
    final reset = controller.resetView();
    completion.complete(failure);
    final results = await Future.wait([viewport, reset]);
    expect(results.map((result) => result.error?.category).toSet(), {
      MathCanvasErrorCategory.notReady,
    });
    controller.detach(canvas);
    controller.dispose();
  });

  testWidgets('reset and default viewport writes share one attached commit', (
    tester,
  ) async {
    for (final resetFirst in [false, true]) {
      final controller = MathCanvasController();
      final key = GlobalKey<MathCanvasState>();
      var coordinateUpdates = 0;
      var viewportUpdates = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 300,
              child: MathCanvas(
                key: key,
                controller: controller,
                onCoordinateUpdate: (_) => coordinateUpdates++,
                onViewportChange: (_, _, _, _) => viewportUpdates++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await key.currentState!.setViewport(-3, -3, 3, 3);
      await tester.pump();
      final coordinateBaseline = coordinateUpdates;
      final viewportBaseline = viewportUpdates;
      final first = resetFirst
          ? controller.resetView()
          : controller.setViewport(-10, -10, 10, 10);
      final second = resetFirst
          ? controller.setViewport(-10, -10, 10, 10)
          : controller.resetView();
      final results = await Future.wait([first, second]);
      await tester.pump();
      expect(results.every((result) => result.isSuccess), isTrue);
      expect(coordinateUpdates, coordinateBaseline + 1);
      expect(viewportUpdates, viewportBaseline + 1);
      expect(controller.lastChange?.source, MathCanvasChangeSource.host);
      controller.dispose();
    }
  });

  testWidgets('legacy viewport write supersedes a pending controller write', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final controllerWrite = controller.setViewport(-8, -4, 8, 4);
    await key.currentState!.setViewport(-3, -2, 3, 2);
    final result = await controllerWrite;
    expect(result.isSuccess, isFalse);
    expect(controller.viewport?.requestedXMin, -3);
    expect(controller.viewport?.requestedXMax, 3);
    controller.dispose();
  });

  testWidgets('viewport-only controller replacement replays its bounds', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setViewport(-8, -4, 8, 4);
    late StateSetter updateHost;
    var coordinateUpdates = 0;
    MathCanvasController? attachedController;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            updateHost = setState;
            return Center(
              child: SizedBox(
                width: 400,
                height: 300,
                child: MathCanvas(
                  initialExpression: 'x',
                  controller: attachedController,
                  onCoordinateUpdate: (_) => coordinateUpdates++,
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    final updatesBeforeAttach = coordinateUpdates;
    updateHost(() => attachedController = controller);
    await tester.pump();
    await tester.pump();
    expect(controller.viewport?.requestedXMin, -8);
    expect(controller.viewport?.requestedYMin, -4);
    expect(coordinateUpdates, greaterThan(updatesBeforeAttach));
    controller.dispose();
  });

  testWidgets('overflowing retained viewport does not block formula setup', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    await controller.setViewport(-5e307, -1, 5e307, 1);
    var ready = false;
    MathCanvasViewport? viewportWhenReady;
    var sampleUpdates = 0;
    List<Map<String, double>>? samples;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 400,
            child: MathCanvas(
              controller: controller,
              onReady: () {
                ready = true;
                viewportWhenReady = controller.viewport;
              },
              onCoordinateUpdate: (points) {
                sampleUpdates++;
                samples = points;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(ready, isTrue);
    expect(viewportWhenReady, isNotNull);
    expect(samples, isNotEmpty);
    expect(controller.lastError?.field, 'viewport');
    final updatesBeforeValidViewport = sampleUpdates;
    expect((await controller.setViewport(-10, -5, 10, 5)).isSuccess, isTrue);
    expect(sampleUpdates, greaterThan(updatesBeforeValidViewport));
    controller.dispose();
  });

  testWidgets('square layout seeds controller viewport readback', (
    tester,
  ) async {
    final controller = MathCanvasController();
    MathCanvasViewport? viewportWhenReady;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 300,
            child: MathCanvas(
              controller: controller,
              onReady: () => viewportWhenReady = controller.viewport,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(viewportWhenReady, isNotNull);
    expect(controller.viewport, isNotNull);
    expect(controller.viewport?.requestedXMin, -10);
    controller.dispose();
  });

  testWidgets('initialization listeners can supersede a seeded retry plot', (
    tester,
  ) async {
    final controller = MathCanvasController();
    Future<MathCanvasResult<void>>? latestWrite;
    var replaced = false;
    String? expressionAtReady;
    controller.addListener(() {
      if (!replaced &&
          controller.lastChange?.source ==
              MathCanvasChangeSource.initialization &&
          controller.expression == 'x') {
        replaced = true;
        latestWrite = controller.setExpression('2*x');
      }
    });
    var count = 0;
    var samples = <Map<String, double>>[];
    Widget canvas(String key, String expression) => SizedBox(
      width: 500,
      height: 400,
      child: MathCanvas(
        key: ValueKey(key),
        controller: controller,
        initialExpression: expression,
        onCoordinateUpdate: (points) {
          if (points.isNotEmpty) count++;
          samples = points;
        },
        onReady: () => expressionAtReady = controller.expression,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas('invalid', 'invalid(')));
    await tester.pump();
    await tester.pumpWidget(MaterialApp(home: canvas('valid', 'x')));
    await tester.pump();
    await tester.pump();
    expect(replaced, isTrue);
    expect(count, 1);
    expect((await latestWrite!).isSuccess, isTrue);
    expect(controller.expression, '2*x');
    expect(expressionAtReady, '2*x');
    expect(
      samples.every((point) => (point['y']! - 2 * point['x']!).abs() < 1e-6),
      isTrue,
    );
    controller.dispose();
  });

  testWidgets(
    'equal legacy formula write invalidates pending controller write',
    (tester) async {
      final controller = MathCanvasController();
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 400,
            height: 300,
            child: MathCanvas(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();
      await key.currentState!.setExpression('x', null);
      final pending = controller.setExpression('2*x');
      await key.currentState!.setExpression('x', null);
      expect((await pending).isSuccess, isTrue);
      expect(controller.expression, 'x');
      expect(controller.formulas.single.rawExpression, 'x');
      controller.dispose();
    },
  );

  testWidgets('sibling viewport write does not cancel formula rebind', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    final key = GlobalKey<MathCanvasState>();
    var attach = false;
    var wroteViewport = false;
    late StateSetter updateHost;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            updateHost = setState;
            return Column(
              children: [
                SizedBox(
                  width: 400,
                  height: 300,
                  child: MathCanvas(
                    key: key,
                    initialExpression: 'y',
                    controller: attach ? controller : null,
                  ),
                ),
                Builder(
                  builder: (context) {
                    if (attach && !wroteViewport) {
                      wroteViewport = true;
                      controller.setViewport(-8, -4, 8, 4);
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pump();
    updateHost(() => attach = true);
    await tester.pump();
    await tester.pump();
    expect(controller.expression, 'x');
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.dispose();
  });

  testWidgets('viewport callback failure still commits viewport readback', (
    tester,
  ) async {
    final controller = MathCanvasController();
    var throwOnUpdate = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: MathCanvas(
              controller: controller,
              onCoordinateUpdate: (_) {
                if (throwOnUpdate) throw StateError('sample callback failed');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    throwOnUpdate = true;
    final result = await controller.setViewport(-8, -4, 8, 4);
    expect(result.isSuccess, isTrue);
    expect(controller.viewport?.requestedXMin, -8);
    expect(
      controller.lastError?.category,
      MathCanvasErrorCategory.callbackFailure,
    );
    tester.takeException();
    controller.dispose();
  });

  testWidgets('legacy State viewport writes replay after controller rebind', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final firstKey = GlobalKey<MathCanvasState>();
    final secondKey = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: firstKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await firstKey.currentState!.setViewport(-8, -4, 8, 4);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: secondKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(secondKey.currentState!.requestedViewport, (-8.0, -4.0, 8.0, 4.0));
    controller.dispose();
  });

  testWidgets('legacy formula changes update controller readback and events', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    var events = 0;
    controller.addListener(() => events++);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'a*x',
        parsed: MathExpression.fromInput(
          'a*x',
          parameterValues: const {'a': 2},
        ),
        parameterValues: const {'a': 2},
      ),
    ]);
    final afterInitialFormula = events;
    await key.currentState!.setParameters({'a': 4});
    expect(events, greaterThan(afterInitialFormula));
    expect(controller.parameters['a'], 4);
    controller.dispose();
  });

  testWidgets('legacy write clears stale pending controller formula', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    var rewriteDuringCallback = false;
    var rewrote = false;
    await controller.setExpression('z');
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: MathCanvas(
            key: key,
            controller: controller,
            onCoordinateUpdate: (_) {
              if (rewriteDuringCallback && !rewrote) {
                rewrote = true;
                key.currentState!.setExpression('y', null);
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();
    rewriteDuringCallback = true;
    final older = controller.setExpression('x');
    final newest = controller.setExpression('x');
    expect((await older).isSuccess, isTrue);
    expect((await newest).isSuccess, isTrue);
    expect(controller.expression, 'x');
    expect(controller.formulas.single.rawExpression, 'x');
    controller.dispose();
  });

  testWidgets('overflowing aspect correction preserves controller viewport', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 400,
            child: MathCanvas(controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(MathCanvas)), const Size(200, 400));
    expect((await controller.setViewport(-4, -2, 4, 2)).isSuccess, isTrue);
    final previous = controller.viewport;
    final rejected = await controller.setViewport(-5e307, -1, 5e307, 1);
    expect(rejected.error?.category, MathCanvasErrorCategory.invalidInput);
    expect(controller.viewport, previous);
    controller.dispose();
  });

  testWidgets('2D viewport exposes requested bounds and reports rejection', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    String? error;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: key, onError: (message) => error = message),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setViewport(-8, -4, 8, 4);
    expect(key.currentState!.requestedViewport, (-8.0, -4.0, 8.0, 4.0));
    expect(key.currentState!.viewport.$2, isNot(-4));
    await key.currentState!.setViewport(2, 1, 2, 3);
    expect(error, isNotNull);
    expect(key.currentState!.requestedViewport, (-8.0, -4.0, 8.0, 4.0));
  });

  test('unattached controllers work before a widget is mounted', () async {
    final controller2D = MathCanvasController();
    final controller3D = MathCanvas3DController();
    var events = 0;
    controller2D.addListener(() => events++);
    controller3D.addListener(() => events++);
    expect((await controller2D.setExpression('x')).isSuccess, isTrue);
    expect(
      (await controller3D.setObjects([Object3D.point(Point3D(1, 0, 0))]))
          .isSuccess,
      isTrue,
    );
    expect(events, 2);
    controller2D.dispose();
    controller3D.dispose();
  });

  testWidgets('3D controller owns camera and projection state', (tester) async {
    final controller = MathCanvas3DController();
    final sceneObject = Object3D.point(Point3D(8, 9, 10));
    await controller.setObjects([sceneObject]);
    const initialCamera = Camera3D(
      target: Point3D(1, 2, 3),
      distance: 14,
      theta: 0.4,
      phi: 0.2,
    );
    expect((await controller.setCamera(initialCamera)).isSuccess, isTrue);
    expect(
      (await controller.setProjectionType(ProjectionType.perspective))
          .isSuccess,
      isTrue,
    );
    final invalid = await controller.setCamera(
      const Camera3D(distance: double.nan),
    );
    expect(invalid.error?.category, MathCanvasErrorCategory.invalidInput);
    expect(invalid.error?.field, 'camera');
    expect(controller.camera.distance, initialCamera.distance);
    expect(controller.objects.single.point, sceneObject.point);

    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.camera.distance, initialCamera.distance);
    expect(key.currentState!.camera.target.x, initialCamera.target.x);
    expect(key.currentState!.projectionType, ProjectionType.perspective);
    expect(controller.camera.theta, initialCamera.theta);
    expect(controller.projectionType, ProjectionType.perspective);
    key.currentState!.setCamera(const Camera3D(distance: double.nan));
    expect(
      controller.lastError?.category,
      MathCanvasErrorCategory.invalidInput,
    );
    expect(controller.lastError?.field, 'camera');
    expect(key.currentState!.camera.distance, initialCamera.distance);

    final hostCamera = initialCamera.copyWith(distance: 22);
    final hostSources = <MathCanvasChangeSource>[];
    controller.addListener(
      () => hostSources.add(controller.lastChange!.source),
    );
    expect((await controller.setCamera(hostCamera)).isSuccess, isTrue);
    expect(
      (await controller.setProjectionType(ProjectionType.parallel)).isSuccess,
      isTrue,
    );
    expect(key.currentState!.camera.distance, hostCamera.distance);
    expect(key.currentState!.projectionType, ProjectionType.parallel);
    expect(hostSources, [
      MathCanvasChangeSource.host,
      MathCanvasChangeSource.host,
    ]);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.camera.distance, hostCamera.distance);
    expect(key.currentState!.projectionType, ProjectionType.parallel);
    controller.dispose();

    final initialController = MathCanvas3DController();
    const widgetCamera = Camera3D(target: Point3D(-3, 4, 1), distance: 0.1);
    final initialKey = GlobalKey<MathCanvas3DState>();
    var initialControllerEvents = 0;
    initialController.addListener(() => initialControllerEvents++);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: initialKey,
            controller: initialController,
            initialCamera: widgetCamera,
          ),
        ),
      ),
    );
    expect(initialController.camera.target, widgetCamera.target);
    expect(initialController.camera.distance, widgetCamera.distance);
    initialControllerEvents = 0;
    expect(
      (await initialController.setCamera(initialController.camera)).isSuccess,
      isTrue,
    );
    expect(initialControllerEvents, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: initialKey, controller: initialController),
        ),
      ),
    );
    await tester.pump();
    expect(initialKey.currentState!.camera.distance, 0.1);
    expect(initialController.camera.distance, 0.1);
    await initialController.setCamera(const Camera3D(distance: 0.25));
    var cameraEvents = 0;
    initialController.addListener(() => cameraEvents++);
    final normalizedEcho = await initialController.setCamera(
      const Camera3D(distance: 0.2),
    );
    expect(normalizedEcho.isSuccess, isTrue);
    expect(initialController.camera.distance, 0.25);
    expect(cameraEvents, 0);
    initialController.dispose();
  });

  testWidgets('3D user camera and selection changes are observable', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final beforeTheta = controller.camera.theta;
    final sources = <MathCanvasChangeSource>[];
    controller.addListener(() => sources.add(controller.lastChange!.source));
    await tester.drag(find.byType(MathCanvas3D), const Offset(80, 0));
    expect(controller.camera.theta, isNot(beforeTheta));
    expect(controller.lastChange?.source, MathCanvasChangeSource.user);

    await controller.setObjects([Object3D.point(Point3D.origin)]);
    sources.clear();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(controller.selectedPoint?.point, Point3D.origin);
    expect(controller.selection?.point, Point3D.origin);
    expect(controller.lastChange?.source, MathCanvasChangeSource.user);
    expect(sources, contains(MathCanvasChangeSource.user));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.selectedPoint?.point, Point3D.origin);

    key.currentState!.setProjectionType(ProjectionType.perspective);
    expect(controller.lastChange?.source, MathCanvasChangeSource.host);
    await tester.tap(find.byTooltip('3D 绘图工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('平行投影'));
    await tester.pumpAndSettle();
    expect(controller.lastChange?.source, MathCanvasChangeSource.user);

    key.currentState!.zoomIn();
    expect(controller.lastChange?.source, MathCanvasChangeSource.host);
    await tester.tap(find.byTooltip('放大'));
    expect(controller.lastChange?.source, MathCanvasChangeSource.user);

    await tester.pumpWidget(const SizedBox.shrink());
    final clearResult = await controller.setObjects(const []);
    expect(clearResult.isSuccess, isTrue);
    expect(controller.selectedPoint, isNull);
    expect(controller.selectedObject, isNull);
    controller.dispose();
  });

  testWidgets('3D selection survives generated IDs and silent removals', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final first = Object3D.point(Point3D.origin);
    final second = Object3D.point(const Point3D(2, 0, 0));
    await controller.setObjects([first, second]);
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(controller.selectedPoint?.point, Point3D.origin);

    key.currentState!.ensureDocumentIds();
    expect(controller.selectedPoint?.point, Point3D.origin);
    expect(key.currentState!.selectedPoint?.documentId, isNotEmpty);

    key.currentState!.setObjects([
      key.currentState!.objects.first,
    ], notify: false);
    expect(key.currentState!.selectedPoint?.point, Point3D.origin);
    expect(controller.selectedPoint?.point, Point3D.origin);
    controller.dispose();
  });

  testWidgets('3D duplicate IDs do not redirect an exact selection', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final first = Object3D.point(const Point3D(-2, 0, 0))
        .copyWith(documentId: 'duplicate');
    final second = Object3D.point(Point3D.origin)
        .copyWith(documentId: 'duplicate');
    await controller.setObjects([first, second]);
    controller.adoptSelection(
      null,
      second,
      source: MathCanvasChangeSource.host,
      notify: false,
    );
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await controller.setObjects([second, first]);
    expect(controller.selectedPoint?.point, second.point);
    expect(key.currentState!.selectedPoint?.point, second.point);
    await controller.setObjects([
      ...controller.objects,
      Object3D.point(const Point3D(0, 3, 0)),
    ]);
    expect(controller.selectedPoint?.point, second.point);
    expect(key.currentState!.selectedPoint?.point, second.point);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.selectedPoint?.point, second.point);
    await tester.pumpWidget(const SizedBox.shrink());
    expect((await controller.setObjects([first])).isSuccess, isTrue);
    expect(controller.selectedPoint, isNull);
    controller.dispose();
  });

  testWidgets('3D silent reordering preserves selection before notification', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final first = Object3D.point(Point3D.origin);
    final second = Object3D.point(const Point3D(2, 0, 0));
    await controller.setObjects([first, second]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(controller.selectedPoint?.point, Point3D.origin);

    Object3D? observedSelection;
    controller.addListener(() => observedSelection = controller.selectedPoint);
    key.currentState!.setObjects([second, first], notify: false);
    expect(key.currentState!.selectedPoint?.point, Point3D.origin);
    expect(observedSelection?.point, Point3D.origin);
    expect(controller.selectedPoint?.point, Point3D.origin);
    controller.dispose();
  });

  testWidgets('3D point selection clears when its ID becomes a line', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final point = Object3D.point(Point3D.origin)
        .copyWith(documentId: 'shared-id');
    await controller.setObjects([point]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(controller.selectedPoint?.type, Object3DType.point);

    final line = Object3D.line(
      const Point3D(1, 0, 0),
      const Point3D(2, 0, 0),
    ).copyWith(documentId: 'shared-id');
    await controller.setObjects([line]);
    expect(controller.selectedPoint, isNull);
    expect(key.currentState!.selectedPoint, isNull);
    controller.dispose();
  });

  testWidgets('3D formula replacement cannot retain a line as selected point', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final point = Object3D.point(Point3D.origin)
        .copyWith(documentId: 'shared-id', formulaRowId: 'row');
    await controller.setObjects([point]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(controller.selectedPoint?.type, Object3DType.point);

    final replacement = Object3D.line(
      const Point3D(-1, 0, 0),
      const Point3D(1, 0, 0),
    ).copyWith(documentId: 'shared-id', formulaRowId: 'row');
    key.currentState!.replaceFormulaObjects([replacement]);
    expect(key.currentState!.selectedPoint, isNull);
    expect(controller.selectedPoint, isNull);
    controller.dispose();
  });

  testWidgets('3D formula deletion does not transfer duplicate ID selection', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final first = Object3D.point(const Point3D(-2, 0, 0))
        .copyWith(documentId: 'duplicate', formulaRowId: 'row');
    final second = Object3D.point(const Point3D(2, 0, 0))
        .copyWith(documentId: 'duplicate', formulaRowId: 'row');
    await controller.setObjects([first, second]);
    controller.adoptSelection(
      null,
      second,
      source: MathCanvasChangeSource.host,
      notify: false,
    );
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    key.currentState!.replaceFormulaObjects([first]);
    expect(key.currentState!.selectedPoint, isNull);
    expect(controller.selectedPoint, isNull);
    controller.dispose();
  });

  testWidgets(
    '3D formula replacement retains anonymous constructed selection',
    (tester) async {
      final controller = MathCanvas3DController();
      final point = Object3D.point(Point3D.origin);
      await controller.setObjects([point]);
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(controller.selectedPoint?.point, Point3D.origin);

      key.currentState!.replaceFormulaObjects(const []);
      expect(key.currentState!.selectedPoint?.point, Point3D.origin);
      expect(controller.selectedPoint?.point, Point3D.origin);
      controller.dispose();
    },
  );

  testWidgets('3D uncontrolled removal does not transfer duplicate selection', (
    tester,
  ) async {
    final first = Object3D.point(const Point3D(-2, 0, 0))
        .copyWith(documentId: 'duplicate');
    final second = Object3D.point(Point3D.origin)
        .copyWith(documentId: 'duplicate');
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, initialObjects: [first, second]),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedPoint?.point, second.point);

    key.currentState!.setObjects([first]);
    expect(key.currentState!.selectedPoint, isNull);
  });

  testWidgets('uncontrolled replacement does not retain a unique document ID', (
    tester,
  ) async {
    final original = Object3D.point(Point3D.origin)
        .copyWith(documentId: 'stable-id');
    final replacement = Object3D.point(const Point3D(2, 0, 0))
        .copyWith(documentId: 'stable-id');
    final selections = <Object3D?>[];
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            initialObjects: [original],
            onSelectionChanged: selections.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedPoint?.point, Point3D.origin);

    key.currentState!.setObjects([replacement]);
    expect(key.currentState!.selectedPoint, isNull);
    expect(selections.last, isNull);
  });

  testWidgets('uncontrolled reorder clears the selection', (tester) async {
    final plane = Object3D.plane();
    final other = Object3D.point(const Point3D(100, 0, 0));
    final selections = <Object3D?>[];
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            initialObjects: [plane, other],
            onSelectionChanged: selections.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedObject, same(plane));

    key.currentState!.setObjects([other, plane]);
    expect(key.currentState!.selectedObject, isNull);
    expect(selections.last, isNull);
  });

  testWidgets('uncontrolled plane selection clears when a sibling changes', (
    tester,
  ) async {
    final plane = Object3D.plane();
    final other = Object3D.point(const Point3D(100, 0, 0));
    final extra = Object3D.point(const Point3D(-100, 0, 0));
    final selections = <Object3D?>[];
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            initialObjects: [plane, other],
            onSelectionChanged: selections.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedObject, same(plane));

    key.currentState!.setObjects([plane, extra]);
    expect(key.currentState!.selectedObject, isNull);
    expect(selections.last, isNull);
  });

  testWidgets('uncontrolled object selection follows a full scene prefix', (
    tester,
  ) async {
    final plane = Object3D.plane();
    final other = Object3D.point(const Point3D(100, 0, 0));
    final extra = Object3D.point(const Point3D(-100, 0, 0));
    final selections = <Object3D?>[];
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            initialObjects: [plane, other],
            onSelectionChanged: selections.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedObject, same(plane));

    key.currentState!.setObjects([plane, other, extra]);
    expect(key.currentState!.selectedObject, same(plane));
    expect(selections.last, same(plane));
  });

  testWidgets('uncontrolled prefix append clears point selection', (
    tester,
  ) async {
    final point = Object3D.point(Point3D.origin);
    final other = Object3D.point(const Point3D(100, 0, 0));
    final selections = <Object3D?>[];
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            initialObjects: [point],
            onSelectionChanged: selections.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedPoint, isNotNull);

    key.currentState!.setObjects([point, other]);
    expect(key.currentState!.selectedPoint, isNull);
    expect(selections.last, isNull);
  });

  testWidgets('3D non-scene callbacks do not adopt a transient drag', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final original = Object3D.point(Point3D.origin);
    await controller.setObjects([original]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final pointer = await tester.startGesture(
      tester.getCenter(find.byType(MathCanvas3D)),
    );
    await pointer.moveBy(const Offset(60, 20));
    await tester.pump();
    expect(key.currentState!.selectedPoint?.point, isNot(original.point));
    expect(controller.objects.single.point, original.point);

    key.currentState!.performToolCommand(ConstructionTool.showHideLabels);
    expect(controller.selectedPoint?.point, original.point);
    await pointer.cancel();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(controller.selectedPoint?.point, original.point);
    controller.dispose();
  });

  testWidgets('3D selection remains synchronized when callbacks throw', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setObjects([Object3D.point(Point3D.origin)]);
    final key = GlobalKey<MathCanvas3DState>();
    var throwFromSelection = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onSelectionChanged: (_) {
              if (throwFromSelection) throw StateError('selection callback');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    throwFromSelection = true;
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());
    expect(controller.selectedPoint?.point, Point3D.origin);

    expect(
      () => key.currentState!.setTool(
        ConstructionTool.point,
        notifyInstruction: false,
      ),
      throwsA(isA<StateError>()),
    );
    expect(key.currentState!.selectedPoint, isNull);
    expect(controller.selectedPoint, isNull);
    throwFromSelection = false;
    controller.dispose();
  });

  testWidgets(
    '3D selection callback survives metadata read during controller notification',
    (tester) async {
      final controller = MathCanvas3DController();
      await controller.setObjects([Object3D.point(Point3D.origin)]);
      final key = GlobalKey<MathCanvas3DState>();
      final callbackSelections = <Object3D?>[];
      final selectionSources = <MathCanvasChangeSource>[];
      controller.addListener(() {
        if (controller.selectedPoint != null) {
          key.currentState!.documentPointAttachments;
        }
      });
      controller.addListener(() {
        if (controller.selectedPoint != null) {
          selectionSources.add(controller.lastChange!.source);
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(callbackSelections, hasLength(1));
      expect(callbackSelections.single?.point, Point3D.origin);
      expect(selectionSources, [MathCanvasChangeSource.user]);
      controller.dispose();
    },
  );

  testWidgets('3D off-center point object selection survives metadata read', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setObjects([Object3D.point(Point3D.origin)]);
    final key = GlobalKey<MathCanvas3DState>();
    final callbackSelections = <Object3D?>[];
    controller.addListener(() {
      if (controller.selectedObject != null) {
        key.currentState!.documentPointAttachments;
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onSelectionChanged: callbackSelections.add,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tapAt(
      tester.getCenter(find.byType(MathCanvas3D)) + const Offset(22, 0),
    );
    await tester.pump();

    expect(controller.selectedPoint, isNull);
    expect(controller.selectedObject?.type, Object3DType.point);
    expect(callbackSelections, hasLength(1));
    expect(callbackSelections.single?.point, Point3D.origin);
    controller.dispose();
  });

  testWidgets(
    '3D deselection source survives metadata read during controller notification',
    (tester) async {
      final controller = MathCanvas3DController();
      await controller.setObjects([Object3D.point(Point3D.origin)]);
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(controller.selectedPoint?.documentId, isEmpty);

      final deselectionSources = <MathCanvasChangeSource>[];
      controller.addListener(() {
        if (controller.selectedPoint == null) {
          key.currentState!.documentPointAttachments;
        }
      });
      controller.addListener(() {
        if (controller.selectedPoint == null) {
          deselectionSources.add(controller.lastChange!.source);
        }
      });
      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      expect(controller.selectedPoint, isNull);
      expect(deselectionSources, [MathCanvasChangeSource.user]);
      controller.dispose();
    },
  );

  testWidgets(
    '3D camera and projection sources survive metadata read during notification',
    (tester) async {
      Future<void> verifyUserViewChange({required bool camera}) async {
        final controller = MathCanvas3DController();
        await controller.setObjects([Object3D.point(Point3D.origin)]);
        final key = GlobalKey<MathCanvas3DState>();
        final observedSources = <MathCanvasChangeSource>[];
        controller.addListener(() {
          if (controller.lastChange?.source == MathCanvasChangeSource.user) {
            key.currentState!.documentPointAttachments;
          }
        });
        controller.addListener(() {
          if (controller.lastChange?.source == MathCanvasChangeSource.user) {
            observedSources.add(controller.lastChange!.source);
          }
        });
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(key: key, controller: controller),
            ),
          ),
        );
        await tester.pump();

        if (camera) {
          key.currentState!.zoomIn(source: MathCanvasChangeSource.user);
        } else {
          key.currentState!.setProjectionType(
            ProjectionType.perspective,
            source: MathCanvasChangeSource.user,
          );
        }
        expect(observedSources, [MathCanvasChangeSource.user]);
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }

      await verifyUserViewChange(camera: true);
      await verifyUserViewChange(camera: false);
    },
  );

  testWidgets(
    '3D metadata adoption during error notification emits a host update',
    (tester) async {
      final controller = MathCanvas3DController();
      await controller.setObjects([Object3D.point(Point3D.origin)]);
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(controller.selectedPoint?.documentId, isEmpty);

      final observedSources = <MathCanvasChangeSource?>[];
      controller.addListener(() {
        if (controller.lastError != null) {
          key.currentState!.documentPointAttachments;
        }
      });
      controller.addListener(() {
        if (controller.lastError != null) {
          observedSources.add(controller.lastChange?.source);
        }
      });
      controller.adoptCamera(
        const Camera3D(distance: double.nan),
        source: MathCanvasChangeSource.user,
      );
      expect(controller.lastError, isNotNull);
      expect(controller.objects.single.documentId, isNotEmpty);
      expect(observedSources, contains(MathCanvasChangeSource.host));
      controller.dispose();
    },
  );

  testWidgets(
    '3D user camera and projection commits supersede matching pending writes',
    (tester) async {
      Future<void> verifySupersededWrite({required bool camera}) async {
        final controller = MathCanvas3DController();
        final key = GlobalKey<MathCanvas3DState>();
        final sources = <MathCanvasChangeSource>[];
        var viewportChanges = 0;
        var triggerWrite = false;
        late VoidCallback rebuildParent;
        late Future<MathCanvasResult<void>> hostWrite;
        controller.addListener(() {
          final change = controller.lastChange;
          if (change != null) sources.add(change.source);
        });

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setParentState) {
                rebuildParent = () => setParentState(() {});
                if (triggerWrite) {
                  triggerWrite = false;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (camera) {
                      key.currentState!.zoomIn(
                        source: MathCanvasChangeSource.user,
                      );
                    } else {
                      key.currentState!.setProjectionType(
                        ProjectionType.perspective,
                        source: MathCanvasChangeSource.user,
                      );
                    }
                  });
                  hostWrite = camera
                      ? controller.setCamera(const Camera3D(distance: 10 / 1.2))
                      : controller.setProjectionType(
                          ProjectionType.perspective,
                        );
                }
                return SizedBox(
                  width: 500,
                  height: 400,
                  child: MathCanvas3D(
                    key: key,
                    controller: controller,
                    onViewportChange: () => viewportChanges++,
                  ),
                );
              },
            ),
          ),
        );
        await tester.pump();

        sources.clear();
        triggerWrite = true;
        rebuildParent();
        await tester.pump();
        await tester.pump();
        expect((await hostWrite).isSuccess, isTrue);
        expect(sources, [MathCanvasChangeSource.user]);
        expect(viewportChanges, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      }

      await verifySupersededWrite(camera: true);
      await verifySupersededWrite(camera: false);
    },
  );

  testWidgets(
    '3D selection callback follows a retained selection through reordering',
    (tester) async {
      final controller = MathCanvas3DController();
      final first = Object3D.point(Point3D.origin);
      final second = Object3D.point(const Point3D(2, 0, 0));
      await controller.setObjects([first, second]);
      final key = GlobalKey<MathCanvas3DState>();
      final callbackSelections = <Object3D?>[];
      var reorderOnSelection = true;
      controller.addListener(() {
        if (reorderOnSelection && controller.selectedPoint != null) {
          reorderOnSelection = false;
          unawaited(controller.setObjects([second, first]));
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      await tester.pump();

      expect(controller.selectedPoint?.point, Point3D.origin);
      expect(controller.selectedPointIndexIn(controller.objects), 1);
      expect(callbackSelections, hasLength(1));
      expect(callbackSelections.single?.point, Point3D.origin);
      controller.dispose();
    },
  );

  testWidgets(
    '3D selection callback follows duplicate through metadata ID assignment',
    (tester) async {
      final controller = MathCanvas3DController();
      final point = Object3D.point(Point3D.origin);
      await controller.setObjects([point, point]);
      final key = GlobalKey<MathCanvas3DState>();
      final callbackSelections = <Object3D?>[];
      controller.addListener(() {
        if (controller.selectedPoint != null) {
          key.currentState!.documentPointAttachments;
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();

      expect(controller.selectedPointIndexIn(controller.objects), 1);
      expect(controller.objects[1].documentId, isNotEmpty);
      expect(callbackSelections, hasLength(1));
      expect(
        callbackSelections.single?.documentId,
        controller.objects[1].documentId,
      );
      controller.dispose();
    },
  );

  testWidgets(
    '3D selection callback follows anonymous occurrence beside ID duplicate',
    (tester) async {
      final controller = MathCanvas3DController();
      final point = Object3D.point(Point3D.origin);
      await controller.setObjects([
        point.copyWith(documentId: 'identified-point'),
        point,
      ]);
      final key = GlobalKey<MathCanvas3DState>();
      final callbackSelections = <Object3D?>[];
      var reorderOnSelection = true;
      controller.addListener(() {
        if (reorderOnSelection && controller.selectedPoint != null) {
          reorderOnSelection = false;
          final objects = controller.objects;
          unawaited(controller.setObjects([objects[1], objects[0]]));
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      await tester.pump();

      expect(controller.selectedPointIndexIn(controller.objects), 0);
      expect(callbackSelections, hasLength(1));
      expect(callbackSelections.single?.documentId, isEmpty);
      controller.dispose();
    },
  );

  testWidgets(
    '3D selection callback is skipped after same-ID geometry replacement',
    (tester) async {
      final controller = MathCanvas3DController();
      await controller.setObjects([Object3D.point(Point3D.origin)]);
      final key = GlobalKey<MathCanvas3DState>();
      final callbackSelections = <Object3D?>[];
      var replaceOnSelection = true;
      controller.addListener(() {
        if (replaceOnSelection && controller.selectedPoint != null) {
          replaceOnSelection = false;
          key.currentState!.documentPointAttachments;
          final objects = controller.objects;
          final selectedIndex = controller.selectedPointIndexIn(objects)!;
          final selected = objects[selectedIndex];
          unawaited(
            controller.setObjects([
              for (var index = 0; index < objects.length; index++)
                if (index == selectedIndex)
                  selected.copyWith(point: const Point3D(3, 0, 0))
                else
                  objects[index],
            ]),
          );
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      await tester.pump();

      expect(controller.selectedPoint?.point, const Point3D(3, 0, 0));
      expect(callbackSelections, isEmpty);
      controller.dispose();
    },
  );

  testWidgets('3D selection callback follows duplicate ID through reordering', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final point = Object3D.point(Point3D.origin);
    await controller.setObjects([point, point]);
    final key = GlobalKey<MathCanvas3DState>();
    final callbackSelections = <Object3D?>[];
    var reconcileOnSelection = true;
    controller.addListener(() {
      if (reconcileOnSelection && controller.selectedPoint != null) {
        reconcileOnSelection = false;
        key.currentState!.documentPointAttachments;
        unawaited(controller.setObjects(controller.objects.reversed.toList()));
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onSelectionChanged: callbackSelections.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    await tester.pump();

    expect(controller.selectedPointIndexIn(controller.objects), 0);
    expect(callbackSelections, hasLength(1));
    expect(
      callbackSelections.single?.documentId,
      controller.selectedPoint?.documentId,
    );
    controller.dispose();
  });

  testWidgets(
    '3D selection callback follows selection reordered before ID assignment',
    (tester) async {
      final controller = MathCanvas3DController();
      final point = Object3D.point(Point3D.origin);
      await controller.setObjects([
        point.copyWith(documentId: 'identified-point'),
        point,
      ]);
      final key = GlobalKey<MathCanvas3DState>();
      final callbackSelections = <Object3D?>[];
      var reconcileOnSelection = true;
      controller.addListener(() {
        if (reconcileOnSelection && controller.selectedPoint != null) {
          reconcileOnSelection = false;
          unawaited(
            controller.setObjects(controller.objects.reversed.toList()),
          );
          key.currentState!.documentPointAttachments;
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      await tester.pump();

      expect(controller.selectedPointIndexIn(controller.objects), 0);
      expect(callbackSelections, hasLength(1));
      expect(
        callbackSelections.single?.documentId,
        controller.selectedPoint?.documentId,
      );
      controller.dispose();
    },
  );

  testWidgets(
    '3D selection callback is skipped after generated ID becomes ambiguous',
    (tester) async {
      final controller = MathCanvas3DController();
      await controller.setObjects([Object3D.point(Point3D.origin)]);
      final key = GlobalKey<MathCanvas3DState>();
      final callbackSelections = <Object3D?>[];
      var replaceOnSelection = true;
      controller.addListener(() {
        if (replaceOnSelection && controller.selectedPoint != null) {
          replaceOnSelection = false;
          key.currentState!.documentPointAttachments;
          final objects = controller.objects;
          final selected = controller.selectedPoint!;
          unawaited(
            controller.setObjects([
              Object3D.point(const Point3D(4, 0, 0))
                  .copyWith(documentId: selected.documentId),
              ...objects,
            ]),
          );
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      await tester.pump();

      expect(callbackSelections, isEmpty);
      controller.dispose();
    },
  );

  testWidgets(
    '3D stale selection callback is skipped after listener mutation',
    (tester) async {
      final controller = MathCanvas3DController();
      await controller.setObjects([Object3D.point(Point3D.origin)]);
      final key = GlobalKey<MathCanvas3DState>();
      var clearOnSelection = true;
      final callbackSelections = <Object3D?>[];
      controller.addListener(() {
        if (clearOnSelection && controller.selectedPoint != null) {
          clearOnSelection = false;
          unawaited(controller.setObjects(const []));
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSelectionChanged: callbackSelections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      await tester.pump();
      expect(controller.objects, isEmpty);
      expect(key.currentState!.objects, isEmpty);
      expect(controller.selectedPoint, isNull);
      expect(callbackSelections, [null]);
      expect(tester.takeException(), isNull);
      controller.dispose();
    },
  );

  testWidgets('3D invalid legacy geometry changes preserve the scene', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final original = Object3D.point(Point3D.origin)
        .copyWith(formulaRowId: 'row');
    await controller.setObjects([original]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    key.currentState!.setSurface(
      vertices: const [Point3D.origin],
      indices: const [0],
    );
    expect(key.currentState!.objects, hasLength(1));
    expect(controller.objects, hasLength(1));

    key.currentState!.replaceFormulaObjects([
      Object3D.surface(vertices: const [Point3D.origin], indices: const [0]),
    ]);
    expect(key.currentState!.objects.single.formulaRowId, 'row');
    expect(controller.objects.single.formulaRowId, 'row');
    controller.dispose();
  });

  testWidgets('uncontrolled 3D state keeps legacy replacement behavior', (
    tester,
  ) async {
    final point = Object3D.point(Point3D.origin);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, initialObjects: [point]),
        ),
      ),
    );
    await tester.pump();
    final invalidMesh = Object3D.surface(
      vertices: const [Point3D.origin],
      indices: const [2],
    );
    key.currentState!.setObjects([invalidMesh]);
    expect(key.currentState!.objects.single.indices, [2]);

    key.currentState!.setSurface(vertices: const [], indices: const []);
    expect(key.currentState!.objects.last.type, Object3DType.surface);
    key.currentState!.replaceFormulaObjects([Object3D.curve(points: const [])]);
    expect(key.currentState!.objects.last.type, Object3DType.curve);

    key.currentState!.setObjects([Object3D.plane()]);
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedObject?.type, Object3DType.plane);
    key.currentState!.updateSelectedObjectStyle(
      color: 0xFF00FF00,
      edgeWidth: double.infinity,
    );
    expect(key.currentState!.selectedObject?.color, 0xFF00FF00);
    expect(key.currentState!.selectedObject?.edgeWidth, maxSolidEdgeWidth);
  });

  testWidgets('uncontrolled 3D state rejects invalid initial geometry', (
    tester,
  ) async {
    final invalidMesh = Object3D.surface(
      vertices: const [Point3D.origin],
      indices: const [2],
    );
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, initialObjects: [invalidMesh]),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.objects, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3D deferred view writes settle when callbacks throw', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    var throwFromViewportCallback = false;
    var requestWrites = false;
    Future<MathCanvasResult<void>>? cameraWrite;
    Future<MathCanvasResult<void>>? projectionWrite;
    Object? cameraFailure;
    Object? projectionFailure;
    late StateSetter rebuildHost;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (requestWrites) {
              requestWrites = false;
              cameraWrite = controller
                  .setCamera(const Camera3D(distance: 20))
                  .then(
                    (result) => result,
                    onError: (Object error, StackTrace _) {
                      cameraFailure = error;
                      return const MathCanvasResult.failure(
                        MathCanvasError(
                          MathCanvasErrorCategory.invalidInput,
                          'viewport callback failed',
                        ),
                      );
                    },
                  );
              projectionWrite = controller
                  .setProjectionType(ProjectionType.perspective)
                  .then(
                    (result) => result,
                    onError: (Object error, StackTrace _) {
                      projectionFailure = error;
                      return const MathCanvasResult.failure(
                        MathCanvasError(
                          MathCanvasErrorCategory.invalidInput,
                          'viewport callback failed',
                        ),
                      );
                    },
                  );
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(
                controller: controller,
                onViewportChange: () {
                  if (throwFromViewportCallback) {
                    throw StateError('viewport callback failed');
                  }
                },
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    throwFromViewportCallback = true;
    requestWrites = true;
    rebuildHost(() {});
    await tester.pump();

    expect((await cameraWrite!).error?.message, 'viewport callback failed');
    expect((await projectionWrite!).error?.message, 'viewport callback failed');
    expect(cameraFailure, isA<StateError>());
    expect(projectionFailure, isA<StateError>());
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D older reentrant view failures preserve newer writes', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setCamera(const Camera3D(distance: 12));
    var reenterCamera = false;
    var reenterProjection = false;
    Future<MathCanvasResult<void>>? nestedCamera;
    Future<MathCanvasResult<void>>? nestedProjection;
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onViewportChange: () {
              if (reenterCamera) {
                reenterCamera = false;
                nestedCamera = controller.setCamera(
                  const Camera3D(distance: 30),
                );
                throw StateError('older camera callback failed');
              }
              if (reenterProjection) {
                reenterProjection = false;
                nestedProjection = controller.setProjectionType(
                  ProjectionType.parallel,
                );
                throw StateError('older projection callback failed');
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();

    reenterCamera = true;
    await expectLater(
      controller.setCamera(const Camera3D(distance: 20)),
      throwsA(isA<StateError>()),
    );
    expect((await nestedCamera!).isSuccess, isTrue);
    expect(controller.camera.distance, 30);
    expect(key.currentState!.camera.distance, 30);

    reenterProjection = true;
    await expectLater(
      controller.setProjectionType(ProjectionType.perspective),
      throwsA(isA<StateError>()),
    );
    expect((await nestedProjection!).isSuccess, isTrue);
    expect(controller.projectionType, ProjectionType.parallel);
    expect(key.currentState!.projectionType, ProjectionType.parallel);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D synchronous reentrant identical view writes share errors', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setCamera(const Camera3D(distance: 12));
    final key = GlobalKey<MathCanvas3DState>();
    var reenterCamera = false;
    var reenterProjection = false;
    Future<MathCanvasResult<void>>? nestedCamera;
    Future<MathCanvasResult<void>>? nestedProjection;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onViewportChange: () {
              if (reenterCamera) {
                reenterCamera = false;
                nestedCamera = controller.setCamera(controller.camera);
                throw StateError('synchronous camera callback failed');
              }
              if (reenterProjection) {
                reenterProjection = false;
                nestedProjection = controller.setProjectionType(
                  controller.projectionType,
                );
                throw StateError('synchronous projection callback failed');
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();

    reenterCamera = true;
    await expectLater(
      controller.setCamera(const Camera3D(distance: 20)),
      throwsA(isA<StateError>()),
    );
    await expectLater(nestedCamera!, throwsA(isA<StateError>()));
    expect(controller.camera.distance, 12);
    expect(key.currentState!.camera.distance, 12);

    reenterProjection = true;
    await expectLater(
      controller.setProjectionType(ProjectionType.perspective),
      throwsA(isA<StateError>()),
    );
    await expectLater(nestedProjection!, throwsA(isA<StateError>()));
    expect(controller.projectionType, ProjectionType.parallel);
    expect(key.currentState!.projectionType, ProjectionType.parallel);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D superseded deferred view writes restore committed values', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setCamera(const Camera3D(distance: 12));
    await controller.setProjectionType(ProjectionType.perspective);
    var requestWritesAndDetach = false;
    var detached = false;
    Future<MathCanvasResult<void>>? firstCameraWrite;
    Future<MathCanvasResult<void>>? latestCameraWrite;
    Future<MathCanvasResult<void>>? firstProjectionWrite;
    Future<MathCanvasResult<void>>? latestProjectionWrite;
    late StateSetter rebuildHost;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (requestWritesAndDetach) {
              requestWritesAndDetach = false;
              detached = true;
              firstCameraWrite = controller.setCamera(
                const Camera3D(distance: 20),
              );
              latestCameraWrite = controller.setCamera(
                const Camera3D(distance: 30),
              );
              firstProjectionWrite = controller.setProjectionType(
                ProjectionType.parallel,
              );
              latestProjectionWrite = controller.setProjectionType(
                ProjectionType.perspective,
              );
            }
            return detached
                ? const SizedBox.shrink()
                : SizedBox(
                    width: 500,
                    height: 400,
                    child: MathCanvas3D(controller: controller),
                  );
          },
        ),
      ),
    );
    await tester.pump();
    requestWritesAndDetach = true;
    rebuildHost(() {});
    await tester.pump();

    expect(
      (await latestCameraWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect(
      (await latestProjectionWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    await firstCameraWrite;
    await firstProjectionWrite;
    expect(controller.camera.distance, 12);
    expect(controller.projectionType, ProjectionType.perspective);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D identical deferred view writes share failure result', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setCamera(const Camera3D(distance: 12));
    var removeCanvas = false;
    var queueWrites = false;
    late StateSetter rebuildHost;
    Future<MathCanvasResult<void>>? firstCameraWrite;
    Future<MathCanvasResult<void>>? duplicateCameraWrite;
    Future<MathCanvasResult<void>>? firstProjectionWrite;
    Future<MathCanvasResult<void>>? duplicateProjectionWrite;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (queueWrites) {
              queueWrites = false;
              removeCanvas = true;
              firstCameraWrite = controller.setCamera(
                const Camera3D(distance: 0.2),
              );
              duplicateCameraWrite = controller.setCamera(
                const Camera3D(distance: 0.2),
              );
              firstProjectionWrite = controller.setProjectionType(
                ProjectionType.perspective,
              );
              duplicateProjectionWrite = controller.setProjectionType(
                ProjectionType.perspective,
              );
            }
            return removeCanvas
                ? const SizedBox.shrink()
                : SizedBox(
                    width: 500,
                    height: 400,
                    child: MathCanvas3D(controller: controller),
                  );
          },
        ),
      ),
    );
    await tester.pump();
    queueWrites = true;
    rebuildHost(() {});
    await tester.pump();

    expect(
      (await firstCameraWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect(
      (await duplicateCameraWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect(
      (await firstProjectionWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect(
      (await duplicateProjectionWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect(controller.camera.distance, 12);
    expect(controller.projectionType, ProjectionType.parallel);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D superseded pending view writes do not capture newer calls', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setCamera(const Camera3D(distance: 12));
    var issueWrites = false;
    late StateSetter rebuildHost;
    Future<MathCanvasResult<void>>? staleCameraWrite;
    Future<MathCanvasResult<void>>? latestCameraWrite;
    Future<MathCanvasResult<void>>? staleProjectionWrite;
    Future<MathCanvasResult<void>>? latestProjectionWrite;
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (issueWrites) {
              issueWrites = false;
              staleCameraWrite = controller.setCamera(
                const Camera3D(distance: 20),
              );
              controller.adoptCamera(
                const Camera3D(distance: 30),
                source: MathCanvasChangeSource.host,
              );
              latestCameraWrite = controller.setCamera(
                const Camera3D(distance: 20),
              );
              staleProjectionWrite = controller.setProjectionType(
                ProjectionType.perspective,
              );
              controller.adoptProjectionType(
                ProjectionType.parallel,
                source: MathCanvasChangeSource.host,
              );
              latestProjectionWrite = controller.setProjectionType(
                ProjectionType.perspective,
              );
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(key: key, controller: controller),
            );
          },
        ),
      ),
    );
    await tester.pump();
    issueWrites = true;
    rebuildHost(() {});
    await tester.pump();

    expect((await staleCameraWrite!).isSuccess, isTrue);
    expect((await latestCameraWrite!).isSuccess, isTrue);
    expect((await staleProjectionWrite!).isSuccess, isTrue);
    expect((await latestProjectionWrite!).isSuccess, isTrue);
    expect(controller.camera.distance, 20);
    expect(controller.projectionType, ProjectionType.perspective);
    expect(key.currentState?.camera.distance, 20);
    expect(key.currentState?.projectionType, ProjectionType.perspective);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D replacement canvas ignores rejected deferred view writes', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setCamera(const Camera3D(distance: 12));
    await controller.setProjectionType(ProjectionType.perspective);
    await controller.setObjects([Object3D.point(Point3D.origin)]);
    var replaceCanvas = false;
    var triggerWrites = false;
    late StateSetter rebuildHost;
    Future<MathCanvasResult<void>>? cameraWrite;
    Future<MathCanvasResult<void>>? projectionWrite;
    final firstKey = GlobalKey<MathCanvas3DState>();
    final secondKey = GlobalKey<MathCanvas3DState>();

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (triggerWrites) {
              triggerWrites = false;
              cameraWrite = controller.setCamera(const Camera3D(distance: 30));
              projectionWrite = controller.setProjectionType(
                ProjectionType.parallel,
              );
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(
                key: replaceCanvas ? secondKey : firstKey,
                controller: controller,
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(controller.selectedPoint?.point, Point3D.origin);
    replaceCanvas = true;
    triggerWrites = true;
    rebuildHost(() {});
    await tester.pump();
    await tester.pump();

    expect(
      (await cameraWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect(
      (await projectionWrite!).error?.category,
      MathCanvasErrorCategory.notReady,
    );
    expect(secondKey.currentState!.camera.distance, 12);
    expect(secondKey.currentState!.projectionType, ProjectionType.perspective);
    expect(secondKey.currentState!.selectedPoint?.point, Point3D.origin);
    secondKey.currentState!.resetView();
    expect(secondKey.currentState!.camera.distance, 12);
    expect(controller.camera.distance, 12);
    expect(controller.projectionType, ProjectionType.perspective);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D controller swap adopts camera without build callbacks', (
    tester,
  ) async {
    final original = MathCanvas3DController();
    final replacement = MathCanvas3DController();
    await original.setCamera(const Camera3D(distance: 12));
    await replacement.setCamera(const Camera3D(distance: 24));
    final key = GlobalKey<MathCanvas3DState>();
    var viewportChanges = 0;
    Widget canvas(MathCanvas3DController controller) => MaterialApp(
      home: SizedBox(
        width: 500,
        height: 400,
        child: MathCanvas3D(
          key: key,
          controller: controller,
          onViewportChange: () => viewportChanges++,
        ),
      ),
    );

    await tester.pumpWidget(canvas(original));
    await tester.pump();
    await tester.pumpWidget(canvas(replacement));
    await tester.pump();
    expect(viewportChanges, 0);
    expect(key.currentState!.camera.distance, replacement.camera.distance);
    original.dispose();
    replacement.dispose();
  });

  testWidgets('2D controller retains initial data and updates the canvas', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    String? reportedError;
    expect((await controller.setExpression('x^2')).isSuccess, isTrue);
    expect((await controller.setExpression('x +')).error?.field, 'expression');
    expect(controller.expression, 'x^2');
    expect((await controller.setViewport(-8, -4, 8, 4)).isSuccess, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: controller,
            onError: (message) => reportedError = message,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.curvePoints, isNotEmpty);
    final segments = key.currentState!.curveSegments;
    expect(() => segments.clear(), throwsUnsupportedError);
    expect(() => segments.first.clear(), throwsUnsupportedError);
    expect(() => segments.first.first['y'] = 999, throwsUnsupportedError);
    expect(controller.viewport?.requestedYMin, -4);
    expect(
      controller.viewport?.visibleYMin,
      key.currentState!.visibleBounds.$2,
    );
    expect(controller.viewport?.visibleYMin, isNot(-4));
    expect(controller.lastChange?.source, MathCanvasChangeSource.host);

    final failed = await controller.setExpression('x +');
    expect(failed.error?.category, MathCanvasErrorCategory.invalidInput);
    expect(reportedError, isNotEmpty);
    expect(controller.lastError?.field, 'expression');
    expect(controller.expression, 'x^2');
    expect(key.currentState!.curvePoints, isNotEmpty);

    expect((await controller.setExpression('2*x')).isSuccess, isTrue);
    expect(controller.expression, '2*x');
    expect(key.currentState!.curvePoints, isNotEmpty);
    key.currentState!.zoomIn();
    expect(controller.lastChange?.source, MathCanvasChangeSource.user);
    expect((await controller.resetView()).isSuccess, isTrue);
    expect(controller.viewport?.requestedXMin, -10);
    expect(controller.lastChange?.source, MathCanvasChangeSource.host);

    final replacement = MathCanvasController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: key, controller: replacement),
        ),
      ),
    );
    await tester.pump();
    expect(replacement.expression, '2*x');
    expect(key.currentState!.curvePoints, isNotEmpty);

    var requestedNestedUpdate = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: replacement,
            onCoordinateUpdate: (_) {
              if (!requestedNestedUpdate) {
                requestedNestedUpdate = true;
                replacement.setExpression('3*x');
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await replacement.setExpression('4*x');
    expect(replacement.expression, '3*x');
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - 3 * point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    await key.currentState!.setFormulas(const []);
    expect(replacement.expression, isNull);
    replacement.dispose();
    controller.dispose();
  });

  testWidgets('3D controller snapshots objects and releases its binding', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final point = Object3D.point(Point3D(1, 2, 3));
    expect((await controller.setObjects([point])).isSuccess, isTrue);
    expect(() => controller.objects.clear(), throwsUnsupportedError);

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(controller.objects.single.point, point.point);

    final vertices = [
      Point3D(1, 2, 3),
      const Point3D(4, 5, 6),
      const Point3D(7, 8, 9),
    ];
    final surface = Object3D.surface(
      vertices: vertices,
      indices: const [0, 1, 2],
    );
    expect((await controller.setObjects([surface])).isSuccess, isTrue);
    vertices.add(Point3D(4, 5, 6));
    expect(controller.objects.single.vertices, hasLength(3));
    expect(key.currentState!.objects.single.vertices, hasLength(3));
    expect((await controller.setObjects([surface])).isSuccess, isTrue);
    expect(controller.objects.single.vertices, [
      Point3D(1, 2, 3),
      Point3D(4, 5, 6),
      Point3D(7, 8, 9),
      Point3D(4, 5, 6),
    ]);
    expect(key.currentState!.objects.single.vertices, [
      Point3D(1, 2, 3),
      Point3D(4, 5, 6),
      Point3D(7, 8, 9),
      Point3D(4, 5, 6),
    ]);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    expect((await controller.setObjects(const [])).isSuccess, isTrue);
    controller.dispose();
    expect(
      (await controller.setObjects(const [])).error?.category,
      MathCanvasErrorCategory.disposed,
    );
  });

  test(
    'controller enforces one attachment and de-duplicates equal writes',
    () async {
      final controller = MathCanvasController();
      final first = Object();
      final second = Object();
      final error = controller.attach(
        first,
        (_, _) async => const MathCanvasResult.success(null),
      );
      expect(error, isNull);
      expect(
        controller
            .attach(
              second,
              (_, _) async => const MathCanvasResult.success(null),
            )
            ?.category,
        MathCanvasErrorCategory.alreadyAttached,
      );
      var notifications = 0;
      controller.addListener(() => notifications++);
      await controller.setExpression('x');
      await controller.setExpression('x');
      expect(notifications, 1);
      controller.detach(first);
      controller.dispose();
    },
  );

  testWidgets('3D controller swaps preserve state and allow explicit clear', (
    tester,
  ) async {
    final first = MathCanvas3DController();
    final replacement = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final point = Object3D.point(Point3D(1, 2, 3));
    await first.setObjects([point]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: first),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: replacement),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.objects.single.point, point.point);
    expect(replacement.objects.single.point, point.point);

    await replacement.setObjects(const []);
    expect(key.currentState!.objects, isEmpty);
    await tester.pump();
    first.dispose();
    replacement.dispose();
  });

  testWidgets('3D replacement wins over post-frame relationship reads', (
    tester,
  ) async {
    final oldController = MathCanvas3DController();
    final replacement = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final oldPoint = Object3D.point(Point3D(1, 0, 0));
    final newPoint = Object3D.point(Point3D(4, 0, 0));
    await oldController.setObjects([oldPoint]);
    await replacement.setObjects([newPoint]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: oldController),
        ),
      ),
    );
    await tester.pump();
    var relationshipsRead = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      key.currentState!.documentPointAttachments;
      relationshipsRead = true;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: replacement),
        ),
      ),
    );
    await tester.pump();
    expect(relationshipsRead, isTrue);
    expect(key.currentState!.objects.single.point, newPoint.point);
    expect(replacement.objects.single.point, newPoint.point);
    oldController.dispose();
    replacement.dispose();
  });

  testWidgets('same controller rebinds after a keyed canvas replacement', (
    tester,
  ) async {
    final controller2D = MathCanvasController();
    final controller3D = MathCanvas3DController();
    await controller2D.setExpression('x');
    await controller3D.setObjects([Object3D.point(Point3D(3, 0, 0))]);
    final key2D = GlobalKey<MathCanvasState>();
    final key3D = GlobalKey<MathCanvas3DState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: ValueKey('first-2d'),
                controller: controller2D,
              ),
            ),
            SizedBox(
              height: 200,
              child: MathCanvas3D(
                key: ValueKey('first-3d'),
                controller: controller3D,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(key: key2D, controller: controller2D),
            ),
            SizedBox(
              height: 200,
              child: MathCanvas3D(key: key3D, controller: controller3D),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(key2D.currentState!.curvePoints, isNotEmpty);
    expect(key3D.currentState!.objects.single.point, const Point3D(3, 0, 0));
    expect((await controller2D.setExpression('2*x')).isSuccess, isTrue);
    expect(key2D.currentState!.curvePoints, isNotEmpty);
    controller2D.dispose();
    controller3D.dispose();
  });

  testWidgets(
    'new controller reads an expression plotted during initialization',
    (tester) async {
      final first = MathCanvasController();
      final replacement = MathCanvasController();
      await first.setExpression('x');
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas(key: key, controller: first),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas(key: key, controller: replacement),
          ),
        ),
      );
      await tester.pump();
      expect(replacement.expression, 'x');
      final result = await replacement.setExpression(null);
      expect(result.isSuccess, isTrue);
      expect(key.currentState!.curvePoints, isEmpty);
      first.dispose();
      replacement.dispose();
    },
  );

  testWidgets('2D controller replacement publishes seeded initialization', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas(key: key)),
      ),
    );
    await tester.pump();
    await key.currentState!.setExpression('x', null);
    final controller = MathCanvasController();
    var events = 0;
    controller.addListener(() => events++);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(controller.expression, 'x');
    expect(
      controller.lastChange?.source,
      MathCanvasChangeSource.initialization,
    );
    expect(events, 1);
    controller.dispose();
  });

  testWidgets('2D delayed controller transfer ignores stale initial input', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    final destination = GlobalKey<MathCanvasState>();
    final source = GlobalKey<MathCanvasState>();
    var errors = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: destination,
                initialExpression: 'y',
                onError: (_) => errors++,
              ),
            ),
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: source,
                controller: controller,
                initialExpression: 'x',
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await destination.currentState!.setExpression('x', null);
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: destination,
                controller: controller,
                initialExpression: 'y',
                onError: (_) => errors++,
              ),
            ),
            SizedBox(height: 200, child: MathCanvas(key: source)),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(errors, 0);
    expect(controller.lastError, isNull);
    expect(
      destination.currentState!.curvePoints.every(
        (point) => (point['y']! - point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.dispose();
  });

  testWidgets('2D conflict callback host writes are not replayed over', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    final sourceKey = GlobalKey<MathCanvasState>();
    final destinationKey = GlobalKey<MathCanvasState>();
    var coordinateUpdates = 0;
    var suppliedCorrection = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(key: sourceKey, controller: controller),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: destinationKey,
                controller: controller,
                initialExpression: 'y',
                onCoordinateUpdate: (_) => coordinateUpdates++,
                onError: (_) {
                  suppliedCorrection = true;
                  unawaited(
                    destinationKey.currentState!.setFormulas([
                      FormulaEntry(
                        rawExpression: 'x^2',
                        parsed: MathExpression.fromInput('x^2'),
                      ),
                      FormulaEntry(
                        rawExpression: 'sin(x)',
                        parsed: MathExpression.fromInput('sin(x)'),
                      ),
                    ]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(suppliedCorrection, isTrue);
    expect(destinationKey.currentState!.curvePoints, isNotEmpty);
    expect(coordinateUpdates, 1);
    expect(controller.expression, isNull);
    controller.dispose();
  });

  testWidgets('empty controller rebind does not emit coordinate updates', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression(null);
    var coordinateUpdates = 0;
    Widget canvas(String key) => SizedBox(
      width: 500,
      height: 400,
      child: MathCanvas(
        key: ValueKey(key),
        controller: controller,
        onCoordinateUpdate: (_) => coordinateUpdates++,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas('first')));
    await tester.pump();
    await tester.pumpWidget(MaterialApp(home: canvas('replacement')));
    await tester.pump();
    await tester.pump();
    expect(coordinateUpdates, 0);
    controller.dispose();
  });

  testWidgets('empty controller adoption clears the deferred sync flag', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression(null);
    final key = GlobalKey<MathCanvasState>();
    var coordinateUpdates = 0;
    Widget canvas({MathCanvasController? controller}) => SizedBox(
      width: 500,
      height: 400,
      child: MathCanvas(
        key: key,
        controller: controller,
        onCoordinateUpdate: (_) => coordinateUpdates++,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas()));
    await tester.pump();
    await tester.pumpWidget(MaterialApp(home: canvas(controller: controller)));
    await tester.pump();
    final result = await controller.setExpression(null);
    expect(result.isSuccess, isTrue);
    expect(coordinateUpdates, 0);
    controller.dispose();
  });

  testWidgets('rebind retries a valid initial expression after invalid seed', (
    tester,
  ) async {
    final controller = MathCanvasController();
    var coordinateUpdates = 0;
    var shouldThrow = false;
    var ready = false;
    final replacementState = GlobalKey<MathCanvasState>();
    final previousErrorHandler = FlutterError.onError;
    FlutterError.onError = (_) {};
    addTearDown(() => FlutterError.onError = previousErrorHandler);
    List<Map<String, double>>? samples;
    Widget canvas(String key, String expression) => SizedBox(
      width: 500,
      height: 400,
      child: MathCanvas(
        key: key == 'replacement' ? replacementState : ValueKey(key),
        controller: controller,
        initialExpression: expression,
        onReady: () => ready = true,
        onError: (_) {},
        onCoordinateUpdate: (points) {
          coordinateUpdates++;
          if (shouldThrow) throw StateError('replay callback failed');
          samples = points;
        },
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas('first', 'invalid(')));
    await tester.pump();
    ready = false;
    shouldThrow = true;
    await tester.pumpWidget(MaterialApp(home: canvas('replacement', 'x')));
    await tester.pump();
    await tester.pump();
    expect(controller.expression, 'x');
    expect(ready, isTrue);
    expect(
      controller.lastChange?.source,
      MathCanvasChangeSource.initialization,
    );
    expect(controller.lastChange?.value, 'x');
    expect(coordinateUpdates, greaterThan(0));
    expect(controller.lastError?.field, 'onCoordinateUpdate');
    expect(replacementState.currentState!.curvePoints, isNotEmpty);
    expect(samples, isNull);
    expect(
      replacementState.currentState!.curvePoints.every(
        (point) => (point['y']! - point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.dispose();
  });

  testWidgets('2D initial error callback is deferred outside build', (
    tester,
  ) async {
    final controller = MathCanvasController();
    var errors = 0;
    late StateSetter rebuildHost;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas(
                controller: controller,
                initialExpression: 'invalid(',
                onError: (_) {
                  errors++;
                  rebuildHost(() {});
                },
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(errors, 1);
    controller.dispose();
  });

  testWidgets('invalid legacy formula is not replayed by a controller', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final firstKey = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: firstKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await firstKey.currentState!.setFormulas([
      const FormulaEntry(rawExpression: 'invalid('),
    ]);
    expect(controller.expression, isNull);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));

    final secondKey = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: secondKey),
        ),
      ),
    );
    await tester.pump();
    await secondKey.currentState!.setExpression('x', null);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: secondKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(controller.expression, isNull);
    expect(secondKey.currentState!.curvePoints, isEmpty);
    controller.dispose();
  });

  testWidgets('rebind preserves clear writes for multi-formula state', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final canvasKey = GlobalKey<MathCanvasState>();
    final blockerKey = GlobalKey<MathCanvasState>();
    var coordinateUpdates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: canvasKey,
                onCoordinateUpdate: (_) => coordinateUpdates++,
              ),
            ),
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: blockerKey,
                controller: controller,
                initialExpression: 'invalid(',
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await canvasKey.currentState!.setFormulas([
      FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
      FormulaEntry(
        rawExpression: '2*x',
        parsed: MathExpression.fromInput('2*x'),
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: canvasKey,
                controller: controller,
                onCoordinateUpdate: (_) => coordinateUpdates++,
              ),
            ),
            SizedBox(height: 200, child: MathCanvas(key: blockerKey)),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(controller.expression, isNull);
    final beforeClear = coordinateUpdates;
    await controller.setExpression(null);
    expect(canvasKey.currentState!.curvePoints, isEmpty);
    expect(coordinateUpdates, greaterThan(beforeClear));
    controller.dispose();
  });

  testWidgets('rebind preserves hidden formula equal-write behavior', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final canvasKey = GlobalKey<MathCanvasState>();
    final blockerKey = GlobalKey<MathCanvasState>();
    var coordinateUpdates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: canvasKey,
                onCoordinateUpdate: (_) => coordinateUpdates++,
              ),
            ),
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: blockerKey,
                controller: controller,
                initialExpression: 'invalid(',
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await canvasKey.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        visible: false,
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 200,
              child: MathCanvas(
                key: canvasKey,
                controller: controller,
                onCoordinateUpdate: (_) => coordinateUpdates++,
              ),
            ),
            SizedBox(height: 200, child: MathCanvas(key: blockerKey)),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    final beforeWrite = coordinateUpdates;
    expect(controller.expression, 'x');
    expect((await controller.setExpression('x')).isSuccess, isTrue);
    expect(coordinateUpdates, greaterThan(beforeWrite));
    expect(canvasKey.currentState!.curvePoints, isNotEmpty);
    controller.dispose();
  });

  testWidgets('invalid keyed rebind reports its error only once', (
    tester,
  ) async {
    final controller = MathCanvasController();
    var errors = 0;
    Widget canvas(String key) => SizedBox(
      width: 500,
      height: 400,
      child: MathCanvas(
        key: ValueKey(key),
        controller: controller,
        initialExpression: 'invalid(',
        onError: (_) => errors++,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas('first')));
    await tester.pump();
    final firstErrors = errors;
    await tester.pumpWidget(MaterialApp(home: canvas('replacement')));
    await tester.pump();
    expect(errors - firstErrors, 1);
    controller.dispose();
  });

  testWidgets(
    'invalid controller retry completes readiness after viewport replay',
    (tester) async {
      final controller = MathCanvasController();
      await controller.setViewport(-8, -4, 8, 4);
      var readyCount = 0;
      var errors = 0;
      Widget canvas(String key) => SizedBox(
        width: 500,
        height: 400,
        child: MathCanvas(
          key: ValueKey(key),
          controller: controller,
          initialExpression: 'invalid(',
          onReady: () => readyCount++,
          onError: (_) => errors++,
        ),
      );
      await tester.pumpWidget(MaterialApp(home: canvas('first')));
      await tester.pump();
      await tester.pump();
      readyCount = 0;
      final errorsBeforeReplacement = errors;
      await tester.pumpWidget(MaterialApp(home: canvas('replacement')));
      await tester.pump();
      await tester.pump();
      expect(readyCount, 1);
      expect(errors, greaterThan(errorsBeforeReplacement));
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      controller.dispose();
    },
  );

  testWidgets('conflicting retry with throwing onError still completes setup', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setViewport(-8, -4, 8, 4);
    await controller.setExpression('x');
    var ready = false;
    final previousErrorHandler = FlutterError.onError;
    FlutterError.onError = (_) {};
    addTearDown(() => FlutterError.onError = previousErrorHandler);
    Widget canvas(String key, String expression) => SizedBox(
      width: 500,
      height: 400,
      child: MathCanvas(
        key: ValueKey(key),
        controller: controller,
        initialExpression: expression,
        onReady: () => ready = true,
        onError: (_) => throw StateError('error callback'),
      ),
    );
    await tester.pumpWidget(MaterialApp(home: canvas('first', 'x')));
    await tester.pump();
    ready = false;
    await tester.pumpWidget(MaterialApp(home: canvas('replacement', '2*x')));
    await tester.pump();
    await tester.pump();
    expect(ready, isTrue);
    expect(controller.expression, 'x');
    expect(find.byType(MathCanvas), findsOneWidget);
    controller.dispose();
  });

  testWidgets('2D newer writes supersede a deferred controller swap', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas(key: key)),
      ),
    );
    var requested = false;
    Future<MathCanvasResult<void>>? write;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              width: 500,
              height: 300,
              child: MathCanvas(key: key, controller: controller),
            ),
            Builder(
              builder: (_) {
                if (!requested) {
                  requested = true;
                  write = controller.setExpression('y');
                }
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect((await write!).isSuccess, isTrue);
    expect(controller.expression, 'y');
    controller.dispose();
  });

  testWidgets('3D newer writes supersede a deferred controller swap', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setObjects([Object3D.point(Point3D(1, 0, 0))]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas3D(key: key)),
      ),
    );
    var requested = false;
    Future<MathCanvasResult<void>>? write;
    final latest = Object3D.point(Point3D(2, 0, 0));
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              width: 500,
              height: 300,
              child: MathCanvas3D(key: key, controller: controller),
            ),
            Builder(
              builder: (_) {
                if (!requested) {
                  requested = true;
                  write = controller.setObjects([latest]);
                }
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect((await write!).isSuccess, isTrue);
    expect(controller.objects.single.point, latest.point);
    controller.dispose();
  });

  testWidgets('2D equal writes still adopt a deferred controller value', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    final key = GlobalKey<MathCanvasState>();
    var plottedPoints = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            onCoordinateUpdate: (points) {
              plottedPoints = points.length;
            },
          ),
        ),
      ),
    );
    var requested = false;
    Future<MathCanvasResult<void>>? write;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              width: 500,
              height: 300,
              child: MathCanvas(
                key: key,
                controller: controller,
                onCoordinateUpdate: (points) => plottedPoints = points.length,
              ),
            ),
            Builder(
              builder: (_) {
                if (!requested) {
                  requested = true;
                  write = controller.setExpression('x');
                }
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect((await write!).isSuccess, isTrue);
    expect(plottedPoints, greaterThan(0));
    controller.dispose();
  });

  testWidgets('3D equal writes still adopt a deferred controller scene', (
    tester,
  ) async {
    final initial = Object3D.point(Point3D(1, 0, 0));
    final controller = MathCanvas3DController();
    await controller.setObjects([initial]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas3D(key: key)),
      ),
    );
    var requested = false;
    Future<MathCanvasResult<void>>? write;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              width: 500,
              height: 300,
              child: MathCanvas3D(key: key, controller: controller),
            ),
            Builder(
              builder: (_) {
                if (!requested) {
                  requested = true;
                  write = controller.setObjects([initial]);
                }
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect((await write!).isSuccess, isTrue);
    expect(key.currentState!.objects.single.point, initial.point);
    controller.dispose();
  });

  testWidgets('clearing through a controller removes multiple formulas', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    await controller.setExpression('x');
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    FormulaEntry formula(String expression) => FormulaEntry(
      rawExpression: expression,
      parsed: MathExpression.fromInput(expression),
    );
    await key.currentState!.setFormulas([formula('x'), formula('2*x')]);
    expect(controller.expression, isNull);
    expect(key.currentState!.curvePoints, isNotEmpty);
    expect((await controller.setExpression(null)).isSuccess, isTrue);
    expect(key.currentState!.curvePoints, isEmpty);
    controller.dispose();
  });

  testWidgets('fresh controller clears a multi-formula canvas', (tester) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas(key: key)),
      ),
    );
    await tester.pump();
    FormulaEntry formula(String expression) => FormulaEntry(
      rawExpression: expression,
      parsed: MathExpression.fromInput(expression),
    );
    await key.currentState!.setFormulas([formula('x'), formula('2*x')]);
    final controller = MathCanvasController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    expect(controller.expression, isNull);
    expect(key.currentState!.curvePoints, isNotEmpty);
    expect((await controller.setExpression(null)).isSuccess, isTrue);
    expect(key.currentState!.curvePoints, isEmpty);
    controller.dispose();
  });

  testWidgets('same initial and controller scenes do not report a conflict', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final surface = Object3D.surface(
      vertices: [Point3D(0, 0, 0), Point3D(1, 0, 0), Point3D(0, 1, 0)],
      indices: const [0, 1, 2],
    );
    expect((await controller.setObjects([surface])).isSuccess, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            controller: controller,
            initialObjects: [surface],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.lastError, isNull);
    controller.dispose();
  });

  testWidgets('3D controller defers writes and notifications during build', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final point = Object3D.point(Point3D(7, 8, 9));
    late StateSetter rebuildHost;
    var writeDuringBuild = false;
    controller.addListener(() => rebuildHost(() {}));

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (writeDuringBuild) {
              writeDuringBuild = false;
              unawaited(controller.setObjects([point]));
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(key: key, controller: controller),
            );
          },
        ),
      ),
    );
    await tester.pump();

    writeDuringBuild = true;
    rebuildHost(() {});
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller.objects.single.point, point.point);
    expect(key.currentState!.objects.single.point, point.point);
    controller.dispose();
  });

  testWidgets('3D document ID reads do not cancel a pending controller write', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final oldPoint = Object3D.point(Point3D(1, 0, 0));
    final newPoint = Object3D.point(Point3D(5, 0, 0));
    await controller.setObjects([oldPoint]);
    late StateSetter rebuildHost;
    var writeDuringBuild = false;
    controller.addListener(() => rebuildHost(() {}));
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (writeDuringBuild) {
              writeDuringBuild = false;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                key.currentState!.documentPointAttachments;
              });
              unawaited(controller.setObjects([newPoint]));
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(key: key, controller: controller),
            );
          },
        ),
      ),
    );
    await tester.pump();
    writeDuringBuild = true;
    rebuildHost(() {});
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(key.currentState!.objects.single.point, newPoint.point);
    expect(controller.objects.single.point, newPoint.point);
    controller.dispose();
  });

  testWidgets('tool change during drag preserves a queued controller scene', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final original = Object3D.point(Point3D(1, 1, 2));
    final requested = Object3D.point(Point3D(5, 0, 0));
    await controller.setObjects([original]);
    late StateSetter rebuildHost;
    var writeDuringBuild = false;
    var tool = ConstructionTool.move;
    controller.addListener(() => rebuildHost(() {}));
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (writeDuringBuild) {
              writeDuringBuild = false;
              unawaited(controller.setObjects([requested]));
            }
            return Scaffold(
              body: SizedBox(
                width: 500,
                height: 400,
                child: MathCanvas3D(
                  key: key,
                  controller: controller,
                  currentTool: tool,
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    final projected = worldToScreen(
      original.point,
      key.currentState!.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(60, 25));
    await tester.pump();
    expect(key.currentState!.objects.single.point, isNot(original.point));

    tool = ConstructionTool.point;
    writeDuringBuild = true;
    rebuildHost(() {});
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(key.currentState!.objects.single.point, requested.point);
    expect(controller.objects.single.point, requested.point);
    await pointer.cancel();
    controller.dispose();
  });

  testWidgets('2D controller awaits a build-phase expression commit', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    late StateSetter rebuildHost;
    var writeDuringBuild = false;
    controller.addListener(() => rebuildHost(() {}));
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (writeDuringBuild) {
              writeDuringBuild = false;
              unawaited(controller.setExpression('6*x'));
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas(key: key, controller: controller),
            );
          },
        ),
      ),
    );
    await tester.pump();

    writeDuringBuild = true;
    rebuildHost(() {});
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller.expression, '6*x');
    expect(
      key.currentState!.curvePoints.every(
        (point) => (point['y']! - 6 * point['x']!).abs() < 1e-6,
      ),
      isTrue,
    );
    controller.dispose();
  });

  test('duplicate formula writes share the pending typed result', () async {
    final controller = MathCanvasController();
    final canvas = Object();
    final completion = Completer<MathCanvasResult<void>>();
    final failure = const MathCanvasResult<void>.failure(
      MathCanvasError(
        MathCanvasErrorCategory.notReady,
        'Canvas detached before the deferred formula write committed.',
      ),
    );
    expect(
      controller.attach(
        canvas,
        (_, _) => completion.future,
        setFormulas: (_, _) => completion.future,
      ),
      isNull,
    );
    final first = controller.setExpression('x');
    final duplicate = controller.setExpression('x');
    completion.complete(failure);
    final results = await Future.wait([first, duplicate]);
    expect(results.map((result) => result.error?.category).toSet(), {
      MathCanvasErrorCategory.notReady,
    });
    expect(controller.formulas, isEmpty);
    controller.detach(canvas);
    controller.dispose();
  });

  testWidgets('controller callback can restore the committed formula', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    var restoreOldFormula = false;
    var restored = false;
    Future<MathCanvasResult<void>>? restoreWrite;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            controller: controller,
            onCoordinateUpdate: (_) {
              if (restoreOldFormula && !restored) {
                restored = true;
                restoreWrite = controller.setExpression('x');
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();
    restoreOldFormula = true;
    expect((await controller.setExpression('2*x')).isSuccess, isTrue);
    await restoreWrite;
    await tester.pump();
    expect(restored, isTrue);
    expect(controller.expression, 'x');
    controller.dispose();
  });

  testWidgets('2D same-expression echo is a no-op', (tester) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    var echoed = false;
    var coordinateUpdates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            controller: controller,
            initialExpression: 'x',
            onCoordinateUpdate: (_) {
              coordinateUpdates++;
              if (!echoed) {
                echoed = true;
                unawaited(controller.setExpression('x'));
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.lastError, isNull);
    expect(coordinateUpdates, 1);
    expect(controller.expression, 'x');
    controller.dispose();
  });

  testWidgets('2D formula echo preserves pending parameters and row styling', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('a*x', parameters: const {'a': 1});
    var ready = false;
    var echoed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            controller: controller,
            onCoordinateUpdate: (_) {
              if (ready && !echoed) {
                echoed = true;
                unawaited(controller.setExpression('a*x'));
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();
    ready = true;
    final result = await controller.setFormulas([
      FormulaEntry(
        rawExpression: 'a*x',
        parsed: MathExpression.fromInput(
          'a*x',
          parameterValues: const {'a': 2},
        ),
        color: Colors.red,
        autoColor: false,
        parameterValues: const {'a': 2, 'b': 5},
        domainMin: 1,
        domainMax: 2,
      ),
    ]);
    await tester.pump();
    expect(result.isSuccess, isTrue);
    expect(echoed, isTrue);
    expect(controller.formulas.single.color, Colors.red);
    expect(controller.formulas.single.autoColor, isFalse);
    expect(controller.formulas.single.domainMin, 1);
    expect(controller.formulas.single.domainMax, 2);
    expect(controller.parameters['a'], 2);
    expect(controller.formulas.single.parameterValues['b'], 5);
    controller.dispose();
  });

  testWidgets('fresh 2D canvas refreshes equal-write eligibility', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final oldKey = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: oldKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await oldKey.currentState!.setFormulas([
      FormulaEntry(
        rawExpression: 'x',
        parsed: MathExpression.fromInput('x'),
        visible: false,
      ),
    ]);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    final newKey = GlobalKey<MathCanvasState>();
    var coordinateUpdates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: newKey,
            controller: controller,
            onCoordinateUpdate: (_) {
              coordinateUpdates++;
              unawaited(controller.setExpression('x'));
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(coordinateUpdates, 1);
    controller.dispose();
  });

  testWidgets('empty 2D rebind clears multi-formula equality state', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    var coordinateUpdates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: controller,
            onCoordinateUpdate: (_) => coordinateUpdates++,
          ),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setFormulas([
      FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
      FormulaEntry(rawExpression: 'y', parsed: MathExpression.fromInput('y')),
    ]);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: controller,
            onCoordinateUpdate: (_) => coordinateUpdates++,
          ),
        ),
      ),
    );
    await tester.pump();
    coordinateUpdates = 0;
    final result = await controller.setExpression(null);
    expect(result.isSuccess, isTrue);
    expect(coordinateUpdates, greaterThan(0));
    expect(controller.formulas, isEmpty);
    controller.dispose();
  });

  testWidgets('2D legacy callback reentrancy publishes the latest expression', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    var reentered = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: controller,
            onCoordinateUpdate: (_) {
              if (!reentered && controller.expression == 'x') {
                reentered = true;
                unawaited(
                  key.currentState!.setFormulas([
                    FormulaEntry(
                      rawExpression: 'y',
                      parsed: MathExpression.fromInput('y'),
                    ),
                  ]),
                );
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setFormulas([
      FormulaEntry(rawExpression: 'x', parsed: MathExpression.fromInput('x')),
    ]);
    expect(controller.expression, 'y');
    expect(controller.lastChange?.value, 'y');
    controller.dispose();
  });

  testWidgets('equal controller writes can reveal a hidden formula', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    var plottedPoints = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: controller,
            onCoordinateUpdate: (points) => plottedPoints = points.length,
          ),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setFormulas([
      const FormulaEntry(rawExpression: 'x', visible: false),
    ]);
    expect(plottedPoints, 0);
    final result = await controller.setExpression('x');
    expect(result.isSuccess, isTrue);
    expect(plottedPoints, greaterThan(0));
    controller.dispose();
  });

  testWidgets('invalid formulas preserve the existing plot', (tester) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await key.currentState!.setExpression('x', null);
    final before = key.currentState!.curvePoints;
    await key.currentState!.setFormulas([
      const FormulaEntry(rawExpression: 'x +'),
    ]);
    expect(key.currentState!.curvePoints, before);
    expect(controller.lastError?.field, 'formulas[0].expression');
    controller.dispose();
  });

  testWidgets('fresh controller reparses an invalid existing formula', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas(key: key)),
      ),
    );
    await tester.pump();
    await key.currentState!.setFormulas([
      const FormulaEntry(rawExpression: 'x +'),
    ]);
    final controller = MathCanvasController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(key.currentState!.curvePoints, isEmpty);
    expect(controller.expression, isNull);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));

    final nextKey = GlobalKey<MathCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: nextKey),
        ),
      ),
    );
    await tester.pump();
    await nextKey.currentState!.setExpression('x', null);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(key: nextKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(nextKey.currentState!.curvePoints, isEmpty);
    expect(controller.expression, isNull);
    final result = await controller.setExpression('x');
    expect(result.isSuccess, isTrue);
    expect(nextKey.currentState!.curvePoints, isNotEmpty);
    controller.dispose();
  });

  testWidgets('2D empty initial input is accepted without an error', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(controller: controller, initialExpression: ''),
        ),
      ),
    );
    await tester.pump();
    expect(controller.lastError, isNull);
    expect(controller.expression, isNull);
    controller.dispose();
  });

  testWidgets('2D host write before canvas initialization is not duplicated', (
    tester,
  ) async {
    final controller = MathCanvasController();
    var coordinateUpdates = 0;
    String? expressionAtReady;
    final changes = <MathCanvasChange<String?>>[];
    controller.addListener(() {
      final change = controller.lastChange;
      if (change == null || changes.contains(change)) return;
      changes.add(change);
      if (change.source == MathCanvasChangeSource.initialization) {
        unawaited(controller.setExpression('x'));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(controller.setExpression('2*x'));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            controller: controller,
            initialExpression: 'x',
            onCoordinateUpdate: (_) => coordinateUpdates++,
            onReady: () => expressionAtReady = controller.expression,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(coordinateUpdates, 1);
    expect(controller.expression, '2*x');
    expect(expressionAtReady, '2*x');
    expect(
      changes.any(
        (change) => change.source == MathCanvasChangeSource.initialization,
      ),
      isFalse,
    );
    expect(controller.lastChange?.source, MathCanvasChangeSource.host);
    controller.dispose();
  });

  testWidgets('pre-readiness parameter and State viewport writes keep source', (
    tester,
  ) async {
    final parameterController = MathCanvasController();
    MathCanvasChangeSource? parameterSourceAtReady;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(parameterController.setParameter('a', 2));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            controller: parameterController,
            onReady: () =>
                parameterSourceAtReady = parameterController.lastChange?.source,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(parameterController.lastChange?.source, MathCanvasChangeSource.host);
    expect(parameterSourceAtReady, MathCanvasChangeSource.host);
    parameterController.dispose();

    final viewportController = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    MathCanvasChangeSource? viewportSourceAtReady;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(key.currentState!.setViewport(-4, -3, 4, 3));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: viewportController,
            onReady: () =>
                viewportSourceAtReady = viewportController.lastChange?.source,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(viewportController.lastChange?.source, MathCanvasChangeSource.host);
    expect(viewportSourceAtReady, MathCanvasChangeSource.host);
    viewportController.dispose();

    final zoomController = MathCanvasController();
    final zoomKey = GlobalKey<MathCanvasState>();
    MathCanvasChangeSource? zoomSourceAtReady;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      zoomKey.currentState!.zoomIn();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: zoomKey,
            controller: zoomController,
            onReady: () =>
                zoomSourceAtReady = zoomController.lastChange?.source,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(zoomController.lastChange?.source, MathCanvasChangeSource.user);
    expect(zoomSourceAtReady, MathCanvasChangeSource.user);
    zoomController.dispose();
  });

  testWidgets('3D same-build writes cannot leave a stale scene pending', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final first = Object3D.point(Point3D(1, 0, 0));
    final second = Object3D.point(Point3D(2, 0, 0));
    await controller.setObjects([first]);
    late StateSetter rebuildHost;
    var writeDuringBuild = false;
    Future<MathCanvasResult<void>>? supersededWrite;
    Future<MathCanvasResult<void>>? latestWrite;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (writeDuringBuild) {
              writeDuringBuild = false;
              supersededWrite = controller.setObjects([second]);
              latestWrite = controller.setObjects([first]);
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(key: key, controller: controller),
            );
          },
        ),
      ),
    );
    await tester.pump();
    writeDuringBuild = true;
    rebuildHost(() {});
    await tester.pump();
    await tester.pump();
    expect((await supersededWrite!).isSuccess, isTrue);
    expect((await latestWrite!).isSuccess, isTrue);
    expect(tester.takeException(), isNull);
    expect(controller.objects.single.point, first.point);
    expect(key.currentState!.objects.single.point, first.point);
    controller.dispose();
  });

  testWidgets(
    '3D build write reports detach when its keyed canvas is replaced',
    (tester) async {
      final first = Object3D.point(Point3D(1, 0, 0));
      final second = Object3D.point(Point3D(2, 0, 0));
      final controller = MathCanvas3DController();
      await controller.setObjects([first]);
      var replace = false;
      var hasReplaced = false;
      Future<MathCanvasResult<void>>? write;
      late StateSetter rebuildHost;
      Widget host() => StatefulBuilder(
        builder: (context, setState) {
          rebuildHost = setState;
          if (replace) {
            replace = false;
            hasReplaced = true;
            write = controller.setObjects([second]);
          }
          return SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: ValueKey(hasReplaced ? 'replacement' : 'original'),
              controller: controller,
            ),
          );
        },
      );
      await tester.pumpWidget(MaterialApp(home: host()));
      await tester.pump();
      replace = true;
      rebuildHost(() {});
      await tester.pump();
      final result = await write!;
      expect(result.isSuccess, isFalse);
      expect(result.error?.category, MathCanvasErrorCategory.notReady);
      expect(controller.objects.single.point, first.point);
      expect(find.byType(MathCanvas3D), findsOneWidget);
      final state = tester.state<MathCanvas3DState>(find.byType(MathCanvas3D));
      expect(state.objects.single.point, first.point);
      controller.dispose();
    },
  );

  testWidgets('3D pending identity survives non-reflexive coordinates', (
    tester,
  ) async {
    final initial = Object3D.point(Point3D(1, 0, 0));
    final invalidCoordinate = Object3D.point(const Point3D(double.nan, 0, 0));
    final controller = MathCanvas3DController();
    var notifications = 0;
    controller.addListener(() {
      notifications++;
      unawaited(controller.setObjects(controller.objects));
    });
    await controller.setObjects([initial]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    notifications = 0;
    final result = await controller.setObjects([invalidCoordinate]);
    expect(result.isSuccess, isFalse);
    expect(result.error?.category, MathCanvasErrorCategory.invalidInput);
    expect(key.currentState!.objects.single.point, initial.point);
    expect(controller.objects.single.point, initial.point);
    expect(notifications, 1);

    key.currentState!.setObjects([invalidCoordinate]);
    expect(key.currentState!.objects.single.point, initial.point);
    expect(controller.objects.single.point, initial.point);
    expect(
      controller.lastError?.category,
      MathCanvasErrorCategory.invalidInput,
    );

    final invalidUnusedPoint = Object3D.line(
      Point3D.origin,
      const Point3D(1, 0, 0),
    ).copyWith(point: const Point3D(double.nan, 0, 0));
    final unusedPointResult = await controller.setObjects([invalidUnusedPoint]);
    expect(unusedPointResult.isSuccess, isFalse);
    expect(
      unusedPointResult.error?.category,
      MathCanvasErrorCategory.invalidInput,
    );
    key.currentState!.setObjects([invalidUnusedPoint]);
    expect(key.currentState!.objects.single.point, initial.point);
    expect(controller.objects.single.point, initial.point);

    for (final opacity in [-0.1, 1.1]) {
      final invalidOpacity = Object3D.point(Point3D.origin, opacity: opacity);
      final opacityResult = await controller.setObjects([invalidOpacity]);
      expect(opacityResult.isSuccess, isFalse);
      expect(
        opacityResult.error?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      expect(controller.objects.single.point, initial.point);

      key.currentState!.setObjects([invalidOpacity]);
      expect(key.currentState!.objects.single.point, initial.point);
      expect(controller.objects.single.point, initial.point);
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.invalidInput,
      );
    }

    final incompleteObjects = [
      Object3D.surface(vertices: const [], indices: const []),
      Object3D.polyhedron(vertices: const [], indices: const []),
      Object3D.curve(points: const []),
    ];
    for (final incomplete in incompleteObjects) {
      final incompleteResult = await controller.setObjects([incomplete]);
      expect(incompleteResult.isSuccess, isFalse);
      expect(
        incompleteResult.error?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      expect(controller.objects.single.point, initial.point);

      key.currentState!.setObjects([incomplete]);
      expect(key.currentState!.objects.single.point, initial.point);
      expect(controller.objects.single.point, initial.point);
    }

    final invalidMesh = Object3D.surface(
      vertices: const [Point3D.origin],
      indices: const [1],
    );
    final meshResult = await controller.setObjects([invalidMesh]);
    expect(meshResult.error?.field, 'objects[0]');
    expect(key.currentState!.objects.single.point, initial.point);
    expect(controller.objects.single.point, initial.point);

    final incompleteMesh = Object3D.surface(
      vertices: const [Point3D.origin, Point3D(1, 0, 0), Point3D(0, 1, 0)],
      indices: const [0, 1],
    );
    final incompleteResult = await controller.setObjects([incompleteMesh]);
    expect(
      incompleteResult.error?.category,
      MathCanvasErrorCategory.invalidInput,
    );
    expect(key.currentState!.objects.single.point, initial.point);
    expect(controller.objects.single.point, initial.point);
    for (final starts in [
      const [0],
      const [1, 1],
      const [2, 1],
    ]) {
      final invalidCurve = Object3D.curve(
        points: const [Point3D.origin, Point3D(1, 0, 0), Point3D(0, 1, 0)],
        curveStarts: starts,
      );
      final curveResult = await controller.setObjects([invalidCurve]);
      expect(curveResult.error?.category, MathCanvasErrorCategory.invalidInput);
      expect(key.currentState!.objects.single.point, initial.point);
      expect(controller.objects.single.point, initial.point);
    }
    controller.dispose();
  });

  test(
    '3D controller accepts explicitly incomplete formula geometry',
    () async {
      final controller = MathCanvas3DController();
      final incompleteFormulaSurface = Object3D.surface(
        vertices: const [],
        indices: const [],
      ).copyWith(formulaRowId: 'surface-row', label: 'surface formula');
      final incompleteFormulaCurve = Object3D.curve(points: const [])
          .copyWith(formulaRowId: 'curve-row', label: 'curve formula');

      expect(
        (await controller.setObjects([incompleteFormulaSurface])).isSuccess,
        isTrue,
      );
      expect(
        (await controller.setObjects([incompleteFormulaCurve])).isSuccess,
        isTrue,
      );
      controller.dispose();
    },
  );

  testWidgets('2D callback exceptions do not suppress controller events', (
    tester,
  ) async {
    final controller = MathCanvasController();
    final key = GlobalKey<MathCanvasState>();
    var throwFromCallback = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: controller,
            onCoordinateUpdate: (_) {
              if (throwFromCallback) throw StateError('callback failed');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    var events = 0;
    controller.addListener(() => events++);
    throwFromCallback = true;
    await expectLater(
      key.currentState!.setFormulas([
        FormulaEntry(rawExpression: 'y', parsed: MathExpression.fromInput('y')),
      ]),
      throwsA(isA<StateError>()),
    );
    expect(events, 1);
    expect(controller.expression, 'y');
    controller.dispose();
  });

  testWidgets('2D initial callback failure still publishes initialization', (
    tester,
  ) async {
    final controller = MathCanvasController();
    await controller.setExpression('x');
    final key = GlobalKey<MathCanvasState>();
    var ready = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas(
            key: key,
            controller: controller,
            onCoordinateUpdate: (_) => throw StateError('coordinate failure'),
            onReady: () => ready = true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isA<StateError>());
    expect(ready, isTrue);
    expect(
      controller.lastChange?.source,
      MathCanvasChangeSource.initialization,
    );
    expect(controller.expression, 'x');
    controller.dispose();
  });

  testWidgets('3D callback exceptions do not suppress controller events', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setObjects([Object3D.point(Point3D(1, 0, 0))]);
    final key = GlobalKey<MathCanvas3DState>();
    var throwFromCallback = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onSceneChanged: () {
              if (throwFromCallback) throw StateError('callback failed');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    var events = 0;
    controller.addListener(() => events++);
    throwFromCallback = true;
    expect(
      () => key.currentState!.setObjects([Object3D.point(Point3D(2, 0, 0))]),
      throwsA(isA<StateError>()),
    );
    expect(events, 1);
    expect(controller.objects.single.point, Point3D(2, 0, 0));
    controller.dispose();
  });

  testWidgets(
    '3D selection callback failure still adopts a constructed point',
    (tester) async {
      final controller = MathCanvas3DController();
      final key = GlobalKey<MathCanvas3DState>();
      var throwOnCreatedSelection = true;
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              currentTool: ConstructionTool.point,
              onSelectionChanged: (object) {
                if (object != null && throwOnCreatedSelection) {
                  throwOnCreatedSelection = false;
                  throw StateError('selection failure');
                }
              },
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byType(MathCanvas3D));
      await tester.pump();
      expect(tester.takeException(), isA<StateError>());
      expect(key.currentState!.objects, hasLength(1));
      expect(controller.objects, hasLength(1));

      final clearResult = await controller.setObjects(const []);
      expect(clearResult.isSuccess, isTrue);
      expect(key.currentState!.objects, isEmpty);
      expect(controller.objects, isEmpty);
      controller.dispose();
    },
  );

  testWidgets('3D creation callback failure still adopts its committed point', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    var sceneChanges = 0;
    var sceneUpdates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.point,
            onObjectCreated: (object) {
              key.currentState!.setObjects([
                ...key.currentState!.objects,
                object,
              ], notify: false);
              throw StateError('creation failure');
            },
            onSceneChanged: () => sceneChanges++,
            onSceneUpdated: (_) => sceneUpdates++,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(MathCanvas3D));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());
    expect(key.currentState!.objects, hasLength(1));
    expect(controller.objects, hasLength(1));
    expect(sceneChanges, 0);
    expect(sceneUpdates, 0);

    final clearResult = await controller.setObjects(const []);
    expect(clearResult.isSuccess, isTrue);
    expect(key.currentState!.objects, isEmpty);
    expect(controller.objects, isEmpty);
    controller.dispose();
  });

  testWidgets('construction metadata reads retain the user event source', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await controller.setObjects([Object3D.point(Point3D(-2, 0, 0))]);
    final sources = <MathCanvasChangeSource>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.point,
            onObjectCreated: (object) {
              key.currentState!.setObjects([
                ...key.currentState!.objects,
                object,
              ], notify: false);
              key.currentState!.documentPointAttachments;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    controller.addListener(() => sources.add(controller.lastChange!.source));
    await tester.tap(find.byType(MathCanvas3D));
    await tester.pump();
    expect(key.currentState!.objects, hasLength(2));
    expect(controller.objects, hasLength(2));
    expect(sources, [MathCanvasChangeSource.user]);
    controller.dispose();
  });

  testWidgets('failed construction callback flushes document ID metadata', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await controller.setObjects([Object3D.point(Point3D(-2, 0, 0))]);
    final sources = <MathCanvasChangeSource>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.point,
            onObjectCreated: (_) {
              key.currentState!.documentPointAttachments;
              throw StateError('creation failed after metadata read');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    controller.addListener(() => sources.add(controller.lastChange!.source));
    await tester.tap(find.byType(MathCanvas3D));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());
    expect(key.currentState!.objects, hasLength(1));
    expect(key.currentState!.objects.single.documentId, isNotEmpty);
    expect(
      controller.objects.single.documentId,
      key.currentState!.objects.single.documentId,
    );
    expect(sources, [MathCanvasChangeSource.host]);
    controller.dispose();
  });

  testWidgets(
    '3D equal controller write clears a construction callback scene',
    (tester) async {
      final controller = MathCanvas3DController();
      final key = GlobalKey<MathCanvas3DState>();
      Future<MathCanvasResult<void>>? firstWrite;
      Future<MathCanvasResult<void>>? clearWrite;
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              currentTool: ConstructionTool.point,
              onObjectCreated: (object) {
                firstWrite = controller.setObjects([object]);
                clearWrite = controller.setObjects(const []);
              },
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byType(MathCanvas3D));
      await tester.pump();
      expect(firstWrite, isNotNull);
      expect(clearWrite, isNotNull);
      expect((await firstWrite!).isSuccess, isTrue);
      expect((await clearWrite!).isSuccess, isTrue);
      expect(key.currentState!.objects, isEmpty);
      expect(controller.objects, isEmpty);
      controller.dispose();
    },
  );

  testWidgets('3D failed creation without a commit does not notify a scene', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvas3DState>();
    var sceneChanges = 0;
    var sceneUpdates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            currentTool: ConstructionTool.point,
            onObjectCreated: (_) => throw StateError('creation failed'),
            onSceneChanged: () => sceneChanges++,
            onSceneUpdated: (_) => sceneUpdates++,
          ),
        ),
      ),
    );
    await tester.pump();
    sceneChanges = 0;
    sceneUpdates = 0;

    await tester.tap(find.byType(MathCanvas3D));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());
    expect(key.currentState!.objects, isEmpty);
    expect(sceneChanges, 0);
    expect(sceneUpdates, 0);
  });

  testWidgets('3D tool instruction failure still adopts a copied style', (
    tester,
  ) async {
    const source = Object3D.point(Point3D.origin, color: 0xFFFF0000);
    const target = Object3D.point(Point3D(2, 0, 0), color: 0xFF0000FF);
    final controller = MathCanvas3DController();
    await controller.setObjects(const [source, target]);
    final key = GlobalKey<MathCanvas3DState>();
    final instructions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              currentTool: ConstructionTool.copyStyle,
              onToolInstruction: (instruction) {
                instructions.add(instruction);
                if (instruction != '再点击目标对象') {
                  throw StateError('instruction failure');
                }
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    Offset screen(Point3D point) {
      final projected = worldToScreen(
        point,
        state.camera,
        Projection3D.parallel(width: 400, height: 400, scale: 6),
      );
      return Offset(projected.x, projected.y);
    }

    await tester.tapAt(screen(source.point));
    await tester.pump();
    expect(instructions, contains('再点击目标对象'));
    await tester.tapAt(screen(target.point));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());
    expect(controller.objects[1].color, source.color);

    final oldSceneResult = await controller.setObjects(const [source, target]);
    expect(oldSceneResult.isSuccess, isTrue);
    expect(state.objects[1].color, target.color);
    expect(controller.objects[1].color, target.color);
    controller.dispose();
  });

  testWidgets('3D notify false updates controller readback', (tester) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final original = Object3D.point(Point3D.origin)
        .copyWith(formulaRowId: 'row');
    await controller.setObjects([original]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(controller.selectedPoint?.point, original.point);
    key.currentState!.setFormulaColor('row', 0xFF00FF00, notify: false);
    expect(controller.objects.single.color, 0xFF00FF00);
    expect(controller.selectedPoint?.point, original.point);
    await controller.setObjects([original]);
    expect(controller.objects.single.color, original.color);
    expect(key.currentState!.objects.single.color, original.color);
    controller.dispose();
  });

  testWidgets('document ID assignment synchronizes controller readback', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final point = Object3D.point(Point3D(1, 2, 3));
    await controller.setObjects([point]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(controller.objects.single.documentId, isEmpty);
    key.currentState!.ensureDocumentIds();
    expect(controller.objects.single.documentId, isNotEmpty);
    controller.dispose();
  });

  testWidgets('scene notification coalesces document ID metadata reads', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final sources = <MathCanvasChangeSource>[];
    await controller.setObjects([Object3D.point(Point3D(1, 2, 3))]);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onSceneChanged: () => key.currentState!.documentPointAttachments,
          ),
        ),
      ),
    );
    await tester.pump();
    controller.addListener(() => sources.add(controller.lastChange!.source));

    await controller.setObjects([Object3D.point(Point3D(4, 5, 6))]);
    expect(sources, [MathCanvasChangeSource.host]);
    expect(controller.objects.single.documentId, isNotEmpty);
    controller.dispose();
  });

  testWidgets(
    'reentrant scene writes publish metadata after superseding scene',
    (tester) async {
      final controller = MathCanvas3DController();
      final key = GlobalKey<MathCanvas3DState>();
      final first = Object3D.point(Point3D(1, 0, 0));
      final requested = Object3D.point(Point3D(2, 0, 0));
      final reentrant = Object3D.point(Point3D(3, 0, 0));
      await controller.setObjects([first]);
      var reentered = false;
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSceneChanged: () {
                if (reentered) return;
                reentered = true;
                key.currentState!.setObjects([reentrant], notify: false);
                key.currentState!.documentPointAttachments;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      reentered = false;
      await controller.setObjects([requested]);
      expect(reentered, isTrue);
      expect(controller.objects.single.point, reentrant.point);
      expect(controller.objects.single.documentId, isNotEmpty);
      expect(
        controller.lastChange!.value.single.documentId,
        controller.objects.single.documentId,
      );
      controller.dispose();
    },
  );

  testWidgets('controller append preserves 3D relationships', (tester) async {
    final first = Object3D.point(Point3D(0, 0, 0))
        .copyWith(documentId: 'point-1');
    final target = Object3D.point(Point3D(1, 0, 0))
        .copyWith(documentId: 'point-2');
    final appended = Object3D.point(Point3D(2, 0, 0))
        .copyWith(documentId: 'point-3');
    final controller = MathCanvas3DController();
    await controller.setObjects([first, target]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            initialObjects: [first, target],
          ),
        ),
      ),
    );
    await tester.pump();
    key.currentState!.restoreDocumentRelationships(
      pointAttachments: const [
        PointAttachment(pointId: 'point-1', targetId: 'point-2'),
      ],
      constructionDependencies: const [],
    );
    final result = await controller.setObjects([
      ...controller.objects,
      appended,
    ]);
    expect(result.isSuccess, isTrue);
    expect(
      key.currentState!.documentPointAttachments.map(
        (attachment) => '${attachment.pointId}:${attachment.targetId}',
      ),
      ['point-1:point-2'],
    );
    expect(key.currentState!.objects.map((object) => object.documentId), [
      'point-1',
      'point-2',
      'point-3',
    ]);
    controller.dispose();
  });

  testWidgets('controlled canvas freezes mutable geometry before appending', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setObjects(const []);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final vertices = <Point3D>[
      const Point3D(0, 0, 0),
      const Point3D(1, 0, 0),
      const Point3D(0, 1, 0),
    ];
    key.currentState!.setSurface(vertices: vertices, indices: const [0, 1, 2]);
    await controller.setObjects([
      ...controller.objects,
      Object3D.point(Point3D(2, 0, 0)),
    ]);
    vertices[0] = const Point3D(9, 9, 9);
    expect(
      key.currentState!.objects.first.vertices.first,
      const Point3D(0, 0, 0),
    );
    expect(controller.objects.first.vertices.first, const Point3D(0, 0, 0));
    controller.dispose();
  });

  testWidgets('controlled geometry is refrozen after an uncontrolled phase', (
    tester,
  ) async {
    final firstController = MathCanvas3DController();
    final secondController = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    Widget canvas(MathCanvas3DController? controller) => SizedBox(
      width: 500,
      height: 400,
      child: MathCanvas3D(key: key, controller: controller),
    );
    await tester.pumpWidget(MaterialApp(home: canvas(firstController)));
    await tester.pump();
    await tester.pumpWidget(MaterialApp(home: canvas(null)));
    await tester.pump();
    final vertices = <Point3D>[
      const Point3D(0, 0, 0),
      const Point3D(1, 0, 0),
      const Point3D(0, 1, 0),
    ];
    key.currentState!.setSurface(vertices: vertices, indices: const [0, 1, 2]);
    await tester.pumpWidget(MaterialApp(home: canvas(secondController)));
    await tester.pump();
    vertices[0] = const Point3D(9, 9, 9);
    expect(
      key.currentState!.objects.first.vertices.first,
      const Point3D(0, 0, 0),
    );
    expect(
      secondController.objects.first.vertices.first,
      const Point3D(0, 0, 0),
    );
    firstController.dispose();
    secondController.dispose();
  });

  testWidgets('controlled append ends an active drag snapshot cleanly', (
    tester,
  ) async {
    final first = Object3D.point(Point3D.origin)
        .copyWith(documentId: 'dragged-point');
    final controller = MathCanvas3DController();
    await controller.setObjects([first]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            initialObjects: [first],
            currentTool: ConstructionTool.move,
          ),
        ),
      ),
    );
    await tester.pump();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MathCanvas3D)),
    );
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    final duringDrag = key.currentState!.objects.first.point;
    key.currentState!.setObjects([
      ...key.currentState!.objects,
      Object3D.point(Point3D(2, 0, 0)),
    ]);
    final committed = key.currentState!.objects.first.point;
    await gesture.up();
    await tester.pump();
    key.currentState!.setTool(ConstructionTool.point);
    expect(duringDrag, isNot(Point3D.origin));
    expect(key.currentState!.objects.first.point, committed);
    controller.dispose();
  });

  testWidgets('controller restores a point before an active drag commits', (
    tester,
  ) async {
    final moving = Object3D.point(Point3D(1, 1, 2))
        .copyWith(documentId: 'moving');
    final scene = [
      Object3D.point(Point3D(-2, 0, 0)).copyWith(documentId: 'target'),
      Object3D.point(Point3D(-1, 0, 0)).copyWith(documentId: 'attached'),
      moving,
    ];
    final initial = moving;
    final controller = MathCanvas3DController();
    await controller.setObjects(scene);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    final sources = <MathCanvasChangeSource>[];
    controller.addListener(() => sources.add(controller.lastChange!.source));
    state.restoreDocumentRelationships(
      pointAttachments: [
        PointAttachment(pointId: 'attached', targetId: 'target'),
      ],
      constructionDependencies: [],
    );
    final projected = worldToScreen(
      initial.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(state.objects[2].point, isNot(initial.point));
    expect(controller.objects[2].point, initial.point);

    final result = await controller.setObjects(scene);
    expect(result.isSuccess, isTrue);
    await pointer.up();
    await tester.pump();
    expect(state.objects[2].point, initial.point);
    expect(controller.objects[2].point, initial.point);
    expect(state.documentPointAttachments, hasLength(1));
    expect(state.documentPointAttachments.single.pointId, 'attached');
    expect(state.documentPointAttachments.single.targetId, 'target');
    controller.dispose();
  });

  testWidgets('controller drag rollback restores construction inputs', (
    tester,
  ) async {
    final first = Object3D.point(Point3D(1, 1, 2))
        .copyWith(documentId: 'source');
    final second = Object3D.point(Point3D(2, 1, 2))
        .copyWith(documentId: 'second');
    final line = Object3D.line(
      first.point,
      second.point,
    ).copyWith(documentId: 'line');
    final scene = [first, second, line];
    final controller = MathCanvas3DController();
    await controller.setObjects(scene);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    state.restoreDocumentRelationships(
      pointAttachments: const [],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'line',
          tool: ConstructionTool.line,
          inputPoints: [first.point, second.point],
          sourcePointIds: const ['source', 'second'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 6,
        ),
      ],
    );
    final projected = worldToScreen(
      first.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(
      state.documentConstructionDependencies.single.inputPoints.first,
      isNot(first.point),
    );
    await controller.setObjects(scene);
    await pointer.up();
    await tester.pump();
    expect(state.objects.first.point, first.point);
    expect(state.objects.last.lineKind, line.lineKind);
    expect(controller.objects.last.lineKind, line.lineKind);
    expect(state.documentConstructionDependencies.single.inputPoints, [
      first.point,
      second.point,
    ]);
    controller.dispose();
  });

  testWidgets('host scene update resolves a drag before controller adoption', (
    tester,
  ) async {
    final styleObject = Object3D.point(Point3D(-2, 0, 0)).copyWith(
      documentId: 'style',
      formulaRowId: 'style-row',
      color: 0xFFFF0000,
    );
    final moving = Object3D.point(Point3D(1, 1, 2))
        .copyWith(documentId: 'moving');
    final controller = MathCanvas3DController();
    await controller.setObjects([styleObject, moving]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    final sources = <MathCanvasChangeSource>[];
    controller.addListener(() => sources.add(controller.lastChange!.source));
    final projected = worldToScreen(
      moving.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(state.objects[1].point, isNot(moving.point));

    state.setFormulaColor('style-row', 0xFF0000FF);
    expect(state.objects[0].color, 0xFF0000FF);
    expect(state.objects[1].point, moving.point);
    expect(controller.objects[0].color, 0xFF0000FF);
    expect(controller.objects[1].point, moving.point);
    await pointer.up();
    await tester.pump();
    expect(state.objects[1].point, moving.point);
    expect(controller.objects[1].point, moving.point);
    expect(sources, [MathCanvasChangeSource.user, MathCanvasChangeSource.host]);
    controller.dispose();
  });

  testWidgets('host style update preserves attached geometry during rollback', (
    tester,
  ) async {
    final first = Object3D.point(Point3D(-1, 0, 0))
        .copyWith(documentId: 'first');
    final second = Object3D.point(Point3D(1, 0, 0))
        .copyWith(documentId: 'second');
    final line = Object3D.line(
      first.point,
      second.point,
    ).copyWith(documentId: 'line');
    final attached = Object3D.point(Point3D(0, 0, 0))
        .copyWith(documentId: 'attached');
    final formula = Object3D.point(Point3D(-2, 0, 0)).copyWith(
      documentId: 'style',
      formulaRowId: 'style-row',
      color: 0xFFFF0000,
    );
    final scene = [first, second, line, attached, formula];
    final controller = MathCanvas3DController();
    await controller.setObjects(scene);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    final sources = <MathCanvasChangeSource>[];
    controller.addListener(() => sources.add(controller.lastChange!.source));
    state.restoreDocumentRelationships(
      pointAttachments: const [
        PointAttachment(pointId: 'attached', targetId: 'line'),
      ],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'line',
          tool: ConstructionTool.segment,
          inputPoints: [first.point, second.point],
          sourcePointIds: const ['first', 'second'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 6,
        ),
      ],
    );
    final projected = worldToScreen(
      first.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(50, 30));
    await tester.pump();
    expect(state.objects[3].point, isNot(attached.point));
    state.setFormulaColor('style-row', 0xFF00FF00);
    await tester.pump();
    expect(state.objects[3].point, attached.point);
    expect(controller.objects[3].point, attached.point);
    expect(state.objects[2].lineKind, line.lineKind);
    expect(controller.objects[2].lineKind, line.lineKind);
    expect(controller.objects.last.color, 0xFF00FF00);
    await pointer.up();

    final committedRevision = sources.length;
    final secondPointer = await tester.startGesture(
      Offset(projected.x, projected.y),
    );
    await secondPointer.moveBy(const Offset(45, 25));
    await tester.pump();
    await secondPointer.cancel();
    await tester.pump();
    expect(state.objects[3].point, attached.point);
    expect(controller.objects[3].point, attached.point);
    expect(sources, hasLength(committedRevision));
    controller.dispose();
  });

  testWidgets('disposed controller leaves legacy 3D state updates active', (
    tester,
  ) async {
    final point = Object3D.point(Point3D(1, 1, 2))
        .copyWith(documentId: 'point');
    final style = Object3D.point(Point3D(-2, 0, 0))
        .copyWith(documentId: 'style', formulaRowId: 'row', color: 0xFFFF0000);
    final controller = MathCanvas3DController();
    await controller.setObjects([point, style]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    controller.dispose();
    state.setFormulaColor('row', 0xFF00FF00);
    expect(state.objects.last.color, 0xFF00FF00);
    final projected = worldToScreen(
      point.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(60, 25));
    await tester.pump();
    await pointer.cancel();
    await tester.pump();
    expect(state.objects.first.point, point.point);
    expect(state.objects.last.color, 0xFF00FF00);
  });

  for (final notify in [true, false]) {
    testWidgets(
      'host color update before point movement preserves the new baseline (notify: $notify)',
      (tester) async {
        final formula = Object3D.point(Point3D(1, 1, 2)).copyWith(
          documentId: 'formula',
          formulaRowId: 'row',
          color: 0xFFFF0000,
        );
        final controller = MathCanvas3DController();
        await controller.setObjects([formula]);
        final key = GlobalKey<MathCanvas3DState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 500,
                height: 400,
                child: MathCanvas3D(key: key, controller: controller),
              ),
            ),
          ),
        );
        await tester.pump();
        final state = key.currentState!;
        final projected = worldToScreen(
          formula.point,
          state.camera,
          Projection3D.parallel(width: 500, height: 400, scale: 6),
        );
        final pointer = await tester.startGesture(
          Offset(projected.x, projected.y),
        );
        state.setFormulaColor('row', 0xFF00FF00, notify: notify);
        await pointer.moveBy(const Offset(70, 20));
        await tester.pump();
        await pointer.up();
        await tester.pump();
        expect(state.objects.single.color, 0xFF00FF00);
        expect(controller.objects.single.color, 0xFF00FF00);
        expect(state.objects.single.point, isNot(formula.point));
        controller.dispose();
      },
    );
  }

  testWidgets('formula replacement resolves a controlled point drag first', (
    tester,
  ) async {
    final constructed = Object3D.point(Point3D(1, 1, 2))
        .copyWith(documentId: 'constructed');
    final formula = Object3D.point(Point3D(-2, 0, 0))
        .copyWith(documentId: 'formula', formulaRowId: 'row');
    final controller = MathCanvas3DController();
    await controller.setObjects([constructed, formula]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    final sources = <MathCanvasChangeSource>[];
    controller.addListener(() => sources.add(controller.lastChange!.source));
    final projected = worldToScreen(
      constructed.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(state.objects.first.point, isNot(constructed.point));

    final replacement = formula.copyWith(point: Point3D(-1, 1, 0));
    state.replaceFormulaObjects([replacement]);
    expect(state.objects.first.point, constructed.point);
    await pointer.up();
    await tester.pump();
    expect(controller.objects.first.point, constructed.point);
    expect(controller.objects.last.point, replacement.point);
    expect(sources, [MathCanvasChangeSource.user, MathCanvasChangeSource.host]);
    controller.dispose();
  });

  testWidgets('legacy host style update does not cancel a point drag', (
    tester,
  ) async {
    final styleObject = Object3D.point(Point3D(-2, 0, 0))
        .copyWith(documentId: 'style', formulaRowId: 'style-row');
    final moving = Object3D.point(Point3D(1, 1, 2));
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              initialObjects: [styleObject, moving],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    final projected = worldToScreen(
      moving.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    final firstPosition = state.objects[1].point;
    expect(firstPosition, isNot(moving.point));

    state.setFormulaColor('style-row', 0xFF00FF00);
    expect(state.objects[1].point, firstPosition);
    await pointer.moveBy(const Offset(30, 10));
    await tester.pump();
    await pointer.up();
    await tester.pump();
    expect(state.objects[1].point, isNot(firstPosition));
    expect(state.objects[0].color, 0xFF00FF00);
  });

  testWidgets('reattaching after a drag acknowledges the controller scene', (
    tester,
  ) async {
    const initial = Object3D.point(Point3D(1, 1, 2));
    final controller = MathCanvas3DController();
    await controller.setObjects(const [initial]);
    final firstKey = GlobalKey<MathCanvas3DState>();
    Widget firstCanvas() => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: firstKey, controller: controller),
        ),
      ),
    );
    await tester.pumpWidget(firstCanvas());
    await tester.pump();
    final firstState = firstKey.currentState!;
    final projected = worldToScreen(
      initial.point,
      firstState.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(firstState.objects.single.point, isNot(initial.point));
    expect(controller.objects.single.point, initial.point);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
    final replacementKey = GlobalKey<MathCanvas3DState>();
    var sceneChanges = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: replacementKey,
              controller: controller,
              onSceneChanged: () => sceneChanges++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    sceneChanges = 0;
    final result = await controller.setObjects(controller.objects);
    expect(result.isSuccess, isTrue);
    expect(replacementKey.currentState!.objects.single.point, initial.point);
    expect(controller.objects.single.point, initial.point);
    expect(sceneChanges, 0);
    controller.dispose();
  });

  testWidgets('reading relationships mid-drag retains the committed baseline', (
    tester,
  ) async {
    const initial = Object3D.point(Point3D(1, 1, 2));
    final controller = MathCanvas3DController();
    await controller.setObjects(const [initial]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    final state = key.currentState!;
    final sources = <MathCanvasChangeSource>[];
    controller.addListener(() => sources.add(controller.lastChange!.source));
    final projected = worldToScreen(
      initial.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(70, 20));
    await tester.pump();
    expect(state.objects.single.point, isNot(initial.point));

    expect(state.documentPointAttachments, isEmpty);
    final documentId = state.objects.single.documentId;
    expect(documentId, isNotEmpty);
    expect(controller.objects.single.documentId, documentId);
    expect(controller.objects.single.point, initial.point);

    final restoreResult = await controller.setObjects(controller.objects);
    expect(restoreResult.isSuccess, isTrue);
    expect(state.objects.single.point, initial.point);
    await pointer.up();
    await tester.pump();
    expect(state.objects.single.documentId, documentId);
    expect(controller.objects.single.point, initial.point);
    expect(sources, [MathCanvasChangeSource.user, MathCanvasChangeSource.host]);

    final restoredProjection = worldToScreen(
      initial.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final nextPointer = await tester.startGesture(
      Offset(restoredProjection.x, restoredProjection.y),
    );
    await nextPointer.moveBy(const Offset(70, 20));
    await tester.pump();
    await nextPointer.up();
    await tester.pump();
    expect(controller.objects.single.point, state.objects.single.point);
    expect(controller.objects.single.documentId, documentId);
    expect(sources.last, MathCanvasChangeSource.user);
    controller.dispose();
  });

  testWidgets('controller swap during drag keeps the replacement scene', (
    tester,
  ) async {
    final originalPoint = Object3D.point(Point3D.origin);
    final replacementPoint = Object3D.point(Point3D(4, 0, 0));
    final original = MathCanvas3DController();
    final replacement = MathCanvas3DController();
    await original.setObjects([originalPoint]);
    await replacement.setObjects([replacementPoint]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            controller: original,
            initialObjects: [originalPoint],
            currentTool: ConstructionTool.move,
          ),
        ),
      ),
    );
    await tester.pump();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MathCanvas3D)),
    );
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    late StateSetter rebuildHost;
    final replacementCallbacks = <List<Point3D>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            return SizedBox(
              width: 800,
              height: 600,
              child: MathCanvas3D(
                key: key,
                controller: replacement,
                currentTool: ConstructionTool.point,
                onSceneUpdated: (scene) {
                  replacementCallbacks.add(
                    scene.map((object) => object.point).toList(),
                  );
                  rebuildHost(() {});
                },
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(replacementCallbacks, isEmpty);
    await gesture.up();
    await tester.pump();
    expect(key.currentState!.objects.single.point, replacementPoint.point);
    expect(replacement.objects.single.point, replacementPoint.point);
    expect(replacementCallbacks, isEmpty);
    original.dispose();
    replacement.dispose();
  });

  testWidgets('attaching a controller mid-drag preserves cancellation', (
    tester,
  ) async {
    final first = Object3D.point(Point3D(-1, 0, 0))
        .copyWith(documentId: 'first');
    final second = Object3D.point(Point3D(1, 0, 0))
        .copyWith(documentId: 'second');
    final line = Object3D.line(
      first.point,
      second.point,
    ).copyWith(documentId: 'line');
    final attached = Object3D.point(Point3D(0, 0, 0))
        .copyWith(documentId: 'attached');
    final distanceConstruction = ConstructionState(
      tool: ConstructionTool.distance,
    )..addPoint(first.point);
    distanceConstruction.addPoint(second.point);
    final distance = distanceConstruction.result!.copyWith(
      documentId: 'distance',
    );
    final style = Object3D.point(Point3D(-2, 0, 0)).copyWith(
      documentId: 'style',
      formulaRowId: 'style-row',
      color: 0xFFFF0000,
    );
    final scene = [first, second, line, attached, distance, style];
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    Widget canvas({MathCanvas3DController? controller}) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.move,
            initialObjects: scene,
          ),
        ),
      ),
    );
    await tester.pumpWidget(canvas());
    await tester.pump();
    final state = key.currentState!;
    state.restoreDocumentRelationships(
      pointAttachments: const [
        PointAttachment(pointId: 'attached', targetId: 'line'),
      ],
      constructionDependencies: [
        ConstructionDependency(
          objectId: 'line',
          tool: ConstructionTool.segment,
          inputPoints: [first.point, second.point],
          sourcePointIds: const ['first', 'second'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 6,
        ),
        ConstructionDependency(
          objectId: 'distance',
          tool: ConstructionTool.distance,
          inputPoints: [first.point, second.point],
          sourcePointIds: const ['first', 'second'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 6,
        ),
      ],
    );
    final originalDistanceLabel = state.objects[4].label;
    final projected = worldToScreen(
      first.point,
      state.camera,
      Projection3D.parallel(width: 500, height: 400, scale: 6),
    );
    final pointer = await tester.startGesture(Offset(projected.x, projected.y));
    await pointer.moveBy(const Offset(60, 25));
    await tester.pump();
    expect(state.objects[3].point, isNot(attached.point));
    expect(state.objects[4].label, isNot(originalDistanceLabel));
    state.setFormulaColor('style-row', 0xFF00FF00);
    expect(state.objects.last.color, 0xFF00FF00);

    await tester.pumpWidget(canvas(controller: controller));
    await tester.pump();
    await pointer.cancel();
    await tester.pump();
    expect(state.objects[0].point, first.point);
    expect(state.objects[2].lineKind, line.lineKind);
    expect(state.objects[3].point, attached.point);
    expect(state.objects[4].label, originalDistanceLabel);
    expect(state.objects.last.color, 0xFF00FF00);
    expect(controller.objects[0].point, first.point);
    expect(controller.objects[2].lineKind, line.lineKind);
    expect(controller.objects[3].point, attached.point);
    expect(controller.objects[4].label, originalDistanceLabel);
    expect(controller.objects.last.color, 0xFF00FF00);
    controller.dispose();
  });

  testWidgets('constructed controller append publishes a user event', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await controller.setObjects(const []);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.point,
            onObjectCreated: (object) {
              key.currentState!.setObjects([
                ...key.currentState!.objects,
                object,
              ], notify: false);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(MathCanvas3D));
    await tester.pump();
    await tester.pump();
    expect(controller.objects, hasLength(1));
    expect(controller.lastChange?.source, MathCanvasChangeSource.user);
    controller.dispose();
  });

  testWidgets('3D view-only notifications do not invalidate scene writes', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    await controller.setObjects([Object3D.point(Point3D(1, 0, 0))]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final requestGeneration = controller.requestGeneration;
    key.currentState!.performToolCommand(ConstructionTool.showHideLabels);
    expect(controller.requestGeneration, requestGeneration);
    controller.dispose();
  });

  testWidgets('3D controller replacement publishes seeded initialization', (
    tester,
  ) async {
    final key = GlobalKey<MathCanvas3DState>();
    final point = Object3D.point(Point3D(1, 0, 0));
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 500, height: 400, child: MathCanvas3D(key: key)),
      ),
    );
    await tester.pump();
    key.currentState!.setObjects([point]);
    final controller = MathCanvas3DController();
    var events = 0;
    controller.addListener(() => events++);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(controller.objects.single.point, point.point);
    expect(
      controller.lastChange?.source,
      MathCanvasChangeSource.initialization,
    );
    expect(events, 1);
    controller.dispose();
  });

  testWidgets('3D first-frame view commits suppress stale initialization', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final changes = <MathCanvasChange<List<Object3D>>>[];
    controller.addListener(() {
      final change = controller.lastChange;
      if (change != null && !changes.contains(change)) changes.add(change);
    });
    const requestedCamera = Camera3D(
      target: Point3D(2, 3, 4),
      distance: 6,
      theta: 1.2,
      phi: 0.4,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(controller.setCamera(requestedCamera));
      unawaited(controller.setProjectionType(ProjectionType.perspective));
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();

    expect(key.currentState!.camera.target, requestedCamera.target);
    expect(controller.camera.target, requestedCamera.target);
    expect(key.currentState!.projectionType, ProjectionType.perspective);
    expect(controller.projectionType, ProjectionType.perspective);
    expect(
      changes.any(
        (change) => change.source == MathCanvasChangeSource.initialization,
      ),
      isFalse,
    );
    expect(controller.lastChange?.source, MathCanvasChangeSource.host);
    controller.dispose();
  });

  testWidgets('3D direct camera command suppresses stale initialization', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    final changes = <MathCanvasChange<List<Object3D>>>[];
    controller.addListener(() {
      final change = controller.lastChange;
      if (change != null && !changes.contains(change)) changes.add(change);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      key.currentState!.zoomIn();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();

    expect(changes, isNotEmpty);
    expect(changes.first.source, MathCanvasChangeSource.host);
    expect(
      changes.any(
        (change) => change.source == MathCanvasChangeSource.initialization,
      ),
      isFalse,
    );
    controller.dispose();
  });

  testWidgets('3D no-op first-frame view commands preserve initialization', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    var events = 0;
    MathCanvasChangeSource? sourceAtReady;
    controller.addListener(() => events++);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      key.currentState!.resetView();
      key.currentState!.setProjectionType(ProjectionType.parallel);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onReady: () => sourceAtReady = controller.lastChange?.source,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      controller.lastChange?.source,
      MathCanvasChangeSource.initialization,
    );
    expect(sourceAtReady, MathCanvasChangeSource.initialization);
    expect(events, 1);
    controller.dispose();
  });

  testWidgets('3D superseded first-frame view commits publish before failure', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final changes = <MathCanvasChange<List<Object3D>>>[];
    controller.addListener(() {
      final change = controller.lastChange;
      if (change != null && !changes.contains(change)) changes.add(change);
    });
    var viewportCalls = 0;
    Future<void>? cameraFirst;
    Future<void>? cameraSecond;
    Future<void>? projectionFirst;
    Future<void>? projectionSecond;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      cameraFirst = controller
          .setCamera(const Camera3D(target: Point3D(1, 0, 0)))
          .then<void>((_) {}, onError: (Object _, StackTrace __) {});
      cameraSecond = controller
          .setCamera(const Camera3D(target: Point3D(2, 0, 0)))
          .then<void>((_) {}, onError: (Object _, StackTrace __) {});
      projectionFirst = controller
          .setProjectionType(ProjectionType.perspective)
          .then<void>((_) {}, onError: (Object _, StackTrace __) {});
      projectionSecond = controller
          .setProjectionType(ProjectionType.parallel)
          .then<void>((_) {}, onError: (Object _, StackTrace __) {});
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            controller: controller,
            onViewportChange: () {
              viewportCalls++;
              if (viewportCalls == 2 || viewportCalls == 4) {
                throw StateError('superseded viewport callback failed');
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await Future.wait([
      cameraFirst!,
      cameraSecond!,
      projectionFirst!,
      projectionSecond!,
    ]);

    expect(changes.map((change) => change.source), [
      MathCanvasChangeSource.host,
      MathCanvasChangeSource.host,
    ]);
    expect(controller.camera.target, const Point3D(1, 0, 0));
    expect(controller.projectionType, ProjectionType.perspective);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D sibling first-build writes keep initialization committed', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final initialCamera = controller.committedCamera;
    const initialProjection = ProjectionType.parallel;
    Camera3D? cameraAtInitialization;
    ProjectionType? projectionAtInitialization;
    Camera3D? cameraAtReady;
    ProjectionType? projectionAtReady;
    Future<void>? cameraWrite;
    Future<void>? projectionWrite;
    var requested = false;
    void expectCamera(Camera3D? actual) {
      expect(actual?.target, initialCamera.target);
      expect(actual?.distance, initialCamera.distance);
      expect(actual?.theta, initialCamera.theta);
      expect(actual?.phi, initialCamera.phi);
    }

    controller.addListener(() {
      if (controller.lastChange?.source ==
          MathCanvasChangeSource.initialization) {
        cameraAtInitialization = controller.camera;
        projectionAtInitialization = controller.projectionType;
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            Expanded(
              child: MathCanvas3D(
                controller: controller,
                onReady: () {
                  cameraAtReady = controller.camera;
                  projectionAtReady = controller.projectionType;
                },
                onViewportChange: () =>
                    throw StateError('viewport callback failed'),
              ),
            ),
            Builder(
              builder: (context) {
                if (!requested) {
                  requested = true;
                  cameraWrite = controller
                      .setCamera(const Camera3D(target: Point3D(1, 0, 0)))
                      .then<void>(
                        (_) {},
                        onError: (Object _, StackTrace __) {},
                      );
                  projectionWrite = controller
                      .setProjectionType(ProjectionType.perspective)
                      .then<void>(
                        (_) {},
                        onError: (Object _, StackTrace __) {},
                      );
                }
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await Future.wait([cameraWrite!, projectionWrite!]);

    expectCamera(cameraAtInitialization);
    expect(projectionAtInitialization, initialProjection);
    expectCamera(cameraAtReady);
    expect(projectionAtReady, initialProjection);
    expectCamera(controller.camera);
    expect(controller.projectionType, initialProjection);
    expect(
      controller.lastChange?.source,
      MathCanvasChangeSource.initialization,
    );
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D first-build selection clear stays a host change', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final point = Object3D.point(Point3D.origin);
    controller.setObjects([point]);
    controller.adoptSelection(
      point,
      null,
      source: MathCanvasChangeSource.host,
      selectedObjectIndex: 0,
    );
    final key = GlobalKey<MathCanvas3DState>();
    MathCanvasChangeSource? sourceAtReady;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      key.currentState!.setTool(ConstructionTool.move);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MathCanvas3D(
          key: key,
          controller: controller,
          onReady: () => sourceAtReady = controller.lastChange?.source,
        ),
      ),
    );
    await tester.pump();

    expect(controller.selectedObject, isNull);
    expect(controller.lastChange?.source, MathCanvasChangeSource.host);
    expect(sourceAtReady, MathCanvasChangeSource.host);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets(
    '3D readiness protects view readback after an early host commit',
    (tester) async {
      final controller = MathCanvas3DController();
      final key = GlobalKey<MathCanvas3DState>();
      Future<void>? cameraWrite;
      Camera3D? cameraAtReady;
      Camera3D? cameraAtHostChange;
      var requested = false;
      var viewportCalls = 0;
      controller.addListener(() {
        if (controller.lastChange?.source == MathCanvasChangeSource.host) {
          cameraAtHostChange = controller.camera;
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        key.currentState!.setProjectionType(ProjectionType.perspective);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              Expanded(
                child: MathCanvas3D(
                  key: key,
                  controller: controller,
                  onReady: () => cameraAtReady = controller.camera,
                  onViewportChange: () {
                    viewportCalls++;
                    if (viewportCalls == 2) {
                      throw StateError('camera callback failed');
                    }
                  },
                ),
              ),
              Builder(
                builder: (context) {
                  if (!requested) {
                    requested = true;
                    cameraWrite = controller
                        .setCamera(const Camera3D(target: Point3D(1, 0, 0)))
                        .then<void>(
                          (_) {},
                          onError: (Object _, StackTrace __) {},
                        );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      await cameraWrite;

      expect(cameraAtReady?.target, Point3D.origin);
      expect(cameraAtHostChange?.target, Point3D.origin);
      expect(controller.camera.target, Point3D.origin);
      expect(controller.projectionType, ProjectionType.perspective);
      expect(controller.lastChange?.source, MathCanvasChangeSource.host);
      expect(tester.takeException(), isNull);
      controller.dispose();
    },
  );

  testWidgets('3D State view commits supersede matching pending requests', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    const requestedCamera = Camera3D(target: Point3D(2, 0, 0));
    Future<MathCanvasResult<void>>? cameraWrite;
    Future<MathCanvasResult<void>>? projectionWrite;
    var requested = false;
    var viewportCalls = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      key.currentState!.setCamera(requestedCamera);
      key.currentState!.setProjectionType(ProjectionType.perspective);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            Expanded(
              child: MathCanvas3D(
                key: key,
                controller: controller,
                onViewportChange: () {
                  viewportCalls++;
                  if (viewportCalls > 2) {
                    throw StateError('superseded viewport callback ran');
                  }
                },
              ),
            ),
            Builder(
              builder: (context) {
                if (!requested) {
                  requested = true;
                  cameraWrite = controller.setCamera(requestedCamera);
                  projectionWrite = controller.setProjectionType(
                    ProjectionType.perspective,
                  );
                }
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await Future.wait([cameraWrite!, projectionWrite!]);

    expect(viewportCalls, 2);
    expect(controller.camera.target, requestedCamera.target);
    expect(controller.projectionType, ProjectionType.perspective);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D reentrant State view writes replace applying readback', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    const firstCamera = Camera3D(target: Point3D(1, 0, 0));
    const replacementCamera = Camera3D(target: Point3D(2, 0, 0));
    var replaceCamera = false;
    var replaceProjection = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onViewportChange: () {
              if (replaceCamera) {
                replaceCamera = false;
                key.currentState!.setCamera(replacementCamera);
              } else if (replaceProjection) {
                replaceProjection = false;
                key.currentState!.setProjectionType(ProjectionType.parallel);
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();

    replaceCamera = true;
    await controller.setCamera(firstCamera);
    replaceProjection = true;
    await controller.setProjectionType(ProjectionType.perspective);

    expect(key.currentState!.camera.target, replacementCamera.target);
    expect(controller.camera.target, replacementCamera.target);
    expect(key.currentState!.projectionType, ProjectionType.parallel);
    expect(controller.projectionType, ProjectionType.parallel);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  test(
    '3D detached remapping keeps coincident object selection channel',
    () async {
      final controller = MathCanvas3DController();
      final point = Object3D.point(Point3D.origin)
          .copyWith(documentId: 'shared-id');
      final line = Object3D.line(
        Point3D.origin,
        const Point3D(1, 0, 0),
      ).copyWith(documentId: 'shared-id');
      await controller.setObjects([point]);
      controller.adoptSelection(
        point,
        point,
        source: MathCanvasChangeSource.host,
        selectedObjectIndex: 0,
        selectedPointIndex: 0,
      );

      await controller.setObjects([line]);

      expect(controller.selectedObject?.type, Object3DType.line);
      expect(controller.selectedPoint, isNull);
      controller.dispose();
    },
  );

  testWidgets(
    '3D mounted remapping keeps coincident object selection channel',
    (tester) async {
      final controller = MathCanvas3DController();
      final point = Object3D.point(Point3D.origin)
          .copyWith(documentId: 'shared-id');
      final line = Object3D.line(
        Point3D.origin,
        const Point3D(1, 0, 0),
      ).copyWith(documentId: 'shared-id');
      await controller.setObjects([point]);
      controller.adoptSelection(
        point,
        point,
        source: MathCanvasChangeSource.host,
        selectedObjectIndex: 0,
        selectedPointIndex: 0,
      );
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();

      await controller.setObjects([line]);

      expect(controller.selectedObject?.type, Object3DType.line);
      expect(controller.selectedPoint, isNull);
      expect(key.currentState!.selectedObject?.type, Object3DType.line);
      expect(key.currentState!.selectedPoint, isNull);
      expect(tester.takeException(), isNull);
      controller.dispose();
    },
  );

  testWidgets('3D swapped ready canvas protects pending view readback', (
    tester,
  ) async {
    final firstController = MathCanvas3DController();
    final nextController = MathCanvas3DController();
    await nextController.setCamera(const Camera3D(target: Point3D(1, 0, 0)));
    var swapped = false;
    var issueRequest = false;
    late StateSetter rebuildHost;
    Future<void>? write;
    Camera3D? readbackDuringBuild;
    Object? failure;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            return Column(
              children: [
                Expanded(
                  child: MathCanvas3D(
                    controller: swapped ? nextController : firstController,
                    onViewportChange: () =>
                        throw StateError('viewport callback failed'),
                  ),
                ),
                Builder(
                  builder: (context) {
                    if (issueRequest) {
                      issueRequest = false;
                      write = nextController
                          .setCamera(const Camera3D(target: Point3D(2, 0, 0)))
                          .then<void>(
                            (_) {},
                            onError: (Object error, StackTrace _) =>
                                failure = error,
                          );
                      readbackDuringBuild = nextController.camera;
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pump();
    swapped = true;
    issueRequest = true;
    rebuildHost(() {});
    await tester.pump();
    await write;

    expect(readbackDuringBuild?.target, const Point3D(1, 0, 0));
    expect(nextController.camera.target, const Point3D(1, 0, 0));
    expect(failure, isA<StateError>());
    expect(tester.takeException(), isNull);
    firstController.dispose();
    nextController.dispose();
  });

  testWidgets('3D committed camera echo cancels a pending normalized write', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    var issueWrites = false;
    late StateSetter rebuildHost;
    Future<MathCanvasResult<void>>? pendingWrite;
    Future<MathCanvasResult<void>>? echoWrite;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (issueWrites) {
              issueWrites = false;
              pendingWrite = controller.setCamera(const Camera3D(distance: 20));
              echoWrite = controller.setCamera(controller.camera);
            }
            return SizedBox(
              width: 500,
              height: 400,
              child: MathCanvas3D(
                key: key,
                controller: controller,
                initialCamera: const Camera3D(distance: 0.1),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    issueWrites = true;
    rebuildHost(() {});
    await tester.pump();

    expect((await pendingWrite!).isSuccess, isTrue);
    expect((await echoWrite!).isSuccess, isTrue);
    expect(controller.camera.distance, 0.1);
    expect(key.currentState!.camera.distance, 0.1);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D committed camera echo restores an applying write', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await controller.setCamera(const Camera3D(distance: 12));
    Future<MathCanvasResult<void>>? echoWrite;
    var viewportCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            onViewportChange: () {
              viewportCalls++;
              echoWrite = controller.setCamera(controller.committedCamera);
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      (await controller.setCamera(const Camera3D(distance: 20))).isSuccess,
      isTrue,
    );
    expect((await echoWrite!).isSuccess, isTrue);
    expect(controller.camera.distance, 12);
    expect(controller.committedCamera.distance, 12);
    expect(key.currentState!.camera.distance, 12);
    expect(viewportCalls, 2);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D state echoes do not duplicate committed view events', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    var echoCamera = true;
    var echoProjection = true;
    var cameraHostEvents = 0;
    var projectionHostEvents = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    controller.addListener(() {
      if (controller.lastChange?.source != MathCanvasChangeSource.host) return;
      if (controller.camera.distance == 9 &&
          controller.projectionType == ProjectionType.parallel) {
        cameraHostEvents++;
        if (echoCamera) {
          echoCamera = false;
          key.currentState!.setCamera(const Camera3D(distance: 9));
        }
      } else if (controller.projectionType == ProjectionType.perspective) {
        projectionHostEvents++;
        if (echoProjection) {
          echoProjection = false;
          key.currentState!.setProjectionType(ProjectionType.perspective);
        }
      }
    });

    await controller.setCamera(const Camera3D(distance: 9));
    await controller.setProjectionType(ProjectionType.perspective);

    expect(cameraHostEvents, 1);
    expect(projectionHostEvents, 1);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  test(
    '3D detached replacement clears ambiguous selected occurrence',
    () async {
      final controller = MathCanvas3DController();
      final selected = Object3D.point(Point3D.origin);
      final other = Object3D.point(const Point3D(1, 0, 0));
      await controller.setObjects([selected, other]);
      controller.adoptSelection(
        selected,
        null,
        source: MathCanvasChangeSource.host,
        selectedObjectIndex: 0,
      );

      await controller.setObjects([other, selected.immutableCopy(), selected]);

      expect(controller.selectedObject, isNull);
      controller.dispose();
    },
  );

  testWidgets('3D mounted replacement clears ambiguous selected occurrence', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final selected = Object3D.point(Point3D.origin);
    final other = Object3D.point(const Point3D(1, 0, 0));
    await controller.setObjects([selected, other]);
    controller.adoptSelection(
      selected,
      null,
      source: MathCanvasChangeSource.host,
      selectedObjectIndex: 0,
    );
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();

    await controller.setObjects([other, selected.immutableCopy(), selected]);

    expect(controller.selectedObject, isNull);
    expect(key.currentState!.selectedObject, isNull);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('failed first-frame view writes still publish initialization', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    Future<void>? cameraWrite;
    Future<void>? projectionWrite;
    Object? cameraFailure;
    Object? projectionFailure;
    Camera3D? cameraAtInitialization;
    ProjectionType? projectionAtInitialization;
    Camera3D? cameraAtReady;
    ProjectionType? projectionAtReady;
    controller.addListener(() {
      if (controller.lastChange?.source ==
          MathCanvasChangeSource.initialization) {
        cameraAtInitialization = controller.camera;
        projectionAtInitialization = controller.projectionType;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      cameraWrite = controller
          .setCamera(const Camera3D(target: Point3D(1, 0, 0)))
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace _) => cameraFailure = error,
          );
      projectionWrite = controller
          .setProjectionType(ProjectionType.perspective)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace _) => projectionFailure = error,
          );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            controller: controller,
            onReady: () {
              cameraAtReady = controller.camera;
              projectionAtReady = controller.projectionType;
            },
            onViewportChange: () =>
                throw StateError('viewport callback failed'),
          ),
        ),
      ),
    );
    await tester.pump();
    await cameraWrite;
    await projectionWrite;

    expect(cameraFailure, isA<StateError>());
    expect(projectionFailure, isA<StateError>());
    expect(cameraAtInitialization?.target, Point3D.origin);
    expect(projectionAtInitialization, ProjectionType.parallel);
    expect(cameraAtReady?.target, Point3D.origin);
    expect(projectionAtReady, ProjectionType.parallel);
    expect(
      controller.lastChange?.source,
      MathCanvasChangeSource.initialization,
    );
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('3D formula replacement publishes only the completed scene', (
    tester,
  ) async {
    final first = Object3D.point(Point3D(1, 0, 0))
        .copyWith(formulaRowId: 'row-1');
    final replacement = Object3D.point(Point3D(2, 0, 0))
        .copyWith(formulaRowId: 'row-1');
    final reentrant = Object3D.point(Point3D(3, 0, 0));
    final controller = MathCanvas3DController();
    await controller.setObjects([first]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 500,
          height: 400,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            initialObjects: [first],
          ),
        ),
      ),
    );
    await tester.pump();
    var replacedReentrantly = false;
    controller.addListener(() {
      if (!replacedReentrantly) {
        replacedReentrantly = true;
        unawaited(controller.setObjects([reentrant]));
      }
    });
    key.currentState!.replaceFormulaObjects([replacement]);
    expect(replacedReentrantly, isTrue);
    expect(controller.objects.single.point, reentrant.point);
    expect(key.currentState!.objects.single.point, reentrant.point);
    controller.dispose();
  });

  testWidgets('formula replacement retains an unchanged selected point', (
    tester,
  ) async {
    final point = Object3D.point(Point3D.origin);
    final controller = MathCanvas3DController();
    await controller.setObjects([point]);
    final key = GlobalKey<MathCanvas3DState>();
    var selectionCallbacks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            initialObjects: [point],
            currentTool: ConstructionTool.move,
            onSelectionChanged: (_) => selectionCallbacks++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.selectedPoint, isNotNull);
    final callbacksBefore = selectionCallbacks;
    key.currentState!.replaceFormulaObjects(const []);
    expect(selectionCallbacks, callbacksBefore);
    expect(key.currentState!.selectedPoint, isNotNull);
    controller.dispose();
  });

  testWidgets('document IDs preserve the selected duplicate point on remount', (
    tester,
  ) async {
    final duplicate = Object3D.point(Point3D.origin);
    final controller = MathCanvas3DController();
    await controller.setObjects([duplicate, duplicate]);
    final firstKey = GlobalKey<MathCanvas3DState>();
    Widget canvas(GlobalKey<MathCanvas3DState> key) => MaterialApp(
      home: SizedBox(
        width: 800,
        height: 600,
        child: MathCanvas3D(
          key: key,
          controller: controller,
          currentTool: ConstructionTool.move,
        ),
      ),
    );

    await tester.pumpWidget(canvas(firstKey));
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(firstKey.currentState!.selectedPoint, isNotNull);
    // Resolving document metadata assigns distinct IDs to structurally equal
    // objects. The hit test selected the second occurrence at the tie.
    final attachments = firstKey.currentState!.documentPointAttachments;
    expect(attachments, isEmpty);
    final selectedId = firstKey.currentState!.selectedPoint!.documentId;
    expect(selectedId, isNotEmpty);
    expect(controller.selectedPoint?.documentId, selectedId);

    final secondKey = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(canvas(secondKey));
    await tester.pump();
    expect(secondKey.currentState!.selectedPoint?.documentId, selectedId);
    expect(controller.selectedPoint?.documentId, selectedId);
    controller.dispose();
  });

  testWidgets('selection occurrence survives remount before ID assignment', (
    tester,
  ) async {
    final duplicate = Object3D.point(Point3D.origin);
    final trailing = Object3D.point(Point3D(2, 0, 0));
    final controller = MathCanvas3DController();
    await controller.setObjects([duplicate, duplicate, trailing]);
    Widget canvas(GlobalKey<MathCanvas3DState> key) => MaterialApp(
      home: SizedBox(
        width: 800,
        height: 600,
        child: MathCanvas3D(
          key: key,
          controller: controller,
          currentTool: ConstructionTool.move,
        ),
      ),
    );
    final firstKey = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(canvas(firstKey));
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(firstKey.currentState!.selectedPoint, isNotNull);
    expect(
      firstKey.currentState!.objects[1],
      firstKey.currentState!.selectedPoint,
    );
    expect(controller.selectedPoint?.documentId, isEmpty);

    final secondKey = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(canvas(secondKey));
    await tester.pump();
    final attachments = secondKey.currentState!.documentPointAttachments;
    expect(attachments, isEmpty);
    expect(
      secondKey.currentState!.selectedPoint?.documentId,
      secondKey.currentState!.objects[1].documentId,
    );
    expect(
      controller.selectedPoint?.documentId,
      secondKey.currentState!.objects[1].documentId,
    );
    controller.dispose();
  });

  testWidgets('deleting selected duplicate occurrence clears selection', (
    tester,
  ) async {
    final duplicate = Object3D.point(Point3D.origin);
    final trailing = Object3D.point(Point3D(2, 0, 0));
    final controller = MathCanvas3DController();
    await controller.setObjects([duplicate, duplicate, trailing]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.move,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(key.currentState!.objects.length, 3);
    expect(key.currentState!.objects[1], key.currentState!.selectedPoint);

    final result = await controller.setObjects([
      controller.objects.first,
      controller.objects.last,
    ]);
    await tester.pump();
    expect(result.isSuccess, isTrue);
    expect(key.currentState!.selectedPoint, isNull);
    expect(controller.selectedPoint, isNull);
    controller.dispose();
  });

  test(
    'detached controller clears deleted anonymous duplicate selection',
    () async {
      final duplicate = Object3D.point(Point3D.origin);
      final trailing = Object3D.point(Point3D(2, 0, 0));
      final controller = MathCanvas3DController();
      await controller.setObjects([duplicate, duplicate, trailing]);
      controller.adoptSelection(
        duplicate,
        duplicate,
        source: MathCanvasChangeSource.user,
        selectedObjectIndex: 1,
        selectedPointIndex: 1,
      );
      final result = await controller.setObjects([
        controller.objects.first,
        controller.objects.last,
      ]);
      expect(result.isSuccess, isTrue);
      expect(controller.selectedPoint, isNull);
      expect(controller.selectedObject, isNull);
      controller.dispose();
    },
  );

  test('duplicate document IDs do not transfer deleted selection', () async {
    final duplicate = Object3D.point(Point3D.origin)
        .copyWith(documentId: 'duplicate');
    final trailing = Object3D.point(Point3D(2, 0, 0));
    final controller = MathCanvas3DController();
    await controller.setObjects([duplicate, duplicate, trailing]);
    controller.adoptSelection(
      duplicate,
      duplicate,
      source: MathCanvasChangeSource.user,
      selectedObjectIndex: 1,
      selectedPointIndex: 1,
    );

    final result = await controller.setObjects([
      controller.objects.first,
      controller.objects.last,
    ]);
    expect(result.isSuccess, isTrue);
    expect(controller.selectedPoint, isNull);
    expect(controller.selectedObject, isNull);
    controller.dispose();
  });

  testWidgets('deleting duplicate occurrence clears even when sibling shifts', (
    tester,
  ) async {
    final duplicate = Object3D.point(Point3D.origin);
    final controller = MathCanvas3DController();
    await controller.setObjects([duplicate, duplicate]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.move,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(
      identical(key.currentState!.selectedPoint, key.currentState!.objects[1]),
      isTrue,
    );

    var result = await controller.setObjects([
      controller.objects[0],
      controller.objects[1],
      duplicate,
    ]);
    await tester.pump();
    expect(result.isSuccess, isTrue);
    expect(
      identical(key.currentState!.selectedPoint, key.currentState!.objects[1]),
      isTrue,
    );

    result = await controller.setObjects([
      controller.objects[0],
      controller.objects[2],
    ]);
    await tester.pump();
    expect(result.isSuccess, isTrue);
    expect(key.currentState!.selectedPoint, isNull);
    expect(controller.selectedPoint, isNull);
    controller.dispose();
  });

  test(
    'detached selection clears when identical sibling shifts into its slot',
    () async {
      final duplicate = Object3D.point(Point3D.origin);
      final controller = MathCanvas3DController();
      await controller.setObjects([duplicate, duplicate]);
      controller.adoptSelection(
        duplicate,
        duplicate,
        source: MathCanvasChangeSource.user,
        selectedObjectIndex: 1,
        selectedPointIndex: 1,
      );
      var result = await controller.setObjects([
        controller.objects[0],
        controller.objects[1],
        duplicate,
      ]);
      expect(result.isSuccess, isTrue);

      result = await controller.setObjects([
        controller.objects[0],
        controller.objects[2],
      ]);
      expect(result.isSuccess, isTrue);
      expect(controller.selectedPoint, isNull);
      expect(controller.selectedObject, isNull);
      controller.dispose();
    },
  );

  test('selection adoption infers exact duplicate occurrence', () async {
    final duplicate = Object3D.point(Point3D.origin);
    final controller = MathCanvas3DController();
    await controller.setObjects([duplicate, duplicate]);
    final selectedOccurrence = controller.objects[1];
    var selectionChanges = 0;
    controller.addListener(() => selectionChanges++);
    controller.adoptSelection(
      null,
      selectedOccurrence,
      source: MathCanvasChangeSource.user,
    );
    expect(controller.selectedPointIndexIn(controller.objects), 1);
    expect(selectionChanges, 1);
    controller.adoptSelection(
      null,
      selectedOccurrence,
      source: MathCanvasChangeSource.user,
    );
    expect(selectionChanges, 1);

    final result = await controller.setObjects([controller.objects.first]);
    expect(result.isSuccess, isTrue);
    expect(controller.selectedPoint, isNull);
    controller.dispose();
  });

  test(
    'ambiguous adopted selection clears when duplicate occurrence is removed',
    () async {
      final first = Object3D.point(Point3D.origin);
      final second = Object3D.point(Point3D.origin);
      final controller = MathCanvas3DController();
      await controller.setObjects([first, second]);
      controller.adoptSelection(
        null,
        second,
        source: MathCanvasChangeSource.user,
      );

      final result = await controller.setObjects([controller.objects.first]);
      expect(result.isSuccess, isTrue);
      expect(controller.selectedPoint, isNull);
      controller.dispose();
    },
  );

  testWidgets(
    'ambiguous controller selection readback matches mounted canvas',
    (tester) async {
      final first = Object3D.point(Point3D.origin);
      final second = Object3D.point(Point3D.origin);
      final controller = MathCanvas3DController();
      await controller.setObjects([first, second]);
      controller.adoptSelection(
        null,
        second,
        source: MathCanvasChangeSource.user,
      );
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();
      expect(controller.selectedPoint, isNull);
      expect(key.currentState!.selectedPoint, isNull);
      controller.dispose();
    },
  );

  testWidgets('formula style update retains the selected duplicate point', (
    tester,
  ) async {
    final formula = Object3D.point(Point3D.origin)
        .copyWith(formulaRowId: 'row', color: 0xFFFF0000);
    final controller = MathCanvas3DController();
    await controller.setObjects([formula, formula]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            currentTool: ConstructionTool.move,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();
    expect(
      identical(key.currentState!.selectedPoint, key.currentState!.objects[1]),
      isTrue,
    );

    key.currentState!.setFormulaColor('row', 0xFF00FF00);
    expect(
      identical(key.currentState!.selectedPoint, key.currentState!.objects[1]),
      isTrue,
    );
    expect(controller.selectedPointIndexIn(controller.objects), 1);
    controller.dispose();
  });

  test('explicit selection index must identify the supplied object', () async {
    final existing = Object3D.point(Point3D.origin);
    final different = Object3D.point(Point3D(1, 0, 0));
    final controller = MathCanvas3DController();
    await controller.setObjects([existing]);
    controller.adoptSelection(
      null,
      different,
      source: MathCanvasChangeSource.host,
      selectedPointIndex: 0,
    );
    expect(controller.selectedPoint, isNull);
    controller.dispose();
  });

  test(
    'camera seed and adoption report invalid input without changing view',
    () {
      final controller = MathCanvas3DController();
      const invalidCamera = Camera3D(distance: double.nan);
      controller.seedCamera(invalidCamera);
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      expect(controller.lastError?.field, 'camera');
      expect(controller.hasCamera, isFalse);

      controller.adoptCamera(
        invalidCamera,
        source: MathCanvasChangeSource.host,
      );
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      expect(controller.lastError?.field, 'camera');
      expect(controller.hasCamera, isFalse);
      controller.dispose();
    },
  );

  test('camera seed and adoption store the canvas-normalized view', () {
    const camera = Camera3D(distance: 0.05, phi: 2);
    final seeded = MathCanvas3DController();
    seeded.seedCamera(camera);
    expect(seeded.camera.distance, 0.1);
    expect(seeded.camera.phi, closeTo(math.pi * 0.49, 1e-12));
    seeded.dispose();

    final adopted = MathCanvas3DController();
    adopted.adoptCamera(camera, source: MathCanvasChangeSource.host);
    expect(adopted.camera.distance, 0.1);
    expect(adopted.committedCamera.distance, 0.1);
    expect(adopted.camera.phi, closeTo(math.pi * 0.49, 1e-12));
    adopted.dispose();

    final distant = MathCanvas3DController();
    distant.seedCamera(const Camera3D(distance: 2000));
    expect(distant.camera.distance, 2000);
    distant.adoptCamera(
      const Camera3D(distance: 2500),
      source: MathCanvasChangeSource.host,
    );
    expect(distant.camera.distance, 2500);
    distant.dispose();
  });

  test(
    'singular camera position is rejected without changing the view',
    () async {
      const singular = Camera3D(
        target: Point3D(1e20, 1e20, 1e20),
        distance: 10,
      );
      final controller = MathCanvas3DController();
      expect(
        (await controller.setCamera(singular)).error?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      expect(controller.hasCamera, isFalse);
      controller.seedCamera(singular);
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      expect(controller.hasCamera, isFalse);
      controller.adoptCamera(singular, source: MathCanvasChangeSource.host);
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.invalidInput,
      );
      expect(controller.hasCamera, isFalse);
      controller.dispose();
    },
  );

  testWidgets('canvas rejects a camera whose position rounds to its target', (
    tester,
  ) async {
    const singular = Camera3D(target: Point3D(1e20, 1e20, 1e20), distance: 10);
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final priorCamera = key.currentState!.camera;
    key.currentState!.setCamera(singular);
    expect(key.currentState!.camera.target, priorCamera.target);
    expect(key.currentState!.camera.distance, priorCamera.distance);
    expect(key.currentState!.camera.theta, priorCamera.theta);
    expect(key.currentState!.camera.phi, priorCamera.phi);
    expect(
      controller.lastError?.category,
      MathCanvasErrorCategory.invalidInput,
    );
    controller.dispose();
  });

  testWidgets('camera interaction and initial clamping reject singular views', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    key.currentState!.setCamera(
      const Camera3D(
        target: Point3D(0, 1e16, 0),
        theta: 0,
        phi: 0,
        distance: 1.1,
      ),
    );
    expect(key.currentState!.camera.distance, 1.1);
    key.currentState!.zoomIn();
    expect(key.currentState!.camera.distance, 1.1);
    expect(controller.camera.distance, 1.1);

    final invalidController = MathCanvas3DController();
    final invalidKey = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: invalidKey,
            controller: invalidController,
            initialCamera: const Camera3D(
              target: Point3D(0, 1e20, 0),
              theta: 0,
              phi: 0,
              distance: 20000,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      invalidController.lastError?.category,
      MathCanvasErrorCategory.invalidInput,
    );
    expect(invalidKey.currentState!.camera.distance, isNot(1000));
    controller.dispose();
    invalidController.dispose();
  });

  testWidgets('view direction validates the retained 0.1 camera distance', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            controller: controller,
            initialCamera: const Camera3D(
              target: Point3D(2e15, 2e15, 0),
              distance: 0.1,
              theta: 0,
              phi: 0.5,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final priorPhi = key.currentState!.camera.phi;
    key.currentState!.performToolCommand(ConstructionTool.viewDirection);
    await tester.pumpAndSettle();
    await tester.tap(find.text('正视 xOz'));
    await tester.pumpAndSettle();
    expect(key.currentState!.camera.distance, 0.1);
    expect(key.currentState!.camera.phi, priorPhi);
    expect(controller.camera.phi, priorPhi);
    controller.dispose();
  });

  testWidgets(
    'valid controller camera above initial cap mounts without error',
    (tester) async {
      final controller = MathCanvas3DController();
      controller.seedCamera(
        const Camera3D(
          target: Point3D(0, 1e20, 0),
          distance: 20000,
          theta: 0,
          phi: 0,
        ),
      );
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(key: key, controller: controller),
          ),
        ),
      );
      await tester.pump();
      expect(controller.lastError, isNull);
      expect(key.currentState!.camera.distance, 20000);
      expect(controller.committedCamera.distance, 20000);
      controller.dispose();
    },
  );

  test('camera with non-finite view matrix is rejected', () async {
    final controller = MathCanvas3DController();
    const overflowCamera = Camera3D(
      target: Point3D(1.3e308, 1.3e308, 0),
      distance: 1e307,
      theta: math.pi / 4,
      phi: 0,
    );
    final result = await controller.setCamera(overflowCamera);
    expect(result.error?.category, MathCanvasErrorCategory.invalidInput);
    expect(controller.hasCamera, isFalse);
    controller.dispose();
  });

  testWidgets('fitToView rejects a non-finite fitted view matrix', (
    tester,
  ) async {
    const camera = Camera3D(theta: math.pi / 4, phi: 0, distance: 10);
    final controller = MathCanvas3DController();
    await controller.setCamera(camera);
    await controller.setObjects([
      Object3D.point(Point3D(1.3e308, 1.3e308, 1e306)),
      Object3D.point(Point3D(1.3e308, 1.3e308, -1e306)),
    ]);
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(key: key, controller: controller),
        ),
      ),
    );
    await tester.pump();
    final prior = key.currentState!.camera;
    key.currentState!.fitToView();
    expect(key.currentState!.camera.target, prior.target);
    expect(key.currentState!.camera.distance, prior.distance);
    expect(controller.camera.target, prior.target);
    expect(controller.camera.distance, prior.distance);
    controller.dispose();
  });

  testWidgets('controlled remount retains camera distance above initial cap', (
    tester,
  ) async {
    final controller = MathCanvas3DController();
    final firstKey = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(key: firstKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    firstKey.currentState!.setCamera(const Camera3D(distance: 2000));
    expect(firstKey.currentState!.camera.distance, 2000);
    expect(controller.camera.distance, 2000);

    final secondKey = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(key: secondKey, controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(secondKey.currentState!.camera.distance, 2000);
    expect(controller.committedCamera.distance, 2000);
    controller.dispose();
  });

  testWidgets(
    'uncontrolled canvas clears removed repeated-reference selection',
    (tester) async {
      final point = Object3D.point(Point3D.origin);
      final key = GlobalKey<MathCanvas3DState>();
      final selectionChanges = <Object3D?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(
              key: key,
              initialObjects: [point, point],
              currentTool: ConstructionTool.move,
              onSelectionChanged: selectionChanges.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(identical(key.currentState!.selectedPoint, point), isTrue);

      key.currentState!.setObjects([point]);
      expect(key.currentState!.selectedPoint, isNull);
      expect(selectionChanges.last, isNull);
    },
  );

  testWidgets(
    'uncontrolled repeated-reference prefix append clears selection',
    (tester) async {
      final point = Object3D.point(Point3D.origin);
      final extra = Object3D.point(Point3D(2, 0, 0));
      final selections = <Object3D?>[];
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(
              key: key,
              initialObjects: [point, point],
              currentTool: ConstructionTool.move,
              onSelectionChanged: selections.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(identical(key.currentState!.selectedPoint, point), isTrue);

      key.currentState!.setObjects([point, point, extra]);
      final attachments = key.currentState!.documentPointAttachments;
      expect(attachments, isEmpty);
      expect(key.currentState!.selectedPoint, isNull);
      expect(selections.last, isNull);
    },
  );

  testWidgets(
    'formula replacement does not transfer repeated-reference selection',
    (tester) async {
      final formula = Object3D.point(Point3D.origin)
          .copyWith(documentId: 'same', formulaRowId: 'row');
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(
              key: key,
              initialObjects: [formula, formula],
              currentTool: ConstructionTool.move,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(key.currentState!.selectedPoint, isNotNull);

      key.currentState!.replaceFormulaObjects([formula]);
      expect(key.currentState!.selectedPoint, isNull);
    },
  );

  testWidgets('uncontrolled repeated-reference tail removal clears selection', (
    tester,
  ) async {
    final point = Object3D.point(Point3D.origin);
    final extra = Object3D.point(const Point3D(3, 0, 0));
    final selections = <Object3D?>[];
    final key = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MathCanvas3D(
            key: key,
            initialObjects: [point, point, extra],
            currentTool: ConstructionTool.move,
            onSelectionChanged: selections.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
    await tester.pump();

    key.currentState!.setObjects([point, point]);
    key.currentState!.documentPointAttachments;
    expect(key.currentState!.selectedPoint, isNull);
    expect(selections.last, isNull);
  });

  testWidgets(
    'formula replacement preserves controlled duplicate selection index',
    (tester) async {
      final point = Object3D.point(Point3D.origin)
          .copyWith(documentId: 'point');
      final controller = MathCanvas3DController();
      await controller.setObjects([point]);
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              currentTool: ConstructionTool.move,
            ),
          ),
        ),
      );
      await tester.pump();
      await controller.setObjects([point, point]);
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(controller.selectedPointIndexIn(controller.objects), 1);

      key.currentState!.replaceFormulaObjects(const []);
      expect(controller.selectedPointIndexIn(controller.objects), 1);
      controller.dispose();
    },
  );

  testWidgets(
    'formula removal preserves selected repeated-reference suffix slot',
    (tester) async {
      final formula = Object3D.point(Point3D(50, 0, 0))
          .copyWith(documentId: 'formula-point', formulaRowId: 'formula-row');
      final point = Object3D.point(Point3D.origin)
          .copyWith(documentId: 'constructed-point');
      final controller = MathCanvas3DController();
      await controller.setObjects([formula, point, point]);
      final key = GlobalKey<MathCanvas3DState>();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              currentTool: ConstructionTool.move,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pump();
      expect(controller.selectedPointIndexIn(controller.objects), 2);

      key.currentState!.replaceFormulaObjects(const []);
      expect(controller.selectedPointIndexIn(controller.objects), 1);
      controller.dispose();
    },
  );

  test(
    'document metadata adoption rejects scene replacement and invalid geometry',
    () async {
      final first = Object3D.point(Point3D(1, 0, 0));
      final second = Object3D.point(Point3D(2, 0, 0));
      final controller = MathCanvas3DController();
      await controller.setObjects([first, second]);
      controller.adoptSelection(
        null,
        controller.objects.first,
        source: MathCanvasChangeSource.user,
        selectedPointIndex: 0,
      );

      controller.adoptObjectDocumentMetadata([
        first.copyWith(documentId: 'first-id'),
        second.copyWith(documentId: 'second-id'),
      ]);
      expect(controller.selectedPoint?.documentId, 'first-id');

      controller.adoptObjectDocumentMetadata([second]);
      expect(controller.objects.map((object) => object.point), [
        first.point,
        second.point,
      ]);
      expect(controller.selectedPoint?.point, first.point);
      expect(
        controller.lastError?.category,
        MathCanvasErrorCategory.invalidInput,
      );

      controller.adoptObjectDocumentMetadata([
        Object3D.point(const Point3D(double.nan, 0, 0)),
        second,
      ]);
      expect(controller.objects.first.point, first.point);
      expect(controller.selectedPoint?.point, first.point);
      controller.dispose();

      final noSelection = MathCanvas3DController();
      await noSelection.setObjects([first, second]);
      noSelection.adoptObjectDocumentMetadata([
        first.copyWith(documentId: 'first-id'),
        second.copyWith(documentId: 'second-id'),
      ]);
      expect(noSelection.selectedPoint, isNull);
      expect(noSelection.selectedObject, isNull);
      noSelection.dispose();
    },
  );

  test('3D initialization event snapshots caller objects immutably', () {
    final controller = MathCanvas3DController();
    final objects = [Object3D.point(Point3D(1, 2, 3))];
    controller.publishInitialization(objects);
    objects.clear();
    expect(
      controller.lastChange!.source,
      MathCanvasChangeSource.initialization,
    );
    expect(controller.lastChange!.value, hasLength(1));
    expect(() => controller.lastChange!.value.clear(), throwsUnsupportedError);
    controller.dispose();
  });

  testWidgets('unattached controller notifications are deferred during build', (
    tester,
  ) async {
    final controller2D = MathCanvasController();
    final controller3D = MathCanvas3DController();
    late StateSetter rebuildHost;
    var writeDuringBuild = false;
    controller2D.addListener(() => rebuildHost(() {}));
    controller3D.addListener(() => rebuildHost(() {}));
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildHost = setState;
            if (writeDuringBuild) {
              writeDuringBuild = false;
              unawaited(controller2D.setExpression('5*x'));
              unawaited(
                controller3D.setObjects([Object3D.point(Point3D(5, 0, 0))]),
              );
            }
            return const SizedBox.expand();
          },
        ),
      ),
    );
    writeDuringBuild = true;
    rebuildHost(() {});
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller2D.expression, '5*x');
    expect(controller3D.objects.single.point, const Point3D(5, 0, 0));
    controller2D.dispose();
    controller3D.dispose();
  });

  test('3D controller snapshots nested geometry immutably', () async {
    final vertices = [Point3D(1, 2, 3), Point3D(4, 5, 6), Point3D(7, 8, 9)];
    final indices = [0, 1, 2];
    final object = Object3D.surface(vertices: vertices, indices: indices);
    final controller = MathCanvas3DController();
    await controller.setObjects([object]);
    vertices.add(Point3D(10, 11, 12));
    indices.add(0);
    expect(controller.objects.single.vertices, hasLength(3));
    expect(controller.objects.single.indices, [0, 1, 2]);
    expect(
      () => controller.lastChange!.value.single.vertices.clear(),
      throwsUnsupportedError,
    );
    controller.dispose();
  });

  test(
    'reentrant 3D controller writes leave the latest value committed',
    () async {
      final controller = MathCanvas3DController();
      final first = Object3D.point(Point3D(1, 0, 0));
      final second = Object3D.point(Point3D(2, 0, 0));
      var wroteSecond = false;
      controller.addListener(() {
        if (!wroteSecond &&
            controller.lastChange?.value.first.point == first.point) {
          wroteSecond = true;
          controller.setObjects([second]);
        }
      });
      await controller.setObjects([first]);
      expect(controller.objects.single.point, second.point);
      controller.dispose();
    },
  );

  testWidgets(
    '3D legacy callbacks retain their scene snapshot during reentrancy',
    (tester) async {
      final controller = MathCanvas3DController();
      final key = GlobalKey<MathCanvas3DState>();
      final first = Object3D.point(Point3D(1, 0, 0));
      final second = Object3D.point(Point3D(2, 0, 0));
      final callbackSnapshots = <List<Object3D>>[];
      var reentered = false;
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 500,
            height: 400,
            child: MathCanvas3D(
              key: key,
              controller: controller,
              onSceneChanged: () {
                if (!reentered &&
                    controller.objects.single.point == first.point) {
                  reentered = true;
                  key.currentState!.setObjects([second]);
                }
              },
              onSceneUpdated: callbackSnapshots.add,
            ),
          ),
        ),
      );
      await tester.pump();
      key.currentState!.setObjects([first]);
      expect(controller.objects.single.point, second.point);
      expect(callbackSnapshots.map((scene) => scene.single.point), [
        second.point,
        second.point,
      ]);
      expect(controller.lastChange?.value.single.point, second.point);
      controller.dispose();
    },
  );

  testWidgets(
    'a rejected second canvas cannot overwrite its bound controller',
    (tester) async {
      final controller = MathCanvas3DController();
      final first = GlobalKey<MathCanvas3DState>();
      final second = GlobalKey<MathCanvas3DState>();
      final accepted = Object3D.point(Point3D(1, 0, 0));
      final rejected = Object3D.point(Point3D(2, 0, 0));
      await controller.setObjects([accepted]);
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              SizedBox(
                height: 200,
                child: MathCanvas3D(key: first, controller: controller),
              ),
              SizedBox(
                height: 200,
                child: MathCanvas3D(
                  key: second,
                  controller: controller,
                  initialObjects: [rejected],
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(controller.objects.single.point, accepted.point);
      expect(second.currentState!.objects.single.point, rejected.point);
      controller.dispose();
    },
  );
}
