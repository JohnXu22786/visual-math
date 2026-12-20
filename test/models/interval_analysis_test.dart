import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  IntervalAnalysis scan(String source) =>
      analyzeIntervals(FormulaEntry(rawExpression: source), -2, 2);

  test('distinguishes trigonometric inflections from reciprocal poles', () {
    expect(scan('sin(pi*x)').inflections, [-1, 0, 1]);
    final reciprocal = scan('1/sin(pi*x)');
    expect(reciprocal.inflections, isEmpty);
    expect(reciprocal.discontinuous, isTrue);
  });

  test('partitions crossings, extrema and a nonstationary inflection', () {
    final result = scan('x^3-3*x');
    expect(result.inflections, [closeTo(0, 1e-5)]);
    expect(result.intervals.map((i) => i.lower), [
      -2,
      closeTo(-1.73205, 1e-5),
      closeTo(-1, 1e-5),
      closeTo(0, 1e-5),
      closeTo(1, 1e-5),
      closeTo(1.73205, 1e-5),
    ]);
    expect(result.intervals.map((i) => i.slope), [1, 1, -1, -1, 1, 1]);
    expect(result.intervals.map((i) => i.curvature), [-1, -1, -1, 1, 1, 1]);
    expect(result.intervals.map((i) => i.sign), [-1, 1, 1, -1, -1, 1]);
    expect(result.intervals.first.includeLower, isTrue);
    expect(result.intervals.first.includeUpper, isFalse);
    expect(result.intervals.last.includeUpper, isTrue);
  });

  test('splits at tangencies but requires a change of concavity', () {
    final result = scan('(x-0.12345)^4');
    expect(result.inflections, isEmpty);
    expect(result.intervals.map((i) => i.slope), [-1, 1]);
    expect(result.intervals.first.upper, closeTo(0.12345, 1e-6));
    expect(result.intervals.last.includeLower, isFalse);
    expect(scan('x^3+2').inflections, [closeTo(0, 1e-5)]);
    expect(scan('(x-0.121)^3+x').inflections, [closeTo(0.121, 1e-5)]);
    final turn = scan('(x-0.121)^2+1');
    expect(turn.intervals.first.upper, closeTo(0.121, 1e-5));
    expect(turn.intervals.last.lower, turn.intervals.first.upper);
    final fine = analyzeIntervals(
      const FormulaEntry(rawExpression: '(x-1/8192)^2'),
      0,
      1,
    );
    expect(fine.intervals.first.upper, 1 / 8192);
    expect(fine.intervals.first.slope, -1);
    expect(scan('x^10').discontinuous, isFalse);
    final shiftedCubic = analyzeIntervals(
      const FormulaEntry(rawExpression: '(x-1)^3'),
      -0.2,
      4.6,
    );
    expect(shiftedCubic.inflections, [1]);
    final edge = scan('(x-1/1024)^2+1');
    expect(edge.discontinuous, isFalse);
    expect(edge.intervals.first.upper, closeTo(1 / 1024, 1e-6));
    final shifted = scan('100000000000+x^2');
    expect(
      shifted.intervals.where((i) => i.upper <= 0).any((i) => i.slope == -1),
      isTrue,
    );
    expect(
      shifted.intervals.where((i) => i.lower >= 0).any((i) => i.slope == 1),
      isTrue,
    );
  });

  test('accounts for unequal probe spacing on a shifted line', () {
    final line = analyzeIntervals(
      const FormulaEntry(rawExpression: 'x-1'),
      1,
      1.1,
    );
    expect(line.discontinuous, isFalse);
    final part = line.intervals.single;
    expect(part.slope, 1);
    expect(part.curvature, 0);
    expect(part.includeLower, isFalse);
    expect(part.includeUpper, isTrue);
  });

  test('uses current bindings and clips open and closed endpoints', () {
    final result = analyzeIntervals(
      FormulaEntry(
        rawExpression: 'x-a',
        parsed: MathExpression.fromInput('x-a'),
        parameterValues: const {'a': 0.25},
        domainMinExpression: '-a',
        includeDomainMin: false,
        domainMax: 2,
      ),
      -1,
      1,
    );
    expect(result.intervals.first.lower, -0.25);
    expect(result.intervals.first.includeLower, isFalse);
    expect(result.intervals.first.upper, closeTo(0.25, 1e-9));
    expect(result.intervals.last.upper, 1);
    expect(result.intervals.last.includeUpper, isTrue);
    expect(scan('x+2').intervals.first.includeLower, isFalse);
    final sine = analyzeIntervals(
      const FormulaEntry(rawExpression: '1000000*sin(pi*x)'),
      0.5,
      1,
    );
    expect(sine.intervals.last.includeUpper, isFalse);
  });

  test('does not bridge holes or classify poles as inflections', () {
    for (final source in ['1/x', '1/(x-0.12345)', '1/(x-0.12345)^2']) {
      final pole = source == '1/x' ? 0 : 0.12345;
      final result = scan(source);
      expect(result.discontinuous, isTrue, reason: source);
      expect(result.inflections, isEmpty);
      expect(result.intervals, isNotEmpty);
      expect(
        result.intervals.any((i) => i.lower < pole && i.upper > pole),
        isFalse,
      );
    }
    final hidden = scan('1/abs(x-1/2048)');
    expect(hidden.discontinuous, isTrue);
    expect(
      hidden.intervals.any((i) => i.lower < 1 / 2048 && i.upper > 1 / 2048),
      isFalse,
    );
    final jump = analyzeIntervals(
      const FormulaEntry(rawExpression: '2+x-floor(x)/512'),
      0,
      2,
    );
    expect(jump.discontinuous, isTrue);
    expect(
      jump.intervals.any(
        (i) => i.lower < 1 && i.upper >= 1 && (i.upper > 1 || i.includeUpper),
      ),
      isFalse,
    );
    final rising = scan('3+x+floor(x)/256');
    expect(rising.discontinuous, isTrue);
    expect(rising.intervals.any((i) => i.lower < 1 && i.upper > 1), isFalse);
    final hole = analyzeIntervals(
      const FormulaEntry(rawExpression: '(x+0.45)/(x+0.45)'),
      -1,
      0.1,
    );
    expect(
      hole.intervals.any((i) => i.lower < -0.45 && i.upper > -0.45),
      isFalse,
    );
    final cancelled = scan('2+x-floor(x-1/2048)/1024');
    expect(cancelled.discontinuous, isTrue);
    expect(
      cancelled.intervals.any((i) => i.lower < 1 / 2048 && i.upper > 1 / 2048),
      isFalse,
    );
    final missed = analyzeIntervals(
      const FormulaEntry(rawExpression: '(x-1/8192)^2-1e-9'),
      0,
      1,
    );
    expect(missed.uncertain, isTrue);
    expect(
      missed.intervals.any(
        (i) => i.lower < 1 / 8192 && i.upper > 1 / 8192 && i.sign == 1,
      ),
      isFalse,
    );
    final smallJump = analyzeIntervals(
      const FormulaEntry(rawExpression: '2+x-3*floor(x)/16384'),
      0,
      2,
    );
    expect(smallJump.discontinuous, isTrue);
    expect(smallJump.intervals.any((i) => i.lower < 1 && i.upper > 1), isFalse);
    final tinyJump = analyzeIntervals(
      const FormulaEntry(rawExpression: '2+x-floor(x)/16384'),
      0,
      2,
    );
    expect(tinyJump.intervals.any((i) => i.lower < 1 && i.upper > 1), isFalse);
    for (final divisor in [16384, 65536]) {
      final rise = analyzeIntervals(
        FormulaEntry(rawExpression: '2+x+floor(x)/$divisor'),
        0,
        2,
      );
      expect(rise.discontinuous, isTrue);
      expect(rise.intervals.any((i) => i.lower < 1 && i.upper > 1), isFalse);
    }
    final masked = scan('2+1/(1/x)');
    expect(masked.discontinuous, isTrue);
    expect(masked.intervals.any((i) => i.lower < 0 && i.upper > 0), isFalse);
    expect(scan('sqrt(x)').intervals.first.lower, 0);
  });

  test('distinguishes invalid and undersampled ranges', () {
    const formula = FormulaEntry(rawExpression: 'x');
    expect(
      analyzeIntervals(formula, 0, double.infinity).status,
      IntervalStatus.invalidInterval,
    );
    expect(scan('sqrt(x-4)').status, IntervalStatus.invalidDomain);
    expect(scan('x+1/(1/(x-x))').status, IntervalStatus.invalidDomain);
    expect(
      analyzeIntervals(formula, 1e16, 1e16 + 2).status,
      IntervalStatus.insufficient,
    );
    expect(scan('sin(10000*x)').uncertain, isTrue);
  });
}
