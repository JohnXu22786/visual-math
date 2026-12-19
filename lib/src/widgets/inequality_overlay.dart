import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/formula_entry.dart';
import '../models/inequality.dart';

typedef InequalityChoice = ({String f, String? g, String relation, bool plane});

Future<InequalityChoice?> chooseInequality(
  BuildContext context,
  Map<String, FormulaEntry> formulas,
  InequalityChoice? current,
  String Function(String) label,
) {
  var f = current?.f ?? formulas.keys.first;
  var g = current?.g;
  var plane = current?.plane ?? false;
  var relation = current?.relation ?? '>';
  return showDialog<InequalityChoice>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        Widget selector(
          String name,
          String selected,
          ValueChanged<String> change,
        ) => DropdownButton<String>(
          isExpanded: true,
          value: selected,
          items: [
            for (final entry in formulas.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Text(
                  '$name = ${entry.value.rawExpression}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: entry.value.color),
                ),
              ),
          ],
          onChanged: (value) => refresh(() => change(value!)),
        );
        return AlertDialog(
          title: Text(label('不等式区域')),
          scrollable: true,
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                selector('f(x)', f, (v) => f = v),
                DropdownButton<String>(
                  isExpanded: true,
                  value: plane
                      ? 'y'
                      : g == null
                      ? '0'
                      : 'g',
                  items: [
                    for (final pair in [
                      ('0', 'f(x) $relation 0'),
                      ('y', 'y $relation f(x)'),
                      if (formulas.length > 1 || g != null)
                        ('g', 'f(x) $relation g(x)'),
                    ])
                      DropdownMenuItem(value: pair.$1, child: Text(pair.$2)),
                  ],
                  onChanged: (value) => refresh(() {
                    plane = value == 'y';
                    g = value == 'g'
                        ? g ?? formulas.keys.firstWhere((key) => key != f)
                        : null;
                  }),
                ),
                if (g != null) selector('g(x)', g!, (v) => g = v),
                Wrap(
                  children: [
                    for (final op in ['>', '≥', '<', '≤'])
                      ChoiceChip(
                        label: Text(op),
                        showCheckmark: false,
                        selected: relation == op,
                        onSelected: (_) => refresh(() => relation = op),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            if (current != null)
              TextButton(
                onPressed: () => Navigator.pop(context, (
                  f: '',
                  g: null,
                  relation: '',
                  plane: false,
                )),
                child: Text(label('移除')),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(label('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, (
                f: f,
                g: g,
                relation: relation,
                plane: plane,
              )),
              child: Text(label('绘制')),
            ),
          ],
        );
      },
    ),
  );
}

class InequalityOverlay extends StatelessWidget {
  final InequalityChoice choice;
  final Map<String, FormulaEntry> formulas;
  final (double, double, double, double) bounds;
  final String Function(String) label;
  const InequalityOverlay({
    super.key,
    required this.choice,
    required this.formulas,
    required this.bounds,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final f = formulas[choice.f]!, g = formulas[choice.g];
    final result = sampleInequality(
      f,
      choice.relation,
      bounds.$1,
      bounds.$3,
      g: g,
      plane: choice.plane,
    );
    String number(double n) => n.toStringAsPrecision(6);
    String interval(XInterval i) => i.$1 == i.$3
        ? '{${i.$1}}'
        : '${i.$2 ? '[' : '('}${i.$1}, ${i.$3}${i.$4 ? ']' : ')'}';
    final condition = choice.plane
        ? 'y ${choice.relation} f(x)'
        : 'f(x) ${choice.relation} ${g == null ? '0' : 'g(x)'}';
    final status = result.invalidDomain
        ? label('定义域无效或未采到有效值')
        : result.uncertain
        ? label('部分未收敛或定义域不连续')
        : label('有限采样');
    final summary =
        '$condition  ·  $status\n${label('采样范围')} x ∈ ${result.domain == null ? '∅' : interval(result.domain!)}';
    final colors = Theme.of(context).colorScheme;
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _RegionPainter(result, choice, bounds, colors),
            ),
          ),
        ),
        Positioned(
          left: 8,
          bottom: 64,
          right: 64,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Material(
              color: colors.surfaceContainerHigh.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(condition),
                    scrollable: true,
                    content: Text(
                      [
                        'f(x) = ${f.rawExpression}',
                        if (g != null) 'g(x) = ${g.rawExpression}',
                        summary,
                        'Δx ≈ ${number(result.step)}',
                        if (result.residual != null)
                          '${label('已收敛候选的最大残差')} ≈ ${number(result.residual!)}',
                        if (!choice.plane && !result.invalidDomain)
                          result.intervals.isEmpty
                              ? label('本次采样未确认满足条件的区间')
                              : result.intervals.map(interval).join(' ∪ '),
                        if (result.uncertainRanges.isNotEmpty)
                          '${label('短竖线标出无法确认的零值范围')} ${result.uncertainRanges.map(interval).join(' ∪ ')}',
                        label('有限采样可能遗漏窄区间、间断点或奇点。空心或虚线表示不含边界，实心或实线表示包含。'),
                      ].join('\n'),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(label('完成')),
                      ),
                    ],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    summary,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RegionPainter extends CustomPainter {
  final InequalityResult result;
  final InequalityChoice choice;
  final (double, double, double, double) bounds;
  final ColorScheme colors;
  _RegionPainter(this.result, this.choice, this.bounds, this.colors);
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final (left, bottom, right, top) = bounds;
    double x(double n) => (n - left) / (right - left) * size.width;
    double y(double n) =>
        ((top - n) / (top - bottom)).clamp(-2.0, 3.0) * size.height;
    final ink = Paint()
      ..color = colors.primary
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = colors.primary.withValues(alpha: 0.20);
    // Limit work even for oscillations that span many screen heights.
    // Scale the dash pitch with total path length rather than truncating.
    final dashed = Path();
    void edge(Path path, bool closed) {
      if (closed) {
        canvas.drawPath(path, ink);
      } else {
        dashed.addPath(path, Offset.zero);
      }
    }

    void mark(Offset p, bool included) {
      canvas.drawCircle(
        p,
        4,
        Paint()..color = included ? colors.primary : colors.surface,
      );
      canvas.drawCircle(p, 4, ink);
    }

    if (choice.plane) {
      final limit = ['>', '≥'].contains(choice.relation) ? 0.0 : size.height;
      final domain = result.domain;
      for (final branch in result.branches) {
        final closed = ['≥', '≤'].contains(choice.relation);
        if (branch.length == 1) {
          final p = Offset(x(branch.first.$1), y(branch.first.$2));
          canvas.drawLine(p, Offset(p.dx, limit), ink);
          mark(p, closed);
          continue;
        }
        final path = Path()..moveTo(x(branch.first.$1), y(branch.first.$2));
        for (final point in branch.skip(1)) {
          path.lineTo(x(point.$1), y(point.$2));
        }
        final region = Path.from(path)
          ..lineTo(x(branch.last.$1), limit)
          ..lineTo(x(branch.first.$1), limit)
          ..close();
        canvas.drawPath(region, fill);
        edge(path, closed);
        if (domain != null) {
          void side(Sample p, bool closed) => edge(
            Path()
              ..moveTo(x(p.$1), limit)
              ..lineTo(x(p.$1), y(p.$2)),
            closed,
          );
          if (branch.first.$1 == domain.$1 && domain.$1 > left)
            side(branch.first, domain.$2);
          if (branch.last.$1 == domain.$3 && domain.$3 < right)
            side(branch.last, domain.$4);
        }
      }
      final metrics = dashed.computeMetrics().toList();
      final length = metrics.fold<double>(0, (sum, m) => sum + m.length);
      final pitch = math.max(10.0, length / 4096);
      final strokes = Path();
      for (final metric in metrics) {
        for (double d = 0; d < metric.length; d += pitch) {
          strokes.addPath(metric.extractPath(d, d + pitch * 0.6), Offset.zero);
        }
      }
      canvas.drawPath(strokes, ink);
      return;
    }
    final baseline = y(0)
        .clamp(
          math.min(8.0, size.height / 2),
          math.max(size.height / 2, size.height - 8),
        )
        .toDouble();
    final uncertain = Paint()
      ..color = colors.tertiary
      ..strokeWidth = 2;
    for (final range in result.uncertainRanges) {
      for (var dx = x(range.$1); dx <= x(range.$3); dx += 5) {
        canvas.drawLine(
          Offset(dx, baseline - 6),
          Offset(dx, baseline + 6),
          uncertain,
        );
      }
    }
    for (final (a, includeA, b, includeB) in result.intervals) {
      canvas.drawRect(Rect.fromLTRB(x(a), 0, x(b), size.height), fill);
      canvas.drawLine(Offset(x(a), baseline), Offset(x(b), baseline), ink);
      mark(Offset(x(a), baseline), includeA);
      if (a != b) mark(Offset(x(b), baseline), includeB);
    }
  }

  @override
  bool shouldRepaint(_RegionPainter oldDelegate) => true;
}
