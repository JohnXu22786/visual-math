import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  ImplicitAnalysisResult at(String input, double x, double y) =>
      ImplicitAnalysisResult.at(MathExpression.fromInput(input), x, y);

  test('conic tangent is orthogonal to the estimated normal', () {
    for (final (input, x, y, slope) in [
      ('x^2+y^2=25', 3.0, 4.0, -0.75),
      ('x^2+4*y^2=8', 2.0, 1.0, -0.5),
      ('x^2-y^2=9', 5.0, 4.0, 1.25),
      ('x^2+y^2=1', 0.0, 1.0, 0.0),
    ]) {
      final result = at(input, x, y);
      expect(result.hasFiniteTangent, isTrue, reason: input);
      expect(result.derivative, closeTo(slope, 1e-7));
      expect(result.fx! + slope * result.fy!, closeTo(0, 1e-7));
      expect(result.residual, 0);
      expect(result.step, greaterThan(0));
    }
  });

  test('vertical tangent keeps the gradient without dividing by small Fy', () {
    expect(
      at('x+0.0000000998*y+4*y^3=0', 0, 0).condition,
      ImplicitCondition.unstable,
    );
    for (final y in [0.0, 1e-10]) {
      final result = at('x^2+y^2=1', 1, y);
      expect(result.status, LocalDerivativeStatus.possibleVerticalTangent);
      expect(result.derivative, isNull);
      expect(result.fx, closeTo(2, 1e-7));
    }
  });

  test('crossings and cusps remain suspected singularities', () {
    for (final input in ['x^2-y^2=0', 'y^2=x^3', 'x*y=0']) {
      final result = at(input, 0, 0);
      expect(result.condition, ImplicitCondition.possibleSingularity);
      expect(result.derivative, isNull);
    }
  });

  test('rejects off-curve points, invalid domains and nonsmooth samples', () {
    expect(at('x^2+y^2=1', 0, 0).condition, ImplicitCondition.offCurve);
    expect(at('y-1=0', 1e9, 0).condition, ImplicitCondition.offCurve);
    expect(
      at('0.000000001*(x+y)=0', 1, 1).condition,
      ImplicitCondition.offCurve,
    );
    expect(at('sqrt(x)+y=0', 0, 0).condition, ImplicitCondition.undefined);
    expect(at('abs(x)+y=0', 0, 0).condition, ImplicitCondition.unstable);
    expect(at('abs(x)+100*y=0', 0, 0).condition, ImplicitCondition.unstable);
    expect(
      at('10000000*x+2*y+3*abs(y)=0', 0, 0).condition,
      ImplicitCondition.unstable,
    );
    expect(
      at('y-sqrt(abs(x*y))=0', 0, 0).condition,
      ImplicitCondition.unstable,
    );
    final edge = ImplicitAnalysisResult.at(
      MathExpression.fromInput('x^2+y^2=1'),
      0,
      1,
      domainMin: 0,
    );
    expect(edge.condition, ImplicitCondition.undefined);
    expect(edge.residual, 0);
    final open = ImplicitAnalysisResult.at(
      MathExpression.fromInput('x^2+y^2=1'),
      0,
      1,
      domainMin: 0,
      includeDomainMin: false,
    );
    expect(open.residual, isNull);
  });
}
