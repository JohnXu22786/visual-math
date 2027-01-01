import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'update_release_asset.dart';

class UpdateDownloadController extends ChangeNotifier {
  UpdateDownloadController(
    this.asset, {
    http.Client Function()? clientFactory,
    Future<String> Function()? cacheDirectory,
  });
  final ReleaseAsset asset;
  bool downloading = false;
  bool verifying = false;
  int received = 0;
  int? total;
  String? error;
  String? localPath;
  double get progress => 0;
  Future<void> download() async => error = 'In-app updates are unavailable.';
  void cancel() {}
  Future<bool> openDownloaded() async => false;
}
