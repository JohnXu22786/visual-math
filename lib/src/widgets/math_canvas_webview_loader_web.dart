import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

extension type _CanvasWindow(JSObject _) implements JSObject {
  external JSAny? eval(String source);
}

class CanvasController {
  CanvasController(this._frame);
  final web.HTMLIFrameElement _frame;

  Future<void> load(String html) async {
    _frame.srcdoc = html.toJS;
  }

  Future<Object?> evaluateJavascript({required String source}) async =>
      _CanvasWindow(_frame.contentWindow!).eval(source).dartify();
}

Widget buildCanvasView({
  required void Function(CanvasController) onCreated,
  required void Function(CanvasController, String) onMessage,
  required void Function(CanvasController) onLoaded,
  required void Function(CanvasController, String) onError,
}) => HtmlElementView.fromTagName(
  tagName: 'iframe',
  onElementCreated: (element) {
    final frame = element as web.HTMLIFrameElement;
    frame.title = 'JSXGraph';
    frame.style.border = '0';
    final canvas = CanvasController(frame);
    frame.addEventListener(
      'math-canvas',
      ((web.CustomEvent event) {
        onMessage(canvas, (event.detail as JSString).toDart);
      }).toJS,
    );
    frame.onLoad.listen((_) {
      if (frame.contentDocument?.URL == 'about:srcdoc') onLoaded(canvas);
    });
    frame.onError.listen((_) => onError(canvas, 'iframe'));
    onCreated(canvas);
  },
);
