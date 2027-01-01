part of 'main.dart';

const _backupType = XTypeGroup(
  label: 'Visual Math backup',
  extensions: ['zip'],
  mimeTypes: ['application/zip'],
);
const _acceptPreviewUpdatesKey = 'visual_math_accept_preview_updates';

enum _DataOperation { restore, clear }

class _SettingsDestination extends StatefulWidget {
  const _SettingsDestination({
    super.key,
    required this.documentStorage,
    required this.onDataOperation,
    required this.onDrawingDeleted,
    required this.isEnglish,
    required this.isActive,
    required this.themeMode,
    required this.mathematicalMode,
    required this.onThemeModeChanged,
    required this.onLanguageChanged,
    required this.onMathematicalModeChanged,
    required this.readSavedSettings,
    required this.onNoticeSuppressionChanged,
    required this.onUpdateStateChanged,
    this.releaseFetcher,
    this.downloadFactory,
    this.linuxInstallGuideDetector,
  });

  final MathDrawingStorage documentStorage;
  final ValueChanged<_DataOperation?> onDataOperation;
  final ValueChanged<String> onDrawingDeleted;
  final bool isEnglish;
  final bool isActive;
  final ThemeMode themeMode;
  final bool mathematicalMode;
  final Future<void> Function(ThemeMode) onThemeModeChanged;
  final Future<void> Function(bool) onLanguageChanged;
  final Future<void> Function(bool) onMathematicalModeChanged;
  final Future<VisualMathAppSettings> Function() readSavedSettings;
  final ValueChanged<bool> onNoticeSuppressionChanged;
  final VoidCallback onUpdateStateChanged;
  final Future<GithubReleaseInfo> Function()? releaseFetcher;
  final UpdateDownloadController Function(ReleaseAsset asset)? downloadFactory;
  final LinuxInstallGuide Function()? linuxInstallGuideDetector;

  @override
  State<_SettingsDestination> createState() => _SettingsDestinationState();
}

class _SettingsDestinationState extends State<_SettingsDestination>
    with WidgetsBindingObserver {
  bool _checkingForUpdates = false;
  bool _acceptPreviewUpdates = false;
  bool _confirmedPreviewUpdates = false;
  int _updateGeneration = 0;
  late final Future<void> _previewPreferenceLoaded;
  Future<void> _previewWrites = Future<void>.value();
  bool _managingData = false;
  GithubReleaseInfo? _latestRelease;
  LinuxWebKitRuntime? _linuxRuntime;
  LinuxInstallGuide? _installGuide;
  bool _noticeSuppressed = false;
  bool _checkingLinuxRuntime = false;
  UpdateDownloadController? _updateDownload;
  GithubReleaseInfo? _downloadRelease;
  bool _backgroundDownload = false;
  bool _downloadNoticePending = false;
  bool _downloadWasSuspended = false;
  String? _downloadNotice;
  String? _updateCheckError;
  String? _updateCheckMessage;
  Timer? _downloadNoticeTimer;
  LinuxWebKitStatus? _dialogObservedRuntimeStatus;
  VoidCallback? _updateLinuxHelpDialog;

  bool get _isLinuxHost =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshSavedSettings();
    _previewPreferenceLoaded = _loadPreviewUpdatePreference();
    if (_isLinuxHost) {
      _linuxRuntime = LinuxWebKitRuntime.instance
        ..addListener(_linuxRuntimeChanged);
      _loadLinuxSettings();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkForUpdates(silent: true);
    });
  }

  Future<void> _loadPreviewUpdatePreference() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.reload();
      _confirmedPreviewUpdates =
          preferences.getBool(_acceptPreviewUpdatesKey) ?? false;
    } on Object {
      // Keep stable updates as the safe default when preferences are unavailable.
    }
    if (mounted && _updateGeneration == 0) {
      setState(() => _acceptPreviewUpdates = _confirmedPreviewUpdates);
    }
  }

  void _applyPreviewPreference(bool enabled) {
    setState(() {
      _updateGeneration++;
      _acceptPreviewUpdates = enabled;
      _latestRelease = _updateDownload?.downloading == true
          ? _downloadRelease
          : null;
      _checkingForUpdates = false;
    });
  }

  Future<void> _setAcceptPreviewUpdates(bool enabled) {
    _applyPreviewPreference(enabled);
    final generation = _updateGeneration;
    final pending = _previewWrites.then((_) async {
      await _previewPreferenceLoaded;
      try {
        final preferences = await SharedPreferences.getInstance();
        if (!await preferences.setBool(_acceptPreviewUpdatesKey, enabled)) {
          throw StateError('Could not save preview preference');
        }
        // A superseded write can still be the last successful durable value.
        _confirmedPreviewUpdates = enabled;
      } on Object catch (error) {
        debugPrint('Visual Math preview preference unavailable: $error');
        try {
          final preferences = await SharedPreferences.getInstance();
          await preferences.reload();
          _confirmedPreviewUpdates =
              preferences.getBool(_acceptPreviewUpdatesKey) ?? false;
        } on Object {
          // Keep the last confirmed value if read-back also fails.
        }
        if (mounted && generation == _updateGeneration) {
          _applyPreviewPreference(_confirmedPreviewUpdates);
          if (widget.isActive) {
            _showMessage(
              widget.isEnglish
                  ? 'Could not save this setting. Please try again.'
                  : '无法保存此设置，请重试。',
            );
          }
        }
      }
    });
    // A failed task must not prevent a subsequent preference intent.
    _previewWrites = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    if (mounted && widget.isActive && generation == _updateGeneration) {
      unawaited(_checkForUpdates());
    }
    return pending;
  }

  @override
  void didUpdateWidget(_SettingsDestination oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) _refreshSavedSettings();
  }

  Future<void> _refreshSavedSettings() async {
    try {
      await widget.readSavedSettings();
    } on Object {
      // A backend read failure must not replace the last accepted settings.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _downloadNoticeTimer?.cancel();
    _updateDownload?.removeListener(_downloadChanged);
    _updateDownload?.dispose();
    _linuxRuntime?.removeListener(_linuxRuntimeChanged);
    super.dispose();
  }

  void _downloadChanged() {
    if (!mounted) return;
    var noticeChanged = false;
    final downloadStopped = !_updateDownload!.downloading;
    final downloadFinished =
        _updateDownload!.error != null || _updateDownload!.localPath != null;
    if (downloadStopped) _updateCheckMessage = null;
    if (_backgroundDownload && downloadStopped && !downloadFinished) {
      _backgroundDownload = false;
      _downloadNoticePending = false;
      _downloadWasSuspended = false;
    }
    if (_backgroundDownload && downloadStopped && downloadFinished) {
      _backgroundDownload = false;
      _downloadNotice = _updateDownload!.error == null
          ? (widget.isEnglish
                ? 'Update ${_downloadRelease?.version} is ready'
                : '更新 ${_downloadRelease?.version} 已就绪')
          : (widget.isEnglish
                ? 'Update ${_downloadRelease?.version} download failed'
                : '更新 ${_downloadRelease?.version} 下载失败');
      final isForeground =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      _downloadNoticePending = !isForeground;
      if (isForeground) _scheduleDownloadNoticeDismissal();
      noticeChanged = true;
    }
    setState(() {});
    if (noticeChanged) widget.onUpdateStateChanged();
  }

  bool get _hasUpdate =>
      _latestRelease != null &&
      compareVersions(_latestRelease!.version, visualMathVersion) > 0;

  Widget? get _updateBanner {
    if (_downloadNotice == null || _downloadNoticePending) return null;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Material(
        elevation: 3,
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _openKnownUpdate,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(
              children: [
                Icon(
                  _updateDownload?.error == null
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  color: colors.onSecondaryContainer,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(_downloadNotice!)),
                TextButton(
                  onPressed: _openKnownUpdate,
                  child: Text(
                    _updateDownload?.error == null
                        ? (widget.isEnglish ? 'View' : '查看')
                        : (widget.isEnglish ? 'Retry' : '重试'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _scheduleDownloadNoticeDismissal() {
    _downloadNoticeTimer?.cancel();
    _downloadNoticeTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted) return;
      setState(() => _downloadNotice = null);
      widget.onUpdateStateChanged();
    });
  }

  Future<void> _openKnownUpdate() async {
    _downloadNoticeTimer?.cancel();
    _backgroundDownload = false;
    _downloadNoticePending = false;
    _downloadWasSuspended = false;
    if (_downloadNotice != null) {
      setState(() => _downloadNotice = null);
      widget.onUpdateStateChanged();
    }
    final release = _latestRelease;
    if (release == null) {
      await _checkForUpdates();
      return;
    }
    if (!_hasUpdate) return;
    final asset = currentUpdatePlatform == null
        ? null
        : selectReleaseAsset(
            release.assets,
            platform: currentUpdatePlatform!,
            architecture: currentArchitecture,
          );
    final currentAsset = _updateDownload?.asset;
    final sameAsset = currentAsset == null
        ? asset == null
        : asset != null &&
              currentAsset.name == asset.name &&
              currentAsset.url == asset.url &&
              currentAsset.size == asset.size &&
              currentAsset.sha256 == asset.sha256;
    final activeDownload = _updateDownload?.downloading == true;
    if ((_downloadRelease?.version != release.version || !sameAsset) &&
        !activeDownload) {
      if (_backgroundDownload) {
        _backgroundDownload = false;
        _downloadNoticePending = false;
        _downloadWasSuspended = false;
      }
      _updateDownload?.removeListener(_downloadChanged);
      _updateDownload?.dispose();
      _downloadRelease = release;
      if (asset == null) {
        _updateDownload = null;
      } else {
        _updateDownload =
            (widget.downloadFactory?.call(asset) ??
                  UpdateDownloadController(asset))
              ..addListener(_downloadChanged);
      }
    }
    await showDialog<void>(
      context: context,
      builder: (_) => UpdateDialog(
        release: release,
        isEnglish: widget.isEnglish,
        download: _updateDownload,
        downloadControllerFactory: widget.downloadFactory,
        onBackgroundDownload: () {
          // Publish ownership synchronously so a same-frame completion cannot
          // be mistaken for a foreground finish; only route dismissal waits.
          _backgroundDownload = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
          });
        },
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_backgroundDownload || _downloadNoticePending)
        _downloadWasSuspended = true;
    }
    if (state == AppLifecycleState.resumed &&
        _downloadNoticePending &&
        _downloadWasSuspended) {
      _downloadNoticePending = false;
      _downloadWasSuspended = false;
      _scheduleDownloadNoticeDismissal();
      if (mounted) setState(() {});
      widget.onUpdateStateChanged();
    }
  }

  void _linuxRuntimeChanged() {
    final status = _linuxRuntime?.status;
    if (status != _dialogObservedRuntimeStatus) {
      _dialogObservedRuntimeStatus = status;
      _updateLinuxHelpDialog?.call();
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadLinuxSettings() async {
    SharedPreferences? preferences;
    try {
      preferences = await SharedPreferences.getInstance();
    } on Object {
      // Runtime help remains usable if preferences are unavailable.
    }
    final guide = _detectLinuxInstallGuide();
    if (!mounted) return;
    setState(() {
      try {
        _noticeSuppressed =
            preferences?.getBool('linux.runtime.notice.disabled') ?? false;
      } on Object {
        _noticeSuppressed = false;
      }
      _installGuide = guide;
    });
  }

  Future<void> _savePreference(Future<void> Function() save) async {
    try {
      await save();
    } on Object {
      // Earlier queued writes may have changed the app locale.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !widget.isActive) return;
      _showMessage(
        widget.isEnglish
            ? 'Could not save this setting. Please try again.'
            : '无法保存此设置，请重试。',
      );
    }
  }

  Future<void> _setLinuxPreference(LinuxWebKitPreference preference) async {
    await _linuxRuntime?.setPreference(preference);
  }

  Future<void> _refreshLinuxRuntime({bool showMessage = true}) async {
    final runtime = _linuxRuntime;
    if (runtime == null || _checkingLinuxRuntime) return;
    setState(() => _checkingLinuxRuntime = true);
    try {
      runtime.refresh();
      final guide = _detectLinuxInstallGuide();
      if (mounted) setState(() => _installGuide = guide);
      if (mounted && showMessage) {
        final ready = runtime.status == LinuxWebKitStatus.ready;
        _showMessage(
          widget.isEnglish
              ? (ready
                    ? 'WebKitGTK 4.1 is available. Automatic mode can use it now; restart the app only if it remains unavailable.'
                    : 'WebKitGTK 4.1 is still unavailable. Review the detected system package or use the basic preview.')
              : (ready
                    ? '已检测到 WebKitGTK 4.1；自动模式现在可以使用。如仍不可用，请重启应用。'
                    : '仍未检测到可用的 WebKitGTK 4.1。请检查系统依赖，或使用基础预览。'),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingLinuxRuntime = false);
    }
  }

  Future<void> _setNoticeSuppressed(bool suppressed) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!await preferences.setBool(
        'linux.runtime.notice.disabled',
        suppressed,
      )) {
        return;
      }
    } on Object {
      return;
    }
    if (mounted) {
      setState(() => _noticeSuppressed = suppressed);
      widget.onNoticeSuppressionChanged(suppressed);
    }
  }

  LinuxInstallGuide _detectLinuxInstallGuide() =>
      widget.linuxInstallGuideDetector?.call() ?? detectLinuxInstallGuide();

  void _syncNoticeSuppressed(bool suppressed) {
    if (mounted) setState(() => _noticeSuppressed = suppressed);
  }

  Future<void> _showLinuxHelp() async {
    final runtime = _linuxRuntime;
    final guide = _installGuide ?? _detectLinuxInstallGuide();
    if (!mounted) return;
    setState(() => _installGuide = guide);
    final isEnglish = widget.isEnglish;
    String? dialogFeedback;
    String? commandFeedback;
    String? commandFeedbackFor;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: LayoutBuilder(
          builder: (context, constraints) => ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 620,
              maxHeight: MediaQuery.sizeOf(context).height * .88,
            ),
            child: StatefulBuilder(
              builder: (context, setDialogState) {
                _dialogObservedRuntimeStatus = _linuxRuntime?.status;
                _updateLinuxHelpDialog = () {
                  if (mounted) {
                    setDialogState(() => dialogFeedback = null);
                  }
                };
                final currentGuide = _installGuide ?? guide;
                if (commandFeedbackFor != currentGuide.command) {
                  commandFeedbackFor = currentGuide.command;
                  commandFeedback = null;
                }
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.widgets_outlined),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isEnglish ? 'Linux runtime help' : 'Linux 运行环境帮助',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          IconButton(
                            tooltip: isEnglish ? 'Close' : '关闭',
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _runtimeStatusChip(runtime, isEnglish),
                      const SizedBox(height: 12),
                      Text(
                        isEnglish
                            ? 'Automatic mode reuses compatible WebKitGTK 4.1. You decide whether to run any installation command.'
                            : '自动模式会复用兼容的 WebKitGTK 4.1。安装命令由你自行决定是否执行。',
                      ),
                      const SizedBox(height: 16),
                      Text(
                        isEnglish
                            ? 'Suggested action · ${currentGuide.nameFor(true)}'
                            : '建议操作 · ${currentGuide.nameFor(false)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      if (runtime?.status == LinuxWebKitStatus.missingLibrary &&
                          currentGuide.command != null) ...[
                        Text(
                          isEnglish
                              ? 'Copy this command, review it, then run it yourself in a terminal:'
                              : '复制以下命令，确认内容后自行在终端中运行：',
                        ),
                        const SizedBox(height: 8),
                        _copyableCommand(
                          context,
                          currentGuide.command!,
                          isEnglish: isEnglish,
                          onResult: (message) {
                            if ((_installGuide ?? guide).command ==
                                currentGuide.command) {
                              setDialogState(() {
                                commandFeedbackFor = currentGuide.command;
                                commandFeedback = message;
                              });
                            }
                          },
                        ),
                        if (commandFeedback != null) ...[
                          const SizedBox(height: 6),
                          Semantics(
                            liveRegion: true,
                            key: const ValueKey('linux-command-copy-feedback'),
                            child: Text(commandFeedback!),
                          ),
                        ],
                      ] else
                        Text(
                          isEnglish
                              ? (runtime?.status == LinuxWebKitStatus.ready
                                    ? 'The runtime is ready. No installation is needed.'
                                    : runtime?.status ==
                                          LinuxWebKitStatus.missingLibrary
                                    ? 'No verified command is available for this distribution or build. Find WebKitGTK 4.1 in your distribution package catalog (or ask the sandboxed build provider), then recheck.'
                                    : 'No safe system install command can be suggested for this runtime state. Check that the app has its Linux WebKitGTK host and that its ABI is compatible. A package install will not fix a broken or conflicting runtime.')
                              : (runtime?.status == LinuxWebKitStatus.ready
                                    ? '运行环境已就绪，无需安装。'
                                    : runtime?.status ==
                                          LinuxWebKitStatus.missingLibrary
                                    ? '此发行版或构建没有可核验的命令。请在发行版软件包目录（或沙盒版提供方）查找 WebKitGTK 4.1，随后重新检测。'
                                    : '当前状态无法安全地给出系统安装命令。请确认应用包含 Linux WebKitGTK 宿主且 ABI 兼容；安装系统包不能修复损坏或冲突的运行环境。'),
                        ),
                      const SizedBox(height: 16),
                      Text(
                        isEnglish ? 'Available routes' : '可用方案',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      _routeDescription(
                        Icons.recycling_outlined,
                        isEnglish ? 'Reuse WebKitGTK' : '复用 WebKitGTK',
                        _systemRouteStatus(runtime, currentGuide, isEnglish),
                        isEnglish
                            ? 'Enables structured editing and the standalone canvas.'
                            : '支持结构化公式编辑和独立画布。',
                      ),
                      _routeDescription(
                        Icons.inventory_2_outlined,
                        isEnglish ? 'DEB package' : 'DEB 安装包',
                        isEnglish ? 'Check this release' : '查看当前发行版',
                        isEnglish
                            ? 'The package manager can resolve declared system dependencies when installing.'
                            : '安装时由包管理器解析声明的系统依赖。',
                      ),
                      _routeDescription(
                        Icons.archive_outlined,
                        isEnglish ? 'Portable / sandboxed builds' : '便携版 / 沙盒版',
                        isEnglish ? 'Build dependent' : '取决于构建',
                        isEnglish
                            ? 'ZIP and AppImage reuse system WebKitGTK. Flatpak supplies it through a shared GNOME runtime. Check the release for available downloads.'
                            : 'ZIP 和 AppImage 复用系统 WebKitGTK。Flatpak 通过共享的 GNOME 运行环境提供组件。可下载的版本以发布页为准。',
                      ),
                      _routeDescription(
                        Icons.edit_note_outlined,
                        isEnglish ? 'Basic preview' : '基础预览',
                        (runtime?.preference == LinuxWebKitPreference.basic ||
                                (runtime?.preference ==
                                        LinuxWebKitPreference.automatic &&
                                    runtime?.status !=
                                        LinuxWebKitStatus.ready &&
                                    widget.mathematicalMode))
                            ? (isEnglish ? 'In use' : '正在使用')
                            : (isEnglish ? 'Available' : '可用'),
                        isEnglish
                            ? 'Works without WebKitGTK for source editing and offline graph preview; structured math editing is unavailable.'
                            : '无需 WebKitGTK，可输入源码并离线预览图像；不提供结构化公式编辑。',
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _checkingLinuxRuntime
                                ? null
                                : () async {
                                    await _refreshLinuxRuntime(
                                      showMessage: false,
                                    );
                                    if (context.mounted) {
                                      setDialogState(() {
                                        final ready =
                                            _linuxRuntime?.status ==
                                            LinuxWebKitStatus.ready;
                                        dialogFeedback = isEnglish
                                            ? (ready
                                                  ? 'WebKitGTK 4.1 is available.'
                                                  : 'Still unavailable. Review the runtime status and save work before restarting.')
                                            : (ready
                                                  ? 'WebKitGTK 4.1 已可用。'
                                                  : '仍不可用。请检查运行环境状态，并在重启前保存工作。');
                                      });
                                    }
                                  },
                            icon: _checkingLinuxRuntime
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.refresh),
                            label: Text(isEnglish ? 'Recheck runtime' : '重新检测'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _copyText(
                              context,
                              'https://github.com/JohnXu22786/visual-math/releases',
                              success: isEnglish
                                  ? 'Release link copied.'
                                  : '已复制发行版页面链接。',
                              failure: isEnglish
                                  ? 'Could not copy the link.'
                                  : '无法复制链接。',
                              onResult: (message) => setDialogState(
                                () => dialogFeedback = message,
                              ),
                            ),
                            icon: const Icon(Icons.link),
                            label: Text(
                              isEnglish
                                  ? 'Copy release help link'
                                  : '复制发行版帮助链接',
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            child: Text(isEnglish ? 'Done' : '完成'),
                          ),
                        ],
                      ),
                      if (dialogFeedback != null) ...[
                        const SizedBox(height: 8),
                        Semantics(
                          liveRegion: true,
                          child: Text(dialogFeedback!),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    _updateLinuxHelpDialog = null;
    _dialogObservedRuntimeStatus = null;
  }

  Future<void> _copyText(
    BuildContext context,
    String value, {
    required String success,
    required String failure,
    ValueChanged<String>? onResult,
  }) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (!context.mounted) return;
      onResult?.call(success);
      if (onResult == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(success)));
      }
    } on Object {
      if (!context.mounted) return;
      onResult?.call(failure);
      if (onResult == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failure)));
      }
    }
  }

  Widget _runtimeStatusChip(LinuxWebKitRuntime? runtime, bool isEnglish) {
    final ready = runtime?.status == LinuxWebKitStatus.ready;
    final basic = runtime?.preference == LinuxWebKitPreference.basic;
    final icon = basic
        ? Icons.edit_note_outlined
        : ready
        ? Icons.check_circle_outline
        : Icons.warning_amber_outlined;
    final label = basic
        ? (isEnglish ? 'Basic mode selected' : '已选择基础模式')
        : ready
        ? (isEnglish ? 'WebKitGTK 4.1 available' : 'WebKitGTK 4.1 可用')
        : (isEnglish ? 'Full runtime unavailable' : '完整运行环境不可用');
    return Chip(avatar: Icon(icon, size: 18), label: Text(label));
  }

  Widget _copyableCommand(
    BuildContext context,
    String command, {
    required bool isEnglish,
    ValueChanged<String>? onResult,
  }) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: SelectableText(
            command,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ),
        IconButton(
          tooltip: isEnglish ? 'Copy command' : '复制命令',
          onPressed: () => _copyText(
            context,
            command,
            success: isEnglish ? 'Command copied.' : '已复制安装命令。',
            failure: isEnglish ? 'Could not copy command.' : '无法复制命令。',
            onResult: onResult,
          ),
          icon: const Icon(Icons.copy),
        ),
      ],
    ),
  );

  String _systemRouteStatus(
    LinuxWebKitRuntime? runtime,
    LinuxInstallGuide guide,
    bool isEnglish,
  ) {
    if (runtime?.status == LinuxWebKitStatus.ready) {
      return runtime?.preference == LinuxWebKitPreference.automatic
          ? (widget.mathematicalMode
                ? (isEnglish ? 'Installed · in use' : '已安装 · 正在使用')
                : (isEnglish
                      ? 'Installed · text input selected'
                      : '已安装 · 当前选择文本输入'))
          : (isEnglish ? 'Installed' : '已安装');
    }
    if (runtime?.status == LinuxWebKitStatus.missingLibrary &&
        guide.command != null) {
      return isEnglish ? 'Can install' : '可安装';
    }
    return isEnglish ? 'Unavailable' : '不可用';
  }

  Widget _routeDescription(
    IconData icon,
    String title,
    String status,
    String details,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.circle, size: 10),
                    label: Text(status),
                  ),
                ],
              ),
              Text(details),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _preferenceSelector<T extends Object>({
    required List<ButtonSegment<T>> segments,
    required T selected,
    required ValueChanged<T> onChanged,
    required double labelWidth,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // The first web layout can measure fallback fonts before CJK
          // glyphs load. Reserve room for the label, checkmark and padding.
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final segmentWidth = constraints.maxWidth / segments.length;
          return SizedBox(
            width: double.infinity,
            child: SegmentedButton<T>(
              direction: segmentWidth >= 54 + labelWidth * scale
                  ? Axis.horizontal
                  : Axis.vertical,
              segments: segments,
              selected: {selected},
              onSelectionChanged: (selection) => onChanged(selection.first),
            ),
          );
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isEnglish = widget.isEnglish;
    final theme = Theme.of(context);
    final updateSubtitle =
        _updateCheckError ??
        _updateCheckMessage ??
        (_checkingForUpdates
            ? (isEnglish ? 'Checking for updates…' : '正在检查更新…')
            : (_hasUpdate
                  ? (isEnglish
                        ? 'Update ${_latestRelease!.version} available'
                        : '发现新版本 ${_latestRelease!.version}')
                  : (_updateDownload?.downloading == true
                        ? (isEnglish ? 'Downloading update…' : '正在下载更新…')
                        : (_updateDownload?.localPath != null
                              ? (isEnglish
                                    ? 'Update ready to install'
                                    : '更新已就绪，可安装')
                              : (isEnglish
                                    ? 'Current version v$visualMathVersion'
                                    : '当前版本 v$visualMathVersion')))));
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        _sectionHeader(theme, isEnglish ? 'General' : '通用'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _settingHeader(
                Icons.translate,
                isEnglish ? 'Language' : '语言',
                isEnglish ? 'Select display language' : '选择显示语言',
                theme,
              ),
              _preferenceSelector<bool>(
                labelWidth: 64,
                segments: const [
                  ButtonSegment(value: false, label: Text('中文')),
                  ButtonSegment(value: true, label: Text('English')),
                ],
                selected: isEnglish,
                onChanged: (value) =>
                    _savePreference(() => widget.onLanguageChanged(value)),
              ),
              const Divider(height: 1),
              _settingHeader(
                Icons.palette_outlined,
                isEnglish ? 'Appearance' : '外观',
                isEnglish ? 'Choose a theme' : '选择主题',
                theme,
              ),
              _preferenceSelector<ThemeMode>(
                labelWidth: 58,
                segments: [
                  ButtonSegment(
                    value: ThemeMode.system,
                    label: Text(isEnglish ? 'System' : '跟随系统'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    label: Text(isEnglish ? 'Light' : '浅色'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    label: Text(isEnglish ? 'Dark' : '深色'),
                  ),
                ],
                selected: widget.themeMode,
                onChanged: (value) =>
                    _savePreference(() => widget.onThemeModeChanged(value)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _sectionHeader(theme, isEnglish ? 'Input' : '输入'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _settingHeader(
                Icons.functions,
                isEnglish ? 'Math input' : '数学输入',
                isEnglish ? 'Choose the formula editing mode' : '选择公式编辑方式',
                theme,
              ),
              _preferenceSelector<bool>(
                labelWidth: 84,
                segments: [
                  ButtonSegment(
                    value: true,
                    label: Text(isEnglish ? 'Math editor' : '数学编辑器'),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text(isEnglish ? 'Text input' : '文本输入'),
                  ),
                ],
                selected: widget.mathematicalMode,
                onChanged: (value) => _savePreference(
                  () => widget.onMathematicalModeChanged(value),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        if (_isLinuxHost && _linuxRuntime != null) ...[
          _sectionHeader(theme, isEnglish ? 'Linux runtime' : 'Linux 运行环境'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _settingHeader(
                  Icons.widgets_outlined,
                  isEnglish ? 'Math editor runtime' : '公式编辑运行环境',
                  _linuxRuntimeSummary(isEnglish),
                  theme,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: SegmentedButton<LinuxWebKitPreference>(
                    segments: [
                      ButtonSegment(
                        value: LinuxWebKitPreference.automatic,
                        icon: const Icon(Icons.auto_awesome),
                        label: Text(isEnglish ? 'Automatic' : '自动'),
                      ),
                      ButtonSegment(
                        value: LinuxWebKitPreference.basic,
                        icon: const Icon(Icons.edit_note),
                        label: Text(isEnglish ? 'Basic preview' : '基础预览'),
                      ),
                    ],
                    selected: {_linuxRuntime!.preference},
                    onSelectionChanged: (selection) =>
                        _setLinuxPreference(selection.first),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    _linuxRuntime!.status == LinuxWebKitStatus.ready
                        ? Icons.check_circle_outline
                        : Icons.warning_amber_outlined,
                    color: theme.colorScheme.primary,
                  ),
                  title: Text(
                    isEnglish ? 'WebKitGTK 4.1 status' : 'WebKitGTK 4.1 状态',
                  ),
                  subtitle: Text(_linuxStatusSummary(isEnglish)),
                  trailing: const Icon(Icons.info_outline),
                  onTap: _showLinuxHelp,
                ),
                const Divider(height: 1),
                Wrap(
                  alignment: WrapAlignment.start,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: _checkingLinuxRuntime
                          ? null
                          : _refreshLinuxRuntime,
                      icon: _checkingLinuxRuntime
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh),
                      label: Text(isEnglish ? 'Recheck' : '重新检测'),
                    ),
                    TextButton.icon(
                      onPressed: _showLinuxHelp,
                      icon: const Icon(Icons.help_outline),
                      label: Text(isEnglish ? 'Install help' : '安装帮助'),
                    ),
                    if (_noticeSuppressed)
                      TextButton.icon(
                        onPressed: () => _setNoticeSuppressed(false),
                        icon: const Icon(Icons.notifications_active_outlined),
                        label: Text(isEnglish ? 'Restore notices' : '恢复提醒'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
        _sectionHeader(theme, isEnglish ? 'Developer' : '开发者'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.code, color: theme.colorScheme.primary),
                title: Text(isEnglish ? 'Developer examples' : '开发者示例'),
                subtitle: Text(
                  isEnglish
                      ? 'Explore the Visual Math components'
                      : '探索 Visual Math 组件',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ExampleMenu(
                      documentStorage: widget.documentStorage,
                      isEnglish: isEnglish,
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                key: const ValueKey('host-owned-composition'),
                leading: Icon(
                  Icons.widgets_outlined,
                  color: theme.colorScheme.primary,
                ),
                title: Text(
                  isEnglish ? 'Host-owned controls demo' : '宿主控件组合示例',
                ),
                subtitle: Text(
                  isEnglish
                      ? 'Explore host-controlled formula and parameter inputs'
                      : '查看由宿主控制的公式与参数输入',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        HostOwnedCompositionPage(isEnglish: isEnglish),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _sectionHeader(theme, isEnglish ? 'Data' : '数据'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _settingHeader(
                Icons.backup_outlined,
                isEnglish ? 'Backup and restore' : '备份与恢复',
                isEnglish
                    ? 'Save or share drawings and app settings in a ZIP file'
                    : '将绘图和应用设置保存或分享为 ZIP 文件',
                theme,
              ),
              ListTile(
                key: const ValueKey('settings-export-backup'),
                leading: const Icon(Icons.file_download_outlined),
                title: Text(isEnglish ? 'Export backup' : '导出备份'),
                onTap: _managingData ? null : _exportBackup,
              ),
              const Divider(height: 1),
              ListTile(
                key: const ValueKey('settings-restore-backup'),
                leading: const Icon(Icons.file_upload_outlined),
                title: Text(isEnglish ? 'Restore backup' : '恢复备份'),
                onTap: _managingData ? null : _restoreBackup,
              ),
              const Divider(height: 1),
              ListTile(
                key: const ValueKey('settings-clear-data'),
                leading: Icon(
                  Icons.delete_outline,
                  color: theme.colorScheme.error,
                ),
                title: Text(
                  isEnglish ? 'Clear drawings and settings' : '清除绘图和设置',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                onTap: _managingData ? null : _confirmClearData,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _sectionHeader(theme, isEnglish ? 'About' : '关于'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  children: [
                    Image.asset(
                      'assets/brand/visual-math-app-icon.png',
                      width: 48,
                      height: 48,
                      semanticLabel: 'Visual Math',
                    ),
                    const SizedBox(height: 8),
                    Text('Visual Math', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      'v$visualMathVersion',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: _checkingForUpdates
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        Icons.system_update_alt,
                        color: _updateCheckError == null
                            ? theme.colorScheme.primary
                            : theme.colorScheme.error,
                      ),
                title: Text(isEnglish ? 'Check for updates' : '检查更新'),
                subtitle: _updateDownload?.downloading == true
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            updateSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _updateDownload!.verifying
                                ? (isEnglish
                                      ? 'Verifying package…'
                                      : '正在校验安装包…')
                                : _updateDownload!.total == null
                                ? (isEnglish
                                      ? '${_formatUpdateBytes(_updateDownload!.received)} downloaded'
                                      : '已下载 ${_formatUpdateBytes(_updateDownload!.received)}')
                                : '${(_updateDownload!.progress * 100).floor()}% · ${_formatUpdateBytes(_updateDownload!.received)} / ${_formatUpdateBytes(_updateDownload!.total!)}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 5),
                          LinearProgressIndicator(
                            value: _updateDownload!.total == null
                                ? null
                                : _updateDownload!.progress,
                          ),
                        ],
                      )
                    : Text(updateSubtitle),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_hasUpdate)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 108),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            'v${_latestRelease!.version}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ),
                    IconButton(
                      tooltip: isEnglish ? 'Check again' : '重新检查',
                      onPressed: _checkingForUpdates
                          ? null
                          : () => _checkForUpdates(),
                      icon: const Icon(Icons.refresh),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: _checkingForUpdates
                    ? null
                    : (_hasUpdate
                          ? _openKnownUpdate
                          : () => _checkForUpdates()),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  Icons.science,
                  color: _acceptPreviewUpdates ? Colors.orange : Colors.grey,
                ),
                title: Text(isEnglish ? 'Preview Updates' : '接收预览版'),
                subtitle: Text(
                  isEnglish
                      ? 'Enable checks for preview releases'
                      : '开启后可检查预览版更新',
                ),
                trailing: Switch(
                  value: _acceptPreviewUpdates,
                  activeThumbColor: Colors.orange,
                  onChanged: _setAcceptPreviewUpdates,
                ),
                onTap: () => _setAcceptPreviewUpdates(!_acceptPreviewUpdates),
              ),
              const Divider(height: 1),
              _aboutLink(
                icon: Icons.link,
                title: isEnglish ? 'Project homepage' : '项目主页',
                subtitle: 'github.com/JohnXu22786/visual-math',
                theme: theme,
                onTap: () => _openUrl(
                  Uri.parse('https://github.com/JohnXu22786/visual-math'),
                ),
              ),
              const Divider(height: 1),
              _aboutLink(
                icon: Icons.bug_report_outlined,
                title: isEnglish ? 'Feedback' : '问题反馈',
                subtitle: isEnglish ? 'GitHub Issues' : '提交问题或建议',
                theme: theme,
                onTap: () => _openUrl(
                  Uri.parse(
                    'https://github.com/JohnXu22786/visual-math/issues',
                  ),
                ),
              ),
              const Divider(height: 1),
              _aboutLink(
                icon: Icons.description_outlined,
                title: isEnglish ? 'Open-source license' : '开源协议',
                subtitle: 'GNU Affero General Public License v3.0',
                theme: theme,
                onTap: () => _openUrl(
                  Uri.parse(
                    'https://github.com/JohnXu22786/visual-math/blob/main/LICENSE',
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  Icons.article_outlined,
                  color: theme.colorScheme.primary,
                ),
                title: Text(isEnglish ? 'Third-party licenses' : '第三方许可'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Visual Math',
                  applicationVersion: visualMathVersion,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionHeader(ThemeData theme, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      title,
      style: theme.textTheme.titleMedium?.copyWith(
        color: theme.colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _settingHeader(
    IconData icon,
    String title,
    String subtitle,
    ThemeData theme,
  ) => ListTile(
    leading: Icon(icon, color: theme.colorScheme.primary),
    title: Text(title),
    subtitle: Text(subtitle),
  );

  Widget _aboutLink({
    required IconData icon,
    required String title,
    required String subtitle,
    required ThemeData theme,
    required VoidCallback onTap,
  }) => ListTile(
    leading: Icon(icon, color: theme.colorScheme.primary),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.open_in_new, size: 18),
    onTap: onTap,
  );

  String _linuxStatusSummary(bool isEnglish) {
    final runtime = _linuxRuntime;
    if (runtime == null)
      return isEnglish ? 'Not a Linux host.' : '当前设备不是 Linux。';
    if (runtime.preference == LinuxWebKitPreference.basic) {
      return isEnglish
          ? (runtime.status == LinuxWebKitStatus.ready
                ? 'Basic preview is selected. WebKitGTK is available; switch to Automatic to use the embedded editor.'
                : 'Basic preview is selected. The full editor is unavailable until WebKitGTK is repaired and rechecked.')
          : (runtime.status == LinuxWebKitStatus.ready
                ? '当前使用基础预览。WebKitGTK 已可用；切回“自动”即可使用内嵌编辑器。'
                : '当前使用基础预览。修复并重新检测 WebKitGTK 后，才能使用完整编辑器。');
    }
    return switch (runtime.status) {
      LinuxWebKitStatus.ready =>
        isEnglish
            ? (widget.mathematicalMode
                  ? 'Available and in use. No installation is needed.'
                  : 'Available; text input is selected. No installation is needed.')
            : (widget.mathematicalMode
                  ? '已检测到并正在使用；无需安装。'
                  : '已检测到；当前选择文本输入，无需安装。'),
      LinuxWebKitStatus.missingLibrary =>
        isEnglish
            ? (_installGuide?.command != null
                  ? (widget.mathematicalMode
                        ? 'Library missing; basic preview is in use. Open install help for a detected system package command.'
                        : 'Library missing; text input is selected. Open install help for a detected system package command.')
                  : 'Library missing; no safe command is available for this distribution or build. Open install help.')
            : (_installGuide?.command != null
                  ? (widget.mathematicalMode
                        ? '缺少运行库；当前使用基础预览。打开安装帮助查看适用于此发行版的系统命令。'
                        : '缺少运行库；当前选择文本输入。打开安装帮助查看适用于此发行版的系统命令。')
                  : '缺少运行库；此发行版或构建没有可安全建议的命令，请打开安装帮助。'),
      LinuxWebKitStatus.hostUnavailable =>
        isEnglish
            ? 'Linux WebKit host is unavailable in this app build.'
            : '此应用构建未提供可用的 Linux WebKit 宿主。',
      LinuxWebKitStatus.incompatibleAbi =>
        isEnglish
            ? 'The installed WebKitGTK ABI is incompatible.'
            : '已安装的 WebKitGTK ABI 不兼容。',
      LinuxWebKitStatus.libsoupConflict =>
        isEnglish
            ? 'A libsoup version conflict prevents WebKitGTK from loading.'
            : 'libsoup 版本冲突，WebKitGTK 无法加载。',
      LinuxWebKitStatus.dependencyFailure =>
        isEnglish
            ? 'WebKitGTK has missing or broken dependencies.'
            : 'WebKitGTK 依赖缺失或损坏。',
      LinuxWebKitStatus.runtimeFailure =>
        isEnglish
            ? 'The WebKitGTK process failed. Recheck after repairing the runtime.'
            : 'WebKitGTK 进程异常；修复运行环境后请重新检测。',
      LinuxWebKitStatus.unsupportedPlatform =>
        isEnglish
            ? 'Linux WebKitGTK is not used on this platform.'
            : '此平台不使用 Linux WebKitGTK。',
    };
  }

  String _linuxRuntimeSummary(bool isEnglish) {
    final runtime = _linuxRuntime;
    if (runtime?.preference == LinuxWebKitPreference.basic) {
      return isEnglish
          ? 'Basic source editor and offline preview are selected by you.'
          : '你已选择基础源码编辑和离线预览。';
    }
    return runtime?.status == LinuxWebKitStatus.ready
        ? (isEnglish
              ? (widget.mathematicalMode
                    ? 'Automatic mode uses the compatible embedded runtime.'
                    : 'WebKitGTK is ready; your selected text input mode is active.')
              : (widget.mathematicalMode
                    ? '自动模式正在使用兼容的内嵌运行环境。'
                    : 'WebKitGTK 已就绪；当前选择文本输入模式。'))
        : (isEnglish
              ? 'Automatic mode keeps the source editor and preview available.'
              : '自动模式保留源码编辑和预览。');
  }

  Future<void> _exportBackup() async {
    setState(() => _managingData = true);
    try {
      final names = await widget.documentStorage.listNames();
      final drawings = <MathDrawingDocument>[];
      for (final name in names) {
        final drawing = await widget.documentStorage.load(name);
        if (drawing == null) {
          throw FormatException('Could not read drawing "$name".');
        }
        drawings.add(drawing);
      }
      final bytes = VisualMathSettingsBackup.encode(
        settings: await _currentSettings(),
        drawings: drawings,
      );
      final file = XFile.fromData(
        Uint8List.fromList(bytes),
        mimeType: 'application/zip',
        name: 'visual-math-backup.zip',
      );
      final isMobile =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      var exported = false;
      if (isMobile) {
        final renderObject = context.findRenderObject();
        final origin = renderObject is RenderBox
            ? renderObject.localToGlobal(Offset.zero) & renderObject.size
            : null;
        final result = await SharePlus.instance.share(
          backupShareParams(file, sharePositionOrigin: origin),
        );
        exported = backupShareSucceeded(result);
      } else {
        final location = await getSaveLocation(
          acceptedTypeGroups: [_backupType],
          suggestedName: 'visual-math-backup.zip',
        );
        if (location == null || !mounted) return;
        await file.saveTo(kIsWeb ? '' : location.path);
        exported = true;
      }
      if (mounted && exported) {
        _showMessage(
          isMobile
              ? (widget.isEnglish ? 'Backup shared.' : '备份已分享。')
              : (widget.isEnglish ? 'Backup exported.' : '备份已导出。'),
        );
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          widget.isEnglish
              ? 'Could not export backup: $error'
              : '导出备份失败：$error',
        );
      }
    } finally {
      if (mounted) setState(() => _managingData = false);
    }
  }

  Future<void> _restoreBackup() async {
    setState(() => _managingData = true);
    try {
      widget.onDataOperation(_DataOperation.restore);
      final selected = await openFile(acceptedTypeGroups: [_backupType]);
      if (selected == null || !mounted) return;
      final backup = VisualMathSettingsBackup.decode(
        await selected.readAsBytes(),
      );
      if (!mounted) return;
      widget.onDataOperation(null);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(widget.isEnglish ? 'Restore backup?' : '恢复备份？'),
          content: Text(
            widget.isEnglish
                ? 'Restore ${backup.drawings.length} drawing(s) and replace language, theme, and math input settings? Existing drawings with the same name will be kept; restored copies will get a new name.'
                : '恢复 ${backup.drawings.length} 个绘图并替换语言、主题和数学输入设置？同名的现有绘图会保留，恢复的副本将使用新名称。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(widget.isEnglish ? 'Cancel' : '取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(widget.isEnglish ? 'Restore' : '恢复'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      widget.onDataOperation(_DataOperation.restore);
      final previousSettings = await _currentSettings();
      await restoreBackupData(
        storage: widget.documentStorage,
        drawings: backup.drawings,
        settings: backup.settings,
        previousSettings: previousSettings,
        applySettings: _applySettings,
      );
      if (mounted) {
        _showMessage(widget.isEnglish ? 'Backup restored.' : '备份已恢复。');
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          widget.isEnglish
              ? 'Could not restore backup: $error'
              : '恢复备份失败：$error',
        );
      }
    } finally {
      if (mounted) {
        widget.onDataOperation(null);
        setState(() => _managingData = false);
      }
    }
  }

  Future<void> _confirmClearData() async {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.isEnglish ? 'Clear app data?' : '清除应用数据？'),
        content: Text(
          widget.isEnglish
              ? 'This removes every saved drawing and resets language, theme, and math input settings.'
              : '此操作会删除所有已保存的绘图，并重置语言、主题和数学输入设置。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(widget.isEnglish ? 'Cancel' : '取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: Text(widget.isEnglish ? 'Continue' : '继续'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.isEnglish ? 'Confirm deletion' : '再次确认删除'),
        content: Text(
          widget.isEnglish
              ? 'This cannot be undone. Delete all drawings and app settings now?'
              : '此操作无法撤销。现在删除所有绘图和应用设置吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(widget.isEnglish ? 'Keep data' : '保留数据'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(widget.isEnglish ? 'Delete everything' : '全部删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _managingData = true);
    try {
      widget.onDataOperation(_DataOperation.clear);
      final previousSettings = await _currentSettings();
      final deletedNames = await clearBackupData(
        storage: widget.documentStorage,
        resetSettings: () => _applySettings(
          const VisualMathAppSettings(
            language: 'zh',
            theme: 'system',
            mathematicalInput: true,
          ),
        ),
        restoreSettings: () => _applySettings(previousSettings),
      );
      if (!mounted) return;
      for (final name in deletedNames) {
        widget.onDrawingDeleted(name);
      }
      _showMessage(widget.isEnglish ? 'App data cleared.' : '应用数据已清除。');
    } catch (error) {
      if (mounted) {
        _showMessage(
          widget.isEnglish
              ? 'Could not clear app data: $error'
              : '清除应用数据失败：$error',
        );
      }
    } finally {
      if (mounted) {
        widget.onDataOperation(null);
        setState(() => _managingData = false);
      }
    }
  }

  Future<VisualMathAppSettings> _currentSettings() =>
      widget.readSavedSettings();

  Future<void> _applySettings(VisualMathAppSettings settings) async {
    await widget.onLanguageChanged(settings.language == 'en');
    await widget.onThemeModeChanged(switch (settings.theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    });
    await widget.onMathematicalModeChanged(settings.mathematicalInput);
  }

  String _formatUpdateBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _checkForUpdates({bool silent = false}) async {
    final generation = _updateGeneration;
    bool isCurrent() => mounted && generation == _updateGeneration;

    await _previewPreferenceLoaded;
    if (!isCurrent() || _checkingForUpdates) return;
    // Fetch immediately, but only publish results for a settled preference.
    final preferenceSettled = _previewWrites;
    setState(() {
      _checkingForUpdates = true;
      _updateCheckError = null;
      _updateCheckMessage = null;
    });
    try {
      final releaseFetcher = widget.releaseFetcher;
      final release = releaseFetcher != null
          ? await releaseFetcher()
          : await fetchLatestRelease(includePrereleases: _acceptPreviewUpdates);
      if (!isCurrent()) return;
      await preferenceSettled;
      if (!isCurrent()) return;
      final activeDownload = _updateDownload?.downloading == true;
      setState(() {
        if (!activeDownload) _latestRelease = release;
        _updateCheckError = null;
        _updateCheckMessage = activeDownload
            ? (widget.isEnglish
                  ? 'Download of v${_downloadRelease?.version} is still in progress.'
                  : 'v${_downloadRelease?.version} 仍在下载中。')
            : null;
      });
      if (!activeDownload &&
          compareVersions(release.version, visualMathVersion) > 0) {
        final skipped = silent && await _isVersionSkipped(release.version);
        if (!isCurrent()) return;
        if (!skipped) {
          await _openKnownUpdate();
        }
      } else if (!activeDownload && !silent) {
        setState(
          () => _updateCheckMessage = widget.isEnglish
              ? 'You are using the latest version.'
              : '当前已是最新版本。',
        );
      }
    } catch (error) {
      if (!isCurrent()) return;
      await preferenceSettled;
      if (!isCurrent()) return;
      debugPrint('Visual Math update check failed: $error');
      if (isCurrent() && !silent) {
        setState(
          () => _updateCheckError = widget.isEnglish
              ? 'Could not check for updates. Tap to retry.'
              : '检查更新失败，点击重试。',
        );
      }
    } finally {
      if (isCurrent()) setState(() => _checkingForUpdates = false);
    }
  }

  Future<bool> _isVersionSkipped(String version) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final skipped = preferences.getString(skippedUpdateVersionKey);
      return skipped != null && compareVersions(version, skipped) <= 0;
    } on Object catch (error) {
      debugPrint('Visual Math skipped-version preference unavailable: $error');
      return false;
    }
  }

  Future<void> _openUrl(Uri uri) async {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      _showMessage(widget.isEnglish ? 'Could not open the link.' : '无法打开链接。');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }
}
