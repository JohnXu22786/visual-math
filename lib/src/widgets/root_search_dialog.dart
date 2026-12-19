import 'package:flutter/material.dart';

import '../models/formula_entry.dart';
import '../models/root_search.dart';

/// A finite-interval search on a snapshot of the selected 2D plot.
class RootSearchDialog extends StatefulWidget {
  final FormulaEntry formula;
  final String Function(String) resolve;

  const RootSearchDialog({
    super.key,
    required this.formula,
    required this.resolve,
  });

  @override
  State<RootSearchDialog> createState() => _RootSearchDialogState();
}

class _RootSearchDialogState extends State<RootSearchDialog> {
  String lower = '-10';
  String upper = '10';
  RootSearchResult? result;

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
      title: Text(resolve('数值求根')),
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
            if (entry.domainMin != null || entry.domainMax != null)
              Text(
                '${resolve("定义域")}  ${entry.includeDomainMin && entry.domainMin != null ? "[" : "("}'
                '${entry.domainMin ?? "−∞"}, ${entry.domainMax ?? "∞"}'
                '${entry.includeDomainMax && entry.domainMax != null ? "]" : ")"}',
              ),
            bound('搜索下界', lower, (text) => lower = text),
            bound('搜索上界', upper, (text) => upper = text),
            const SizedBox(height: 12),
            Text(resolve('仅在定义域内有限采样，可能遗漏根。候选需结合残差与连续性判断。')),
            if (result case final search?) ..._results(search),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(resolve('关闭')),
        ),
        FilledButton(
          onPressed: () {
            setState(
              () => result = findRoots(
                entry,
                double.tryParse(lower) ?? double.nan,
                double.tryParse(upper) ?? double.nan,
              ),
            );
          },
          child: Text(resolve('查找')),
        ),
      ],
    );
  }

  Iterable<Widget> _results(RootSearchResult search) sync* {
    final resolve = widget.resolve;
    final message = switch (search.status) {
      RootSearchStatus.invalidInterval => '请输入有限数值，且下界须小于上界。',
      RootSearchStatus.invalidDomain => '区间与定义域无交集或没有有效采样值。',
      RootSearchStatus.invalidExpression => '请选择有效的显式函数。',
      RootSearchStatus.noCandidate => '本次采样未找到候选，可尝试缩小区间。',
      RootSearchStatus.unconverged => '部分候选未收敛，可能存在间断点。',
      RootSearchStatus.found => '候选结果',
    };
    yield const Divider();
    yield Text(resolve(message));
    if (search.skippedInvalid) yield Text(resolve('已跳过无效函数值。'));
    for (final root in search.candidates) {
      final reason = switch (root.stop) {
        RootStop.sampledZero => '采样值为零',
        RootStop.zeroInterval => '连续采样值为零，无法确认根的位置',
        RootStop.endpointResidual => '端点残差达到容差（单侧估计）',
        RootStop.residual => '区间宽度和残差达到容差',
        RootStop.precision => '达到浮点精度限制',
        RootStop.iterationLimit => '达到迭代上限',
        RootStop.invalidValue => '区间内函数值无效',
      };
      yield const Divider();
      yield Text(
        'x ≈ ${root.x}\n[${root.lower}, ${root.upper}]\n'
        '${resolve("残差")} ${root.residual.toStringAsPrecision(4)}\n'
        '${resolve(root.converged ? "已收敛" : "未收敛")} · ${resolve(reason)}',
      );
    }
  }
}
