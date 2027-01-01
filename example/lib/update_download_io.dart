import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import 'update_release_asset.dart';

class UpdateDownloadController extends ChangeNotifier {
  UpdateDownloadController(
    this.asset, {
    http.Client Function()? clientFactory,
    Future<String> Function()? cacheDirectory,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _cacheDirectory = cacheDirectory ?? _defaultCacheDirectory;
  final ReleaseAsset asset;
  final http.Client Function() _clientFactory;
  final Future<String> Function() _cacheDirectory;
  bool downloading = false;
  bool verifying = false;
  int received = 0;
  int? total;
  String? error;
  String? localPath;
  http.Client? _client;
  bool _cancelled = false;
  bool _disposed = false;

  double get progress => total == null || total == 0 ? 0 : received / total!;

  static Future<String> _defaultCacheDirectory() async =>
      (await getApplicationCacheDirectory()).path;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> download() async {
    if (downloading) return;
    downloading = true;
    verifying = false;
    error = null;
    received = 0;
    total = asset.size;
    _cancelled = false;
    _notify();
    Directory? staging;
    try {
      final cache = Directory(await _cacheDirectory());
      if (_cancelled) throw const _DownloadCancelled();
      await cache.create(recursive: true);
      if (_cancelled) throw const _DownloadCancelled();
      staging = await cache.createTemp('visual-math-update-');
      if (_cancelled) throw const _DownloadCancelled();
      final request = http.Request('GET', asset.url);
      _client = _clientFactory();
      final response = await _client!
          .send(request)
          .timeout(const Duration(seconds: 60));
      if (_cancelled) throw const _DownloadCancelled();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final file = File('${staging.path}/${asset.name}');
      final output = file.openWrite();
      final digestSink = _DigestCollector();
      final digestInput = sha256.startChunkedConversion(digestSink);
      try {
        await for (final chunk in response.stream) {
          if (_cancelled) throw const _DownloadCancelled();
          if (chunk.length > asset.size - received) {
            throw const FormatException(
              'Download exceeds the declared asset size.',
            );
          }
          received += chunk.length;
          digestInput.add(chunk);
          output.add(chunk);
          _notify();
        }
      } finally {
        await output.close();
      }
      digestInput.close();
      verifying = true;
      _notify();
      if (received != asset.size ||
          digestSink.digest?.toString() != asset.sha256) {
        throw const FormatException(
          'Downloaded package integrity check failed.',
        );
      }
      if (_cancelled) throw const _DownloadCancelled();
      localPath = file.path;
      staging = null;
    } on _DownloadCancelled {
      error = null;
    } on Object catch (e) {
      if (!_cancelled) error = e.toString();
    } finally {
      _client?.close();
      _client = null;
      if (staging != null) {
        try {
          if (await staging.exists()) await staging.delete(recursive: true);
        } on Object catch (cleanupError) {
          if (!_cancelled)
            error ??= 'Could not remove temporary download: $cleanupError';
        }
      }
      downloading = false;
      verifying = false;
      _notify();
    }
  }

  void cancel() {
    _cancelled = true;
    _client?.close();
  }

  Future<bool> openDownloaded() async {
    final path = localPath;
    if (path == null) return false;
    try {
      return (await OpenFilex.open(path)).type == ResultType.done;
    } on Object {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}

class _DigestCollector implements Sink<Digest> {
  Digest? digest;
  @override
  void add(Digest value) => digest = value;
  @override
  void close() {}
}
