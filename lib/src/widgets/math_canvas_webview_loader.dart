import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'canvas_controller.dart';
import 'linux_webkit.dart';

export 'canvas_controller.dart';

class _NativeController implements CanvasController {
  _NativeController(this._controller);
  final InAppWebViewController _controller;

  Future<void> load(String html) => _controller.loadData(data: html);
  Future<dynamic> evaluateJavascript({required String source}) =>
      _controller.evaluateJavascript(source: source);

  @override
  bool operator ==(Object other) =>
      other is _NativeController &&
      other._controller.platform == _controller.platform;

  @override
  int get hashCode => _controller.platform.hashCode;
}

Widget buildCanvasView({
  required void Function(CanvasController) onCreated,
  required void Function(CanvasController, String) onMessage,
  required void Function(CanvasController) onLoaded,
  required void Function(CanvasController, String) onError,
}) {
  if (defaultTargetPlatform == TargetPlatform.linux) {
    return LinuxWebKit(
      onCreated: onCreated,
      onLoaded: (page) async {
        await page.evaluateJavascript(
          source: """window.flutter_inappwebview = {
          callHandler: (_, payload) => window.webkit.messageHandlers.visualMath.postMessage(payload)
        }""",
        );
        onLoaded(page);
      },
      onMessage: onMessage,
      onError: (page) => onError(page, 'WebKitGTK 不可用'),
    );
  }
  return InAppWebView(
    initialSettings: InAppWebViewSettings(
      javaScriptEnabled: true,
      transparentBackground: true,
      verticalScrollBarEnabled: false,
      horizontalScrollBarEnabled: false,
      disableDefaultErrorPage: true,
      supportZoom: false,
    ),
    onWebViewCreated: (controller) {
      final canvas = _NativeController(controller);
      try {
        controller.addJavaScriptHandler(
          handlerName: 'MathCanvasChannel',
          callback: (args) {
            if (args.isNotEmpty && args.first is String)
              onMessage(canvas, args.first);
          },
        );
      } catch (e) {
        debugPrint('[MathCanvas] JS handler bridge unavailable: $e');
      }
      onCreated(canvas);
    },
    onConsoleMessage: (ctrl, message) {
      const prefix = 'MATH_CANVAS_MESSAGE:';
      if (message.message.startsWith(prefix)) {
        onMessage(
          _NativeController(ctrl),
          message.message.substring(prefix.length),
        );
      }
    },
    onLoadStop: (ctrl, url) => onLoaded(_NativeController(ctrl)),
    onReceivedError: (ctrl, request, error) {
      if (request.isForMainFrame != false) {
        onError(_NativeController(ctrl), error.description);
      }
    },
  );
}
