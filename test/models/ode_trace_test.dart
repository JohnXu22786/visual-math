import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/math_3d_object.dart';
import 'package:visual_math/src/models/ode_trace.dart';
import 'package:visual_math/src/models/vector_field.dart';

void main() {
  final constant = VectorField(['1', '2']);
  OdeTrace linear(double a, double b, double h) => integrateOde(
    field: constant,
    seed: Point3D(a, 5, 0),
    start: a,
    end: b,
    maxStep: h,
    tolerance: 1e-6,
    scalar: true,
  );
  test('backward, clipped final step and stationary interval', () {
    final backward = linear(1, -.7, .4);
    expect(backward.stop, OdeStop.boundary);
    expect(backward.samples.last.time, -.7);
    expect(backward.samples.last.point.x, -.7);
    expect(backward.samples.last.point.y, closeTo(1.6, 1e-12));
    for (var i = 1; i < backward.samples.length; i++) {
      expect(backward.samples[i].time, lessThan(backward.samples[i - 1].time));
    }
    final same = linear(1, 1, .5);
    expect(same.stop, OdeStop.boundary);
    expect(same.samples.length, 1);
    expect(same.error, isNull);
  });
  test('invalid seed value, step underflow and budget retain the prefix', () {
    final invalid = integrateOde(
      field: VectorField(['1', '1/x']),
      seed: Point3D.origin,
      start: 0,
      end: 1,
      maxStep: .1,
      tolerance: 1e-6,
      scalar: true,
    );
    expect(invalid.stop, OdeStop.domain);
    expect(invalid.samples.length, 1);
    expect(invalid.error, isNull);
    final stalled = linear(1, 2, 1e-18);
    expect(stalled.stop, OdeStop.resolution);
    expect(stalled.samples.length, 1);
    final exhausted = linear(0, 1, 1e-5);
    expect(exhausted.stop, OdeStop.budget);
    expect(exhausted.samples.last.time, inInclusiveRange(.059, .061));
    expect(() => linear(0, 1, 0), throwsArgumentError);
  });
  test('smooth min/max, unsafe nested argument, and uncertified function', () {
    OdeTrace solve(String source) => integrateOde(
      field: VectorField(['1', source]),
      seed: Point3D.origin,
      start: 0,
      end: 1,
      maxStep: .2,
      tolerance: 1e-6,
      scalar: true,
    );
    for (final source in ['min(x,x)', 'max(x, min(x,0), 0)']) {
      final trace = solve(source);
      expect(trace.stop, OdeStop.boundary);
      expect(trace.samples.last.point.y, closeTo(.5, 1e-12));
    }
    final pole = solve('max(0,1/(x-0.37))');
    expect(pole.stop, isNot(OdeStop.boundary));
    expect(pole.samples.last.time, lessThan(.37));
    final unknown = solve('floor(x)');
    expect(unknown.stop, OdeStop.unconfirmed);
    expect(unknown.samples.length, 1);
  });
  test(
    'off-grid pole cannot be bridged even with deliberately loose tolerance',
    () {
      final trace = integrateOde(
        field: VectorField(['1', '1/(x-0.37)']),
        seed: Point3D.origin,
        start: 0,
        end: 1,
        maxStep: 1,
        tolerance: .5,
        scalar: true,
      );
      expect(trace.stop, isNot(OdeStop.boundary));
      expect(trace.samples.last.time, allOf(greaterThan(.35), lessThan(.37)));
      expect(trace.samples.every((s) => s.time < .37), isTrue);
    },
  );
}
