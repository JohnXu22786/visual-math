import 'dart:math' as math;

import 'math_expression.dart';
import 'math_local_analysis.dart';

/// What finite samples support at the requested point on F(x,y) = 0.
enum ImplicitCondition {
  regular,
  nearVertical,
  possibleSingularity,
  offCurve,
  undefined,
  unstable,
}

/// A local implicit estimate usable by the 2D tangent and normal overlay.
class ImplicitAnalysisResult extends LocalDerivativeResult {
  final ImplicitCondition condition;

  /// Absolute equation residual, absent when the point cannot be evaluated.
  final double? residual;

  /// Components of the estimated normal, when available.
  final double? fx;
  final double? fy;

  ImplicitAnalysisResult._({
    required super.x,
    required super.y,
    required super.step,
    required this.condition,
    this.residual,
    this.fx,
    this.fy,
    super.derivative,
  }) : super(
         secondDerivative: null,
         status: switch (condition) {
           ImplicitCondition.regular => LocalDerivativeStatus.estimated,
           ImplicitCondition.nearVertical =>
             LocalDerivativeStatus.possibleVerticalTangent,
           ImplicitCondition.undefined => LocalDerivativeStatus.undefined,
           _ => LocalDerivativeStatus.unstable,
         },
       );

  /// Compare centered differences at h and h/2 and check local linearity.
  /// Both sides must be inside the x interval, even at a closed endpoint.
  static ImplicitAnalysisResult at(
    MathExpression expression,
    double x,
    double y, {
    double? domainMin,
    double? domainMax,
    bool includeDomainMin = true,
    bool includeDomainMax = true,
  }) {
    final f = expression.implicitEvaluator;
    final scale = math.max(1.0, math.max(x.abs(), y.abs()));
    var h = scale * 1e-5;
    double? residual;
    double? fx, fy;
    ImplicitAnalysisResult result(ImplicitCondition condition) =>
        ImplicitAnalysisResult._(
          x: x,
          y: y,
          step: h,
          condition: condition,
          residual: residual,
          fx: fx,
          fy: fy,
          derivative: condition == ImplicitCondition.regular
              ? -fx! / fy!
              : null,
        );

    if (f == null ||
        !expression.isValid ||
        !x.isFinite ||
        !y.isFinite ||
        (domainMin != null &&
            (!domainMin.isFinite ||
                x < domainMin ||
                (x == domainMin && !includeDomainMin))) ||
        (domainMax != null &&
            (!domainMax.isFinite ||
                x > domainMax ||
                (x == domainMax && !includeDomainMax)))) {
      h = 0;
      return result(ImplicitCondition.undefined);
    }
    if (domainMin != null) h = math.min(h, (x - domainMin) / 2);
    if (domainMax != null) h = math.min(h, (domainMax - x) / 2);
    double sample(double dx, double dy) {
      try {
        return f(x + dx, y + dy);
      } catch (_) {
        return double.nan;
      }
    }

    final center = sample(0, 0);
    if (!center.isFinite) return result(ImplicitCondition.undefined);
    residual = center.abs();
    if (x == domainMin || x == domainMax)
      return result(ImplicitCondition.undefined);
    if (h <= 1e-13 * scale) return result(ImplicitCondition.unstable);
    final half = h / 2;
    final left = sample(-half, 0), right = sample(half, 0);
    final down = sample(0, -half), up = sample(0, half);
    final left2 = sample(-h, 0), right2 = sample(h, 0);
    final down2 = sample(0, -h), up2 = sample(0, h);
    final coarseX = (right2 - left2) / (2 * h);
    final coarseY = (up2 - down2) / (2 * h);
    final dx = (right - left) / h, dy = (up - down) / h;
    if (![
      left,
      right,
      down,
      up,
      coarseX,
      coarseY,
      dx,
      dy,
    ].every((v) => v.isFinite)) {
      return result(ImplicitCondition.undefined);
    }
    fx = dx;
    fy = dy;
    final magnitude = math.max(dx.abs(), dy.abs());
    // A large coordinate can inflate h without changing the distance to
    // the contour. Cap the linearized displacement in graph units too.
    final tolerance = math.min(1e-7, h * 0.01);
    if (residual > magnitude * tolerance) {
      return result(ImplicitCondition.offCurve);
    }
    if (magnitude <= 1e-8) return result(ImplicitCondition.possibleSingularity);
    final error = math.max((coarseX - dx).abs(), (coarseY - dy).abs());
    // A corner can have perfectly matching centered differences. Check
    // each side independently and probe the predicted tangent as well.
    final tx = -dy / magnitude * half, ty = dx / magnitude * half;
    // For a smooth curve the linearization error decreases quadratically
    // when halving h. A corner leaves a first-order error on both scales.
    bool disagrees(double fine, double coarse, double expected) {
      final mismatch = (fine - center - expected).abs();
      final previous = (coarse - center - 2 * expected).abs();
      // A dominant partial must not mask a persistent discrepancy in
      // the smaller one. Retain a roundoff floor for flat directions.
      final noise = math.max(expected.abs() * 1e-6, magnitude * half * 1e-9);
      return !mismatch.isFinite ||
          !previous.isFinite ||
          mismatch > magnitude * half * 0.02 ||
          (mismatch > noise && mismatch >= previous * 0.4);
    }

    if (error > magnitude * 0.01 ||
        disagrees(right, right2, dx * half) ||
        disagrees(left, left2, -dx * half) ||
        disagrees(up, up2, dy * half) ||
        disagrees(down, down2, -dy * half) ||
        disagrees(sample(tx, ty), sample(2 * tx, 2 * ty), 0) ||
        disagrees(sample(-tx, -ty), sample(-2 * tx, -2 * ty), 0)) {
      return result(ImplicitCondition.unstable);
    }
    // Axis-aligned tangents can hide a second branch from all axial probes.
    for (final u in [-half, half]) {
      for (final v in [-half, half]) {
        if (disagrees(sample(u, v), sample(2 * u, 2 * v), dx * u + dy * v)) {
          return result(ImplicitCondition.unstable);
        }
      }
    }
    if (dy.abs() <= magnitude * 1e-7 && coarseY.abs() <= magnitude * 1e-7) {
      return result(ImplicitCondition.nearVertical);
    }
    final minimumFy = math.max(1e-8, magnitude * 1e-7);
    if (dy.abs() <= minimumFy ||
        coarseY.abs() <= minimumFy ||
        (coarseY - dy).abs() > dy.abs() * 0.01) {
      return result(ImplicitCondition.unstable);
    }
    return result(ImplicitCondition.regular);
  }
}
