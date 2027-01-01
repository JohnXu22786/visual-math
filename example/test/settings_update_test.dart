import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:visual_math_example/update_checker.dart';

void main() {
  group('compareVersions', () {
    test('distinguishes newer, equal, and older releases', () {
      expect(compareVersions('0.4.0', '0.3.9'), greaterThan(0));
      expect(compareVersions('0.3.0', '0.3.0'), 0);
      expect(compareVersions('0.2.9', '0.3.0'), lessThan(0));
      expect(compareVersions('1.0.0-alpha.2', '1.0.0-alpha.10'), lessThan(0));
      expect(compareVersions('1.0.0-beta', '1.0.0'), lessThan(0));
    });
  });

  group('GithubReleaseInfo.parse', () {
    test('normalizes the tag and keeps release notes and URL', () {
      final release = GithubReleaseInfo.parse({
        'tag_name': 'v0.4.0',
        'html_url':
            'https://github.com/JohnXu22786/visual-math/releases/tag/v0.4.0',
        'body': 'A release note',
      });

      expect(release.version, '0.4.0');
      expect(release.url.toString(), contains('/releases/tag/v0.4.0'));
      expect(release.notes, 'A release note');
    });

    test('rejects malformed version and non-GitHub release URL', () {
      expect(
        () => GithubReleaseInfo.parse({
          'tag_name': 'main',
          'html_url': 'https://github.com/JohnXu22786/visual-math/releases',
          'body': '',
        }),
        throwsFormatException,
      );
      expect(
        () => GithubReleaseInfo.parse({
          'tag_name': 'v0.4.0',
          'html_url': 'https://example.com/release',
          'body': '',
        }),
        throwsFormatException,
      );
    });
  });

  group('release assets', () {
    final asset = {
      'name': 'visual-math-linux-x64-release-v0.2.3.zip',
      'browser_download_url': 'https://github.com/JohnXu22786/visual-math/releases/download/v0.2.3/visual-math-linux-x64-release-v0.2.3.zip',
      'size': 123,
      'digest': 'sha256:${'a' * 64}',
    };

    test('selects only the exact platform and architecture asset', () {
      final selected = selectReleaseAsset(
        [
          ReleaseAsset.parse(asset),
          ReleaseAsset.parse({
            ...asset,
            'name': 'visual-math-windows-x64-release-v0.2.3.zip',
          }),
        ],
        platform: 'linux',
        architecture: 'x64',
      );
      expect(selected?.name, asset['name']);
      expect(selected?.size, 123);
      expect(selected?.sha256, 'a' * 64);
    });

    test(
      'rejects assets with missing integrity metadata or untrusted URLs',
      () {
        expect(
          () => ReleaseAsset.parse({...asset, 'digest': null}),
          throwsFormatException,
        );
        expect(
          () => ReleaseAsset.parse({
            ...asset,
            'browser_download_url': 'https://example.com/update.zip',
          }),
          throwsFormatException,
        );
        expect(
          () => ReleaseAsset.parse({...asset, 'name': '../unsafe.apk'}),
          throwsFormatException,
        );
      },
    );

    test('returns no package for unsupported platform architecture', () {
      expect(
        selectReleaseAsset(
          [ReleaseAsset.parse(asset)],
          platform: 'linux',
          architecture: 'arm64',
        ),
        isNull,
      );
    });

    test('accepts the published Android asset names for arm64 releases', () {
      final previous = ReleaseAsset.parse({
        ...asset,
        'name': 'visual-math-android-apk-arm64-v8a-release-v0.2.3.apk',
      });
      final currentWorkflow = ReleaseAsset.parse({
        ...asset,
        'name': 'visual-math-android-apk-universal-release-v0.2.4.apk',
      });

      expect(
        selectReleaseAsset(
          [previous],
          platform: 'android',
          architecture: 'arm64',
        ),
        previous,
      );
      expect(
        selectReleaseAsset(
          [currentWorkflow],
          platform: 'android',
          architecture: 'arm64',
        ),
        currentWorkflow,
      );
      expect(
        selectReleaseAsset(
          [currentWorkflow],
          platform: 'android',
          architecture: 'x64',
        ),
        isNull,
      );
    });

    test(
      'downloads a package only after size and SHA-256 both match',
      () async {
        final bytes = [1, 2, 3, 4, 5];
        final goodAsset = ReleaseAsset(
          name: 'visual-math-linux-x64-release-v0.2.3.zip',
          url: Uri.parse(asset['browser_download_url']! as String),
          size: bytes.length,
          sha256: sha256.convert(bytes).toString(),
        );
        final directory = await Directory.systemTemp.createTemp(
          'vm-update-test',
        );
        addTearDown(() => directory.delete(recursive: true));
        final controller = UpdateDownloadController(
          goodAsset,
          cacheDirectory: () async => directory.path,
          clientFactory: () =>
              MockClient((_) async => http.Response.bytes(bytes, 200)),
        );
        addTearDown(controller.dispose);

        await controller.download();

        expect(controller.error, isNull);
        expect(controller.localPath, isNotNull);
        expect(await File(controller.localPath!).readAsBytes(), bytes);
      },
    );

    test(
      'cancel during verification never publishes a ready package',
      () async {
        final bytes = [1, 2, 3, 4, 5];
        final goodAsset = ReleaseAsset(
          name: 'visual-math-linux-x64-release-v0.2.3.zip',
          url: Uri.parse(asset['browser_download_url']! as String),
          size: bytes.length,
          sha256: sha256.convert(bytes).toString(),
        );
        final directory = await Directory.systemTemp.createTemp(
          'vm-update-test',
        );
        addTearDown(() => directory.delete(recursive: true));
        final controller = UpdateDownloadController(
          goodAsset,
          cacheDirectory: () async => directory.path,
          clientFactory: () =>
              MockClient((_) async => http.Response.bytes(bytes, 200)),
        );
        addTearDown(controller.dispose);
        controller.addListener(() {
          if (controller.verifying) controller.cancel();
        });

        await controller.download();

        expect(controller.error, isNull);
        expect(controller.localPath, isNull);
        expect(await directory.list().toList(), isEmpty);
      },
    );

    test(
      'discards a package whose digest does not match release metadata',
      () async {
        final bytes = [1, 2, 3];
        final badAsset = ReleaseAsset(
          name: 'visual-math-linux-x64-release-v0.2.3.zip',
          url: Uri.parse(asset['browser_download_url']! as String),
          size: bytes.length,
          sha256: '0' * 64,
        );
        final directory = await Directory.systemTemp.createTemp(
          'vm-update-bad',
        );
        addTearDown(() => directory.delete(recursive: true));
        final controller = UpdateDownloadController(
          badAsset,
          cacheDirectory: () async => directory.path,
          clientFactory: () =>
              MockClient((_) async => http.Response.bytes(bytes, 200)),
        );
        addTearDown(controller.dispose);

        await controller.download();

        expect(controller.localPath, isNull);
        expect(controller.error, contains('integrity check failed'));
        expect(await directory.list().toList(), isEmpty);
      },
    );

    test('stops and removes staging when bytes exceed declared size', () async {
      final bytes = [1, 2, 3, 4];
      final smallAsset = ReleaseAsset(
        name: 'visual-math-linux-x64-release-v0.2.3.zip',
        url: Uri.parse(asset['browser_download_url']! as String),
        size: 3,
        sha256: sha256.convert(bytes).toString(),
      );
      final directory = await Directory.systemTemp.createTemp(
        'vm-update-oversize',
      );
      addTearDown(() => directory.delete(recursive: true));
      final controller = UpdateDownloadController(
        smallAsset,
        cacheDirectory: () async => directory.path,
        clientFactory: () =>
            MockClient((_) async => http.Response.bytes(bytes, 200)),
      );
      addTearDown(controller.dispose);

      await controller.download();

      expect(controller.localPath, isNull);
      expect(controller.error, contains('exceeds the declared asset size'));
      expect(await directory.list(recursive: true).toList(), isEmpty);
    });

    test('cancel removes staging files and returns to an idle state', () async {
      final directory = await Directory.systemTemp.createTemp(
        'vm-update-cancel',
      );
      addTearDown(() => directory.delete(recursive: true));
      final entered = Completer<void>();
      final stream = StreamController<List<int>>();
      final controller = UpdateDownloadController(
        ReleaseAsset(
          name: 'visual-math-linux-x64-release-v0.2.3.zip',
          url: Uri.parse(asset['browser_download_url']! as String),
          size: 8,
          sha256: '0' * 64,
        ),
        cacheDirectory: () async => directory.path,
        clientFactory: () => _HoldingClient(stream, entered),
      );
      addTearDown(controller.dispose);

      final pending = controller.download();
      await entered.future;
      controller.cancel();
      await pending;

      expect(controller.downloading, isFalse);
      expect(controller.error, isNull);
      expect(await directory.list(recursive: true).toList(), isEmpty);
    });

    test(
      'cancel while resolving cache directory does not send a request',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'vm-update-setup-cancel',
        );
        addTearDown(() => directory.delete(recursive: true));
        final entered = Completer<void>();
        final cachePath = Completer<String>();
        var requestCount = 0;
        final controller = UpdateDownloadController(
          ReleaseAsset(
            name: 'visual-math-linux-x64-release-v0.2.3.zip',
            url: Uri.parse(asset['browser_download_url']! as String),
            size: 8,
            sha256: '0' * 64,
          ),
          cacheDirectory: () {
            entered.complete();
            return cachePath.future;
          },
          clientFactory: () {
            requestCount++;
            return MockClient((_) async => http.Response('unexpected', 200));
          },
        );
        addTearDown(controller.dispose);

        final pending = controller.download();
        await entered.future;
        controller.cancel();
        cachePath.complete(directory.path);
        await pending;

        expect(requestCount, 0);
        expect(await directory.list(recursive: true).toList(), isEmpty);
      },
    );

    test(
      'disposing during a download cancels and cleans staging files',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'vm-update-dispose',
        );
        addTearDown(() => directory.delete(recursive: true));
        final entered = Completer<void>();
        final stream = StreamController<List<int>>();
        final controller = UpdateDownloadController(
          ReleaseAsset(
            name: 'visual-math-linux-x64-release-v0.2.3.zip',
            url: Uri.parse(asset['browser_download_url']! as String),
            size: 8,
            sha256: '0' * 64,
          ),
          cacheDirectory: () async => directory.path,
          clientFactory: () => _HoldingClient(stream, entered),
        );

        final pending = controller.download();
        await entered.future;
        controller.dispose();
        await pending;

        expect(controller.downloading, isFalse);
        expect(await directory.list(recursive: true).toList(), isEmpty);
      },
    );
  });
}

class _HoldingClient extends http.BaseClient {
  _HoldingClient(this.stream, this.entered);
  final StreamController<List<int>> stream;
  final Completer<void> entered;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!entered.isCompleted) entered.complete();
    return http.StreamedResponse(stream.stream, 200);
  }

  @override
  void close() {
    if (!stream.isClosed) stream.close();
  }
}
