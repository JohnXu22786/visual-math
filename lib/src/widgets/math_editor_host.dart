import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'linux_webkit.dart';

Widget buildMathEditor({
  required bool blockNetworkLoads,
  required String editorAssetPath,
  required bool obscured,
  required bool Function(Future<dynamic> Function(String, List<Object>))
  onCreated,
  required ValueChanged<Map<String, dynamic>> onMessage,
  required VoidCallback onAttached,
  required VoidCallback onPointerDown,
  required VoidCallback onError,
}) {
  if (defaultTargetPlatform == TargetPlatform.android && Platform.isAndroid) {
    return _AndroidMathEditor(
      blockNetworkLoads: blockNetworkLoads,
      editorAssetPath: editorAssetPath,
      onCreated: onCreated,
      onMessage: onMessage,
      onPointerDown: onPointerDown,
      onError: onError,
    );
  }
  if (defaultTargetPlatform == TargetPlatform.linux) {
    return LinuxWebKit(
      obscured: obscured,
      onCreated: (page) async {
        if (onCreated(
          (method, args) => page.evaluateJavascript(
            source:
                'window.stroomMath.$method(${args.map(jsonEncode).join(', ')})',
          ),
        ))
          await page.loadEditor(editorAssetPath);
      },
      onLoaded: (page) async {
        await page.evaluateJavascript(
          source: """(()=>{
          const post = value => window.webkit.messageHandlers.visualMath.postMessage(value);
          document.addEventListener('pointerdown', () => post('pointer'), true);
          window.stroomMath.connectWeb(
            message => post(JSON.stringify(message)),
            active => post(active ? 'focus' : 'blur')
          );
        })()""",
        );
      },
      onMessage: (page, payload) async {
        if (payload == 'pointer') {
          onPointerDown();
        } else if (payload == 'focus' || payload == 'blur') {
          await page.setFocus(payload == 'focus');
        } else {
          onMessage(jsonDecode(payload) as Map<String, dynamic>);
        }
      },
      onError: (_) => onError(),
    );
  }
  return Listener(
    onPointerDown: (_) => onPointerDown(),
    child: InAppWebView(
      initialFile: editorAssetPath,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        blockNetworkLoads: blockNetworkLoads,
        useShouldOverrideUrlLoading: true,
        useOnRenderProcessGone: true,
        transparentBackground: true,
        disableContextMenu: false,
        supportZoom: false,
      ),
      onWebViewCreated: (controller) {
        if (!onCreated(
          (method, args) => controller.evaluateJavascript(
            source:
                'window.stroomMath.$method(${args.map(jsonEncode).join(', ')})',
          ),
        ))
          return;
        controller.addJavaScriptHandler(
          handlerName: 'StroomMathEditor',
          callback: (args) {
            if (args.isNotEmpty && args.first is Map) {
              onMessage(Map<String, dynamic>.from(args.first as Map));
            }
            return null;
          },
        );
      },
      onLoadStop: (_, _) {},
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame == true) onError();
      },
      onRenderProcessGone: (_, _) => onError(),
      shouldOverrideUrlLoading: (_, action) async {
        final uri = action.request.url;
        return uri?.scheme == 'file' &&
                uri?.path.endsWith('/$editorAssetPath') == true
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
    ),
  );
}

class _AndroidMathEditor extends StatefulWidget {
  const _AndroidMathEditor({
    required this.blockNetworkLoads,
    required this.editorAssetPath,
    required this.onCreated,
    required this.onMessage,
    required this.onPointerDown,
    required this.onError,
  });

  final bool blockNetworkLoads;
  final String editorAssetPath;
  final bool Function(Future<dynamic> Function(String, List<Object>)) onCreated;
  final ValueChanged<Map<String, dynamic>> onMessage;
  final VoidCallback onPointerDown;
  final VoidCallback onError;

  @override
  State<_AndroidMathEditor> createState() => _AndroidMathEditorState();
}

class _AndroidMathEditorState extends State<_AndroidMathEditor> {
  MethodChannel? _channel;

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  Future<dynamic> _evaluate(String method, List<Object> args) async {
    final channel = _channel;
    if (channel == null) return null;
    final result = await channel.invokeMethod<String>('evaluateJavascript', {
      'source': 'window.stroomMath.$method(${args.map(jsonEncode).join(', ')})',
    });
    if (result == null || result == 'null' || result == 'undefined') {
      return null;
    }
    try {
      return jsonDecode(result);
    } on FormatException {
      return result;
    }
  }

  void _onPlatformViewCreated(int id) {
    final channel = MethodChannel('visual_math/editor/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'message' && call.arguments is String) {
        final payload = call.arguments as String;
        widget.onMessage(jsonDecode(payload) as Map<String, dynamic>);
      } else if (call.method == 'rendererGone' || call.method == 'loadError') {
        widget.onError();
      }
    });
    if (widget.onCreated(_evaluate)) {
      channel.invokeMethod<void>('attach').catchError((Object _) {
        if (mounted && identical(_channel, channel)) widget.onError();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => widget.onPointerDown(),
    child: AndroidView(
      viewType: 'visual_math/editor',
      creationParams: <String, Object>{
        'assetPath': widget.editorAssetPath,
        'blockNetworkLoads': widget.blockNetworkLoads,
      },
      creationParamsCodec: const StandardMessageCodec(),
      onPlatformViewCreated: _onPlatformViewCreated,
    ),
  );
}
