part of 'math_canvas.dart';

typedef _Tool = Math2DToolId;
typedef _Record = MathSceneRecord;

AdvancedScene _scene(
  Iterable<_Record> records,
  List<FormulaEntry> formulas,
  Math2DViewport v,
) => AdvancedScene(
  records,
  formulas: formulas,
  left: v.xMin,
  right: v.xMax,
  bottom: v.yMin,
  top: v.yMax,
);

extension _AdvancedGestures on MathCanvasState {
  Widget _advancedPrompt(_Tool t) {
    final steps = Math2DToolCatalog.all[t]!.steps;
    final index = _constructionPoints.length.clamp(0, steps.length - 1);
    final cs = Theme.of(context).colorScheme;
    final exit =
        index == 0 &&
        _advancedError == null &&
        widget.onConstructionCancelled != null;
    return Positioned(
      left: 8,
      right: 64,
      top: 8,
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
        child: Row(
          children: [
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _advancedError == null
                    ? '${_label(Math2DToolCatalog.all[t]!.name)} · ${index + 1}/${steps.length}  ${_label(steps[index].prompt)}'
                    : _label(_advancedError!),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: _advancedError == null ? cs.onSurface : cs.error,
                ),
              ),
            ),
            IconButton(
              tooltip: _label(exit ? '取消' : '重新选择'),
              onPressed: exit
                  ? widget.onConstructionCancelled
                  : cancelConstruction,
              icon: Icon(exit ? Icons.close : Icons.restart_alt),
            ),
          ],
        ),
      ),
    );
  }

  _Record? _advancedHit(
    Math2DViewport viewport,
    Math2DPoint pixel, {
    bool includeHidden = false,
  }) {
    if (!widget.constructionRecords.any((r) => r.kind == 'advanced'))
      return null;
    final scene = _scene(widget.constructionRecords, _formulaEntries, viewport);
    final position = viewport.toMath(pixel);
    for (final r in widget.constructionRecords.reversed) {
      if (r.kind != 'advanced' || !includeHidden && !r.visible) continue;
      final shape = scene.resolve(r);
      if (shape != null &&
          shape.distanceTo(position) <= 12 * viewport.unitsPerPixel)
        return r;
    }
    return null;
  }

  _Record? _objectAt(
    _Tool tool,
    AdvancedScene scene,
    Math2DViewport viewport,
    Math2DPoint pixel,
  ) {
    final p = viewport.toMath(pixel);
    var best = 12 * viewport.unitsPerPixel;
    _Record? result;
    final first = _constructionPoints.isEmpty;
    final transform =
        Math2DToolCatalog.all[tool]!.group == Math2DToolGroup.transforms;
    final functionOnly = tool == _Tool.zero || tool == _Tool.extremum;
    if (functionOnly ||
        tool == _Tool.intersectionPoint ||
        tool == _Tool.tangent) {
      for (final f in scene.functions) {
        if (_constructionPoints.any((r) => r.id == f.id)) continue;
        double residual(double dx) => scene.evaluate(f, p.x + dx) - p.y;
        void consider(double dx, double dy) {
          final distance = dart_math.sqrt(dx * dx + dy * dy);
          if (distance <= best) {
            best = distance;
            result = f;
          }
        }

        var left = -12 * viewport.unitsPerPixel, low = residual(left);
        consider(left, low);
        for (var i = -11; i <= 12; i++) {
          final right = i * viewport.unitsPerPixel, high = residual(right);
          consider(right, high);
          // A steep graph can cross the tap between adjacent pixels.
          // Re-evaluate intermediate points instead of joining across poles.
          if (low.isFinite && high.isFinite && low.sign != high.sign) {
            var a = left, b = right;
            for (var j = 0; j < 26; j++) {
              final mid = (a + b) / 2, dy = residual(mid);
              if (!dy.isFinite) break;
              consider(mid, dy);
              if (dy.sign == low.sign) {
                a = mid;
              } else {
                b = mid;
              }
            }
          }
          left = right;
          low = high;
        }
      }
    }
    if (functionOnly) return result;
    for (final r in widget.constructionRecords) {
      if (!r.visible ||
          r.kind == 'point' ||
          _constructionPoints.any(
            (item) => item.id == r.id && item.payload['lineIndex'] == null,
          ))
        continue;
      if ((tool == _Tool.bestFitLine) != (r.kind == 'point-list')) continue;
      final s = scene.resolve(r);
      if (s == null) continue;
      final straight =
          s.lines.isNotEmpty ||
          s.paths.length == 1 && s.paths.first.length == 2;
      final ok = switch (tool) {
        _Tool.area => s.area != null,
        _Tool.distance => s.length != null,
        _Tool.tangent => s.isConic,
        _Tool.polarDiameter => first ? straight : s.isConic,
        _Tool.translation when !first =>
          r.payload['tool'] == 'vector' || r.payload['tool'] == 'equalVector',
        _ when transform && first =>
          s.parts.isNotEmpty ||
              s.paths.isNotEmpty ||
              s.lines.isNotEmpty ||
              s.points.isNotEmpty,
        _Tool.intersectionPoint =>
          s.parts.isNotEmpty || s.paths.isNotEmpty || s.lines.isNotEmpty,
        _Tool.bestFitLine => true,
        _ => straight,
      };
      if (!ok) continue;
      final distance = s.distanceTo(p);
      if (s.lines.length > 1 ||
          s.lines.isNotEmpty && r.payload['tool'] == 'tangent') {
        for (var i = 0; i < s.lines.length; i++) {
          if (_constructionPoints.any(
            (item) => item.id == r.id && item.payload['lineIndex'] == i,
          ))
            continue;
          final delta = AdvancedShape(lines: [s.lines[i]]).distanceTo(p);
          if (delta <= best) {
            best = delta;
            result = r.copyWith(payload: {...r.payload, 'lineIndex': i});
          }
        }
      } else if (distance <= best) {
        best = distance;
        result = r;
      }
    }
    return result;
  }

  Future<void> _advancedTap(
    _Tool t,
    Math2DViewport viewport,
    Math2DPoint pixel,
    _Record? hit,
  ) async {
    final steps = Math2DToolCatalog.all[t]!.steps;
    final index = _constructionPoints.length;
    if (index >= steps.length) return;
    final revision = _advancedRevision;
    final scene = _scene(widget.constructionRecords, _formulaEntries, viewport);
    final first = index == 0;
    final transform =
        Math2DToolCatalog.all[t]!.group == Math2DToolGroup.transforms;
    final pointStep = steps[index].inputType == MathToolStepInputType.point;
    final allowPoint = pointStep || transform && first;
    final allowObject =
        !pointStep ||
        first && (t == _Tool.distance || t == _Tool.polarDiameter);
    _Record? input = allowPoint ? hit : null;
    if (allowPoint) {
      final position = viewport.toMath(pixel);
      var best = 12 * viewport.unitsPerPixel;
      if (hit != null) {
        final p = Math2DConstruction.resolvePoint(hit, [
          ...widget.constructionRecords,
          ..._constructionPoints,
        ]);
        final dx = p.x - position.x, dy = p.y - position.y;
        best = dart_math.sqrt(dx * dx + dy * dy);
      }
      for (final candidate in widget.constructionRecords.where(
        (r) => r.kind == 'advanced' && r.visible,
      )) {
        final points =
            scene.resolve(candidate)?.points ?? const <Math2DPoint>[];
        for (var i = 0; i < points.length; i++) {
          final dx = points[i].x - position.x, dy = points[i].y - position.y;
          final distance = dart_math.sqrt(dx * dx + dy * dy);
          if (distance <= best) {
            best = distance;
            input = AdvancedScene.solution(candidate, i);
          }
        }
      }
    }
    if (input == null && allowObject)
      input = _objectAt(t, scene, viewport, pixel);
    String id() =>
        'g-${DateTime.now().microsecondsSinceEpoch}-${_constructionId++}';
    if (input == null && pointStep && t != _Tool.locus) {
      input = Math2DConstruction.point(
        id(),
        viewport.toMath(pixel),
        label:
            'P${1 + widget.constructionRecords.where((r) => r.kind == "point").length + _constructionPoints.where((r) => r.kind == "point").length}',
      );
    }
    if (input == null) {
      _updateAdvanced(() => _advancedError = '未选中有效对象，请重试');
      return;
    }
    final inputs = [..._constructionPoints, input];
    _updateAdvanced(() {
      _advancedError = null;
      _constructionPoints.add(inputs.last);
    });
    final numeric =
        steps.last.inputType == MathToolStepInputType.number ||
        steps.last.inputType == MathToolStepInputType.angle;
    if (inputs.length < steps.length - (numeric ? 1 : 0) &&
        !(t == _Tool.distance &&
            input.kind != 'point' &&
            input.payload['solution'] == null))
      return;
    final resultId = id();
    final newPoints = {
      for (final r in inputs)
        if (r.kind == 'point' &&
            !widget.constructionRecords.any((v) => v.id == r.id))
          r.id: r,
    }.values;
    _Record? build(double? value) {
      final record = AdvancedScene.record(
        resultId,
        t,
        inputs,
        value,
      ).copyWith(label: _label(Math2DToolCatalog.all[t]!.name));
      return _scene(
                [...widget.constructionRecords, ...newPoints, record],
                _formulaEntries,
                viewport,
              ).resolve(record) ==
              null
          ? null
          : record;
    }

    double? value;
    if (numeric) {
      value = await _numberDialog(steps.last.prompt, (v) => build(v) != null);
      if (!mounted ||
          revision != _advancedRevision ||
          _constructionPoints.isEmpty)
        return;
      if (value == null) {
        cancelConstruction();
        return;
      }
    }
    final result = build(value);
    _updateAdvanced(() {
      _constructionPoints.clear();
      if (result == null)
        _advancedError = t == _Tool.slope ? '斜率未定义，请重新选择' : '无有效结果，请重新选择';
    });
    if (result == null) return;
    final additions = [...newPoints, result];
    if (widget.onConstructionCommitted != null) {
      widget.onConstructionCommitted!(additions);
    } else {
      for (final r in additions) {
        widget.onConstructionCreated?.call(r);
      }
    }
  }

  Future<double?> _numberDialog(String prompt, bool Function(double) valid) {
    String text = '';
    String? error;
    return showDialog<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          void submit() {
            final value = double.tryParse(text);
            if (value == null || !value.isFinite || !valid(value)) {
              update(() => error = _label('数值无效，请重新输入'));
              return;
            }
            Navigator.pop(context, value);
          }

          return AlertDialog(
            scrollable: true,
            title: Text(_label(prompt)),
            content: TextField(
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
              decoration: InputDecoration(errorText: error),
              onChanged: (s) => text = s,
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_label('取消')),
              ),
              FilledButton(onPressed: submit, child: Text(_label('确定'))),
            ],
          );
        },
      ),
    );
  }
}

extension _AdvancedDrawing on GraphPainter {
  void _drawAdvanced(
    Canvas canvas,
    Size size,
    Math2DViewport mapping,
    List<_Record> records,
  ) {
    if (!records.any((r) => r.kind == 'advanced')) return;
    final scene = _scene(records, advancedFormulas, mapping);
    Offset screen(Math2DPoint p) {
      final q = mapping.toCanvas(p);
      return Offset(q.x, q.y);
    }

    final rows = <Offset, int>{};
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final r in records.where((r) => r.kind == 'advanced' && r.visible)) {
      final shape = scene.resolve(r);
      if (shape == null) continue;
      for (final s in shape.components) {
        final color = r.style['color'] is int
            ? Color(r.style['color'] as int)
            : const Color(0xff26849b);
        final paint = Paint()
          ..color = color
          ..strokeWidth = r.id == selectedConstructionId ? 4 : 2
          ..style = PaintingStyle.stroke;
        for (final line in [...s.lines, if (s.ray) ...s.paths]) {
          final ends = Math2DConstruction.clipLineToRect(
            mapping.toCanvas(line.first),
            mapping.toCanvas(line.last),
            size.width,
            size.height,
            ray: s.ray,
          );
          if (ends != null)
            canvas.drawLine(
              Offset(ends.first.x, ends.first.y),
              Offset(ends.last.x, ends.last.y),
              paint,
            );
        }
        if (!s.ray)
          for (final path in s.paths) {
            final points = path.map(screen).toList();
            if (points.any((p) => !p.isFinite)) continue;
            final curve = Path()..addPolygon(points, s.closed);
            if (s.closed && s.fill)
              canvas.drawPath(
                curve,
                Paint()..color = color.withValues(alpha: .12),
              );
            canvas.drawPath(curve, paint);
          }
        for (final p in s.points) {
          canvas.drawCircle(screen(p), 5, Paint()..color = color);
        }
        if (r.payload['showLabel'] == false) continue;
        final anchor =
            s.anchor ??
            s.points.firstOrNull ??
            s.paths.firstOrNull?.firstOrNull ??
            s.lines.firstOrNull?.firstOrNull;
        if (anchor == null) continue;
        final prefix = switch (r.payload['tool']) {
          'area' => 'A = ',
          'distance' => 'L = ',
          'slope' => 'm = ',
          _ => '',
        };
        final label = s.value != null
            ? '$prefix${s.summary}${r.payload['tool'] == 'angle' || r.payload['tool'] == 'fixedAngle' ? '°' : ''}'
            : r.label;
        if (label == null) continue;
        final text = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              fontSize: 12,
              color: axisColor,
              backgroundColor: backgroundColor.withValues(alpha: .8),
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: size.width);
        final at = screen(anchor);
        if ((Offset.zero & size).contains(at)) {
          final row = rows[at] ?? 0;
          rows[at] = row + 1;
          final shift = row * (text.height + 2);
          final y = at.dy + 7 + shift + text.height <= size.height
              ? at.dy + 7 + shift
              : at.dy - 7 - text.height - shift;
          text.paint(
            canvas,
            Offset(
              (at.dx + 7).clamp(0, dart_math.max(0, size.width - text.width)),
              y.clamp(0, dart_math.max(0, size.height - text.height)),
            ),
          );
        }
        text.dispose();
      }
    }
    canvas.restore();
  }
}
