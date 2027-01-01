import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('host controller focuses and inserts into the active formula', (
    tester,
  ) async {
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

    expect(await controller.focusActiveFormula(), isTrue);
    expect(await controller.insertLatex('+1'), isTrue);
    expect(controller.formulas.single.rawExpression, 'x+1');
    expect(controller.retryActiveEditor(), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
