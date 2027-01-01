import 'dart:async';

import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:visual_math/visual_math.dart';

import 'settings_backup.dart';
import 'startup_sequence_controller.dart';
import 'update_checker.dart';
import 'update_architecture.dart';
import 'update_dialog.dart';
import 'linux_installation.dart';

part 'drawing_file_manager.dart';
part 'drawing_bar.dart';
part 'settings_destination.dart';

void main() => runApp(const VisualMathExampleApp());

class VisualMathExampleApp extends StatefulWidget {
  const VisualMathExampleApp({
    super.key,
    this.documentStorage = const MathDrawingStorage(),
    this.startupAudit,
    this.releaseFetcher,
    this.downloadFactory,
    this.linuxInstallGuideDetector,
  });

  final MathDrawingStorage documentStorage;
  final Future<MathDrawingStoreAudit> Function(
    void Function(MathDrawingStoreAuditProgress progress) onProgress,
  )?
  startupAudit;
  final Future<GithubReleaseInfo> Function()? releaseFetcher;
  final UpdateDownloadController Function(ReleaseAsset asset)? downloadFactory;
  final LinuxInstallGuide Function()? linuxInstallGuideDetector;

  @override
  State<VisualMathExampleApp> createState() => _VisualMathExampleAppState();
}

class _VisualMathExampleAppState extends State<VisualMathExampleApp> {
  static const _themeKey = visualMathThemePreference;
  static const _languageKey = visualMathLanguagePreference;
  static const _mathModeKey = visualMathInputPreference;

  ThemeMode _themeMode = ThemeMode.system;
  bool _isEnglish = false;
  bool _preferencesLoaded = false;
  bool _mathematicalMode = true;
  Future<void> _preferenceWrites = Future<void>.value();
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
      final loaded = await SharedPreferences.getInstance();
      await loaded.reload();
      preferences = loaded;
    } on Object {}
    if (!mounted) return;
    setState(() {
      _themeMode = _readThemeMode(preferences);
      _isEnglish = _readLanguage(preferences);
      _mathematicalMode = _readMathematicalMode(preferences);
      _preferencesLoaded = true;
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

  Future<T> _queueAppPreference<T>(Future<T> Function() action) {
    final pending = _preferenceWrites.then((_) => action());
    // The caller receives the original error; only the queue tail recovers.
    _preferenceWrites = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return pending;
  }

  Future<void> _saveAppPreference(
    Future<bool> Function(SharedPreferences) save,
    VoidCallback apply,
    String failure,
  ) => _queueAppPreference(() async {
    final preferences = await SharedPreferences.getInstance();
    try {
      if (!await save(preferences)) throw StateError(failure);
    } on Object {
      // The legacy setter caches the value before the store replies.
      // Reload instead of issuing a second write for the failed setting.
      try {
        await preferences.reload();
      } on Object {
        // The app state still reflects the last successful write.
      }
      rethrow;
    }
    if (mounted) setState(apply);
  });

  // Other example routes may use the SDK's legacy math preference directly.
  // Read the real store in the same queue without replaying cached values.
  Future<VisualMathAppSettings> _readSavedSettings() =>
      _queueAppPreference(() async {
        final preferences = await SharedPreferences.getInstance();
        await preferences.reload();
        final theme = _readThemeMode(preferences);
        final english = _readLanguage(preferences);
        final math = _readMathematicalMode(preferences);
        if (mounted &&
            (theme != _themeMode ||
                english != _isEnglish ||
                math != _mathematicalMode)) {
          setState(() {
            _themeMode = theme;
            _isEnglish = english;
            _mathematicalMode = math;
          });
        }
        return VisualMathAppSettings(
          language: english ? 'en' : 'zh',
          theme: switch (theme) {
            ThemeMode.light => 'light',
            ThemeMode.dark => 'dark',
            ThemeMode.system => 'system',
          },
          mathematicalInput: math,
        );
      });

  Future<void> _setThemeMode(ThemeMode value) => _saveAppPreference(
    (preferences) => preferences.setString(_themeKey, switch (value) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    }),
    () => _themeMode = value,
    'Could not save the theme preference.',
  );

  Future<void> _setLanguage(bool english) => _saveAppPreference(
    (preferences) => preferences.setString(_languageKey, english ? 'en' : 'zh'),
    () => _isEnglish = english,
    'Could not save the language preference.',
  );

  Future<void> _setMathematicalMode(bool value) => _saveAppPreference(
    (preferences) => preferences.setBool(_mathModeKey, value),
    () => _mathematicalMode = value,
    'Could not save the math input preference.',
  );

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: brightness,
        ).copyWith(
          primary: dark ? const Color(0xff84d7c9) : const Color(0xff006d61),
          secondaryContainer: dark
              ? const Color(0xff214d47)
              : const Color(0xffc9eee6),
          onSecondaryContainer: dark
              ? const Color(0xff84d7c9)
              : const Color(0xff006d61),
          surface: dark ? const Color(0xff101615) : const Color(0xfff8fcfa),
          onSurface: dark ? const Color(0xffe3eae7) : const Color(0xff182320),
          onSurfaceVariant: dark
              ? const Color(0xffaebcb8)
              : const Color(0xff526460),
          surfaceContainerLow: dark
              ? const Color(0xff17201f)
              : const Color(0xfff0f7f4),
          surfaceContainer: dark
              ? const Color(0xff1c2624)
              : const Color(0xffeaf3f0),
          surfaceContainerHigh: dark
              ? const Color(0xff263532)
              : const Color(0xffe2f0eb),
          outlineVariant: dark
              ? const Color(0xff323f3d)
              : const Color(0xffdbe6e2),
        );
    return ThemeData(colorScheme: scheme, useMaterial3: true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_preferencesLoaded) return const SizedBox.expand();
    return MaterialApp(
      title: 'Visual Math',
      locale: _isEnglish ? const Locale('en') : const Locale('zh'),
      supportedLocales: const [Locale('en'), Locale('zh')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      themeMode: _themeMode,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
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
                readSavedSettings: _readSavedSettings,
                warningSummary: _warningSummary(
                  _startup.state.audit,
                  _isEnglish,
                ),
                releaseFetcher: widget.releaseFetcher,
                downloadFactory: widget.downloadFactory,
                linuxInstallGuideDetector: widget.linuxInstallGuideDetector,
              )
            : VisualMathStartupPage(
                key: const ValueKey('startup-page'),
                progress: _startup.state.progress,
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
                actionLabel:
                    _startup.state.phase == StartupSequencePhase.blocked
                    ? (_isEnglish ? 'Retry check' : '重试检查')
                    : null,
                onAction: _startup.state.phase == StartupSequencePhase.blocked
                    ? _startup.run
                    : null,
              ),
      ),
    );
  }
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
    required this.readSavedSettings,
    this.releaseFetcher,
    this.downloadFactory,
    this.warningSummary,
    this.linuxInstallGuideDetector,
  });

  final MathDrawingStorage documentStorage;
  final bool isEnglish;
  final ThemeMode themeMode;
  final bool mathematicalMode;
  final Future<void> Function(ThemeMode) onThemeModeChanged;
  final Future<void> Function(bool) onLanguageChanged;
  final Future<void> Function(bool) onMathematicalModeChanged;
  final Future<VisualMathAppSettings> Function() readSavedSettings;
  final Future<GithubReleaseInfo> Function()? releaseFetcher;
  final UpdateDownloadController Function(ReleaseAsset asset)? downloadFactory;
  final String? warningSummary;
  final LinuxInstallGuide Function()? linuxInstallGuideDetector;

  @override
  State<_VisualMathShell> createState() => _VisualMathShellState();
}

class _VisualMathShellState extends State<_VisualMathShell> {
  static const _breakpoint = 720.0;
  int _selectedIndex = 0;
  final _editor = GlobalKey<MathDrawingPageState>();
  final _files = GlobalKey<_DrawingFileManagerState>();
  final _controller = MathDrawingController();
  final _settings = GlobalKey<_SettingsDestinationState>();
  LinuxWebKitRuntime? _linuxRuntime;
  bool _runtimeNoticeSuppressed = false;
  bool _runtimeNoticePreferencesLoaded = false;
  bool _runtimeNoticeDismissedForSession = false;
  bool _opening = false;
  _DataOperation? _dataOperation;
  bool _keyboardOpen = false;

  bool get _isLinuxHost =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  bool get _showRuntimeNotice {
    final runtime = _linuxRuntime;
    return _isLinuxHost &&
        _selectedIndex == 0 &&
        widget.mathematicalMode &&
        runtime != null &&
        runtime.preferenceLoaded &&
        _runtimeNoticePreferencesLoaded &&
        runtime.preference == LinuxWebKitPreference.automatic &&
        runtime.status != LinuxWebKitStatus.ready &&
        !_runtimeNoticeSuppressed &&
        !_runtimeNoticeDismissedForSession;
  }

  @override
  void initState() {
    super.initState();
    if (_isLinuxHost) {
      _linuxRuntime = LinuxWebKitRuntime.instance
        ..addListener(_linuxRuntimeChanged);
      _loadRuntimeNoticePreference();
    }
  }

  @override
  void dispose() {
    _linuxRuntime?.removeListener(_linuxRuntimeChanged);
    super.dispose();
  }

  void _linuxRuntimeChanged() {
    if (!mounted) return;
    if (_linuxRuntime?.status == LinuxWebKitStatus.ready) {
      _runtimeNoticeDismissedForSession = false;
    }
    setState(() {});
  }

  Future<void> _loadRuntimeNoticePreference() async {
    var suppressed = false;
    try {
      final preferences = await SharedPreferences.getInstance();
      suppressed =
          preferences.getBool('linux.runtime.notice.disabled') ?? false;
    } on Object {
      // A preference backend failure should leave the notice at its default
      // enabled state without preventing entry to the drawing workspace.
    }
    if (!mounted) return;
    setState(() {
      _runtimeNoticeSuppressed = suppressed;
      _runtimeNoticePreferencesLoaded = true;
    });
  }

  Future<void> _openRuntimeHelp() async {
    await _settings.currentState?._showLinuxHelp();
  }

  void _dismissRuntimeNoticeForSession() {
    setState(() => _runtimeNoticeDismissedForSession = true);
  }

  Future<void> _disableRuntimeNotices() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = await preferences.setBool(
        'linux.runtime.notice.disabled',
        true,
      );
      if (!saved) return;
      _syncRuntimeNoticeSuppression(true);
    } on Object {
      // Keep the notice available when persistent opt-out cannot be saved.
    }
  }

  void _syncRuntimeNoticeSuppression(bool suppressed) {
    if (mounted) setState(() => _runtimeNoticeSuppressed = suppressed);
    _settings.currentState?._syncNoticeSuppressed(suppressed);
  }

  void _editorMathModeChanged(bool value) {
    unawaited(
      widget.onMathematicalModeChanged(value).catchError((Object error) {
        debugPrint('Visual Math input preference unavailable: $error');
      }),
    );
  }

  bool _canExitRoot() {
    final files = _files.currentState;
    if (_dataOperation != null || files?._busy == true) return false;
    if (_selectedIndex == 1 && files != null && files._selecting) {
      files._cancelSelection();
      return false;
    }
    return true;
  }

  void _select(int index) {
    if (_opening ||
        _dataOperation != null ||
        _editor.currentState?.renaming == true ||
        _editor.currentState?.saving == true ||
        _files.currentState?._busy == true) {
      return;
    }
    FocusScope.of(context).unfocus();
    if (index != 0) _editor.currentState?.dismissKeyboard();
    setState(() => _selectedIndex = index);
  }

  Future<void> _open(String? name) async {
    FocusScope.of(context).unfocus();
    if (_opening || _dataOperation != null) return;
    setState(() {
      _selectedIndex = 0;
      _opening = true;
    });
    try {
      await _editor.currentState!.openDrawing(name);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _runtimeNotice(BuildContext context) {
    final isEnglish = widget.isEnglish;
    final status = _linuxRuntime!.status;
    final message = switch (status) {
      LinuxWebKitStatus.missingLibrary =>
        isEnglish
            ? 'WebKitGTK 4.1 is missing. Source editing and preview remain available.'
            : '缺少 WebKitGTK 4.1；仍可使用源码编辑和预览。',
      LinuxWebKitStatus.hostUnavailable =>
        isEnglish
            ? 'The Linux WebKit host is unavailable in this build.'
            : '此构建没有可用的 Linux WebKit 宿主。',
      LinuxWebKitStatus.incompatibleAbi =>
        isEnglish
            ? 'The installed WebKitGTK version is incompatible.'
            : '已安装的 WebKitGTK 版本不兼容。',
      LinuxWebKitStatus.libsoupConflict =>
        isEnglish
            ? 'A system library conflict stopped WebKitGTK.'
            : '系统库冲突导致 WebKitGTK 无法启动。',
      LinuxWebKitStatus.dependencyFailure =>
        isEnglish
            ? 'A WebKitGTK dependency is missing or broken.'
            : 'WebKitGTK 依赖缺失或损坏。',
      LinuxWebKitStatus.runtimeFailure =>
        isEnglish
            ? 'The WebKitGTK process stopped unexpectedly.'
            : 'WebKitGTK 进程意外停止。',
      LinuxWebKitStatus.unsupportedPlatform || LinuxWebKitStatus.ready => '',
    };
    if (message.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final text = Text(
              message,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onTertiaryContainer,
              ),
            );
            final icon = Icon(
              Icons.info_outline,
              color: Theme.of(context).colorScheme.onTertiaryContainer,
            );
            final actions = Wrap(
              spacing: 4,
              runSpacing: 0,
              children: [
                TextButton(
                  onPressed: _openRuntimeHelp,
                  child: Text(isEnglish ? 'Help' : '安装帮助'),
                ),
                TextButton(
                  onPressed: _dismissRuntimeNoticeForSession,
                  child: Text(isEnglish ? 'Later' : '稍后'),
                ),
                TextButton(
                  onPressed: _disableRuntimeNotices,
                  child: Text(isEnglish ? "Don't remind me" : '不再提醒'),
                ),
              ],
            );
            final messageRow = Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                icon,
                const SizedBox(width: 10),
                Expanded(child: text),
              ],
            );
            if (constraints.maxWidth < 620) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [messageRow, actions],
              );
            }
            return Row(
              children: [
                icon,
                const SizedBox(width: 10),
                Expanded(child: text),
                const SizedBox(width: 8),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }

  PreferredSizeWidget _drawingBar(BuildContext context, PreferredSizeWidget _) {
    final editor = _editor.currentState!;
    return _DrawingBar(
      editor: editor,
      opening: _opening,
      viewController: editor.widget.options.showViewSelector
          ? null
          : _controller,
      english: widget.isEnglish,
      onOpen: () => _select(1),
      onNew: () => _open(null),
      onRename:
          widget.documentStorage.fileManagement != null &&
              editor.documentName != null
          ? () => editor.renameDrawing(
              (name) => _files.currentState!._copyOrRename(name, rename: true),
            )
          : null,
    );
  }

  List<String> get _destinations => widget.isEnglish
      ? const ['Draw', 'Files', 'Settings']
      : const ['绘图', '文件', '设置'];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= _breakpoint;
    final media = MediaQuery.of(context);
    final height =
        media.size.height - media.padding.vertical - media.viewInsets.bottom;
    final short = height < 360;
    final runtimeNoticeHasRoom =
        height >= 480 && media.viewInsets.bottom == 0 && !_keyboardOpen;
    final titles = _destinations;
    final warning = widget.warningSummary;
    final compactWarning = warning != null && height < 480;
    Widget filesIcon(IconData icon) {
      if (!compactWarning) return Icon(icon);
      return Tooltip(
        message: warning,
        child: Badge(
          label: const Icon(
            Icons.warning_amber_outlined,
            size: 14,
            color: Colors.white,
          ),
          child: Icon(icon),
        ),
      );
    }

    final pages = [
      MathDrawingPage(
        key: _editor,
        controller: _controller,
        canExitRoot: _canExitRoot,
        documentStorage: widget.documentStorage,
        initialMathematicalMode: widget.mathematicalMode,
        onMathematicalModeChanged: _editorMathModeChanged,
        options: MathWorkspaceOptions(
          persistence: const MathWorkspacePersistence(enabled: false),
          resizeToAvoidBottomInset: false,
          appBarBuilder: (context, defaultBar) =>
              short && media.viewInsets.bottom > 0
              ? const PreferredSize(
                  preferredSize: Size.zero,
                  child: SizedBox.shrink(),
                )
              : _drawingBar(context, defaultBar),
          onKeyboardVisibilityChanged: (visible) {
            if (mounted && _keyboardOpen != visible) {
              setState(() => _keyboardOpen = visible);
            }
          },
          showViewSelector: !short,
          presentation: MathWorkspacePresentation(
            reserveFormulaRow: true,
            sideBySide3DTools: short,
            canvasInset: EdgeInsets.zero,
            controlInset: const EdgeInsets.fromLTRB(17, 0, 17, 13),
            showSceneHistoryActions: false,
            labels: widget.isEnglish
                ? _englishAppWorkspaceLabels(
                    translate: _englishFileWorkspaceLabel,
                  )
                : const MathWorkspaceLabels(
                    translate: _chineseFileWorkspaceLabel,
                  ),
            // The outer NavigationRail removes about 80 dp from the workspace;
            // leave enough width for the split layout at 800 dp landscape.
            responsiveBreakpoint: 700,
          ),
        ),
      ),
      _DrawingFileManager(
        key: _files,
        openDrawing: _open,
        editingName: () => _editor.currentState?.documentName,
        fileChanged: (name, replacement) =>
            _editor.currentState?.fileChanged(name, replacement),
        documentStorage: widget.documentStorage,
        isActive: _selectedIndex == 1,
        isEnglish: widget.isEnglish,
        mathematicalMode: widget.mathematicalMode,
        onMathematicalModeChanged: _editorMathModeChanged,
      ),
      _SettingsDestination(
        key: _settings,
        onDataOperation: (operation) =>
            setState(() => _dataOperation = operation),
        onDrawingDeleted: (name) =>
            _editor.currentState?.fileChanged(name, null),
        documentStorage: widget.documentStorage,
        isEnglish: widget.isEnglish,
        isActive: _selectedIndex == 2,
        themeMode: widget.themeMode,
        mathematicalMode: widget.mathematicalMode,
        onThemeModeChanged: widget.onThemeModeChanged,
        onLanguageChanged: widget.onLanguageChanged,
        onMathematicalModeChanged: widget.onMathematicalModeChanged,
        readSavedSettings: widget.readSavedSettings,
        onNoticeSuppressionChanged: _syncRuntimeNoticeSuppression,
        onUpdateStateChanged: () {
          if (mounted) setState(() {});
        },
        releaseFetcher: widget.releaseFetcher,
        downloadFactory: widget.downloadFactory,
        linuxInstallGuideDetector: widget.linuxInstallGuideDetector,
      ),
    ];
    final content = IndexedStack(index: _selectedIndex, children: pages);

    final scaffold = Scaffold(
      appBar: _selectedIndex != 2
          ? null
          : AppBar(title: Text(titles[_selectedIndex])),
      body: SafeArea(
        top: _selectedIndex != 2,
        bottom: false,
        child: Column(
          children: [
            if (_showRuntimeNotice && runtimeNoticeHasRoom)
              _runtimeNotice(context),
            if (_settings.currentState?._updateBanner case final banner?)
              banner,
            if (warning != null && !compactWarning)
              Container(
                width: double.infinity,
                constraints: BoxConstraints(maxHeight: height / 4),
                color: Theme.of(context).colorScheme.errorContainer,
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_outlined),
                      const SizedBox(width: 10),
                      Expanded(child: Text(warning)),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: Row(
                children: [
                  if (wide) ...[
                    NavigationRail(
                      scrollable: true,
                      selectedIndex: _selectedIndex,
                      onDestinationSelected: _select,
                      labelType: NavigationRailLabelType.all,
                      destinations: [
                        NavigationRailDestination(
                          icon: const Icon(Icons.draw_outlined),
                          selectedIcon: const Icon(Icons.draw),
                          label: Text(titles[0]),
                        ),
                        NavigationRailDestination(
                          icon: filesIcon(Icons.folder_outlined),
                          selectedIcon: filesIcon(Icons.folder),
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
      bottomNavigationBar: wide || (_selectedIndex == 0 && _keyboardOpen)
          ? null
          : NavigationBar(
              backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
              indicatorColor: Theme.of(context).colorScheme.secondaryContainer,
              height: short ? 48 : 80,
              labelBehavior: short
                  ? NavigationDestinationLabelBehavior.alwaysHide
                  : null,
              selectedIndex: _selectedIndex,
              onDestinationSelected: _select,
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.draw_outlined),
                  selectedIcon: const Icon(Icons.draw),
                  label: titles[0],
                ),
                NavigationDestination(
                  icon: filesIcon(Icons.folder_outlined),
                  selectedIcon: filesIcon(Icons.folder),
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

    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: _dataOperation != null, child: scaffold),
        if (_dataOperation case final operation?) ...[
          const ModalBarrier(dismissible: false, color: Colors.black54),
          Center(
            child: AlertDialog(
              content: Row(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(switch (operation) {
                      _DataOperation.restore =>
                        widget.isEnglish ? 'Restoring backup…' : '正在恢复备份…',
                      _DataOperation.clear =>
                        widget.isEnglish ? 'Clearing app data…' : '正在清除应用数据…',
                    }),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Demonstrates composing the exported editor, keyboard, parameter controls,
/// and canvas while this example owns the editing and parameter state.
class HostOwnedCompositionPage extends StatefulWidget {
  const HostOwnedCompositionPage({super.key, this.isEnglish = false});

  final bool isEnglish;

  @override
  State<HostOwnedCompositionPage> createState() =>
      _HostOwnedCompositionPageState();
}

class _HostOwnedCompositionPageState extends State<HostOwnedCompositionPage> {
  final _formulaController = TextEditingController(text: 'a*x + b');
  bool _keyboardVisible = true;
  String _committedFormula = 'a*x + b';
  final _formulaKey = GlobalKey<MathFormulaFieldState>();
  final _canvasKey = GlobalKey<MathCanvasState>();
  Map<String, MathParameter> _parameters = {
    'a': MathParameter(value: 1, min: -3, max: 3, step: .1),
    'b': MathParameter(value: 0, min: -5, max: 5, step: .1),
  };
  late Map<String, MathParameter> _committedParameters;
  String? _error;

  @override
  void initState() {
    super.initState();
    _committedParameters = _parameters;
    WidgetsBinding.instance.addPostFrameCallback((_) => _plot());
  }

  @override
  void dispose() {
    _formulaController.dispose();
    super.dispose();
  }

  Future<void> _plot({bool commit = false}) async {
    final available = {..._committedParameters, ..._parameters};
    final source = _formulaController.text.trim();
    final parsed = MathExpression.fromInput(
      source,
      parameterValues: {
        for (final entry in available.entries) entry.key: entry.value.value,
      },
    );
    if (!parsed.isValid) {
      final sourceError = parsed.parseError ?? '无效公式';
      final localizedError = _exampleLabel(widget.isEnglish, sourceError);
      setState(
        () => _error =
            widget.isEnglish &&
                localizedError == sourceError &&
                RegExp(r'[\u4e00-\u9fff]').hasMatch(sourceError)
            ? 'The formula is invalid. Check its syntax.'
            : localizedError,
      );
      return;
    }
    final names = parsed.parameters.where((name) => name != 'x' && name != 'y');
    setState(() {
      _error = null;
      _parameters = {
        for (final name in names) name: available[name] ?? MathParameter(),
      };
      if (commit) {
        _committedFormula = source;
        _committedParameters = _parameters;
      }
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
    _plot(commit: _formulaController.text.trim() == _committedFormula);
  }

  void _cancelFormulaEdit() {
    _formulaController.text = _committedFormula;
    _parameters = _committedParameters;
    _plot();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.isEnglish ? 'Host-owned controls' : '宿主控件组合'),
      actions: [
        if (!_keyboardVisible)
          IconButton(
            tooltip: widget.isEnglish ? 'Expand math keyboard' : '展开数学键盘',
            icon: const Icon(Icons.keyboard),
            onPressed: () => setState(() => _keyboardVisible = true),
          ),
      ],
    ),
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
                    allowModeSwitch: false,
                    showWebView: false,
                    label: widget.isEnglish ? 'Formula' : '公式',
                    onModeChanged: (_) {},
                    onActivate: () {},
                    onChanged: _plot,
                    onSubmitted: () => _plot(commit: true),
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
                  labelResolver: (source) =>
                      _exampleLabel(widget.isEnglish, source),
                  onChanged: _changeParameter,
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: MathCanvas(
            key: _canvasKey,
            labelResolver: (source) => _exampleLabel(widget.isEnglish, source),
          ),
        ),
        if (_keyboardVisible)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: MathKeyboard(
              activeLabel: widget.isEnglish ? 'Formula' : '公式',
              labelResolver: (source) =>
                  _exampleLabel(widget.isEnglish, source),
              supportsStructuredEditing: false,
              onCommand: _command,
              onDismiss: () => setState(() => _keyboardVisible = false),
              onCancel: _cancelFormulaEdit,
              onPlot: () => _plot(commit: true),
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
    appBar: AppBar(
      title: Text(isEnglish ? 'Visual Math examples' : 'Visual Math 示例'),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _ExampleLink(
          title: isEnglish ? 'Files' : '文件',
          subtitle: isEnglish ? 'Open a saved drawing.' : '打开已保存的绘图。',
          page: FilesPage(
            documentStorage: documentStorage,
            isEnglish: isEnglish,
          ),
        ),
        _ExampleLink(
          title: isEnglish ? 'Standalone 2D canvas' : '独立 2D 画布',
          subtitle: isEnglish
              ? 'A graph without the formula editor or 3D workspace.'
              : '不含公式编辑器或 3D 工作区的函数图像。',
          page: Standalone2DExample(isEnglish: isEnglish),
        ),
        _ExampleLink(
          title: isEnglish ? 'Standalone 3D canvas' : '独立 3D 画布',
          subtitle: isEnglish
              ? 'A pure-Flutter 3D canvas embedded by the host.'
              : '由宿主嵌入的纯 Flutter 3D 画布。',
          page: Standalone3DExample(isEnglish: isEnglish),
        ),
        _ExampleLink(
          title: isEnglish ? 'Customized workspace' : '自定义工作区',
          subtitle: isEnglish
              ? 'Host branding, labels, controller, and preferences.'
              : '宿主品牌、标签、控制器与偏好设置。',
          page: CustomizedWorkspaceExample(
            documentStorage: documentStorage,
            isEnglish: isEnglish,
          ),
        ),
        _CapabilitiesCard(isEnglish: isEnglish),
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
  const Standalone2DExample({super.key, this.isEnglish = false});
  final bool isEnglish;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(isEnglish ? '2D only' : '仅 2D')),
    body: SafeArea(
      child: MathCanvas(
        initialExpression: 'sin(x)',
        labelResolver: (source) => _exampleLabel(isEnglish, source),
      ),
    ),
  );
}

class Standalone3DExample extends StatelessWidget {
  const Standalone3DExample({super.key, this.isEnglish = false});
  final bool isEnglish;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(isEnglish ? '3D only' : '仅 3D')),
    body: SafeArea(
      child: MathCanvas3D(
        labelResolver: (source) => _exampleLabel(isEnglish, source),
        constructionFallbackToEnglish: isEnglish,
      ),
    ),
  );
}

class CustomizedWorkspaceExample extends StatefulWidget {
  const CustomizedWorkspaceExample({
    super.key,
    this.documentStorage = const MathDrawingStorage(),
    this.isEnglish = false,
  });

  final MathDrawingStorage documentStorage;
  final bool isEnglish;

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
      presentation: MathWorkspacePresentation(
        labels: widget.isEnglish
            ? MathWorkspaceLabels(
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
                translate: englishWorkspaceLabel,
                fallbackToEnglish: true,
              )
            : const MathWorkspaceLabels(
                pageTitle: '数学工作室',
                addFormula: '添加公式',
                view2D: '图像',
                view3D: '几何',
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
              child: Text(widget.isEnglish ? 'Fit' : '适配'),
            ),
          ),
        ],
      ),
    ),
  );
}

MathWorkspaceLabels _englishAppWorkspaceLabels({
  String pageTitle = 'Graphs',
  String Function(String) translate = englishWorkspaceLabel,
}) => MathWorkspaceLabels(
  pageTitle: pageTitle,
  addFormula: 'Add formula',
  view2D: '2D',
  view3D: '3D',
  removeFormulaTitle: 'Remove formula',
  confirmRemoveFormula: 'Remove formula {index}?',
  selectColorTitle: 'Select color',
  cancel: 'Cancel',
  removeFormula: 'Remove',
  removeFormulaTooltip: 'Remove formula',
  hideFormula: 'Hide formula',
  showFormula: 'Show formula',
  plotFormula: 'Plot',
  hideObject: 'Hide object',
  showObject: 'Show object',
  objectColor: 'Object color',
  renameObject: 'Rename object',
  deleteObjectAction: 'Delete object',
  objectActionsTooltip: 'Object actions for {name}',
  deleteObjectTitle: 'Delete object?',
  deleteObjectConfirmation: 'Delete “{name}”?',
  deleteObjectWithDependentsConfirmation:
      'Delete “{name}” and {count} related objects?',
  save: 'Save',
  undoSceneEdit: 'Undo scene edit',
  redoSceneEdit: 'Redo scene edit',
  fit2DCanvas: 'Fit graph',
  zoomIn: 'Zoom in',
  zoomOut: 'Zoom out',
  formulaLabel: 'Formula {index}',
  formulaColorLabel: 'Formula color {index}',
  translate: translate,
  fallbackToEnglish: true,
);

// Translate additional package-owned canvas and toolbar strings as needed.
// Unmapped text intentionally remains the package's source-language label.
String englishWorkspaceLabel(String source) =>
    const {
      '公式': 'Formula',
      '工具': 'Tools',
      '表格': 'Table',
      '数据': 'Data',
      '分组': 'Groups',
      '搜索工具': 'Search tools',
      '关闭搜索': 'Close search',
      '未找到工具': 'No tools found',
      '清除': 'Clear',
      '快捷操作': 'Shortcuts',
      '适合视图': 'Fit to view',
      '绘制公式': 'Plot formula',
      '添加行': 'Add row',
      '添加列': 'Add column',
      '粘贴表格': 'Paste table',
      '导入 CSV 或 TSV': 'Import CSV or TSV',
      '生成采样': 'Generate samples',
      '采样范围': 'Sampling range',
      '开始': 'Start',
      '结束': 'End',
      '编辑公式': 'Edit formula',
      '撤销': 'Undo',
      '重做': 'Redo',
      '列名称': 'Column name',
      '列名称已存在。': 'A column with this name already exists.',
      '例如：x^2 或 x^2+y^2': 'For example, x^2 or x^2+y^2',
      '请输入有限范围和正数步长。': 'Enter a finite range and a positive step.',
      '请输入有效数字。': 'Enter a valid number.',
      '表格最多 2000 行。': 'Tables can have up to 2,000 rows.',
      '表格最多 32 列。': 'Tables can have up to 32 columns.',
      '导入最多支持 2000 行和 32 列。': 'Import up to 2,000 rows and 32 columns.',
      '粘贴最多支持 2000 行和 32 列。': 'Paste up to 2,000 rows and 32 columns.',
      '采样最多 2000 行，请增大步长。': 'Increase the step to stay within 2,000 rows.',
      '统计': 'Statistics',
      '散点': 'Scatter',
      '回归拟合': 'Regression',
      '频数分布': 'Frequency distribution',
      '函数值分布': 'Function value distribution',
      '高度分布': 'Height distribution',
      '频数': 'Frequency',
      '散点图': 'Scatter plot',
      '回归与拟合': 'Regression and fitting',
      '个样本': 'in sample',
      '个点': 'points',
      '个值': 'values',
      '有效样本': 'valid samples',
      '已跳过空值或无效行': 'Skipped blank or invalid rows',
      '均值': 'Mean',
      '中位数': 'Median',
      '最佳拟合直线': 'Best-fit line',
      '二次回归': 'Quadratic regression',
      '空间最佳拟合直线': '3D best-fit line',
      '平面拟合': 'Plane fit',
      '二次曲面拟合': 'Quadratic surface fit',
      '显示到画布': 'Show on canvas',
      '应用到公式和画布': 'Apply to formula and canvas',
      '撤销数据应用': 'Undo data application',
      '重做数据应用': 'Redo data application',
      '已关联的拟合无法绘制，请检查坐标列、样本数量和量级':
          'Cannot plot the linked fit. Check the axes, sample count and scale.',
      '仅分析前 2000 行、32 列，请缩小表格范围': 'Only the first 2,000 rows and 32 columns are analyzed. Reduce the table range.',
      '请选择坐标列': 'Choose columns for',
      '请在表格中填写所选列的有限数值': 'Enter finite values in the selected table columns.',
      '请补充有效样本，至少需要': 'Minimum valid samples needed',
      '无法唯一拟合，请更换坐标列或增加不同位置的样本': 'For a unique fit, change the axes or add samples at different positions.',
      '当前绘图范围内无法显示曲面，请调整样本量级':
          'Adjust the sample scale to show the surface in this view.',
      '3D 绘图工具': '3D graph tools',
      '分析与测量': 'Analysis and measurement',
      '视图与显示': 'View and display',
      '显示与投影': 'Display and projection',
      '缩放': 'Zoom',
      '绘图工具': 'Graph tools',
      '特征点显示': 'Characteristic points',
      '全部显示': 'Show all',
      '极值点': 'Extrema',
      '局部分析': 'Local analysis',
      'X轴交点': 'X-intercepts',
      'Y轴交点': 'Y-intercepts',
      '图像交点': 'Intersections',
      '零点': 'Zeros',
      '定积分与面积': 'Definite integral and area',
      '完成': 'Done',
      '关闭': 'Close',
      '选择工具': 'Choose tool',
      '暂不支持此语法，请切换源码':
          'This syntax is not supported yet. Switch to source mode.',
      '撤销修改': 'Undo changes',
      '公式编辑器加载失败，可切换到源码继续编辑。': 'The formula editor failed to load. Switch to source mode to continue editing.',
      '常用': 'Common',
      '字母': 'Letters',
      '指数/对数': 'Exponents/logarithms',
      '常量': 'Constants',
      '括号/区间': 'Brackets/intervals',
      '关系': 'Relations',
      '希腊字母': 'Greek letters',
      '希腊变体': 'Greek variants',
      '微积分': 'Calculus',
      '集合/逻辑': 'Sets/logic',
      '矩阵': 'Matrices',
      '箭头': 'Arrows',
      '样式': 'Styles',
      '四则运算、分数、根式与下标': 'Arithmetic, fractions, roots, and subscripts',
      '指数、自然常数 e 与不同底数的对数': 'Powers, Euler’s number e, and logarithms',
      '三角、双曲与其他常用函数': 'Trigonometric, hyperbolic, and other common functions',
      '圆周率、自然常数与常用数值': 'Pi, Euler’s number, and common constants',
      '成对括号、绝对值与区间': 'Paired brackets, absolute values, and intervals',
      '等式、不等式与常用关系符号': 'Equations, inequalities, and common relations',
      '求和、积分、极限与导数': 'Sums, integrals, limits, and derivatives',
      '数集、集合运算与逻辑符号': 'Number sets, set operations, and logic symbols',
      '矩阵、行列式、分段式与行列编辑':
          'Matrices, determinants, piecewise forms, and row editing',
      '方向、映射与带注释的箭头': 'Directions, mappings, and annotated arrows',
      '重音、上下标注与数学字体': 'Accents, annotations, and math fonts',
      'QWERTY 全部 26 个拉丁字母，Shift 切换大小写':
          'All 26 QWERTY Latin letters; Shift changes case',
      '全部 24 个希腊字母，Shift 切换大小写': 'All 24 Greek letters; Shift changes case',
      '常用希腊字母变体': 'Common Greek letter variants',
      '导数与局部性质': 'Derivative and local properties',
      '分析位置': 'Analysis position',
      '数值结果显示在画布左上角；切线与法线会同步绘制。': 'Numerical results appear at the upper left of the canvas; tangent and normal lines are drawn.',
      '定积分（带符号）': 'Definite integral (signed)',
      '曲线与 x 轴围成的面积': 'Area between curve and x-axis',
      '两曲线之间的面积': 'Area between curves',
      '计算类型': 'Calculation type',
      '函数': 'Functions',
      '第二个函数': 'Second function',
      '下限': 'Lower bound',
      '上限': 'Upper bound',
      '计算': 'Calculate',
      '应用': 'Apply',
      '左端点': 'Left endpoint',
      '右端点': 'Right endpoint',
      '定义域端点': 'Domain endpoint',
      '包含左端点；点击改为开区间': 'Include left endpoint; tap to exclude',
      '不包含左端点；点击改为闭区间': 'Exclude left endpoint; tap to include',
      '包含右端点；点击改为开区间': 'Include right endpoint; tap to exclude',
      '不包含右端点；点击改为闭区间': 'Exclude right endpoint; tap to include',
      '空端点表示无界区间；端点支持公式参数。': 'An empty endpoint means an unbounded interval; endpoints support formula parameters.',
      '点击括号切换开闭区间。': 'Tap a bracket to include or exclude the endpoint.',
      '打开端点数学键盘': 'Open endpoint math keyboard',
      '结果：{value}\n估计绝对误差：{error}':
          'Result: {value}\nEstimated absolute error: {error}',
      '积分上下限无效。': 'Integral bounds are invalid.',
      '数值积分设置无效。': 'Numerical integration settings are invalid.',
      '请选择有效的显式函数。': 'Select a valid explicit function.',
      '切线': 'Tangent',
      '极线': 'Polar',
      '共轭径线': 'Conjugate diameter',
      '保存': 'Save',
      '公式操作': 'Formula actions',
      '公式已隐藏': 'Formula hidden',
      '边数：': 'Sides: ',
      '结束工具，返回移动': 'End tool and return to Move',
      '命令：': 'Command: ',
      '剪贴板操作失败：{error}': 'Clipboard operation failed: {error}',
      '公式仍有空槽，请填写后再绘图。':
          'The formula still has empty slots. Fill them in before plotting.',
      '此公式暂不能绘图，编辑内容已保留。':
          'This formula cannot be plotted yet; the current edits were kept.',
      '此公式暂不能绘图，编辑内容已保留。{error}': 'This formula cannot be plotted yet; the current edits were kept. {error}',
      '表达式为空': 'The expression is empty.',
      '无效公式': 'Invalid formula',
      '打开数学键盘': 'Open math keyboard',
      '切换到 LaTeX 输入': 'Switch to LaTeX input',
      '设置定义域': 'Set domain',
      '保存绘图': 'Save drawing',
      '找不到此绘图文件。请选择其他绘图。':
          'This drawing could not be found. Select another drawing.',
      '另存为': 'Save as',
      '原绘图已被移除或更改，请另存为。':
          'The original drawing was removed or changed. Use Save as.',
      '同名绘图已存在': 'A drawing with this name already exists',
      '名称': 'Name',
      '打开绘图': 'Open drawing',
      '放弃': 'Discard',
      '有未保存的更改': 'Unsaved changes',
      '无法读取公式编辑器中的更改。要放弃更改，还是取消后重试？': 'Could not read changes from the formula editor. Discard them, or cancel and try again?',
      '绘图数据无法保存。要放弃更改，还是取消后继续编辑？': 'The drawing could not be saved. Discard changes, or cancel and continue editing?',
      '离开绘图前，如何处理当前更改？':
          'What would you like to do with the current changes before leaving?',
      '打开其他绘图前，如何处理当前更改？': 'What would you like to do with the current changes before opening another drawing?',
      '没有已保存的绘图': 'No saved drawings',
      '继续': 'Continue',
      '要覆盖“{name}”吗？': 'Overwrite “{name}”?',
      '覆盖': 'Overwrite',
      '请输入绘图名称后继续。': 'Enter a drawing name to continue.',
      '使用增减操作切换符号页':
          'Use the increment and decrement controls to change symbol pages',
      '切换到 LaTeX 源码输入': 'Switch to LaTeX source input',
      '切换到数学键盘（内置公式预览）':
          'Switch to the math keyboard with built-in formula preview',
      '切换到系统键盘 / LaTeX 源码': 'Switch to the system keyboard / LaTeX source',
      '切换到数学键盘': 'Switch to the math keyboard',
      '使用数学键盘': 'Use the math keyboard',
      '滑块从最小值按步长递增；最大值不在步长刻度上时，最大值仍可作为最后一个较短步长到达。数值可直接输入。': 'The slider increases from the minimum by the step. If the maximum is off-step, it remains reachable as a shorter final step. Values can also be entered directly.',
      '设置参数': 'Configure parameter',
      '参数变化后，定义域端点或范围无效。':
          'Parameter changes made the domain endpoints or range invalid.',
      '参数当前值使定义域无效，请调整参数范围。': 'The current parameter values make the domain invalid; adjust the parameter range.',
      '定义域表达式无效或下界不小于上界，公式已保留。': 'The domain expression is invalid or its lower bound is not less than its upper bound; the formula was kept.',
      '无法保存绘图：{error}': 'Could not save drawing: {error}',
      '无法保存绘图。': 'Could not save the drawing.',
      '无法打开绘图：{error}': 'Could not open drawing: {error}',
      '无法打开绘图。': 'Could not open the drawing.',
      '此绘图文件版本暂不受支持。请使用兼容版本打开，或选择其他 .vm 文件。': 'This drawing file version is not supported. Open it with a compatible version or choose another .vm file.',
      '此绘图文件包含当前版本不支持的内容。请使用兼容版本打开，或选择其他 .vm 文件。': 'This drawing contains content unsupported by this version. Open it with a compatible version or choose another .vm file.',
      '绘图文件格式无效或已损坏。请重新选择文件，或从备份恢复。': 'The drawing file is invalid or corrupted. Choose another file or restore from a backup.',
      '无法读取公式编辑器中的更改，请重试。':
          'Could not read changes from the formula editor. Try again.',
      '无法读取绘图列表：{error}': 'Could not read the drawing list: {error}',
      '无法读取绘图列表。': 'Could not read the drawing list.',
      '绘图数据无效，无法保存。': 'Drawing data is invalid and cannot be saved.',
      '请先绘制至少一个显式函数，再计算定积分。': 'Plot at least one explicit function before calculating a definite integral.',
      '再点击第二个相交对象': 'Tap the second object to intersect',
      '再点击与之相交的平面或球面': 'Tap the plane or sphere to intersect',
      '再点击目标对象': 'Tap the target object',
      '再点击要附着到的对象': 'Tap the object to attach to',
      '已取消附着': 'Attachment canceled',
      '点已脱离对象': 'Point detached from object',
      '点已附着到对象': 'Point attached to object',
      '请点击现有对象上的位置': 'Tap a position on an existing object',
      '附着关系不能形成循环': 'Attachments cannot form a cycle',
      '这两个对象没有可显示的离散交点':
          'These objects have no discrete intersections to display.',
      '这两个对象没有可显示的交线': 'These objects have no intersection curve to display.',
      '该对象不是封闭立体，无法测量体积': 'This object is not a closed solid, so its volume cannot be measured.',
      '再点击圆或圆锥曲线': 'Tap a circle or conic section',
      '再点击圆锥曲线生成共轭径线': 'Tap a conic section to create a conjugate diameter',
      '再点击圆锥曲线生成极线': 'Tap a conic section to create the polar',
      '对象': 'Object',
      '请先选择一个点': 'Select a point first',
      '请先选择一个点或直线': 'Select a point or line first',
      '请选取圆或圆锥曲线上的点': 'Select a point on a circle or conic section',
      '请选择位于圆锥曲线平面内的直线和具有中心的圆锥曲线':
          'Select a line in the conic plane and a conic with a center',
      '请选择曲线平面内能确定有限极线的点':
          'Select a point in the conic plane that defines a finite polar',
      '源码输入': 'Source input',
      '数学键盘输入': 'Math keyboard input',
      '公式 {index} 定义域': 'Domain of formula {index}',
      '积分区间超出函数 {formula} 的定义域。':
          'The integral interval exceeds the domain of {formula}.',
      '积分下限位于函数 {formula} 未包含的定义域端点。':
          'The lower bound is an excluded endpoint in the domain of {formula}.',
      '积分上限位于函数 {formula} 未包含的定义域端点。':
          'The upper bound is an excluded endpoint in the domain of {formula}.',
      '表达式可能包含未采样的间断或未解析的快速振荡，无法确认区间有效性或误差。{estimate}': 'The expression may contain an unsampled discontinuity or unresolved rapid oscillation; interval validity and error are uncertain. {estimate}',
      '未提供数值估计。': 'No numerical estimate is available.',
      '当前数值仅供参考：{value}': 'Current numerical estimate (for reference): {value}',
      '未达到误差要求。当前估计：{value}\n估计绝对误差：{error}': 'The requested error was not reached. Estimate: {value}\nEstimated absolute error: {error}',
      '函数在区间内包含无效或非有限取值，无法给出可靠结果。': 'The function has invalid or non-finite values in the interval; a reliable result is unavailable.',
      '积分估计超出可表示的数值范围，无法给出有限结果。':
          'The integral estimate exceeds the representable numeric range.',
      '请先输入公式。': 'Enter a formula first.',
      '设置参数 {name}': 'Configure parameter {name}',
      '参数 {name}': 'Parameter {name}',
      '数值': 'Value',
      '最小值': 'Minimum',
      '最大值': 'Maximum',
      '步长': 'Step',
      '选择符号分类': 'Choose symbol category',
      '恢复默认': 'Restore defaults',
      '丢弃未提交更改': 'Discard unsubmitted changes',
      '绘图': 'Plot',
      '光标左移': 'Move cursor left',
      '光标右移': 'Move cursor right',
      '行首': 'Start of line',
      '行尾': 'End of line',
      '退出当前结构': 'Exit current structure',
      'Shift：小写，切换大写': 'Shift: lowercase; switch to uppercase',
      'Shift：大写已开启，切换小写': 'Shift: uppercase enabled; switch to lowercase',
      '小数点': 'Decimal point',
      '平方根': 'Square root',
      '绝对值': 'Absolute value',
      '乘方': 'Power',
      '分数': 'Fraction',
      '加法': 'Addition',
      '幂：进入指数': 'Power: edit the exponent',
      '减法': 'Subtraction',
      '乘法': 'Multiplication',
      '等于': 'Equals',
      '除法': 'Division',
      '乘法（点号）': 'Multiplication (dot)',
      '平方：选区或左侧完整项': 'Square the selection or preceding term',
      '百分比：左侧表达式除以 100': 'Percentage: divide the preceding expression by 100',
      '余数 / 取模': 'Remainder / modulo',
      '自然常数 e': 'Euler’s number e',
      '指数函数 exp（底数 e）': 'Exponential function exp (base e)',
      '自然对数 ln': 'Natural logarithm ln',
      '常用对数（底数 10）': 'Common logarithm (base 10)',
      '二进制对数（底数 2）': 'Binary logarithm (base 2)',
      '指定底数的对数：先填底数': 'Logarithm with specified base: enter the base first',
      '幂：选区或左侧完整项作为底数':
          'Power: use the selection or preceding term as the base',
      '2 的幂': 'Power of 2',
      '10 的幂': 'Power of 10',
      '对数 log（默认自然底数 e）': 'Logarithm log (natural base e by default)',
      '分数：选区放入分子': 'Fraction: place the selection in the numerator',
      '导数撇号：选区或左侧完整项':
          'Derivative prime: apply to the selection or preceding term',
      '圆括号矩阵（2×2）': 'Parenthesized matrix (2×2)',
      '方括号矩阵（2×2）': 'Bracketed matrix (2×2)',
      '无括号矩阵（2×2）': 'Unbracketed matrix (2×2)',
      '行列式（2×2）': 'Determinant (2×2)',
      '双竖线矩阵（2×2）': 'Double-bar matrix (2×2)',
      '分段式：每行填表达式和条件':
          'Piecewise function: enter an expression and condition on each row',
      '在矩阵当前行后加行': 'Add a row after the current matrix row',
      '在矩阵当前列后加列': 'Add a column after the current matrix column',
      '删除矩阵当前行': 'Delete the current matrix row',
      '删除矩阵当前列': 'Delete the current matrix column',
      '右箭头：选区作为上方标注，再填下方标注': 'Right arrow: use the selection as the upper annotation, then enter the lower annotation',
      '左箭头：选区作为上方标注，再填下方标注': 'Left arrow: use the selection as the upper annotation, then enter the lower annotation',
      '闭区间 [a,b]': 'Closed interval [a,b]',
      '开区间 (a,b)': 'Open interval (a,b)',
      '左闭右开区间 [a,b)': 'Left-closed, right-open interval [a,b)',
      '左开右闭区间 (a,b]': 'Left-open, right-closed interval (a,b]',
      '上方标注：选区作为主体': 'Upper annotation: use the selection as the base',
      '下方标注：选区作为主体': 'Lower annotation: use the selection as the base',
      '收起数学键盘': 'Collapse math keyboard',
      '全选、复制、剪切与粘贴': 'Select all, copy, cut, and paste',
      '全选': 'Select all',
      '复制 LaTeX': 'Copy LaTeX',
      '剪切': 'Cut',
      '粘贴公式': 'Paste formula',
      '数学键盘（仅数值）': 'Numeric keyboard',
      '全部符号分类': 'All symbol categories',
      '上一页': 'Previous page',
      '下一页': 'Next page',
      '符号键盘': 'Symbol keyboard',
      '大小写': 'Upper/lower case',
      '全局参数': 'Global parameters',
      '点动参数': 'Nudge parameter',
      '请输入有限的 x 值': 'Enter a finite x value',
      'f({x}) ≈ {value}，f′({x}) ≈ {derivative}':
          'f({x}) ≈ {value}, f′({x}) ≈ {derivative}',
      '该点附近函数值未定义或超出定义域':
          'The function is undefined near this point or outside its domain.',
      '数值样本提示可能存在竖直切线':
          'Numerical samples suggest a possible vertical tangent.',
      '附近采样不稳定，无法可靠估计导数': 'Nearby samples are unstable; the derivative cannot be estimated reliably.',
      '局部极小值': 'Local minimum',
      '局部极大值': 'Local maximum',
      '可能的驻点拐点': 'Possible stationary inflection',
      '选择函数与分析位置': 'Choose a function and analysis position',
      '切线与法线为步长 {step} 的数值估计。':
          'Tangent and normal are numerical estimates with step {step}.',
      '步长 {step} 的样本提示可能存在竖直切线。':
          'Samples with step {step} suggest a possible vertical tangent.',
      '导数未能可靠估计，切线与法线不可用。': 'The derivative could not be estimated reliably; tangent and normal are unavailable.',
      '当前视窗内的采样分类': 'Sampled classifications in the current viewport',
      '{kind}：x ≈ {x}, y ≈ {y}': '{kind}: x ≈ {x}, y ≈ {y}',
      '请输入有限数值，且下限必须小于上限。':
          'Enter finite values with the lower bound less than the upper bound.',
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
      '更多工具': 'More tools',
      '基本工具': 'Basic',
      '显示标签': 'Show labels',
      '隐藏标签': 'Hide labels',
      '标签已显示': 'Labels are visible',
      '标签已隐藏': 'Labels are hidden',
      '已请求切换标签显示': 'Label visibility change requested',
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
    _englishKeyboardTooltip(source) ??
    _englishModelInstruction(source) ??
    _englishToolLabel(source) ??
    _englishDynamicLabel(source);

String? _englishModelInstruction(String source) {
  final translated = ConstructionWorkflow.englishInstruction(source);
  return translated == source ? null : translated;
}

String? _englishKeyboardTooltip(String source) {
  const suffixes = <String, String>{
    '（角度用弧度）': ' (angles are in radians)',
    '（公式排版）': ' (formatted notation)',
  };
  for (final entry in suffixes.entries) {
    if (source.endsWith(entry.key)) {
      return '${source.substring(0, source.length - entry.key.length)}${entry.value}';
    }
  }
  return null;
}

String? _englishToolLabel(String source) {
  const names = <String, String>{
    '移动': 'Move',
    '描点': 'Point',
    '棱锥': 'Pyramid',
    '正六面体': 'Cube',
    '球面(球心与一点)': 'Sphere by point',
    '三点平面': 'Plane by three points',
    '相交曲线': 'Intersection curve',
    '展开图': 'Unfold net',
    '显示/隐藏标签': 'Show or hide labels',
    '显示标签': 'Show labels',
    '隐藏标签': 'Hide labels',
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
    '平面': 'Plane',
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
  for (final info in ToolInfo.all.values) {
    if (info.name == source) return names[info.name] ?? info.name;
    if (info.tooltip == source) {
      final name = names[info.name] ?? info.name;
      return 'Use the $name tool.';
    }
  }
  return null;
}

String _englishDynamicLabel(String source) {
  final row = RegExp(r'^删除第 (\d+) 行$').firstMatch(source);
  if (row != null) return 'Delete row ${row[1]}';
  final column = RegExp(r'^删除 (.+) 列$').firstMatch(source);
  if (column != null) return 'Delete column ${column[1]}';
  final formulaColumn = RegExp(r'^列 (.+) 的公式$').firstMatch(source);
  if (formulaColumn != null) return 'Formula for column ${formulaColumn[1]}';
  final domainLabel = RegExp(r'^公式 (\d+) 定义域$').firstMatch(source);
  if (domainLabel != null) return 'Domain of formula ${domainLabel[1]}';
  for (final (prefix, english) in [
    ('角度 ', 'Angle '),
    ('长度 ', 'Length '),
    ('面积 ', 'Area '),
  ]) {
    if (source.startsWith(prefix))
      return '$english${source.substring(prefix.length)}';
  }
  for (final info in ToolInfo.all.values) {
    if (!source.startsWith(info.name)) continue;
    final suffix = source.substring(info.name.length);
    if (RegExp(r'^\d+$').hasMatch(suffix)) {
      return '${_englishToolLabel(info.name) ?? info.name}$suffix';
    }
  }
  if (source.startsWith('命令：')) {
    return 'Command: ${englishWorkspaceLabel(source.substring('命令：'.length))}';
  }
  if (source.startsWith('无法解析为3D表达式: '))
    return 'Could not parse as a 3D expression: ${source.substring('无法解析为3D表达式: '.length)}';
  if (source.startsWith('设置参数 '))
    return 'Configure parameter ${source.substring('设置参数 '.length)}';
  if (source.startsWith('参数 '))
    return 'Parameter ${source.substring('参数 '.length)}';
  if (source.startsWith('请输入有限数值')) return 'Enter a finite number';
  if (source.startsWith('最大值必须大于最小值'))
    return 'Maximum must be greater than minimum';
  if (source.startsWith('范围过大')) return 'Range is too large; narrow the bounds';
  if (source.startsWith('步长必须大于 0')) return 'Step must be greater than 0';
  if (source.startsWith('步长不能大于参数范围'))
    return 'Step cannot exceed the parameter range';
  if (source.startsWith('步长过小')) return 'Step is too small for this range';
  if (source == '高度移动') return 'Move vertically';
  if (source == '平面移动') return 'Move in plane';
  if (source.startsWith('物体颜色 '))
    return 'Object color ${source.substring('物体颜色 '.length)}';
  final pageMatch = RegExp(r'^第 (\d+) 页，共 (\d+) 页$').firstMatch(source);
  if (pageMatch != null) return 'Page ${pageMatch[1]} of ${pageMatch[2]}';
  return source;
}

String _exampleLabel(bool isEnglish, String source) =>
    isEnglish ? englishWorkspaceLabel(source) : source;

class _CapabilitiesCard extends StatelessWidget {
  const _CapabilitiesCard({required this.isEnglish});
  final bool isEnglish;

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
              isEnglish ? 'Runtime capabilities' : '运行环境能力',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '${isEnglish ? 'MathLive editor' : 'MathLive 编辑器'}: ${capabilities.mathLiveEditor}',
            ),
            Text(
              '${isEnglish ? 'Source editor fallback' : '源码编辑器备用模式'}: ${capabilities.sourceEditorFallback}',
            ),
            Text(
              '${isEnglish ? 'JSXGraph needs external network access' : 'JSXGraph 需要外网'}: '
              '${capabilities.mathCanvasWebViewRequiresNetwork}',
            ),
            Text(
              '${isEnglish ? 'Primary Flutter canvases need network' : '主要 Flutter 画布需要网络'}: '
              '${capabilities.flutterCanvasesRequireNetwork}',
            ),
          ],
        ),
      ),
    );
  }
}
