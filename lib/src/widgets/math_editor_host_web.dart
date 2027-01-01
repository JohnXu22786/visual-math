import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

// Objects from the iframe have a different Object.prototype, so dartify()
// cannot reliably turn them into Dart maps.
@JS('JSON.stringify')
external String _encode(JSAny value);

Object? _decode(JSAny? value) =>
    value == null ? null : jsonDecode(_encode(value));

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
}) => _EditorFrame((frame) {
  frame.title = 'MathLive';
  frame.style.border = '0';
  // Offstage and cached rows can exist indefinitely before Flutter
  // attaches the iframe. Its navigation cannot start until then.
  final observer = web.ResizeObserver(
    ((JSArray<web.ResizeObserverEntry> _, web.ResizeObserver observer) {
      if (!frame.isConnected) return;
      observer.disconnect();
      onAttached();
    }).toJS,
  )..observe(frame);
  frame.onLoad.listen((_) {
    observer.disconnect();
    onAttached();
    try {
      final bridge = frame.contentWindow!.getProperty<JSObject>(
        'stroomMath'.toJS,
      );
      if (!onCreated(
        (method, args) async => _decode(
          bridge.callMethodVarArgs<JSAny?>(
            method.toJS,
            args.map((value) => value.jsify()).toList(),
          ),
        ),
      ))
        return;
      // Pointer events inside an iframe never reach Flutter's Listener.
      frame.contentDocument!.addEventListener(
        'pointerdown',
        ((web.Event _) => onPointerDown()).toJS,
        true.toJS,
      );
      bridge.callMethod<JSAny?>(
        'connectWeb'.toJS,
        ((JSObject message) {
          onMessage(_decode(message) as Map<String, dynamic>);
        }).toJS,
      );
    } catch (_) {
      onError();
    }
  });
  frame.src = 'assets/$editorAssetPath';
});

class _EditorFrame extends StatefulWidget {
  const _EditorFrame(this.initialize);
  final ValueChanged<web.HTMLIFrameElement> initialize;

  @override
  State<_EditorFrame> createState() => _EditorFrameState();
}

class _EditorFrameState extends State<_EditorFrame> {
  web.HTMLIFrameElement? _frame;
  bool _covered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Flutter modal barriers cannot intercept events inside an iframe.
    _covered = ModalRoute.isCurrentOf(context) == false;
    _frame?.inert = _covered;
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
    tagName: 'iframe',
    onElementCreated: (element) {
      final frame = element as web.HTMLIFrameElement;
      _frame = frame;
      frame.inert = _covered;
      widget.initialize(frame);
    },
  );
}
