import 'package:flutter/material.dart';

import '../models/math_3d_object.dart';
import '../models/math_expression_3d.dart';

class ImplicitSurfaceDialog extends StatefulWidget {
  const ImplicitSurfaceDialog({
    super.key,
    required this.label,
    this.errorBuilder,
  });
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
  ];
  final _scroll = ScrollController();
  ImplicitSurface? _result;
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
      if (_result != null || _error != null)
        setState(() {
          _result = null;
          _error = null;
        });
    },
  );

  String _locations(List<Point3D> points) => points.take(3).join(' · ');

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final result = _result;
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(label('隐式曲面')),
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
              _field(0, 'F(x,y,z) = 0'),
              for (var i = 0; i < 3; i++)
                Row(
                  children: [
                    Expanded(child: _field(2 * i + 1, '${'xyz'[i]} min')),
                    const SizedBox(width: 12),
                    Expanded(child: _field(2 * i + 2, '${'xyz'[i]} max')),
                  ],
                ),
              _field(7, label('每轴网格数 (4–32)')),
              _field(8, label('顶点容差 |F|')),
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
        if (result != null && result.mesh.indices.isNotEmpty)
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
