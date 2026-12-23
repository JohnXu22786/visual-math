import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'linux_webkit_support_stub.dart'
    if (dart.library.io) 'linux_webkit_support.dart';
import 'linux_webkit_runtime_stub.dart'
    if (dart.library.io) 'linux_webkit_runtime.dart';

import '../models/math_expression.dart';
import 'jsxgraph.g.dart';
import 'math_canvas_webview_loader.dart'
    if (dart.library.js_interop) 'math_canvas_webview_loader_web.dart';

/// Callback types for WebView → Flutter communication.
typedef OnCoordinateUpdate = void Function(List<Map<String, dynamic>> points);
typedef OnViewportChange = void Function(
  double xMin,
  double yMin,
  double xMax,
  double yMax,
);
typedef OnReady = void Function();
typedef OnError = void Function(String message);

/// An offline JSXGraph canvas in a native WebView or a direct Web iframe.
/// It provides two-way communication:
/// - Flutter → WebView: update expression, parameters, viewport
/// - WebView → Flutter: coordinate updates, viewport changes, ready signal
class MathCanvasWebView extends StatefulWidget {
  /// Initial JavaScript expression to plot.
  final String initialExpression;

  /// Counter for unique board IDs across multiple instances.
  static int _boardIdCounter = 0;

  /// Whether to show the WebView widget (false in tests to avoid platform issues).
  final bool initialShowWebView;

  /// Called when the WebView has loaded and JSXGraph is ready.
  final OnReady? onReady;

  /// Called when coordinate data is computed and sent from the WebView.
  final OnCoordinateUpdate? onCoordinateUpdate;

  /// Called when the viewport changes (user pans/zooms).
  final OnViewportChange? onViewportChange;

  /// Called when an error occurs in the WebView.
  final OnError? onError;

  /// Opens the host app's Linux runtime help from an unavailable canvas state.
  final VoidCallback? onLinuxRuntimeHelp;

  const MathCanvasWebView({
    super.key,
    this.initialExpression = '',
    this.initialShowWebView = true,
    this.onReady,
    this.onCoordinateUpdate,
    this.onViewportChange,
    this.onError,
    this.onLinuxRuntimeHelp,
  });

  static String _errorLabels(bool english) => jsonEncode({
    'syntax': english ? 'Expression syntax error: ' : '表达式语法错误: ',
    'plot': english ? 'Plotting error: ' : '绘图错误: ',
    'unknown': english ? 'Unknown error: ' : '未知错误: ',
  });

  /// Build a complete HTML document with JSXGraph for 2D function plotting.
  ///
  /// The HTML includes:
  /// - Embedded JSXGraph library and styles
  /// - A board with axes, grid, pan, and zoom
  /// - JavaScript channel communication bridge for Flutter ↔ WebView
  /// - Dynamic expression updating via window.setExpression()
  /// - Coordinate reporting via onCoordinateUpdate callback
  /// - Viewport change reporting via onViewportChange callback
  static String buildMathHtml(
    String jsExpression, {
    Map<String, double> initialParameters = const {},
    bool isEnglish = false,
  }) {
    _boardIdCounter++;
    final boardId = 'jxgbox_$_boardIdCounter';
    final encodedExpression = jsonEncode(jsExpression)
        .replaceAll('<', r'\u003c')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
    final safeInitialParameters = <String, double>{
      for (final entry in initialParameters.entries)
        if (RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(entry.key) &&
            entry.value.isFinite)
          entry.key: entry.value,
    };
    final encodedInitialParameters = jsonEncode(safeInitialParameters);

    return '''
<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, user-scalable=no">
  <script id="jsxgraph-core">$jsxGraphScript</script>
  <style>$jsxGraphStyle</style>
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body {
      width: 100%;
      height: 100%;
      overflow: hidden;
      background: transparent;
    }
    #board-container {
      width: 100%;
      height: 100%;
      position: relative;
    }
    .JXGtext {
      font-family: 'Times New Roman', serif;
    }
    .error-message {
      position: absolute;
      top: 16px;
      left: 16px;
      right: 16px;
      padding: 12px 16px;
      background: rgba(220, 38, 38, 0.9);
      color: #fff;
      border-radius: 8px;
      font-family: monospace;
      font-size: 13px;
      z-index: 100;
      display: none;
    }
  </style>
</head>
<body>
  <div id="board-container">
    <div id="$boardId" style="width:100%;height:100%;"></div>
    <div class="error-message" id="error-message"></div>
  </div>

  <script>
    // ==================================================================
    // JSXGraph Board Initialization
    // ==================================================================
    var board = JXG.JSXGraph.initBoard('$boardId', {
      boundingbox: [-10, 10, 10, -10],
      axis: true,
      grid: true,
      showNavigation: false,
      showCopyright: false,
      keepaspectratio: true,
      pan: { enabled: true, needTwoFingers: false },
      zoom: { factorX: 1.25, factorY: 1.25 },
    });

    // Current plotted function curve (null if none)
    var currentCurve = null;

    // ==================================================================
    // Flutter Communication Bridge
    // ==================================================================
    // Send messages back to Flutter via the InAppWebView JavaScript channel.
    // The channel name must match the Flutter side: 'MathCanvasChannel'
    // ==================================================================

    function sendToFlutter(message) {
      var payload = JSON.stringify(message);
      try {
        if (window.flutter_inappwebview &&
            typeof window.flutter_inappwebview.callHandler === 'function') {
          window.flutter_inappwebview.callHandler('MathCanvasChannel', payload);
          return;
        }
      } catch(e) {
        console.error('Flutter bridge error:', e);
      }
      if (window.frameElement) {
        window.frameElement.dispatchEvent(new CustomEvent('math-canvas', {detail: payload}));
        return;
      }
      // Native fallback for platforms without the handler bridge.
      console.log('MATH_CANVAS_MESSAGE:' + payload);
    }

    // ==================================================================
    // Coordinate Tracking
    // ==================================================================
    // When plot is rendered, periodically sample points and send to Flutter
    // ==================================================================

    var coordinateTimer = null;

    function startCoordinateTracking(expression, paramStr) {
      stopCoordinateTracking();
      coordinateTimer = setInterval(function() {
        try {
          if (!board || !expression) return;
          var bbox = board.getBoundingBox();
          var xMin = bbox[0], yMin = bbox[3], xMax = bbox[2], yMax = bbox[1];
          var points = [];
          for (var i = 0; i <= 50; i++) {
            var fraction = i / 50;
            var x = xMin * (1 - fraction) + xMax * fraction;
            var func = new Function('x', paramStr + 'return (' + expression + String.fromCharCode(10) + ');');
            try {
              var y = func(x);
              if (isFinite(y) && y >= yMin - 1 && y <= yMax + 1) {
                points.push({x: x, y: y});
              }
            } catch(e) {
              // Skip invalid points
            }
          }
          sendToFlutter({
            type: 'coordinateUpdate',
            points: points.slice(0, 200) // Limit to 200 points
          });
        } catch(e) {
          // Coordinate tracking error - ignore
        }
      }, 1000);
    }

    function stopCoordinateTracking() {
      if (coordinateTimer) {
        clearInterval(coordinateTimer);
        coordinateTimer = null;
      }
    }

    // ==================================================================
    // Viewport Change Reporting
    // ==================================================================

    var lastViewportReport = 0;
    var viewportReportTimer = null;
    function reportViewport() {
      try {
        var bbox = board.getBoundingBox();
        sendToFlutter({
          type: 'viewportChange',
          xMin: bbox[0],
          yMin: bbox[3],
          xMax: bbox[2],
          yMax: bbox[1]
        });
      } catch(e) {}
    }

    board.on('boundingbox', function() {
      var now = Date.now();
      if (now - lastViewportReport >= 300) {
        lastViewportReport = now;
        if (viewportReportTimer !== null) {
          clearTimeout(viewportReportTimer);
          viewportReportTimer = null;
        }
        reportViewport();
        return;
      }

      if (viewportReportTimer === null) {
        viewportReportTimer = setTimeout(function() {
          viewportReportTimer = null;
          lastViewportReport = Date.now();
          reportViewport();
        }, 300 - (now - lastViewportReport));
      }
    });

    // ==================================================================
    // Plot Function
    // ==================================================================

    var errorLabels = ${_errorLabels(isEnglish)};
    var currentExpression = $encodedExpression;
    var initialParameters = $encodedInitialParameters;
    var currentParameters = initialParameters || {};

    function plotFunction(expression, parameters) {
      try {
        // Remove old curve
        if (currentCurve) {
          board.removeObject(currentCurve);
          currentCurve = null;
        }

        if (!expression || expression.trim() === '') {
          currentExpression = expression;
          stopCoordinateTracking();
          hideError();
          return;
        }

        // Build the parameter scope
        var paramStr = 'var __vmParams = ' + JSON.stringify(parameters || {}) + '; ';
        if (parameters) {
          for (var key in parameters) {
            if (Object.prototype.hasOwnProperty.call(parameters, key) &&
                key !== '__vmParams' && key !== 'Math' && key !== 'Number' &&
                key !== 'NaN' && key !== 'x') {
              try {
                new Function('var ' + key + ';');
                paramStr += 'var ' + key + ' = ' + parameters[key] + '; ';
              } catch (_) {
                // Reserved JavaScript words are accessed through __vmParams.
              }
            }
          }
        }

        // Create a function that evaluates the expression
        var func = null;
        try {
          func = new Function('x', paramStr + 'return (' + expression + String.fromCharCode(10) + ');');
          // Test with a few values
          func(0);
          func(1);
          func(-1);
        } catch(e) {
          stopCoordinateTracking();
          showError('syntax', e.message);
          return;
        }

        // Create the function plot
        try {
          currentCurve = board.create('functiongraph', [
            func,
            function() { return board.getBoundingBox()[0]; },
            function() { return board.getBoundingBox()[2]; }
          ], {
            strokeColor: '#3b82f6',
            strokeWidth: 2.5,
            highlightStrokeColor: '#2563eb',
            highlightStrokeWidth: 3,
          });
          hideError();
          currentExpression = expression;

          // Start sending coordinate data
          startCoordinateTracking(expression, paramStr);
        } catch(e) {
          showError('plot', e.message);
        }
      } catch(e) {
        showError('unknown', e.message);
      }
    }

    window.setErrorLabels = function(labels) {
      errorLabels = labels;
      var el = document.getElementById('error-message');
      if (el && el.dataset.kind) showError(el.dataset.kind, el.dataset.detail);
    };

    function showError(kind, detail) {
      var el = document.getElementById('error-message');
      if (el) {
        el.dataset.kind = kind;
        el.dataset.detail = String(detail);
        el.textContent = errorLabels[kind] + el.dataset.detail;
        el.style.display = 'block';
      }
    }

    function hideError() {
      var el = document.getElementById('error-message');
      if (el) {
        delete el.dataset.kind;
        delete el.dataset.detail;
        el.style.display = 'none';
      }
    }

    // ==================================================================
    // Flutter → WebView API
    // ==================================================================
    // These functions are called from Flutter via evaluateJavascript.
    // ==================================================================

    // Set/update the expression to plot
    window.setExpression = function(expression, parameters) {
      try {
        currentParameters = parameters ? JSON.parse(parameters) : {};
        plotFunction(expression, currentParameters);
      } catch(e) {
        currentParameters = {};
        plotFunction(expression, currentParameters);
      }
    };

    // Update parameter values without changing the expression
    window.updateParameters = function(parametersJson) {
      try {
        var params = JSON.parse(parametersJson);
        currentParameters = Object.assign({}, currentParameters, params);
        plotFunction(currentExpression, currentParameters);
      } catch(e) {
        console.error('updateParameters error:', e);
      }
    };

    // Reset the view to default bounds
    window.resetView = function() {
      board.setBoundingBox([-10, 10, 10, -10]);
    };

    // Set viewport bounds
    window.setViewport = function(xMin, yMin, xMax, yMax) {
      if (![xMin, yMin, xMax, yMax].every(Number.isFinite) ||
          xMax <= xMin || yMax <= yMin) return;
      board.setBoundingBox([xMin, yMax, xMax, yMin]);
    };

    // ==================================================================
    // Initial Plot
    // ==================================================================

    // Plot initial expression if non-empty
    if (currentExpression) {
      plotFunction(currentExpression, initialParameters);
    }
    window.mathCanvasInitialized = true;
  </script>
</body>
</html>
''';
  }

  @override
  State<MathCanvasWebView> createState() => MathCanvasWebViewState();
}

enum _CanvasFailure { load, engine }

/// The state class for [MathCanvasWebView], exposing methods that can be
/// called from the parent widget to control the canvas.
class _CanvasCommand {
  _CanvasCommand(this.source, this.completer, [this.onApplied]);
  final String source;
  final Completer<void>? completer;
  final VoidCallback? onApplied;
}

class MathCanvasWebViewState extends State<MathCanvasWebView> {
  CanvasController? _webViewController;
  late bool _runtimePreferenceLoaded;
  late bool _runtimeAvailable;
  int _hostGeneration = 0;
  int? _linuxFailureGeneration;

  String Function()? _hostFailure;
  bool _isEnglish = false;

  String get _initializationFailure =>
      _isEnglish ? 'Graph engine initialization failed' : '绘图引擎初始化失败';

  String get _webKitUnavailable =>
      _isEnglish ? 'WebKitGTK is unavailable' : 'WebKitGTK 不可用';

  String get _hostFailureMessage {
    final detail = _hostFailure!();
    return _isEnglish
        ? 'The standalone canvas is unavailable: $detail'
        : '独立画布不可用：$detail';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final english = Localizations.maybeLocaleOf(context)?.languageCode == 'en';
    if (_isEnglish == english) return;
    _isEnglish = english;
    if (_webViewController != null) {
      final labels = MathCanvasWebView._errorLabels(english);
      unawaited(
        _enqueue('window.setErrorLabels($labels);').catchError((Object e) {
          debugPrint('[MathCanvas] Error label update failed: $e');
        }),
      );
    }
  }

  String? get _unavailable {
    if (kIsWeb) return null;
    if (defaultTargetPlatform == TargetPlatform.fuchsia) {
      return _isEnglish
          ? 'The standalone canvas is unavailable on this platform.'
          : '此平台独立画布不可用';
    }
    if (defaultTargetPlatform == TargetPlatform.linux &&
        !LinuxWebKitRuntime.instance.preferenceLoaded) {
      return null;
    }
    if (_hostFailure != null) return _hostFailureMessage;
    if (defaultTargetPlatform == TargetPlatform.linux &&
        LinuxWebKitRuntime.instance.preference == LinuxWebKitPreference.basic) {
      return _isEnglish
          ? 'The standalone canvas needs the full Linux WebKitGTK runtime.'
          : '独立画布需要完整的 Linux WebKitGTK 运行环境';
    }
    if (defaultTargetPlatform == TargetPlatform.linux && !hasLinuxWebKit) {
      return _isEnglish
          ? 'The standalone canvas is unavailable: Linux WebKitGTK 4.1 is not ready.'
          : '独立画布不可用：Linux WebKitGTK 4.1 尚未就绪';
    }
    return null;
  }

  void _reportUnavailable() {
    final message = _unavailable;
    if (message == null ||
        !widget.initialShowWebView ||
        (defaultTargetPlatform == TargetPlatform.linux &&
            !LinuxWebKitRuntime.instance.preferenceLoaded))
      return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.initialShowWebView) return;
      if (defaultTargetPlatform == TargetPlatform.linux &&
          !LinuxWebKitRuntime.instance.preferenceLoaded)
        return;
      final latest = _unavailable;
      if (latest != null) widget.onError?.call(latest);
    });
  }

  _CanvasFailure? _failure;
  String? _failureDetail;
  bool _loadFinished = false;
  Set<String> _allowedParameters = {};
  final List<_CanvasCommand> _pendingCommands = [];
  String? _loadedInitialExpression;
  String? _appliedExpression;
  final Map<String, double> _appliedParameters = {};
  bool _pageReady = false;
  bool _startupComplete = false;
  CanvasController? _drainingController;

  @override
  void initState() {
    super.initState();
    _runtimePreferenceLoaded = LinuxWebKitRuntime.instance.preferenceLoaded;
    _runtimeAvailable = hasLinuxWebKit;
    LinuxWebKitRuntime.instance.addListener(_onRuntimeChanged);
    _reportUnavailable();
    final parsed = MathExpression.fromInput(widget.initialExpression);
    _allowedParameters =
        parsed.isValid && parsed.type == MathExpressionType.explicit
        ? parsed.parameters
        : {};
  }

  void _onRuntimeChanged() {
    if (!mounted || defaultTargetPlatform != TargetPlatform.linux) return;
    final preferenceLoaded = LinuxWebKitRuntime.instance.preferenceLoaded;
    final preferenceJustLoaded = !_runtimePreferenceLoaded && preferenceLoaded;
    _runtimePreferenceLoaded = preferenceLoaded;
    final available = hasLinuxWebKit;
    final availabilityChanged = available != _runtimeAvailable;
    _runtimeAvailable = available;
    if (availabilityChanged) {
      // WebKitGTK reports runtime loss before invoking the failing host's
      // onError. Retire its commands now, but accept that error exactly once.
      final retiring = _hostGeneration++;
      _linuxFailureGeneration = null;
      if (!available &&
          widget.initialShowWebView &&
          LinuxWebKitRuntime.instance.status ==
              LinuxWebKitStatus.runtimeFailure) {
        _linuxFailureGeneration = retiring;
        // A different canvas may have reported the shared runtime failure.
        // Never leave our retired host authorized for a future error.
        scheduleMicrotask(() {
          if (_linuxFailureGeneration == retiring)
            _linuxFailureGeneration = null;
        });
      }
    }
    if (available) {
      _hostFailure = null;
    } else if (availabilityChanged ||
        _webViewController != null ||
        _pageReady ||
        _pendingCommands.isNotEmpty) {
      _webViewController = null;
      _loadFinished = false;
      _pageReady = false;
      _startupComplete = false;
      _loadedInitialExpression = null;
      _appliedExpression = null;
      _appliedParameters.clear();
      _cancelPendingFutures();
    }
    setState(() {});
    if (preferenceJustLoaded) _reportUnavailable();
  }

  Future<void> _enqueue(String source, [VoidCallback? onApplied]) async {
    if (_unavailable != null) return;
    final completer = _pageReady ? Completer<void>() : null;
    _pendingCommands.add(_CanvasCommand(source, completer, onApplied));
    unawaited(_drainCommands());
    if (completer != null) await completer.future;
  }

  Future<void> _drainCommands() async {
    if (!_pageReady ||
        _webViewController == null ||
        _drainingController == _webViewController)
      return;
    final ctrl = _webViewController!;
    _drainingController = ctrl;
    try {
      while (mounted &&
          _pageReady &&
          ctrl == _webViewController &&
          _pendingCommands.isNotEmpty) {
        final command = _pendingCommands.first;
        try {
          await ctrl.evaluateJavascript(source: command.source);
          if (!mounted || !_pageReady || ctrl != _webViewController) break;
          command.onApplied?.call();
          if (command.completer != null && !command.completer!.isCompleted) {
            command.completer!.complete();
          }
        } catch (e, stack) {
          if (!mounted || !_pageReady || ctrl != _webViewController) break;
          if (command.completer != null && !command.completer!.isCompleted) {
            command.completer!.completeError(e, stack);
          } else {
            debugPrint('[MathCanvas] Command failed: $e');
          }
        }
        _pendingCommands.removeAt(0);
      }
    } finally {
      if (_drainingController == ctrl) _drainingController = null;
    }
  }

  void _cancelPendingFutures() {
    for (final command in _pendingCommands) {
      if (command.completer != null && !command.completer!.isCompleted) {
        command.completer!.completeError(
          StateError('WebView was replaced or disposed'),
        );
      }
    }
    _pendingCommands.clear();
  }

  @override
  void didUpdateWidget(covariant MathCanvasWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.initialShowWebView) _reportUnavailable();
    if (oldWidget.initialShowWebView && !widget.initialShowWebView) {
      _hostGeneration++;
      _linuxFailureGeneration = null;
      _hostFailure = null;
      _failure = null;
      _failureDetail = null;
      _cancelPendingFutures();
      _webViewController = null;
      _loadFinished = false;
      _pageReady = false;
      _startupComplete = false;
    }
    if (!_startupComplete &&
        oldWidget.initialExpression != widget.initialExpression) {
      if (_webViewController != null || _pendingCommands.isNotEmpty) {
        if (_webViewController != null) {
          _loadedInitialExpression = widget.initialExpression;
        }
        unawaited(
          setExpression(widget.initialExpression, null).catchError((Object e) {
            debugPrint('[MathCanvas] Initial expression update failed: $e');
          }),
        );
      } else {
        final parsed = MathExpression.fromInput(widget.initialExpression);
        _allowedParameters =
            parsed.isValid && parsed.type == MathExpressionType.explicit
            ? parsed.parameters
            : {};
      }
    }
  }

  @override
  void dispose() {
    LinuxWebKitRuntime.instance.removeListener(_onRuntimeChanged);
    _cancelPendingFutures();
    _webViewController = null;
    _pageReady = false;
    _startupComplete = false;
    _pendingCommands.clear();

    super.dispose();
  }

  void _onWebViewCreated(CanvasController controller) {
    if (_webViewController != null) _cancelPendingFutures();
    // A new document receives the latest labels directly in its HTML.
    _pendingCommands.removeWhere(
      (command) => command.source.startsWith('window.setErrorLabels('),
    );
    if (_loadedInitialExpression == widget.initialExpression) {
      final replay = <_CanvasCommand>[];
      final expression = _appliedExpression;
      final parameters = Map<String, double>.of(_appliedParameters);
      if (expression != null) {
        replay.add(
          _CanvasCommand(expression, null, () {
            _appliedExpression = expression;
            _appliedParameters.clear();
          }),
        );
      }
      if (parameters.isNotEmpty) {
        replay.add(
          _CanvasCommand(
            'window.updateParameters(${jsonEncode(jsonEncode(parameters))});',
            null,
            () => _appliedParameters.addAll(parameters),
          ),
        );
      }
      _pendingCommands.insertAll(0, replay);
    }
    _loadedInitialExpression = widget.initialExpression;
    _appliedExpression = null;
    _appliedParameters.clear();
    _webViewController = controller;
    _loadFinished = false;
    _pageReady = false;
    _startupComplete = false;

    // Load initial HTML
    final initialParsed = MathExpression.fromInput(widget.initialExpression);
    final initialAllowedParameters =
        initialParsed.isValid &&
            initialParsed.type == MathExpressionType.explicit
        ? initialParsed.parameters
        : <String>{};
    if (!_pendingCommands.any(
      (command) => command.source.startsWith('window.setExpression('),
    )) {
      _allowedParameters = initialAllowedParameters;
    }
    final initialExpression =
        widget.initialExpression.isNotEmpty &&
            initialParsed.isValid &&
            initialParsed.type == MathExpressionType.explicit
        ? MathExpression.toJsExpression(widget.initialExpression)
        : '';
    final initialParameters = {
      for (final name in initialAllowedParameters) name: 1.0,
    };
    final html = MathCanvasWebView.buildMathHtml(
      initialExpression,
      initialParameters: initialParameters,
      isEnglish: _isEnglish,
    );
    controller.load(html).catchError((Object error) {
      if (mounted && controller == _webViewController) {
        _loadError(controller, () => error.toString());
      }
    });
  }

  void _loadError(CanvasController controller, String Function() description) {
    if (!mounted) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      // Creation can fail before onCreated. The web process can also exit
      // after readiness, leaving no receiver for outstanding commands.
      if (_hostFailure != null ||
          !widget.initialShowWebView ||
          (_webViewController != null && controller != _webViewController))
        return;
      _cancelPendingFutures();
      _webViewController = null;
      _pageReady = false;
      _startupComplete = false;
      setState(() => _hostFailure = description);
      widget.onError?.call(_hostFailureMessage);
      return;
    }
    if (_loadFinished || controller != _webViewController) return;
    final detail = description();
    _failStartup(
      _CanvasFailure.load,
      _isEnglish ? 'WebView failed to load: $detail' : 'WebView加载失败: $detail',
      detail: detail,
    );
  }

  void _failStartup(_CanvasFailure failure, String message, {String? detail}) {
    setState(() {
      _failure = failure;
      _failureDetail = detail;
      _webViewController = null;
      _loadFinished = true;
    });
    widget.onError?.call(message);
  }

  void _handleWebViewMessage(Map<String, dynamic> message) {
    final type = message['type'] as String?;
    switch (type) {
      case 'coordinateUpdate':
        final points =
            (message['points'] as List<dynamic>?)
                ?.cast<Map<String, dynamic>>() ??
            [];
        widget.onCoordinateUpdate?.call(points);
        break;
      case 'viewportChange':
        final xMin = (message['xMin'] as num?)?.toDouble() ?? -10;
        final yMin = (message['yMin'] as num?)?.toDouble() ?? -10;
        final xMax = (message['xMax'] as num?)?.toDouble() ?? 10;
        final yMax = (message['yMax'] as num?)?.toDouble() ?? 10;
        widget.onViewportChange?.call(xMin, yMin, xMax, yMax);
        break;
      default:
        debugPrint('[MathCanvas] Unknown message type: $type');
    }
  }

  // -----------------------------------------------------------------
  // Public API called by parent widget
  // -----------------------------------------------------------------

  /// Set/update the expression to plot on the canvas.
  Future<void> setExpression(
    String expression,
    Map<String, double>? parameters,
  ) async {
    final parsed = MathExpression.fromInput(expression);
    final isSafeExpression =
        parsed.isValid && parsed.type == MathExpressionType.explicit;
    _allowedParameters = isSafeExpression ? parsed.parameters : {};
    final jsExpression = isSafeExpression
        ? MathExpression.toJsExpression(expression)
        : '';
    final allowedParameters = isSafeExpression ? parsed.parameters : <String>{};
    final safeParameters = <String, double>{
      for (final name in allowedParameters) name: 1.0,
    };
    if (parameters != null) {
      for (final entry in parameters.entries) {
        if (allowedParameters.contains(entry.key) &&
            RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(entry.key) &&
            entry.value.isFinite) {
          safeParameters[entry.key] = entry.value;
        }
      }
    }
    final paramsJson = safeParameters.isNotEmpty
        ? jsonEncode(safeParameters)
        : null;
    await _enqueue(
      'window.setExpression(${jsonEncode(jsExpression)}, ${jsonEncode(paramsJson)});',
      () {
        _appliedExpression =
            'window.setExpression(${jsonEncode(jsExpression)}, ${jsonEncode(paramsJson)});';
        _appliedParameters.clear();
      },
    );
  }

  /// Update parameter values without changing the expression.
  Future<void> updateParameters(Map<String, double> parameters) async {
    final safeParameters = <String, double>{};
    for (final entry in parameters.entries) {
      if (_allowedParameters.contains(entry.key) &&
          RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(entry.key) &&
          entry.value.isFinite) {
        safeParameters[entry.key] = entry.value;
      }
    }
    final paramsJson = jsonEncode(safeParameters);
    await _enqueue('window.updateParameters(${jsonEncode(paramsJson)});', () {
      _appliedParameters.addAll(safeParameters);
    });
  }

  /// Reset the viewport to the default bounds.
  Future<void> resetView() async {
    await _enqueue('window.resetView();');
  }

  /// Set the viewport to specific bounds.
  Future<void> setViewport(
    double xMin,
    double yMin,
    double xMax,
    double yMax,
  ) async {
    if (!xMin.isFinite ||
        !yMin.isFinite ||
        !xMax.isFinite ||
        !yMax.isFinite ||
        xMax <= xMin ||
        yMax <= yMin) {
      return;
    }
    await _enqueue('window.setViewport($xMin, $yMin, $xMax, $yMax);');
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.initialShowWebView) {
      return const SizedBox.shrink();
    }

    if (defaultTargetPlatform == TargetPlatform.linux &&
        !LinuxWebKitRuntime.instance.preferenceLoaded) {
      return const Center(child: CircularProgressIndicator());
    }

    final failure = _failure;
    if (failure != null) {
      final english = Localizations.localeOf(context).languageCode == 'en';
      final description = failure == _CanvasFailure.load
          ? (english ? 'Couldn’t load the canvas.' : '画布加载失败')
          : (english ? 'Couldn’t start the graphing engine.' : '绘图引擎初始化失败');
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  description,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              if (_failureDetail case final detail?)
                Text(detail, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => setState(() {
                  _failure = null;
                  _failureDetail = null;
                  _loadFinished = false;
                  _hostGeneration++;
                }),
                icon: const Icon(Icons.refresh),
                label: Text(english ? 'Retry' : '重试'),
              ),
            ],
          ),
        ),
      );
    }

    final message = _unavailable;
    if (message != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            if (defaultTargetPlatform == TargetPlatform.linux)
              TextButton.icon(
                onPressed:
                    widget.onLinuxRuntimeHelp ??
                    () => _showDefaultLinuxRuntimeHelp(context),
                icon: const Icon(Icons.help_outline),
                label: Text(_isEnglish ? 'Linux runtime help' : 'Linux 运行环境帮助'),
              ),
          ],
        ),
      );
    }
    final cs = Theme.of(context).colorScheme;

    final generation = _hostGeneration;
    bool currentHost() =>
        mounted &&
        generation == _hostGeneration &&
        widget.initialShowWebView &&
        _failure == null &&
        _hostFailure == null;

    return Stack(
      children: [
        KeyedSubtree(
          key: ValueKey(generation),
          child: buildCanvasView(
            onCreated: (ctrl) {
              if (currentHost()) _onWebViewCreated(ctrl);
            },
            onMessage: (ctrl, payload) {
              if (!currentHost() || ctrl != _webViewController) return;
              try {
                final message = jsonDecode(payload) as Map<String, dynamic>;
                _handleWebViewMessage(message);
              } catch (e) {
                debugPrint('[MathCanvas] Failed to parse WebView message: $e');
              }
            },
            onLoaded: (ctrl) async {
              if (!currentHost() || _loadFinished || ctrl != _webViewController)
                return;
              var initialized = false;
              try {
                initialized =
                    await ctrl.evaluateJavascript(
                      source: 'window.mathCanvasInitialized === true',
                    ) ==
                    true;
              } catch (e) {
                debugPrint('[MathCanvas] Initialization check failed: $e');
              }
              if (!currentHost() || _loadFinished || ctrl != _webViewController)
                return;
              if (initialized) {
                setState(() => _loadFinished = true);
                _pageReady = true;
                await _drainCommands();
                if (currentHost() && ctrl == _webViewController) {
                  _startupComplete = true;
                  widget.onReady?.call();
                }
              } else {
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
                  _loadError(ctrl, () => _initializationFailure);
                } else {
                  _failStartup(_CanvasFailure.engine, _initializationFailure);
                }
              }
            },
            onError: (ctrl, error) {
              if (!currentHost() && generation != _linuxFailureGeneration)
                return;
              _linuxFailureGeneration = null;
              _loadError(ctrl, () => error ?? _webKitUnavailable);
            },
          ),
        ),
        // Loading overlay
        if (!_loadFinished)
          Positioned.fill(
            child: Container(
              color: cs.surface,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      strokeWidth: 2,
                      color: cs.primary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _isEnglish ? 'Loading graph engine…' : '加载绘图引擎...',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showDefaultLinuxRuntimeHelp(BuildContext context) async {
    final isEnglish = Localizations.localeOf(context).languageCode == 'en';
    final runtime = LinuxWebKitRuntime.instance;
    final basicSelected = runtime.preference == LinuxWebKitPreference.basic;
    final runtimeReady = runtime.status == LinuxWebKitStatus.ready;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isEnglish ? 'Linux runtime help' : 'Linux 运行环境帮助'),
        content: Text(
          basicSelected && runtimeReady
              ? (isEnglish
                    ? 'Basic preview disables the standalone canvas. WebKitGTK is ready; switch to Automatic to use the canvas. No installation is needed.'
                    : '基础预览模式会停用独立画布。WebKitGTK 已就绪；切换到“自动”即可使用画布，无需安装。')
              : (isEnglish
                    ? 'The standalone canvas needs a compatible Linux WebKitGTK 4.1 runtime. Check your distribution or build provider for the package, then recheck the runtime. This app will not run installation commands.'
                    : '独立画布需要兼容的 Linux WebKitGTK 4.1 运行环境。请向发行版或应用构建提供方确认软件包，然后重新检测。本应用不会替你执行安装命令。'),
        ),
        actions: [
          if (basicSelected && runtimeReady)
            TextButton(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                await runtime.setPreference(LinuxWebKitPreference.automatic);
              },
              child: Text(isEnglish ? 'Use Automatic' : '切换到自动'),
            ),
          TextButton(
            onPressed: () {
              LinuxWebKitRuntime.instance.refresh();
              Navigator.of(dialogContext).pop();
            },
            child: Text(isEnglish ? 'Recheck runtime' : '重新检测'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(isEnglish ? 'Done' : '完成'),
          ),
        ],
      ),
    );
  }
}
