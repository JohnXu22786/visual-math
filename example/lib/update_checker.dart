import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'update_release_asset.dart';

export 'update_download.dart';
export 'update_release_asset.dart';

import 'package:http/http.dart' as http;

/// Example builds pass the package version at build time. The fallback keeps
/// local builds clearly marked as unversioned.
const visualMathVersion = String.fromEnvironment(
  'VISUAL_MATH_VERSION',
  defaultValue: '0.0.0',
);

const _releasesUri =
    'https://api.github.com/repos/JohnXu22786/visual-math/releases?per_page=100';

class GithubReleaseInfo {
  const GithubReleaseInfo({
    required this.version,
    required this.url,
    required this.notes,
    required this.assets,
    this.isPrerelease = false,
  });

  final String version;
  final Uri url;
  final String notes;
  final List<ReleaseAsset> assets;
  final bool isPrerelease;

  factory GithubReleaseInfo.parse(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Release response must be an object.');
    }
    final tag = json['tag_name'];
    final rawUrl = json['html_url'];
    if (tag is! String || rawUrl is! String) {
      throw const FormatException('Release is missing its tag or URL.');
    }
    final version = tag.replaceFirst(RegExp(r'^v'), '');
    _parseVersion(version);
    final url = Uri.tryParse(rawUrl);
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.startsWith('/JohnXu22786/visual-math/releases/tag/')) {
      throw const FormatException('Release URL is not a Visual Math release.');
    }
    return GithubReleaseInfo(
      version: version,
      url: url,
      notes: json['body'] is String ? json['body'] as String : '',
      assets: _releaseAssets(json['assets']),
      isPrerelease: json['prerelease'] == true,
    );
  }
}

List<ReleaseAsset> _releaseAssets(Object? raw) {
  if (raw is! List) return const [];
  final assets = <ReleaseAsset>[];
  for (final value in raw) {
    if (value is! Map) continue;
    try {
      assets.add(ReleaseAsset.parse(Map<String, dynamic>.from(value)));
    } on FormatException {
      // Ignore malformed/untrusted assets while preserving valid release data.
    }
  }
  return assets;
}

ReleaseAsset? selectReleaseAsset(
  List<ReleaseAsset> assets, {
  required String platform,
  required String architecture,
}) {
  final os = switch (platform) {
    'android' when architecture == 'arm64' => 'android-apk',
    'linux' when architecture == 'x64' => 'linux-x64',
    'windows' when architecture == 'x64' => 'windows-x64',
    'macos' when architecture == 'arm64' => 'macos-arm64',
    'macos' when architecture == 'x64' => 'macos-x64',
    _ => null,
  };
  if (os == null) return null;
  for (final asset in assets) {
    final matchesPlatform = platform == 'android'
        ? asset.name.startsWith('visual-math-android-apk-arm64-v8a-release-') ||
              asset.name.startsWith(
                'visual-math-android-apk-universal-release-',
              )
        : asset.name.startsWith('visual-math-$os-release-');
    if (matchesPlatform &&
        (asset.name.endsWith('.apk') || asset.name.endsWith('.zip'))) {
      return asset;
    }
  }
  return null;
}

String? get currentUpdatePlatform {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.linux => 'linux',
    TargetPlatform.windows => 'windows',
    TargetPlatform.macOS => 'macos',
    _ => null,
  };
}

const skippedUpdateVersionKey = 'visual_math_skipped_update_version';

Future<GithubReleaseInfo> fetchLatestRelease({
  http.Client? client,
  bool includePrereleases = false,
}) async {
  final requestClient = client ?? http.Client();
  try {
    final response = await requestClient
        .get(
          Uri.parse(_releasesUri),
          headers: const {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw Exception('GitHub returned HTTP ${response.statusCode}.');
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        throw const FormatException('GitHub release list must be an array.');
      }
      GithubReleaseInfo? latest;
      for (final item in decoded) {
        if (item is! Map) continue;
        if (item['draft'] == true) continue;
        try {
          final isPrerelease = item['prerelease'] == true;
          if (isPrerelease && !includePrereleases) continue;
          final release = GithubReleaseInfo.parse(
            Map<String, dynamic>.from(item),
          );
          if (latest == null ||
              compareVersions(release.version, latest.version) > 0) {
            latest = release;
          }
        } on FormatException {
          // Ignore malformed releases and continue to the next published one.
        }
      }
      if (latest != null) return latest;
      throw FormatException(
        includePrereleases
            ? 'GitHub has no published releases.'
            : 'GitHub has no published stable releases.',
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('GitHub returned invalid release data.');
    }
  } finally {
    if (client == null) requestClient.close();
  }
}

int compareVersions(String left, String right) {
  final a = _parseVersion(left);
  final b = _parseVersion(right);
  for (var i = 0; i < 3; i++) {
    final comparison = a.core[i].compareTo(b.core[i]);
    if (comparison != 0) return comparison;
  }
  if (a.prerelease == null && b.prerelease == null) return 0;
  if (a.prerelease == null) return 1;
  if (b.prerelease == null) return -1;
  final aParts = a.prerelease!.split('.');
  final bParts = b.prerelease!.split('.');
  for (var i = 0; i < aParts.length && i < bParts.length; i++) {
    final an = int.tryParse(aParts[i]);
    final bn = int.tryParse(bParts[i]);
    final comparison = an != null && bn != null
        ? an.compareTo(bn)
        : an != null
        ? -1
        : bn != null
        ? 1
        : aParts[i].compareTo(bParts[i]);
    if (comparison != 0) return comparison;
  }
  return aParts.length.compareTo(bParts.length);
}

({List<int> core, String? prerelease}) _parseVersion(String value) {
  // Older Visual Math tags used `0.3.0alpha` instead of the SemVer spelling
  // `0.3.0-alpha`. Normalize that shorthand before parsing so it sorts as a
  // prerelease of 0.3.0 and remains newer than releases such as 0.2.4.
  final unseparatedAlpha = RegExp(
    r'^(v?\d+\.\d+\.\d+)alpha((?:[.-][0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?)$',
    caseSensitive: false,
  ).firstMatch(value);
  final normalized = unseparatedAlpha == null
      ? value
      : '${unseparatedAlpha[1]}-alpha${unseparatedAlpha[2]}';
  final match = RegExp(
    r'^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  ).firstMatch(normalized);
  if (match == null) throw FormatException('Invalid version: $value');
  return (
    core: [int.parse(match[1]!), int.parse(match[2]!), int.parse(match[3]!)],
    prerelease: match[4],
  );
}
