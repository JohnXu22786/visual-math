import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/formula_entry.dart';
import '../models/implicit_region.dart';

typedef RegionChoice = ({Map<String, String> rules, bool union});

String _rule(FormulaEntry formula, String op) {
  final expr = formula.parsed!;
  final implicit = expr.implicitEvaluator != null;
  final body = expr.normalizedExpression.replaceAllMapped(
    RegExp(r'\b[A-Za-z_]\w*\b(?!\s*\()'),
    (match) {
      final name = match[0]!;
      if (name == 'x' ||
          (implicit ? name == 'y' : !expr.parameters.contains(name)))
        return name;
      final value = formula.parameterValues[name] ?? expr.parameterValues[name];
      return value == null ? name : '($value)';
    },
  );
  return implicit ? body.replaceFirst('=', ' $op ') : 'y $op $body';
}

Future<RegionChoice?> chooseRegion(
  BuildContext context,
  Map<String, FormulaEntry> rows,
  RegionChoice? current,
  String Function(String) label,
) {
  var union = current?.union ?? false;
  final rules = current == null
      ? {for (final key in rows.keys) key: '<'}
      : {...current.rules};
  return showDialog<RegionChoice>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        scrollable: true,
        title: Text(label('复合区域')),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final or in [false, true])
                    ChoiceChip(
                      label: Text(or ? 'OR' : 'AND'),
                      selected: or == union,
                      onSelected: (_) => refresh(() => union = or),
                    ),
                ],
              ),
              for (final row in rows.entries) ...[
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _rule(row.value, rules[row.key] ?? '='),
                    style: TextStyle(color: row.value.color),
                  ),
                  value: rules.containsKey(row.key),
                  onChanged: (value) => refresh(() {
                    if (value == true) {
                      rules[row.key] = '<';
                    } else {
                      rules.remove(row.key);
                    }
                  }),
                ),
                if (rules.containsKey(row.key))
                  Wrap(
                    children: [
                      for (final op in ['<', '≤', '>', '≥'])
                        ChoiceChip(
                          label: Text(op),
                          showCheckmark: false,
                          selected: rules[row.key] == op,
                          onSelected: (_) => refresh(() => rules[row.key] = op),
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
        actions: [
          if (current != null)
            TextButton(
              onPressed: () => Navigator.pop(context, (
                rules: <String, String>{},
                union: false,
              )),
              child: Text(label('移除')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(label('取消')),
          ),
          FilledButton(
            onPressed: rules.isEmpty
                ? null
                : () => Navigator.pop(context, (rules: rules, union: union)),
            child: Text(label('绘制')),
          ),
        ],
      ),
    ),
  );
}

class ImplicitRegionOverlay extends StatelessWidget {
  final ImplicitRegion region;
  final String Function(String) label;
  const ImplicitRegionOverlay({
    super.key,
    required this.region,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final grid = region.sample();
    final colors = Theme.of(context).colorScheme;
    final summary =
        '${region.union ? "OR" : "AND"} · ${label("网格近似")} · ${label("检查点")}';
    final status = grid.uncertain
        ? label("数值精度不足或接近奇点，无法确认")
        : grid.undefined
        ? label('部分定义域无效')
        : grid.clipped
        ? label('边界可能未闭合')
        : grid.cells.isEmpty
        ? label('未采到区域，无法确认')
        : label('有限采样可能遗漏分支');
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _GridPainter(grid, region.bounds, colors.primary),
            ),
          ),
        ),
        Positioned(
          left: 8,
          right: 64,
          bottom: 64,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Material(
              color: colors.surfaceContainerHigh.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                onTap: () => _details(context, grid),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    '$summary\n$status',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _details(BuildContext context, RegionGrid grid) {
    final b = region.bounds;
    String midpoint((Offset, Offset) edge) {
      final p = edge.$1 + (edge.$2 - edge.$1) / 2;
      return '(${p.dx}, ${p.dy})';
    }

    String x = '', y = '';
    String? answer;
    showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          Widget coordinate(String name, ValueChanged<String> set) => TextField(
            decoration: InputDecoration(labelText: name),
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            onChanged: (v) => refresh(() {
              set(v);
              answer = null;
            }),
          );
          return AlertDialog(
            scrollable: true,
            title: Text(label('复合区域')),
            content: SizedBox(
              width: 360,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'x ∈ [${b.left}, ${b.right}]\ny ∈ [${b.top}, ${b.bottom}]',
                  ),
                  Row(
                    children: [
                      Expanded(child: coordinate('x', (v) => x = v)),
                      const SizedBox(width: 12),
                      Expanded(child: coordinate('y', (v) => y = v)),
                    ],
                  ),
                  TextButton(
                    onPressed: () => refresh(() {
                      final p = Offset(
                        double.tryParse(x) ?? double.nan,
                        double.tryParse(y) ?? double.nan,
                      );
                      answer = label(
                        !p.isFinite
                            ? '请输入有限坐标'
                            : switch (region.at(p)) {
                                Membership.inside => '属于区域',
                                Membership.outside => '不属于区域',
                                Membership.undefined => '定义域无效，无法确认',
                                Membership.uncertain => '数值精度不足或接近奇点，无法确认',
                              },
                      );
                    }),
                    child: Text(label('检查点')),
                  ),
                  if (answer != null) Text(answer!),
                  Text(label('按公式数值判断，仅限视窗内。边界附近可能有舍入误差。')),
                  Text(region.union ? 'OR' : 'AND'),
                  for (final c in region.conditions)
                    Text(
                      c.domainError != null
                          ? '${_rule(c.formula, c.relation)} · ${label("定义域无法确认")}'
                          : '${_rule(c.formula, c.relation)}\nx ∈ ${c.leftClosed && c.formula.domainMin != null ? "[" : "("}${c.formula.domainMin ?? "-∞"}, ${c.formula.domainMax ?? "∞"}${c.rightClosed && c.formula.domainMax != null ? "]" : ")"}',
                      style: TextStyle(color: c.formula.color),
                    ),
                  Text(label('虚线为严格不等式，实线含等号。')),
                  Text(
                    '${label("网格步长")} ≈ ${grid.step.toStringAsPrecision(4)} · ${label("采样连通分支")} ≈ ${grid.components}',
                  ),
                  if (grid.edges.isNotEmpty)
                    Text(
                      '${label("裁剪后边界采样示例")} ≈ ${grid.edges.take(4).map(midpoint).join(", ")}',
                    ),
                  if (grid.undefined) Text(label('部分定义域无效')),
                  if (grid.uncertain) Text(label('数值精度不足或接近奇点，无法确认')),
                  if (grid.clipped) Text(label('区域触及视窗，边界可能未闭合。')),
                  Text(
                    label('填色和分支仅为有限采样估计。分辨率不足、奇点、切触或未闭合边界可能导致遗漏或误连，无法确认完整解集。'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(label('完成')),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  final RegionGrid grid;
  final Rect bounds;
  final Color color;
  _GridPainter(this.grid, this.bounds, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.20)
      ..isAntiAlias = false;
    Offset screen(Offset p) => Offset(
      (p.dx - bounds.left) / bounds.width * size.width,
      (bounds.bottom - p.dy) / bounds.height * size.height,
    );
    for (final cell in grid.cells) {
      canvas.drawRect(
        Rect.fromPoints(screen(cell.topLeft), screen(cell.bottomRight)),
        paint,
      );
    }
    paint
      ..color = color
      ..strokeWidth = 2
      ..isAntiAlias = true;
    final open = <Offset?>[];
    for (final (a, b, closed) in grid.domainEdges) {
      if (closed) {
        canvas.drawLine(screen(a), screen(b), paint);
      } else {
        open.addAll([screen(a), screen(b), null]);
      }
    }
    canvas.drawPath(
      regionDashes(open, size),
      paint..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => true;
}

/// Clip before subdividing. Anchor dashes to the dominant screen axis so
/// disconnected segments cannot change another branch's dash phase.
/// A null point starts a new polyline.
Path regionDashes(List<Offset?> points, Size size) {
  final visible = <(Offset, Offset, double)>[];
  double length = 0;
  Offset? previous;
  for (final point in points) {
    final start = previous;
    previous = point;
    if (start == null || point == null) continue;
    final delta = point - start;
    double lo = 0, hi = 1;
    bool clip(double a, double d, double max) {
      if (d == 0) return a >= 0 && a <= max;
      final t0 = -a / d, t1 = (max - a) / d;
      lo = math.max(lo, math.min(t0, t1));
      hi = math.min(hi, math.max(t0, t1));
      return hi > lo;
    }

    if (!clip(start.dx, delta.dx, size.width) ||
        !clip(start.dy, delta.dy, size.height))
      continue;
    final major = delta.dx.abs() >= delta.dy.abs() ? delta.dx : delta.dy;
    final span = major.abs() * (hi - lo);
    if (span <= 0) continue;
    visible.add(
      major < 0
          ? (start + delta * hi, delta * (lo - hi), span)
          : (start + delta * lo, delta * (hi - lo), span),
    );
    length += span;
  }
  final pitch = math.max(10.0, length / 4096);
  final strokes = Path();

  for (final (a, d, span) in visible) {
    final phase = (d.dx.abs() >= d.dy.abs() ? a.dx : a.dy) % pitch;
    for (var pos = -phase; pos < span; pos += pitch) {
      final end = math.min(span, pos + pitch * 0.6);
      if (end <= 0) continue;
      final from = a + d * (math.max(0.0, pos) / span);
      final to = a + d * (end / span);
      strokes
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy);
    }
  }
  return strokes;
}
