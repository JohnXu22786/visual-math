import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:visual_math/visual_math.dart';

import 'startup_sequence_controller.dart';
import 'update_checker.dart';

part 'drawing_file_manager.dart';
part 'settings_destination.dart';

void main() => runApp(const VisualMathExampleApp());

class VisualMathExampleApp extends StatefulWidget {
  const VisualMathExampleApp({
    super.key,
    this.documentStorage = const MathDrawingStorage(),
    this.startupAudit,
  });

  final MathDrawingStorage documentStorage;
  final Future<MathDrawingStoreAudit> Function(
    void Function(MathDrawingStoreAuditProgress progress) onProgress,
  )?
  startupAudit;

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
  late final StartupSequenceController _startup;

  @override
  void initState() {
    super.initState();
    _startup = StartupSequenceController(
      loadPreferences: _loadPreferences,
      audit:
          widget.startupAudit ??
          (onProgress) =>
              const MathDrawingStoreAuditor().audit(onProgress: onProgress),
    )..addListener(_startupChanged);
    _startup.run();
  }

  void _startupChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _startup.removeListener(_startupChanged);
    _startup.dispose();
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    SharedPreferences? preferences;
    try {
      preferences = await SharedPreferences.getInstance();
    } on Object {}
    if (!mounted) return;
    setState(() {
      _themeMode = _readThemeMode(preferences);
      _isEnglish = _readLanguage(preferences);
      _mathematicalMode = _readMathematicalMode(preferences);
    });
  }

  ThemeMode _readThemeMode(SharedPreferences? preferences) {
    try {
      return switch (preferences?.getString(_themeKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } on Object {
      return ThemeMode.system;
    }
  }

  bool _readLanguage(SharedPreferences? preferences) {
    try {
      return preferences?.getString(_languageKey) == 'en';
    } on Object {
      return false;
    }
  }

  bool _readMathematicalMode(SharedPreferences? preferences) {
    try {
      return preferences?.getBool(_mathModeKey) ?? true;
    } on Object {
      return true;
    }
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
    home: AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 240),
      child: _startup.state.canEnterShell
          ? _VisualMathShell(
              key: const ValueKey('workspace-shell'),
              documentStorage: widget.documentStorage,
              isEnglish: _isEnglish,
              themeMode: _themeMode,
              mathematicalMode: _mathematicalMode,
              onThemeModeChanged: _setThemeMode,
              onLanguageChanged: _setLanguage,
              onMathematicalModeChanged: _setMathematicalMode,
              warningSummary: _warningSummary(_startup.state.audit, _isEnglish),
            )
          : VisualMathStartupPage(
              key: const ValueKey('startup-page'),
              progress:
                  (_startup.state.phase == StartupSequencePhase.audit ||
                          _startup.state.phase ==
                              StartupSequencePhase.completionPending) &&
                      _startup.state.totalDocuments > 0
                  ? _startup.state.completedDocuments /
                        _startup.state.totalDocuments
                  : null,
              isEnglish: _isEnglish,
              appIcon: const AssetImage(
                'assets/brand/visual-math-app-icon.png',
              ),
              status: _startupStatus(_startup.state, _isEnglish),
              message: _startupMessage(_startup.state, _isEnglish),
              checks: [
                StartupCheckItem(
                  label: _isEnglish ? 'Preferences' : '偏好设置',
                  status:
                      _startup.state.phase == StartupSequencePhase.preferences
                      ? StartupCheckStatus.running
                      : _startup.state.phase == StartupSequencePhase.idle
                      ? StartupCheckStatus.waiting
                      : StartupCheckStatus.complete,
                ),
                StartupCheckItem(
                  label: _isEnglish ? 'Drawing store safety' : '绘图数据安全检查',
                  status: _startup.state.phase == StartupSequencePhase.audit
                      ? StartupCheckStatus.running
                      : _startup.state.phase == StartupSequencePhase.blocked
                      ? StartupCheckStatus.failed
                      : _startup.state.phase ==
                                StartupSequencePhase.completionPending ||
                            _startup.state.canEnterShell
                      ? StartupCheckStatus.complete
                      : StartupCheckStatus.waiting,
                  detail:
                      (_startup.state.phase == StartupSequencePhase.audit ||
                              _startup.state.phase ==
                                  StartupSequencePhase.completionPending) &&
                          _startup.state.totalDocuments > 0
                      ? '${_startup.state.completedDocuments}/${_startup.state.totalDocuments}'
                      : null,
                ),
              ],
              actionLabel: _startup.state.phase == StartupSequencePhase.blocked
                  ? (_isEnglish ? 'Retry check' : '重试检查')
                  : null,
              onAction: _startup.state.phase == StartupSequencePhase.blocked
                  ? _startup.run
                  : null,
            ),
    ),
  );
}

String _startupStatus(StartupSequenceState state, bool en) =>
    switch (state.phase) {
      StartupSequencePhase.idle || StartupSequencePhase.preferences =>
        en ? 'Loading preferences' : '正在读取偏好设置',
      StartupSequencePhase.audit =>
        en ? 'Checking saved drawings' : '正在检查已保存的绘图',
      StartupSequencePhase.completionPending => en ? 'Ready' : '准备完成',
      StartupSequencePhase.ready => en ? 'Ready' : '准备完成',
      StartupSequencePhase.blocked =>
        en ? 'Startup paused for safety' : '安全检查未通过，已暂停启动',
    };

String? _startupMessage(StartupSequenceState state, bool en) =>
    state.phase == StartupSequencePhase.blocked
    ? (en
          ? 'Drawing storage could not be safely verified. No drawing data was changed. Retry after checking the storage location.'
          : '无法安全验证绘图存储，因此暂不进入编辑器。检查过程没有修改绘图数据，可检查存储位置后重试。')
    : null;

String? _warningSummary(MathDrawingStoreAudit? audit, bool en) {
  final count =
      audit?.documents.where((document) => !document.isValid).length ?? 0;
  if (count == 0) return null;
  return en
      ? '$count saved drawing(s) could not be verified. Other drawings remain available.'
      : '$count 个已保存绘图无法验证，其他有效绘图仍可使用。';
}

class _VisualMathShell extends StatefulWidget {
  const _VisualMathShell({
    super.key,
    required this.documentStorage,
    required this.isEnglish,
    required this.themeMode,
    required this.mathematicalMode,
    required this.onThemeModeChanged,
    required this.onLanguageChanged,
    required this.onMathematicalModeChanged,
    this.warningSummary,
  });

  final MathDrawingStorage documentStorage;
  final bool isEnglish;
  final ThemeMode themeMode;
  final bool mathematicalMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ValueChanged<bool> onLanguageChanged;
  final ValueChanged<bool> onMathematicalModeChanged;
  final String? warningSummary;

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
        documentStorage: widget.documentStorage,
        isEnglish: widget.isEnglish,
        mathematicalMode: widget.mathematicalMode,
        onMathematicalModeChanged: widget.onMathematicalModeChanged,
      ),
      _DrawingFileManager(
        documentStorage: widget.documentStorage,
        isActive: _selectedIndex == 1,
        isEnglish: widget.isEnglish,
        mathematicalMode: widget.mathematicalMode,
        onMathematicalModeChanged: widget.onMathematicalModeChanged,
      ),
      _SettingsDestination(
        documentStorage: widget.documentStorage,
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
      appBar: _selectedIndex == 1
          ? null
          : AppBar(title: Text(titles[_selectedIndex])),
      body: SafeArea(
        top: _selectedIndex == 1,
        bottom: false,
        child: Column(
          children: [
            if (widget.warningSummary != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                color: Theme.of(context).colorScheme.errorContainer,
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_outlined),
                    const SizedBox(width: 10),
                    Expanded(child: Text(widget.warningSummary!)),
                  ],
                ),
              ),
            Expanded(
              child: Row(
                children: [
                  if (wide) ...[
                    NavigationRail(
                      scrollable: true,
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
                  Expanded(
                    key: const ValueKey('destination-pages'),
                    child: content,
                  ),
                ],
              ),
            ),
          ],
        ),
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
    required this.documentStorage,
    required this.isEnglish,
    required this.mathematicalMode,
    required this.onMathematicalModeChanged,
  });

  final MathDrawingStorage documentStorage;
  final bool isEnglish;
  final bool mathematicalMode;
  final ValueChanged<bool> onMathematicalModeChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: MathDrawingPage(
          documentStorage: documentStorage,
          initialMathematicalMode: mathematicalMode,
          onMathematicalModeChanged: onMathematicalModeChanged,
          options: MathWorkspaceOptions(
            persistence: const MathWorkspacePersistence(enabled: false),
            showScaffold: false,
            showAppBar: false,
            presentation: MathWorkspacePresentation(
              labels: isEnglish
                  ? _englishAppWorkspaceLabels()
                  : const MathWorkspaceLabels(view2D: '图像', view3D: '几何'),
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

class ExampleMenu extends StatelessWidget {
  const ExampleMenu({
    super.key,
    this.documentStorage = const MathDrawingStorage(),
    this.isEnglish = false,
  });

  final MathDrawingStorage documentStorage;
  final bool isEnglish;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Visual Math examples')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _ExampleLink(
          title: 'Files',
          subtitle: 'Open a saved drawing.',
          page: FilesPage(
            documentStorage: documentStorage,
            isEnglish: isEnglish,
          ),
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

MathWorkspaceLabels _englishAppWorkspaceLabels({
  String pageTitle = 'Graphs',
  String Function(String) translate = _englishWorkspaceLabel,
}) => MathWorkspaceLabels(
  pageTitle: pageTitle,
  addFormula: 'Add formula',
  view2D: 'Graphs',
  view3D: 'Geometry',
  removeFormulaTitle: 'Remove formula',
  confirmRemoveFormula: 'Remove formula {index}?',
  selectColorTitle: 'Select color',
  cancel: 'Cancel',
  removeFormula: 'Remove',
  removeFormulaTooltip: 'Remove formula',
  hideFormula: 'Hide formula',
  showFormula: 'Show formula',
  plotFormula: 'Plot',
  fit2DCanvas: 'Fit graph',
  zoomIn: 'Zoom in',
  zoomOut: 'Zoom out',
  formulaLabel: 'Formula {index}',
  formulaColorLabel: 'Formula color {index}',
  translate: translate,
);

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
