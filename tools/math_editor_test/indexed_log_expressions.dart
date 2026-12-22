import 'dart:convert';

import '../../lib/src/models/math_expression.dart';

void main() {
  const inputs = [
    'log(x,8)',
    r'\log_{x}(8)',
    'log(2,x)',
    r'\log_{2}(x)',
  ];
  const values = [
    -1.0,
    0.0,
    0.5,
    1 - 1e-12,
    1.0,
    1 + 1e-12,
    2.0,
    8.0,
    double.infinity,
    double.negativeInfinity,
    double.nan,
  ];

  print(
    jsonEncode([
      for (final input in inputs)
        {
          'js': MathExpression.toJsExpression(input),
          'dart': [
            for (final value in values)
              MathExpression.fromInput(input).evaluator(value).toString(),
          ],
        },
    ]),
  );
}
