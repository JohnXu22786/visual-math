import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/math_3d_object.dart';
import '../models/math_expression_3d.dart';

class ImplicitSurfaceDialog extends StatefulWidget {
  const ImplicitSurfaceDialog({
    super.key,
    required this.label,
    this.errorBuilder,
    this.intersection = false,
  });
  final bool intersection;
  final String Function(String) label;
  final Widget Function(BuildContext, String)? errorBuilder;

  @override
  State<ImplicitSurfaceDialog> createState() => _ImplicitSurfaceDialogState();
}

class _ImplicitSurfaceDialogState extends State<ImplicitSurfaceDialog> {
  final _values = [
    'x^2+y^2+z^2=1',
    '-2',
    '2',
    '-2',
    '2',
    '-2',
    '2',
    '16',
    '1e-5',
    'z=0',
  ];
  final _scroll = ScrollController();
  ImplicitSurface? _result;
  SurfaceIntersection? _cut;
  String? _error;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _calculate() {
    double number(int index) => double.tryParse(_values[index]) ?? double.nan;
    FocusScope.of(context).unfocus();
    setState(() {
      try {
        if (widget.intersection) {
          _cut = SurfaceIntersection.sample(
            _values.first,
            _values[9],
            minimum: Point3D(number(1), number(3), number(5)),
            maximum: Point3D(number(2), number(4), number(6)),
            resolution: int.tryParse(_values[7]) ?? 0,
          );
          return;
        }
        _result = ImplicitSurface.sample(
          _values.first,
          minimum: Point3D(number(1), number(3), number(5)),
          maximum: Point3D(number(2), number(4), number(6)),
          resolution: int.tryParse(_values[7]) ?? 0,
          tolerance: number(8),
        );
      } on FormatException catch (error) {
        _error = error.message;
      }
    });
    _scroll.jumpTo(0);
  }

  Widget _field(int i, String label) => TextFormField(
    key: ValueKey(i),
    initialValue: _values[i],
    decoration: InputDecoration(labelText: label),
    onChanged: (text) {
      _values[i] = text;
      if (_result != null || _cut != null || _error != null)
        setState(() {
          _result = null;
          _cut = null;
          _error = null;
        });
    },
  );

  String _locations(List<Point3D> points) => points.take(3).join(' · ');

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final result = _result;
    final cut = _cut;
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(label(widget.intersection ? '截面与交线' : '隐式曲面')),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          controller: _scroll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error case final error?)
                widget.errorBuilder?.call(context, label(error)) ??
                    Text(label(error), style: TextStyle(color: colors.error)),
              if (result != null) ...[
                Text(
                  '${result.resolution}³ · ${label('三角形')} ${result.mesh.indices.length ~/ 3}',
                ),
                Text(
                  result.maxResidual == null
                      ? label('采样未确认曲面。')
                      : '${label('已收敛顶点的最大残差')} ${result.maxResidual!.toStringAsExponential(2)}',
                ),
                Text(
                  '${label('未覆盖或部分覆盖的网格')}\n'
                  '${label('非有限值或精度不足')} ${result.invalidCells} · '
                  '${label('未收敛')} ${result.failedCells} · '
                  '${label('退化')} ${result.flatCells}',
                ),
                if (result.incompleteCenters.isNotEmpty)
                  Text(
                    '${label('网格中心示例')} ${_locations(result.incompleteCenters)}',
                  ),
                if (result.riskCenters.isNotEmpty)
                  Text(
                    '${label('分辨率风险网格')} ${result.riskCenters.length} · '
                    '${label('网格中心示例')} ${_locations(result.riskCenters)}',
                  ),
              ],
              if (cut != null) ...[
                Text(
                  '${cut.resolution}³ · ${label('采样分支')} ${cut.branches.length}',
                ),
                if (cut.invalid) Text(label('无效定义域或无法验证连续性')),
                if (cut.failed) Text(label('部分采样未收敛')),
                if (cut.degenerate) Text(label('疑似退化、相切或转角过大')),
                if (cut.maxResidual case final residual?) ...[
                  Text(
                    '${label('已收敛顶点的最大残差')} max(|F|, |G|) = ${residual.toStringAsExponential(2)}',
                  ),
                  Text(label('二维投影（非平面交线可能重叠）')),
                  CustomPaint(
                    size: const Size(double.infinity, 160),
                    painter: _SectionPainter(cut, colors.primary),
                  ),
                ] else
                  Text(label('采样未确认交线，可能漏采或退化。')),
              ],
              if (widget.intersection)
                Text(label('输入曲面等式或等值线，如 z=x^2+y^2 与 z=1。也可输入任意截平面或第二曲面。')),
              _field(0, 'F(x,y,z) = 0'),
              if (widget.intersection) _field(9, 'G(x,y,z) = 0'),
              for (var i = 0; i < 3; i++)
                Row(
                  children: [
                    Expanded(child: _field(2 * i + 1, '${'xyz'[i]} min')),
                    const SizedBox(width: 12),
                    Expanded(child: _field(2 * i + 2, '${'xyz'[i]} max')),
                  ],
                ),
              _field(7, label('每轴网格数 (4–32)')),
              if (!widget.intersection) _field(8, label('顶点容差 |F|')),
              const SizedBox(height: 12),
              Text(label('闭盒内的数值重建。高曲率、薄层、切触和奇异处可能漏采或误连，不能保证拓扑完整。')),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(label('取消')),
        ),
        if (cut != null && cut.branches.isNotEmpty)
          FilledButton(
            onPressed: () {
              final points = <Point3D>[], starts = <int>[];
              for (final branch in cut.branches) {
                if (points.isNotEmpty) starts.add(points.length);
                points.addAll(branch);
              }
              Navigator.pop(
                context,
                Object3D.curve(
                  points: points,
                  curveStarts: starts,
                  label: '${_values.first.trim()} ∩ ${_values[9].trim()}',
                  color: colors.primary.toARGB32(),
                ),
              );
            },
            child: Text(label('添加到 3D')),
          )
        else if (result != null && result.mesh.indices.isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              Object3D.surface(
                vertices: result.mesh.vertices,
                indices: result.mesh.indices,
                color: colors.primary.toARGB32(),
                opacity: 0.85,
                label: _values.first.trim(),
              ),
            ),
            child: Text(label('添加')),
          )
        else
          FilledButton(onPressed: _calculate, child: Text(label('计算'))),
      ],
    );
  }
}

// Use an orthonormal frame spanning the sampled section so even a vertical
// plane is seen face on. Project spatial intersections onto the same frame.
class _SectionPainter extends CustomPainter {
  final SurfaceIntersection cut;
  final Color color;
  _SectionPainter(this.cut, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final points = cut.branches.expand((b) => b);
    final origin = points.first;
    Vector3D longest(Iterable<Vector3D> vectors) =>
        vectors.reduce((a, b) => a.magnitude > b.magnitude ? a : b);
    final u = longest(points.map((p) => p - origin)).normalized();
    final normal = longest(points.map((p) => u.cross(p - origin)));
    final v = normal.normalized().cross(u);
    Offset project(Point3D p) => Offset(u.dot(p - origin), v.dot(p - origin));
    var bounds = Rect.zero;
    for (final p in points) {
      bounds = bounds.expandToInclude(Rect.fromPoints(project(p), project(p)));
    }
    final scale =
        0.9 * math.min(size.width / bounds.width, size.height / bounds.height);
    if (!scale.isFinite) return;
    Offset screen(Point3D p) {
      final delta = (project(p) - bounds.center) * scale;
      return size.center(Offset.zero) + Offset(delta.dx, -delta.dy);
    }

    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final branch in cut.branches) {
      canvas.drawPath(
        Path()..addPolygon(branch.map(screen).toList(), false),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SectionPainter oldDelegate) =>
      oldDelegate.cut != cut || oldDelegate.color != color;
}
