import 'package:flutter/material.dart';

import '../models/curve_intersections.dart';
import '../models/formula_entry.dart';

/// Search within a snapshot of the 2D viewport and its plotted formulas.
class CurveIntersectionDialog extends StatefulWidget {
  final List<FormulaEntry> formulas;
  final Rect bounds;
  final String Function(String) label;

  const CurveIntersectionDialog({
    super.key,
    required this.formulas,
    required this.bounds,
    required this.label,
  });

  @override
  State<CurveIntersectionDialog> createState() =>
      _CurveIntersectionDialogState();
}

class _CurveIntersectionDialogState extends State<CurveIntersectionDialog> {
  final indices = [0, 1];
  String input = '';
  String? error;
  CurveIntersections? report;

  String label(String text) => widget.label(text);

  void reset() {
    report = null;
    error = null;
  }

  void solve() {
    final box = widget.bounds;
    final starts = <Offset>[];
    for (final line in input.trim().split('\n')) {
      if (line.trim().isEmpty) continue;
      final parts = line.split(RegExp('[,，]'));
      final x = double.tryParse(parts.first);
      final y = double.tryParse(parts.last);
      if (parts.length != 2 ||
          x == null ||
          y == null ||
          !x.isFinite ||
          !y.isFinite ||
          x < box.left ||
          x > box.right ||
          y < box.top ||
          y > box.bottom) {
        setState(() => error = label('请输入范围内的有限坐标'));
        return;
      }
      starts.add(Offset(x, y));
    }
    FocusScope.of(context).unfocus();
    setState(() {
      report = CurveIntersections.solve(
        widget.formulas[indices.first],
        widget.formulas[indices.last],
        box,
        seeds: starts.isEmpty ? null : starts,
      );
    });
  }

  Widget selector(int row) => DropdownButton<int>(
    isExpanded: true,
    value: indices[row],
    items: [
      for (final (i, f) in widget.formulas.indexed)
        DropdownMenuItem(
          value: i,
          child: Text(
            '${row == 0 ? 'F' : 'G'} · ${i + 1}  ${f.rawExpression}',
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (value) {
      if (value == null) return;
      setState(() {
        reset();
        if (indices[1 - row] == value) indices[1 - row] = indices[row];
        indices[row] = value;
      });
    },
  );

  String status(IntersectionStatus value) => label(switch (value) {
    IntersectionStatus.sharedEndpoint => '已收敛 · 公共端点',
    IntersectionStatus.transverse => '已收敛 · 横截',
    IntersectionStatus.possibleTangency => '已收敛 · 疑似切触',
    IntersectionStatus.notConverged => '未收敛',
    IntersectionStatus.unconfirmed => '无法确认',
    IntersectionStatus.invalidDomain => '无效定义域',
  });

  Widget estimate(IntersectionCandidate c) {
    final p = c.point;
    final r = c.residual;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SelectableText(
        '${status(c.status)}\n(${p.dx}, ${p.dy})'
        '${r == null ? '' : '\nF=${r.dx.toStringAsExponential(3)}  G=${r.dy.toStringAsExponential(3)}'}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final box = widget.bounds;
    final result = report;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(label('曲线交点')),
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'x ∈ [${box.left}, ${box.right}]\ny ∈ [${box.top}, ${box.bottom}]',
            ),
            selector(0),
            selector(1),
            TextField(
              minLines: 1,
              maxLines: 3,
              maxLength: 512,
              decoration: InputDecoration(
                labelText: label('初值 x,y（每行一组）'),
                errorText: error,
                helperText: label('留空使用 7 × 7 网格'),
                helperMaxLines: 2,
              ),
              onChanged: (value) => setState(() {
                input = value;
                reset();
              }),
            ),
            Text(
              label('有限搜索可能遗漏交点。每个初值最多迭代 {n} 次。')
                  .replaceAll('{n}', '${CurveIntersections.iterationLimit}'),
            ),
            if (result != null) ...[
              if (result.roots.isEmpty) Text(label('本次搜索未确认交点')),
              for (final root in result.roots) estimate(root),
              for (final state in IntersectionStatus.values)
                if (result.candidates.any(
                  (c) => !c.converged && c.status == state,
                ))
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(status(state)),
                    children: [
                      for (final c in result.candidates)
                        if (c.status == state) estimate(c),
                    ],
                  ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(label('关闭')),
        ),
        FilledButton(onPressed: solve, child: Text(label('求解'))),
      ],
    );
  }
}
