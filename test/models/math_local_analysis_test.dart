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

  test(
    'critical points retain flat extrema under reflection and translation',
    () {
      for (final (source, kind, height) in [
        ('x^4', LocalCriticalPointKind.localMinimum, 0),
        ('0-x^4', LocalCriticalPointKind.localMaximum, 0),
        ('100000+x^4', LocalCriticalPointKind.localMinimum, 100000),
        ('1000000+x^4', LocalCriticalPointKind.localMinimum, 1000000),
      ]) {
        final points = MathLocalAnalysis.criticalPoints(
          MathExpression.fromInput(source),
          xMin: -1,
          xMax: 1,
        );
        expect(points, hasLength(1), reason: source);
        expect(points.single.kind, kind);
        expect(points.single.x, 0);
        expect(points.single.y, height);
      }
    },
  );

  test('nearby jumps do not create spurious critical points', () {
    for (final source in [
      'floor(abs(x)+0.996)+x^2-0.001*x',
      '10000000000000002+2*floor(abs(x)+0.996)',
      'floor(abs(x)+0.997)+floor(abs(x)+0.996)+x^2-0.001*x',
      'floor(abs(x)+0.999)+20000000000*x^4-x',
      'floor(x)+1000000000000*x^4+x',
      '0-floor(x)+1000000000000*x^4-0.00000001*x',
      '0-floor(x)+10000000000000000*x^4-0.0001*x',
    ]) {
      final expression = MathExpression.fromInput(source);
      expect(expression.isValid, isTrue);
      final points = MathLocalAnalysis.criticalPoints(
        expression,
        xMin: -1,
        xMax: 1,
      );
      expect(points.where((point) => point.x == 0), isEmpty, reason: source);
    }
  });

  test('a steep right side cannot mask a jump on the left', () {
    final points = MathLocalAnalysis.criticalPoints(
      MathExpression.fromInput('floor(0.999-x)+1000000000*(abs(x)+x)^4+x'),
      xMin: -1,
      xMax: 1,
    );
    expect(
      points.where(
        (point) =>
            point.x == 0 && point.kind == LocalCriticalPointKind.localMinimum,
      ),
      isEmpty,
    );
  });

  test('shifted flat extrema and stationary inflection remain distinct', () {
    const center = 0.25;
    for (final (source, kind, height) in [
      ('1+(x-0.25)^4', LocalCriticalPointKind.localMinimum, 1),
      ('1-(x-0.25)^4', LocalCriticalPointKind.localMaximum, 1),
      ('(x-0.25)^3', LocalCriticalPointKind.possibleStationaryInflection, 0),
    ]) {
      final expression = MathExpression.fromInput(source);
      expect(expression.isValid, isTrue, reason: source);
      final points = MathLocalAnalysis.criticalPoints(
        expression,
        xMin: -0.75,
        xMax: 1.25,
      );
      expect(points, hasLength(1), reason: source);
      expect(points.single.kind, kind, reason: source);
      expect(points.single.x, center, reason: source);
      expect(points.single.y, height, reason: source);
    }
  });

  test('a sampled pole is not an extremum or stationary inflection', () {
    final expression = MathExpression.fromInput('1/(x-0.25)');
    expect(expression.isValid, isTrue);
    final points = MathLocalAnalysis.criticalPoints(
      expression,
      xMin: -0.75,
      xMax: 1.25,
    );
    expect(points, isEmpty);
  });
}
