part of 'math_canvas.dart';

class _MediaLayer extends StatefulWidget {
  const _MediaLayer({
    super.key,
    required this.canvas,
    required this.viewport,
    required this.devices,
    required this.reset,
  });
  final MathCanvas canvas;
  final Math2DViewport viewport;
  final Set<PointerDeviceKind>? devices;
  final VoidCallback reset;
  @override
  State<_MediaLayer> createState() => _MediaLayerState();
}

class _MediaLayerState extends State<_MediaLayer> {
  MathCanvas get canvas => widget.canvas;
  Math2DToolId? get tool => canvas.constructionTool;
  List<MathSceneRecord> get records => canvas.constructionRecords;
  String label(String s) => canvas.labelResolver?.call(s) ?? s;
  String? message;
  int revision = 0;
  String? relationId;
  int? pointer;
  final samples = <Offset>[];
  final pointers = <int>{};
  MathSceneRecord? moving;
  Offset delta = Offset.zero;
  bool resizing = false;
  bool busy = false;
  // Serialize restored image loads so compressed scenes cannot start a burst
  // of full-resolution native decodes. Each retained frame is at most 1 MP.
  Future<void> pending = Future.value();
  void queue(Future<void> Function() load) {
    pending = pending.then((_) => load());
  }

  String newId() =>
      'media-${DateTime.now().microsecondsSinceEpoch}-${revision++}';
  MathSceneRecord? find(String id) =>
      records.where((r) => r.id == id).firstOrNull;

  void clear() {
    revision++;
    message = null;
    relationId = null;
    pointer = null;
    pointers.clear();
    samples.clear();
    moving = null;
    delta = Offset.zero;
    resizing = false;
  }

  void cancel() => setState(clear);
  @override
  void didUpdateWidget(_MediaLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.canvas.constructionTool != tool ||
        oldWidget.canvas.constructionRecords.length != records.length ||
        records.asMap().entries.any(
          (entry) =>
              oldWidget.canvas.constructionRecords[entry.key] != entry.value,
        )) {
      clear();
    }
  }

  void error(String text) => setState(() => message = label(text));
  void save(List<MathSceneRecord> changes) {
    try {
      if (changes.length == 1 &&
          find(changes.single.id) != null &&
          canvas.onConstructionUpdated != null) {
        canvas.onConstructionUpdated!(changes.single);
      } else if (canvas.onConstructionCommitted != null) {
        canvas.onConstructionCommitted!(changes);
      } else {
        for (final r in changes) {
          canvas.onConstructionCreated?.call(r);
        }
      }
    } on FormatException {
      error('无法保存，请检查关联对象或文档大小');
    }
  }

  void relate(Offset at) {
    // Keep the first selection available to the resolver but out of hit tests.
    final pointIds = {
      for (final r in records)
        if (r.kind == 'point') r.id,
    };
    final candidates = [
      for (final r in records)
        if ((r.kind != 'path' && r.kind != 'polygon') ||
            Math2DMedia.validPath(r, pointIds))
          r.id == relationId ? r.copyWith(visible: false) : r,
    ];
    final p = Math2DPoint(at.dx, at.dy);
    final hit =
        Math2DConstruction.nearestPoint(p, candidates, widget.viewport) ??
        Math2DConstruction.nearestPath(p, candidates, widget.viewport);
    if (hit == null) {
      error('请选择点或线');
      return;
    }
    final first = relationId == null ? null : find(relationId!);
    if (first == null || first.id == hit.id) {
      setState(() {
        relationId = hit.id;
        message = label('请选择另一个对象');
      });
      return;
    }
    relationId = null;
    error(Math2DMedia.relation(first, hit, records));
  }

  Future<void> configure(Offset at, {MathSceneRecord? existing}) async {
    if (busy) return;
    if (tool == Math2DToolId.relation) {
      relate(at);
      return;
    }
    final kind = existing == null
        ? tool!
        : Math2DMedia.tools.firstWhere((t) => t.name == existing.kind);
    if (kind == Math2DToolId.image &&
        records.where((r) => r.kind == 'image').length >= _imageLimit) {
      error('最多可添加 12 张图片');
      return;
    }
    final point = widget.viewport.toMath(Math2DPoint(at.dx, at.dy));
    final base =
        existing ??
        MathSceneRecord(
          id: newId(),
          kind: kind.name,
          parameters: {'x': point.x, 'y': point.y},
          payload: const {'mode': '2D', 'geometry': 'media'},
        );
    busy = true;
    final ticket = revision;
    try {
      final result = kind == Math2DToolId.image
          ? await _pickImage(base)
          : await editor(kind, base);
      if (mounted && ticket == revision && result != null) save([result]);
    } catch (_) {
      if (mounted && ticket == revision)
        error('无法读取图片，请选择 1 MB 以内、最长边不超过 4096 像素的 PNG 或 JPEG');
    } finally {
      busy = false;
    }
  }

  Future<MathSceneRecord?> editor(Math2DToolId kind, MathSceneRecord base) {
    final text = kind == Math2DToolId.text;
    final button = kind == Math2DToolId.button;
    final input = kind == Math2DToolId.inputField;
    final title = label(Math2DToolCatalog.all[kind]!.name);
    final targets = <String, String>{
      for (final r in records)
        if (input
            ? r.kind == 'slider' || r.kind == 'text'
            : const {
                    'path',
                    'polygon',
                    'point',
                    'pen',
                    'image',
                    'text',
                    'circleSketch',
                  }.contains(r.kind) ||
                  button && r.kind == 'slider')
          r.id: '${r.label ?? r.kind} · ${records.indexOf(r) + 1}',
    };
    var target = base.dependencyIds.firstOrNull ?? targets.keys.firstOrNull;
    if (base.payload['action'] == 'reset' || !targets.containsKey(target))
      target = null;
    var value = base.label ?? (text ? '' : title);
    var bold = base.style['bold'] == true;
    var size = (base.parameters['size'] ?? 20).clamp(12.0, 48.0);
    var accent = base.style['accent'] == true;
    String? issue;
    return showDialog<MathSceneRecord>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final selected = target == null ? null : find(target!);
          final action = input
              ? 'input'
              : selected == null
              ? 'reset'
              : selected.kind == 'slider'
              ? 'increment'
              : 'visibility';
          final hint = switch (action) {
            'reset' => '恢复标准视图',
            'visibility' => '切换对象可见性',
            'increment' => '参数增加一个步长，到达上限后回到下限',
            _ => selected?.kind == 'slider' ? '输入数值修改参数' : '输入文字修改文本',
          };
          final missing = !text && !button && selected == null;
          return AlertDialog(
            scrollable: true,
            title: Text(title),
            content: SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    initialValue: value,
                    autofocus: text,
                    maxLength: text ? 512 : 48,
                    maxLines: text ? 3 : 1,
                    onChanged: (v) => value = v,
                    decoration: InputDecoration(
                      labelText: label(text ? '文本内容' : '标题'),
                      errorText: issue,
                    ),
                  ),
                  if (text) ...[
                    Slider(
                      min: 12,
                      max: 48,
                      divisions: 36,
                      label: size.round().toString(),
                      value: size,
                      onChanged: (v) => update(() => size = v),
                    ),
                    Wrap(
                      children: [
                        FilterChip(
                          label: Text(label('粗体')),
                          selected: bold,
                          onSelected: (v) => update(() => bold = v),
                        ),
                        FilterChip(
                          label: Text(label('主题色')),
                          selected: accent,
                          onSelected: (v) => update(() => accent = v),
                        ),
                      ],
                    ),
                  ] else if (missing)
                    Text(label(input ? '请先创建滑动条或文本' : '请先创建可显示的对象'))
                  else ...[
                    DropdownButton<String>(
                      isExpanded: true,
                      value: target ?? '',
                      items: [
                        if (button)
                          DropdownMenuItem(
                            value: '',
                            child: Text(label('标准视图')),
                          ),
                        for (final e in targets.entries)
                          DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              e.value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) =>
                          update(() => target = v == '' ? null : v),
                    ),
                    Text(label(hint)),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(label('取消')),
              ),
              FilledButton(
                onPressed: missing
                    ? null
                    : () {
                        if (value.trim().isEmpty) {
                          update(() => issue = label('请输入内容'));
                          return;
                        }
                        Navigator.pop(
                          context,
                          base.copyWith(
                            label: value.trim(),
                            dependencyIds: [
                              if (!text && selected != null) selected.id,
                            ],
                            style: text
                                ? {
                                    ...base.style,
                                    'bold': bold,
                                    'accent': accent,
                                  }
                                : base.style,
                            parameters: {
                              ...base.parameters,
                              if (text) 'size': size,
                            },
                            payload: {
                              ...base.payload,
                              if (!text) 'action': action,
                            },
                          ),
                        );
                      },
                child: Text(label('确定')),
              ),
            ],
          );
        },
      ),
    );
  }

  void drawEnd(PointerEvent event) {
    pointers.remove(event.pointer);
    if (pointer != event.pointer) return;
    final stroke = Math2DMedia.stroke(
      newId(),
      samples,
      widget.viewport,
      recognize: tool == Math2DToolId.freehandShape,
    );
    setState(() {
      pointer = null;
      samples.clear();
    });
    if (stroke.isEmpty) {
      error('请绘制线段、圆或封闭多边形');
      return;
    }
    save(stroke);
  }

  @override
  Widget build(BuildContext context) {
    final draw = tool == Math2DToolId.pen || tool == Math2DToolId.freehandShape;
    final placing =
        Math2DMedia.tools.contains(tool) || tool == Math2DToolId.relation;
    final enabled =
        canvas.onConstructionCommitted != null ||
        canvas.onConstructionCreated != null ||
        canvas.onConstructionUpdated != null ||
        canvas.onConstructionDeleted != null;
    var images = 0;
    return Stack(
      children: [
        if (placing && enabled)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              supportedDevices: widget.devices,
              onTapUp: (d) => configure(d.localPosition),
            ),
          ),
        for (final record in records)
          if (record.payload['geometry'] == 'media' &&
              (record.visible || tool == Math2DToolId.toggleObject))
            item(
              record,
              enabled,
              record.kind != 'image' || ++images <= _imageLimit,
            ),
        if (draw && enabled)
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (widget.devices?.contains(e.kind) == false) return;
                pointers.add(e.pointer);
                setState(() {
                  samples.clear();
                  pointer = pointers.length == 1 ? e.pointer : null;
                  if (pointer != null) samples.add(e.localPosition);
                  message = null;
                });
              },
              onPointerMove: (e) {
                if (e.pointer == pointer &&
                    samples.length < 4096 &&
                    (samples.last - e.localPosition).distance >= 1)
                  setState(() => samples.add(e.localPosition));
              },
              onPointerUp: drawEnd,
              onPointerCancel: (e) {
                pointers.remove(e.pointer);
                if (pointer == e.pointer)
                  setState(() {
                    samples.clear();
                    pointer = null;
                  });
              },
              child: CustomPaint(
                painter: _InkPainter(
                  List.of(samples),
                  Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
        if (message != null)
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Center(
              child: Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () => setState(() => message = null),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(message!),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void drag(MathSceneRecord r, DragUpdateDetails d, {bool resize = false}) {
    if (moving != null && moving != r) return;
    setState(() {
      moving = r;
      resizing = resize;
      delta += d.delta;
    });
  }

  void finish() {
    final r = moving;
    if (r == null) return;
    final units = widget.viewport.unitsPerPixel;
    final params = {...r.parameters};
    if (resizing) {
      params['width'] = imageWidth(r) * units;
    } else {
      params['x'] = (params['x'] ?? 0) + delta.dx * units;
      params['y'] = (params['y'] ?? 0) - delta.dy * units;
    }
    cancel();
    save([r.copyWith(parameters: params)]);
  }

  double imageWidth(MathSceneRecord r) =>
      ((r.parameters['width'] ?? 1) / widget.viewport.unitsPerPixel +
              (moving == r && resizing ? delta.dx : 0))
          .clamp(40.0, 2048.0);

  Widget item(MathSceneRecord r, bool enabled, bool decode) {
    final viewport = widget.viewport;
    final units = viewport.unitsPerPixel;
    final position = viewport.toCanvas(
      Math2DPoint(r.parameters['x'] ?? 0, r.parameters['y'] ?? 0),
    );
    var origin = Offset(position.x, position.y);
    if (moving == r && !resizing) origin += delta;
    final cs = Theme.of(context).colorScheme;
    final edit =
        tool == Math2DToolId.move ||
        tool == Math2DToolId.selectObject ||
        tool == null ||
        tool?.name == r.kind;
    final interactive =
        enabled &&
        (edit ||
            tool == Math2DToolId.deleteObject ||
            tool == Math2DToolId.toggleObject);
    final control = const {'checkbox', 'button', 'inputField'}.contains(r.kind);
    Widget child;
    switch (r.kind) {
      case 'text':
        child = Container(
          constraints: BoxConstraints(
            maxWidth: dart_math.min(280, viewport.width),
          ),
          padding: const EdgeInsets.all(6),
          child: Text(
            r.label ?? '',
            style: TextStyle(
              fontSize: (r.parameters['size'] ?? 20).clamp(12, 48),
              fontWeight: r.style['bold'] == true
                  ? FontWeight.bold
                  : FontWeight.normal,
              color: r.style['accent'] == true ? cs.primary : cs.onSurface,
            ),
          ),
        );
      case 'image':
        final width = imageWidth(r);
        final height = (width * (r.parameters['aspect'] ?? 1)).clamp(
          40.0,
          2048.0,
        );
        child = SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (decode)
                _LocalImage(data: r.payload['data'], queue: queue)
              else
                const Icon(Icons.hide_image_outlined),
              if (edit && enabled)
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: GestureDetector(
                    supportedDevices: widget.devices,
                    dragStartBehavior: DragStartBehavior.down,
                    onPanUpdate: (d) => drag(r, d, resize: true),
                    onPanEnd: (_) => finish(),
                    onPanCancel: cancel,
                    child: ColoredBox(
                      color: cs.primaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Icon(
                          Icons.open_in_full,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      case 'pen':
      case 'circleSketch':
        final radius = (r.parameters['radius'] ?? 0) / units;
        final raw = r.payload['points'];
        final points = <Offset>[];
        if (r.kind == 'circleSketch' && radius.isFinite && radius > 0) {
          for (var i = 0; i <= 96; i++) {
            final a = i * dart_math.pi / 48;
            points.add(Offset(dart_math.cos(a), dart_math.sin(a)) * radius);
          }
        } else if (raw is List && raw.length <= 4096) {
          for (final pair in raw) {
            if (pair case [num x, num y])
              points.add(Offset(x / units, y / units));
          }
        }
        if (points.length < 2 || points.any((p) => !p.isFinite))
          return const SizedBox.shrink();
        var bounds = Rect.fromPoints(points.first, points.last);
        for (final p in points) {
          bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
        }
        bounds = bounds.inflate(10);
        origin += bounds.topLeft;
        if (!bounds.size.isFinite) return const SizedBox.shrink();
        child = CustomPaint(
          size: bounds.size,
          painter: _InkPainter([
            for (final p in points) p - bounds.topLeft,
          ], cs.primary),
        );
      case 'button':
      case 'checkbox':
      case 'inputField':
        final live = enabled && edit && tool != Math2DToolId.selectObject;
        child = ExcludeFocus(
          excluding: !live,
          child: IgnorePointer(ignoring: !live, child: controlWidget(r, live)),
        );
        // Native Material recognizers do not inherit the canvas device policy.
        if (widget.devices case final allowed?) {
          child = RawGestureDetector(
            gestures: {
              EagerGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                    EagerGestureRecognizer.new,
                    (g) => g.supportedDevices = PointerDeviceKind.values
                        .toSet()
                        .difference(allowed),
                  ),
            },
            child: child,
          );
        }
      default:
        return const SizedBox.shrink();
    }
    if (!origin.isFinite) return const SizedBox.shrink();
    return Positioned(
      key: ValueKey(r.id),
      left: origin.dx,
      top: origin.dy,
      child: IgnorePointer(
        ignoring: !interactive,
        child: Opacity(
          opacity: r.visible ? 1 : .45,
          child: GestureDetector(
            supportedDevices: widget.devices,
            behavior: r.kind == 'pen' || r.kind == 'circleSketch'
                ? HitTestBehavior.deferToChild
                : HitTestBehavior.opaque,
            onTap: () {
              if (tool == Math2DToolId.deleteObject) {
                canvas.onConstructionDeleted?.call(r.id);
              } else if (tool == Math2DToolId.toggleObject) {
                save([r.copyWith(visible: !r.visible)]);
              } else if (r.kind == 'text' ||
                  tool == Math2DToolId.selectObject && control) {
                configure(origin, existing: r);
              }
            },
            onLongPress: edit && control
                ? () => configure(origin, existing: r)
                : null,
            dragStartBehavior: DragStartBehavior.down,
            onPanUpdate: edit ? (d) => drag(r, d) : null,
            onPanEnd: edit ? (_) => finish() : null,
            onPanCancel: edit ? cancel : null,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget controlWidget(MathSceneRecord r, bool live) {
    final target = r.dependencyIds.length == 1
        ? find(r.dependencyIds.single)
        : null;
    final action = r.payload['action'];
    final title = r.label ?? r.kind;
    void toggle() => save([target!.copyWith(visible: !target.visible)]);
    final visibility = action == 'visibility' && target != null;
    final params = target?.parameters;
    MathParameter? slider;
    if (target?.kind == 'slider' &&
        params != null &&
        const ['value', 'min', 'max', 'step'].every(params.containsKey)) {
      try {
        slider = MathParameter(
          value: params['value']!,
          min: params['min']!,
          max: params['max']!,
          step: params['step']!,
        );
      } on ArgumentError {
        // Keep controls bound to malformed restored parameters disabled.
      }
    }
    final parameter = slider;
    final numeric = parameter != null;
    void setNumber(double value) => save([
      target!.copyWith(parameters: {...target.parameters, 'value': value}),
    ]);
    final width = dart_math.min(180.0, widget.viewport.width);
    if (r.kind == 'button') {
      VoidCallback? run;
      if (visibility) run = toggle;
      if (action == 'reset') run = widget.reset;
      if (action == 'increment' && numeric) {
        run = () {
          setNumber(
            parameter.value >= parameter.max
                ? parameter.min
                : parameter.adjacentValue(true),
          );
        };
      }
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: FilledButton(onPressed: run, child: Text(title)),
      );
    }
    if (r.kind == 'checkbox') {
      return Material(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: width,
          child: Row(
            children: [
              Checkbox(
                value: target?.visible ?? false,
                onChanged: visibility ? (_) => toggle() : null,
              ),
              Expanded(child: Text(title)),
            ],
          ),
        ),
      );
    }
    final value = numeric ? parameter.formatValue() : target?.label ?? '';
    return SizedBox(
      width: width,
      child: Material(
        borderRadius: BorderRadius.circular(10),
        child: _BoundInput(
          key: ValueKey((target?.id, value, tool, live)),
          initialValue: value,
          title: title,
          submitLabel: label('应用'),
          enabled:
              live && action == 'input' && (numeric || target?.kind == 'text'),
          numeric: numeric,
          onFieldSubmitted: (s) {
            if (numeric) {
              final number = double.tryParse(s);
              if (number == null ||
                  !number.isFinite ||
                  number < parameter.min ||
                  number > parameter.max) {
                error('请输入滑动条范围内的有限数值');
                return;
              }
              setNumber(number);
            } else if (target?.kind == 'text') {
              if (s.trim().isEmpty || s.length > 512) {
                error('请输入 1 至 512 个字符');
                return;
              }
              save([target!.copyWith(label: s.trim())]);
            }
          },
        ),
      ),
    );
  }
}

class _BoundInput extends StatefulWidget {
  const _BoundInput({
    super.key,
    required this.initialValue,
    required this.title,
    required this.numeric,
    required this.submitLabel,
    required this.enabled,
    required this.onFieldSubmitted,
  });
  final String initialValue, title, submitLabel;
  final bool numeric, enabled;
  final ValueChanged<String> onFieldSubmitted;
  @override
  State<_BoundInput> createState() => _BoundInputState();
}

class _BoundInputState extends State<_BoundInput> {
  late final controller = TextEditingController(text: widget.initialValue);
  final focus = FocusNode();
  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (!focus.hasFocus) controller.text = widget.initialValue;
    });
  }

  @override
  void dispose() {
    focus.dispose();
    controller.dispose();
    super.dispose();
  }

  void submit(String value) {
    focus.unfocus();
    widget.onFieldSubmitted(value);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focus,
    enabled: widget.enabled,
    onTapOutside: (_) => focus.unfocus(),
    keyboardType: widget.numeric
        ? const TextInputType.numberWithOptions(decimal: true, signed: true)
        : TextInputType.text,
    textInputAction: TextInputAction.done,
    decoration: InputDecoration(
      labelText: widget.title,
      border: const OutlineInputBorder(),
      suffixIcon: IconButton(
        tooltip: widget.submitLabel,
        onPressed: widget.enabled ? () => submit(controller.text) : null,
        icon: const Icon(Icons.check),
      ),
    ),
    onSubmitted: submit,
  );
}

class _InkPainter extends CustomPainter {
  final List<Offset> points;
  final Color color;
  _InkPainter(this.points, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    canvas.drawPath(
      Path()..addPolygon(points, false),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool hitTest(Offset at) {
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], d = points[i] - a, p = at - a;
      final t = d.distanceSquared == 0
          ? 0.0
          : ((p.dx * d.dx + p.dy * d.dy) / d.distanceSquared).clamp(0.0, 1.0);
      if ((p - d * t).distance <= 10) return true;
    }
    return false;
  }

  @override
  bool shouldRepaint(_InkPainter oldDelegate) => true;
}

const _imageLimit = 12;
const _maxImageBytes = 1024 * 1024;
Future<ui.Image> _decodeLocalImage(Uint8List bytes) async {
  if (bytes.length < 8 ||
      bytes.length > _maxImageBytes ||
      !(bytes[0] == 137 && bytes[1] == 80 && bytes[2] == 78 && bytes[3] == 71 ||
          bytes[0] == 255 && bytes[1] == 216))
    throw const FormatException();
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width > 4096 ||
          descriptor.height > 4096 ||
          descriptor.height * descriptor.width > 8000000)
        throw const FormatException();
      final codec = await descriptor.instantiateCodec(
        targetWidth: descriptor.width >= descriptor.height
            ? dart_math.min(descriptor.width, 1024)
            : null,
        targetHeight: descriptor.height > descriptor.width
            ? dart_math.min(descriptor.height, 1024)
            : null,
      );
      try {
        if (codec.frameCount != 1) throw const FormatException();
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<MathSceneRecord?> _pickImage(MathSceneRecord base) async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'PNG / JPEG',
        extensions: ['png', 'jpg', 'jpeg'],
        mimeTypes: ['image/png', 'image/jpeg'],
        uniformTypeIdentifiers: ['public.png', 'public.jpeg'],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > _maxImageBytes) throw const FormatException();
  final bytes = await file.readAsBytes();
  final image = await _decodeLocalImage(bytes);
  try {
    return base.copyWith(
      parameters: {
        ...base.parameters,
        'width': 4,
        'aspect': image.height / image.width,
      },
      payload: {...base.payload, 'data': base64Encode(bytes)},
    );
  } finally {
    image.dispose();
  }
}

class _LocalImage extends StatefulWidget {
  final Object? data;
  final void Function(Future<void> Function()) queue;
  const _LocalImage({this.data, required this.queue});
  @override
  State<_LocalImage> createState() => _LocalImageState();
}

class _LocalImageState extends State<_LocalImage> {
  ui.Image? image;
  bool failed = false;
  int version = 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(_LocalImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.data != oldWidget.data) load();
  }

  void load() {
    final ticket = ++version;
    image?.dispose();
    image = null;
    failed = false;
    widget.queue(() async {
      if (!mounted || ticket != version) return;
      try {
        final data = widget.data;
        if (data is! String || data.length > 1400000)
          throw const FormatException();
        final decoded = await _decodeLocalImage(base64Decode(data));
        if (!mounted || ticket != version) {
          decoded.dispose();
          return;
        }
        setState(() => image = decoded);
      } catch (_) {
        if (mounted && ticket == version) setState(() => failed = true);
      }
    });
  }

  @override
  void dispose() {
    image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => failed
      ? const Icon(Icons.broken_image_outlined)
      : RawImage(image: image, fit: BoxFit.contain);
}
