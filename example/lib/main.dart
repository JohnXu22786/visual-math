import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:visual_math/visual_math.dart';

import 'update_checker.dart';

part 'settings_destination.dart';

void main() => runApp(const VisualMathExampleApp());

class VisualMathExampleApp extends StatefulWidget {
  const VisualMathExampleApp({super.key});

  @override
  State<VisualMathExampleApp> createState() => _VisualMathExampleAppState();
}

class _VisualMathExampleAppState extends State<VisualMathExampleApp> {
  static const _themeKey = 'visual_math_app_theme';
  static const _languageKey = 'visual_math_app_language';
  static const _mathModeKey = 'math_drawing_mathematical_input';

  ThemeMode _themeMode = ThemeMode.system;
  bool _isEnglish = false;
  bool _mathematicalMode = true;
  bool _preferencesLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _themeMode = switch (preferences.getString(_themeKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      _isEnglish = preferences.getString(_languageKey) == 'en';
      _mathematicalMode = preferences.getBool(_mathModeKey) ?? true;
      _preferencesLoaded = true;
    });
  }

  Future<void> _setThemeMode(ThemeMode value) async {
    setState(() => _themeMode = value);
    await (await SharedPreferences.getInstance()).setString(
      _themeKey,
      switch (value) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      },
    );
  }

  Future<void> _setLanguage(bool english) async {
    setState(() => _isEnglish = english);
    await (await SharedPreferences.getInstance()).setString(
      _languageKey,
      english ? 'en' : 'zh',
    );
  }

  Future<void> _setMathematicalMode(bool value) async {
    setState(() => _mathematicalMode = value);
    await (await SharedPreferences.getInstance()).setBool(_mathModeKey, value);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Visual Math',
    themeMode: _themeMode,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      useMaterial3: true,
    ),
    darkTheme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.teal,
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    ),
    home: _preferencesLoaded
        ? _VisualMathShell(
            isEnglish: _isEnglish,
            themeMode: _themeMode,
            mathematicalMode: _mathematicalMode,
            onThemeModeChanged: _setThemeMode,
            onLanguageChanged: _setLanguage,
            onMathematicalModeChanged: _setMathematicalMode,
          )
        : const Scaffold(body: Center(child: CircularProgressIndicator())),
  );
}

class _VisualMathShell extends StatefulWidget {
  const _VisualMathShell({
    required this.isEnglish,
    required this.themeMode,
    required this.mathematicalMode,
    required this.onThemeModeChanged,
    required this.onLanguageChanged,
    required this.onMathematicalModeChanged,
  });

  final bool isEnglish;
  final ThemeMode themeMode;
  final bool mathematicalMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ValueChanged<bool> onLanguageChanged;
  final ValueChanged<bool> onMathematicalModeChanged;

  @override
  State<_VisualMathShell> createState() => _VisualMathShellState();
}

class _VisualMathShellState extends State<_VisualMathShell> {
  static const _breakpoint = 720.0;
  int _selectedIndex = 0;

  List<String> get _destinations => widget.isEnglish
      ? const ['Home', 'Files', 'Settings']
      : const ['主页', '文件', '设置'];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= _breakpoint;
    final titles = _destinations;
    final pages = [
      _HomeDestination(
        isEnglish: widget.isEnglish,
        mathematicalMode: widget.mathematicalMode,
        onMathematicalModeChanged: widget.onMathematicalModeChanged,
      ),
      _FilesDestination(isEnglish: widget.isEnglish),
      _SettingsDestination(
        isEnglish: widget.isEnglish,
        isActive: _selectedIndex == 2,
        themeMode: widget.themeMode,
        mathematicalMode: widget.mathematicalMode,
        onThemeModeChanged: widget.onThemeModeChanged,
        onLanguageChanged: widget.onLanguageChanged,
        onMathematicalModeChanged: widget.onMathematicalModeChanged,
      ),
    ];
    final content = IndexedStack(index: _selectedIndex, children: pages);

    return Scaffold(
      appBar: AppBar(title: Text(titles[_selectedIndex])),
      body: Row(
        children: [
          if (wide) ...[
            NavigationRail(
              selectedIndex: _selectedIndex,
              onDestinationSelected: (index) =>
                  setState(() => _selectedIndex = index),
              labelType: NavigationRailLabelType.all,
              destinations: [
                NavigationRailDestination(
                  icon: const Icon(Icons.home_outlined),
                  selectedIcon: const Icon(Icons.home),
                  label: Text(titles[0]),
                ),
                NavigationRailDestination(
                  icon: const Icon(Icons.folder_outlined),
                  selectedIcon: const Icon(Icons.folder),
                  label: Text(titles[1]),
                ),
                NavigationRailDestination(
                  icon: const Icon(Icons.settings_outlined),
                  selectedIcon: const Icon(Icons.settings),
                  label: Text(titles[2]),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
          ],
          Expanded(key: const ValueKey('destination-pages'), child: content),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _selectedIndex,
              onDestinationSelected: (index) =>
                  setState(() => _selectedIndex = index),
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.home_outlined),
                  selectedIcon: const Icon(Icons.home),
                  label: titles[0],
                ),
                NavigationDestination(
                  icon: const Icon(Icons.folder_outlined),
                  selectedIcon: const Icon(Icons.folder),
                  label: titles[1],
                ),
                NavigationDestination(
                  icon: const Icon(Icons.settings_outlined),
                  selectedIcon: const Icon(Icons.settings),
                  label: titles[2],
                ),
              ],
            ),
    );
  }
}

class _HomeDestination extends StatelessWidget {
  const _HomeDestination({
    required this.isEnglish,
    required this.mathematicalMode,
    required this.onMathematicalModeChanged,
  });

  final bool isEnglish;
  final bool mathematicalMode;
  final ValueChanged<bool> onMathematicalModeChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: MathDrawingPage(
          initialMathematicalMode: mathematicalMode,
          onMathematicalModeChanged: onMathematicalModeChanged,
          options: MathWorkspaceOptions(
            persistence: const MathWorkspacePersistence(enabled: false),
            showScaffold: false,
            showAppBar: false,
            presentation: MathWorkspacePresentation(
              labels: MathWorkspaceLabels(
                pageTitle: isEnglish ? 'Graphs' : '数学绘图',
                addFormula: isEnglish ? 'Add formula' : '添加公式',
                view2D: isEnglish ? 'Graphs' : '图像',
                view3D: isEnglish ? 'Geometry' : '几何',
                removeFormulaTitle: isEnglish ? 'Remove formula' : '删除公式',
                confirmRemoveFormula: isEnglish
                    ? 'Remove formula {index}?'
                    : '确定要删除"公式 {index}"吗？',
                selectColorTitle: isEnglish ? 'Select color' : '选择颜色',
                cancel: isEnglish ? 'Cancel' : '取消',
                removeFormula: isEnglish ? 'Remove' : '删除',
                removeFormulaTooltip: isEnglish ? 'Remove formula' : '删除公式',
                hideFormula: isEnglish ? 'Hide formula' : '隐藏公式',
                showFormula: isEnglish ? 'Show formula' : '显示公式',
                plotFormula: isEnglish ? 'Plot' : '绘制',
                fit2DCanvas: isEnglish ? 'Fit graph' : '缩放至适合',
                zoomIn: isEnglish ? 'Zoom in' : '放大',
                zoomOut: isEnglish ? 'Zoom out' : '缩小',
                formulaLabel: isEnglish ? 'Formula {index}' : '公式 {index}',
                formulaColorLabel: isEnglish
                    ? 'Formula color {index}'
                    : '公式颜色 {index}',
                translate: isEnglish ? _englishWorkspaceLabel : null,
              ),
              responsiveBreakpoint: 720,
            ),
          ),
        ),
      ),
    ],
  );
}

/// Demonstrates composing the exported editor, keyboard, parameter controls,
/// and canvas while this example owns the editing and parameter state.
class HostOwnedCompositionPage extends StatefulWidget {
  const HostOwnedCompositionPage({super.key});

  @override
  State<HostOwnedCompositionPage> createState() =>
      _HostOwnedCompositionPageState();
}

class _HostOwnedCompositionPageState extends State<HostOwnedCompositionPage> {
  final _formulaController = TextEditingController(text: 'a*x + b');
  String _committedFormula = 'a*x + b';
  final _formulaKey = GlobalKey<MathFormulaFieldState>();
  final _canvasKey = GlobalKey<MathCanvasState>();
  Map<String, MathParameter> _parameters = {
    'a': MathParameter(value: 1, min: -3, max: 3, step: .1),
    'b': MathParameter(value: 0, min: -5, max: 5, step: .1),
  };
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _plot());
  }

  @override
  void dispose() {
    _formulaController.dispose();
    super.dispose();
  }

  Future<void> _plot() async {
    final source = _formulaController.text.trim();
    final parsed = MathExpression.fromInput(
      source,
      parameterValues: {
        for (final entry in _parameters.entries) entry.key: entry.value.value,
      },
    );
    if (!parsed.isValid) {
      setState(() => _error = parsed.parseError ?? 'Invalid formula');
      return;
    }
    final names = parsed.parameters.where((name) => name != 'x' && name != 'y');
    setState(() {
      _committedFormula = source;
      _error = null;
      _parameters = {
        for (final name in names) name: _parameters[name] ?? MathParameter(),
      };
    });
    await _canvasKey.currentState?.setFormulas([
      FormulaEntry(
        rawExpression: source,
        parsed: parsed,
        parameterValues: {
          for (final name in names)
            name: (_parameters[name] ?? MathParameter()).value,
        },
      ),
    ]);
  }

  Future<void> _command(String kind, String value) async {
    await _formulaKey.currentState?.command(kind, value);
    if (mounted) setState(() {});
  }

  void _changeParameter(String name, MathParameter parameter) {
    setState(() => _parameters = {..._parameters, name: parameter});
    _plot();
  }

  void _cancelFormulaEdit() {
    _formulaController.text = _committedFormula;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Host-owned controls')),
    body: Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: MathFormulaField(
                    key: _formulaKey,
                    controller: _formulaController,
                    mathematical: false,
                    showWebView: false,
                    label: 'Formula',
                    onModeChanged: (_) {},
                    onActivate: () {},
                    onChanged: _plot,
                    onSubmitted: _plot,
                  ),
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                MathParameterControls(
                  parameters: _parameters,
                  onChanged: _changeParameter,
                ),
              ],
            ),
          ),
        ),
        Expanded(child: MathCanvas(key: _canvasKey)),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: MathKeyboard(
            activeLabel: 'Formula',
            supportsStructuredEditing: false,
            onCommand: _command,
            onDismiss: () {},
            onCancel: _cancelFormulaEdit,
            onPlot: _plot,
            persistenceEnabled: false,
          ),
        ),
      ],
    ),
  );
}

class _FilesDestination extends StatelessWidget {
  const _FilesDestination({required this.isEnglish});

  final bool isEnglish;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      isEnglish ? 'Files will be available here.' : '文件功能后续开放',
      style: Theme.of(context).textTheme.titleMedium,
    ),
  );
}

class ExampleMenu extends StatelessWidget {
  const ExampleMenu({
    super.key,
    this.documentStorage = const MathDrawingStorage(),
  });

  final MathDrawingStorage documentStorage;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Visual Math examples')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _ExampleLink(
          title: 'Files',
          subtitle: 'Open a saved drawing.',
          page: FilesPage(documentStorage: documentStorage),
        ),
        _ExampleLink(
          title: 'Standalone 2D canvas',
          subtitle: 'A graph without the formula editor or 3D workspace.',
          page: const Standalone2DExample(),
        ),
        _ExampleLink(
          title: 'Standalone 3D canvas',
          subtitle: 'A pure-Flutter 3D canvas embedded by the host.',
          page: const Standalone3DExample(),
        ),
        _ExampleLink(
          title: 'Customized workspace',
          subtitle: 'Host branding, labels, controller, and preferences.',
          page: CustomizedWorkspaceExample(documentStorage: documentStorage),
        ),
        const _CapabilitiesCard(),
      ],
    ),
  );
}

class FilesPage extends StatefulWidget {
  const FilesPage({super.key, required this.documentStorage});

  final MathDrawingStorage documentStorage;

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  late Future<List<String>> _names;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => _names = widget.documentStorage.listNames();

  Future<void> _open(String name) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final document = await widget.documentStorage.load(name);
      if (!mounted) return;
      if (document == null) {
        _showOpenError('找不到此绘图文件。请选择其他绘图。');
        return;
      }
      final controller = MathDrawingController();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MathDrawingPage(
            controller: controller,
            initialDocument: document,
            documentStorage: widget.documentStorage,
          ),
        ),
      );
      if (mounted) setState(_refresh);
    } catch (error) {
      if (!mounted) return;
      // The decoder also uses these compatibility errors for invalid metadata.
      final message = switch (error) {
        FormatException(:final message)
            when message.startsWith('Unsupported .vm document version:') =>
          '绘图文件的版本无效或不受支持。请使用兼容版本打开，或从备份恢复。',
        FormatException(:final message)
            when message.startsWith(
              'This document requires unsupported features.',
            ) =>
          '绘图文件的功能信息无效，或包含当前版本不支持的内容。请使用兼容版本打开，或从备份恢复。',
        FormatException() => '绘图文件格式无效或已损坏。请重新选择文件，或从备份恢复。',
        _ => '无法打开绘图。请重试，或选择其他绘图。',
      };
      _showOpenError(message);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _showOpenError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _startDrawing() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            MathDrawingPage(documentStorage: widget.documentStorage),
      ),
    );
    if (mounted) setState(_refresh);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Files')),
    body: FutureBuilder<List<String>>(
      future: _names,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return const Center(child: Text('无法读取绘图列表。请返回后重试。'));
        }
        final names = snapshot.data!;
        if (names.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('没有已保存的绘图'),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: _startDrawing,
                  icon: const Icon(Icons.draw_outlined),
                  label: const Text('前往绘图'),
                ),
              ],
            ),
          );
        }
        return ListView(
          children: [
            for (final name in names)
              ListTile(
                title: Text(name),
                onTap: _opening ? null : () => _open(name),
              ),
          ],
        );
      },
    ),
  );
}

class _ExampleLink extends StatelessWidget {
  const _ExampleLink({
    required this.title,
    required this.subtitle,
    required this.page,
  });

  final String title;
  final String subtitle;
  final Widget page;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => page)),
    ),
  );
}

class Standalone2DExample extends StatelessWidget {
  const Standalone2DExample({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('2D only')),
    body: const SafeArea(child: MathCanvas(initialExpression: 'sin(x)')),
  );
}

class Standalone3DExample extends StatelessWidget {
  const Standalone3DExample({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('3D only')),
    body: const SafeArea(child: MathCanvas3D()),
  );
}

class CustomizedWorkspaceExample extends StatefulWidget {
  const CustomizedWorkspaceExample({
    super.key,
    this.documentStorage = const MathDrawingStorage(),
  });

  final MathDrawingStorage documentStorage;

  @override
  State<CustomizedWorkspaceExample> createState() =>
      _CustomizedWorkspaceExampleState();
}

class _CustomizedWorkspaceExampleState
    extends State<CustomizedWorkspaceExample> {
  late final MathDrawingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = MathDrawingController();
    _controller.onPlotted = (snapshot) => debugPrint(
      'Saved ${snapshot.formulas.length} formulas; '
      'view=${snapshot.activeView.name}',
    );
    _controller.onError = (message) => debugPrint('Plot error: $message');
  }

  @override
  Widget build(BuildContext context) => MathDrawingPage(
    initialExpression: 'x^2',
    controller: _controller,
    documentStorage: widget.documentStorage,
    options: MathWorkspaceOptions(
      persistence: const MathWorkspacePersistence(
        namespace: 'integration_demo',
      ),
      clipboardReader: () async =>
          (await Clipboard.getData(Clipboard.kTextPlain))?.text,
      clipboardWriter: (text) => Clipboard.setData(ClipboardData(text: text)),
      presentation: const MathWorkspacePresentation(
        labels: MathWorkspaceLabels(
          pageTitle: 'Studio Math',
          addFormula: 'Add equation',
          view2D: 'Graphs',
          view3D: 'Geometry',
          removeFormulaTitle: 'Remove equation',
          confirmRemoveFormula: 'Remove equation {index}?',
          selectColorTitle: 'Choose color',
          cancel: 'Cancel',
          removeFormula: 'Remove',
          removeFormulaTooltip: 'Remove equation',
          hideFormula: 'Hide equation',
          showFormula: 'Show equation',
          plotFormula: 'Plot',
          fit2DCanvas: 'Fit graph',
          zoomIn: 'Zoom in',
          zoomOut: 'Zoom out',
          formulaLabel: 'Equation {index}',
          formulaColorLabel: 'Equation color {index}',
          translate: _englishWorkspaceLabel,
        ),
        density: MathWorkspaceDensity.compact,
        responsiveBreakpoint: 720,
      ),
      canvas2DOverlayBuilder: (context, defaultOverlay, actions) => Stack(
        children: [
          defaultOverlay,
          Positioned(
            left: 12,
            top: 12,
            child: FilledButton.tonal(
              onPressed: actions.fit2DCanvas,
              child: const Text('Fit'),
            ),
          ),
        ],
      ),
    ),
  );
}

// Translate additional package-owned canvas and toolbar strings as needed.
// Unmapped text intentionally remains the package's source-language label.
String _englishWorkspaceLabel(String source) =>
    const {
      '3D 视图设置': '3D view settings',
      'xOy 平面': 'xOy plane',
      '侧视 yOz': 'Side view yOz',
      '俯视 xOy': 'Top view xOy',
      '删除对象': 'Delete object',
      '取消': 'Cancel',
      '坐标轴': 'Axes',
      '填充色': 'Fill color',
      '展开图': 'Unfold net',
      '平行投影': 'Parallel projection',
      '放大': 'Zoom in',
      '显示棱': 'Show edges',
      '标准视图': 'Standard view',
      '棱宽 (0–6)': 'Edge width (0–6)',
      '正视 xOz': 'Front view xOz',
      '添加': 'Add',
      '添加文本': 'Add text',
      '点': 'Points',
      '点击切换': 'Tap to switch',
      '立体图形': '3D object',
      '缩小': 'Zoom out',
      '缩放至适合': 'Fit to view',
      '网格': 'Grid',
      '视图方向': 'View direction',
      '输入要显示的内容': 'Enter text to display',
      '选择填充颜色': 'Choose fill color',
      '选择颜色': 'Choose color',
      '透视投影': 'Perspective projection',
      '基本工具': 'Basic',
      '编辑': 'Edit',
      '直线与多边形': 'Lines and polygons',
      '平面': 'Planes',
      '圆': 'Circles',
      '曲线': 'Curves',
      '变换': 'Transforms',
      '度量': 'Measurements',
      '其它': 'Other',
      '特殊直线': 'Special lines',
      '移动': 'Move',
      '拖动点移动对象；点击已选点切换平面/高度移动；空白处拖动旋转视图':
          'Drag points to move objects; drag empty space to orbit',
    }[source] ??
    source;

class _CapabilitiesCard extends StatelessWidget {
  const _CapabilitiesCard();

  @override
  Widget build(BuildContext context) {
    final capabilities = MathWorkspaceCapabilities.current;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Runtime capabilities',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text('MathLive editor: ${capabilities.mathLiveEditor}'),
            Text(
              'Source editor fallback: ${capabilities.sourceEditorFallback}',
            ),
            Text(
              'Separate JSXGraph WebView needs network: '
              '${capabilities.mathCanvasWebViewRequiresNetwork}',
            ),
            Text(
              'Primary Flutter canvases need network: '
              '${capabilities.flutterCanvasesRequireNetwork}',
            ),
          ],
        ),
      ),
    );
  }
}
