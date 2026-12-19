part of 'math_expression_parser.dart';

/// Solve the selected marker from its formula, never by rounding its samples.
/// Axis crossings use the actual segment because their positions are linearly
/// interpolated. For refined points require agreement in both coordinates.
(String, String)? exactGraphPoint(
  String source,
  String kind,
  double x,
  double y, {
  String? other,
  (double, double)? segment,
  required double unitsPerPixel,
  required bool Function(double) inDomain,
}) {
  try {
    final vertical = kind == 'Y轴交点';
    final implicit = source.contains('=');
    final polynomial = _PolynomialParser.read(source, vertical: vertical);
    if (vertical && !implicit) {
      return ('0', _Surd.rational(polynomial.c, polynomial.d).toString());
    }
    final equation = switch (kind) {
      '极值点' => _Polynomial(
        _zero,
        polynomial.a * _two,
        polynomial.b,
        polynomial.d,
      ),
      '图像交点' when !implicit && other != null && !other.contains('=') =>
        polynomial - _PolynomialParser.read(other),
      'X轴交点' || 'Y轴交点' => polynomial,
      _ => throw const FormatException(),
    };
    // A small error in the sampled x can move y appreciably on steep
    // tangencies. Match within one pixel after deriving the exact solution.
    bool near(double a, double b) =>
        a.isFinite && (a - b).abs() <= unitsPerPixel;
    final target = vertical ? y : x;
    final matches = equation.roots().where((root) {
      final value = root.value;
      if (!value.isFinite || !inDomain(vertical ? 0 : value)) return false;
      if (segment != null) {
        // Contour samples may both lie just inside a curved boundary.
        // Allow one screen pixel of interpolation error on implicit plots.
        if (implicit && near(value, target)) return true;
        final (a, b) = segment;
        return value >= math.min(a, b) && value <= math.max(a, b);
      }
      return near(value, target);
    }).toList();
    if (matches.isEmpty) return null;
    matches.sort(
      (a, b) => (a.value - target).abs().compareTo((b.value - target).abs()),
    );
    if (matches.length > 1 &&
        (segment != null ||
            (matches.first.value - target).abs() ==
                (matches.last.value - target).abs()))
      return null;
    final root = matches.first;
    if (vertical) return ('0', root.toString());
    if (kind == 'X轴交点') return (root.toString(), '0');
    final height = polynomial.at(root);
    return near(height.value, y) ? (root.toString(), height.toString()) : null;
  } on FormatException {
    return null;
  }
}

final _zero = BigInt.zero;
final _one = BigInt.one;
final _two = BigInt.two;

// (p + q√r) / d. Keep the radical intact during substitution.
class _Surd {
  final BigInt p, q, r, d;
  _Surd(this.p, this.q, this.r, this.d);
  _Surd.rational(BigInt p, BigInt d) : this(p, _zero, _zero, d);

  double get value {
    final radical = q.toDouble() * math.sqrt(r.toDouble());
    if (p.sign * q.sign < 0) {
      // Rationalize before rounding to avoid losing the smaller root.
      return ((p * p - q * q * r) / d) / (p.toDouble() - radical);
    }
    return (p.toDouble() + radical) / d.toDouble();
  }

  @override
  String toString() {
    final divisor = p.gcd(q).gcd(d) * BigInt.from(d.sign);
    final integer = p ~/ divisor,
        coefficient = q ~/ divisor,
        denominator = d ~/ divisor;
    var text = integer.toString();
    if (coefficient != _zero) {
      final multiplier = coefficient.abs() == _one
          ? ''
          : coefficient.abs().toString();
      final radical = '$multiplier√$r';
      text = integer == _zero
          ? '${coefficient.isNegative ? '-' : ''}$radical'
          : '$integer ${coefficient.isNegative ? '-' : '+'} $radical';
      if (integer != _zero && denominator != _one) text = '($text)';
    }
    return denominator == _one ? text : '$text/$denominator';
  }
}

// (ax² + bx + c) / d, with exact integer coefficients.
class _Polynomial {
  final BigInt a, b, c, d;
  _Polynomial(this.a, this.b, this.c, this.d) {
    if (d == _zero || [a, b, c, d].any((v) => v.bitLength > 192)) {
      throw const FormatException();
    }
  }
  _Polynomial.constant(BigInt value) : this(_zero, _zero, value, _one);

  _Polynomial operator -() => _Polynomial(-a, -b, -c, d);
  _Polynomial operator -(_Polynomial v) => this + -v;
  _Polynomial operator +(_Polynomial v) => _Polynomial(
    a * v.d + d * v.a,
    b * v.d + d * v.b,
    c * v.d + d * v.c,
    d * v.d,
  );
  _Polynomial operator *(_Polynomial v) {
    if (a * v.a != _zero || a * v.b + b * v.a != _zero)
      throw const FormatException();
    return _Polynomial(
      a * v.c + b * v.b + c * v.a,
      b * v.c + c * v.b,
      c * v.c,
      d * v.d,
    );
  }

  _Polynomial operator /(_Polynomial v) {
    if (v.a != _zero || v.b != _zero) throw const FormatException();
    return _Polynomial(a * v.d, b * v.d, c * v.d, d * v.c);
  }

  _Surd at(_Surd x) => _Surd(
    a * (x.p * x.p + x.q * x.q * x.r) + b * x.p * x.d + c * x.d * x.d,
    x.q * (_two * a * x.p + b * x.d),
    x.r,
    d * x.d * x.d,
  );

  List<_Surd> roots() {
    if (a == _zero) return b == _zero ? [] : [_Surd.rational(-c, b)];
    var r = b * b - _two * _two * a * c;
    if (r.isNegative) return [];
    if (r == _zero) return [_Surd.rational(-b, _two * a)];
    // Bound trial division even for long decimal inputs. A remaining
    // square is recognized exactly by integer Newton iteration.
    var q = _one;
    for (var i = 2; i <= 128; i++) {
      final square = BigInt.from(i * i);
      if (square > r) break;
      while (r % square == _zero) {
        r ~/= square;
        q *= BigInt.from(i);
      }
    }
    var s = _one << ((r.bitLength + 1) ~/ 2);
    while (s * s > r) {
      s = (s + r ~/ s) ~/ _two;
    }
    if (s * s == r)
      return [
        _Surd.rational(-b + q * s, _two * a),
        _Surd.rational(-b - q * s, _two * a),
      ];
    return [_Surd(-b, q, r, _two * a), _Surd(-b, -q, r, _two * a)];
  }
}

/// Reuse numeric tokens and precedence, accepting only operations that
/// preserve a polynomial of degree at most two with rational coefficients.
class _PolynomialParser extends MathExpressionParser {
  final bool vertical;
  _PolynomialParser(String source, this.vertical)
    : super._(MathExpressionParser._tokenize(source), const {});

  static _Polynomial read(String source, {bool vertical = false}) {
    if (source.length > 256) throw const FormatException();
    final parts = source.split('=');
    final parser = _PolynomialParser(
      parts.length == 2 ? '(${parts.first})-(${parts.last})' : source,
      vertical,
    );
    final result = parser._sum();
    if (!parser._isAtEnd) throw const FormatException();
    return result;
  }

  _Polynomial _sum() {
    var value = _product();
    while (_current.text == '+' || _current.text == '-') {
      final op = _tokens[_position++].text;
      final right = _product();
      value = op == '+' ? value + right : value - right;
    }
    return value;
  }

  _Polynomial _product() {
    var value = _unary();
    while (_current.text == '*' || _current.text == '/') {
      final op = _tokens[_position++].text;
      final right = _unary();
      value = op == '*' ? value * right : value / right;
    }
    return value;
  }

  _Polynomial _unary() {
    if (_match('+')) return _unary();
    if (_match('-')) return -_unary();
    final value = _primary();
    if (!_match('^')) return value;
    final exponent = _unary();
    if (exponent.a != _zero || exponent.b != _zero)
      throw const FormatException();
    if (exponent.c == exponent.d) return value;
    if (exponent.c == _two * exponent.d) return value * value;
    throw const FormatException();
  }

  _Polynomial _primary() {
    if (_match('(')) {
      final value = _sum();
      _consume(')');
      return value;
    }
    if (_match(vertical ? 'y' : 'x'))
      return _Polynomial(_zero, _one, _zero, _one);
    if (_match(vertical ? 'x' : 'y')) return _Polynomial.constant(_zero);
    if (_current.kind != _TokenKind.number) throw const FormatException();
    final parts = _tokens[_position++].text.toLowerCase().split('e');
    final digits = parts.first.split('.');
    final scale =
        (digits.length == 2 ? digits.last.length : 0) -
        (parts.length == 2 ? int.parse(parts.last) : 0);
    if (scale < -50 || scale > 50) throw const FormatException();
    final power = BigInt.from(10).pow(scale.abs());
    final value = BigInt.parse(digits.join());
    return _Polynomial(
      _zero,
      _zero,
      scale < 0 ? value * power : value,
      scale < 0 ? _one : power,
    );
  }
}
