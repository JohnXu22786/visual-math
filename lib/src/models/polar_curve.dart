part of 'math_expression.dart';

/// Keep the original expression as the source of truth for document reloads.
MathExpression? _parsePolar(String input, Map<String, double> bindings) {
  if (!input.startsWith('r')) return null;
  final prefix = RegExp(
    r'^r\s*(?:(?:\\left\s*)?\(\s*(θ|\\?theta|deg)\s*(?:\\right\s*)?\))?\s*'
    r'(<=|>=|=|≤|≥|<|>|\\leq?(?![a-zA-Z])|\\geq?(?![a-zA-Z]))',
  ).firstMatch(input);
  if (prefix == null) return null;
  final source = input.substring(prefix.end).replaceAll('θ', ' theta ');
  final degrees = prefix[1] == 'deg';
  final relation = switch (prefix[2]!) {
    '<=' || r'\leq' || r'\le' => '≤',
    '>=' || r'\geq' || r'\ge' => '≥',
    final op => op,
  };
  try {
    final radius = MathExpression._normalizeExpression(source);
    if (RegExp(r'\b[xy]\b').hasMatch(radius) && prefix[1] == null) return null;
    if (radius.isEmpty || RegExp(r'\b[xyrt]\b').hasMatch(radius)) {
      throw const FormatException('请使用 θ 表示极角，半径不能含 x、y、r 或 t。');
    }
    final names = MathExpression._extractParameters(radius)
      ..removeAll({'theta', 'deg'});
    final evaluate = MathExpressionParser.parse(
      radius,
      variables: {...names, 'theta', 'deg'},
      requireFinite: true,
    );
    return MathExpression._(
      rawExpression: input,
      normalizedExpression: radius,
      latexDisplay: input,
      type: MathExpressionType.parametric,
      parameters: names,
      evaluator: (_) => double.nan,
      curve: _ParametricCurve.polar(relation, degrees, (values) {
        final t = values['t']!;
        final angle = degrees ? t * (math.pi / 180) : t;
        values['theta'] = angle;
        values['deg'] = degrees ? t : t * (180 / math.pi);
        final r = evaluate(values);
        // Inequalities constrain a physical distance, unlike signed curves.
        final distance = relation == '=' ? r : math.max(0.0, r);
        return {
          't': t,
          'theta': angle,
          'r': r,
          'x': distance * math.cos(angle),
          'y': distance * math.sin(angle),
        };
      }),
    ).withParameters(bindings);
  } on FormatException catch (error) {
    return MathExpression._(
      rawExpression: input,
      normalizedExpression: '',
      latexDisplay: input,
      type: MathExpressionType.parametric,
      parameters: {},
      evaluator: (_) => double.nan,
      parseError: error.toString(),
    );
  }
}
