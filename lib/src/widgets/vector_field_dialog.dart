import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/math_3d_object.dart';
import '../models/vector_field.dart';
import '../models/ode_trace.dart';

class VectorFieldDialog extends StatefulWidget {
  final bool spatial;
  final String Function(String) resolve;
  const VectorFieldDialog({
    super.key,
    required this.spatial,
    required this.resolve,
  });

  @override
  State<VectorFieldDialog> createState() => _VectorFieldDialogState();
}

class _VectorFieldDialogState extends State<VectorFieldDialog> {
  late final components = ['-y', 'x', if (widget.spatial) 'z'];
  late int count = widget.spatial ? 5 : 9;
  double radius = 2, scale = .7, angle = .6;
  bool normalize = true;
  FieldGrid? grid;
  late VectorField field;
  Point3D probe = Point3D.origin;
  String? error;

  @override
  void initState() {
    super.initState();
    _sample();
  }

  void _sample() {
    error = null;
    probe = Point3D.origin;
    try {
      field = VectorField(components);
      grid = field.sample(radius: radius, count: count);
    } on FormatException {
      grid = null;
      error = widget.resolve('分量表达式无效，请用 * 表示乘法。');
    }
  }

  String _number(double v) => v == 0 ? '0' : v.toStringAsPrecision(6);
  String _tuple(Vector3D v) =>
      '(${[v.x, v.y, if (widget.spatial) v.z].map(_number).join(', ')})';

  @override
  Widget build(BuildContext context) {
    final t = widget.resolve;
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(12),
      title: Text('${components.length}D · ${t("向量场")}'),
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.spatial ? 'V(x, y, z)' : 'V(x, y)'),
            for (var i = 0; i < components.length; i++)
              TextFormField(
                initialValue: components[i],
                decoration: InputDecoration(labelText: 'V${"xyz"[i]}'),
                onChanged: (s) => setState(() {
                  components[i] = s;
                  grid = null;
                  error = null;
                }),
              ),
            if (error != null) Text(error!, style: TextStyle(color: cs.error)),
            if (grid case final result?) ...[
              AspectRatio(
                aspectRatio: 1,
                child: Builder(
                  builder: (context) {
                    final painter = VectorFieldPainter(
                      result,
                      cs,
                      probe,
                      scale,
                      normalize,
                      radius,
                      count,
                      widget.spatial ? angle : null,
                    );
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      key: const ValueKey("vector-field-plot"),
                      onTapUp: (details) => setState(
                        () => probe = painter.nearest(
                          context.size!,
                          details.localPosition,
                        ),
                      ),
                      child: CustomPaint(painter: painter),
                    );
                  },
                ),
              ),
              Text(t('点按格点查看原始向量。圆点表示零向量，叉号表示无效值。')),
              if (widget.spatial) ...[
                Text(t('水平旋转')),
                Slider(
                  value: angle,
                  min: 0,
                  max: 2 * math.pi,
                  onChanged: (v) => setState(() => angle = v),
                ),
              ],
              ..._analysis(result, cs),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t('仅归一化箭头（不改变数值）')),
              value: normalize,
              onChanged: (v) => setState(() => normalize = v),
            ),
            Text('${t("箭头长度（格距倍数）")} ${scale.toStringAsFixed(2)}'),
            Slider(
              value: scale,
              min: .2,
              max: 1.2,
              divisions: 20,
              onChanged: (v) => setState(() => scale = v),
            ),
            if (!normalize) Text(t('最长箭头对应最大模长，其余按模长比例绘制。')),
            Text('${t("每轴格点数")} $count'),
            Slider(
              value: count.toDouble(),
              min: 3,
              max: widget.spatial ? 9 : 15,
              divisions: widget.spatial ? 3 : 6,
              onChanged: (v) => setState(() {
                count = v.round();
                if (grid != null) _sample();
              }),
            ),
            Text('${t("各轴采样与搜索范围")} [−$radius, $radius]'),
            Slider(
              value: radius,
              min: .5,
              max: 10,
              divisions: 19,
              onChanged: (v) => setState(() {
                radius = v;
                if (grid != null) _sample();
              }),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t('关闭')),
        ),
        FilledButton(
          onPressed: () {
            FocusScope.of(context).unfocus();
            setState(_sample);
          },
          child: Text(t('绘制与分析')),
        ),
      ],
    );
  }

  Iterable<Widget> _analysis(FieldGrid result, ColorScheme cs) sync* {
    final t = widget.resolve;
    final sample = field.evaluate(probe);
    final v = sample.value;
    final domainErrors = result.invalid - result.uncertain;
    final d = field.derivatives(probe);
    yield Text(
      'V${_tuple(probe.toVector())} = ${v == null ? t(sample.uncertain ? "数值无法确认" : "定义域无效") : _tuple(v)}',
    );
    if (v != null) yield Text('|V| = ${_number(v.magnitude)}');
    yield Text(
      d == null
          ? t('散度与旋度无法确认')
          : '${t("散度")} ≈ ${_number(d.divergence)}   ${t("旋度")} ≈ ${widget.spatial ? _tuple(d.curl) : _number(d.curl.z)}',
    );
    yield Text(t('局部差分估计，仅适用于光滑区域。浮点舍入可能影响向量、导数和残差。'));
    if (domainErrors > 0)
      yield Text(
        '${t("无效采样（定义域）")} $domainErrors/${result.samples.length}',
        style: TextStyle(color: cs.error),
      );
    if (result.uncertain > 0)
      yield Text(
        '${t("精度不足或数值溢出")} ${result.uncertain}/${result.samples.length}',
        style: TextStyle(color: cs.error),
      );
    if (result.largeSpread)
      yield Text(
        t('非零模长相差超过 100 倍，短箭头可能不可见。'),
        style: TextStyle(color: cs.error),
      );
    yield const Divider();
    yield Text(
      '${t("平衡点候选")} [−$radius, $radius]${widget.spatial ? "³" : "²"}',
    );
    yield Text(t('有限格点及局部迭代，可能遗漏解或奇点。最多列出 6 个候选。'));
    if (result.invalid == result.samples.length) {
      yield Text(t('没有可靠采样，无法确认平衡点'));
    } else if (result.roots.isEmpty) {
      yield Text(t('局部迭代未收敛，无法确认平衡点。'));
    } else {
      yield Text(t('采样值为零或迭代已收敛，数值结果未经严格证明。'));
      for (final root in result.roots.take(6)) {
        yield Text(
          '${widget.spatial ? root.point : '(${root.point.x}, ${root.point.y})'}   ${t("残差")} ${_number(root.value!.magnitude)}',
        );
      }
    }
  }
}

class VectorFieldPainter extends CustomPainter {
  final FieldGrid grid;
  final ColorScheme colors;
  final Point3D probe;
  final double scale, radius;
  final bool normalize;
  final int count;
  final double? angle;
  final List<OdeTrace> tracks;
  VectorFieldPainter(
    this.grid,
    this.colors,
    this.probe,
    this.scale,
    this.normalize,
    this.radius,
    this.count,
    this.angle, {
    this.tracks = const [],
  });

  Offset _project(Vector3D v) {
    if (angle == null) return Offset(v.x, -v.y);
    final c = math.cos(angle!), s = math.sin(angle!);
    return Offset(
      c * v.x - s * v.y,
      -.5 * (s * v.x + c * v.y) - math.sqrt(.75) * v.z,
    );
  }

  double _unit(Size size) =>
      size.width *
      .47 /
      (radius *
          math.max(
            1.25,
            (angle == null ? 1 : math.sqrt(3)) + 2 * scale / (count - 1),
          ));
  Offset _position(Size size, Point3D p) =>
      size.center(Offset.zero) + _project(p.toVector()) * _unit(size);

  Point3D nearest(Size size, Offset tap) {
    double distance(FieldSample s) =>
        (_position(size, s.point) - tap).distanceSquared;
    return grid.samples
        .reduce((a, b) => distance(a) < distance(b) ? a : b)
        .point;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final paint = Paint()..color = colors.outlineVariant;
    for (final axis in [
      Vector3D.unitX,
      Vector3D.unitY,
      if (angle != null) Vector3D.unitZ,
    ]) {
      final line = _project(axis) * (_unit(size) * radius * 1.18);
      canvas.drawLine(center - line, center + line, paint);
      final label = TextPainter(
        text: TextSpan(
          text: axis == Vector3D.unitX
              ? 'x'
              : axis == Vector3D.unitY
              ? 'y'
              : 'z',
          style: TextStyle(color: colors.onSurface),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(
        canvas,
        center + line - Offset(label.width / 2, label.height / 2),
      );
      label.dispose();
    }
    final length = _unit(size) * 2 * radius / (count - 1) * scale;
    final max = grid.samples.fold(
      0.0,
      (m, s) => math.max(m, s.value?.magnitude ?? 0),
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final sample in grid.samples) {
      final start = _position(size, sample.point);
      final v = sample.value;
      paint
        ..strokeWidth = 1.4
        ..color = colors.primary;
      if (v == null) {
        paint.color = colors.error;
        for (final dx in [-3.0, 3.0]) {
          final cross = Offset(dx, 3);
          canvas.drawLine(start - cross, start + cross, paint);
        }
      } else if (v == Vector3D.zero) {
        canvas.drawCircle(start, 3, paint);
      } else {
        final arrow =
            _project(v.normalized()) *
            (length * (normalize ? 1 : v.magnitude / max));
        final end = start + arrow;
        canvas.drawLine(start, end, paint);
        final head = arrow * math.min(.4, 5 / arrow.distance);
        final side = Offset(-head.dy, head.dx) * .55;
        canvas.drawLine(end, end - head + side, paint);
        canvas.drawLine(end, end - head - side, paint);
      }
    }
    for (var i = 0; i < tracks.length; i++) {
      final points = tracks[i].samples;
      paint
        ..style = PaintingStyle.stroke
        ..color = [colors.tertiary, colors.secondary, colors.onSurface][i % 3]
        ..strokeWidth = 2;
      final path = Path();
      for (var j = 0; j < points.length; j++) {
        final position = _position(size, points[j].point);
        if (j == 0) {
          path.moveTo(position.dx, position.dy);
          canvas.drawCircle(position, 3, paint);
        } else {
          path.lineTo(position.dx, position.dy);
        }
      }
      canvas.drawPath(path, paint);
    }
    if (tracks.isEmpty)
      canvas.drawCircle(
        _position(size, probe),
        6,
        paint
          ..style = PaintingStyle.stroke
          ..color = colors.tertiary
          ..strokeWidth = 2,
      );
    canvas.restore();
  }

  @override
  bool shouldRepaint(VectorFieldPainter old) => true;
}
