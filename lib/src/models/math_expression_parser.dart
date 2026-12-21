import 'dart:math' as math;

part 'exact_graph_point.dart';

/// Checked arithmetic could not establish a reliable value.
class UncertainEvaluation implements Exception {
  final bool nearZero;
  const UncertainEvaluation({this.nearZero = false});
}

/// Compiles the numeric expression syntax used by the graph evaluators.
///
/// Expressions are parsed once and returned as a function of the supplied
/// variable values, so sampling a graph does not repeatedly parse its formula.
class MathExpressionParser {
  MathExpressionParser._(
    this._tokens,
    this._variables, [
    this._checked = false,
    this._requireFinite = false,
    this._allowApproximateZeros = false,
    this._onCancellation,
    this._rejectRoundedZeros = false,
  ]);
  final bool _checked;
  final bool _requireFinite;
  final bool _allowApproximateZeros;
  final void Function(double)? _onCancellation;
  final bool _rejectRoundedZeros;
  bool get _trackCancellation => _onCancellation != null || _rejectRoundedZeros;
  double _cancellationScale = 0;
  // A final sum may be rescaled or negated before becoming the output.
  // Never propagate this permission into a denominator or function call.
  late final _residualInputs = <_NumericExpression, List<_NumericExpression>>{};
  late final _residuals = <_NumericExpression>{};
  void _markResidual(_NumericExpression expression) {
    _residuals.add(expression);
    _residualInputs[expression]?.forEach(_markResidual);
  }

  bool get _checkDomain => _checked || _requireFinite;

  final List<_Token> _tokens;
  final Set<String> _variables;
  var _position = 0;

  /// Whether [name] is a function supported by this parser.
  static bool isSupportedFunction(String name) =>
      _unaryFunctions.containsKey(name) ||
      _binaryFunctions.containsKey(name) ||
      _variadicFunctions.containsKey(name);

  /// Parse [source] and return a compiled evaluator over [variables].
  /// With [checked], reject non-finite intermediate values and known
  /// underflows before an outer operation can hide them.
  /// [requireFinite] alone checks intermediate finiteness without the
  /// sign-certainty checks that would discard regular points like sin(π).
  /// [allowApproximateZeros] permits small final residuals and
  /// trigonometric zeros for finite differences that do not require a
  /// certified sign. Non-finite results still fail.
  /// [onCancellation] reports the scale of cancellation and lost addends
  /// for an absolute error estimate in approximate-zero mode.
  /// [rejectRoundedZeros] rejects checked intermediate residuals obscured
  /// by cancellation before a power or product can mask the uncertainty.
  static double Function(Map<String, num>) parse(
    String source, {
    required Iterable<String> variables,
    bool checked = false,
    bool requireFinite = false,
    bool allowApproximateZeros = false,
    void Function(double)? onCancellation,
    bool rejectRoundedZeros = false,
  }) {
    final parser = MathExpressionParser._(
      _tokenize(source),
      variables.toSet(),
      checked,
      requireFinite,
      allowApproximateZeros,
      onCancellation,
      rejectRoundedZeros,
    );
    final expression = parser._parseExpression();
    if (allowApproximateZeros) parser._markResidual(expression);
    if (!parser._isAtEnd) {
      throw FormatException(
        'Unexpected token ${parser._current.text}',
        source,
        parser._current.offset,
      );
    }
    if (!parser._trackCancellation)
      return (values) => expression(values).toDouble();
    return (values) {
      parser._cancellationScale = 0;
      final result = expression(values).toDouble();
      onCancellation?.call(parser._cancellationScale);
      return result;
    };
  }

  /// Return a continuous factor whose sign change proves a touching zero.
  ///
  /// This deliberately recognizes a bounded set of structures: neutral zero
  /// additions, products of continuous expressions, positive integer powers,
  /// and absolute values. It does not infer zeros from a small residual alone.
  static List<String> touchingRootFactors(
    String source, {
    required Iterable<String> variables,
  }) {
    try {
      final parser = _RootEvidenceParser(_tokenize(source), variables.toSet());
      final node = parser.parse();
      return node.rootFactors.map((factor) => factor.code).toList();
    } on FormatException {
      return const [];
    }
  }

  /// Whether [source] is structurally zero after substituting fixed variables.
  static bool isIdenticallyZeroAfterSubstitution(
    String source, {
    required Iterable<String> variables,
    required Map<String, double> substitutions,
    required Map<String, (double, double)> intervals,
  }) {
    try {
      final node = _RootEvidenceParser(
        _tokenize(source),
        variables.toSet(),
        substitutions: substitutions,
        intervals: intervals,
      ).parse();
      return node.zero;
    } on FormatException {
      return false;
    }
  }

  /// Whether structural evidence establishes continuity on a neighborhood,
  /// including domain restrictions on trigonometric and reciprocal functions.
  static bool isContinuousOn(
    String source, {
    required Iterable<String> variables,
    required Map<String, double> substitutions,
    required Map<String, (double, double)> intervals,
    bool includeFiniteExtrema = false,
  }) {
    try {
      return _RootEvidenceParser(
            _tokenize(source),
            variables.toSet(),
            substitutions: substitutions,
            intervals: intervals,
            includeFiniteExtrema: includeFiniteExtrema,
          ).parse().continuous ||
          hasContinuousRange(
            source,
            variables: variables,
            substitutions: substitutions,
            intervals: intervals,
          );
    } on FormatException {
      return false;
    }
  }

  /// Whether arithmetic bounds establish a finite, continuous value
  /// throughout the supplied intervals.
  static bool hasContinuousRange(
    String source, {
    required Iterable<String> variables,
    required Map<String, double> substitutions,
    required Map<String, (double, double)> intervals,
  }) =>
      continuousRange(
        source,
        variables: variables,
        substitutions: substitutions,
        intervals: intervals,
      ) !=
      null;

  /// Arithmetic bounds, or null if continuity is unresolved. With
  /// [forQuadrature], reject detected rounding loss and possible folds.
  static (double, double)? continuousRange(
    String source, {
    required Iterable<String> variables,
    required Map<String, double> substitutions,
    required Map<String, (double, double)> intervals,
    bool forQuadrature = false,
  }) {
    try {
      final parser = _RootEvidenceParser(
        _tokenize(source),
        variables.toSet(),
        substitutions: substitutions,
        intervals: intervals,
        arithmeticOnly: true,
      );
      final node = parser.parse();
      if (forQuadrature && parser.samplingRisk) return null;
      if (node.continuous &&
          node.lowerBound?.isFinite == true &&
          node.upperBound?.isFinite == true) {
        return (node.lowerBound!, node.upperBound!);
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Compile the same expression grammar to a JavaScript expression.
  static String toJavaScript(
    String source, {
    required Iterable<String> variables,
  }) {
    final names = variables.toSet();
    // Validate identifiers and function arities using the numeric parser.
    parse(source, variables: names);
    final parser = MathExpressionParser._(_tokenize(source), names);
    return parser._jsSum().code;
  }

  _JsExpression _jsSum() {
    var left = _jsProduct();
    while (_current.text == '+' || _current.text == '-') {
      final op = _current.text;
      _position++;
      final right = _jsProduct();
      left = _JsExpression(
        '${left.wrap(1)}$op${right.wrap(op == '-' && right.code.startsWith('-') ? 4 : 2)}',
        1,
      );
    }
    return left;
  }

  _JsExpression _jsProduct() {
    var left = _jsUnary();
    while (_current.text == '*' ||
        _current.text == '/' ||
        _current.text == '%') {
      final op = _current.text;
      _position++;
      final right = _jsUnary();
      if (op == '%') {
        // Dart's modulo is nonnegative even when the dividend is negative.
        left = _JsExpression(
          '((a,b)=>{const r=a%b;return r<0?r+Math.abs(b):r;})(${left.code},${right.code})',
          4,
        );
      } else {
        left = _JsExpression('${left.wrap(2)}$op${right.wrap(3)}', 2);
      }
    }
    return left;
  }

  _JsExpression _jsUnary() {
    if (_match('+')) return _jsUnary();
    if (_match('-')) return _JsExpression('-${_jsUnary().wrap(4)}', 3);
    return _jsPower();
  }

  _JsExpression _jsPower() {
    final base = _jsPrimary();
    if (!_match('^')) return base;
    final exponent = _jsUnary();
    return _JsExpression('Math.pow(${base.code},${exponent.code})', 4);
  }

  _JsExpression _jsPrimary() {
    final token = _current;
    if (token.kind == _TokenKind.number) {
      _position++;
      final number = token.text;
      return _JsExpression(
        RegExp(r'^0[0-9]').hasMatch(number) ? 'Number("$number")' : number,
        4,
      );
    }
    if (_match('(')) {
      final expression = _jsSum();
      _consume(')');
      return expression;
    }
    _position++;
    final name = token.text;
    if (!_match('(')) {
      if (_variables.contains(name)) {
        return _JsExpression(name == 'x' ? name : '__vmParams["$name"]', 4);
      }
      const constants = {
        'e': 'E',
        'E': 'E',
        'pi': 'PI',
        'PI': 'PI',
        'ln2': 'LN2',
        'LN2': 'LN2',
        'ln10': 'LN10',
        'LN10': 'LN10',
        'log2e': 'LOG2E',
        'LOG2E': 'LOG2E',
        'log10e': 'LOG10E',
        'LOG10E': 'LOG10E',
        'sqrt1_2': 'SQRT1_2',
        'SQRT1_2': 'SQRT1_2',
        'sqrt2': 'SQRT2',
        'SQRT2': 'SQRT2',
      };
      return _JsExpression('Math.${constants[name]}', 4);
    }
    final args = <String>[];
    if (!_match(')')) {
      do {
        args.add(_jsSum().code);
      } while (_match(','));
      _consume(')');
    }
    final a = args.first;
    final code = switch (name) {
      'ln' => 'Math.log($a)',
      'log' when args.length == 2 => '(Math.log(${args[1]})/Math.log($a))',
      'min' => 'Math.min(${args.join(',')})',
      'max' => 'Math.max(${args.join(',')})',
      'gcd' =>
        '((...v)=>{if(v.some(x=>!Number.isSafeInteger(x)))throw new Error("GCD expects integers.");return v.reduce((a,b)=>{a=Math.abs(a);b=Math.abs(b);while(b){const r=a%b;a=b;b=r;}return a;},0);})(${args.join(',')})',
      'arg' => '((v)=>Number.isNaN(v)||v===0?NaN:(v<0?Math.PI:0))($a)',
      'Re' => a,
      'Im' => '0',
      'arccot' => 'Math.atan2(1,$a)',
      'arcsec' => 'Math.acos(1/$a)',
      'arccsc' => 'Math.asin(1/$a)',
      'arsinh' => 'Math.asinh($a)',
      'arcosh' => 'Math.acosh($a)',
      'artanh' => 'Math.atanh($a)',
      'cot' => '(1/Math.tan($a))',
      'csc' => '(1/Math.sin($a))',
      'sec' => '(1/Math.cos($a))',
      'sinh' => 'Math.sinh($a)',
      'cosh' =>
        '((v)=>Math.exp(Math.abs(v)-Math.LN2)*(1+Math.exp(-2*Math.abs(v))))($a)',
      'tanh' => 'Math.tanh($a)',
      'coth' => '(1/Math.tanh($a))',
      'csch' =>
        '((v)=>Math.abs(v)<0.01?1/Math.sinh(v):(v<0?-1:1)*2*Math.exp(-Math.abs(v))/(1-Math.exp(-2*Math.abs(v))))($a)',
      'sech' =>
        '((v)=>2*Math.exp(-Math.abs(v))/(1+Math.exp(-2*Math.abs(v))))($a)',
      'round' => '((v)=>Math.sign(v)*Math.round(Math.abs(v)))($a)',
      'fact' =>
        '((v)=>{if(!Number.isFinite(v)||v<0||Math.trunc(v)!=v)return NaN;let r=1;for(let i=2;i<=v;i++){r*=i;if(!Number.isFinite(r))return r;}return r;})($a)',
      'nrt' =>
        '((r,v)=>r===0?NaN:v<0&&Number.isFinite(r)&&Math.abs(r%2)==1?-Math.pow(-v,1/r):Math.pow(v,1/r))($a,${args[1]})',
      _ => 'Math.$name(${args.join(',')})',
    };
    return _JsExpression(code, 4);
  }

  bool get _isAtEnd => _current.kind == _TokenKind.end;
  _Token get _current => _tokens[_position];

  bool _match(String text) {
    if (_current.text != text) return false;
    _position++;
    return true;
  }

  _Token _consume(String text) {
    if (_match(text)) return _tokens[_position - 1];
    throw FormatException(
      'Expected $text, found ${_current.text}',
      null,
      _current.offset,
    );
  }

  _NumericExpression _guard(_NumericExpression expression) {
    if (!_checkDomain) return expression;
    return (values) {
      final value = expression(values);
      if (value.isInfinite) throw const UncertainEvaluation();
      if (value.isNaN) throw const FormatException('Invalid domain');
      return value;
    };
  }

  // Dekker split for a binary64 product. For division, test whether
  // multiplying the rounded quotient by the divisor recovers the dividend
  // exactly, including the low bits lost by that multiplication.
  static bool _exactProduct(double a, double b, double product) {
    if (a * b != product) return false;
    if (a == 0 || b == 0 || a.abs() == 1 || b.abs() == 1) return true;
    const splitter = 134217729.0; // 2^27 + 1
    final ax = splitter * a, bx = splitter * b;
    final ah = ax - (ax - a), bh = bx - (bx - b);
    final al = a - ah, bl = b - bh;
    return (((ah * bh - product) + al * bh) + ah * bl) + al * bl == 0;
  }

  _NumericExpression _checkedBinary(
    String op,
    _NumericExpression left,
    _NumericExpression right,
    num Function(double, double) apply,
  ) {
    late final _NumericExpression operation;
    operation = _guard((values) {
      final double a, b;
      final prior = _cancellationScale;
      if (_trackCancellation) _cancellationScale = 0;
      try {
        b = right(values).toDouble();
      } on UncertainEvaluation {
        if (op == '/' || op == 'log' || op == 'nrt')
          throw const UncertainEvaluation();
        rethrow;
      }
      final rightScale = _cancellationScale;
      if (_trackCancellation) _cancellationScale = 0;
      try {
        a = left(values).toDouble();
      } on UncertainEvaluation {
        if ((op == 'pow' && b <= 0) || op == 'log' || op == 'nrt')
          throw const UncertainEvaluation();
        rethrow;
      }
      if (op == "log" && (a <= 0 || a == 1 || b <= 0)) {
        throw const FormatException("Invalid logarithm");
      }
      if ((op == '/' && b == 0) ||
          (op == 'pow' && a == 0 && b < 0) ||
          (op == 'nrt' && b == 0 && a < 0)) {
        throw const FormatException('Division by zero');
      }
      final result = apply(a, b);
      if (_rejectRoundedZeros && !result.isFinite) return result;
      if (_trackCancellation) {
        // Express each operand's cancellation allowance in the units of
        // this result, including products and rescaled equations.
        final leftScale = _cancellationScale;
        final scale = switch (op) {
          '*' => leftScale * b.abs() + rightScale * a.abs(),
          '/' => (leftScale + rightScale * result.abs()) / b.abs(),
          'log' when _rejectRoundedZeros =>
            ((rightScale / b) + (leftScale / a) * result.abs()) /
                math.log(a).abs(),
          'nrt' when _rejectRoundedZeros =>
            b == 0
                ? 0.0
                : (result / a).abs() *
                      (rightScale / b.abs() +
                          leftScale * (math.log(b.abs()) / a).abs()),
          'pow' when _rejectRoundedZeros && a == 0 && b > 0 => 0.0,
          'pow' when _rejectRoundedZeros && a > 0 && rightScale > 0 =>
            result.abs() *
                ((leftScale / a * b).abs() + rightScale * math.log(a).abs()),
          'pow' when rightScale == 0 && (b > 1 || _rejectRoundedZeros) =>
            a == 0 || leftScale == 0 ? 0.0 : leftScale * (b * result / a).abs(),
          _ => math.max(leftScale, rightScale),
        };
        _cancellationScale = math.max(prior, scale);
        if (_rejectRoundedZeros &&
            ((op == '*' && !_exactProduct(a, b, result.toDouble())) ||
                (op == '/' && !_exactProduct(result.toDouble(), b, a)))) {
          _cancellationScale = math.max(
            _cancellationScale,
            result.toDouble().abs(),
          );
        }
      }
      if (_allowApproximateZeros &&
          result == 1 &&
          ((op == 'pow' && a > 0 && a != 1 && b != 0) ||
              (op == 'nrt' && b > 0 && b != 1)))
        throw const UncertainEvaluation();
      if (op == '+' || op == '-') {
        final signed = op == '+' ? b : -b;
        final lost =
            (signed != 0 && result == a) || (a != 0 && result == signed);
        if (lost && (!_allowApproximateZeros || _onCancellation == null)) {
          throw const UncertainEvaluation();
        }
        // A tiny correction can round away harmlessly. Let finite
        // differences compare its absolute scale with the output.
        final small = a.abs() < signed.abs() ? a : signed;
        final large = a.abs() < signed.abs() ? signed : a;
        // At 2^53 even integer products and literals can lose a unit.
        if (_trackCancellation &&
            (result - large != small ||
                (_rejectRoundedZeros && large.abs() >= 9007199254740992))) {
          _cancellationScale = math.max(
            _cancellationScale,
            math.max(a.abs(), b.abs()),
          );
        }
        // Only the final residual may be approximate. Intermediate sums
        // may still feed a denominator or another restricted operation.
        if (!(_allowApproximateZeros && _residuals.contains(operation)) &&
            result != 0 &&
            result.abs() <= math.max(a.abs(), b.abs()) * 4.44e-16) {
          throw const UncertainEvaluation(nearZero: true);
        }
      }
      if (_rejectRoundedZeros &&
          (!_cancellationScale.isFinite ||
              (_cancellationScale > 0 &&
                  result.abs() <=
                      _cancellationScale * 2.220446049250313e-16))) {
        throw const UncertainEvaluation();
      }
      if (result == 0 &&
          switch (op) {
            '*' => a != 0 && b != 0,
            '/' || 'pow' => a != 0,
            'nrt' => b != 0,
            _ => false,
          })
        throw const UncertainEvaluation();
      return result;
    });
    if (_allowApproximateZeros && (op == '*' || op == '/')) {
      _residualInputs[operation] = [left, if (op == '*') right];
    }
    return operation;
  }

  _NumericExpression _parseExpression() => _parseSum();

  _NumericExpression _parseSum() {
    var expression = _parseProduct();
    while (_current.text == '+' || _current.text == '-') {
      final operation = _current.text;
      _position++;
      final left = expression;
      final right = _parseProduct();
      if (_checked) {
        expression = _checkedBinary(
          operation,
          left,
          right,
          operation == '+' ? (a, b) => a + b : (a, b) => a - b,
        );
        continue;
      }
      expression = _guard(
        operation == '+'
            ? (values) => left(values) + right(values)
            : (values) => left(values) - right(values),
      );
    }
    return expression;
  }

  _NumericExpression _parseProduct() {
    var expression = _parseUnary();
    while (_current.text == '*' ||
        _current.text == '/' ||
        _current.text == '%') {
      final operation = _current.text;
      _position++;
      final left = expression;
      final right = _parseUnary();
      if (_checkDomain && operation != '%') {
        expression = _checkedBinary(
          operation,
          left,
          right,
          operation == '*' ? (a, b) => a * b : (a, b) => a / b,
        );
        continue;
      }
      expression = _guard(switch (operation) {
        '*' => (values) => left(values) * right(values),
        '/' => (values) => left(values) / right(values),
        _ => (values) => left(values) % right(values),
      });
    }
    return expression;
  }

  _NumericExpression _parseUnary() {
    if (_match('+')) return _parseUnary();
    if (_match('-')) {
      final operand = _parseUnary();
      num negate(Map<String, num> values) => -operand(values);
      if (_allowApproximateZeros) _residualInputs[negate] = [operand];
      return negate;
    }
    return _parsePower();
  }

  _NumericExpression _parsePower() {
    // A grouped expression already guards its inner operations. Retain
    // its identity so redundant parentheses do not change residual checks.
    final base = _allowApproximateZeros && _current.text == '('
        ? _parsePrimary()
        : _guard(_parsePrimary());
    if (!_match('^')) return base;
    final exponent = _parseUnary();
    if (_checkDomain) return _checkedBinary('pow', base, exponent, math.pow);
    return (values) => math.pow(base(values), exponent(values));
  }

  _NumericExpression _parsePrimary() {
    final token = _current;
    if (token.kind == _TokenKind.number) {
      _position++;
      final number = double.parse(token.text);
      if (_checkDomain &&
          number == 0 &&
          RegExp('[1-9]').hasMatch(token.text.split(RegExp('[eE]')).first)) {
        return (_) => throw const UncertainEvaluation();
      }
      // Binary64 only guarantees a round trip for 15 decimal digits.
      if (_rejectRoundedZeros && token.text.length > 15) {
        final digits = token.text
            .split(RegExp('[eE]'))
            .first
            .replaceAll('.', '')
            .replaceAll(RegExp(r'^0+|0+$'), '');
        if (digits.length > 15) {
          return (_) {
            _cancellationScale = math.max(_cancellationScale, number.abs());
            return number;
          };
        }
      }
      return (_) => number;
    }
    if (_match('(')) {
      final expression = _parseExpression();
      _consume(')');
      return expression;
    }
    if (token.kind == _TokenKind.identifier) {
      _position++;
      final name = token.text;
      if (_match('(')) return _parseFunction(name, token);
      return _parseIdentifier(name, token);
    }
    throw FormatException(
      'Expected a number or identifier',
      null,
      token.offset,
    );
  }

  _NumericExpression _parseFunction(String name, _Token token) {
    final arguments = <_NumericExpression>[];
    if (!_match(')')) {
      do {
        arguments.add(_parseExpression());
      } while (_match(','));
      _consume(')');
    }

    final function = _unaryFunctions[name];
    if (function != null && arguments.length == 1) {
      final argument = arguments.single;
      double unary(double input) {
        final result = function(input);
        if (_rejectRoundedZeros && name == 'fact' && _cancellationScale > 0) {
          throw const UncertainEvaluation();
        }
        if (!_rejectRoundedZeros || _cancellationScale == 0 || !result.isFinite)
          return result;
        // Estimate argument rounding in output units, including functions
        // that substantially compress or expand their input's scale.
        const epsilon = 2.220446049250313e-16;
        final step = _cancellationScale * epsilon;
        final below = function(input - step), above = function(input + step);
        _cancellationScale = math.max(
          result.abs(),
          math.max((result - below).abs(), (above - result).abs()) / epsilon,
        );
        return result;
      }

      if (_rejectRoundedZeros && name == 'sqrt') {
        return (values) {
          final prior = _cancellationScale;
          _cancellationScale = 0;
          final input = argument(values).toDouble();
          final root = math.sqrt(input);
          final scale = root > 0 ? _cancellationScale / (2 * root) : 0.0;
          _cancellationScale = math.max(
            prior,
            _exactProduct(root, root, input) ? scale : math.max(root, scale),
          );
          return root;
        };
      }
      if (_checkDomain && const {'ln', 'log', 'artanh'}.contains(name)) {
        return (values) {
          final input = argument(values).toDouble();
          if (name == 'artanh' ? input.abs() >= 1 : input <= 0)
            throw const FormatException('Invalid domain');
          return unary(input);
        };
      }
      if (_checked && const {'ceil', 'floor', 'round'}.contains(name)) {
        return (values) {
          final prior = _cancellationScale;
          if (_rejectRoundedZeros) _cancellationScale = 0;
          final input = argument(values).toDouble();
          final fraction = (input - input.roundToDouble()).abs();
          final distance = name == 'round' ? 0.5 - fraction : fraction;
          if (_rejectRoundedZeros) {
            // Stable integer rounding removes uncertainty in the argument.
            if (_cancellationScale > 0 &&
                distance <= _cancellationScale * 2.220446049250313e-16) {
              throw const UncertainEvaluation();
            }
            _cancellationScale = prior;
          }
          if (distance > 0 && distance <= input.abs() * 4.44e-16)
            throw const UncertainEvaluation();
          return unary(input);
        };
      }
      if (_checkDomain &&
          const {'sin', 'cos', 'tan', 'sec', 'cot', 'csc'}.contains(name)) {
        final half = const {'cos', 'sec', 'tan', 'cot'}.contains(name);
        final whole = const {'sin', 'csc', 'tan', 'cot'}.contains(name);
        return (values) {
          final angle = argument(values).toDouble();
          if (angle == 0 && (name == 'cot' || name == 'csc'))
            throw const FormatException('Division by zero');
          final turns = angle / math.pi;
          if (_allowApproximateZeros && turns.abs() >= 5e13) {
            throw const UncertainEvaluation();
          }
          // Rounded multiples of π can give tiny nonzero denominators
          // (e.g. 1/sin(pi)) or large finite values at poles.
          final fraction = (turns - turns.roundToDouble()).abs();
          final rounding = turns.abs() * 4.44e-16;
          if (angle != 0 &&
              ((whole && fraction <= rounding) ||
                  (half && (0.5 - fraction).abs() <= rounding))) {
            final zero =
                name == 'sin' ||
                name == 'cos' ||
                (name == 'tan' && fraction <= rounding) ||
                (name == 'cot' && (0.5 - fraction).abs() <= rounding);
            if ((!_checked || _allowApproximateZeros) && zero) {
              // Keep ordinary zeros, including when used as a denominator.
              final halfTurns = (2 * turns).roundToDouble();
              if (halfTurns.abs() < 1e14 &&
                  angle == halfTurns * (math.pi / 2)) {
                return 0.0;
              }
              return unary(angle);
            }
            throw UncertainEvaluation(nearZero: zero);
          }
          final value = unary(angle);
          // Rounded extrema can hide all curvature in cos(t)-1 even
          // when a subsequent scale factor makes that curvature large.
          if (_allowApproximateZeros &&
              value.abs() == 1 &&
              (name == 'sin' ||
                  name == 'cos' ||
                  name == 'sec' ||
                  name == 'csc') &&
              angle != (2 * turns).roundToDouble() * (math.pi / 2)) {
            throw const UncertainEvaluation();
          }
          return value;
        };
      }
      if (_checkDomain &&
          (const {'exp', 'sech', 'csch', 'tanh', 'coth'}.contains(name) ||
              (_allowApproximateZeros && name == 'cosh'))) {
        final hyperbolicLimit = name == 'tanh' || name == 'coth';
        return (values) {
          final input = argument(values).toDouble();
          if (input == 0 && (name == 'coth' || name == 'csch'))
            throw const FormatException('Division by zero');
          final value = unary(input);
          if (_allowApproximateZeros &&
              input != 0 &&
              value == 1 &&
              (name == 'exp' || name == 'cosh' || name == 'sech'))
            throw const UncertainEvaluation();
          if (hyperbolicLimit ? _checked && value.abs() == 1 : value == 0)
            throw const UncertainEvaluation();
          return value;
        };
      }
      if (_allowApproximateZeros &&
          const {'acos', 'arccot', 'arcsec', 'atan'}.contains(name)) {
        return (values) {
          final input = argument(values).toDouble();
          final angle = unary(input);
          if (input != 0 &&
              (angle.abs() == math.pi / 2 ||
                  (name == 'arccot' && angle == math.pi))) {
            throw const UncertainEvaluation();
          }
          return angle;
        };
      }
      return (values) => unary(argument(values).toDouble());
    }
    final binary = _binaryFunctions[name];
    if (binary != null && arguments.length == 2) {
      final first = arguments[0];
      final second = arguments[1];
      if (_checkDomain) return _checkedBinary(name, first, second, binary);
      return (values) =>
          binary(first(values).toDouble(), second(values).toDouble());
    }
    final variadic = _variadicFunctions[name];
    if (variadic != null && arguments.length >= variadic.$1) {
      if (_rejectRoundedZeros) {
        return (values) {
          final prior = _cancellationScale;
          final inputs = <double>[], scales = <double>[];
          for (final argument in arguments) {
            _cancellationScale = 0;
            inputs.add(argument(values).toDouble());
            scales.add(_cancellationScale);
          }
          final result = variadic.$2(inputs);
          _cancellationScale = prior;
          // Only extrema selected by min/max contribute to the result.
          for (var i = 0; i < inputs.length; i++) {
            if (inputs[i] == result || name == 'gcd') {
              _cancellationScale = math.max(_cancellationScale, scales[i]);
            }
          }
          return result;
        };
      }
      return (values) => variadic.$2(
        arguments.map((argument) => argument(values).toDouble()).toList(),
      );
    }
    final supportedArities = <int>{
      if (function != null) 1,
      if (binary != null) 2,
    };
    if (variadic != null) supportedArities.add(variadic.$1);
    if (supportedArities.isEmpty) {
      throw FormatException('Unknown function $name', null, token.offset);
    }
    throw FormatException(
      '$name expects ${supportedArities.join(' or ')} argument(s)',
      null,
      token.offset,
    );
  }

  _NumericExpression _parseIdentifier(String name, _Token token) {
    if (_variables.contains(name)) {
      return (values) {
        final value = values[name];
        if (value == null) {
          throw ArgumentError.value(name, 'variables', 'No value was supplied');
        }
        return value;
      };
    }
    final constant = _constants[name];
    if (constant != null) return (_) => constant;
    throw FormatException('Unknown identifier $name', null, token.offset);
  }

  static List<_Token> _tokenize(String source) {
    final tokens = <_Token>[];
    var position = 0;
    while (position < source.length) {
      final character = source[position];
      if (character.trim().isEmpty) {
        position++;
        continue;
      }
      if (_isDigit(character) ||
          (character == '.' &&
              position + 1 < source.length &&
              _isDigit(source[position + 1]))) {
        final start = position++;
        while (position < source.length && _isDigit(source[position])) {
          position++;
        }
        if (position < source.length && source[position] == '.') {
          position++;
          while (position < source.length && _isDigit(source[position])) {
            position++;
          }
        }
        if (position < source.length &&
            (source[position] == 'e' || source[position] == 'E')) {
          final exponentStart = position++;
          if (position < source.length &&
              (source[position] == '+' || source[position] == '-')) {
            position++;
          }
          final digitsStart = position;
          while (position < source.length && _isDigit(source[position])) {
            position++;
          }
          if (digitsStart == position) position = exponentStart;
        }
        tokens.add(
          _Token(_TokenKind.number, source.substring(start, position), start),
        );
        continue;
      }
      if (_isIdentifierStart(character)) {
        final start = position++;
        while (position < source.length &&
            _isIdentifierPart(source[position])) {
          position++;
        }
        tokens.add(
          _Token(
            _TokenKind.identifier,
            source.substring(start, position),
            start,
          ),
        );
        continue;
      }
      if ('+-*/%^(),'.contains(character)) {
        tokens.add(_Token(_TokenKind.symbol, character, position));
        position++;
        continue;
      }
      throw FormatException(
        'Unexpected character $character',
        source,
        position,
      );
    }
    tokens.add(_Token(_TokenKind.end, '', source.length));
    return tokens;
  }

  static bool _isDigit(String character) =>
      character.codeUnitAt(0) >= 48 && character.codeUnitAt(0) <= 57;

  static bool _isIdentifierStart(String character) =>
      (character.toLowerCase() != character.toUpperCase()) || character == '_';

  static bool _isIdentifierPart(String character) =>
      _isIdentifierStart(character) || _isDigit(character);

  static final Map<String, double> _constants = {
    'e': math.e,
    'E': math.e,
    'pi': math.pi,
    'PI': math.pi,
    'ln2': math.ln2,
    'LN2': math.ln2,
    'ln10': math.ln10,
    'LN10': math.ln10,
    'log2e': math.log2e,
    'LOG2E': math.log2e,
    'log10e': math.log10e,
    'LOG10E': math.log10e,
    'sqrt1_2': math.sqrt1_2,
    'SQRT1_2': math.sqrt1_2,
    'sqrt2': math.sqrt2,
    'SQRT2': math.sqrt2,
  };

  static final Map<String, double Function(double)> _unaryFunctions = {
    'abs': (value) => value.abs(),
    'acos': math.acos,
    'asin': math.asin,
    'atan': math.atan,
    'arccot': (value) => math.atan2(1, value),
    'arcsec': (value) => math.acos(1 / value),
    'arccsc': (value) => math.asin(1 / value),
    'arsinh': _asinh,
    'arcosh': _acosh,
    'artanh': _atanh,
    'arg': (value) =>
        value.isNaN || value == 0 ? double.nan : (value < 0 ? math.pi : 0),
    'ceil': (value) => value.ceilToDouble(),
    'cos': math.cos,
    'cosh': _cosh,
    'cot': (value) => 1 / math.tan(value),
    'coth': (value) => 1 / _tanh(value),
    'csc': (value) => 1 / math.sin(value),
    'csch': _csch,
    'exp': math.exp,
    'fact': _factorial,
    'floor': (value) => value.floorToDouble(),
    'ln': math.log,
    'log': math.log,
    'round': (value) => value.roundToDouble(),
    'Re': (value) => value,
    'Im': (_) => 0,
    'sec': (value) => 1 / math.cos(value),
    'sech': _sech,
    'sin': math.sin,
    'sinh': _sinh,
    'sqrt': math.sqrt,
    'tan': math.tan,
    'tanh': _tanh,
  };

  static final Map<String, double Function(double, double)> _binaryFunctions = {
    'log': (base, value) => math.log(value) / math.log(base),
    'nrt': (root, value) => root == 0
        ? double.nan
        : value < 0 && root.isFinite && root % 2 == 1
        ? -math.pow(-value, 1 / root).toDouble()
        : math.pow(value, 1 / root).toDouble(),
    'pow': (base, exponent) => math.pow(base, exponent).toDouble(),
  };

  static final Map<String, (int, double Function(List<double>))>
  _variadicFunctions = {
    'min': (1, (values) => values.reduce(math.min)),
    'max': (1, (values) => values.reduce(math.max)),
    'gcd': (2, _gcd),
  };

  static double _sinh(double value) {
    if (value == 0) return value;
    // A Taylor approximation avoids subtracting nearly equal exponentials.
    if (value.abs() < 1e-2) {
      final square = value * value;
      return value * (1 + square / 6 + square * square / 120);
    }
    final absolute = value.abs();
    final result =
        math.exp(absolute - math.ln2) * (1 - math.exp(-2 * absolute));
    return value.isNegative ? -result : result;
  }

  static double _cosh(double value) {
    final absolute = value.abs();
    return math.exp(absolute - math.ln2) * (1 + math.exp(-2 * absolute));
  }

  static double _sech(double value) {
    final absolute = value.abs();
    return 2 * math.exp(-absolute) / (1 + math.exp(-2 * absolute));
  }

  static double _csch(double value) {
    final absolute = value.abs();
    if (absolute < 1e-2) return 1 / _sinh(value);
    final result = 2 * math.exp(-absolute) / (1 - math.exp(-2 * absolute));
    return value.isNegative ? -result : result;
  }

  static double _asinh(double value) {
    final absolute = value.abs();
    if (absolute < 1e-4) {
      final square = value * value;
      return value * (1 - square / 6 + 3 * square * square / 40);
    }
    final result = absolute > 1e154
        ? math.log(absolute) + math.ln2
        : math.log(absolute + math.sqrt(absolute * absolute + 1));
    return value.isNegative ? -result : result;
  }

  static double _acosh(double value) {
    if (value < 1) return double.nan;
    if (value > 1e154) return math.log(value) + math.ln2;
    return math.log(value + math.sqrt(value - 1) * math.sqrt(value + 1));
  }

  static double _atanh(double value) {
    if (value.abs() < 1e-4) {
      final square = value * value;
      return value * (1 + square / 3 + square * square / 5);
    }
    return 0.5 * math.log((1 + value) / (1 - value));
  }

  static double _tanh(double value) {
    if (value == 0) return value;
    // Avoid cancellation of the exponentials near zero.
    if (value.abs() < 1e-4) return value - value * value * value / 3;
    // Beyond this point tanh rounds to the sign of its argument.
    if (value.abs() > 20) return value.sign;
    final positive = math.exp(value);
    final negative = math.exp(-value);
    return (positive - negative) / (positive + negative);
  }

  static double _factorial(double value) {
    if (!value.isFinite || value < 0 || value.truncateToDouble() != value) {
      throw ArgumentError.value(
        value,
        'value',
        'Factorial expects a non negative integer.',
      );
    }
    var result = 1.0;
    for (var factor = 2; factor <= value; factor++) {
      result *= factor;
      if (!result.isFinite) return result;
    }
    return result;
  }

  static double _gcd(List<double> values) {
    var result = 0.0;
    for (final value in values) {
      if (!value.isFinite ||
          value.abs() > 9007199254740991 ||
          value.truncateToDouble() != value) {
        throw ArgumentError.value(value, 'value', 'GCD expects integers.');
      }
      var left = result.abs();
      var right = value.abs();
      while (right != 0) {
        final remainder = left % right;
        left = right;
        right = remainder;
      }
      result = left;
    }
    return result;
  }
}

typedef _NumericExpression = num Function(Map<String, num> values);

enum _TokenKind { number, identifier, symbol, end }

class _Token {
  const _Token(this.kind, this.text, this.offset);

  final _TokenKind kind;
  final String text;
  final int offset;
}

class _JsExpression {
  const _JsExpression(this.code, this.precedence);
  final String code;
  final int precedence;
  String wrap(int required) => precedence < required ? '($code)' : code;
}

// A conservative structural analysis, separate from numerical evaluation.
// Unknown operations are parsed but never treated as continuous evidence.
class _RootEvidenceNode {
  _RootEvidenceNode(
    this.kind,
    this.code, {
    this.left,
    this.right,
    this.continuous = false,
    this.zero = false,
    this.nonzero = false,
    this.integer,
    this.lowerBound,
    this.upperBound,
  });
  final String kind;
  final String code;
  final _RootEvidenceNode? left, right;
  final bool continuous, zero, nonzero;
  final num? integer;
  final double? lowerBound, upperBound;

  List<_RootEvidenceNode> get rootFactors {
    switch (kind) {
      case '+':
        if (right!.zero) return left!.rootFactors;
        if (left!.zero) return right!.rootFactors;
      case '-':
        if (right == null || right!.zero) return left!.rootFactors;
        if (left!.zero) return right!.rootFactors;
      case 'abs':
        if (left!.continuous) return [left!];
      case '^':
        final exponent = right!.integer;
        if (left!.continuous &&
            exponent != null &&
            exponent > 0 &&
            exponent % 2 == 0)
          return [left!];
      case '*':
        if (left!.continuous && right!.continuous) {
          if (left!.code == right!.code) return [left!];
          return [...left!.rootFactors, ...right!.rootFactors];
        }
      case '/':
        if (continuous && right!.nonzero) return left!.rootFactors;
    }
    return const [];
  }
}

class _RootEvidenceParser {
  _RootEvidenceParser(
    this.tokens,
    this.variables, {
    this.substitutions = const {},
    this.intervals = const {},
    this.arithmeticOnly = false,
    this.includeFiniteExtrema = false,
  });
  final List<_Token> tokens;
  final Set<String> variables;
  final Map<String, double> substitutions;
  final Map<String, (double, double)> intervals;
  final bool arithmeticOnly;
  final bool includeFiniteExtrema;
  bool samplingRisk = false;

  // Subnormal values have fewer significant bits. Later scaling can
  // magnify their rounding error enough to move a pole outside the box.
  bool _subnormal(double value) =>
      value != 0 && value.abs() < 2.2250738585072014e-308;

  int position = 0;
  _Token get current => tokens[position];
  bool take(String text) {
    if (current.text != text) return false;
    position++;
    return true;
  }

  void require(String text) {
    if (!take(text)) throw const FormatException('Unexpected token');
  }

  _RootEvidenceNode parse() {
    final node = sum();
    if (current.kind != _TokenKind.end)
      throw const FormatException('Unexpected token');
    return node;
  }

  _RootEvidenceNode sum() {
    var node = product();
    while (current.text == '+' || current.text == '-') {
      final op = current.text;
      position++;
      final rhs = product();
      if (op == '+' && node.zero) {
        node = rhs;
        continue;
      }
      if ((op == '+' || op == '-') && rhs.zero) continue;
      if (op == '-' &&
          node.code == rhs.code &&
          node.continuous &&
          rhs.continuous) {
        node = _RootEvidenceNode(
          'number',
          '0',
          continuous: true,
          zero: true,
          lowerBound: 0,
          upperBound: 0,
        );
        continue;
      }
      final interval = _intervalFor(op, node, rhs);
      node = _RootEvidenceNode(
        op,
        '(${node.code}$op${rhs.code})',
        left: node,
        right: rhs,
        continuous:
            node.continuous &&
            rhs.continuous &&
            (!arithmeticOnly || interval != null),
        zero:
            node.zero && rhs.zero ||
            op == '-' &&
                node.code == rhs.code &&
                node.continuous &&
                rhs.continuous,
        nonzero:
            interval != null && (interval.$1 > 0 || interval.$2 < 0) ||
            node.zero && rhs.nonzero ||
            rhs.zero && node.nonzero,
        lowerBound: interval?.$1,
        upperBound: interval?.$2,
      );
    }
    return node;
  }

  _RootEvidenceNode product() {
    var node = unary();
    while (current.text == '*' || current.text == '/' || current.text == '%') {
      final op = current.text;
      position++;
      final rhs = unary();
      final interval = _intervalFor(op, node, rhs);
      node = _RootEvidenceNode(
        op,
        '(${node.code}$op${rhs.code})',
        left: node,
        right: rhs,
        continuous:
            node.continuous &&
            rhs.continuous &&
            (op == '*' || op == '/' && rhs.nonzero) &&
            (!arithmeticOnly || interval != null),
        zero:
            op == '*' &&
                (node.zero && rhs.continuous || rhs.zero && node.continuous) ||
            op == '/' && node.zero && rhs.nonzero,
        nonzero: interval != null && (interval.$1 > 0 || interval.$2 < 0),
        lowerBound: interval?.$1,
        upperBound: interval?.$2,
      );
    }
    return node;
  }

  _RootEvidenceNode unary() {
    if (take('+')) return unary();
    if (take('-')) {
      final node = unary();
      return _RootEvidenceNode(
        '-',
        '(-${node.code})',
        left: node,
        continuous: node.continuous,
        zero: node.zero,
        nonzero: node.nonzero,
        integer: node.integer == null ? null : -node.integer!,
        lowerBound: node.upperBound == null ? null : -node.upperBound!,
        upperBound: node.lowerBound == null ? null : -node.lowerBound!,
      );
    }
    return power();
  }

  _RootEvidenceNode power() {
    final node = primary();
    if (!take('^')) return node;
    final exponent = unary();
    final n = exponent.integer;
    final interval = arithmeticOnly
        ? _powerInterval(node, exponent)
        : _intervalFor('^', node, exponent);
    return _RootEvidenceNode(
      '^',
      '(${node.code}^${exponent.code})',
      left: node,
      right: exponent,
      continuous:
          node.continuous &&
          (arithmeticOnly
              ? exponent.continuous && interval != null
              : n != null && n >= 0),
      zero: node.zero && n != null && n > 0,
      nonzero:
          node.continuous &&
          interval != null &&
          (interval.$1 > 0 || interval.$2 < 0),
      lowerBound: interval?.$1,
      upperBound: interval?.$2,
    );
  }

  double? _integralValue(double? value) =>
      value != null && value.isFinite && value.truncateToDouble() == value
      ? value
      : null;

  _RootEvidenceNode primary() {
    final token = current;
    if (token.kind == _TokenKind.number) {
      position++;
      final value = double.tryParse(token.text);
      final zero = RegExp(r'^(?:0+(?:\.0*)?|\.0+)(?:[eE][+-]?\d+)?$')
          .hasMatch(token.text);
      if (value != null && (_subnormal(value) || value == 0 && !zero))
        samplingRisk = true;
      final integer = arithmeticOnly
          ? _integralValue(value)
          : RegExp(r'^\d+$').hasMatch(token.text)
          ? int.tryParse(token.text)
          : null;
      return _RootEvidenceNode(
        'number',
        token.text,
        continuous: value != null && value.isFinite,
        zero: zero,
        nonzero: value != null && value != 0,
        integer: integer,
        lowerBound: value,
        upperBound: value,
      );
    }
    if (take('(')) {
      final node = sum();
      require(')');
      return node;
    }
    if (token.kind == _TokenKind.identifier) {
      position++;
      if (take('(')) {
        final args = <_RootEvidenceNode>[];
        if (!take(')')) {
          do {
            args.add(sum());
          } while (take(','));
          require(')');
        }
        // Some root-evidence bounds describe a mathematically equivalent
        // formula that rounds differently from the numeric evaluator.
        if (arithmeticOnly &&
            !const {'abs', 'sqrt', 'pow'}.contains(token.text)) {
          return _RootEvidenceNode(token.text, token.text);
        }
        if (includeFiniteExtrema &&
            !arithmeticOnly &&
            {'min', 'max'}.contains(token.text) &&
            args.isNotEmpty &&
            args.every(
              (arg) =>
                  arg.continuous &&
                  arg.lowerBound?.isFinite == true &&
                  arg.upperBound?.isFinite == true,
            )) {
          // Finite extrema of continuous real-valued functions are continuous;
          // both operations are monotone in each argument.
          final combine = token.text == 'min'
              ? math.min<double>
              : math.max<double>;
          final lo = args.map((a) => a.lowerBound!).reduce(combine);
          final hi = args.map((a) => a.upperBound!).reduce(combine);
          return _RootEvidenceNode(
            token.text,
            '${token.text}(${args.map((a) => a.code).join(',')})',
            continuous: true,
            lowerBound: lo,
            upperBound: hi,
            nonzero: lo > 0 || hi < 0,
          );
        }
        final hasSingleArgument = args.length == 1;
        final argument = hasSingleArgument ? args.single : null;
        final supported = const {
          'sin',
          'cos',
          'tan',
          'abs',
          'sqrt',
          'exp',
          'ln',
          'log',
          'sinh',
          'cosh',
          'tanh',
          'atan',
          'asin',
          'acos',
          'sec',
          'csc',
          'cot',
          'sech',
          'csch',
          'coth',
        }.contains(token.text);
        final absBounds =
            token.text == 'abs' &&
                argument?.lowerBound != null &&
                argument?.upperBound != null
            ? _absoluteInterval(argument!.lowerBound!, argument.upperBound!)
            : null;
        if (absBounds != null && absBounds.$1 == 0 && absBounds.$2 > 0 ||
            token.text == 'sqrt' && argument?.lowerBound == 0) {
          samplingRisk = true;
        }
        final expBounds =
            token.text == 'exp' &&
                argument?.lowerBound != null &&
                argument?.upperBound != null
            ? (math.exp(argument!.lowerBound!), math.exp(argument.upperBound!))
            : null;
        final trigBounds =
            hasSingleArgument && const {'sin', 'cos'}.contains(token.text)
            ? _trigInterval(token.text, argument!)
            : null;
        final tanBounds = hasSingleArgument && token.text == 'tan'
            ? _tanInterval(argument!)
            : null;
        final continuousFunctionBounds = hasSingleArgument
            ? _continuousUnaryInterval(token.text, argument!)
            : null;
        final singularFunctionBounds = hasSingleArgument
            ? _singularUnaryInterval(
                token.text,
                argument!,
                trigBounds: _trigInterval('sin', argument),
                cosineBounds: _trigInterval('cos', argument),
                sinhBounds: _continuousUnaryInterval('sinh', argument),
                coshBounds: _continuousUnaryInterval('cosh', argument),
                sechBounds: _continuousUnaryInterval('sech', argument),
              )
            : null;
        final continuousFunctionIsDefined =
            !const {'asin', 'acos'}.contains(token.text) ||
            argument != null &&
                argument.lowerBound != null &&
                argument.upperBound != null &&
                argument.lowerBound! >= -1 &&
                argument.upperBound! <= 1;
        final sqrtIsDefined =
            token.text != 'sqrt' ||
            argument != null &&
                argument.lowerBound != null &&
                argument.lowerBound! >= 0;
        final isUnaryLog =
            token.text == 'ln' || token.text == 'log' && hasSingleArgument;
        final logIsDefined =
            !isUnaryLog ||
            argument != null &&
                argument.lowerBound != null &&
                argument.lowerBound! > 0;
        final logBounds =
            isUnaryLog &&
                argument?.lowerBound != null &&
                argument?.upperBound != null &&
                argument!.lowerBound! > 0
            ? (math.log(argument.lowerBound!), math.log(argument.upperBound!))
            : null;
        final sqrtBounds =
            token.text == 'sqrt' &&
                argument?.lowerBound != null &&
                argument?.upperBound != null &&
                argument!.lowerBound! >= 0
            ? (math.sqrt(argument.lowerBound!), math.sqrt(argument.upperBound!))
            : null;
        final binaryNrtBounds =
            token.text == 'nrt' &&
                args.length == 2 &&
                args[0].integer != null &&
                args[0].integer! != 0 &&
                args.every((arg) => arg.continuous) &&
                args[1].lowerBound != null &&
                args[1].upperBound != null &&
                (args[0].integer! % 2 == 1 || args[1].lowerBound! >= 0) &&
                (args[0].integer! > 0 ||
                    args[1].lowerBound! > 0 ||
                    args[1].upperBound! < 0)
            ? _binaryNrtInterval(args[0].integer!, args[1])
            : null;
        final binaryPowBounds =
            token.text == 'pow' &&
                args.length == 2 &&
                args.every((arg) => arg.continuous)
            ? arithmeticOnly
                  ? _powerInterval(args[0], args[1])
                  : _binaryPowInterval(args[0], args[1])
            : null;
        final binaryLogBounds =
            token.text == 'log' &&
                args.length == 2 &&
                args[0].lowerBound != null &&
                args[0].upperBound != null &&
                args[1].lowerBound != null &&
                args[1].upperBound != null &&
                args[0].lowerBound! > 0 &&
                (args[0].upperBound! < 1 || args[0].lowerBound! > 1) &&
                args[1].lowerBound! > 0
            ? _binaryLogInterval(args[0], args[1])
            : null;
        final binaryLogIsDefined =
            token.text != 'log' ||
            hasSingleArgument ||
            args.length == 2 &&
                args.every((arg) => arg.continuous) &&
                binaryLogBounds != null;
        final isContinuous =
            hasSingleArgument &&
                supported &&
                argument!.continuous &&
                (token.text != 'tan' || tanBounds != null) &&
                (!const {
                      'sec',
                      'csc',
                      'cot',
                      'csch',
                      'coth',
                    }.contains(token.text) ||
                    singularFunctionBounds != null) &&
                continuousFunctionIsDefined &&
                sqrtIsDefined &&
                logIsDefined &&
                binaryLogIsDefined &&
                (token.text != 'exp' ||
                    expBounds != null &&
                        expBounds.$1.isFinite &&
                        expBounds.$2.isFinite) ||
            token.text == 'log' &&
                args.length == 2 &&
                args.every((arg) => arg.continuous) &&
                binaryLogIsDefined ||
            token.text == 'pow' &&
                args.length == 2 &&
                args.every((arg) => arg.continuous) &&
                binaryPowBounds != null ||
            token.text == 'nrt' &&
                args.length == 2 &&
                args.every((arg) => arg.continuous) &&
                binaryNrtBounds != null;
        final functionLowerBound =
            expBounds?.$1 ??
            absBounds?.$1 ??
            sqrtBounds?.$1 ??
            logBounds?.$1 ??
            trigBounds?.$1 ??
            tanBounds?.$1 ??
            continuousFunctionBounds?.$1 ??
            singularFunctionBounds?.$1 ??
            binaryLogBounds?.$1 ??
            binaryPowBounds?.$1 ??
            binaryNrtBounds?.$1;
        final functionUpperBound =
            expBounds?.$2 ??
            absBounds?.$2 ??
            sqrtBounds?.$2 ??
            logBounds?.$2 ??
            trigBounds?.$2 ??
            tanBounds?.$2 ??
            continuousFunctionBounds?.$2 ??
            singularFunctionBounds?.$2 ??
            binaryLogBounds?.$2 ??
            binaryPowBounds?.$2 ??
            binaryNrtBounds?.$2;
        final functionIsZero =
            hasSingleArgument &&
                argument!.zero &&
                const {
                  'abs',
                  'sin',
                  'sqrt',
                  'tan',
                  'sinh',
                  'tanh',
                  'atan',
                  'asin',
                }.contains(token.text) ||
            logBounds != null && logBounds.$1 == 0 && logBounds.$2 == 0 ||
            binaryLogBounds != null &&
                binaryLogBounds.$1 == 0 &&
                binaryLogBounds.$2 == 0 ||
            binaryNrtBounds != null &&
                binaryNrtBounds.$1 == 0 &&
                binaryNrtBounds.$2 == 0;
        final functionIsNonzero =
            hasSingleArgument &&
                (argument!.zero && token.text == 'cos' ||
                    token.text == 'sqrt' &&
                        argument.lowerBound != null &&
                        argument.lowerBound! > 0) ||
            arithmeticOnly && absBounds != null && absBounds.$1 > 0 ||
            expBounds != null && expBounds.$1 > 0 ||
            logBounds != null && (logBounds.$1 > 0 || logBounds.$2 < 0) ||
            trigBounds != null && (trigBounds.$1 > 0 || trigBounds.$2 < 0) ||
            tanBounds != null && (tanBounds.$1 > 0 || tanBounds.$2 < 0) ||
            continuousFunctionBounds != null &&
                (continuousFunctionBounds.$1 > 0 ||
                    continuousFunctionBounds.$2 < 0) ||
            singularFunctionBounds != null &&
                (singularFunctionBounds.$1 > 0 ||
                    singularFunctionBounds.$2 < 0) ||
            binaryLogBounds != null &&
                (binaryLogBounds.$1 > 0 || binaryLogBounds.$2 < 0) ||
            binaryPowBounds != null &&
                (binaryPowBounds.$1 > 0 || binaryPowBounds.$2 < 0) ||
            binaryNrtBounds != null &&
                (binaryNrtBounds.$1 > 0 || binaryNrtBounds.$2 < 0);
        return _RootEvidenceNode(
          token.text,
          '${token.text}(${args.map((arg) => arg.code).join(',')})',
          left: argument,
          continuous: isContinuous,
          zero: functionIsZero,
          nonzero: functionIsNonzero,
          lowerBound: functionLowerBound,
          upperBound: functionUpperBound,
        );
      }
      final substitution = substitutions[token.text];
      if (substitution != null) {
        final integer = arithmeticOnly
            ? _integralValue(substitution)
            : substitution.isFinite &&
                  substitution.truncateToDouble() == substitution
            ? substitution.toInt()
            : null;
        return _RootEvidenceNode(
          'number',
          substitution.toString(),
          continuous: substitution.isFinite,
          zero: substitution == 0,
          nonzero: substitution != 0 && substitution.isFinite,
          integer: integer,
          lowerBound: substitution,
          upperBound: substitution,
        );
      }
      final constant = MathExpressionParser._constants[token.text];
      if (constant != null) {
        return _RootEvidenceNode(
          'number',
          token.text,
          continuous: constant.isFinite,
          zero: constant == 0,
          nonzero: constant != 0 && constant.isFinite,
          lowerBound: constant,
          upperBound: constant,
        );
      }
      final interval = intervals[token.text];
      return _RootEvidenceNode(
        'identifier',
        token.text,
        continuous: variables.contains(token.text),
        nonzero: interval != null && (interval.$1 > 0 || interval.$2 < 0),
        lowerBound: interval?.$1,
        upperBound: interval?.$2,
      );
    }
    throw const FormatException('Expected expression');
  }

  (double, double)? _singularUnaryInterval(
    String name,
    _RootEvidenceNode argument, {
    required (double, double)? trigBounds,
    required (double, double)? cosineBounds,
    required (double, double)? sinhBounds,
    required (double, double)? coshBounds,
    required (double, double)? sechBounds,
  }) {
    switch (name) {
      case 'sec':
        return cosineBounds == null
            ? null
            : _divideIntervals((1, 1), cosineBounds);
      case 'csc':
        return trigBounds == null ? null : _divideIntervals((1, 1), trigBounds);
      case 'cot':
        if (cosineBounds == null || trigBounds == null) return null;
        return _divideIntervals(cosineBounds, trigBounds);
      case 'sech':
        return sechBounds;
      case 'csch':
        final bounds = sinhBounds;
        return bounds == null ? null : _divideIntervals((1, 1), bounds);
      case 'coth':
        if (coshBounds == null || sinhBounds == null) return null;
        return _divideIntervals(coshBounds, sinhBounds);
      default:
        return null;
    }
  }

  (double, double)? _divideIntervals(
    (double, double) numerator,
    (double, double) denominator,
  ) {
    if (denominator.$1 <= 0 && denominator.$2 >= 0) return null;
    final values = [
      numerator.$1 / denominator.$1,
      numerator.$1 / denominator.$2,
      numerator.$2 / denominator.$1,
      numerator.$2 / denominator.$2,
    ];
    final lower = values.reduce(math.min);
    final upper = values.reduce(math.max);
    if (!lower.isFinite || !upper.isFinite) return null;
    return (lower, upper);
  }

  (double, double)? _continuousUnaryInterval(
    String name,
    _RootEvidenceNode argument,
  ) {
    final lower = argument.lowerBound;
    final upper = argument.upperBound;
    if (lower == null || upper == null || !lower.isFinite || !upper.isFinite) {
      return null;
    }
    late final double minimum;
    late final double maximum;
    switch (name) {
      case 'sinh':
        minimum = MathExpressionParser._sinh(lower);
        maximum = MathExpressionParser._sinh(upper);
      case 'cosh':
        final left = MathExpressionParser._cosh(lower);
        final right = MathExpressionParser._cosh(upper);
        minimum = lower <= 0 && upper >= 0 ? 1 : math.min(left, right);
        maximum = math.max(left, right);
      case 'sech':
        final left = MathExpressionParser._sech(lower);
        final right = MathExpressionParser._sech(upper);
        minimum = math.min(left, right);
        maximum = lower <= 0 && upper >= 0 ? 1 : math.max(left, right);
      case 'tanh':
        minimum = MathExpressionParser._tanh(lower);
        maximum = MathExpressionParser._tanh(upper);
      case 'atan':
        minimum = math.atan(lower);
        maximum = math.atan(upper);
      case 'asin':
        if (lower < -1 || upper > 1) return null;
        minimum = math.asin(lower);
        maximum = math.asin(upper);
      case 'acos':
        if (lower < -1 || upper > 1) return null;
        minimum = math.acos(upper);
        maximum = math.acos(lower);
      default:
        return null;
    }
    if (!minimum.isFinite || !maximum.isFinite) return null;
    return (minimum, maximum);
  }

  (double, double) _absoluteInterval(double lower, double upper) {
    final maximum = math.max(lower.abs(), upper.abs());
    final minimum = lower <= 0 && upper >= 0
        ? 0.0
        : math.min(lower.abs(), upper.abs());
    return (minimum, maximum);
  }

  (double, double)? _tanInterval(_RootEvidenceNode argument) {
    final lower = argument.lowerBound;
    final upper = argument.upperBound;
    if (lower == null ||
        upper == null ||
        !lower.isFinite ||
        !upper.isFinite ||
        lower > upper) {
      return null;
    }
    final firstPole = ((lower - math.pi / 2) / math.pi).ceil();
    final lastPole = ((upper - math.pi / 2) / math.pi).floor();
    if (firstPole <= lastPole) return null;
    final low = math.tan(lower);
    final high = math.tan(upper);
    if (!low.isFinite || !high.isFinite) return null;
    return (low, high);
  }

  (double, double)? _binaryNrtInterval(num degree, _RootEvidenceNode value) {
    final lower = value.lowerBound;
    final upper = value.upperBound;
    if (lower == null || upper == null || !lower.isFinite || !upper.isFinite) {
      return null;
    }
    double root(double input) => input < 0
        ? -math.pow(-input, 1 / degree).toDouble()
        : math.pow(input, 1 / degree).toDouble();
    final first = root(lower);
    final last = root(upper);
    final minimum = math.min(first, last);
    final maximum = math.max(first, last);
    if (!minimum.isFinite || !maximum.isFinite) return null;
    return (minimum, maximum);
  }

  (double, double)? _powerInterval(
    _RootEvidenceNode base,
    _RootEvidenceNode exponent,
  ) {
    return _binaryPowInterval(base, exponent) ??
        _intervalFor('^', base, exponent);
  }

  (double, double)? _binaryPowInterval(
    _RootEvidenceNode base,
    _RootEvidenceNode exponent,
  ) {
    final baseLower = base.lowerBound;
    final baseUpper = base.upperBound;
    final exponentLower = exponent.lowerBound;
    final exponentUpper = exponent.upperBound;
    if (baseLower == null ||
        baseUpper == null ||
        exponentLower == null ||
        exponentUpper == null ||
        baseLower < 0 ||
        baseLower == 0 && (!arithmeticOnly || exponentLower <= 0) ||
        !baseUpper.isFinite ||
        !exponentLower.isFinite ||
        !exponentUpper.isFinite) {
      return null;
    }
    if (!arithmeticOnly) {
      final logLower = math.log(baseLower);
      final logUpper = math.log(baseUpper);
      final products = [
        logLower * exponentLower,
        logLower * exponentUpper,
        logUpper * exponentLower,
        logUpper * exponentUpper,
      ];
      final lower = math.exp(products.reduce(math.min));
      final upper = math.exp(products.reduce(math.max));
      return lower.isFinite && upper.isFinite ? (lower, upper) : null;
    }
    if (baseLower == 0 &&
        (exponentLower != exponentUpper ||
            exponentLower.truncateToDouble() != exponentLower))
      samplingRisk = true;
    final powers = [
      math.pow(baseLower, exponentLower).toDouble(),
      math.pow(baseLower, exponentUpper).toDouble(),
      math.pow(baseUpper, exponentLower).toDouble(),
      math.pow(baseUpper, exponentUpper).toDouble(),
    ];
    if (powers.any(_subnormal) || baseLower > 0 && powers.contains(0))
      samplingRisk = true;
    final lower = powers.reduce(math.min);
    final upper = powers.reduce(math.max);
    if (!lower.isFinite || !upper.isFinite) return null;
    return (lower, upper);
  }

  (double, double)? _binaryLogInterval(
    _RootEvidenceNode base,
    _RootEvidenceNode value,
  ) {
    final baseLower = base.lowerBound;
    final baseUpper = base.upperBound;
    final valueLower = value.lowerBound;
    final valueUpper = value.upperBound;
    if (baseLower == null ||
        baseUpper == null ||
        valueLower == null ||
        valueUpper == null ||
        baseLower <= 0 ||
        baseLower <= 1 && baseUpper >= 1 ||
        valueLower <= 0) {
      return null;
    }
    final logBase = [math.log(baseLower), math.log(baseUpper)];
    final logValue = [math.log(valueLower), math.log(valueUpper)];
    final denominatorLower = logBase.reduce(math.min);
    final denominatorUpper = logBase.reduce(math.max);
    final numeratorLower = logValue.reduce(math.min);
    final numeratorUpper = logValue.reduce(math.max);
    if (denominatorLower <= 0 && denominatorUpper >= 0) return null;
    final quotients = [
      numeratorLower / denominatorLower,
      numeratorLower / denominatorUpper,
      numeratorUpper / denominatorLower,
      numeratorUpper / denominatorUpper,
    ];
    final lower = quotients.reduce(math.min);
    final upper = quotients.reduce(math.max);
    if (!lower.isFinite || !upper.isFinite) return null;
    return (lower, upper);
  }

  (double, double)? _trigInterval(String name, _RootEvidenceNode argument) {
    final lower = argument.lowerBound;
    final upper = argument.upperBound;
    if (lower == null ||
        upper == null ||
        !lower.isFinite ||
        !upper.isFinite ||
        lower > upper ||
        lower.abs() > 1e12 ||
        upper.abs() > 1e12) {
      return null;
    }
    final values = name == 'sin'
        ? [math.sin(lower), math.sin(upper)]
        : [math.cos(lower), math.cos(upper)];
    var minimum = values.reduce(math.min);
    var maximum = values.reduce(math.max);
    final period = 2 * math.pi;
    bool contains(double phase) =>
        ((lower - phase) / period).ceil() <= ((upper - phase) / period).floor();
    if (name == 'sin') {
      if (contains(math.pi / 2)) maximum = 1;
      if (contains(-math.pi / 2)) minimum = -1;
    } else {
      if (contains(0)) maximum = 1;
      if (contains(math.pi)) minimum = -1;
    }
    return (minimum, maximum);
  }

  (double, double)? _intervalFor(
    String operation,
    _RootEvidenceNode left,
    _RootEvidenceNode right,
  ) {
    final a = left.lowerBound;
    final b = left.upperBound;
    final c = right.lowerBound;
    final d = right.upperBound;
    if (a == null || b == null || c == null || d == null) return null;
    late final double lower;
    late final double upper;
    switch (operation) {
      case '+':
        lower = a + c;
        upper = b + d;
      case '-':
        lower = a - d;
        upper = b - c;
      case '*':
        final oppositeSigns =
            left.kind == '-' &&
                left.right == null &&
                left.left?.code == right.code ||
            right.kind == '-' &&
                right.right == null &&
                right.left?.code == left.code;
        if (arithmeticOnly &&
            left.continuous &&
            right.continuous &&
            (left.code == right.code || oppositeSigns)) {
          final (min, max) = _absoluteInterval(a, b);
          lower = oppositeSigns ? -max * max : min * min;
          upper = oppositeSigns ? -min * min : max * max;
        } else {
          final products = [a * c, a * d, b * c, b * d];
          lower = products.reduce((x, y) => x < y ? x : y);
          upper = products.reduce((x, y) => x > y ? x : y);
        }
      case '/':
        if (c <= 0 && d >= 0) return null;
        final quotients = [a / c, a / d, b / c, b / d];
        lower = quotients.reduce((x, y) => x < y ? x : y);
        upper = quotients.reduce((x, y) => x > y ? x : y);
      case '^':
        final exponent =
            right.integer ??
            (arithmeticOnly && c == d ? _integralValue(c) : null);
        if (exponent == null ||
            exponent < 0 && (!arithmeticOnly || a <= 0 && b >= 0)) {
          return null;
        }
        final first = math.pow(a, exponent).toDouble();
        final last = math.pow(b, exponent).toDouble();
        if (exponent == 0) {
          lower = 1;
          upper = 1;
        } else if (exponent % 2 == 0 && a <= 0 && b >= 0) {
          lower = 0;
          upper = first.abs() > last.abs() ? first.abs() : last.abs();
        } else {
          lower = first < last ? first : last;
          upper = first > last ? first : last;
        }
      default:
        return null;
    }
    if (!lower.isFinite || !upper.isFinite) return null;
    if (arithmeticOnly && (_subnormal(lower) || _subnormal(upper)))
      samplingRisk = true;
    // Products, quotients and powers may underflow before later factors
    // restore their scale, even when the final result looks ordinary.
    if (arithmeticOnly &&
        (operation == '*' || operation == '/' || operation == '^') &&
        (lower == 0 && upper == 0 && !left.zero && !right.zero ||
            (lower == 0 || upper == 0) &&
                (a > 0 || b < 0) &&
                (c > 0 || d < 0))) {
      samplingRisk = true;
    }
    // A lost term can hide a denominator zero even inside a constant.
    if (arithmeticOnly && (operation == '+' || operation == '-')) {
      bool lostPrecision(double x, double y, double result) {
        // FastTwoSum residual relative to the smaller term. Losing half
        // its significant digits can distort later cancellation.
        final (large, small) = x.abs() >= y.abs() ? (x, y) : (y, x);
        final residual = small - (result - large);
        // Also catch amplification of rounding already in an operand.
        return result != 0 && result.abs() <= large.abs() * 1e-8 ||
            residual.abs() > small.abs() * 1e-8;
      }

      if (lower == upper && (a != b || c != d) ||
          lower == 0 && upper == 0 && a != 0 && left.code != right.code ||
          lostPrecision(a, operation == '+' ? c : -d, lower) ||
          lostPrecision(b, operation == '+' ? d : -c, upper)) {
        samplingRisk = true;
      }
    }
    return (lower, upper);
  }
}
