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
  });
  final GithubReleaseInfo release;
  final bool isEnglish;
  final UpdateDownloadController Function(ReleaseAsset asset)?
  downloadControllerFactory;
  final String? platformOverride;
  final String? architectureOverride;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  late final ReleaseAsset? _asset;
  late final UpdateDownloadController? _download;
  bool _opening = false;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    final platform = widget.platformOverride ?? currentUpdatePlatform;
    _asset = platform == null
        ? null
        : selectReleaseAsset(
            widget.release.assets,
            platform: platform,
            architecture: widget.architectureOverride ?? currentArchitecture,
          );
    _download = _asset == null
        ? null
        : (widget.downloadControllerFactory?.call(_asset) ??
              UpdateDownloadController(_asset));
    _download?.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _download?.removeListener(_changed);
    _download?.dispose();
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
    final busy = controller?.downloading == true || _opening;
    final notes = widget.release.notes.trim();
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.system_update,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(english ? 'Update available' : '发现新版本')),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.sizeOf(context).height * .65,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  english
                      ? 'Visual Math v${widget.release.version} is available.'
                      : 'Visual Math v${widget.release.version} 已发布。',
                ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    english ? 'Release notes' : '更新说明',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(notes),
                ],
                if (controller?.downloading == true) ...[
                  const SizedBox(height: 18),
                  LinearProgressIndicator(
                    value: controller!.total == null
                        ? null
                        : controller.progress,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    controller.total == null
                        ? (english
                              ? '${_formatBytes(controller.received)} downloaded'
                              : '已下载 ${_formatBytes(controller.received)}')
                        : '${_formatBytes(controller.received)} / ${_formatBytes(controller.total!)}  ·  ${(controller.progress * 100).floor()}%',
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
          ),
        ),
        actions: [
          if (!busy && controller?.localPath == null)
            TextButton(
              onPressed: _skip,
              child: Text(english ? 'Skip this version' : '跳过此版本'),
            ),
          if (!busy && controller?.localPath == null)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(english ? 'Later' : '稍后'),
            ),
          if (busy)
            TextButton(
              onPressed: controller?.downloading == true
                  ? controller!.cancel
                  : null,
              child: Text(english ? 'Cancel download' : '取消下载'),
            ),
          if (_asset == null && !busy)
            FilledButton.icon(
              onPressed: _openRelease,
              icon: const Icon(Icons.open_in_new),
              label: Text(english ? 'View release' : '查看发布'),
            ),
          if (controller?.error != null && !busy)
            TextButton(
              onPressed: _openRelease,
              child: Text(english ? 'Open release page' : '打开发布页'),
            ),
          if (controller?.localPath != null && !busy)
            FilledButton.icon(
              onPressed: _downloadAndOpen,
              icon: const Icon(Icons.open_in_new),
              label: Text(
                english
                    ? (_asset?.name.endsWith('.apk') == true
                          ? 'Open installer'
                          : 'Open package')
                    : (_asset?.name.endsWith('.apk') == true
                          ? '打开安装包'
                          : '打开更新包'),
              ),
            ),
          if (_asset != null && controller?.localPath == null && !busy)
            FilledButton.icon(
              onPressed: _downloadAndOpen,
              icon: const Icon(Icons.download),
              label: Text(
                controller?.error == null
                    ? (english ? 'Download' : '下载')
                    : (english ? 'Retry' : '重试'),
              ),
            ),
          if (controller?.localPath != null && !busy)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(english ? 'Done' : '完成'),
            ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
