import 'package:flutter/foundation.dart';

/// Lifecycle of the embedded formula editor.
enum MathEditorStatus { loading, ready, failed }

/// Options for the bundled MathLive editor used by [MathDrawingPage].
///
/// The editor continues to load its packaged local files when network access
/// is blocked. Network loads are allowed by default so Android WebView can
/// use its normal networking behavior when the host app grants that access.
class MathEditorConfig {
  static const _defaultEditorAssetPath =
      'packages/visual_math/assets/vendor/mathlive/editor.html';

  /// Creates settings for the embedded formula editor.
  const MathEditorConfig({
    this.blockNetworkLoads = false,
    this.editorAssetPath = _defaultEditorAssetPath,
    this.loadTimeout = const Duration(seconds: 10),
    this.autoRetryCount = 1,
    this.onStatusChanged,
    this.onError,
  }) : assert(autoRetryCount >= 0);

  /// Whether the native WebView should block all network requests.
  ///
  /// This only affects the embedded editor. It does not add Android's
  /// `INTERNET` permission to the host application.
  final bool blockNetworkLoads;

  /// Flutter asset path for a host-packaged editor that implements the
  /// `window.stroomMath` bridge expected by Visual Math.
  ///
  /// Paths are relative to the Flutter asset bundle. Remote URLs are not
  /// accepted because the editor bridge is designed for bundled same-origin
  /// content.
  final String editorAssetPath;

  /// Validated asset path consumed by native, Linux, and web editor hosts.
  String get resolvedEditorAssetPath {
    if (editorAssetPath.isEmpty ||
        editorAssetPath.startsWith('/') ||
        editorAssetPath.contains('\\') ||
        editorAssetPath.contains('?') ||
        editorAssetPath.contains('#') ||
        editorAssetPath.contains('%') ||
        Uri.parse(editorAssetPath).hasScheme ||
        editorAssetPath
            .split('/')
            .any(
              (segment) => segment.isEmpty || segment == '.' || segment == '..',
            )) {
      throw ArgumentError.value(
        editorAssetPath,
        'editorAssetPath',
        'Use a relative Flutter asset path without parent segments or a URL.',
      );
    }
    return editorAssetPath;
  }

  /// Time to wait for the bundled editor to become ready before recovering.
  final Duration loadTimeout;

  /// Number of automatic attempts made after a failed initial load.
  ///
  /// After these attempts, the source editor stays available and the user can
  /// retry the MathLive editor manually.
  final int autoRetryCount;

  /// Reports editor load, ready, and failure transitions to the host.
  final ValueChanged<MathEditorStatus>? onStatusChanged;

  /// Reports a renderer or load failure before the source fallback is shown.
  final ValueChanged<Object>? onError;

  /// Whether the native document must be replaced for a changed policy.
  bool requiresEditorReloadComparedTo(MathEditorConfig other) =>
      blockNetworkLoads != other.blockNetworkLoads ||
      editorAssetPath != other.editorAssetPath;

  @override
  bool operator ==(Object other) =>
      other is MathEditorConfig &&
      blockNetworkLoads == other.blockNetworkLoads &&
      editorAssetPath == other.editorAssetPath &&
      loadTimeout == other.loadTimeout &&
      autoRetryCount == other.autoRetryCount &&
      onStatusChanged == other.onStatusChanged &&
      onError == other.onError;

  @override
  int get hashCode => Object.hash(
    blockNetworkLoads,
    editorAssetPath,
    loadTimeout,
    autoRetryCount,
    onStatusChanged,
    onError,
  );
}
