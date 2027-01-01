import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math_example/update_checker.dart';
import 'package:visual_math_example/update_dialog.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('skip stores the selected version and closes the dialog', (
    tester,
  ) async {
    final release = GithubReleaseInfo.parse({
      'tag_name': 'v0.2.4',
      'html_url':
          'https://github.com/JohnXu22786/visual-math/releases/tag/v0.2.4',
      'body': 'Release notes',
      'assets': [],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => UpdateDialog(release: release, isEnglish: true),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Skip version'));
    await tester.tap(find.text('Skip version'));
    await tester.pumpAndSettle();

    expect(
      (await SharedPreferences.getInstance()).getString(
        skippedUpdateVersionKey,
      ),
      '0.2.4',
    );
    expect(find.text('Update available'), findsNothing);
  });

  testWidgets('download failure can retry and opens only after success', (
    tester,
  ) async {
    final release = _releaseWithSupportedAsset();
    final controller = _RetryingController(release.assets.single);
    await tester.pumpWidget(_dialogHost(release, controller));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('temporary failure'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(controller.downloadCalls, 2);
    expect(controller.openCalls, 0);
    await tester.tap(find.text('Open package'));
    await tester.pumpAndSettle();
    expect(controller.openCalls, 1);
    expect(
      find.text(
        'Package verified. Open it with the system app for this file type.',
      ),
      findsOneWidget,
    );
    expect(find.text('Install later'), findsOneWidget);
  });

  testWidgets(
    'an in-flight download can be cancelled without a second request',
    (tester) async {
      final release = _releaseWithSupportedAsset();
      final controller = _HoldingDownloadController(release.assets.single);
      await tester.pumpWidget(_dialogHost(release, controller));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Download update'));
      await tester.tap(find.text('Download update'));
      await tester.pump();
      expect(controller.downloadCalls, 1);
      expect(find.text('Cancel download'), findsOneWidget);

      await tester.tap(find.text('Cancel download'));
      await tester.pumpAndSettle();
      expect(controller.cancelCalls, 1);
      expect(controller.downloading, isFalse);
    },
  );

  testWidgets('background download keeps running without opening package', (
    tester,
  ) async {
    final release = _releaseWithSupportedAsset();
    final controller = _HoldingDownloadController(release.assets.single);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => UpdateDialog(
                  release: release,
                  isEnglish: true,
                  download: controller,
                  onBackgroundDownload: () => navigator.currentState!.pop(),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download update'));
    await tester.pump();
    await tester.tap(find.text('Download in background'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsNothing);
    expect(controller.downloading, isTrue);
    controller.finishReady();
    await tester.pump();
    expect(controller.openCalls, 0);
    expect(controller.localPath, '/verified/package.zip');
  });
}

Widget _dialogHost(
  GithubReleaseInfo release,
  UpdateDownloadController controller,
) => MaterialApp(
  home: Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => UpdateDialog(
            release: release,
            isEnglish: true,
            downloadControllerFactory: (_) => controller,
            platformOverride: 'linux',
            architectureOverride: 'x64',
          ),
        ),
        child: const Text('Open'),
      ),
    ),
  ),
);

GithubReleaseInfo _releaseWithSupportedAsset() {
  const platform = 'linux';
  const architecture = 'x64';
  final name = switch (platform) {
    'android' => 'visual-math-android-apk-arm64-v8a-release-v0.2.4.apk',
    'linux' => 'visual-math-linux-x64-release-v0.2.4.zip',
    'windows' => 'visual-math-windows-x64-release-v0.2.4.zip',
    'macos' when architecture == 'arm64' =>
      'visual-math-macos-arm64-release-v0.2.4.zip',
    'macos' => 'visual-math-macos-x64-release-v0.2.4.zip',
    _ => throw StateError('Test host has no supported update asset.'),
  };
  return GithubReleaseInfo.parse({
    'tag_name': 'v0.2.4',
    'html_url':
        'https://github.com/JohnXu22786/visual-math/releases/tag/v0.2.4',
    'body': 'Release notes',
    'assets': [
      {
        'name': name,
        'browser_download_url':
            'https://github.com/JohnXu22786/visual-math/releases/download/v0.2.4/$name',
        'size': 1,
        'digest': 'sha256:${'0' * 64}',
      },
    ],
  });
}

class _RetryingController extends UpdateDownloadController {
  _RetryingController(super.asset);
  int downloadCalls = 0;
  int openCalls = 0;

  @override
  Future<void> download() async {
    downloadCalls++;
    downloading = false;
    if (downloadCalls == 1) {
      error = 'temporary failure';
    } else {
      error = null;
      localPath = '/verified/package.zip';
    }
    notifyListeners();
  }

  @override
  Future<bool> openDownloaded() async {
    openCalls++;
    return true;
  }
}

class _HoldingDownloadController extends UpdateDownloadController {
  _HoldingDownloadController(super.asset);
  int downloadCalls = 0;
  int cancelCalls = 0;
  final Completer<void> _download = Completer<void>();
  int openCalls = 0;

  @override
  Future<void> download() async {
    downloadCalls++;
    downloading = true;
    notifyListeners();
    await _download.future;
  }

  @override
  void cancel() {
    cancelCalls++;
    downloading = false;
    if (!_download.isCompleted) _download.complete();
    notifyListeners();
  }

  void finishReady() {
    downloading = false;
    localPath = '/verified/package.zip';
    if (!_download.isCompleted) _download.complete();
    notifyListeners();
  }

  @override
  Future<bool> openDownloaded() async {
    openCalls++;
    return true;
  }
}
