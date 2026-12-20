import 'package:flutter/material.dart';

import '../models/formula_entry.dart';
import '../models/interval_analysis.dart';

/// Finite interval analysis on the selected 2D plot and its current bindings.
class IntervalAnalysisDialog extends StatefulWidget {
  final FormulaEntry formula;
  final String Function(String) resolve;

  const IntervalAnalysisDialog({
    super.key,
    required this.formula,
    required this.resolve,
  });

  @override
  State<IntervalAnalysisDialog> createState() => _IntervalAnalysisDialogState();
}

class _IntervalAnalysisDialogState extends State<IntervalAnalysisDialog> {
  String lower = '-10', upper = '10';
  IntervalAnalysis? result;

  @override
  Widget build(BuildContext context) {
    final resolve = widget.resolve;
    final entry = widget.formula;
    Widget bound(String label, String initial, ValueChanged<String> update) =>
        TextFormField(
          initialValue: initial,
          decoration: InputDecoration(labelText: resolve(label)),
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          onChanged: (text) => setState(() {
            update(text);
            result = null;
          }),
        );
    return AlertDialog(
      scrollable: true,
      title: Text(resolve('区间性质')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(entry.rawExpression),
            if (entry.parameterValues.isNotEmpty)
              Text(
                entry.parameterValues.entries
                    .map((e) => '${e.key} = ${e.value}')
                    .join(', '),
              ),
            bound('分析下界', lower, (text) => lower = text),
            bound('分析上界', upper, (text) => upper = text),
            const SizedBox(height: 12),
            Text(resolve('仅分析指定范围与定义域的交集。有限采样可能遗漏零点、间断或变号。')),
            if (result case final scan?) ..._results(scan),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(resolve('关闭')),
        ),
        FilledButton(
          onPressed: () => setState(
            () => result = analyzeIntervals(
              entry,
              double.tryParse(lower) ?? double.nan,
              double.tryParse(upper) ?? double.nan,
            ),
          ),
          child: Text(resolve('分析')),
        ),
      ],
    );
  }

  Iterable<Widget> _results(IntervalAnalysis scan) sync* {
    final resolve = widget.resolve;
    yield const Divider();
    yield Text(
      resolve(switch (scan.status) {
        IntervalStatus.invalidInterval => '请输入有限数值，且下界须小于上界。',
        IntervalStatus.invalidExpression => '请选择有效的显式函数。',
        IntervalStatus.invalidDomain => '区间与定义域无交集或没有有效采样值。',
        IntervalStatus.insufficient => '采样不足，无法确认区间性质。请调整范围。',
        IntervalStatus.estimated => '区间估计（内部分割点不计入区间）',
      }),
    );
    if (scan.step > 0)
      yield Text(
        resolve('分割位置估计精度约为一个采样步长 {step}。')
            .replaceAll('{step}', scan.step.toStringAsPrecision(4)),
      );
    if (scan.discontinuous) yield Text(resolve('采样发现无效值或疑似间断，相关区段已跳过。'));
    if (scan.unconverged) yield Text(resolve('部分零点候选未收敛，无法确认变号。'));
    if (scan.uncertain) yield Text(resolve('可能存在导数噪声或采样不足，部分变号无法确认。'));
    for (final x in scan.inflections) {
      yield Text(resolve('凹凸变号，可能的拐点 x ≈ {x}').replaceAll('{x}', x.toString()));
    }
    for (final part in scan.intervals) {
      final range =
          '${part.includeLower ? "[" : "("}${part.lower}, ${part.upper}${part.includeUpper ? "]" : ")"}';
      final slope = resolve(switch (part.slope) {
        1 => '单调递增',
        -1 => '单调递减',
        _ => '斜率接近零或无法确认',
      });
      final curvature = resolve(switch (part.curvature) {
        1 => '凹向上 (f″ > 0)',
        -1 => '凹向下 (f″ < 0)',
        _ => '曲率接近零或无法确认',
      });
      final sign = resolve(switch (part.sign) {
        1 => '函数为正',
        -1 => '函数为负',
        _ => '采样值为零',
      });
      yield const Divider();
      yield Text('$range\n$slope · $curvature · $sign');
    }
  }
}
