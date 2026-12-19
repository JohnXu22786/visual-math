import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  RootSearchResult search(String source) =>
      findRoots(FormulaEntry(rawExpression: source), -1, 1);

  test('captures closed endpoints and interior crossings with evidence', () {
    final result = search('(x^2-1)*(x^2-0.2)');
    expect(result.status, RootSearchStatus.found);
    expect(search('x*(x-0.00390625)').candidates.map((r) => r.x), [
      0,
      0.00390625,
    ]);
    expect(result.candidates.map((r) => r.x), [
      -1,
      closeTo(-0.4472135955, 1e-9),
      closeTo(0.4472135955, 1e-9),
      1,
    ]);
    final shifted = findRoots(
      const FormulaEntry(rawExpression: '(x-1000000000000)*(x-1000000000001)'),
      1e12,
      1e12 + 512,
    );
    expect(shifted.status, RootSearchStatus.found);
    expect(shifted.candidates.map((r) => r.x), [1e12, 1e12 + 1]);
    const sine = FormulaEntry(rawExpression: 'sin(pi*x)', domainMax: 1);
    final endpoint = findRoots(sine, 0.5, 1).candidates.single;
    expect(endpoint.x, 1);
    expect(endpoint.residual, lessThan(1e-14));
    expect(
      findRoots(sine.copyWith(includeDomainMax: false), 0.5, 1).status,
      RootSearchStatus.noCandidate,
    );
    expect(findRoots(sine, -1, -0.5).candidates.single.x, -1);
    for (final root in result.candidates) {
      expect(root.converged, isTrue);
      expect(root.residual, lessThan(1e-9));
      expect(root.x, inInclusiveRange(root.lower, root.upper));
    }
  });

  test('refines off-grid tangencies and rejects positive minima', () {
    final root = search('-(x-0.13579)^2').candidates.single;
    expect(root.converged, isTrue);
    expect(root.x, closeTo(0.13579, 1e-9));
    expect(search('(x-0.13579)^2+1').status, RootSearchStatus.noCandidate);
    expect(search('0.00000000001').status, RootSearchStatus.noCandidate);
    final plateau = search('x^1000').candidates.single;
    expect(plateau.converged, isFalse);
    expect(plateau.lower, lessThan(0));
    expect(plateau.upper, greaterThan(0));
    final refined = search("((x-0.123046875)^2+0.00000001)^50")
        .candidates
        .single;
    expect(refined.stop, RootStop.zeroInterval);
    expect(refined.converged, isFalse);
  });

  test('rebinds parameters and respects open and clipped domains', () {
    final formula = FormulaEntry(
      rawExpression: '(x-a)*(x+1)',
      parsed: MathExpression.fromInput('(x-a)*(x+1)'),
      parameterValues: const {'a': 0.25},
      domainMinExpression: '-1',
      includeDomainMin: false,
      domainMaxExpression: 'a',
    );
    expect(findRoots(formula, -3, 3).candidates.single.x, 0.25);
    expect(
      findRoots(formula.copyWith(includeDomainMax: false), -3, 3).status,
      RootSearchStatus.noCandidate,
    );
    expect(findRoots(formula, 1, 3).status, RootSearchStatus.invalidDomain);
    const mixed = FormulaEntry(
      rawExpression: 'x*(x-1)',
      domainMin: 0,
      includeDomainStart: false,
      domainEndExpression: '1',
      includeDomainMax: false,
    );
    expect(findRoots(mixed, 0, 1).candidates.map((root) => root.x), [0, 1]);
  });

  test('a sign flip across a pole or jump does not establish a root', () {
    for (final source in [
      '1/(x-0.12345)',
      '0.0000000000001/(x-0.000000000001)',
      '0.00000000001*(x-0.12345)/abs(x-0.12345)',
    ]) {
      final result = search(source);
      expect(result.status, RootSearchStatus.unconverged);
      expect(result.candidates.single.converged, isFalse);
    }
  });

  test('distinguishes invalid input, empty and partially finite searches', () {
    expect(search('x=1').status, RootSearchStatus.invalidExpression);
    expect(
      findRoots(
        const FormulaEntry(rawExpression: 'x'),
        1,
        double.infinity,
      ).status,
      RootSearchStatus.invalidInterval,
    );
    expect(search('sqrt(x-2)').status, RootSearchStatus.invalidDomain);
    expect(search('1/x').status, RootSearchStatus.noCandidate);
    final result = search('sqrt(x)-0.5');
    expect(result.skippedInvalid, isTrue);
    expect(result.candidates.single.x, 0.25);
  });
}
