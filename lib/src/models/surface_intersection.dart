part of 'math_expression_3d.dart';

/// Polylines approximating a common zero set in a closed sampling box.
/// Empty output is inconclusive. Diagnostics can coexist with valid branches.
class SurfaceIntersection {
  final List<List<Point3D>> branches;
  final int resolution;
  final bool invalid, failed, degenerate;

  /// Maximum of both absolute residuals at retained vertices, not along chords.
  final double? maxResidual;

  const SurfaceIntersection._(
    this.branches,
    this.resolution,
    this.invalid,
    this.failed,
    this.degenerate,
    this.maxResidual,
  );

  /// Cut the mesh of [second] with [first]. Either can be an equality,
  /// e.g. z=x+y for a plane, or a scalar expression with implicit level 0.
  static SurfaceIntersection sample(
    String first,
    String second, {
    Point3D minimum = const Point3D(-2, -2, -2),
    Point3D maximum = const Point3D(2, 2, 2),
    int resolution = 16,
  }) {
    _IsoGrid grid(String s) =>
        ImplicitSurface._grid(s, minimum, maximum, resolution, 1e-6);
    return _SurfaceCut(grid(first), grid(second)).build();
  }
}

class _SurfaceCut {
  final _IsoGrid a, b;
  _SurfaceCut(this.a, this.b);
  late final f = a.fields.first, g = b.fields.first;
  bool invalid = false, failed = false, degenerate = false;
  final edges = <Point3D, Set<Point3D>>{};
  final tangents = <Point3D, Vector3D>{};
  final roots = <(int, int), Point3D?>{};
  late final step = a.hi.distanceTo(a.lo) / a.n;

  // Measure probes in grid units, including for oblique directions in
  // boxes whose side lengths differ by several orders of magnitude.
  double spacing(Vector3D axis) {
    final span = a.hi - a.lo;
    return 1 /
        (a.n *
            Vector3D(
              axis.x / span.x,
              axis.y / span.y,
              axis.z / span.z,
            ).magnitude);
  }

  double probe(_Field field, Point3D p, Vector3D axis) {
    final h = spacing(axis) * 1e-5;
    // Near a domain boundary shrink all finite differences together,
    // leaving room for the two-sided stencil and its truncation error.
    for (final sign in [-1, 1]) {
      if (!field(p + axis * (2 * h * sign)).isFinite) return h * 1e-4;
    }
    return h;
  }

  Vector3D gradient(_Field field, Point3D p) {
    final steps = {
      for (final axis in [Vector3D.unitX, Vector3D.unitY, Vector3D.unitZ])
        axis: probe(field, p, axis),
    };
    Vector3D estimate(double factor) {
      double slope(Vector3D axis) {
        final h = steps[axis]! * factor;
        return (field(p + axis * h) - field(p + axis * (-h))) / (2 * h);
      }

      return Vector3D(
        slope(Vector3D.unitX),
        slope(Vector3D.unitY),
        slope(Vector3D.unitZ),
      );
    }

    // Cancel the quadratic truncation term, then compare the entire
    // gradient at two scales. Discarding individual unstable components
    // can rotate the normal and turn a contact into a false crossing.
    const h = 1.0;
    final mid = estimate(h / 2);
    final coarse = (mid * 4 - estimate(h)) * (1 / 3);
    final fine = (estimate(h / 4) * 4 - mid) * (1 / 3);
    if ((fine - coarse).magnitude > fine.magnitude * 1e-6) {
      return Vector3D.zero;
    }
    return fine;
  }

  // A centered difference can hide a cusp. Compare second-order one-sided
  // derivatives, allowing for cancellation in the sampled values.
  bool smooth(
    _Field field,
    Point3D p,
    double value,
    Vector3D gradient, [
    Vector3D? transverse,
  ]) {
    for (final axis in [
      Vector3D.unitX,
      Vector3D.unitY,
      Vector3D.unitZ,
      ?transverse,
    ]) {
      final h = probe(field, p, axis);
      double slope(double d) =>
          (4 * (field(p + axis * d) - value) -
              (field(p + axis * (2 * d)) - value)) /
          (2 * d);
      final expected = gradient.dot(axis);
      for (final d in [h, -h]) {
        final error = (slope(d) - expected).abs();
        if (!error.isFinite ||
            error >
                (axis == transverse ? expected.abs() : gradient.magnitude) *
                    1e-3)
          return false;
      }
    }
    return true;
  }

  // Test whether the two tangent lines lead to a nearby common singular
  // point. At a crossing the arms can make an acute angle, so testing
  // just the angle between the endpoint tangents is insufficient.
  bool ambiguous(Point3D p, Point3D q) {
    final u = tangents[p]!, v = tangents[q]!;
    if (u.dot(v) <= 1e-8) return true;
    final normal = u.cross(v);
    if (normal.magnitude < 1e-6) return false;
    final t = (q - p).cross(v).dot(normal) / normal.dot(normal);
    final candidate = p + u * t;
    if (t.abs() > step ||
        candidate.distanceTo(q) > step ||
        f(candidate).abs() > a.tolerance ||
        g(candidate).abs() > a.tolerance)
      return false;
    final m = gradient(f, candidate), n = gradient(g, candidate);
    return m.normalized().cross(n.normalized()).magnitude < 1e-6 ||
        m.magnitude < gradient(f, p).magnitude * 1e-6 ||
        n.magnitude < gradient(g, p).magnitude * 1e-6 ||
        !smooth(f, candidate, f(candidate), m) ||
        !smooth(g, candidate, g(candidate), n);
  }

  // Minimum-length Newton correction normal to the local intersection.
  // Reject a rank-deficient Jacobian even if both equations vanish.
  Point3D? refine(Point3D seed) {
    var p = seed;
    for (int i = 0; i < 12; i++) {
      final u = gradient(f, p), v = gradient(g, p);
      final x = f(p), y = g(p);
      if (![u.magnitude, v.magnitude, x, y].every((s) => s.isFinite)) {
        invalid = true;
        return null;
      }
      final m = u.normalized(), n = v.normalized(), cross = m.cross(n);
      if (cross.magnitude < 1e-6) {
        degenerate = true;
        return null;
      }
      var delta =
          (cross.cross(n) * (x / u.magnitude) +
              m.cross(cross) * (y / v.magnitude)) *
          (1 / cross.dot(cross));
      if (delta.magnitude <= step * 1e-10 &&
          math.max(x.abs(), y.abs()) <= a.tolerance) {
        // Near a repeated root a tiny nonzero derivative may normalize
        // to a convincing unit normal. Require a local sign change too.
        bool crosses(_Field field, Vector3D normal) {
          final d = normal * probe(field, p, normal);
          return field(p + d) > 0 && field(p + (-d)) < 0;
        }

        // Check across the curve in each surface's tangent plane as
        // well. A crease can be invisible along all coordinate axes.
        final acrossF = n.cross(cross).normalized();
        final acrossG = cross.cross(m).normalized();
        if (!crosses(f, acrossF) ||
            !crosses(g, acrossG) ||
            !smooth(f, p, x, u, acrossF) ||
            !smooth(g, p, y, v, acrossG)) {
          degenerate = true;
          return null;
        }
        tangents[p] = cross.normalized();
        return p;
      }
      // Move along the free tangent direction to keep a boundary seed
      // on its box face. If the curve lies in that face, the ordinary
      // correction already has no component along the face normal.
      for (final axis in [
        if (seed.x == a.lo.x || seed.x == a.hi.x) Vector3D.unitX,
        if (seed.y == a.lo.y || seed.y == a.hi.y) Vector3D.unitY,
        if (seed.z == a.lo.z || seed.z == a.hi.z) Vector3D.unitZ,
      ]) {
        final component = cross.dot(axis);
        if (component.abs() > 1e-9) {
          delta = delta - cross * (delta.dot(axis) / component);
          delta = delta - axis * delta.dot(axis);
          break;
        }
      }
      p = p + delta;
      if (!(p.distanceTo(seed) <= step &&
          p.x >= a.lo.x &&
          p.x <= a.hi.x &&
          p.y >= a.lo.y &&
          p.y <= a.hi.y &&
          p.z >= a.lo.z &&
          p.z <= a.hi.z))
        break;
    }
    failed = true;
    return null;
  }

  bool continuous(Point3D p, Point3D q) {
    for (final grid in [a, b]) {
      if (!grid._continuousBox && !grid._continuous(p, q)) {
        invalid = true;
        return false;
      }
    }
    return true;
  }

  void connect(Point3D p, Point3D q) {
    if (!continuous(p, q)) return;
    // A triangle can touch two different arms of an unresolved crossing.
    if (ambiguous(p, q)) {
      degenerate = true;
      return;
    }
    edges.putIfAbsent(p, () => {}).add(q);
    edges.putIfAbsent(q, () => {}).add(p);
  }

  // Sheets that only graze the box can lack triangles here. Look for common zeros
  // along each of the twelve edges of the closed box.
  void scanBoxEdges() {
    bool common(Point3D p) => f(p) == 0 && g(p) == 0;
    final lo = a.lo, hi = a.hi;
    for (final x in [lo.x, hi.x]) {
      for (final y in [lo.y, hi.y]) {
        for (final z in [lo.z, hi.z]) {
          final start = Point3D(x, y, z);
          for (final end in [
            if (x == lo.x) Point3D(hi.x, y, z),
            if (y == lo.y) Point3D(x, hi.y, z),
            if (z == lo.z) Point3D(x, y, hi.z),
          ]) {
            Point3D? previous;
            for (int i = 0; i <= a.n; i++) {
              final p = Point3D(
                a.axis(start.x, end.x, i),
                a.axis(start.y, end.y, i),
                a.axis(start.z, end.z, i),
              );
              final root = common(p) ? refine(p) : null;
              if (previous != null &&
                  root != null &&
                  common(previous.midpoint(root))) {
                connect(previous, root);
              }
              previous = root;
            }
          }
        }
      }
    }
  }

  SurfaceIntersection build({bool retry = true}) {
    final surface = b.build(), mesh = surface.mesh;
    invalid = surface.invalidCells > 0;
    failed = surface.failedCells > 0;
    degenerate = surface.flatCells > 0;
    final points = mesh.vertices;
    final values = points.map((p) {
      final value = f(p);
      // A bisected mesh vertex on a box face can miss zero by roundoff.
      // Test the implied displacement to avoid snapping scaled fields.
      if (value != 0 &&
          value.abs() <= a.tolerance &&
          (p.x == a.lo.x ||
              p.x == a.hi.x ||
              p.y == a.lo.y ||
              p.y == a.hi.y ||
              p.z == a.lo.z ||
              p.z == a.hi.z) &&
          value.abs() <= gradient(f, p).magnitude * step * 1e-11)
        return 0.0;
      return value;
    }).toList();
    for (int i = 0; i < mesh.indices.length; i += 3) {
      final face = mesh.indices.sublist(i, i + 3);
      if (face.any((j) => !values[j].isFinite)) {
        invalid = true;
        continue;
      }
      if (face.every((j) => values[j] == 0)) {
        degenerate = true;
        continue;
      }
      // Off-grid coincident faces can share a small nonzero residual at
      // every vertex without ever producing a sign change.
      if (!degenerate && face.every((j) => values[j].abs() <= a.tolerance)) {
        final p = points[face.first];
        if (gradient(
              f,
              p,
            ).normalized().cross(gradient(g, p).normalized()).magnitude <
            1e-6) {
          degenerate = true;
        }
      }
      final cuts = <Point3D>{};
      for (int k = 0; k < 3; k++) {
        final j = face[k], l = face[(k + 1) % 3];
        final x = values[j], y = values[l];
        Point3D? root;
        if (x == 0) {
          root = roots.putIfAbsent((j, j), () => refine(points[j]));
        } else if (y != 0 && x.sign != y.sign) {
          root = roots.putIfAbsent((math.min(j, l), math.max(j, l)), () {
            final p = points[j], q = points[l];
            if (!continuous(p, q)) return null;
            final scale = math.max(x.abs(), y.abs());
            final t = (x / scale) / (x / scale - y / scale);
            return refine(p + (q - p) * t);
          });
        }
        if (root != null) cuts.add(root);
      }
      if (cuts.length != 2) continue;
      connect(cuts.first, cuts.last);
    }
    // An otherwise regular sheet can meet the closed box only along an
    // edge, leaving no triangles on which to trace the common zeros.
    // Swapping also lets the mesher recover even-power factors of F.
    if (retry && (mesh.indices.isEmpty || a.fields.length > 1)) {
      final reverse = _SurfaceCut(b, a).build(retry: false);
      invalid |= reverse.invalid;
      failed |= reverse.failed;
      degenerate |= reverse.degenerate;
      if (edges.isEmpty) {
        return SurfaceIntersection._(
          reverse.branches,
          a.n,
          invalid,
          failed,
          degenerate,
          reverse.maxResidual,
        );
      }
    }
    scanBoxEdges();
    final paths = <List<Point3D>>[];
    final stops = edges.keys.where((p) => edges[p]!.length != 2).toSet();
    if (stops.any((p) => edges[p]!.length > 2)) degenerate = true;
    // Consume open paths from their endpoints before tracing closed loops.
    for (final start in [...stops, ...edges.keys]) {
      while (edges[start]!.isNotEmpty) {
        final path = [start];
        var p = start;
        do {
          final next = edges[p]!.first;
          edges[p]!.remove(next);
          edges[next]!.remove(p);
          path.add(next);
          p = next;
        } while (!stops.contains(p) && edges[p]!.isNotEmpty);
        paths.add(path);
      }
    }
    return SurfaceIntersection._(
      paths,
      a.n,
      invalid,
      failed,
      degenerate,
      edges.isEmpty
          ? null
          : edges.keys
                .map((p) => math.max(f(p).abs(), g(p).abs()))
                .reduce(math.max),
    );
  }
}
