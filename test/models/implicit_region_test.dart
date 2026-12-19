import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/implicit_region.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  const bounds = Rect.fromLTRB(-2, -2, 2, 2);
  FormulaEntry f(String source) => FormulaEntry(
    rawExpression: source,
    parsed: MathExpression.fromInput(source),
  );

  test('intersections respect strict contours, domains and the viewport', () {
    final region = ImplicitRegion(bounds, {
      f('x^2+y^2=1'): '≤',
      f('y=0'): '>',
      f(
        'x=2',
      ).copyWith(domainStartExpression: '-1/2', includeDomainStart: false): '<',
    });
    expect(region.at(const Offset(0, 1)), Membership.inside);
    expect(region.at(Offset.zero), Membership.outside);
    expect(region.at(const Offset(-0.5, 0.1)), Membership.outside);
    expect(region.at(const Offset(-0.49, 0.1)), Membership.inside);
    const bindings = {'pi': 1.0};
    final overridden = FormulaEntry(
      rawExpression: 'x=pi',
      parsed: MathExpression.fromInput('x=pi', parameterValues: bindings),
      parameterValues: bindings,
    );
    expect(overridden.parsed!.implicitEvaluator!(1, 0), 0);
    expect(
      ImplicitRegion(bounds, {overridden: '<'}).at(const Offset(1, 0)),
      Membership.outside,
    );
    final half = ImplicitRegion(bounds, {f('x=2'): '≥'});
    expect(half.at(const Offset(2, 1)), Membership.inside);
    expect(half.at(const Offset(3, 1)), Membership.outside);
  });

  test('undefined samples do not fill holes or veto a valid union member', () {
    final rules = {f('1/x=y'): '<', f('y=0'): '≥'};
    expect(ImplicitRegion(bounds, rules).at(Offset.zero), Membership.undefined);
    final union = ImplicitRegion(bounds, rules, union: true);
    expect(union.at(Offset.zero), Membership.inside);
    expect(union.at(const Offset(0, -1)), Membership.undefined);
    expect(union.sample().undefined, isTrue);
  });

  test('sampled islands have exposed edges and can miss thin regions', () {
    final region = ImplicitRegion(bounds, {
      f('(x-1)^2+y^2=0.25'): '<',
      f('(x+1)^2+y^2=0.25'): '≤',
    }, union: true);
    final grid = region.sample();
    expect(grid.components, 2);
    expect(grid.clipped, isFalse);
    for (final (a, b) in grid.edges) {
      final p = (a + b) / 2;
      expect((Offset(p.dx.abs() - 1, p.dy)).distance, closeTo(0.5, grid.step));
    }
    expect(grid.edges, isNotEmpty);
    final thin = ImplicitRegion(bounds, {f('x^2=0'): '≤'});
    expect(thin.sample().components, 0);
    expect(thin.at(Offset.zero), Membership.inside);
    expect(ImplicitRegion(bounds, {f('x=0'): '<'}).sample().clipped, isTrue);
  });

  test('nested division cannot hide a pole from point or grid checks', () {
    final region = ImplicitRegion(bounds, {f('1/(1/x)=1'): '<'});
    expect(region.at(Offset.zero), Membership.undefined);
    expect(region.sample().components, 2);
    expect(
      ImplicitRegion(bounds, {f('log(x,2)=0'): '≤'}).at(Offset.zero),
      Membership.undefined,
    );
  });

  test('underflow cannot turn a positive value into a closed boundary', () {
    for (final op in ['≤', '>']) {
      final region = ImplicitRegion(bounds, {f('exp(-1000-x^2-y^2)=0'): op});
      expect(region.at(Offset.zero), Membership.uncertain);
      expect(region.sample().uncertain, isTrue);
    }
  });

  test('finite approximations of trigonometric poles cannot fill the view', () {
    const root = Offset(1.5707963267948966, 0);
    expect(RegionCondition(f('1/(1/cos(x))=0'), '≤').canDraw(root), isFalse);
    for (final rule in ['x^2-2=0', 'x^2=2']) {
      expect(
        RegionCondition(
          f(rule),
          '≤',
        ).canDraw(const Offset(1.4142135623730951, 0)),
        isTrue,
      );
    }
    expect(RegionCondition(f('cos(x)=0'), '≤').canDraw(root), isTrue);
    expect(RegionCondition(f('1/sec(x)=0'), '≤').canDraw(root), isFalse);
    for (final value in [
      'tan(pi/2)',
      'sec(pi/2)',
      'cot(pi)',
      'csc(pi)',
      '1/sin(pi)',
      '1/cos(pi/2)',
      '1/tan(pi)',
    ]) {
      final region = ImplicitRegion(bounds, {f('$value+x=0'): '>'});
      expect(region.at(Offset.zero), Membership.uncertain);
      expect(region.sample().cells, isEmpty);
    }
    expect(
      ImplicitRegion(bounds, {f('tan(pi/2-0.001)+x=0'): '>'}).at(Offset.zero),
      Membership.inside,
    );
  });

  test('invalid and uncertain endpoints cannot silently become zero', () {
    for (final (source, state) in [
      ('1/(1/0)', Membership.undefined),
      ('exp(-1000)', Membership.uncertain),
    ]) {
      final region = ImplicitRegion(bounds, {
        f('y=0').copyWith(domainStartExpression: source): '≥',
      });
      expect(region.at(const Offset(1, 1)), state);
      expect(region.sample().cells, isEmpty);
    }
  });

  test('rounding at hyperbolic asymptotes cannot imply equality', () {
    for (final source in ['floor(tanh(30+x))=0.5', 'coth(30+x)=1']) {
      final region = ImplicitRegion(bounds, {f(source): '≥'});
      expect(region.at(Offset.zero), Membership.uncertain);
      expect(region.sample().uncertain, isTrue);
    }
  });

  test('loss of a coordinate cannot make an inequality an identity', () {
    expect(
      ImplicitRegion(bounds, {
        f('x=100000000000000000000'): '<',
      }).at(const Offset(1, 0)),
      Membership.inside,
    );
    for (final op in ['+', '-']) {
      final region = ImplicitRegion(bounds, {
        f('100000000000000000000${op}x=100000000000000000000'): '≤',
      });
      expect(region.at(const Offset(1, 0)), Membership.uncertain);
      expect(region.at(Offset.zero), Membership.inside);
      expect(region.sample().cells, isEmpty);
    }
  });

  test('near-integer rounding cannot shift a discontinuous boundary', () {
    final region = ImplicitRegion(bounds, {f('floor(sqrt(3)^2)+x=3'): '<'});
    expect(region.at(const Offset(0.5, 0)), Membership.uncertain);
    expect(region.sample().uncertain, isTrue);
  });

  test('numerical overflow and cancellation leave the answer uncertain', () {
    for (final source in ['exp(1000+x)=0', '1/(0.3-0.1-0.2)=x']) {
      final region = ImplicitRegion(bounds, {
        f(source): source.startsWith('exp') ? '>' : '<',
      });
      expect(region.at(Offset.zero), Membership.uncertain, reason: source);
      final grid = region.sample();
      expect(grid.uncertain, isTrue);
      expect(grid.undefined, isFalse);
      expect(grid.cells, isEmpty);
    }
  });

  test('exposed domain edges follow the combined predicate', () {
    final a = f('y=3')
        .copyWith(domainMin: 0, domainMax: 1, includeDomainMin: false);
    final grid = ImplicitRegion(bounds, {a: '≤'}).sample();
    expect(grid.domainEdges.map((e) => (e.$1.dx, e.$3)).toSet(), {
      (0.0, false),
      (1.0, true),
    });
    final union = ImplicitRegion(bounds, {
      a: '≤',
      f('x=0.5'): '<',
    }, union: true).sample();
    expect(union.domainEdges.map((e) => e.$1.dx).toSet(), {1.0});
  });
}
