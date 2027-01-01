import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

import 'dart:math' as math;

void main() {
  testWidgets('selection fills first template slot and caret moves on', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'x+1');
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
    final key = GlobalKey<MathFormulaFieldState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathFormulaField(
            key: key,
            controller: controller,
            showWebView: false,
            mathematical: true,
            onModeChanged: (_) {},
            onActivate: () {},
            onChanged: () {},
            onSubmitted: () {},
            label: 'Formula',
          ),
        ),
      ),
    );
    await key.currentState!.command('insert', r'\frac{#0}{#?}');
    expect(controller.text, r'\frac{x+1}{}');
    expect(controller.selection.baseOffset, controller.text.length - 1);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  const frac = r'\frac{#0}{#?}',
      root = r'\sqrt{#0}',
      pow = r'#@^{#?}',
      par = r'\left(#0\right)',
      sin = r'\sin\left(#0\right)';
  for (final sample in <(String, List<String>, double)>[
    ('power', ['x', pow, '2'], 9),
    ('fraction', [frac, '1', '>', '>', 'x'], 1 / 3),
    ('root', [root, 'x'], math.sqrt(3)),
    ('sin', [sin, 'x'], math.sin(3)),
    ('parens', [par, 'x', '+', '1', ...List.filled(7, '>'), pow, '2'], 16),
    ('nested', [frac, root, 'x', '+', '1', '>', '>', '>', '2'], 1),
  ]) {
    testWidgets(sample.$1, (t) async {
      final c = TextEditingController();
      final key = GlobalKey<MathFormulaFieldState>();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: c,
              showWebView: false,
              mathematical: true,
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'Formula',
            ),
          ),
        ),
      );
      for (final k in sample.$2) {
        await key.currentState!.command(
          k == '>' ? 'navigate' : 'insert',
          k == '>' ? 'right' : k,
        );
        await t.pump();
      }
      final expr = MathExpression.fromInput(c.text);
      expect(expr.isValid, isTrue, reason: expr.parseError);
      expect(expr.evaluator(3), closeTo(sample.$3, 1e-7));
      await t.pumpWidget(const SizedBox());
      c.dispose();
    });
  }

  for (final expression in <String>[r'\frac{1}{2}', r'\sqrt{x}']) {
    testWidgets('power wraps grouped expression $expression', (t) async {
      final c = TextEditingController(text: expression);
      c.selection = TextSelection.collapsed(offset: c.text.length);
      final key = GlobalKey<MathFormulaFieldState>();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathFormulaField(
              key: key,
              controller: c,
              showWebView: false,
              mathematical: true,
              onModeChanged: (_) {},
              onActivate: () {},
              onChanged: () {},
              onSubmitted: () {},
              label: 'Formula',
            ),
          ),
        ),
      );
      await key.currentState!.command('insert', pow);
      expect(c.text, '$expression^{ }'.replaceAll(' ', ''));
      await t.pumpWidget(const SizedBox());
      c.dispose();
    });
  }
}
