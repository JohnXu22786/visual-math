import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class CanvasController {
  CanvasController(this._controller);
  final InAppWebViewController _controller;

  Future<void> load(String html) => _controller.loadData(data: html);
  Future<dynamic> evaluateJavascript({required String source}) =>
      _controller.evaluateJavascript(source: source);

  @override
  bool operator ==(Object other) =>
      other is CanvasController &&
      other._controller.platform == _controller.platform;

  @override
  int get hashCode => _controller.platform.hashCode;
}

Widget buildCanvasView({
  required void Function(CanvasController) onCreated,
  required void Function(CanvasController, String) onMessage,
  required void Function(CanvasController) onLoaded,
  required void Function(CanvasController, String) onError,
}) => InAppWebView(
  initialSettings: InAppWebViewSettings(
    javaScriptEnabled: true,
    transparentBackground: true,
    verticalScrollBarEnabled: false,
    horizontalScrollBarEnabled: false,
    disableDefaultErrorPage: true,
    supportZoom: false,
  ),
  onWebViewCreated: (controller) {
    final canvas = CanvasController(controller);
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
        CanvasController(ctrl),
        message.message.substring(prefix.length),
      );
    }
  },
  onLoadStop: (ctrl, url) => onLoaded(CanvasController(ctrl)),
  onReceivedError: (ctrl, request, error) {
    if (request.isForMainFrame != false) {
      onError(CanvasController(ctrl), error.description);
    }
  },
);
