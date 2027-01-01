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

  testWidgets(
    'release page failure does not masquerade as a download failure',
    (tester) async {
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
                  builder: (_) =>
                      UpdateDialog(release: release, isEnglish: true),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open release page'));
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Download failed'), findsNothing);
    },
  );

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
      expect(find.text('Cancel'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.cancelCalls, 1);
      expect(controller.downloading, isFalse);
    },
  );

  testWidgets('transfer state has one progress bar and hides release notes', (
    tester,
  ) async {
    final original = _releaseWithSupportedAsset();
    final release = GithubReleaseInfo.parse({
      'tag_name': 'v0.2.4',
      'html_url': original.url.toString(),
      'body': '# Changes\n- Faster drawing\n- Better export',
      'assets': original.assets
          .map(
            (asset) => {
              'name': asset.name,
              'browser_download_url': asset.url.toString(),
              'size': asset.size,
              'digest': 'sha256:${'0' * 64}',
            },
          )
          .toList(),
    });
    final controller = _HoldingDownloadController(release.assets.single);
    await tester.pumpWidget(_dialogHost(release, controller));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Changes'), findsOneWidget);
    expect(find.text('•  Faster drawing'), findsOneWidget);
    await tester.tap(find.text('Download update'));
    await tester.pump();
    expect(find.text('Downloading update'), findsOneWidget);
    expect(find.text('Changes'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('actions stay reachable on a short large-text screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final release = _releaseWithSupportedAsset();
    final controller = _HoldingDownloadController(release.assets.single);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => UpdateDialog(
                  release: release,
                  isEnglish: true,
                  download: controller,
                  onBackgroundDownload: () {},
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
    await tester.ensureVisible(find.text('Download update'));
    await tester.tap(find.text('Download update'));
    await tester.pump();
    await tester.ensureVisible(find.text('Background download'));
    expect(find.text('Background download'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
                  onBackgroundDownload: () {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      navigator.currentState!.pop();
                    });
                  },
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
    await tester.tap(find.text('Background download'));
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
