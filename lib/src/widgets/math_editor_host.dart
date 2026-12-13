import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

Widget buildMathEditor({
  required bool Function(Future<dynamic> Function(String, List<Object>))
  onCreated,
  required ValueChanged<Map<String, dynamic>> onMessage,
  required VoidCallback onAttached,
  required VoidCallback onPointerDown,
  required VoidCallback onError,
}) => Listener(
  onPointerDown: (_) => onPointerDown(),
  child: InAppWebView(
    initialFile: 'packages/visual_math/assets/vendor/mathlive/editor.html',
    initialSettings: InAppWebViewSettings(
      javaScriptEnabled: true,
      blockNetworkLoads: true,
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
  ),
);
