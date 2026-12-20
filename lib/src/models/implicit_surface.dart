part of 'math_expression_3d.dart';

/// A finite reconstruction of F(x,y,z)=0. Empty samples are inconclusive.
/// Counts describe grid cells, not a bound on the number of missing branches.
class ImplicitSurface {
  final SurfaceMesh mesh;
  final int resolution;
  final int invalidCells;
  final int failedCells;
  final int flatCells;

  /// Cell centers where samples suggest unresolved curvature or a hidden sheet.
  final List<Point3D> riskCenters;

  /// Centers of cells with at least one invalid, failed or degenerate cut.
  final List<Point3D> incompleteCenters;

  /// Maximum |F| at emitted vertices only. Null when no triangle survived.
  final double? maxResidual;

  const ImplicitSurface._(
    this.mesh,
    this.resolution,
    this.invalidCells,
    this.failedCells,
    this.flatCells,
    this.maxResidual,
    this.riskCenters,
    this.incompleteCenters,
  );

  /// Sample a scalar expression or an equality on a closed box.
  /// Throws [FormatException] for malformed inputs or excessive work.
  static ImplicitSurface sample(
    String expression, {
    Point3D minimum = const Point3D(-2, -2, -2),
    Point3D maximum = const Point3D(2, 2, 2),
    int resolution = 16,
    double tolerance = 1e-5,
  }) => _grid(expression, minimum, maximum, resolution, tolerance).build();

  static _IsoGrid _grid(
    String expression,
    Point3D minimum,
    Point3D maximum,
    int resolution,
    double tolerance,
  ) {
    for (final (lo, hi) in [
      (minimum.x, maximum.x),
      (minimum.y, maximum.y),
      (minimum.z, maximum.z),
    ]) {
      if (!lo.isFinite ||
          !hi.isFinite ||
          lo.abs() > 10000 ||
          hi.abs() > 10000 ||
          hi - lo < 1e-7) {
        throw const FormatException('各轴范围须在 ±10000 内，跨度至少为 1e-7。');
      }
    }
    if (resolution < 4 ||
        resolution > 32 ||
        !tolerance.isFinite ||
        tolerance < 1e-12 ||
        tolerance > 0.1) {
      throw const FormatException('每轴网格数须为 4–32，容差须为 1e-12 至 0.1。');
    }
    if (expression.length > 256) throw const FormatException('表达式最长为 256 个字符。');
    const variables = ['x', 'y', 'z'];
    final fields = <_Field>[];
    final String source;
    try {
      final sides = expression
          .split('=')
          .map(Expression3D._normalizeExpression)
          .toList();
      if (sides.length > 2 || sides.contains('')) throw const FormatException();
      if (sides.length == 2) {
        for (final side in sides) {
          MathExpressionParser.parse(side, variables: variables);
        }
      }
      source = sides.length == 1
          ? sides.first
          : '(${sides.first})-(${sides.last})';
      // Extra sign fields can reveal even powers and absolute values. Every
      // resulting vertex must also satisfy the original residual.
      for (final code in [
        source,
        ...MathExpressionParser.touchingRootFactors(
          source,
          variables: variables,
        ).toSet().take(3),
      ]) {
        final evaluate = MathExpressionParser.parse(
          code,
          variables: variables,
          requireFinite: true,
        );
        final verifyZero = MathExpressionParser.parse(
          code,
          variables: variables,
          checked: true,
        );
        fields.add((p) {
          try {
            final coordinates = {'x': p.x, 'y': p.y, 'z': p.z};
            final value = evaluate(coordinates);
            // A rounded zero bypasses bracket refinement. Reject it when
            // checked arithmetic detects that a nonzero addend was lost.
            if (value == 0) {
              try {
                verifyZero(coordinates);
              } on UncertainEvaluation catch (error) {
                // The finite evaluator also recognizes exact multiples of
                // half-pi where the sign checker cannot certify a sign.
                if (!error.nearZero) rethrow;
              }
            }
            return value;
          } catch (_) {
            return double.nan;
          }
        });
      }
    } catch (_) {
      throw const FormatException('请输入含 x、y、z 的有效表达式或等式。');
    }
    return _IsoGrid(minimum, maximum, resolution, tolerance, fields, source);
  }
}

typedef _Field = double Function(Point3D);
typedef _Sample = ({Point3D point, double value});

class _IsoGrid {
  final Point3D lo, hi;
  final int n;
  final double tolerance;
  final List<_Field> fields;
  final String source;
  _IsoGrid(this.lo, this.hi, this.n, this.tolerance, this.fields, this.source);

  late final bool _continuousBox = _continuous(lo, hi);

  bool _continuous(Point3D a, Point3D b) {
    (double, double) range(double x, double y) =>
        (math.min(x, y), math.max(x, y));
    return MathExpressionParser.isContinuousOn(
      source,
      variables: const ['x', 'y', 'z'],
      substitutions: const {},
      intervals: {
        'x': range(a.x, b.x),
        'y': range(a.y, b.y),
        'z': range(a.z, b.z),
      },
    );
  }

  final crossings = <(Point3D, Point3D), Point3D>{};
  final vertices = <Point3D, int>{};
  final indices = <int>[];
  final triangles = <(int, int, int)>{};
  final invalid = <int>{}, failed = <int>{}, flat = <int>{};
  final risks = <int>{};
  double residual = 0;
  int probes = 0;

  double axis(double a, double b, int i) => i == n ? b : a + (b - a) * i / n;

  ImplicitSurface build() {
    final points = [
      for (int z = 0; z <= n; z++)
        for (int y = 0; y <= n; y++)
          for (int x = 0; x <= n; x++)
            Point3D(
              axis(lo.x, hi.x, x),
              axis(lo.y, hi.y, y),
              axis(lo.z, hi.z, z),
            ),
    ];
    final stride = n + 1, plane = stride * stride;
    final offsets = [
      0,
      1,
      stride,
      stride + 1,
      plane,
      plane + 1,
      plane + stride,
      plane + stride + 1,
    ];
    // Six tetrahedra around the same body diagonal. Adjacent cubes share
    // the same face split, including on the boundary.
    const ring = [1, 3, 2, 6, 4, 5, 1];
    Point3D center(int cell) =>
        points[cell].midpoint(points[cell + offsets.last]);
    for (final field in fields) {
      crossings.clear();
      final samples = [for (final p in points) (point: p, value: field(p))];
      for (int z = 0; z < n; z++) {
        for (int y = 0; y < n; y++) {
          for (int x = 0; x < n; x++) {
            final cell = z * plane + y * stride + x;
            final cube = [for (final offset in offsets) samples[cell + offset]];
            if (cube.any((p) => !p.value.isFinite)) {
              invalid.add(cell);
              continue;
            }
            if (invalid.contains(cell) || flat.contains(cell)) continue;
            final mid = field(center(cell));
            if (!mid.isFinite) {
              invalid.add(cell);
              continue;
            }
            // Compare the actual center with trilinear interpolation. This
            // heuristic flags both hidden crossings and severe local bending.
            final values = cube.map((p) => p.value);
            final low = values.reduce(math.min), high = values.reduce(math.max);
            if (low > 0 || high < 0) {
              if (mid == 0 || mid.sign != low.sign) risks.add(cell);
              continue;
            }
            final average = values.fold<double>(0, (sum, f) => sum + f / 8);
            if ((mid - average).abs() > 0.2 * (high - low)) risks.add(cell);
            if (cube.every((p) => p.value == 0)) {
              flat.add(cell);
              continue;
            }
            for (int i = 0; i < 6; i++) {
              _cut(
                [cube[0], cube[7], cube[ring[i]], cube[ring[i + 1]]],
                field,
                cell,
              );
            }
          }
        }
      }
    }
    final pointsUsed = vertices.keys.toList();
    Point3D bounds(double Function(double, double) choose) => pointsUsed.isEmpty
        ? Point3D.origin
        : pointsUsed.reduce(
            (a, b) =>
                Point3D(choose(a.x, b.x), choose(a.y, b.y), choose(a.z, b.z)),
          );
    return ImplicitSurface._(
      SurfaceMesh(
        vertices: pointsUsed,
        indices: indices,
        boundingBoxMin: bounds(math.min),
        boundingBoxMax: bounds(math.max),
      ),
      n,
      invalid.length,
      failed.length,
      flat.length,
      indices.isEmpty ? null : residual,
      risks.map(center).toList(),
      {...invalid, ...failed, ...flat}.map(center).toList(),
    );
  }

  void _cut(List<_Sample> tetra, _Field field, int cell) {
    final zero = [
      for (final p in tetra)
        if (p.value == 0) p.point,
    ];
    if (zero.length == 4) {
      flat.add(cell);
      return;
    }
    final negative = tetra.where((p) => p.value < 0).toList();
    final positive = tetra.where((p) => p.value > 0).toList();
    if (zero.length + negative.length * positive.length < 3) return;
    final polygon = [...zero];
    for (final a in negative) {
      for (final b in positive) {
        final edge = (a.point, b.point);
        final root = crossings[edge] ?? _bisect(a, b, field, cell);
        if (root == null) return;
        crossings[edge] = root;
        polygon.add(root);
      }
    }
    // In the 2+2 case the last pair of crossings is in reverse cyclic order.
    if (polygon.length == 4) polygon.add(polygon.removeAt(2));
    double worst = 0;
    for (final p in polygon) {
      final error = fields.first(p).abs();
      if (!error.isFinite || error > tolerance) {
        (error.isFinite ? failed : invalid).add(cell);
        return;
      }
      worst = math.max(worst, error);
    }
    for (int i = 2; i < polygon.length; i++) {
      final a = polygon.first, b = polygon[i - 1], c = polygon[i];
      if ((b - a).cross(c - a).magnitude == 0) continue;
      // A bilinear crossing can exactly match the cube center yet bridge
      // separate sheets. Probe the triangle interior against local variation.
      final centroid = Point3D(
        (a.x + b.x + c.x) / 3,
        (a.y + b.y + c.y) / 3,
        (a.z + b.z + c.z) / 3,
      );
      final interior = field(centroid).abs();
      if (!interior.isFinite || !fields.first(centroid).isFinite) {
        invalid.add(cell);
        continue;
      }
      final scale = tetra.map((p) => p.value.abs()).reduce(math.max);
      if (field != fields.first || interior > scale * 0.1) risks.add(cell);
      final face = [
        for (final p in [a, b, c])
          vertices.putIfAbsent(p, () => vertices.length),
      ];
      final key = [...face]..sort();
      if (!triangles.add((key[0], key[1], key[2]))) continue;
      if (triangles.length > 24000) _tooDense();
      indices.addAll(face);
      residual = math.max(residual, worst);
    }
  }

  Point3D? _bisect(_Sample a, _Sample b, _Field field, int cell) {
    var left = a.point, right = b.point;
    var leftMagnitude = -a.value, rightMagnitude = b.value;
    final scale = math.max(leftMagnitude, rightMagnitude);
    // Translated boxes may run out of representable coordinates before
    // reaching the relative threshold. Estimate the grid's relative spacing
    // in units of the last place, only along axes spanned by this edge.
    double spacing(double x, double y) =>
        x == y ? 0 : math.max(x.abs(), y.abs()) * 1e-15 / (x - y).abs();
    final precision = [
      1e-11,
      spacing(left.x, right.x),
      spacing(left.y, right.y),
      spacing(left.z, right.z),
    ].reduce(math.max);
    // When both a factor and the full expression cross the same edge,
    // refine to the same dyadic position before deduplicating triangles.
    const minimumStep = 47;
    for (int i = 0; i < 64; i++) {
      if (++probes > 1500000) _tooDense();
      final mid = left.midpoint(right);
      final f = field(mid);
      final original = field == fields.first ? f : fields.first(mid);
      if (!f.isFinite || !original.isFinite) {
        invalid.add(cell);
        return null;
      }
      if (f == 0) return mid;
      if (f < 0) {
        left = mid;
        leftMagnitude = -f;
      } else {
        right = mid;
        rightMagnitude = f;
      }
      // Require contraction of the full bracket. A jump may have a tiny
      // residual on one side, and a rounded root may already be as close
      // as representable on one side before refinement even starts.
      if (i >= minimumStep &&
          math.max(leftMagnitude, rightMagnitude) <= scale * precision &&
          f.abs() <= tolerance &&
          original.abs() <= tolerance) {
        // A removable singularity can look like a converged sign change.
        if (_continuousBox || _continuous(left, right)) return mid;
        break;
      }
    }
    failed.add(cell);
    return null;
  }

  Never _tooDense() => throw const FormatException('计算量超限，请降低网格数或缩小范围。');
}
