import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'update_checker.dart';
import 'update_architecture.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.release,
    required this.isEnglish,
    this.downloadControllerFactory,
    this.platformOverride,
    this.architectureOverride,
    this.download,
    this.onBackgroundDownload,
  });
  final GithubReleaseInfo release;
  final bool isEnglish;
  final UpdateDownloadController Function(ReleaseAsset asset)?
  downloadControllerFactory;
  final String? platformOverride;
  final String? architectureOverride;
  final UpdateDownloadController? download;
  final VoidCallback? onBackgroundDownload;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  late final ReleaseAsset? _asset;
  late final UpdateDownloadController? _download;
  bool _opening = false;
  bool _backgrounding = false;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    final platform = widget.platformOverride ?? currentUpdatePlatform;
    _asset =
        widget.download?.asset ??
        (platform == null
            ? null
            : selectReleaseAsset(
                widget.release.assets,
                platform: platform,
                architecture:
                    widget.architectureOverride ?? currentArchitecture,
              ));
    _download =
        widget.download ??
        (_asset == null
            ? null
            : (widget.downloadControllerFactory?.call(_asset) ??
                  UpdateDownloadController(_asset)));
    _download?.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _download?.removeListener(_changed);
    if (widget.download == null) _download?.dispose();
    super.dispose();
  }

  Future<void> _skip() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        skippedUpdateVersionKey,
        widget.release.version,
      );
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      if (mounted) setState(() => _actionError = error.toString());
    }
  }

  Future<void> _downloadAndOpen() async {
    final controller = _download;
    if (controller == null || controller.downloading || _opening) return;
    if (controller.localPath == null) await controller.download();
    if (!mounted || controller.localPath == null || controller.error != null)
      return;
    setState(() => _opening = true);
    final opened = await controller.openDownloaded();
    if (mounted) setState(() => _opening = false);
    if (!opened && mounted) {
      setState(
        () => controller.error = widget.isEnglish
            ? 'Could not open the verified package. You can find it in the app cache.'
            : '无法打开已校验的安装包，可在应用缓存目录中找到它。',
      );
    }
  }

  Future<void> _startDownload() async {
    final controller = _download;
    if (controller == null || controller.downloading) return;
    await controller.download();
  }

  Future<void> _openRelease() async {
    try {
      if (!await launchUrl(
        widget.release.url,
        mode: LaunchMode.externalApplication,
      )) {
        throw StateError('No external browser could open the release page.');
      }
    } on Object catch (error) {
      if (mounted) setState(() => _actionError = error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final english = widget.isEnglish;
    final controller = _download;
    final downloading = controller?.downloading == true;
    final verifying = downloading && controller!.verifying;
    final busy = downloading || _opening;
    final failed = controller?.error != null;
    final ready = controller?.localPath != null && !failed && !_opening;
    final notes = widget.release.notes.trim();
    final title = _opening
        ? (english ? 'Opening package' : '正在打开安装包')
        : verifying
        ? (english ? 'Verifying download' : '正在校验下载')
        : downloading
        ? (english ? 'Downloading update' : '正在下载更新')
        : failed
        ? (english ? 'Download failed' : '下载失败')
        : ready
        ? (english ? 'Update ready' : '更新已就绪')
        : (english ? 'Update available' : '发现新版本');
    return PopScope(
      canPop: !busy || _backgrounding,
      child: Dialog(
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: MediaQuery.sizeOf(context).height * .9,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .secondaryContainer,
                        child: Icon(
                          _opening
                              ? Icons.open_in_new
                              : verifying
                              ? Icons.verified_outlined
                              : downloading
                              ? Icons.downloading
                              : failed
                              ? Icons.error_outline
                              : ready
                              ? Icons.task_alt
                              : Icons.system_update_alt,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'v$visualMathVersion  →  v${widget.release.version}',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                      ),
                      const SizedBox(height: 20),
                      if (!busy && !ready && !failed && notes.isNotEmpty) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                english ? 'Release notes' : '更新说明',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 8),
                              ..._releaseNoteWidgets(notes, Theme.of(context)),
                            ],
                          ),
                        ),
                      ],
                      if (controller?.error case final error?) ...[
                        const SizedBox(height: 12),
                        Text(
                          '${english ? 'Update failed' : '更新失败'}: $error',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (_actionError case final error?) ...[
                        const SizedBox(height: 12),
                        Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (controller?.localPath != null &&
                          controller?.error == null) ...[
                        const SizedBox(height: 12),
                        Text(
                          english
                              ? 'Package verified. Open it with the system app for this file type.'
                              : '安装包已完成完整性校验。请使用系统默认程序打开此文件。',
                        ),
                      ],
                      if (_asset == null) ...[
                        const SizedBox(height: 12),
                        Text(
                          english
                              ? 'A direct installer is not available for this device. Open the release page to download manually.'
                              : '此设备暂不支持应用内更新，请打开发布页手动下载。',
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (busy) ...[
                    if (controller?.downloading == true)
                      LinearProgressIndicator(
                        value: controller!.total == null
                            ? null
                            : controller.progress,
                      ),
                    const SizedBox(height: 8),
                    Text(
                      controller?.downloading == true
                          ? (controller!.total == null
                                ? '${_formatBytes(controller.received)} downloaded'
                                : '${_formatBytes(controller.received)} / ${_formatBytes(controller.total!)}  ·  ${(controller.progress * 100).floor()}%')
                          : (english ? 'Opening installer…' : '正在打开安装程序…'),
                      textAlign: TextAlign.center,
                    ),
                    if (controller?.downloading == true &&
                        widget.onBackgroundDownload != null)
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: () {
                            setState(() => _backgrounding = true);
                            widget.onBackgroundDownload?.call();
                          },
                          icon: const Icon(Icons.download_for_offline_outlined),
                          label: Text(english ? 'Background download' : '后台下载'),
                        ),
                      ),
                    TextButton(
                      onPressed: controller?.downloading == true
                          ? controller!.cancel
                          : null,
                      child: Text(english ? 'Cancel' : '取消下载'),
                    ),
                  ] else if (controller?.localPath != null) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _downloadAndOpen,
                        icon: const Icon(Icons.open_in_new),
                        label: Text(
                          _asset?.name.endsWith('.apk') == true
                              ? (english ? 'Open installer' : '打开安装包')
                              : (english ? 'Open package' : '打开更新包'),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(english ? 'Install later' : '稍后安装'),
                    ),
                  ] else if (controller?.error != null) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _startDownload,
                        icon: const Icon(Icons.refresh),
                        label: Text(english ? 'Retry' : '重试'),
                      ),
                    ),
                    TextButton(
                      onPressed: _openRelease,
                      child: Text(english ? 'Open release page' : '打开发布页'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(english ? 'Later' : '稍后'),
                    ),
                  ] else if (_asset == null) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _openRelease,
                        icon: const Icon(Icons.open_in_new),
                        label: Text(english ? 'Open release page' : '查看发布页'),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(english ? 'Later' : '稍后'),
                    ),
                    TextButton(
                      onPressed: _skip,
                      child: Text(english ? 'Skip version' : '跳过此版本'),
                    ),
                  ] else ...[
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _startDownload,
                        icon: const Icon(Icons.download),
                        label: Text(english ? 'Download update' : '下载更新'),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: _skip,
                          child: Text(english ? 'Skip version' : '跳过此版本'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(english ? 'Later' : '稍后'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _releaseNoteWidgets(String notes, ThemeData theme) {
    final widgets = <Widget>[];
    for (final line in notes.split('\n')) {
      final value = line.trim();
      if (value.isEmpty) {
        if (widgets.isNotEmpty) widgets.add(const SizedBox(height: 6));
      } else if (value.startsWith('#')) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              value.replaceFirst(RegExp(r'^#+\s*'), ''),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      } else if (value.startsWith('- ') || value.startsWith('* ')) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 3),
            child: Text('•  ${value.substring(2)}'),
          ),
        );
      } else {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(value),
          ),
        );
      }
    }
    return widgets;
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
