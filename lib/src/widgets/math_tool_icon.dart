import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Construction diagrams use a shared 30-unit coordinate system in both views.
class MathToolIcon extends StatelessWidget {
  const MathToolIcon({super.key, required this.id, required this.fallback});
  final String id;
  final IconData fallback;
  @override
  Widget build(BuildContext context) {
    if (!_diagrams.contains(id))
      return SizedBox.square(dimension: 30, child: Icon(fallback, size: 22));
    return CustomPaint(
      size: const Size.square(30),
      painter: _Diagram(id, Theme.of(context).colorScheme),
    );
  }
}

class _Diagram extends CustomPainter {
  const _Diagram(this.id, this.colors);
  final String id;
  final ColorScheme colors;

  @override
  bool shouldRepaint(_Diagram old) => old.id != id || old.colors != colors;

  @override
  void paint(Canvas c, Size size) {
    final dark = colors.brightness == Brightness.dark;
    final b = dark ? const Color(0xff9bbaff) : const Color(0xff345ec6);
    final r = dark ? const Color(0xffffa385) : const Color(0xffbf501f);
    final f = colors.onSurface, s = colors.onSurfaceVariant;
    void line(Offset a, Offset b, Color q, [double ww = 1.65]) => c.drawLine(
      a,
      b,
      Paint()
        ..color = q
        ..strokeWidth = ww
        ..strokeCap = StrokeCap.round,
    );
    void dot(double x, double y, Color q, [double radius = 2.5]) =>
        c.drawCircle(Offset(x, y), radius, Paint()..color = q);
    void path(
      List<Offset> pts,
      Color q, [
      double ww = 1.7,
      bool fill = false,
    ]) => c.drawPath(
      Path()..addPolygon(pts, fill),
      Paint()
        ..color = q
        ..style = fill ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = ww
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    void oval(
      double x,
      double y,
      double u,
      double v,
      Color q, [
      double ww = 1.5,
    ]) => c.drawOval(
      Rect.fromCenter(center: Offset(x, y), width: u, height: v),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ww
        ..color = q,
    );

    Offset o(double x, double y) => Offset(x, y);
    void nodes(List<Offset> points, [double radius = 2.3]) {
      for (final point in points) dot(point.dx, point.dy, b, radius);
    }

    void shape(List<Offset> points) {
      path(points, b.withValues(alpha: .14), 1, true);
      path([...points, points.first], f);
      nodes(points);
    }

    void arrow(Offset a, Offset z, Color color) {
      line(a, z, color);
      final angle = (z - a).direction;
      for (final turn in [-.5, .5])
        line(z, z - Offset.fromDirection(angle + turn, 6), color);
    }

    void arc(double start, double sweep, Color color) {
      c.drawArc(
        const Rect.fromLTWH(4, 4, 22, 22),
        start,
        sweep,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7,
      );
    }

    final a = o(3, 23), z = o(27, 7), m = o(15, 15);
    switch (id) {
      case 'point':
        dot(11, 19, b, 4);
        path([o(16, 14), o(22, 5), o(23, 14)], f, 1.2);
        line(o(18, 11), o(22, 11), f, 1.2);
        break;
      case 'slider':
        for (int i = 0; i < 2; i++) {
          double y = 10 + i * 10;
          line(o(3, y), o(27, y), f);
          dot(10 + i * 10, y, i == 0 ? b : r, 3.4);
        }
        break;
      case 'intersectionPoint':
        line(o(3, 23), o(27, 6), f);
        line(o(5, 4), o(24, 26), b);
        dot(15, 15, r, 3);
        break;
      case 'extremum':
      case 'zero':
        line(o(2, 18), o(28, 18), s, 1);
        path([
          for (int i = 2; i <= 28; i++)
            o(i * 1.0, 6 + .115 * (i - 15) * (i - 15)),
        ], b);
        if (id == 'extremum') {
          dot(15, 6, r, 3);
        } else {
          dot(4.8, 18, r);
          dot(25.2, 18, r);
        }
        break;
      case 'bestFitLine':
        line(o(3, 25), o(27, 5), r);
        for (var a in [o(5, 19), o(11, 22), o(14, 12), o(20, 14), o(24, 4)])
          dot(a.dx, a.dy, b, 2);
        break;
      case 'prism':
      case 'tetrahedron':
      case 'volume':
      case 'pyramid':
      case 'cube':
        var pts = [o(3, 19), o(15, 25), o(27, 19), o(15, 13)];
        if (id == 'prism' || id == 'tetrahedron') pts.removeLast();
        bool cube = id != 'pyramid' && id != 'tetrahedron';
        var top = cube ? pts.map((e) => e - o(0, 10)).toList() : [o(15, 3)];
        for (int i = 0; i < pts.length; i++) {
          var q = [
            pts[i],
            pts[(i + 1) % pts.length],
            top[(i + 1) % top.length],
            top[i % top.length],
          ];
          path(q, b.withValues(alpha: .13), 1, true);
          path([...q, q.first], i < 2 ? f : b, 1.35);
        }
        if (id == 'volume') dot(15, 15, r, 4);
        for (var e in [...pts, ...top]) dot(e.dx, e.dy, r, 1.7);
        break;
      case 'sphereByRadius':
      case 'sphere':
      case 'intersectionCurve':
        dot(15, 15, b.withValues(alpha: .13), 12);
        oval(15, 15, 24, 24, b);
        oval(15, 15, 10, 24, b, 1);
        oval(15, 15, 24, 8, id == 'intersectionCurve' ? r : f, 1.4);
        if (id == 'sphereByRadius') line(m, o(27, 15), r);
        if (id == 'intersectionCurve') line(o(1, 15), o(29, 15), r);
        break;
      case 'plane':
        var q = [o(2, 17), o(11, 7), o(28, 12), o(19, 23)];
        path(q, b.withValues(alpha: .2), 1, true);
        path([...q, q.first], b);
        dot(8, 16, r);
        dot(13, 11, r);
        dot(21, 15, r);
        break;
      case 'unfoldNet':
        for (int i = 0; i < 6; i++) {
          var rect = Rect.fromLTWH(
            i < 4 ? 3 + i * 6 : 9,
            i < 4
                ? 12
                : i == 4
                ? 6
                : 18,
            6,
            6,
          );
          c.drawRect(
            rect,
            Paint()..color = i == 1 ? r : b.withValues(alpha: .15),
          );
          c.drawRect(
            rect,
            Paint()
              ..color = b
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
        }
        break;

      case 'midpoint':
      case 'attachDetachPoint':
      case 'pointOnObject':
      case 'segment':
      case 'line':
      case 'ray':
      case 'vector':
      case 'distance':
      case 'fixedLengthSegment':
        if (id == 'pointOnObject') oval(15, 15, 23, 23, b, 1);
        if (id == 'attachDetachPoint') line(m, o(11, 4), r);
        if (id == 'vector') {
          arrow(a, z, f);
        } else {
          line(a, z, f);
        }
        nodes([
          if (id == 'line') o(9, 19) else a,
          if (id == 'line' || id == 'ray') o(21, 11) else z,
        ]);
        if (['midpoint', 'pointOnObject', 'attachDetachPoint'].contains(id))
          dot(15, 15, r);
        if (id == 'distance' || id == 'fixedLengthSegment') {
          line(o(2, 18), o(23, 4), r);
          for (final p in [o(2, 18), o(23, 4)])
            line(p - o(1, 2), p + o(1, 2), r);
          if (id == 'fixedLengthSegment') line(o(13, 12), o(17, 18), r);
        }
      case 'complexPoint':
      case 'slope':
        path([o(5, 3), o(5, 24), o(27, 24)], f);
        path([o(5, 8), o(23, 8), o(23, 24)], b, 1);
        line(o(5, 24), o(23, 8), id == 'slope' ? r : b);
        dot(23, 8, r);
        if (id == 'slope') dot(5, 24, b);
      case 'perpendicularLine':
      case 'perpendicularBisector':
      case 'parallelLine':
      case 'angleBisector':
      case 'angle':
      case 'fixedAngle':
        line(o(2, 22), o(28, 22), f);
        if (id == 'parallelLine') {
          line(o(2, 9), o(28, 9), b);
          dot(17, 9, r);
        } else if (id.startsWith('perpendicular')) {
          line(o(15, 3), o(15, 27), b);
          path([o(15, 17), o(20, 17), o(20, 22)], r, 1);
          nodes(id == 'perpendicularLine' ? [o(15, 6)] : [o(4, 22), o(26, 22)]);
        } else {
          line(o(4, 22), o(17, 3), f);
          c.drawArc(
            const Rect.fromLTWH(-7, 11, 22, 22),
            -1,
            1,
            true,
            Paint()..color = r.withValues(alpha: .5),
          );
          if (id == 'angleBisector') line(o(4, 22), o(27, 10), b);
          if (id == 'fixedAngle') dot(17, 3, r);
          nodes([o(4, 22), o(26, 22)]);
        }
      case 'tangent':
      case 'tangentLine':
      case 'polarDiameter':
        oval(15, 17, 19, 19, b);
        final y = id == 'polarDiameter' ? 17.0 : 7.5;
        line(o(2, y), o(28, y), f);
        dot(15, y, r);
        if (id == 'polarDiameter') dot(15, 3, b);
      case 'locus':
      case 'polyline':
        final ps = [o(3, 21), o(9, 7), o(17, 20), o(27, 9)];
        if (id == 'polyline') {
          path(ps, f);
          nodes(ps);
        } else {
          for (int i = 0; i <= 12; i++)
            dot(3 + 2.0 * i, 15 + 8 * math.sin(i * .5), b, 1.4);
          dot(15, 16, r);
        }
      case 'equalVector':
      case 'translation':
        arrow(o(3, 16), o(19, 4), b);
        arrow(o(11, 26), o(27, 14), r);
        if (id == 'translation') line(o(3, 16), o(11, 26), f);
      case 'polygon':
      case 'regularPolygon':
      case 'vectorPolygon':
      case 'rigidPolygon':
      case 'area':
        if (id == 'regularPolygon') {
          shape([
            for (int i = 0; i < 6; i++)
              m + Offset.fromDirection(i * math.pi / 3, 12),
          ]);
        } else {
          shape([o(3, 20), o(11, 4), o(26, 11), o(22, 25)]);
          if (id == 'vectorPolygon') arrow(o(3, 20), o(22, 25), r);
          if (id == 'rigidPolygon') line(o(11, 4), o(22, 25), r);
          if (id == 'area')
            for (int i = 0; i < 3; i++)
              line(o(11 + i * 4, 11), o(9 + i * 4, 19), r);
        }
      case 'circle':
      case 'circleCenterPoint':
      case 'circleByRadius':
      case 'circleCenterRadius':
      case 'circleThreePoints':
      case 'circleAxisPoint':
      case 'circleCenterNormalRadius':
      case 'semicircle':
      case 'arc':
      case 'circumcircleArc':
      case 'circularSector':
      case 'circumcircleSector':
        final sector = id.endsWith('Sector');
        final partial = sector || id.toLowerCase().endsWith('arc');
        if (id == 'circleAxisPoint' || id == 'circleCenterNormalRadius') {
          oval(15, 17, 24, 11, b);
          arrow(o(15, 25), o(15, 2), f);
          if (id == 'circleCenterNormalRadius') line(o(15, 17), o(27, 17), r);
          dot(27, 17, r);
        } else if (id == 'semicircle') {
          arc(math.pi, math.pi, b);
          line(o(4, 15), o(26, 15), f);
          nodes([o(4, 15), o(26, 15)]);
        } else if (partial) {
          arc(-math.pi, math.pi * .75, b);
          if (sector) path([o(4, 15), m, o(23, 7)], f);
          nodes([o(4, 15), o(23, 7)]);
          dot(15, id.startsWith('circum') ? 4 : 15, r);
        } else {
          oval(15, 15, 22, 22, b);
          if (id == 'circleThreePoints') {
            nodes([o(4, 15), o(15, 4), o(26, 15)]);
          } else {
            dot(15, 15, r);
            line(m, o(26, 15), f);
            dot(26, 15, b);
            if (id.endsWith('Radius')) line(o(20, 12), o(20, 18), r);
            if (id == 'circleByRadius') line(o(4, 15), m, f);
          }
        }
      case 'ellipse':
      case 'conic':
      case 'parabola':
      case 'hyperbola':
        if (id == 'ellipse' || id == 'conic') {
          oval(15, 15, 25, 16, b);
          nodes(
            id == 'ellipse'
                ? [o(6, 15), o(24, 15)]
                : [o(3, 15), o(15, 7), o(27, 15), o(15, 23), o(6, 9)],
          );
        } else {
          for (final sign in id == 'parabola' ? [1] : [-1, 1]) {
            path([
              for (int i = -10; i <= 10; i++)
                id == 'parabola'
                    ? o(15.0 + i, 25 - .2 * i * i)
                    : o(15 + sign * (4 + .07 * i * i), 15.0 + i),
            ], b);
          }
          dot(15, 15, r);
        }
      case 'cone':
      case 'cylinder':
      case 'extrudeCone':
      case 'extrudePrism':
      case 'surfaceOfRevolution':
        final cone = id.toLowerCase().contains('cone');
        oval(15, 23, 22, 8, b);
        if (!cone) oval(15, 7, 22, 8, b);
        for (final x in [4.0, 26.0])
          line(o(x, 23), cone ? o(15, 3) : o(x, 7), f);
        if (id.startsWith('extrude')) arrow(o(15, 23), o(15, 7), r);
        if (id == 'surfaceOfRevolution') arc(-1, .9, r);
      case 'generalPlane':
      case 'parallelPlane':
      case 'perpendicularPlane':
      case 'reflectionInPlane':
        shape([o(2, 18), o(10, 10), o(28, 13), o(20, 21)]);
        if (id == 'generalPlane') {
          line(o(3, 16), o(25, 15), r);
        }
        if (id == 'parallelPlane')
          path([o(2, 10), o(10, 2), o(28, 5), o(20, 13), o(2, 10)], r);
        if (id == 'perpendicularPlane')
          path([o(9, 3), o(20, 6), o(20, 27), o(9, 24), o(9, 3)], r);
        if (id == 'reflectionInPlane') {
          dot(15, 4, r);
          dot(15, 26, r);
        }
      case 'centralSymmetry':
        line(a, z, f);
        dot(15, 15, f, 2);
        nodes([a]);
        dot(z.dx, z.dy, r);
      case 'axialSymmetry':
        line(o(15, 2), o(15, 28), f);
        shape([o(3, 20), o(10, 6), o(11, 23)]);
        path([o(27, 20), o(20, 6), o(19, 23), o(27, 20)], r);
      case 'rotation':
        arc(-math.pi, math.pi / 2, r);
        path([o(4, 15), m, o(15, 4)], f);
        dot(15, 15, f, 2);
        dot(4, 15, b);
        dot(15, 4, r);
      case 'dilation':
        path([o(3, 24), o(27, 24), o(27, 4), o(3, 24)], f);
        line(o(15, 24), o(15, 14), b);
        dot(3, 24, f, 2);
        dot(15, 14, b);
        dot(27, 4, r);
      case 'inversion':
        // Distances on the same ray multiply to the squared radius.
        oval(15, 15, 16, 16, f);
        const direction = Offset(.8, -.6);
        final inner = m + direction * 5;
        final outer = m + direction * (8 * 8 / 5);
        line(m, outer, f, 1);
        dot(15, 15, f, 1.6);
        dot(inner.dx, inner.dy, b, 2);
        dot(outer.dx, outer.dy, r);
    }
  }
}

const _diagrams = {
  'point',
  'slider',
  'intersectionPoint',
  'extremum',
  'zero',
  'bestFitLine',
  'prism',
  'tetrahedron',
  'volume',
  'pyramid',
  'cube',
  'sphereByRadius',
  'sphere',
  'intersectionCurve',
  'plane',
  'unfoldNet',
  'midpoint',
  'attachDetachPoint',
  'pointOnObject',
  'segment',
  'line',
  'ray',
  'vector',
  'distance',
  'fixedLengthSegment',
  'complexPoint',
  'slope',
  'perpendicularLine',
  'perpendicularBisector',
  'parallelLine',
  'angleBisector',
  'angle',
  'fixedAngle',
  'tangent',
  'tangentLine',
  'polarDiameter',
  'locus',
  'polyline',
  'equalVector',
  'translation',
  'polygon',
  'regularPolygon',
  'vectorPolygon',
  'rigidPolygon',
  'area',
  'circle',
  'circleCenterPoint',
  'circleByRadius',
  'circleCenterRadius',
  'circleThreePoints',
  'circleAxisPoint',
  'circleCenterNormalRadius',
  'semicircle',
  'arc',
  'circumcircleArc',
  'circularSector',
  'circumcircleSector',
  'ellipse',
  'conic',
  'parabola',
  'hyperbola',
  'cone',
  'cylinder',
  'extrudeCone',
  'extrudePrism',
  'surfaceOfRevolution',
  'generalPlane',
  'parallelPlane',
  'perpendicularPlane',
  'reflectionInPlane',
  'centralSymmetry',
  'axialSymmetry',
  'rotation',
  'dilation',
  'inversion',
};
