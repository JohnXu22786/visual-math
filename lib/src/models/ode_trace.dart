import 'dart:math' as math;

import 'math_3d_object.dart';
import 'vector_field.dart';

enum OdeStop { boundary, domain, unconfirmed, growth, resolution, budget }

typedef OdeSample = ({double time, Point3D point});

class OdeTrace {
  final List<OdeSample> samples;
  final OdeStop stop;

  /// Maximum accepted absolute local step-doubling estimate, not global error.
  final double? error;
  const OdeTrace(this.samples, this.stop, this.error);
}

/// Integrates a planar vector field. For scalar equations use (1, f) and
/// start at (x0, y0) with time=x0. A decreasing interval runs backward.
OdeTrace integrateOde({
  required VectorField field,
  required Point3D seed,
  required double start,
  required double end,
  required double maxStep,
  required double tolerance,
  bool scalar = false,
}) {
  if (field.spatial ||
      ![
        seed.x,
        seed.y,
        start,
        end,
        maxStep,
        tolerance,
      ].every((v) => v.isFinite) ||
      maxStep <= 0 ||
      tolerance <= 0 ||
      !(end - start).isFinite ||
      (scalar && seed.x != start)) {
    throw ArgumentError('Invalid planar initial value problem');
  }
  final samples = <OdeSample>[(time: start, point: seed)];
  double? worst;
  OdeTrace done(OdeStop stop) =>
      OdeTrace(List.unmodifiable(samples), stop, worst);
  const limit = 1e12;
  OdeStop failure = OdeStop.resolution;
  Vector3D? velocity(Point3D p) {
    if (!p.x.isFinite ||
        !p.y.isFinite ||
        p.x.abs() > limit ||
        p.y.abs() > limit) {
      failure = OdeStop.growth;
      return null;
    }
    final v = field.at(p);
    if (v == null) failure = OdeStop.domain;
    return v;
  }

  final continuousThroughout = field.continuousInPlane(
    -limit,
    limit,
    -limit,
    limit,
  );
  Point3D? rk(Point3D p, double t, double h) {
    Point3D stage(Point3D q, double s) => scalar ? Point3D(s, q.y, 0) : q;
    var xmin = p.x, xmax = p.x, ymin = p.y, ymax = p.y;
    Vector3D? visit(Point3D q) {
      xmin = math.min(xmin, q.x);
      xmax = math.max(xmax, q.x);
      ymin = math.min(ymin, q.y);
      ymax = math.max(ymax, q.y);
      return velocity(q);
    }

    final a = visit(p);
    if (a == null) return null;
    final b = visit(stage(p + a * (h / 2), t + h / 2));
    if (b == null) return null;
    final c = visit(stage(p + b * (h / 2), t + h / 2));
    if (c == null) return null;
    final d = visit(stage(p + c * h, t + h));
    if (d == null) return null;
    final q = stage(p + (a + b * 2 + c * 2 + d) * (h / 6), t + h);
    if (visit(q) == null) return null;
    if (!continuousThroughout &&
        !field.continuousInPlane(xmin, xmax, ymin, ymax)) {
      failure = OdeStop.unconfirmed;
      return null;
    }
    return q;
  }

  if (velocity(seed) == null) return done(failure);
  if (start == end) return done(OdeStop.boundary);
  // Requested tolerance can tighten, but never disable, the local confidence
  // check. Limit accepted growth per step even for very loose user input.
  final effectiveTolerance = math.min(tolerance, 1e-6);
  final sign = end > start ? 1.0 : -1.0;
  var width = math.min(maxStep, (end - start).abs());
  var consecutiveRejects = 0;
  var t = start;
  var p = seed;
  // A geometric decrease in successive doubling times signals possible
  // finite-time escape. The extrapolated tail is only a heuristic: when
  // the requested endpoint overlaps its uncertainty window, do not claim
  // normal completion. This is not a proof that the exact solution diverges.
  double size(Point3D q) => scalar ? q.y.abs() : math.max(q.x.abs(), q.y.abs());
  var nextLevel = 2 * math.max(1.0, size(seed));
  var lastCross = start, lastDuration = double.infinity, shrinking = 0;
  for (var attempt = 0; attempt < 6000; attempt++) {
    final remain = (end - t).abs();
    final h = sign * math.min(width, remain);
    if (t + h == t || t + h / 2 == t) return done(failure);
    final big = rk(p, t, h);
    final mid = big == null ? null : rk(p, t, h / 2);
    final fine = mid == null ? null : rk(mid, t + h / 2, h / 2);
    if (big == null || fine == null) {
      if (++consecutiveRejects >= 48) return done(failure);
      width = h.abs() / 2;
      continue;
    }
    final error = big.distanceTo(fine) / 15;
    // Scale each component separately. A large x must not hide error in y.
    final ratio =
        math.max(
          scalar ? 0.0 : (big.x - fine.x).abs() / math.max(1.0, fine.x.abs()),
          (big.y - fine.y).abs() / math.max(1.0, fine.y.abs()),
        ) /
        15;
    if (!error.isFinite ||
        ratio > effectiveTolerance ||
        size(fine) > 1.5 * math.max(1.0, size(p))) {
      failure = OdeStop.resolution;
      if (++consecutiveRejects >= 48) return done(failure);
      width = h.abs() / 2;
      continue;
    }
    consecutiveRejects = 0;
    final oldTime = t;
    final oldSize = size(p);
    worst = math.max(worst ?? 0, error);
    t = h.abs() == remain ? end : t + h;
    p = scalar ? Point3D(t, fine.y, 0) : fine;
    samples.add((time: t, point: p));
    final newSize = size(p);
    if (newSize > oldSize && newSize >= nextLevel) {
      // A large step jumping multiple levels cannot establish a time trend.
      final skipped = newSize >= 2 * nextLevel;
      final fraction = ((nextLevel - oldSize) / (newSize - oldSize)).clamp(
        0.0,
        1.0,
      );
      final crossing = oldTime + (t - oldTime) * fraction;
      final duration = (crossing - lastCross).abs();
      final ratio = duration / lastDuration;
      shrinking =
          !skipped && lastDuration.isFinite && ratio >= .1 && ratio <= .8
          ? shrinking + 1
          : 0;
      // Measure from the interpolated threshold, not the end of a possibly
      // clipped trial step. Do this before allowing a normal endpoint exit.
      // Half of the geometric tail is the conservative edge, not a rigorous
      // confidence bound. When in doubt report growth instead of completion.
      final remainingFromCrossing = (end - crossing).abs();
      if (shrinking >= 7 &&
          remainingFromCrossing >= .5 * duration * ratio / (1 - ratio)) {
        return done(OdeStop.growth);
      }
      lastCross = crossing;
      lastDuration = duration;
      while (nextLevel <= newSize) {
        nextLevel *= 2;
      }
    }
    if (t == end) return done(OdeStop.boundary);
    failure = OdeStop.resolution;
    width = math.min(
      maxStep,
      h.abs() * (ratio < effectiveTolerance / 32 ? 2 : 1),
    );
  }
  return done(OdeStop.budget);
}
