import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  const unit = (0.0, 1.0);
  const centered = (-1.0, 1.0);
  test('box quadrature preserves area, volume and signed polynomials', () {
    for (final (result, expected) in [
      (calculateMultipleIntegral('1', x: centered, y: (1, 4)), 6.0),
      (calculateMultipleIntegral('1', x: centered, y: unit, z: centered), 4.0),
      (calculateMultipleIntegral('x^2-y', x: unit, y: unit), -1 / 6),
      (calculateMultipleIntegral('x*y*z^2', x: unit, y: unit, z: unit), 1 / 12),
    ]) {
      expect(result.status, CubatureStatus.converged);
      expect(result.value, closeTo(expected, 1e-10));
      expect(result.estimatedAbsoluteError, lessThan(1e-9));
      expect(result.sampleCount, greaterThan(100));
    }
  });
  test('tiny integrands and mixed widths do not produce a false zero', () {
    final result = calculateMultipleIntegral(
      '1e-200',
      x: (0, 1e-200),
      y: (0, 1e200),
      z: (0, 1e200),
    );
    expect(result.value, closeTo(1, 1e-9));
    expect(result.status, CubatureStatus.converged);
  });
  test('missed near poles and underflowed samples remain uncertain', () {
    final lost = calculateMultipleIntegral(
      '1e-200*x',
      x: (0, 1e-150),
      y: (0, 1e250),
      z: (0, 1e250),
    );
    final peak = calculateMultipleIntegral(
      '1e-12/((x-0.005)^2+1e-24)',
      x: unit,
      y: unit,
    );
    expect(
      [lost.status, peak.status],
      [CubatureStatus.uncertain, CubatureStatus.uncertain],
    );
    expect(
      calculateMultipleIntegral('0', x: unit, y: unit).status,
      CubatureStatus.converged,
    );
  });
  test('rounding that hides poles and folds cannot establish convergence', () {
    final pole = calculateMultipleIntegral(
      '1/((1e16+x)-1e16-0.5)',
      x: unit,
      y: unit,
    );
    final fold = estimateSurfaceArea('u^2', 'v', '0', u: centered, v: unit);
    expect(fold.value, closeTo(2, 1e-9));
    expect([
      pole.status,
      fold.status,
      calculateMultipleIntegral(
        '1/(x+(((1e8+1)*(1e8-1)-9999999999999990)-9.5))',
        x: unit,
        y: unit,
      ).status,
      calculateMultipleIntegral(
        '1/(x+1+((1e8+1)*(1e8-1)-1e16))',
        x: unit,
        y: unit,
      ).status,
      estimateSurfaceArea('u^1.25', 'v', '0', u: unit, v: unit).status,
      calculateMultipleIntegral(
        '0.001/(x+3.5-4e-200*1e-124*1e200*1e124)',
        x: unit,
        y: unit,
      ).status,
      calculateMultipleIntegral('1e-16/(0.1+0.2-0.3)', x: unit, y: unit).status,
      calculateMultipleIntegral(
        '1/((1e16+3)-1e16-2-x)',
        x: unit,
        y: unit,
      ).status,
      estimateSurfaceArea('u^3', 'v', '0.001*u^2', u: centered, v: unit).status,
      for (final crease in ['0.5*((u-0.5)^2)^0.5', '0.5*pow((u-0.5)^2,0.5)'])
        estimateSurfaceArea('u', 'v', crease, u: unit, v: unit).status,
      estimateSurfaceArea(
        '1000*(u-0.005)^2',
        'v',
        '0',
        u: unit,
        v: unit,
      ).status,
      calculateMultipleIntegral(
        '1/(x+0.5-1e-200*1e-200*1e200*1e200)',
        x: unit,
        y: unit,
      ).status,
      calculateMultipleIntegral(
        '1/(x+1.5-((1e17+2)-1e17))',
        x: unit,
        y: unit,
      ).status,
      estimateSurfaceArea('abs(u-0.002)', 'v', '0', u: unit, v: unit).status,
    ], everyElement(CubatureStatus.uncertain));
  });
  test('inequality masks give provisional estimates even for clipped or missed regions', () {
    for (final (region, z, expected) in [
      ('x^2+y^2<=1', null, math.pi),
      ('1 > x^2+y^2+z^2', centered, 4 * math.pi / 3),
      ('x+y≤0', null, 2.0),
    ]) {
      final result = calculateMultipleIntegral(
        '1',
        x: centered,
        y: centered,
        z: z,
        region: region,
      );
      expect(result.value, closeTo(expected, 0.04));
      expect(result.status, CubatureStatus.uncertain);
    }
    expect(
      calculateMultipleIntegral('1', x: unit, y: unit, region: 'x>2').value,
      isNull,
    );
  });
  test('bad bounds, malformed inputs and poles cannot look converged', () {
    for (final result in [
      calculateMultipleIntegral('z', x: unit, y: unit),
      calculateMultipleIntegral('gcd(x,y)', x: unit, y: unit),
      calculateMultipleIntegral('1', x: (1, 1), y: unit),
      calculateMultipleIntegral('1', x: unit, y: (0, double.infinity)),
      calculateMultipleIntegral('1', x: unit, y: unit, region: 'x=1'),
      calculateMultipleIntegral('1/x', x: unit, y: unit),
      calculateMultipleIntegral('1/(z-0.5)', x: unit, y: unit, z: unit),
      estimateSurfaceArea('u', 'v', '1/v', u: unit, v: unit),
    ]) {
      expect(result.status, CubatureStatus.invalidDomain);
      expect(result.value, isNull);
    }
    expect(
      calculateMultipleIntegral('1/(x-0.12345)', x: unit, y: unit).status,
      CubatureStatus.uncertain,
    );
  });
  test(
    'parametric area accounts for scale, slope and unresolved curvature',
    () {
      final plane = estimateSurfaceArea('u', 'v', 'u+v', u: centered, v: unit);
      expect(plane.value, closeTo(2 * math.sqrt(3), 1e-8));
      expect(plane.status, CubatureStatus.converged);
      final curved = estimateSurfaceArea(
        'u',
        'v',
        'u^2',
        u: unit,
        v: unit,
        absoluteTolerance: 1e-10,
      );
      expect(curved.value, closeTo(1.47894, 0.001));
      expect(curved.status, CubatureStatus.didNotConverge);
      expect(
        estimateSurfaceArea('u', 'u', 'u', u: unit, v: unit).status,
        CubatureStatus.uncertain,
      );
    },
  );
}
