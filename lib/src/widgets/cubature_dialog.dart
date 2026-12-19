import 'package:flutter/material.dart';

import '../models/cubature.dart';

enum CubatureKind {
  planar('二重积分', 'xy'),
  volume('三重积分', 'xyz'),
  surface('参数曲面面积', 'uv');

  final String title;
  final String axes;
  const CubatureKind(this.title, this.axes);
}

class CubatureDialog extends StatefulWidget {
  final CubatureKind kind;
  final String Function(String) resolve;
  const CubatureDialog({super.key, required this.kind, required this.resolve});

  @override
  State<CubatureDialog> createState() => _CubatureDialogState();
}

class _CubatureDialogState extends State<CubatureDialog> {
  final fields = <String, String>{'f': '1', 'x': 'u', 'y': 'v', 'z': '0'};
  final lastLine = GlobalKey();
  CubatureResult? result;

  (double, double) bounds(String axis) => (
    double.tryParse(fields['${axis}Min'] ?? '0') ?? double.nan,
    double.tryParse(fields['${axis}Max'] ?? '1') ?? double.nan,
  );

  void calculate() {
    FocusScope.of(context).unfocus();
    setState(() {
      result = widget.kind == CubatureKind.surface
          ? estimateSurfaceArea(
              fields['x']!,
              fields['y']!,
              fields['z']!,
              u: bounds('u'),
              v: bounds('v'),
            )
          : calculateMultipleIntegral(
              fields['f']!,
              x: bounds('x'),
              y: bounds('y'),
              z: widget.kind == CubatureKind.volume ? bounds('z') : null,
              region: fields['region'] ?? '',
            );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final line = lastLine.currentContext;
      if (line != null) Scrollable.ensureVisible(line, alignment: 1);
    });
  }

  Widget field(String key, String label, {String initial = '', String? hint}) =>
      TextFormField(
        initialValue: fields[key] ?? initial,
        autocorrect: false,
        decoration: InputDecoration(labelText: label, hintText: hint),
        onChanged: (text) => setState(() {
          fields[key] = text;
          result = null;
        }),
      );

  @override
  Widget build(BuildContext context) {
    final resolve = widget.resolve;
    final axes = widget.kind.axes.split('');
    final surface = widget.kind == CubatureKind.surface;
    return AlertDialog(
      title: Text(resolve(widget.kind.title)),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (surface)
              for (final axis in ['x', 'y', 'z']) field(axis, '$axis(u,v)')
            else ...[
              field('f', 'f(${axes.join(',')})'),
              field('region', resolve('区域不等式（可选）'), hint: 'x^2+y^2 <= 1'),
            ],
            for (final axis in axes)
              Row(
                children: [
                  Expanded(
                    child: field(
                      '${axis}Min',
                      '$axis ${resolve("下限")}',
                      initial: '0',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: field(
                      '${axis}Max',
                      '$axis ${resolve("上限")}',
                      initial: '1',
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            Text(
              resolve(
                surface ? '按闭参数区间计算，重叠部分重复计入。' : '在闭区间内取交集。使用不等式时，无法确认边界是否完整。',
              ),
            ),
            Text(resolve('有限采样可能遗漏间断或奇点。')),
            if (result case final r?) ...[
              const Divider(),
              Text(
                resolve(switch (r.status) {
                  CubatureStatus.converged => '数值已收敛',
                  CubatureStatus.didNotConverge => '未收敛',
                  CubatureStatus.invalidDomain => '无效定义域、表达式或采样值',
                  CubatureStatus.uncertain => '无法确认边界、连续性或数值精度',
                }),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (r.value case final value?)
                Text('${resolve("估计值")} ≈ ${value.toStringAsPrecision(9)}')
              else
                Text(resolve('未提供数值估计。')),
              Text(
                '${resolve("网格误差估计")} ≈ ${r.estimatedAbsoluteError.isFinite ? r.estimatedAbsoluteError.toStringAsPrecision(3) : "—"}',
              ),
              Text('${resolve("采样数")} ${r.sampleCount}', key: lastLine),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(resolve('关闭')),
        ),
        FilledButton(onPressed: calculate, child: Text(resolve('计算'))),
      ],
    );
  }
}
