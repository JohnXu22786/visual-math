import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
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
}
