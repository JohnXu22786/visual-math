// Keep the SDK's Material entry point for compatibility with Flutter 3.47.8.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:visual_math/visual_math.dart';

void main() => runApp(const ConsumerApp());

class _Demo {
  const _Demo(this.name, this.group, this.icon);
  final String name;
  final String group;
  final IconData icon;
}

class ConsumerApp extends StatefulWidget {
  const ConsumerApp({super.key});

  @override
  State<ConsumerApp> createState() => _ConsumerAppState();
}

class _ConsumerAppState extends State<ConsumerApp> {
  static const _demos = [
    _Demo('Display only 2D', '2D', Icons.show_chart),
    _Demo('Custom 2D', '2D', Icons.tune),
    _Demo('3D scene', '3D', Icons.view_in_ar),
    _Demo('SDK controls', 'Integration', Icons.widgets_outlined),
    _Demo('Two canvases', 'Integration', Icons.dashboard_outlined),
    _Demo('Lifecycle', 'Integration', Icons.refresh),
  ];

  final _customController = MathCanvasController();
  final _sdkController = MathCanvasController();
  final _sceneController = MathCanvas3DController();
  final _leftController = MathCanvasController();
  final _rightController = MathCanvasController();
  final _lifecycleController = MathCanvasController();
  final _customText = TextEditingController(text: 'sin(x)');
  final _sdkText = TextEditingController(text: 'a*sin(x)');
  final _lifecycleText = TextEditingController(text: 'x^2');
  final Map<String, MathParameter> _sdkParameterConfiguration = {
    'a': MathParameter(value: 1, min: 0, max: 3, step: .1),
  };
  final List<TextEditingValue> _sdkUndo = [];
  final List<TextEditingValue> _sdkRedo = [];
  int _page = 0;
  int _samples = 0;
  int _sceneChanges = 0;
  int _leftSamples = 0;
  int _rightSamples = 0;
  int _sceneObjectCount = 0;
  bool _keyboardVisible = false;
  bool _leftAttached = true;
  bool _lifecycleAttached = true;
  ConstructionTool _tool = ConstructionTool.move;
  int _polygonSides = 6;
  String? _customError;
  String? _sdkError;
  String? _sceneError;
  String? _lifecycleError;

  static const _points = [
    Object3D.point(Point3D(1, 2, 3), label: 'A', color: 0xffef6c00),
    Object3D.point(Point3D(-1, -2, 1), label: 'B', color: 0xff00796b),
  ];
  final _sceneCanvasKey = GlobalKey<MathCanvas3DState>();

  @override
  void dispose() {
    _customText.dispose();
    _sdkText.dispose();
    _lifecycleText.dispose();
    _customController.dispose();
    _sdkController.dispose();
    _sceneController.dispose();
    _leftController.dispose();
    _rightController.dispose();
    _lifecycleController.dispose();
    super.dispose();
  }

  void _select(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _page = index;
      _keyboardVisible = false;
    });
  }

  Widget _wideNavigation() => SizedBox(
    width: 228,
    child: ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        for (final group in const ['2D', '3D', 'Integration']) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
            child: Text(group, style: Theme.of(context).textTheme.labelLarge),
          ),
          for (var i = 0; i < _demos.length; i++)
            if (_demos[i].group == group)
              ListTile(
                selected: _page == i,
                leading: Icon(_demos[i].icon),
                title: Text(_demos[i].name),
                dense: true,
                onTap: () => _select(i),
              ),
        ],
      ],
    ),
  );

  Widget _compactNavigation() => PopupMenuButton<int>(
    tooltip: 'Choose demo',
    initialValue: _page,
    onSelected: _select,
    itemBuilder: (_) => [
      for (var i = 0; i < _demos.length; i++) ...[
        if (i == 0 || _demos[i].group != _demos[i - 1].group)
          PopupMenuItem<int>(
            enabled: false,
            child: Text(
              _demos[i].group,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        PopupMenuItem(value: i, child: Text(_demos[i].name)),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff174b87)),
      useMaterial3: true,
    ),
    home: LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 800;
        return Scaffold(
          appBar: AppBar(
            title: Text(_demos[_page].name),
            actions: [if (!wide) _compactNavigation()],
          ),
          body: Row(
            children: [
              if (wide) ...[_wideNavigation(), const VerticalDivider(width: 1)],
              Expanded(child: _body(wide)),
            ],
          ),
        );
      },
    ),
  );

  Widget _body(bool wide) => switch (_page) {
    0 => _displayOnly(wide),
    1 => _custom2d(wide),
    2 => _sceneDemo(wide),
    3 => _sdkControls(wide),
    4 => _pairDemo(wide),
    _ => _lifecycleDemo(wide),
  };

  Widget _displayOnly(bool wide) => Padding(
    padding: const EdgeInsets.all(12),
    child: MathCanvas(
      key: const ValueKey('display-only-canvas'),
      initialExpression: 'sin(x)',
    ),
  );

  Widget _custom2d(bool wide) {
    final graph = MathCanvas(
      key: const ValueKey('custom-2d-canvas'),
      controller: _customController,
      initialExpression: _customController.hasExpression ? null : 'sin(x)',
      onCoordinateUpdate: (points) {
        if (mounted) setState(() => _samples = points.length);
      },
      onError: (error) {
        if (mounted) setState(() => _customError = error);
      },
    );
    final controls = _formulaControls(
      textController: _customText,
      fieldKey: const Key('custom-formula-field'),
      plotKey: const Key('custom-plot-button'),
      statusKey: const Key('custom-plot-status'),
      error: _customError,
      sampleCount: _samples,
      currentExpression: _customController.hasExpression
          ? _customController.expression ?? 'Empty'
          : 'sin(x)',
      onPlot: _applyCustomFormula,
    );
    return _adaptiveCanvasAndControls(wide, graph, controls);
  }

  Widget _formulaControls({
    required TextEditingController textController,
    required Key fieldKey,
    required Key plotKey,
    required Key statusKey,
    required String? error,
    required int sampleCount,
    required String currentExpression,
    required VoidCallback onPlot,
  }) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: fieldKey,
          controller: textController,
          decoration: const InputDecoration(
            labelText: 'Formula',
            hintText: 'Try sin(x) or x^2',
            border: OutlineInputBorder(),
          ),
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => onPlot(),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          key: plotKey,
          onPressed: onPlot,
          icon: const Icon(Icons.play_arrow),
          label: const Text('Plot'),
        ),
        const SizedBox(height: 8),
        Text(
          'Current: $currentExpression  •  $sampleCount samples',
          key: statusKey,
        ),
        if (error != null)
          Text(
            error,
            key: Key(
              '${statusKey is ValueKey<String> ? statusKey.value : 'error'}-error',
            ),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
  );

  Widget _adaptiveCanvasAndControls(
    bool wide,
    Widget canvas,
    Widget controls,
  ) => wide
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 320, child: SingleChildScrollView(child: controls)),
            const VerticalDivider(width: 1),
            Expanded(
              child: Padding(padding: const EdgeInsets.all(12), child: canvas),
            ),
          ],
        )
      : Column(
          children: [
            Expanded(
              child: Padding(padding: const EdgeInsets.all(8), child: canvas),
            ),
            Flexible(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: controls,
              ),
            ),
          ],
        );

  Future<void> _applyCustomFormula() async {
    final result = await _customController.setExpression(
      _customText.text.trim(),
    );
    if (mounted) {
      setState(() {
        _customError = result.error?.message;
        if (result.isSuccess && _customController.expression == null) {
          _samples = 0;
        }
      });
    }
  }

  Widget _sceneDemo(bool wide) {
    final size = MediaQuery.sizeOf(context);
    final compactLandscape = size.height < 500;
    final canvas = MathCanvas3D(
      key: _sceneCanvasKey,
      controller: _sceneController,
      initialObjects: _sceneController.hasObjects ? const [] : _points,
      currentTool: _tool,
      polygonSides: _polygonSides,
      onReady: () {
        if (mounted) {
          setState(
            () => _sceneObjectCount =
                _sceneCanvasKey.currentState?.objects.length ?? 0,
          );
        }
      },
      onSceneChanged: () {
        if (mounted) setState(() => _sceneChanges++);
      },
      onSceneUpdated: (objects) {
        if (mounted) setState(() => _sceneObjectCount = objects.length);
      },
      onViewportChange: () {
        if (mounted) setState(() {});
      },
    );
    final actions = [
      OutlinedButton(
        key: const Key('replace-scene'),
        onPressed: () async {
          final result = await _sceneController.setObjects(const [
            Object3D.point(
              Point3D(0, 0, 0),
              label: 'Origin',
              color: 0xffc62828,
            ),
          ]);
          if (mounted) setState(() => _sceneError = result.error?.message);
        },
        child: const Text('Replace scene'),
      ),
      OutlinedButton(
        key: const Key('orbit-camera'),
        onPressed: () async {
          final result = await _sceneController.setCamera(
            _sceneController.camera.orbit(deltaTheta: .35, deltaPhi: .1),
          );
          if (mounted) setState(() => _sceneError = result.error?.message);
        },
        child: const Text('Orbit camera'),
      ),
    ];
    final status = Text(
      'Objects: $_sceneObjectCount  •  Selected tool: ${_english3DLabel(ToolInfo.all[_tool]!.name)}  •  θ ${(_sceneCanvasKey.currentState?.camera.theta ?? _sceneController.camera.theta).toStringAsFixed(2)} rad  •  φ ${(_sceneCanvasKey.currentState?.camera.phi ?? _sceneController.camera.phi).toStringAsFixed(2)} rad',
      key: const Key('scene-status'),
      maxLines: null,
    );
    final controls = compactLandscape
        ? SizedBox(
            height: 48,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ...actions,
                  const SizedBox(width: 8),
                  status,
                  if (_sceneError case final error?)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          )
        : Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(spacing: 8, runSpacing: 8, children: actions),
                const SizedBox(height: 8),
                status,
                if (_sceneError case final error?)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final toolbar = Math3DToolbar(
          activeTool: _tool,
          polygonSides: _polygonSides,
          onPolygonSidesChanged: (sides) =>
              setState(() => _polygonSides = sides),
          labelResolver: _english3DLabel,
          onToolSelected: (tool) {
            if (ToolInfo.all[tool]!.behavior == ToolBehavior.command) {
              _sceneCanvasKey.currentState?.performToolCommand(tool);
            } else {
              setState(() => _tool = tool);
            }
          },
        );
        final toolbarHeight = (constraints.maxHeight - 48 - 64)
            .clamp(100.0, 240.0)
            .toDouble();
        return Column(
          children: [
            compactLandscape
                ? SizedBox(height: toolbarHeight, child: toolbar)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: toolbarHeight),
                      child: toolbar,
                    ),
                  ),
            controls,
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(compactLandscape ? 0 : 12),
                child: canvas,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _sdkControls(bool wide) {
    final canvas = MathCanvas(
      key: const ValueKey('sdk-controls-canvas'),
      controller: _sdkController,
      initialExpression: _sdkController.hasExpression ? null : 'a*sin(x)',
      onError: (error) {
        if (mounted) setState(() => _sdkError = error);
      },
    );
    final parameters = {
      for (final entry in _sdkParameterConfiguration.entries)
        entry.key: entry.value.withValue(
          _sdkController.parameters[entry.key] ?? entry.value.value,
        ),
    };
    final controls = Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MathFormulaField(
            key: const Key('sdk-formula-field'),
            controller: _sdkText,
            showWebView: false,
            mathematical: false,
            showModeSwitch: false,
            label: 'Equation preview',
            onModeChanged: (_) {},
            onActivate: () => setState(() => _keyboardVisible = true),
            onChanged: () => setState(() {}),
            onSourceEdited: _onSdkSourceEdited,
            onSubmitted: _applySdkFormula,
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('sdk-plot-button'),
            onPressed: _applySdkFormula,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Update SDK plot'),
          ),
          if (parameters.isNotEmpty)
            MathParameterControls(
              key: const Key('sdk-parameter-controls'),
              parameters: parameters,
              onChanged: (name, parameter) async {
                final result = await _sdkController.setParameter(
                  name,
                  parameter.value,
                );
                if (mounted) {
                  setState(() {
                    _sdkError = result.error?.message;
                    if (result.isSuccess) {
                      _sdkParameterConfiguration[name] = parameter;
                    }
                  });
                }
              },
            ),
          if (_sdkError != null)
            Text(
              _sdkError!,
              key: const Key('sdk-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          OutlinedButton.icon(
            key: const Key('toggle-sdk-keyboard'),
            onPressed: () =>
                setState(() => _keyboardVisible = !_keyboardVisible),
            icon: const Icon(Icons.keyboard),
            label: Text(
              _keyboardVisible ? 'Hide math keyboard' : 'Show math keyboard',
            ),
          ),
          if (_keyboardVisible)
            SizedBox(
              key: const Key('sdk-keyboard'),
              height: 220,
              child: MathKeyboard(
                activeLabel: 'Formula',
                enabled: true,
                supportsStructuralNavigation: false,
                supportsStructuredEditing: false,
                persistenceEnabled: false,
                preferenceNamespace: 'sdk_consumer',
                onDismiss: () => setState(() => _keyboardVisible = false),
                onPlot: _applySdkFormula,
                onCommand: _applyKeyboardCommand,
                labelResolver: _englishKeyboardLabel,
                location: 'Formula',
              ),
            ),
        ],
      ),
    );
    return _adaptiveCanvasAndControls(wide, canvas, controls);
  }

  Future<void> _applyKeyboardCommand(String kind, String value) async {
    final oldValue = _sdkText.value;
    final selection = oldValue.selection.isValid
        ? oldValue.selection
        : TextSelection.collapsed(offset: oldValue.text.length);
    var text = oldValue.text;
    var base = selection.baseOffset;
    var extent = selection.extentOffset;
    if (kind == 'command' && value == 'selectAll') {
      _sdkText.selection = TextSelection(
        baseOffset: 0,
        extentOffset: oldValue.text.length,
      );
      return;
    }
    if (kind == 'command' && (value == 'undo' || value == 'redo')) {
      final source = value == 'undo' ? _sdkUndo : _sdkRedo;
      final destination = value == 'undo' ? _sdkRedo : _sdkUndo;
      if (source.isEmpty) return;
      destination.add(oldValue);
      _sdkText.value = source.removeLast();
      setState(() => _sdkError = null);
      return;
    }
    if (kind == 'clipboard' && value == 'copy') {
      if (!selection.isCollapsed) {
        await Clipboard.setData(
          ClipboardData(
            text: oldValue.text.substring(selection.start, selection.end),
          ),
        );
      }
      return;
    }
    if (kind == 'clipboard' && value == 'cut') {
      if (selection.isCollapsed) return;
      await Clipboard.setData(
        ClipboardData(
          text: oldValue.text.substring(selection.start, selection.end),
        ),
      );
      if (!mounted || _sdkText.value != oldValue) return;
      text = oldValue.text.replaceRange(selection.start, selection.end, '');
      base = extent = selection.start;
    } else if (kind == 'clipboard' && value == 'paste') {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || _sdkText.value != oldValue) return;
      final inserted = data?.text;
      if (inserted == null) return;
      text = oldValue.text.replaceRange(
        selection.start,
        selection.end,
        inserted,
      );
      base = extent = selection.start + inserted.length;
    } else if (kind == 'insert') {
      text = text.replaceRange(selection.start, selection.end, value);
      base = extent = selection.start + value.length;
    } else if (kind == 'command' && value == 'deleteBackward') {
      if (selection.isCollapsed && base == 0) return;
      final start = selection.isCollapsed && base > 0
          ? oldValue.text
                .substring(0, base)
                .characters
                .toList()
                .reversed
                .skip(1)
                .join()
                .length
          : selection.start;
      text = text.replaceRange(start, selection.end, '');
      base = extent = start;
    } else {
      return;
    }
    _sdkUndo.add(oldValue);
    _sdkRedo.clear();
    _sdkText.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: base, extentOffset: extent),
    );
    setState(() => _sdkError = null);
  }

  String _englishKeyboardLabel(String source) {
    final page = RegExp(r'^第 (\d+) 页，共 (\d+) 页$').firstMatch(source);
    if (page != null) return 'Page ${page[1]} of ${page[2]}';
    return const {
          '常用': 'Common',
          '字母': 'Letters',
          '指数/对数': 'Powers / logs',
          '常量': 'Constants',
          '括号/区间': 'Brackets / intervals',
          '关系': 'Relations',
          '希腊字母': 'Greek letters',
          '希腊变体': 'Greek variants',
          '微积分': 'Calculus',
          '集合/逻辑': 'Sets / logic',
          '矩阵': 'Matrices',
          '箭头': 'Arrows',
          '样式': 'Styles',
          '函数': 'Functions',
          '选择符号分类': 'Choose symbol categories',
          '恢复默认': 'Restore defaults',
          '完成': 'Done',
          '绘图': 'Plot',
          '收起数学键盘': 'Hide math keyboard',
          '丢弃未提交更改': 'Discard unsubmitted changes',
          '符号键盘': 'Symbol keyboard',
          '使用增减操作切换符号页': 'Use increment and decrement to change symbol pages',
          '上一页': 'Previous page',
          '下一页': 'Next page',
          '大小写': 'Letter case',
          '四则运算、分数、根式与下标': 'Arithmetic, fractions, roots, and subscripts',
          '指数、自然常数 e 与不同底数的对数':
              'Powers, e, and logarithms with different bases',
          '三角、双曲与其他常用函数': 'Trigonometric, hyperbolic, and common functions',
          '圆周率、自然常数与常用数值': 'Pi, e, and common constants',
          '成对括号、绝对值与区间': 'Paired brackets, absolute values, and intervals',
          '等式、不等式与常用关系符号': 'Equalities, inequalities, and relations',
          '求和、积分、极限与导数': 'Sums, integrals, limits, and derivatives',
          '数集、集合运算与逻辑符号': 'Number sets, set operations, and logic',
          '矩阵、行列式、分段式与行列编辑':
              'Matrices, determinants, piecewise functions, and row editing',
          '方向、映射与带注释的箭头': 'Directions, mappings, and annotated arrows',
          '重音、上下标注与数学字体': 'Accents, annotations, and math fonts',
          'QWERTY 全部 26 个拉丁字母，Shift 切换大小写':
              'All 26 Latin letters; Shift changes case',
          '全部 24 个希腊字母，Shift 切换大小写': 'All 24 Greek letters; Shift changes case',
          '常用希腊字母变体': 'Common Greek letter variants',
          '全选、复制、剪切与粘贴': 'Select, copy, cut, paste',
          '全选': 'Select all',
          '复制 LaTeX': 'Copy formula',
          '剪切': 'Cut',
          '粘贴公式': 'Paste formula',
          '全部符号分类': 'All symbol categories',
          '撤销': 'Undo',
          '重做': 'Redo',
          '光标左移': 'Move cursor left',
          '光标右移': 'Move cursor right',
          '光标上移 / 切换上层': 'Move up',
          '光标下移 / 切换下层': 'Move down',
          '退出当前结构': 'Exit structure',
        }[source] ??
        source;
  }

  Future<void> _applySdkFormula() async {
    final result = await _sdkController.setExpression(_sdkText.text.trim());
    if (mounted) setState(() => _sdkError = result.error?.message);
  }

  void _onSdkSourceEdited() {
    // Native edits create a new branch; discard stale keyboard snapshots.
    _sdkUndo.clear();
    _sdkRedo.clear();
    setState(() {});
  }

  Widget _pairDemo(bool wide) {
    Widget miniPlot(
      MathCanvasController controller,
      String title,
      String initial,
      int samples,
      ValueChanged<int> onSamples,
      bool attached,
      VoidCallback? toggle,
      String updateExpression,
    ) => Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (toggle != null)
              IconButton(
                tooltip: attached ? 'Remove $title' : 'Reattach $title',
                onPressed: toggle,
                icon: Icon(
                  attached
                      ? Icons.remove_circle_outline
                      : Icons.add_circle_outline,
                ),
              ),
          ],
        ),
        if (attached)
          Expanded(
            child: MathCanvas(
              key: ValueKey('$title-canvas'),
              controller: controller,
              initialExpression: controller.hasExpression ? null : initial,
              onCoordinateUpdate: (points) {
                if (mounted) onSamples(points.length);
              },
            ),
          )
        else
          const Expanded(
            child: Center(child: Text('Canvas detached; controller retained.')),
          ),
        TextButton(
          key: Key('$title-update'),
          onPressed: () async {
            await controller.setExpression(updateExpression);
            if (mounted) setState(() {});
          },
          child: Text('Plot $updateExpression'),
        ),
        Text('$samples samples'),
      ],
    );

    final left = miniPlot(
      _leftController,
      'Left canvas',
      'x^2',
      _leftSamples,
      (value) => setState(() => _leftSamples = value),
      _leftAttached,
      () => setState(() => _leftAttached = !_leftAttached),
      'x^3',
    );
    final right = miniPlot(
      _rightController,
      'Right canvas',
      'cos(x)',
      _rightSamples,
      (value) => setState(() => _rightSamples = value),
      true,
      null,
      'cos(2*x)',
    );
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height && size.width >= 360;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: wide || landscape
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: left),
                const VerticalDivider(),
                Expanded(child: right),
              ],
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxHeight < 336) {
                  return SingleChildScrollView(
                    child: SizedBox(
                      height: 336,
                      child: Column(
                        children: [
                          SizedBox(height: 160, child: left),
                          const Divider(),
                          SizedBox(height: 160, child: right),
                        ],
                      ),
                    ),
                  );
                }
                return Column(
                  children: [
                    Expanded(child: left),
                    const Divider(),
                    Expanded(child: right),
                  ],
                );
              },
            ),
    );
  }

  Widget _lifecycleDemo(bool wide) {
    final canvas = MathCanvas(
      key: const ValueKey('lifecycle-canvas'),
      controller: _lifecycleController,
      initialExpression: _lifecycleController.hasExpression ? null : 'x^2',
      onError: (error) {
        if (mounted) setState(() => _lifecycleError = error);
      },
    );
    final controls = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            onPressed: () =>
                setState(() => _lifecycleAttached = !_lifecycleAttached),
            child: Text(
              _lifecycleAttached ? 'Remove canvas' : 'Reattach canvas',
            ),
          ),
          TextField(
            controller: _lifecycleText,
            decoration: const InputDecoration(
              labelText: 'Formula',
              border: OutlineInputBorder(),
            ),
          ),
          FilledButton(
            onPressed: () async {
              final result = await _lifecycleController.setExpression(
                _lifecycleText.text,
              );
              if (mounted)
                setState(() => _lifecycleError = result.error?.message);
            },
            child: const Text('Plot'),
          ),
          Text(
            'Remembered formula: ${_lifecycleController.hasExpression ? _lifecycleController.expression ?? 'empty' : 'x^2'}',
          ),
          if (_lifecycleError != null) Text(_lifecycleError!),
        ],
      ),
    );
    final content = _lifecycleAttached
        ? canvas
        : const Center(
            child: Text('Canvas detached; host controller remains available.'),
          );
    return _adaptiveCanvasAndControls(wide, content, controls);
  }
}

String _english3DLabel(String source) {
  const groups = {
    '选择工具': 'Choose tool',
    '分组': 'Groups',
    '搜索工具': 'Search tools',
    '未找到工具': 'No tools found',
    '清除': 'Clear',
    '关闭': 'Close',
    '命令：': 'Command:',
    '基本工具': 'Basic',
    '编辑': 'Edit',
    '点': 'Points',
    '直线与多边形': 'Lines',
    '边数：': 'Sides:',
    '立体图形': 'Solids',
    '平面': 'Planes',
    '圆': 'Circles',
    '曲线': 'Curves',
    '变换': 'Transforms',
    '度量': 'Measure',
    '其它': 'Other',
    '特殊直线': 'Special',
  };
  const names = {
    '移动': 'Move',
    '拖动点移动对象；点击已选点切换平面/高度移动；空白处拖动旋转视图': 'Drag a point to move it; click the selected point to switch movement mode; drag empty space to orbit.',
    '描点': 'Point',
    '点击空间中的位置创建点；拖动设置高度；点击已选点切换平面/高度移动': 'Click in space to add a point; drag to set its height; click the selected point to switch movement mode.',
    '棱锥': 'Pyramid',
    '正六面体': 'Cube',
    '球面(球心与一点)': 'Sphere by point',
    '三点平面': 'Plane by three points',
    '相交曲线': 'Intersection curve',
    '展开图': 'Unfold net',
    '显示/隐藏标签': 'Show or hide labels',
    '显示/隐藏对象': 'Show or hide object',
    '删除': 'Delete',
    '视图方向': 'View direction',
    '交点': 'Intersection point',
    '中点/中心': 'Midpoint or center',
    '对象上的点': 'Point on object',
    '附着/脱离点': 'Attach or detach point',
    '线段': 'Segment',
    '定长线段': 'Fixed-length segment',
    '直线': 'Line',
    '射线': 'Ray',
    '向量': 'Vector',
    '多边形': 'Polygon',
    '正多边形': 'Regular polygon',
    '垂线': 'Perpendicular line',
    '平行线': 'Parallel line',
    '角平分线': 'Angle bisector',
    '切线': 'Tangent line',
    '棱柱': 'Prism',
    '正四面体': 'Tetrahedron',
    '球面(球心与半径)': 'Sphere by radius',
    '圆锥': 'Cone',
    '圆柱': 'Cylinder',
    '拉成锥体': 'Extrude cone',
    '拉成柱体': 'Extrude prism',
    '旋转曲面': 'Surface of revolution',
    '平行平面': 'Parallel plane',
    '垂直平面': 'Perpendicular plane',
    '圆(轴线与一点)': 'Circle by axis and point',
    '圆(圆心, 法向量与半径)': 'Circle by center, normal, and radius',
    '圆(过三点)': 'Circle through three points',
    '圆(圆心与点)': 'Circle by center and point',
    '圆弧': 'Arc',
    '外接圆弧': 'Circumcircle arc',
    '圆扇形': 'Circular sector',
    '外接扇形': 'Circumcircle sector',
    '椭圆': 'Ellipse',
    '圆锥曲线': 'Conic section',
    '抛物线': 'Parabola',
    '双曲线': 'Hyperbola',
    '轨迹': 'Locus',
    '平面对称': 'Reflection in plane',
    '中心对称': 'Central symmetry',
    '旋转': 'Rotation',
    '平移': 'Translation',
    '位似': 'Dilation',
    '轴对称': 'Axial symmetry',
    '角度': 'Angle',
    '距离/长度': 'Distance or length',
    '面积': 'Area',
    '体积': 'Volume',
    '旋转视图': 'Orbit view',
    '移动视图': 'Pan view',
    '复制样式': 'Copy style',
    '文本': 'Text',
    '相等向量': 'Equal vector',
    '折线': 'Polyline',
    '极线/径线': 'Polar or conjugate diameter',
  };
  if (groups[source] case final translated?) return translated;
  if (names[source] case final translated?) return translated;
  final workflowInstruction = ConstructionWorkflow.englishInstruction(source);
  if (workflowInstruction != source) return workflowInstruction;
  return source;
}
