import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/math_expression_3d.dart';
import '../models/worksheet_analysis.dart';
import 'math_worksheet.dart';

List<List<double>> dataPoints(EvaluatedWorksheet sheet, List<String> axes) => [
  for (final row in sheet.rows)
    if (axes.every((key) => row.values[key]?.isFinite ?? false))
      [for (final key in axes) row.values[key]!],
];

// Match the workspace surface grid for both previews and linked edits.
bool hasEmptyFitMesh(Fit fit, String source) =>
    (fit == Fit.plane || fit == Fit.surface) &&
    Expression3D.surface(source)
        .sampleSurfaceGrid(gridX: 30, gridY: 30)
        .indices
        .isEmpty;

class MathDataPanel extends StatefulWidget {
  const MathDataPanel({
    super.key,
    required this.sheet,
    required this.spatial,
    required this.label,
    required this.onApply,
    required this.undo,
    required this.redo,
    required this.options,
    required this.onSelect,
    required this.capped,
  });
  final EvaluatedWorksheet sheet;
  final bool spatial, capped;
  final String Function(String) label;
  final void Function(List<String>, Fit?) onApply;
  final Map<String, dynamic> options;
  final ValueChanged<List<String>> onSelect;
  final VoidCallback? undo, redo;
  @override
  State<MathDataPanel> createState() => _MathDataPanelState();
}

class _MathDataPanelState extends State<MathDataPanel> {
  int view = 0;
  late Fit fit = widget.spatial ? Fit.spaceLine : Fit.line;
  String label(String s) => widget.label(s);
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final sheet = widget.sheet;
    final columns = sheet.columns.toSet().toList();
    final spatial = widget.spatial;
    final names = ['x', 'y', if (spatial) 'z'];
    final selected = widget.options['dataAxes'];
    final axes = [
      for (var i = 0; i < names.length; i++)
        if (selected is List && selected.length > i && selected[i] is String)
          selected[i] as String
        else
          names[i],
    ];
    final missing = [
      for (var i = view == 0 ? names.length - 1 : 0; i < names.length; i++)
        if (!columns.contains(axes[i])) names[i],
    ];
    final values = Distribution(
      sheet.rows.map((row) => row.values[axes.last] ?? double.nan),
    );
    final points = dataPoints(sheet, axes);
    final result = view == 2 ? fitData(fit, points) : null;
    final emptyMesh = result != null && hasEmptyFitMesh(fit, result.expression);
    final count = view == 0 ? values.values.length : points.length;
    final skipped = sheet.rows.length - count;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    Widget dropdown(int index) => SizedBox(
      width: 116 * scale,
      height: 40 * scale,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: Key('data-axis-${names[index]}'),
          hint: Text(names[index]),
          icon: Icon(Icons.expand_more, color: cs.primary, size: 18),
          itemHeight: null,
          selectedItemBuilder: (context) => [
            for (final column in columns)
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  view == 0 || column == names[index]
                      ? column
                      : '${names[index]} ← $column',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          menuWidth: math.min(320.0, MediaQuery.sizeOf(context).width),
          isExpanded: true,
          isDense: true,
          value: columns.contains(axes[index]) ? axes[index] : null,
          style: theme.textTheme.labelLarge?.copyWith(color: cs.primary),
          items: [
            for (final column in columns)
              DropdownMenuItem(
                value: column,
                child: Tooltip(
                  message: column,
                  child: Text(
                    column == names[index]
                        ? column
                        : '${names[index]} ← $column',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
          onChanged: (value) {
            if (value != null) widget.onSelect([...axes]..[index] = value);
          },
        ),
      ),
    );
    Widget action(int index, String key, String text) => Expanded(
      child: Semantics(
        selected: view == index,
        child: TextButton(
          key: Key(key),
          onPressed: () => setState(() => view = index),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: view == index
                ? cs.primaryContainer
                : cs.surfaceContainer,
            foregroundColor: view == index ? cs.primary : cs.onSurfaceVariant,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(label(text), textAlign: TextAlign.center),
        ),
      ),
    );
    Widget strip(List<Widget> children) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(spacing: 6, children: children),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              action(0, 'data-stats', '统计'),
              action(1, 'data-scatter', '散点'),
              action(2, 'data-fit', '回归拟合'),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 32,
                  children: [
                    Text(
                      label(
                        view == 0
                            ? '频数分布'
                            : view == 1
                            ? '散点图'
                            : '回归与拟合',
                      ),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '$count ${label("个样本")}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                fit: FlexFit.loose,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: dropdown(names.length - 1),
                ),
              ),
            ],
          ),
          if (view != 0)
            strip([for (var i = 0; i < names.length - 1; i++) dropdown(i)]),
          if (skipped > 0)
            Text(
              '${label("已跳过空值或无效行")} $skipped',
              style: theme.textTheme.bodySmall,
            ),
          if (widget.options['fitId'] is String &&
              widget.options['fitSource'] == '')
            Text(label('已关联的拟合无法绘制，请检查坐标列、样本数量和量级')),
          if (widget.capped) Text(label('仅分析前 2000 行、32 列，请缩小表格范围')),
          if (missing.isNotEmpty)
            Text('${label("请选择坐标列")} ${missing.join(", ")}')
          else if (count == 0)
            Text(label('请在表格中填写所选列的有限数值')),
          if (view == 0 && count > 0) ...[
            _FrequencyChart(values.counts),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, bounds) {
                final across = bounds.maxWidth >= 320 * scale ? 4 : 2;
                return Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final item in [
                      ('均值', values.mean),
                      ('中位数', values.median),
                      ('最小值', values.values.first),
                      ('最大值', values.values.last),
                    ])
                      Container(
                        width: (bounds.maxWidth - 4 * (across - 1)) / across,
                        padding: const EdgeInsets.symmetric(
                          vertical: 9,
                          horizontal: 3,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          children: [
                            Text(
                              label(item.$1),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 3),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _number(item.$2),
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          if (view == 1 && points.isNotEmpty)
            SizedBox(
              height: 120,
              child: CustomPaint(
                painter: _Cloud(
                  points,
                  cs.primary,
                  cs.outline,
                  theme.textTheme.bodySmall!,
                ),
              ),
            ),
          if (view == 2) ...[
            Wrap(
              spacing: 6,
              children: [
                for (final kind in Fit.values.where(
                  (k) => k.spatial == spatial,
                ))
                  ChoiceChip(
                    tooltip: label(kind.label),
                    label: Text(label(kind.label)),
                    selected: fit == kind,
                    onSelected: (_) => setState(() => fit = kind),
                  ),
              ],
            ),
            if (points.length < fit.minimum)
              Text('${label("请补充有效样本，至少需要")} ${fit.minimum}')
            else if (result == null)
              Text(label('无法唯一拟合，请更换坐标列或增加不同位置的样本'))
            else if (emptyMesh)
              Text(label('当前绘图范围内无法显示曲面，请调整样本量级'))
            else
              SelectableText(result.expression),
          ],
          if (view != 0 || widget.undo != null || widget.redo != null)
            strip([
              if (view != 0)
                FilledButton.icon(
                  key: const Key('data-apply'),
                  icon: const Icon(Icons.add_chart),
                  onPressed:
                      (view == 1
                          ? points.isNotEmpty
                          : result != null && !emptyMesh)
                      ? () => widget.onApply(axes, view == 1 ? null : fit)
                      : null,
                  label: Text(label(view == 1 ? '显示到画布' : '应用到公式和画布')),
                ),
              IconButton(
                key: const Key('data-undo'),
                tooltip: label('撤销数据应用'),
                onPressed: widget.undo,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                key: const Key('data-redo'),
                tooltip: label('重做数据应用'),
                onPressed: widget.redo,
                icon: const Icon(Icons.redo),
              ),
            ]),
        ],
      ),
    );
  }
}

String _number(double value) {
  final text = value.toStringAsPrecision(5);
  return text.contains('e') || !text.contains('.')
      ? text
      : text.replaceFirst(RegExp(r'\.?0+$'), '');
}

class _FrequencyChart extends StatelessWidget {
  const _FrequencyChart(this.counts);
  final Map<double, int> counts;
  @override
  Widget build(BuildContext context) {
    final maxCount = counts.values.reduce(math.max);
    final entries = counts.entries.toList();
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, size) {
        final scale = math.max(
          1.0,
          MediaQuery.textScalerOf(context).scale(12) / 12,
        );
        final width = math.max(54.0 * scale, size.maxWidth / counts.length);
        final cs = theme.colorScheme;
        return SizedBox(
          height: 64 + 44 * scale,
          child: Stack(
            children: [
              for (final offset in [24.0, 56.0, 88.0])
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: offset + 24 * (scale - 1),
                  child: Divider(height: 1, color: cs.outlineVariant),
                ),
              ListView.builder(
                scrollDirection: Axis.horizontal,
                itemExtent: width,
                itemCount: counts.length,
                itemBuilder: (context, i) {
                  final entry = entries[i];
                  return Tooltip(
                    message: '${entry.key}: ${entry.value}',
                    child: Column(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  child: Text(
                                    '${entry.value}',
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(backgroundColor: cs.surface),
                                  ),
                                ),
                                Container(
                                  height: 62 * entry.value / maxCount,
                                  width: math.min(64, width * .68),
                                  decoration: BoxDecoration(
                                    color: entry.value == maxCount
                                        ? cs.primary
                                        : cs.primary.withValues(alpha: .55),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 24 * scale,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _number(entry.key),
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Cloud extends CustomPainter {
  _Cloud(this.points, this.color, this.axis, this.labelStyle);
  final TextStyle labelStyle;
  final List<List<double>> points;
  final Color color, axis;
  @override
  void paint(Canvas canvas, Size size) {
    final spatial = points.first.length == 3;
    final ranges = [
      for (var i = 0; i < points.first.length; i++)
        Distribution(points.map((p) => p[i])),
    ];
    Offset project(double x, double y, double z) => Offset(
      size.width * (.1 + .7 * x + .12 * y),
      size.height * (.9 - .68 * z - .14 * y),
    );
    final paint = Paint()..color = axis;
    for (final (end, name) in [
      (project(1, 0, 0), 'x'),
      if (spatial) (project(0, 1, 0), 'y'),
      (project(0, 0, 1), spatial ? 'z' : 'y'),
    ]) {
      canvas.drawLine(project(0, 0, 0), end, paint);
      final label = TextPainter(
        text: TextSpan(
          text: name,
          style: labelStyle.copyWith(color: axis),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, end + const Offset(4, -8));
      label.dispose();
    }
    paint.color = color;
    for (final p in points) {
      double coordinate(int i) {
        final a = ranges[i].values.first, b = ranges[i].values.last;
        if (a == b) return .5;
        return (b - a).isFinite
            ? (p[i] - a) / (b - a)
            : (p[i] / 2 - a / 2) / (b / 2 - a / 2);
      }

      canvas.drawCircle(
        project(
          coordinate(0),
          spatial ? coordinate(1) : 0,
          coordinate(p.length - 1),
        ),
        3,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Cloud old) => true;
}
