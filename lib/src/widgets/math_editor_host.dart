import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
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
