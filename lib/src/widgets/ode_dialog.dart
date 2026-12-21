import 'package:flutter/material.dart';

import '../models/math_3d_object.dart';
import '../models/ode_trace.dart';
import '../models/vector_field.dart';
import 'vector_field_dialog.dart';

class OdeDialog extends StatefulWidget {
  final String Function(String) resolve;
  const OdeDialog({super.key, required this.resolve});

  @override
  State<OdeDialog> createState() => _OdeDialogState();
}

class _OdeDialogState extends State<OdeDialog> {
  bool scalar = true;
  String f = 'y', p = '-y', q = 'x', scalarSeeds = '1', systemSeeds = '1,0';
  String start = '0', end = '1', step = '0.1', tolerance = '0.000001';
  String radius = '3';
  String? error;
  List<OdeTrace> traces = [];
  FieldGrid? grid;
  double plotRadius = 3;

  void invalidate() {
    grid = null;
    traces = [];
    error = null;
  }

  double number(String value) {
    final v = double.tryParse(value.trim());
    if (v == null || !v.isFinite) throw const FormatException();
    return v;
  }

  void solve() {
    invalidate();
    final t = widget.resolve;
    var diagnostic = t('请输入有限的数值。');
    try {
      final a = number(start), b = number(end);
      final h = number(step), tol = number(tolerance), r = number(radius);
      diagnostic = t('步长、容差和图窗半径必须为正，积分区间长度须有限。');
      if (h <= 0 ||
          tol <= 0 ||
          r <= 0 ||
          !(b - a).isFinite ||
          r < 1e-9 ||
          r > 1e12) {
        throw const FormatException();
      }
      diagnostic = t('初值格式无效：每行一个初值，最多 12 行。');
      final rows = (scalar ? scalarSeeds : systemSeeds).trim().split('\n');
      if (rows.length > 12) throw const FormatException();
      final seeds = <Point3D>[];
      for (final row in rows) {
        final xy = row.trim().split(',');
        if (xy.length != (scalar ? 1 : 2)) throw const FormatException();
        seeds.add(
          scalar
              ? Point3D(a, number(xy[0]), 0)
              : Point3D(number(xy[0]), number(xy[1]), 0),
        );
      }
      diagnostic = t('表达式无效，请检查变量、括号和乘号。');
      final field = VectorField(scalar ? ['1', f] : [p, q]);
      final results = [
        for (final seed in seeds)
          integrateOde(
            field: field,
            seed: seed,
            start: a,
            end: b,
            maxStep: h,
            tolerance: tol,
            scalar: scalar,
          ),
      ];
      final sampled = field.sample(radius: r, count: 9);
      traces = results;
      grid = sampled;
      plotRadius = r;
    } on FormatException {
      error = diagnostic;
    } on ArgumentError {
      error = diagnostic;
    }
  }

  Widget input(
    String key,
    String label,
    String value,
    ValueChanged<String> change, {
    bool multiline = false,
  }) => TextFormField(
    key: ValueKey('ode-$key'),
    initialValue: value,
    minLines: 1,
    maxLines: multiline ? 6 : 1,
    decoration: InputDecoration(labelText: label),
    onChanged: (v) => setState(() {
      change(v);
      invalidate();
    }),
  );

  String n(double v) => v.toStringAsPrecision(7);
  String xy(Point3D p) => '(${n(p.x)}, ${n(p.y)})';

  @override
  Widget build(BuildContext context) {
    final t = widget.resolve;
    final cs = Theme.of(context).colorScheme;
    final variable = scalar ? 'x' : 't';
    final reasons = {
      OdeStop.boundary: t('正常到达区间边界'),
      OdeStop.domain: t('定义域、奇点或非有限场值'),
      OdeStop.unconfirmed: t('无法确认步内定义域连续，已停止连线'),
      OdeStop.growth: t('数值增长保护已停止，疑似爆炸（不是证明）'),
      OdeStop.resolution: t('步长不足，未收敛'),
      OdeStop.budget: t('已达步数上限，未收敛'),
    };
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(12),
      title: Text(t('常微分方程与流线')),
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final mode in [true, false])
                  ChoiceChip(
                    label: Text(mode ? "y′ = f(x,y)" : "(x′,y′) = (P,Q)"),
                    selected: mode == scalar,
                    onSelected: (_) => setState(() {
                      scalar = mode;
                      invalidate();
                    }),
                  ),
              ],
            ),
            if (scalar)
              input('f', 'f(x,y)', f, (v) => f = v)
            else ...[
              input('p', 'P(x,y)', p, (v) => p = v),
              input('q', 'Q(x,y)', q, (v) => q = v),
            ],
            input('start', '$variable · ${t("起点")}', start, (v) => start = v),
            input('end', '$variable · ${t("终点")}', end, (v) => end = v),
            if (scalar)
              input(
                'ys',
                t('起点的 y 值，每行一个'),
                scalarSeeds,
                (v) => scalarSeeds = v,
                multiline: true,
              )
            else
              input(
                'xys',
                t('起点的 x,y 坐标，每行一组'),
                systemSeeds,
                (v) => systemSeeds = v,
                multiline: true,
              ),
            input('step', t('最大步长'), step, (v) => step = v),
            input('tolerance', t('局部误差容差'), tolerance, (v) => tolerance = v),
            Text(t('有效容差不高于 1e-6；快速增长时还会缩步或保守停止。')),
            input('radius', t('图窗半径（1e-9 至 1e12）'), radius, (v) => radius = v),
            if (error != null) Text(error!, style: TextStyle(color: cs.error)),
            if (grid case final g?) ...[
              AspectRatio(
                aspectRatio: 1,
                child: CustomPaint(
                  key: const ValueKey('ode-plot'),
                  painter: VectorFieldPainter(
                    g,
                    cs,
                    Point3D.origin,
                    .6,
                    true,
                    plotRadius,
                    9,
                    null,
                    tracks: traces,
                  ),
                ),
              ),
              Text(t('箭头表示局部方向。轨线取决于初值和容差，有限数值轨线不代表完整相图。')),
              for (var i = 0; i < traces.length; i++) ...[
                const Divider(),
                Text(
                  '${t("轨线")} ${i + 1}: ${xy(traces[i].samples.first.point)} → ${xy(traces[i].samples.last.point)}',
                ),
                Text(
                  '$variable: ${n(traces[i].samples.first.time)} → ${n(traces[i].samples.last.time)} · ${reasons[traces[i].stop]}',
                ),
                Text(
                  '${t("最大已接受局部误差估计（非全局误差）")}: ${traces[i].error == null ? t("暂无") : n(traces[i].error!)}',
                ),
              ],
              if (!scalar) ...[
                const Divider(),
                Text(t('平衡点候选（仅搜索图窗，有限采样可能遗漏）')),
                if (g.roots.isEmpty) Text(t('未确认平衡点。')),
                for (final root in g.roots.take(6))
                  Text(
                    '${xy(root.point)} · ${t("残差")} ${n(root.value!.magnitude)}',
                  ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('关闭')),
        ),
        FilledButton(
          key: const ValueKey('ode-run'),
          onPressed: () {
            FocusScope.of(context).unfocus();
            setState(solve);
          },
          child: Text(t('计算轨线')),
        ),
      ],
    );
  }
}
