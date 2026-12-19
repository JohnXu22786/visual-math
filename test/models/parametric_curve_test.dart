import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('2D parametric pairs bind both coordinates without a t slider', () {
    final circle = MathExpression.fromInput(
      'r(t) = (max(a,b)*cos(t), a*sin(t))',
    );
    expect(circle.isValid, isTrue);
    expect(
      MathExpression.fromInput('(cos(t),sin(t))').latexDisplay,
      'r(t) = (cos(t),sin(t))',
    );
    expect(MathExpression.fromInput(r'(2\,x)').evaluator(3), 6);
    final spaced = MathExpression.fromInput(r'(2\,t,t)');
    expect(spaced.samplePoints(xMin: 3, xMax: 4).first['x'], 6);
    final nested = MathExpression.fromInput(
      r'\left(\left|2\left|(t)\right|+1\right|,t\right)',
    );
    expect(nested.samplePoints(xMin: -1, xMax: 0).first['x'], 3);
    expect(circle.parameters, {'a', 'b'});
    final points = circle
        .withParameters({'a': 2, 'b': 1})
        .samplePoints(xMin: 0, xMax: 2 * math.pi);
    expect(points.first['x'], 2);
    expect(points.last['x'], closeTo(2, 1e-10));
    expect(points.map((p) => p['y']!).reduce(math.max), closeTo(2, 1e-3));
    expect(MathExpression.fromInput('max(a,b)').evaluator(0), 1);
    for (final input in ['(t,)', '(t,t,t)', '(x,t)', 'r(t)=(t,y)', '(t,2=3)']) {
      expect(MathExpression.fromInput(input).isValid, isFalse, reason: input);
    }
  });

  test(
    '2D parametric sampling refines a spiral and preserves cycloid order',
    () {
      List<Map<String, double>> sample(String input) =>
          MathExpression.fromInput(input)
              .samplePoints(xMin: 0, xMax: 4 * math.pi, numPoints: 17);
      final spiral = sample('(t*cos(t),t*sin(t))');
      expect(spiral.length, greaterThan(sample('(t,2*t)').length));
      final cycloid = sample('(t-sin(t),1-cos(t))');
      expect(cycloid.first['t'], 0);
      expect(cycloid.last['t'], 4 * math.pi);
      expect(cycloid.any((p) => p['t'] == 2 * math.pi && p['y'] == 0), isTrue);
      for (var i = 1; i < cycloid.length; i++) {
        expect(cycloid[i]['t'], greaterThan(cycloid[i - 1]['t']!));
      }
    },
  );

  test(
    '2D parametric segments split on off-grid poles, steps and invalid spans',
    () {
      for (final y in [
        'sqrt(t)',
        'floor(t)',
        'exp(1000)/exp(1000)',
        'ceil(10^(-400))',
        '1/0',
        'ln(0)',
        '0^(-1)',
        'coth(0)',
      ]) {
        final reasons = <ParametricGap>{};
        MathExpression.fromInput('(t,$y)').samplePointSegments(
          xMin: -1,
          xMax: 1,
          onParametricGap: (a, b, invalid) {
            expect(a, lessThan(b));
            reasons.add(invalid);
          },
        );
        expect(reasons, {
          switch (y) {
            'sqrt(t)' ||
            '1/0' ||
            'ln(0)' ||
            '0^(-1)' ||
            'coth(0)' => ParametricGap.invalid,
            'floor(t)' => ParametricGap.unresolved,
            _ => ParametricGap.uncertain,
          },
        });
      }
      expect(MathExpression.fromInput('(t,1/(1/0))').samplePoints(), isEmpty);
      final masked = MathExpression.fromInput('(t,1/(1/t))')
          .samplePointSegments(xMin: -1, xMax: 1, numPoints: 65);
      expect(masked, hasLength(2));
      expect(masked.first.last['t'], lessThan(0));
      expect(masked.last.first['t'], greaterThan(0));
      final poles = MathExpression.fromInput('(t,0*tan(t))')
          .samplePointSegments(xMin: 0, xMax: 2 * math.pi, numPoints: 65);
      expect(poles, hasLength(3));
      expect(poles.first.last['t'], lessThan(math.pi / 2));
      expect(poles.last.first['t'], greaterThan(3 * math.pi / 2));
      expect(
        MathExpression.fromInput('(t,log(0,t))').samplePoints(xMin: 1, xMax: 2),
        isEmpty,
      );
      const hole = 0.3819660112501051;
      final runs = MathExpression.fromInput('(t,0/(t-$hole))')
          .samplePointSegments(xMin: 0, xMax: 1, numPoints: 2);
      expect(runs.first.last['t'], lessThan(hole));
      expect(runs.last.first['t'], greaterThan(hole));
      for (final y in [
        '1/(t-0.123)',
        'floor(t-0.123)',
        'sqrt((t-0.123)^2-0.01)',
      ]) {
        final segments = MathExpression.fromInput('(t,$y)')
            .samplePointSegments(xMin: -1, xMax: 1);
        expect(segments.length, greaterThan(1), reason: y);
        expect(segments.first.first['t'], -1);
        expect(segments.last.last['t'], 1);
        for (final line in segments) {
          expect(
            line.last['t']! < 0.123 || line.first['t']! > 0.123,
            isTrue,
            reason: y,
          );
        }
      }
    },
  );
}
