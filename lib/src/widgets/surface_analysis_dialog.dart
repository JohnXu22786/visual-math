import 'package:flutter/material.dart';

import '../models/math_3d_object.dart';
import '../models/math_expression_3d.dart';

class SurfaceAnalysisDialog extends StatefulWidget {
  const SurfaceAnalysisDialog({
    super.key,
    required this.label,
    this.errorBuilder,
  });
  final String Function(String) label;
  final Widget Function(BuildContext, String)? errorBuilder;

  @override
  State<SurfaceAnalysisDialog> createState() => _SurfaceAnalysisDialogState();
}

class _SurfaceAnalysisDialogState extends State<SurfaceAnalysisDialog> {
  final _scroll = ScrollController();
  final _fields = {
    'f': 'x^2-y^2',
    'params': '',
    'x': '0',
    'y': '0',
    'z': '1',
    'dx': '1',
    'dy': '0',
    'h': '0.0005',
    for (final axis in ['x', 'y', 'z']) ...{
      '$axis min': '-2',
      '$axis max': '2',
    },
  };
  bool _implicit = false, _closed = true;
  String? _error;
  Object3D? _overlay;
  final _lines = <String>[];

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _clear() {
    _lines.clear();
    _overlay = null;
    _error = null;
  }

  double _number(String name) => double.tryParse(_fields[name]!) ?? double.nan;
  String _fmt(double v) => v.toStringAsPrecision(7);

  Map<String, double> _parameters() {
    final params = <String, double>{};
    final text = _fields['params']!.trim();
    if (text.isEmpty) return params;
    for (final entry in text.split(',')) {
      final parts = entry.split('=');
      final name = parts.first.trim();
      if (parts.length != 2 || params.containsKey(name))
        throw const FormatException('请输入有限参数值，例如 a=2,b=3。');
      params[name] = double.tryParse(parts.last) ?? double.nan;
    }
    return params;
  }

  void _calculate() {
    FocusScope.of(context).unfocus();
    setState(() {
      _clear();
      try {
        final field = SurfaceAnalysis(
          _fields['f']!,
          implicit: _implicit,
          includeBoundary: _closed,
          parameters: _parameters(),
          step: _number('h'),
          dx: _number('dx'),
          dy: _number('dy'),
          minimum: Point3D(
            _number('x min'),
            _number('y min'),
            _number('z min'),
          ),
          maximum: Point3D(
            _number('x max'),
            _number('y max'),
            _number('z max'),
          ),
        );
        _describe(field.at(_number('x'), _number('y'), _number('z')));
        if (!_implicit) {
          final result = field.search();
          final label = widget.label;
          _lines.add(label('内部临界点候选 · 7×7 个起点，每点最多 12 次牛顿迭代，可能漏检或合并邻近点。'));
          _lines.add(
            '${label('无效定义域')} ${result.invalid} · ${label('未收敛')} ${result.failed}',
          );
          if (result.points.isEmpty) _lines.add(label('本次搜索未确认临界点。'));
          for (final local in result.points) {
            final name = switch (local.kind!) {
              SurfaceCriticalKind.minimum => '局部极小候选',
              SurfaceCriticalKind.maximum => '局部极大候选',
              SurfaceCriticalKind.saddle => '鞍点候选',
              SurfaceCriticalKind.uncertain => '候选，Hessian 无法判定',
            };
            _lines.add(
              '${label(name)} ${local.point}\nh = ${_fmt(local.step)} · |∇f| = ${_fmt(local.gradient!.magnitude)}',
            );
          }
        }
      } on FormatException catch (e) {
        _error = e.message;
      }
    });
    _scroll.jumpTo(0);
  }

  void _describe(SurfaceEstimate local) {
    final label = widget.label;
    final p = local.point;
    _lines.add(
      label(switch (local.status) {
        SurfaceStatus.estimated => '局部采样估计稳定，有限采样不能证明可微。',
        SurfaceStatus.undefined => '无效定义域或坐标',
        SurfaceStatus.unstable => '差分不稳定，无法确认',
        SurfaceStatus.offSurface => '点未通过曲面残差检查',
        SurfaceStatus.singular => '疑似奇点，无法确认法向量',
      }),
    );
    if (local.status == SurfaceStatus.undefined || !p.z.isFinite) return;
    _lines.add('P = $p · h = ${_fmt(local.step)}');
    if (local.residual case final r?) _lines.add('|F| = ${_fmt(r)}');
    if (local.oneSided) _lines.add(label('闭边界使用向内单侧差分。'));
    if (local.error case final e?)
      _lines.add('${label('斜率误差估计')} ≈ ${_fmt(e)}');
    final normal = local.normal;
    if (normal == null) return;
    final color = Theme.of(context).colorScheme.primary.toARGB32();
    if (_implicit) {
      _lines.add(
        '${label('法向量')} ∇F ≈ (${_fmt(normal.x)}, ${_fmt(normal.y)}, ${_fmt(normal.z)})',
      );
      _overlay = Object3D.line(
        p,
        p + normal.normalized(),
        lineKind: Line3DKind.ray,
        color: color,
      );
    } else {
      final g = local.gradient!;
      final u = local.directional;
      _lines.add('∇f = (∂x f, ∂y f) ≈ (${_fmt(g.x)}, ${_fmt(g.y)})');
      _lines.add(u == null ? label('方向无效') : '${label('单位方向导数')} ≈ ${_fmt(u)}');
      _lines.add(
        '${label('切平面')} z ≈ ${p.z} + (${g.x})(x − (${p.x})) + (${g.y})(y − (${p.y}))',
      );
      final d = normal.dot(p.toVector());
      if (d.isFinite)
        _overlay = Object3D.plane(
          a: normal.x,
          b: normal.y,
          c: 1,
          d: d,
          color: color,
        );
    }
  }

  Widget _field(String name, [String? title]) => TextFormField(
    key: ValueKey(name),
    initialValue: _fields[name],
    decoration: InputDecoration(labelText: title ?? name),
    onChanged: (text) {
      _fields[name] = text;
      if (_lines.isNotEmpty || _error != null) setState(_clear);
    },
  );

  Widget _pair(String a, String b) => Row(
    children: [
      Expanded(child: _field(a)),
      const SizedBox(width: 12),
      Expanded(child: _field(b)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    return AlertDialog(
      title: Text(label('曲面微分')),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          controller: _scroll,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_error case final message?)
                widget.errorBuilder?.call(context, label(message)) ??
                    Text(
                      label(message),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
              for (final line in _lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(line),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(label('隐式曲面')),
                value: _implicit,
                onChanged: (value) => setState(() {
                  _implicit = value;
                  _clear();
                }),
              ),
              _field('f', _implicit ? 'F(x,y,z) = 0' : 'z = f(x,y)'),
              _field('params', label('参数，例如 a=2,b=3')),
              _pair('x', 'y'),
              if (_implicit) _field('z') else _pair('dx', 'dy'),
              _field('h', label('差分步长 h')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(label('包含边界')),
                value: _closed,
                onChanged: (value) => setState(() {
                  _closed = value;
                  _clear();
                }),
              ),
              _pair('x min', 'x max'),
              _pair('y min', 'y max'),
              if (_implicit) _pair('z min', 'z max'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(label('关闭')),
        ),
        if (_overlay != null)
          FilledButton(
            onPressed: () => Navigator.pop(context, _overlay),
            child: Text(label('添加')),
          )
        else
          FilledButton(onPressed: _calculate, child: Text(label('计算'))),
      ],
    );
  }
}
