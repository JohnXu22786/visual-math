import 'package:flutter/material.dart';

import '../models/math_expression.dart';

/// Measurements for the formula and parameter interval selected in 2D.
class CurveGeometryDialog extends StatefulWidget {
  final MathExpression curve;
  final double start, end;
  final bool includeStart, includeEnd;
  final String Function(String) resolve;

  const CurveGeometryDialog({
    super.key,
    required this.curve,
    required this.start,
    required this.end,
    required this.includeStart,
    required this.includeEnd,
    required this.resolve,
  });

  @override
  State<CurveGeometryDialog> createState() => _CurveGeometryDialogState();
}

class _CurveGeometryDialogState extends State<CurveGeometryDialog> {
  late String input = (widget.start / 2 + widget.end / 2).toString();
  CurveGeometry? result;

  @override
  Widget build(BuildContext context) {
    final label = widget.resolve;
    final curve = widget.curve;
    final valid =
        curve.isValid &&
        widget.start.isFinite &&
        widget.end.isFinite &&
        widget.start < widget.end;
    return AlertDialog(
      scrollable: true,
      title: Text(label('参数曲线几何')),
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(curve.rawExpression),
            if (curve.parameterValues.isNotEmpty)
              Text(
                curve.parameterValues.entries
                    .map((e) => '${e.key} = ${e.value}')
                    .join(', '),
              ),
            if (!valid)
              Text(label('请检查参数曲线和定义域。'))
            else ...[
              Text(
                't ∈ ${widget.includeStart ? "[" : "("}${widget.start}, ${widget.end}${widget.includeEnd ? "]" : ")"}',
              ),
              if (!widget.includeStart || !widget.includeEnd)
                Text(label('不估计开放端点的极限，仅计算区间内的局部几何量。')),
              TextFormField(
                initialValue: input,
                decoration: InputDecoration(labelText: label('参数 t')),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                onChanged: (text) => setState(() {
                  input = text;
                  result = null;
                }),
              ),
              if (result case final g?) ..._results(g),
              const SizedBox(height: 12),
              Text(label('首尾距离不超过弧长的 2×10⁻¹⁵ 时按数值闭合处理。')),
              Text(label('u 为坐标单位。逆时针有向面积为正，反向遍历变号。')),
              Text(label('有限采样可能遗漏间断点。误差根据细化差异估计，局部结果还考虑舍入误差。')),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(label('关闭')),
        ),
        if (valid)
          FilledButton(
            onPressed: () {
              FocusScope.of(context).unfocus();
              setState(
                () => result = analyzeCurve(
                  curve,
                  start: widget.start,
                  end: widget.end,
                  includeStart: widget.includeStart,
                  includeEnd: widget.includeEnd,
                  t: double.tryParse(input) ?? double.nan,
                ),
              );
            },
            child: Text(label('计算')),
          ),
      ],
    );
  }

  Iterable<Widget> _results(CurveGeometry g) sync* {
    final label = widget.resolve;
    String status(CurveStatus status) => label(switch (status) {
      CurveStatus.converged => '已收敛',
      CurveStatus.invalid => '无效定义域',
      CurveStatus.uncertain => '无法确认',
      CurveStatus.didNotConverge => '未收敛',
      CurveStatus.notClosed => '曲线未闭合',
      CurveStatus.stationary => '速度接近零，可能为尖点',
      CurveStatus.unstable => '导数不稳定',
    });
    String number(double value) => value.toStringAsPrecision(12);
    String vector((double, double) v) => '(${number(v.$1)}, ${number(v.$2)})';
    Widget estimate(
      String name,
      CurveStatus state,
      double? value,
      double? error,
      String unit,
    ) => Text(
      '${label(name)} · ${status(state)}'
      '${value == null ? "" : "\n≈ ${value.toStringAsPrecision(12)} ± ${number(error!)} $unit"}',
    );
    yield const Divider();
    yield estimate('弧长', g.lengthStatus, g.length, g.lengthError, 'u');
    yield estimate('有向面积', g.areaStatus, g.signedArea, g.areaError, 'u²');
    yield const Divider();
    yield Text('t = $input');
    yield estimate('曲率', g.localStatus, g.curvature, g.curvatureError, 'u⁻¹');
    if (g.tangent != null) {
      yield Text(
        '${label("单位切向量")} ≈ ${vector(g.tangent!)} ± ${number(g.vectorError!)}',
      );
      yield Text(
        '${label("左单位法向量")} ≈ ${vector(g.normal!)} ± ${number(g.vectorError!)}',
      );
    }
  }
}
