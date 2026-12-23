import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('rejects persistent one-sided slope gaps at corners', () {
    for (final input in [
      'max(x,0)',
      'x+max(x,0)+abs(x)^1.25',
      'x+max(x,0)+abs(x)^1.25+1000*x^2',
      'x+max(x,0)+16000*x^2-1000000000*abs(x)^3',
      'x+max(x,0)+150000*x^2-5000000000*abs(x)^3',
      'max(x,0)+100000*x^2',
      'max(x,2*x)',
      'min(-x,-2*x)',
      'abs(x)',
      '10000000000+abs(x)',
      '10000000000+max(x,0)',
    ]) {
      final result = MathLocalAnalysis.derivativeAt(
        MathExpression.fromInput(input),
        0,
      );
      expect(result.status, LocalDerivativeStatus.unstable, reason: input);
      expect(result.derivative, isNull);
      expect(result.secondDerivative, isNull);
      expect(result.hasFiniteTangent, isFalse);
    }
  });

  test('distinguishes translated corners from differentiable controls', () {
    const at = 2.0;
    for (final input in [
      'abs(x-2)',
      '3+max(x-2,0)',
      '3+max(x-2,2*(x-2))',
      '3+min(2-x,2*(2-x))',
    ]) {
      final result = MathLocalAnalysis.derivativeAt(
        MathExpression.fromInput(input),
        at,
      );
      expect(result.status, LocalDerivativeStatus.unstable, reason: input);
      expect(result.derivative, isNull, reason: input);
      expect(result.secondDerivative, isNull, reason: input);
      expect(result.hasFiniteTangent, isFalse, reason: input);
    }

    for (final input in ['3+3*(x-2)+abs(x-2)^1.25', '3+3*(x-2)+(x-2)^2']) {
      final result = MathLocalAnalysis.derivativeAt(
        MathExpression.fromInput(input),
        at,
      );
      expect(result.hasFiniteTangent, isTrue, reason: input);
      expect(result.derivative, closeTo(3, 1e-5), reason: input);
    }
  });

  test('keeps smooth tangents despite curvature or rounding noise', () {
    final slow = MathLocalAnalysis.derivativeAt(
      MathExpression.fromInput('3*x+abs(x)^1.001+abs(x)^1.002'),
      0,
    );
    expect(slow.derivative, closeTo(3, 1e-9));
    final horizontal = MathLocalAnalysis.derivativeAt(
      MathExpression.fromInput('1+0.000018*x^2'),
      0,
    );
    expect(horizontal.derivative, 0);
    final line = MathLocalAnalysis.derivativeAt(
      MathExpression.fromInput('1+x'),
      0.6,
    );
    expect(line.derivative, closeTo(1, 1e-9));
    for (final input in [
      'x+abs(x)^1.25',
      'x+abs(x)^1.25+1000*x^2',
      'x+1000*x^2',
      'x+3*x^2-200000*abs(x)^3',
      'exp(x)',
      'x+1000000',
      'x+0.00001',
    ]) {
      final result = MathLocalAnalysis.derivativeAt(
        MathExpression.fromInput(input),
        0,
      );
      expect(result.hasFiniteTangent, isTrue, reason: input);
      expect(result.derivative, closeTo(1, 1e-5));
    }
  });
}
