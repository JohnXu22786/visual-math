part of 'main.dart';

const _backupType = XTypeGroup(
  label: 'Visual Math backup',
  extensions: ['zip'],
  mimeTypes: ['application/zip'],
);

class _SettingsDestination extends StatefulWidget {
  const _SettingsDestination({
    required this.documentStorage,
    required this.isEnglish,
    required this.isActive,
    required this.themeMode,
    required this.mathematicalMode,
    required this.onThemeModeChanged,
    required this.onLanguageChanged,
    required this.onMathematicalModeChanged,
    this.releaseFetcher,
  });

  final MathDrawingStorage documentStorage;
  final bool isEnglish;
  final bool isActive;
  final ThemeMode themeMode;
  final bool mathematicalMode;
  final Future<void> Function(ThemeMode) onThemeModeChanged;
  final Future<void> Function(bool) onLanguageChanged;
  final Future<void> Function(bool) onMathematicalModeChanged;
  final Future<GithubReleaseInfo> Function()? releaseFetcher;

  @override
  State<_SettingsDestination> createState() => _SettingsDestinationState();
}

class _SettingsDestinationState extends State<_SettingsDestination> {
  bool _checkingForUpdates = false;
  bool _managingData = false;
  GithubReleaseInfo? _latestRelease;

  @override
  void initState() {
    super.initState();
    _refreshMathematicalMode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkForUpdates(silent: true);
    });
  }

  @override
  void didUpdateWidget(_SettingsDestination oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) _refreshMathematicalMode();
  }

  Future<void> _refreshMathematicalMode() async {
    final preferences = await SharedPreferences.getInstance();
    final value =
        preferences.getBool(visualMathInputPreference) ??
        widget.mathematicalMode;
    if (mounted && value != widget.mathematicalMode) {
      widget.onMathematicalModeChanged(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEnglish = widget.isEnglish;
    final theme = Theme.of(context);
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
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('中文')),
                    ButtonSegment(value: true, label: Text('English')),
                  ],
                  selected: {isEnglish},
                  onSelectionChanged: (selection) =>
                      widget.onLanguageChanged(selection.first),
                ),
              ),
              const Divider(height: 1),
              _settingHeader(
                Icons.palette_outlined,
                isEnglish ? 'Appearance' : '外观',
                isEnglish ? 'Choose a theme' : '选择主题',
                theme,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SegmentedButton<ThemeMode>(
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
                  selected: {widget.themeMode},
                  onSelectionChanged: (selection) =>
                      widget.onThemeModeChanged(selection.first),
                ),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SegmentedButton<bool>(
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
                  selected: {widget.mathematicalMode},
                  onSelectionChanged: (selection) =>
                      widget.onMathematicalModeChanged(selection.first),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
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
                        color: theme.colorScheme.primary,
                      ),
                title: Text(isEnglish ? 'Check for updates' : '检查更新'),
                subtitle: Text(
                  _latestRelease != null &&
                          compareVersions(
                                _latestRelease!.version,
                                visualMathVersion,
                              ) >
                              0
                      ? (isEnglish
                            ? 'Version ${_latestRelease!.version} is available'
                            : '发现新版本 ${_latestRelease!.version}')
                      : (isEnglish
                            ? 'Current version v$visualMathVersion'
                            : '当前版本 v$visualMathVersion'),
                ),
                trailing:
                    _latestRelease != null &&
                        compareVersions(
                              _latestRelease!.version,
                              visualMathVersion,
                            ) >
                            0
                    ? _newVersionBadge(isEnglish)
                    : const Icon(Icons.chevron_right),
                onTap: _checkingForUpdates ? null : _checkForUpdates,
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

  Widget _newVersionBadge(bool isEnglish) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.error,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      isEnglish ? 'NEW' : '新版本',
      style: TextStyle(
        color: Theme.of(context).colorScheme.onError,
        fontSize: 11,
      ),
    ),
  );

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
      final preferences = await SharedPreferences.getInstance();
      final bytes = VisualMathSettingsBackup.encode(
        settings: VisualMathAppSettings(
          language: widget.isEnglish ? 'en' : 'zh',
          theme: switch (widget.themeMode) {
            ThemeMode.light => 'light',
            ThemeMode.dark => 'dark',
            ThemeMode.system => 'system',
          },
          mathematicalInput:
              preferences.getBool(visualMathInputPreference) ??
              widget.mathematicalMode,
        ),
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
      final selected = await openFile(acceptedTypeGroups: [_backupType]);
      if (selected == null || !mounted) return;
      final backup = VisualMathSettingsBackup.decode(
        await selected.readAsBytes(),
      );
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
      if (mounted) setState(() => _managingData = false);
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
      final previousSettings = await _currentSettings();
      await clearBackupData(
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
      if (mounted)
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
      if (mounted) setState(() => _managingData = false);
    }
  }

  Future<VisualMathAppSettings> _currentSettings() async {
    final preferences = await SharedPreferences.getInstance();
    return VisualMathAppSettings(
      language: widget.isEnglish ? 'en' : 'zh',
      theme: switch (widget.themeMode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      },
      mathematicalInput:
          preferences.getBool(visualMathInputPreference) ??
          widget.mathematicalMode,
    );
  }

  Future<void> _applySettings(VisualMathAppSettings settings) async {
    await widget.onLanguageChanged(settings.language == 'en');
    await widget.onThemeModeChanged(switch (settings.theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    });
    await widget.onMathematicalModeChanged(settings.mathematicalInput);
  }

  Future<void> _checkForUpdates({bool silent = false}) async {
    if (_checkingForUpdates) return;
    setState(() => _checkingForUpdates = true);
    try {
      final release = await (widget.releaseFetcher ?? fetchLatestRelease)();
      if (!mounted) return;
      setState(() => _latestRelease = release);
      if (compareVersions(release.version, visualMathVersion) > 0) {
        final skipped = silent && await _isVersionSkipped(release.version);
        if (!mounted) return;
        if (!skipped) {
          await _showUpdateDialog(release);
        }
      } else if (!silent) {
        _showMessage(
          widget.isEnglish ? 'You are using the latest version.' : '当前已是最新版本。',
        );
      }
    } catch (error) {
      debugPrint('Visual Math update check failed: $error');
      if (mounted && !silent) {
        _showMessage(
          widget.isEnglish
              ? 'Could not check for updates. Please try again later.'
              : '检查更新失败，请稍后重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _checkingForUpdates = false);
    }
  }

  Future<bool> _isVersionSkipped(String version) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.getString('visual_math_skipped_update_version') ==
          version;
    } on Object catch (error) {
      debugPrint('Visual Math skipped-version preference unavailable: $error');
      return false;
    }
  }

  Future<void> _showUpdateDialog(GithubReleaseInfo release) async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          UpdateDialog(release: release, isEnglish: widget.isEnglish),
    );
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
