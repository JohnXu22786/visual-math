import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('MathLive circle, hyperbola, and parameterized line inputs plot', () {
    final circle = MathExpression.fromInput(
      r'x^{2}+\left(y-\sqrt2\right)^{2}=2',
    );
    expect(circle.isValid, isTrue, reason: circle.parseError);
    expect(circle.type, MathExpressionType.implicit);
    expect(circle.implicitEvaluator!(0, math.sqrt2), closeTo(-2, 1e-12));

    final unbracedRadicand = MathExpression.fromInput(r'\sqrt23');
    expect(
      unbracedRadicand.isValid,
      isTrue,
      reason: unbracedRadicand.parseError,
    );
    expect(unbracedRadicand.evaluator(0), closeTo(math.sqrt2 * 3, 1e-12));
    final spacedRadicand = MathExpression.fromInput(r'\sqrt 2');
    expect(spacedRadicand.isValid, isTrue, reason: spacedRadicand.parseError);
    expect(spacedRadicand.evaluator(0), closeTo(math.sqrt2, 1e-12));
    final unicodeRadicand = MathExpression.fromInput('√2');
    expect(unicodeRadicand.isValid, isTrue, reason: unicodeRadicand.parseError);
    expect(unicodeRadicand.evaluator(0), closeTo(math.sqrt2, 1e-12));
    expect(MathExpression.fromInput(r'\sqrtfoo').isValid, isFalse);
    expect(MathExpression.fromInput('√x').isValid, isFalse);

    final hyperbola = MathExpression.fromInput(r'x^{2}-y^{2}=1');
    expect(hyperbola.isValid, isTrue, reason: hyperbola.parseError);
    expect(hyperbola.implicitEvaluator!(2, math.sqrt(3)), closeTo(0, 1e-12));

    final line = MathExpression.fromInput('y=kx', parameterValues: {'k': 1.8});
    expect(line.isValid, isTrue, reason: line.parseError);
    expect(line.parameters, {'k'});
    expect(line.evaluator(2), closeTo(3.6, 1e-12));
  });

  test('rendered letter boundaries discover the coefficient and retain x', () {
    for (final entry in <String, (String, double)>{
      'A x': ('A', 6),
      'a x': ('a', 6),
      'A 2': ('A', 4),
      'a 23': ('a', 46),
      '2 A': ('A', 4),
    }.entries) {
      final formula = MathExpression.fromInput(
        entry.key,
        parameterValues: {entry.value.$1: 2},
      );
      expect(formula.isValid, isTrue, reason: entry.key);
      expect(formula.parameters, {entry.value.$1}, reason: entry.key);
      expect(formula.evaluator(3), entry.value.$2, reason: entry.key);
    }
    for (final entry in <String, double>{
      '1 e 3': 8.154845485377136,
      'e E': 7.38905609893065,
      r'\sin\left(x a_{12}\right)+1': 0.7205845018010741,
    }.entries) {
      final formula = MathExpression.fromInput(
        entry.key,
        parameterValues: {'a_12': 2},
      );
      expect(formula.isValid, isTrue, reason: entry.key);
      expect(
        formula.evaluator(3),
        closeTo(entry.value, 1e-10),
        reason: entry.key,
      );
    }
  });

  test('exact roman identifier namespaces preserve legacy parameter names', () {
    for (final name in [
      'foo',
      'Ax',
      'A2',
      'a2ln2',
      'constructor',
      'foo_bar_baz',
      'foo_pi_ln2',
      'foo_',
    ]) {
      final raw = MathExpression.fromInput(
        '$name*x',
        parameterValues: {name: 2},
      );
      final romanName = name.replaceAll('_', r'\_');
      final rendered = MathExpression.fromInput(
        '\\mathrm{$romanName}\\cdot x+1',
        parameterValues: {name: 2},
      );
      expect(raw.isValid, isTrue, reason: name);
      expect(raw.parameters, {name}, reason: name);
      expect(raw.evaluator(3), 6, reason: name);
      expect(rendered.isValid, isTrue, reason: name);
      expect(rendered.parameters, {name}, reason: name);
      expect(rendered.evaluator(3), 7, reason: name);
    }
    final adjacent = MathExpression.fromInput(
      r'\mathrm{Ax}x',
      parameterValues: {'Ax': 2},
    );
    expect(adjacent.isValid, isTrue);
    expect(adjacent.parameters, {'Ax'});
    expect(adjacent.evaluator(3), 6);
    final scripted = MathExpression.fromInput(
      r'\mathrm{foo\_bar}_{12}x',
      parameterValues: {'foo_bar_12': 2},
    );
    expect(scripted.isValid, isTrue);
    expect(scripted.parameters, {'foo_bar_12'});
    expect(scripted.evaluator(3), 6);
    for (final source in [
      r'\mathrm{x+1}',
      r'\mathrm{d x}',
      r'\mathrm{\int}',
      r'\mathrm{unknown}(x)',
      r'\text{Ax}',
    ]) {
      expect(MathExpression.fromInput(source).isValid, isFalse, reason: source);
    }
  });

  test(
    'escaped consecutive underscores retain imported parameter identity',
    () {
      for (final name in ['foo__bar', 'foo___', 'foo__bar_']) {
        final escaped = name.replaceAll('_', r'\_');
        final formula = MathExpression.fromInput(
          '\\mathrm{$escaped}\\cdot x',
          parameterValues: {name: 2},
        );
        expect(formula.isValid, isTrue, reason: name);
        expect(formula.parameters, {name}, reason: name);
        expect(formula.evaluator(3), 6, reason: name);
      }
      final scripted = MathExpression.fromInput(
        r'\mathrm{foo\_\_bar}_{1}x',
        parameterValues: {'foo__bar_1': 2},
      );
      expect(scripted.isValid, isTrue);
      expect(scripted.parameters, {'foo__bar_1'});
      expect(scripted.evaluator(3), 6);
      for (final source in [
        r'foo\_\_bar x',
        r'\mathrm{foo\_\_bar}_{x+1}',
        r'\mathrm{foo\_\_bar}_{\pi}',
        r'a_\pi x',
      ]) {
        expect(
          MathExpression.fromInput(source).isValid,
          isFalse,
          reason: source,
        );
      }
    },
  );

  test(
    'missing Greek forms stay distinct adjustable parameters after rendering',
    () {
      for (final name in [
        'omicron',
        'varpi',
        'varrho',
        'varsigma',
        'varkappa',
        'digamma',
        'Alpha',
        'Beta',
        'Epsilon',
        'Zeta',
        'Eta',
        'Iota',
        'Kappa',
        'Mu',
        'Nu',
        'Omicron',
        'Rho',
        'Tau',
        'Chi',
      ]) {
        final formula = MathExpression.fromInput(
          '\\${name}x',
          parameterValues: {name: 2},
        );
        // A LaTeX control word needs separation from an adjacent letter.
        final separated = MathExpression.fromInput(
          '\\$name x',
          parameterValues: {name: 2},
        );
        expect(separated.isValid, isTrue, reason: name);
        expect(separated.parameters, {name});
        expect(separated.evaluator(3), 6);
        expect(
          formula.isValid,
          isFalse,
          reason: 'invalid joined command: $name',
        );
        final implicit = MathExpression.fromInput(
          'x\\${name}_{2}+y=1',
          parameterValues: {'${name}_2': 2},
        );
        expect(implicit.isValid, isTrue, reason: name);
        expect(implicit.parameters, {'${name}_2'});
        expect(implicit.implicitEvaluator!(3, 1), 6);
      }
    },
  );
  test(
    'postfixes, fences and remainder preserve grouping and boundary values',
    () {
      for (final entry in <String, double>{
        r'\left\lfloor x-0.2\right\rfloor': -1,
        r'\left\lceil x+0.2\right\rceil': 1,
        r'\operatorname{round}\left(x+0.6\right)': 1,
        'sin(x)!': 1,
        'sin (x)!': 1,
        r'\left(x+3\right)!': 6,
        r'\frac{\left(x+3\right)!}{2}': 3,
        r'\frac{6}{2}!': 6,
        r'\frac{5}{2}\%': 0.025,
        r'\frac{6}{2}^{2}': 9,
        r'\frac{\frac{12}{2}}{2}!': 6,
        r'\left(x+2\right)^{2}!': 24,
        r'2^{3!}': 64,
        r'\left(x+5\right)\bmod2': 1,
        r'\left(x+25\right)\%': 0.25,
        r'100\%\cdot2': 2,
        r'1e-3+2E-3': 0.003,
        'log2e': 1.4426950408889634,
        'log10e': 0.4342944819032518,
        'PI': 3.141592653589793,
        r'\pi2': 6.283185307179586,
        r'2\ln\left(2\right)+1': 2.386294361119891,
        r'2\frac{1}{\sqrt{2}}+1': 2.414213562373095,
        'a2ln2+1': 2,
      }.entries) {
        final formula = MathExpression.fromInput(entry.key);
        expect(formula.isValid, isTrue, reason: entry.key);
        expect(
          formula.evaluator(0),
          closeTo(entry.value, 1e-10),
          reason: entry.key,
        );
      }
      expect(MathExpression.fromInput('fact(-1)').samplePoints(), isEmpty);
    },
  );

  test(
    'copied Unicode operators and pi preserve numeric and plotted values',
    () {
      const pasted = '2×x − 1·x + 6÷3 + π';
      const supported = '2*x - 1*x + 6/3 + pi';
      final shorthand = MathExpression.fromInput(pasted);
      final explicit = MathExpression.fromInput(supported);

      expect(shorthand.isValid, isTrue, reason: shorthand.parseError);
      expect(explicit.isValid, isTrue, reason: explicit.parseError);
      for (final x in [-3.0, 0.0, 2.5]) {
        expect(shorthand.evaluator(x), closeTo(explicit.evaluator(x), 1e-10));
      }
      final shorthandPlot = shorthand.samplePoints(
        xMin: -2,
        xMax: 2,
        numPoints: 9,
      );
      final explicitPlot = explicit.samplePoints(
        xMin: -2,
        xMax: 2,
        numPoints: 9,
      );
      expect(shorthandPlot.length, explicitPlot.length);
      for (var index = 0; index < shorthandPlot.length; index++) {
        expect(
          shorthandPlot[index]['x'],
          closeTo(explicitPlot[index]['x']!, 1e-10),
        );
        expect(
          shorthandPlot[index]['y'],
          closeTo(explicitPlot[index]['y']!, 1e-10),
        );
      }
    },
  );

  test('Unicode grouped roots and paired bars match supported functions', () {
    for (final entry in <String, String>{
      '√(x)+|x|': 'sqrt(x)+abs(x)',
      '√(x+1)+|x−2|': 'sqrt(x+1)+abs(x-2)',
    }.entries) {
      final shorthand = MathExpression.fromInput(entry.key);
      final explicit = MathExpression.fromInput(entry.value);
      expect(shorthand.isValid, isTrue, reason: shorthand.parseError);
      expect(explicit.isValid, isTrue, reason: explicit.parseError);
      for (final x in [0.0, 1.0, 3.0]) {
        expect(
          shorthand.evaluator(x),
          closeTo(explicit.evaluator(x), 1e-10),
          reason: entry.key,
        );
      }
      final shorthandPlot = shorthand.samplePoints(
        xMin: 0,
        xMax: 4,
        numPoints: 9,
      );
      final explicitPlot = explicit.samplePoints(
        xMin: 0,
        xMax: 4,
        numPoints: 9,
      );
      expect(shorthandPlot.length, explicitPlot.length, reason: entry.key);
      for (var index = 0; index < shorthandPlot.length; index++) {
        expect(
          shorthandPlot[index]['y'],
          closeTo(explicitPlot[index]['y']!, 1e-10),
          reason: entry.key,
        );
      }
    }
  });

  test(
    'bounded trig shorthand matches explicit parentheses and editor LaTeX',
    () {
      const pairs = <(String, String)>{
        ('sin x', 'sin(x)'),
        ('sin^2(x)', 'sin(x)^2'),
        (r'\sin x', 'sin(x)'),
        (r'\sin^2\left(x\right)', 'sin(x)^2'),
        (r'\sin^{2}\left(x\right)', 'sin(x)^2'),
      };
      for (final (source, equivalent) in pairs) {
        final shorthand = MathExpression.fromInput(source);
        final explicit = MathExpression.fromInput(equivalent);
        expect(
          shorthand.isValid,
          isTrue,
          reason: '$source: ${shorthand.parseError}',
        );
        expect(explicit.isValid, isTrue, reason: equivalent);
        for (final x in [-2.0, 0.0, 1.25]) {
          expect(
            shorthand.evaluator(x),
            closeTo(explicit.evaluator(x), 1e-10),
            reason: source,
          );
        }
        final shorthandPlot = shorthand.samplePoints(
          xMin: -2,
          xMax: 2,
          numPoints: 9,
        );
        final explicitPlot = explicit.samplePoints(
          xMin: -2,
          xMax: 2,
          numPoints: 9,
        );
        expect(shorthandPlot.length, explicitPlot.length, reason: source);
        for (var index = 0; index < shorthandPlot.length; index++) {
          expect(
            shorthandPlot[index]['y'],
            closeTo(explicitPlot[index]['y']!, 1e-10),
            reason: source,
          );
        }
      }
    },
  );

  test('ambiguous trig shorthand and unfinished delimiters stay unplotted', () {
    for (final source in [
      'sin 2x',
      'sin x^2',
      '√(x',
      '|x',
      'sin',
      'sin(x',
      r'\left|x',
    ]) {
      final expression = MathExpression.fromInput(source);
      expect(expression.isValid, isFalse, reason: source);
      expect(expression.parseError, contains('括号'), reason: source);
      expect(expression.samplePoints(), isEmpty, reason: source);
    }
  });

  test(
    'Greek and subscript parameters work in explicit and implicit formulas',
    () {
      final explicit = MathExpression.fromInput(
        r'\alpha x+a_{12}',
        parameterValues: {'alpha': 2, 'a_12': 3},
      );
      expect(explicit.isValid, isTrue);
      expect(explicit.parameters, {'alpha', 'a_12'});
      expect(explicit.evaluator(4), 11);
      expect(explicit.withParameters({'alpha': 3, 'a_12': 1}).evaluator(4), 13);
      final implicit = MathExpression.fromInput(r'\alpha x+y=a_{12}');
      expect(implicit.isValid, isTrue);
      expect(implicit.parameters, {'alpha', 'a_12'});
      expect(implicit.implicitEvaluator!(2, 1), 2);
      expect(
        implicit.withParameters({'alpha': 2, 'a_12': 3}).implicitEvaluator!(
          1,
          1,
        ),
        0,
      );
      for (final entry in {
        r'a_{12}x': 'a_12',
        r'a_{b}x': 'a_b',
        r'\alpha_{b}x': 'alpha_b',
        r'\alpha_{12}x': 'alpha_12',
        r'x\alpha_{12}': 'alpha_12',
        r'xa_{12}': 'a_12',
        r'a_{pi}x': 'a_pi',
        r'\alpha_{ln2}x': 'alpha_ln2',
        r'a_{asin}x': 'a_asin',
        r'a_{1e3}x': 'a_1e3',
        r'\mathrm{foo}_{12}x': 'foo_12',
        r'\mathrm{foo}_{bar_baz}x': 'foo_bar_baz',
        r'\mathrm{alpha}_{12}x': 'alpha_12',
        r'\mathrm{pi}_{1}x': 'pi_1',
      }.entries) {
        final adjacent = MathExpression.fromInput(
          entry.key,
          parameterValues: {entry.value: 2},
        );
        expect(adjacent.isValid, isTrue);
        expect(adjacent.parameters, {entry.value});
        expect(adjacent.evaluator(4), 8, reason: entry.key);
      }
    },
  );

  test(
    'multivalued and unknown function syntax does not produce a fake curve',
    () {
      for (final latex in [r'x\pm1', r'x\mp1', '3!!', 'unknown(x)']) {
        expect(MathExpression.fromInput(latex).isValid, isFalse, reason: latex);
      }
    },
  );

  test('coordinate factors multiply adjacent parenthesized functions', () {
    for (final source in [
      'xcos(u)',
      'x cos(u)',
      'x*cos(u)',
      r'x\cos(u)',
      r'x\operatorname{cos}(u)',
    ]) {
      final formula = MathExpression.fromInput(
        source,
        parameterValues: {'u': 0.4},
      );
      expect(formula.isValid, isTrue, reason: '$source: ${formula.parseError}');
      expect(formula.parameters, {'u'}, reason: source);
      expect(formula.evaluator(3), closeTo(3 * math.cos(0.4), 1e-10));
    }

    final implicit = MathExpression.fromInput(
      'xycos(u)+ysin(u)=0',
      parameterValues: {'u': 0.0},
    );
    expect(implicit.isValid, isTrue, reason: implicit.parseError);
    expect(implicit.parameters, {'u'});
    expect(implicit.implicitEvaluator!(2, 3), 6);
    expect(
      implicit.withParameters({'u': 3.141592653589793 / 2}).implicitEvaluator!(
        2,
        3,
      ),
      closeTo(3, 1e-10),
    );

    final inverse = MathExpression.fromInput('xasin(u)+yacos(u)=0');
    expect(inverse.isValid, isTrue, reason: inverse.parseError);
    expect(inverse.parameters, {'u'});
    expect(inverse.implicitEvaluator!(2, 3), closeTo(3.141592653589793, 1e-10));

    final postfix = MathExpression.fromInput(
      'xcos(u)!',
      parameterValues: {'u': 0},
    );
    expect(postfix.isValid, isTrue, reason: postfix.parseError);
    expect(postfix.evaluator(2), closeTo(2, 1e-10));

    final namedLookalike = MathExpression.fromInput(
      'xcos*x',
      parameterValues: {'xcos': 2},
    );
    expect(namedLookalike.isValid, isTrue);
    expect(namedLookalike.parameters, {'xcos'});
    expect(namedLookalike.evaluator(3), 6);
    final standaloneLookalike = MathExpression.fromInput(
      'xcos',
      parameterValues: {'xcos': 2},
    );
    expect(standaloneLookalike.parameters, {'xcos'});
    expect(standaloneLookalike.evaluator(3), 2);

    final scientific = MathExpression.fromInput('1e-3xcos(u)');
    expect(scientific.isValid, isTrue, reason: scientific.parseError);
    expect(scientific.evaluator(1), closeTo(0.001 * math.cos(1), 1e-12));

    final signedCoefficient = MathExpression.fromInput('-2xcos(u)');
    expect(
      signedCoefficient.isValid,
      isTrue,
      reason: signedCoefficient.parseError,
    );
    expect(signedCoefficient.evaluator(3), closeTo(-6 * math.cos(1), 1e-10));

    final unknown = MathExpression.fromInput('xunknown(u)');
    expect(unknown.isValid, isFalse);
    expect(unknown.parseError, contains('插入 *'));

    for (final source in ['x(2)', 'x(x+1)']) {
      final coordinateProduct = MathExpression.fromInput(source);
      expect(
        coordinateProduct.isValid,
        isTrue,
        reason: '$source: ${coordinateProduct.parseError}',
      );
      expect(coordinateProduct.evaluator(3), source == 'x(2)' ? 6 : 12);
    }

    final signedTerm = MathExpression.fromInput(
      'x-2xcos(u)',
      parameterValues: {'u': 0},
    );
    expect(signedTerm.isValid, isTrue, reason: signedTerm.parseError);
    expect(signedTerm.evaluator(3), -3);
  });

  test('MathLive delimiters, fractions and roots preserve graph meaning', () {
    for (final entry in <String, double>{
      r'f\left(x\right)=\frac{x^{2}+1}{2}': 5,
      r'\sqrt[3]{x}': 3,
      r'\left|x-5\right|': 2,
      r'\log_{2}\left(x+1\right)': 2,
    }.entries) {
      final formula = MathExpression.fromInput(entry.key);
      expect(formula.isValid, isTrue, reason: entry.key);
      final x = entry.key.contains('sqrt') ? 27.0 : 3.0;
      expect(
        formula.evaluator(x),
        closeTo(entry.value, 0.0001),
        reason: entry.key,
      );
    }
  });
  test('indexed roots and logs keep nested absolute-value delimiters', () {
    final root = MathExpression.fromInput(r'\sqrt[3]{\left|x\right|}');
    final log = MathExpression.fromInput(
      r'\log_{2}\left(\left|x\right|\right)',
    );
    final variableBase = MathExpression.fromInput(r'\log_{x+1}\left(16\right)');
    expect(root.isValid, isTrue);
    expect(log.isValid, isTrue);
    expect(variableBase.isValid, isTrue);
    expect(root.evaluator(-27), closeTo(3, 0.0001));
    expect(log.evaluator(-8), closeTo(3, 0.0001));
    expect(variableBase.evaluator(3), closeTo(2, 0.0001));
  });
  test('incomplete and display-only math is rejected without fake curves', () {
    for (final source in [
      r'\frac{x}{\placeholder{}}',
      r'\int_{0}^{1}x\,dx',
      r'\begin{pmatrix}1&2\\3&4\end{pmatrix}',
      r'a_{x+1}',
      r'\alpha_{\frac{1}{2}}x',
      r'a_{\pi}x',
      r'a_{(x)}',
      r'a_{}',
      r'a_\pi x',
      r'\alpha_\theta x',
    ]) {
      expect(MathExpression.fromInput(source).isValid, isFalse, reason: source);
    }
  });
}
