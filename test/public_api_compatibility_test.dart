import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/dart_math.dart' as legacy;
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    'dart_math export preserves the public canvas and GlobalKey API',
    (tester) async {
      final key = GlobalKey<legacy.MathCanvasState>();
      legacy.MathCanvas legacyCanvas({Key? key}) =>
          legacy.MathCanvas(key: key, initialExpression: 'x^2');

      final Widget canvas = legacyCanvas(key: key);
      expect(canvas, isA<MathCanvas>());
      await tester.pumpWidget(MaterialApp(home: canvas));
      await tester.pump();

      expect(key.currentState, isNotNull);
      expect(key.currentState!.curvePoints, isNotEmpty);
      await key.currentState!.setExpression('2*x', null);
      expect(key.currentState!.curvePoints, isNotEmpty);
      expect(
        key.currentState!.curvePoints.every(
          (point) => (point['y']! - 2 * point['x']!).abs() < 1e-6,
        ),
        isTrue,
      );
    },
  );
}
