import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/inequality.dart';
import 'package:visual_math/visual_math.dart';

FormulaEntry f(String source) => FormulaEntry(
  rawExpression: source,
  parsed: MathExpression.fromInput(source),
);

void main() {
  test('disconnected strict intervals and inclusive roots', () {
    final curve = f('x^2-1');
    expect(sampleInequality(f('x'), '≥', -0.1, 0.3).intervals, [
      (0.0, true, 0.3, true),
    ]);
    final positive = sampleInequality(curve, '>', -2, 2);
    expect(positive.intervals, [
      (-2.0, true, -1.0, false),
      (1.0, false, 2.0, true),
    ]);
    expect(sampleInequality(curve, '≤', -2, 2).intervals, [
      (-1.0, true, 1.0, true),
    ]);
    expect(sampleInequality(curve, '>', 0, 0.5).intervals, isEmpty);
  });

  test(
    'off-grid tangencies split strict regions and preserve isolated hits',
    () {
      expect(sampleInequality(f('sin(pi*x)'), '>', 0.5, 1).intervals, [
        (0.5, true, 1.0, false),
      ]);
      expect(
        sampleInequality(f('sin(x)^2'), '>', 2, 4).intervals,
        hasLength(2),
      );
      expect(sampleInequality(f('x^2'), '≤', -1, 2).intervals, [
        (0.0, true, 0.0, true),
      ]);
      const lower = -1 / 1024, upper = 1023 / 1024;
      expect(sampleInequality(f('x^2'), '≤', lower, upper).intervals, [
        (0.0, true, 0.0, true),
      ]);
      expect(sampleInequality(f('x^2'), '>', lower, upper).intervals, [
        (lower, true, 0.0, false),
        (0.0, false, upper, true),
      ]);
      expect(
        sampleInequality(f('x^2'), '≤', -1 / 4096, 4095 / 4096).intervals,
        [(0.0, true, 0.0, true)],
      );
      expect(
        sampleInequality(f('x^2'), '>', -1 / 4096, 4095 / 4096).intervals,
        hasLength(2),
      );
      final pair = f('(x-0.5003662109375)*(x-0.50048828125)');
      expect(
        sampleInequality(pair, '<', 0, 1).intervals.single.$1,
        closeTo(0.5003662109375, 1e-10),
      );
      expect(
        sampleInequality(pair, '>', 0, 1).intervals.first.$3,
        closeTo(0.5003662109375, 1e-10),
      );
      expect(
        sampleInequality(
          f('x*(x-3/8192)'),
          '<',
          -4097 / 8192,
          4095 / 8192,
        ).intervals,
        [(0.0, false, 3 / 8192, false)],
      );
      final scaled = f('100000000*abs(sin(x))');
      expect(sampleInequality(scaled, '>', 2, 4).intervals, hasLength(2));
      expect(
        sampleInequality(scaled, '≤', 2, 4).intervals.single.$1,
        closeTo(3.14159265, 1e-8),
      );
      final pocket = f('(x-0.50048828125)^2-(1/4096)^2');
      expect(sampleInequality(pocket, '<', 0, 1).intervals, [
        (0.500244140625, false, 0.500732421875, false),
      ]);
      expect(sampleInequality(pocket, '>', 0, 1).intervals, [
        (0.0, true, 0.500244140625, false),
        (0.500732421875, false, 1.0, true),
      ]);
      final curve = f('(x-0.13579)^2');
      final point = sampleInequality(curve, '≤', -1, 1).intervals.single;
      expect(point.$1, closeTo(0.13579, 1e-9));
      expect(point, (point.$1, true, point.$1, true));
      expect(sampleInequality(curve, '>', -1, 1).intervals, hasLength(2));
    },
  );

  test('comparison intersects both domains and keeps open bounds', () {
    final shifted = FormulaEntry(
      rawExpression: 'x+a',
      parsed: MathExpression.fromInput('x+a', parameterValues: {'a': 0}),
    );
    expect(sampleInequality(shifted, '≥', -1, 1, g: f('x')).intervals, [
      (-1.0, true, 1.0, true),
    ]);
    final open = f('floor(x)+1')
        .copyWith(domainMax: 1, includeDomainMax: false);
    expect(sampleInequality(open, '>', 0, 1).intervals, [
      (0.0, true, 1.0, false),
    ]);
    expect(
      sampleInequality(open, '>', 0, 1, plane: true).branches.single.last,
      (1.0, 1.0),
    );
    final a = f('x^2').copyWith(
      domainStartExpression: '-a',
      parameterValues: {'a': 2},
      includeDomainStart: false,
    );
    final b = f('1').copyWith(domainMax: 2, includeDomainMax: false);
    expect(sampleInequality(a, '≥', -4, 4, g: b).intervals, [
      (-2.0, false, -1.0, true),
      (1.0, true, 2.0, false),
    ]);
    expect(
      sampleInequality(
        a,
        '≥',
        -4,
        4,
        g: b.copyWith(domainMax: -3),
      ).invalidDomain,
      isTrue,
    );
    expect(sampleInequality(a, '≥', -4, 4, g: a).intervals, [
      (-2.0, false, 4.0, true),
    ]);
  });

  test('poles never close a bracket or connect across invalid samples', () {
    expect(sampleInequality(f('x^0.125'), '≥', 0, 1).intervals, [
      (0.0, true, 1.0, true),
    ]);
    expect(
      sampleInequality(f('x^0.125'), '≥', 0, 1, plane: true).branches,
      hasLength(1),
    );
    final narrow = sampleInequality(
      f('sqrt(0.00000001-(x-0.0009765625)^2)+1'),
      '>',
      0,
      1,
    );
    expect(narrow.invalidDomain, isFalse);
    expect(narrow.intervals, [(1 / 1024, true, 1 / 1024, true)]);
    expect(narrow.uncertain, isTrue);
    final edge = sampleInequality(f('x*(x-0.0005)'), '>', 0, 1);
    expect(edge.intervals.first.$1, greaterThanOrEqualTo(0.0005 - 1e-10));
    final hole = sampleInequality(
      f('(x-0.50048828125)/(x-0.50048828125)+(x-0.50048828125)^2'),
      '>',
      0,
      1,
    );
    expect(
      hole.intervals.every((i) => i.$3 < 0.50048828125 || i.$1 > 0.50048828125),
      isTrue,
    );
    final removable = sampleInequality(f('x^2/x'), '≥', -1, 2);
    expect(removable.intervals.every((i) => i.$1 >= 0), isTrue);
    final reciprocal = f('1/x');
    final common = sampleInequality(reciprocal, '≤', -1, 2, g: reciprocal);
    expect(common.intervals, hasLength(2));
    expect(common.uncertain, isTrue);
    final shifted = f('1/(x-0.2)^2');
    expect(sampleInequality(shifted, '>', 0, 2).intervals, hasLength(2));
    expect(
      sampleInequality(shifted, '>', 0, 2, plane: true).branches,
      hasLength(2),
    );
    final smooth = f('(x-0.002)^2+0.0000001');
    expect(sampleInequality(smooth, '>', -1, 1).intervals, [
      (-1.0, true, 1.0, true),
    ]);
    expect(
      sampleInequality(smooth, '>', -1, 1, plane: true).branches,
      hasLength(1),
    );
    final even = sampleInequality(f('1/(x-0.00001)^2'), '>', -1, 1);
    expect(even.uncertain, isTrue);
    expect(
      even.intervals.every((i) => i.$3 < 0.00001 || i.$1 > 0.00001),
      isTrue,
    );
    final pole = sampleInequality(f('1/(x-0.1234)'), '≥', -1, 1);
    expect(pole.uncertain, isTrue);
    expect(pole.intervals.single.$1, greaterThan(0.1234));
    expect(sampleInequality(f('1/x^2'), '>', -1, 1).intervals, hasLength(2));
    expect(sampleInequality(f('sqrt(x)'), '>', -2, -1).invalidDomain, isTrue);
  });

  test('tiny minima and underflow do not establish equality', () {
    expect(sampleInequality(f('x-x'), '≤', -1, 1).intervals, [
      (-1.0, true, 1.0, true),
    ]);
    final partial = sampleInequality(f('abs(x)'), '≤', -1, 1, g: f('x'));
    expect(partial.uncertainRanges, [(0.0, true, 1.0, true)]);
    expect(
      sampleInequality(f('x+0.000000000000001'), '≤', 0, 1).intervals,
      isEmpty,
    );
    final touch = sampleInequality(f('1-cos(x-0.50048828125)'), '>', 0, 1);
    expect(touch.uncertainRanges, isNotEmpty);
    expect(
      touch.intervals.every(
        (i) => i.$3 < 0.50048828125 || i.$1 > 0.50048828125,
      ),
      isTrue,
    );
    final almost = f('x^2+0.000000000001');
    final estimate = sampleInequality(almost, '≤', -1, 1);
    expect(estimate.intervals, isEmpty);
    expect(estimate.uncertain, isTrue);
    expect(sampleInequality(almost, '>', -1, 1).intervals, [
      (-1.0, true, 1.0, true),
    ]);
    final plateau = sampleInequality(f('x^1000'), '≤', -1, 1);
    expect(plateau.intervals, isEmpty);
    expect(plateau.uncertain, isTrue);
  });

  test('plane separates branches and resamples the visible range', () {
    expect(
      sampleInequality(
        f('200+100*x+floor(x)'),
        '>',
        -1,
        1,
        plane: true,
      ).uncertain,
      isTrue,
    );
    final step = sampleInequality(f('3+x+floor(x)'), '>', 0, 2, plane: true);
    expect(step.uncertain, isTrue);
    expect(
      step.branches.every(
        (branch) => branch.first.$1 >= 1 || branch.last.$1 < 1,
      ),
      isTrue,
    );
    final isolated = sampleInequality(
      f('sqrt(-(x^2))'),
      '≥',
      -1,
      1,
      plane: true,
    );
    expect(isolated.branches.single, [(0.0, 0.0)]);
    final curve = f('1/(x-0.1234)');
    final result = sampleInequality(curve, '>', -1, 1, plane: true);
    expect(result.uncertain, isTrue);
    expect(result.branches, hasLength(2));
    final moved = sampleInequality(curve, '>', 1, 3, plane: true);
    expect(moved.branches.single.first.$1, 1);
    expect(moved.branches.single.last.$1, 3);
  });
}
