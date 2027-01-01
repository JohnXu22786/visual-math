import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart';
import 'linux_webkit_runtime.dart';

class LinuxPage implements CanvasController {
  LinuxPage() : id = _next++;
  static int _next = 0;
  static const _channel = MethodChannel('visual_math/webkit');
  static final _pages = <int, _LinuxWebKitState>{};
  final int id;

  Future<T?> _invoke<T>(String method, [List<Object> args = const []]) =>
      _channel.invokeMethod<T>(method, [id, ...args]);

  Future<void> load(String html) => _invoke<void>('canvas', [html]);

  Future<void> setFocus(bool focus) => _invoke<void>('focus', [focus]);

  Future<void> loadEditor([
    String assetPath =
        'packages/visual_math/assets/vendor/mathlive/editor.html',
  ]) => _invoke<void>('editor', [
    File(Platform.resolvedExecutable).parent.uri
        .resolve('data/flutter_assets/$assetPath')
        .toString(),
  ]);

  Future<dynamic> evaluateJavascript({required String source}) async {
    final result = await _invoke<String>('evaluate', [
      'JSON.stringify((()=>{return $source\n})()) ?? "null"',
    ]);
    return jsonDecode(result!);
  }
}

/// Flutter Linux has no platform views. Keep the native GTK overlay aligned
/// with its Flutter placeholder, including scrolling, offstage tabs and routes.
class LinuxWebKit extends StatefulWidget {
  const LinuxWebKit({
    super.key,
    this.obscured = false,
    required this.onCreated,
    required this.onLoaded,
    required this.onMessage,
    required this.onError,
  });
  final bool obscured;
  final FutureOr<void> Function(LinuxPage) onCreated;
  final FutureOr<void> Function(LinuxPage) onLoaded;
  final void Function(LinuxPage, String) onMessage;
  final ValueChanged<LinuxPage> onError;

  @override
  State<LinuxWebKit> createState() => _LinuxWebKitState();
}

class _LinuxWebKitState extends State<LinuxWebKit> {
  final _page = LinuxPage();
  List<int>? _bounds;
  bool _covered = false;

  @override
  void initState() {
    super.initState();
    if (LinuxPage._pages.isEmpty) {
      LinuxPage._channel.setMethodCallHandler((call) async {
        final args = call.arguments as List;
        await LinuxPage._pages[args.first]?._receive(call.method, args);
      });
    }
    LinuxPage._pages[_page.id] = this;
    _create();
  }

  Future<void> _create() async {
    try {
      await _page._invoke<void>('create');
      if (!mounted) return;
      await widget.onCreated(_page);
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback(_align);
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    } catch (_) {
      if (!mounted) return;
      LinuxWebKitRuntime.instance.reportRuntimeFailure();
      widget.onError(_page);
    }
  }

  Future<void> _receive(String event, List args) async {
    if (!mounted) return;
    switch (event) {
      case 'message':
        widget.onMessage(_page, args[1] as String);
      case 'failed':
        LinuxWebKitRuntime.instance.reportRuntimeFailure();
        widget.onError(_page);
      case 'loaded':
        try {
          await widget.onLoaded(_page);
        } catch (_) {
          if (mounted) widget.onError(_page);
        }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _covered =
        !Visibility.of(context) || ModalRoute.isCurrentOf(context) == false;
  }

  List<int>? _geometry() {
    final box = context.findRenderObject() as RenderBox?;
    if (widget.obscured ||
        _covered ||
        box == null ||
        !box.attached ||
        !box.hasSize)
      return null;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    var clip = rect;
    RenderObject child = box;
    while (child.parent != null) {
      final parent = child.parent!;
      if (!parent.paintsChild(child)) return null;
      final bounds = parent.describeApproximatePaintClip(child);
      if (bounds != null)
        clip = clip.intersect(
          MatrixUtils.transformRect(parent.getTransformTo(null), bounds),
        );
      child = parent;
    }
    if (!clip.isFinite || clip.width < 1 || clip.height < 1) return null;
    return [
      clip.left.round(),
      clip.top.round(),
      clip.width.round(),
      clip.height.round(),
      (rect.left - clip.left).round(),
      (rect.top - clip.top).round(),
      rect.width.round(),
      rect.height.round(),
    ];
  }

  void _align(Duration _) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(_align);
    final bounds = _geometry();
    if (listEquals(bounds, _bounds)) return;
    _bounds = bounds;
    unawaited(
      _page._invoke<void>(
        bounds == null ? 'hide' : 'bounds',
        bounds ?? const [],
      ),
    );
  }

  @override
  void dispose() {
    LinuxPage._pages.remove(_page.id);
    unawaited(_page._invoke<void>('dispose'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
