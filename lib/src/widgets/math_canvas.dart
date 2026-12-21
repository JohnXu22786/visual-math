import 'dart:async';
import 'dart:math' as dart_math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

import '../models/math_expression.dart'
    show MathExpression, MathExpressionType, ParametricGap;
import '../models/math_expression_parser.dart'
    show MathExpressionParser, exactGraphPoint;
import '../models/formula_entry.dart';
import '../models/math_local_analysis.dart'
    show LocalDerivativeResult, LocalDerivativeStatus;
import 'curve_intersection_dialog.dart';
import 'inequality_overlay.dart';
import '../models/implicit_region.dart';
import 'implicit_region_overlay.dart';
import 'math_ui_tokens.dart';
import 'math_canvas_controller.dart';
import 'vector_field_dialog.dart';
import 'ode_dialog.dart';

/// Callback types for canvas → parent communication.
typedef OnCoordinateUpdate = void Function(List<Map<String, double>> points);
typedef OnViewportChange = void Function(
  double xMin,
  double yMin,
  double xMax,
  double yMax,
);
typedef OnReady = void Function();
typedef OnError = void Function(String message);

/// A pure-Flutter canvas for plotting mathematical functions.
///
/// Uses [CustomPainter] for rendering and [GestureDetector] for
/// pan/zoom interactions — no WebView or external JS dependencies.
///
/// Features:
/// - Adaptive grid lines based on viewport range
/// - Axes with arrows and tick labels
/// - Smooth function curve rendering
/// - Touch/mouse pan and zoom
/// - Coordinate data export
class MathCanvas extends StatefulWidget {
  /// Optional initial expression to plot, such as `x^2` or `sin(x)`.
  final String? initialExpression;

  /// Optional host-owned controller for dynamic expression updates.
  final MathCanvasController? controller;

  /// Called after the canvas has initialized and can accept updates.
  final OnReady? onReady;

  /// Called with sampled plot coordinates after a plot is updated.
  final OnCoordinateUpdate? onCoordinateUpdate;

  /// Called with the visible x and y bounds after pan or zoom.
  final OnViewportChange? onViewportChange;

  /// Called when an expression cannot be parsed or plotted.
  final OnError? onError;

  /// Called after a display setting is changed from the canvas menu.
  final VoidCallback? onDisplaySettingsChanged;

  /// Called when the canvas menu requests the definite integral dialog.
  final VoidCallback? onDefiniteIntegralRequest;

  /// Whether touch and stylus gestures can pan or zoom the canvas.
  final bool allowTouchGestures;

  /// Whether mouse and trackpad gestures and wheel signals can navigate.
  final bool allowMouseGestures;

  /// Whether the workspace displays its local analysis panel and overlay.
  final bool showLocalAnalysis;

  /// Enables the local analysis menu toggle when supplied by the workspace.
  final ValueChanged<bool>? onLocalAnalysisChanged;

  /// Numerical tangent and normal overlay for the selected explicit function.
  final LocalDerivativeResult? localAnalysis;

  /// Translates package-provided canvas labels for the embedding host.
  final String Function(String sourceText)? labelResolver;

  /// Color used for the local analysis overlay.
  final Color localAnalysisColor;

  /// Creates a Flutter-rendered 2D graph canvas.
  const MathCanvas({
    super.key,
    this.initialExpression,
    this.controller,
    this.onReady,
    this.onCoordinateUpdate,
    this.onViewportChange,
    this.onError,
    this.onDisplaySettingsChanged,
    this.onDefiniteIntegralRequest,
    this.allowTouchGestures = true,
    this.allowMouseGestures = true,
    this.showLocalAnalysis = false,
    this.onLocalAnalysisChanged,
    this.localAnalysis,
    this.labelResolver,
    this.localAnalysisColor = Colors.deepOrange,
  });

  @override
  State<MathCanvas> createState() => MathCanvasState();
}

/// Internal pairing of a formula entry with its sampled curve points.
///
/// For explicit functions, [polylines] has one entry (the y=f(x) curve).
/// For implicit equations, [polylines] has many short segments (the
/// zero-contour line segments from marching squares).
class _FormulaCurve {
  final FormulaEntry formula;
  final List<List<Map<String, double>>> polylines;
  final List<(double, double, ParametricGap)> gaps;
  _FormulaCurve({
    required this.formula,
    required this.polylines,
    required this.gaps,
  });

  late final bool _negativeBound = polylines.any(
    (line) => line.any((p) => p['endpoint'] != 0 && p['r']! < 0),
  );

  // No radial boundary remains at zero when a full turn includes a
  // neighborhood of the origin. Keep angular cuts for partial sectors.
  late final bool _fullZeroExterior = _coversOrigin();

  bool _coversOrigin() {
    const turn = 2 * dart_math.pi;
    final spans = <(double, double)>[];
    for (final line in polylines) {
      double? start;
      for (var i = 0; i < line.length; i++) {
        if (line[i]['r']! > 0) continue;
        start ??= line[i]['theta']!;
        if (i + 1 < line.length && line[i + 1]['r']! <= 0) continue;
        final length = line[i]['theta']! - start;
        if (length > turn) return true;
        final a = start % turn, b = a + length;
        spans.add((a, b));
        if (b >= turn) spans.add((0, b - turn));
        start = null;
      }
    }
    spans.sort((a, b) => a.$1.compareTo(b.$1));
    var end = 0.0;
    for (final (a, b) in spans) {
      if (a > end + 1e-10) return false;
      end = dart_math.max(end, b);
    }
    if (end < turn - 1e-10) return false;
    for (final p in [polylines.first.first, polylines.last.last]) {
      if (p['endpoint'] == 0 &&
          _coveredRadius(polylines, p['theta']!, true) > 0)
        return false;
    }
    return true;
  }

  // Reuse the envelope for sampled rays repeated on successive turns.
  final _radialLimits = <int, double>{};

  // Keep diagnostics for every turn, but fit and inspect exposed limits.
  bool hasBoundary(Map<String, double> point, {bool fitting = false}) {
    final op = formula.parsed?.polarRelation;
    if (op == null || op == '=') return true;
    final r = point['r']!;
    final exterior = op == '>' || op == '≥';
    if (r < 0 ||
        r == 0 &&
            (op == '<' ||
                exterior && _negativeBound ||
                op == '≥' && _fullZeroExterior))
      return false;
    // Interior limits already lie inside the extent of the bounded union.
    if (fitting && !exterior) return true;
    if (polylines.last.last['theta']! - polylines.first.first['theta']! <
        2 * dart_math.pi - 1e-10)
      return true;
    final angle = point['theta']!;
    final limit = _radialLimits.putIfAbsent(
      ((angle % (2 * dart_math.pi)) * 1e10).round(),
      () => _coveredRadius(polylines, angle, exterior),
    );
    final slack = r.abs() * 1e-10;
    return exterior ? r <= limit + slack : r >= limit - slack;
  }

  Iterable<Map<String, double>> get fitPoints sync* {
    final relation = formula.parsed?.polarRelation;
    var includeOrigin = relation == '<' || relation == '≤';
    for (final line in polylines) {
      for (final point in line) {
        if (!hasBoundary(point, fitting: true)) continue;
        if (includeOrigin) {
          yield const {'x': 0, 'y': 0};
          includeOrigin = false;
        }
        yield point;
      }
    }
  }
}

// Radial extent covered by included visits to the same ray. Interpolate
// only inside a sampled run, so missing turns never close an open seam.
double _coveredRadius(
  List<List<Map<String, double>>> runs,
  double angle,
  bool exterior,
) {
  const turn = 2 * dart_math.pi, epsilon = 1e-10;
  var result = exterior ? double.infinity : 0.0;
  for (final line in runs) {
    final start = line.first['theta']!, end = line.last['theta']!;
    final first = ((start - angle - epsilon) / turn).ceil();
    final last = ((end - angle + epsilon) / turn).floor();
    for (var n = first; n <= last; n++) {
      final target = angle + turn * n;
      if ((target - start).abs() < epsilon && line.first['endpoint'] == 0 ||
          (target - end).abs() < epsilon && line.last['endpoint'] == 0)
        continue;
      var lo = 0, hi = line.length - 1;
      while (hi - lo > 1) {
        final mid = (lo + hi) ~/ 2;
        if (line[mid]['theta']! < target) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      final a = line[lo], b = line[hi];
      final width = b['theta']! - a['theta']!;
      final fraction = width == 0
          ? 0.0
          : ((target - a['theta']!) / width).clamp(0.0, 1.0);
      final r =
          dart_math.max(0.0, a['r']!) * (1 - fraction) +
          dart_math.max(0.0, b['r']!) * fraction;
      result = exterior ? dart_math.min(result, r) : dart_math.max(result, r);
    }
  }
  return result;
}

class _GraphPoint {
  final double x, y;
  final Color color;
  final String kind;
  final FormulaEntry formula;
  final FormulaEntry? other;
  final (double, double)? segment;
  // One visible marker can have several independent symbolic derivations.
  final coincident = <_GraphPoint>[];
  _GraphPoint(
    this.x,
    this.y,
    this.color,
    this.kind,
    this.formula, {
    this.other,
    this.segment,
  });
}

/// The state class for [MathCanvas], exposing methods that can be
/// called from the parent widget to control the canvas.
class MathCanvasState extends State<MathCanvas> {
  MathCanvasController? _boundController;
  bool _controllerInitialError = false;
  bool _initialSetupCompleted = false;
  String? _initialExpression;
  int _formulaStateVersion = 0;
  String _label(String source) => widget.labelResolver?.call(source) ?? source;
  // Viewport state (math coordinates)
  double _xMin = -10;
  double _yMin = -10;
  double _xMax = 10;
  double _yMax = 10;
  bool _showAxes = true;
  bool _showGrid = true;

  // Formula state (multi-formula support)
  final List<_FormulaCurve> _formulaCurves = [];
  final List<FormulaEntry> _formulaEntries = [];
  final Set<String> _enabledFormulas = {};
  final Set<String> _initializedFormulaKeys = {};
  List<_GraphPoint> _characteristicPoints = [];

  // Gesture state
  Offset? _lastFocalPoint;
  bool _gestureViewportPending = false;
  double? _lastScale;
  bool _isReady = false;
  InequalityChoice? _inequality;
  RegionChoice? _region;
  Map<String, FormulaEntry> _inequalityFormulas({
    bool includeImplicit = false,
  }) {
    final rows = <String, FormulaEntry>{};
    final occurrences = <String, int>{};
    for (final formula in _formulaEntries) {
      final identity = _formulaSettingsKey(formula);
      final key =
          '${formula.id.length}:${formula.id}:${identity.length}:$identity:${formula.rawExpression}';
      final index = occurrences.update(key, (n) => n + 1, ifAbsent: () => 0);
      if (formula.visible &&
          (formula.parsed?.type == MathExpressionType.explicit ||
              (includeImplicit &&
                  formula.parsed?.type == MathExpressionType.implicit))) {
        rows['$index:$key'] = formula;
      }
    }
    return rows;
  }

  InequalityChoice? _visibleInequality(Map<String, FormulaEntry> formulas) {
    final choice = _inequality;
    return choice != null &&
            formulas.containsKey(choice.f) &&
            (choice.g == null || formulas.containsKey(choice.g))
        ? choice
        : null;
  }

  bool _showZeros = false;
  bool _showExtrema = false;

  bool get showAxes => _showAxes;
  bool get showGrid => _showGrid;
  bool get showZeros => _showZeros;
  bool get showExtrema => _showExtrema;

  void setDisplaySettings({
    required bool showAxes,
    required bool showGrid,
    required bool showZeros,
    required bool showExtrema,
  }) {
    setState(() {
      _showAxes = showAxes;
      _showGrid = showGrid;
      _showZeros = showZeros;
      _showExtrema = showExtrema;
    });
  }

  // Widget size
  bool _hasCanvasDimensions = false;
  double _canvasWidth = 1;
  double _canvasHeight = 1;
  bool _hasControllerViewportToAdopt = false;
  int? _viewportFormulaReplayVersion;
  set _controllerViewportReplayWillRenderFormulas(bool pending) {
    _viewportFormulaReplayVersion = pending ? _formulaStateVersion : null;
  }

  bool _controllerAttachRetryPending = false;
  int _coordinateCallbackDepth = 0;
  (double, double, double, double)? _requestedViewportOverride;

  @override
  void initState() {
    super.initState();
    _initialExpression = widget.initialExpression?.isEmpty == true
        ? null
        : widget.initialExpression;
    final controller = widget.controller;
    final attached = controller == null ? null : _attachController(controller);
    if (attached != null) {
      if (attached.category == MathCanvasErrorCategory.alreadyAttached &&
          controller != null) {
        _controllerAttachRetryPending = true;
        _scheduleControllerAttachRetry(
          controller,
          validateInitialExpression: true,
        );
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(widget.controller, controller)) {
            controller?.reportError(attached);
            widget.onError?.call(attached.message);
          }
        });
      }
    } else if (controller != null) {
      _boundController = controller;
      if (controller.hasViewportToAdopt) {
        _hasControllerViewportToAdopt = true;
        _controllerViewportReplayWillRenderFormulas =
            controller.hasFormulas ||
            controller.expression != null ||
            _initialExpression != null;
        controller.requireViewportAdoption();
      }
    }
    final boundController = _boundController;
    final initialViewportRequestGeneration =
        boundController?.viewportRequestGeneration;
    if (boundController != null && !boundController.hasExpression) {
      final seedError = boundController.seedExpression(_initialExpression);
      if (seedError != null) {
        _controllerInitialError = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(_boundController, boundController)) {
            boundController.reportError(seedError);
            widget.onError?.call(seedError.message);
          }
        });
      }
    } else if (boundController != null &&
        _initialExpression != null &&
        boundController.expression != _initialExpression) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_boundController, boundController)) {
          boundController.reportError(
            const MathCanvasError(
              MathCanvasErrorCategory.invalidInput,
              'initialExpression conflicts with the controller expression.',
              field: 'initialExpression',
            ),
          );
          widget.onError?.call(
            'initialExpression conflicts with the controller expression.',
          );
        }
      });
    }
    // Defer initial setup to next frame to avoid setState during parent build
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _controllerAttachRetryPending) return;
      final initialController = _boundController;
      final initialViewport = initialController?.viewport;
      if (initialController != null &&
          _hasControllerViewportToAdopt &&
          initialViewport != null &&
          initialController.viewportRequestGeneration ==
              initialViewportRequestGeneration) {
        initialController.requireViewportAdoption();
        final viewportResult = await initialController.setViewport(
          initialViewport.requestedXMin,
          initialViewport.requestedYMin,
          initialViewport.requestedXMax,
          initialViewport.requestedYMax,
        );
        if (!mounted || !identical(_boundController, initialController)) return;
        if (viewportResult.isSuccess) {
          _hasControllerViewportToAdopt = false;
        } else {
          _recordActualViewport(initialController);
        }
      } else if (initialController != null &&
          initialController.viewportRequestGeneration !=
              initialViewportRequestGeneration) {
        final supersedingViewportResult = await initialController
            .waitForPendingViewportWrites();
        if (!mounted || !identical(_boundController, initialController)) {
          return;
        }
        final currentViewport = initialController.viewport;
        if (supersedingViewportResult?.isSuccess == false &&
            initialViewport != null &&
            currentViewport != null &&
            currentViewport.requestedXMin == initialViewport.requestedXMin &&
            currentViewport.requestedYMin == initialViewport.requestedYMin &&
            currentViewport.requestedXMax == initialViewport.requestedXMax &&
            currentViewport.requestedYMax == initialViewport.requestedYMax) {
          initialController.requireViewportAdoption();
          final replayResult = await initialController.setViewport(
            initialViewport.requestedXMin,
            initialViewport.requestedYMin,
            initialViewport.requestedXMax,
            initialViewport.requestedYMax,
          );
          if (!mounted || !identical(_boundController, initialController)) {
            return;
          }
          if (replayResult.isSuccess) {
            _hasControllerViewportToAdopt = false;
          } else {
            _recordActualViewport(initialController);
          }
        } else {
          _hasControllerViewportToAdopt = false;
        }
      }
      final retainedFormulas = _boundController?.hasFormulas == true
          ? _boundController!.formulas
          : const <FormulaEntry>[];
      if (_formulaStateVersion == 0 && _boundController?.hasFormulas == true) {
        final controller = _boundController!;
        final hadFormulaContent =
            _formulaEntries.isNotEmpty || _formulaCurves.isNotEmpty;
        await _replayControllerFormulas(
          controller,
          () => setFormulas(
            retainedFormulas,
            updateController: false,
            notifyCoordinateUpdate: false,
          ),
        );
        if (!mounted || !identical(_boundController, controller)) return;
        // Initial replay starts at generation zero and commits exactly once.
        // A newer write already delivered its own coordinate notification.
        if (_formulaStateVersion != 1) {
          await _completeInitialSetup();
          return;
        }
        controller.markExpressionRendered(
          controller.expression,
          canSkipEqualWrite:
              retainedFormulas.length == 1 &&
              retainedFormulas.single.visible &&
              retainedFormulas.single.isValid,
        );
        if (retainedFormulas.isNotEmpty || hadFormulaContent) {
          _notifyReplayedCoordinates(controller);
        }
        await _completeInitialSetup();
        return;
      }
      final initialExpression = _boundController?.hasExpression == true
          ? _boundController!.expression
          : _initialExpression;
      if (_formulaStateVersion == 0 &&
          initialExpression != null &&
          initialExpression.isNotEmpty) {
        final expr = MathExpression.fromInput(initialExpression);
        if (expr.isValid) {
          final formula = FormulaEntry(
            rawExpression: initialExpression,
            parsed: expr,
            color: formulaPalette[0],
            autoColor: true,
            identity: 'initial:$initialExpression',
          );
          _formulaEntries
            ..clear()
            ..add(formula);
          _initializeNewFormulaSettings([formula]);
          _formulaCurves.add(_sampleFormula(formula));
          _boundController?.markExpressionRendered(
            initialExpression,
            canSkipEqualWrite: true,
          );
          Object? callbackError;
          StackTrace? callbackStack;
          try {
            _notifyCoordinateUpdate();
          } catch (error, stack) {
            callbackError = error;
            callbackStack = stack;
          }
          if (!mounted) {
            if (callbackError != null) {
              FlutterError.reportError(
                FlutterErrorDetails(
                  exception: callbackError,
                  stack: callbackStack,
                  library: 'visual_math',
                ),
              );
            }
            return;
          }
          await _completeInitialSetup();
          if (callbackError != null) {
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: callbackError,
                stack: callbackStack,
                library: 'visual_math',
              ),
            );
          }
          return;
        } else if (!_controllerInitialError) {
          widget.onError?.call(expr.parseError ?? '表达式错误');
        }
      }
      await _completeInitialSetup();
    });
  }

  Future<void> _completeInitialSetup() async {
    if (!mounted) return;
    final controllerAtStart = _boundController;
    await controllerAtStart?.waitForPendingWrites();
    if (!mounted || !identical(_boundController, controllerAtStart)) return;
    _initialSetupCompleted = true;
    final controller = _boundController;
    if (controller != null && !_hasControllerViewportToAdopt) {
      controller.recordViewport(
        requestedViewport,
        visibleBounds,
        notify: false,
        invalidatePending: false,
      );
    }
    if (controller?.hasExpression == true) {
      controller!.markExpressionRendered(
        controller.expression,
        canSkipEqualWrite: _canSkipEqualControllerWrite,
      );
    }
    if (!_isReady) {
      setState(() {
        _characteristicPoints = _findCharacteristicPoints();
        _isReady = true;
      });
      if (controller?.hasExpression == true) {
        controller!.publishInitialization(controller.expression);
      }
      await controller?.waitForPendingWrites();
      if (!mounted || !identical(_boundController, controller)) return;
      if (controller?.hasExpression == true) {
        controller!.markExpressionRendered(
          controller.expression,
          canSkipEqualWrite: _canSkipEqualControllerWrite,
        );
      }
      widget.onReady?.call();
    }
  }

  Future<MathCanvasResult<void>> _setExpressionFromController(
    MathCanvasController controller,
    String? expression,
    int requestId,
  ) async {
    if (!mounted ||
        !identical(_boundController, controller) ||
        !controller.isLatestExpressionRequest(requestId)) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.notReady,
          'Canvas is no longer attached to this controller.',
        ),
      );
    }
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      final completion = Completer<MathCanvasResult<void>>();
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (mounted &&
            identical(_boundController, controller) &&
            controller.isLatestExpressionRequest(requestId)) {
          try {
            await setExpression(expression ?? '', null);
            completion.complete(const MathCanvasResult.success(null));
          } catch (error) {
            completion.complete(
              MathCanvasResult.failure(
                MathCanvasError(
                  MathCanvasErrorCategory.renderFailure,
                  'Unable to render expression: $error',
                  field: 'expression',
                ),
              ),
            );
          }
        } else if (mounted &&
            identical(_boundController, controller) &&
            !controller.isDisposed) {
          completion.complete(const MathCanvasResult.success(null));
        } else {
          completion.complete(
            const MathCanvasResult.failure(
              MathCanvasError(
                MathCanvasErrorCategory.notReady,
                'Canvas detached before the expression was committed.',
              ),
            ),
          );
        }
      });
      return completion.future;
    }
    if (expression == null) {
      await setExpression('', null);
      return const MathCanvasResult.success(null);
    }
    final parsed = MathExpression.fromInput(expression);
    if (!parsed.isValid) {
      return MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          parsed.parseError ?? 'Expression is invalid.',
          field: 'expression',
        ),
      );
    }
    await setExpression(expression, null);
    if (!mounted ||
        !identical(_boundController, controller) ||
        controller.isDisposed) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.notReady,
          'Canvas detached before the expression was committed.',
        ),
      );
    }
    return const MathCanvasResult.success(null);
  }

  MathCanvasError? _attachController(MathCanvasController controller) =>
      controller.attach(
        this,
        (expression, requestId) =>
            _setExpressionFromController(controller, expression, requestId),
        setFormulas: (formulas, requestId) async {
          return _setFormulasFromController(controller, formulas, requestId);
        },
        setViewport: (xMin, yMin, xMax, yMax, requestId) =>
            _setViewportFromController(
              controller,
              xMin,
              yMin,
              xMax,
              yMax,
              requestId,
            ),
        resetView: (requestId) =>
            _resetViewFromController(controller, requestId),
        onError: (message) {
          void deliver() {
            if (mounted &&
                identical(controller, _boundController) &&
                !controller.isDisposed) {
              _notifyControllerError(message);
            }
          }

          if (WidgetsBinding.instance.schedulerPhase ==
              SchedulerPhase.persistentCallbacks) {
            WidgetsBinding.instance.addPostFrameCallback((_) => deliver());
          } else {
            deliver();
          }
        },
        isInCoordinateCallback: () => _coordinateCallbackDepth > 0,
      );

  bool _isCurrentControllerRequest(
    MathCanvasController controller,
    int requestId, {
    bool formula = false,
    bool viewport = false,
  }) =>
      mounted &&
      identical(_boundController, controller) &&
      (formula
          ? controller.isLatestFormulaRequest(requestId)
          : viewport
          ? controller.isLatestViewportRequest(requestId)
          : controller.isLatestExpressionRequest(requestId));

  MathCanvasResult<void> _notReadyResult() => const MathCanvasResult.failure(
    MathCanvasError(
      MathCanvasErrorCategory.notReady,
      'Canvas is no longer attached to this controller.',
    ),
  );

  Future<MathCanvasResult<void>> _setViewportFromController(
    MathCanvasController controller,
    double xMin,
    double yMin,
    double xMax,
    double yMax,
    int requestId,
  ) async {
    Future<MathCanvasResult<void>> commit() async {
      if (!_isCurrentControllerRequest(controller, requestId, viewport: true)) {
        return _notReadyResult();
      }
      final suppressCoordinateUpdate =
          _hasControllerViewportToAdopt &&
          _viewportFormulaReplayVersion == _formulaStateVersion;
      final applied = await _setViewport(
        xMin,
        yMin,
        xMax,
        yMax,
        notifyCoordinateUpdate: !suppressCoordinateUpdate,
        controllerOperation: true,
      );
      if (!mounted || !identical(controller, _boundController))
        return _notReadyResult();
      if (applied && requestedViewport != (xMin, yMin, xMax, yMax))
        return _notReadyResult();
      if (!applied) {
        return const MathCanvasResult.failure(
          MathCanvasError(
            MathCanvasErrorCategory.invalidInput,
            'Viewport bounds exceed the supported range.',
            field: 'viewport',
          ),
        );
      }
      _hasControllerViewportToAdopt = false;
      _controllerViewportReplayWillRenderFormulas = false;
      return const MathCanvasResult.success(null);
    }

    if (WidgetsBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      return commit();
    }
    final completion = Completer<MathCanvasResult<void>>();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_isCurrentControllerRequest(controller, requestId, viewport: true)) {
        completion.complete(
          mounted && identical(_boundController, controller)
              ? const MathCanvasResult.success(null)
              : _notReadyResult(),
        );
        return;
      }
      await _settleControllerCompletion(completion, commit, field: 'viewport');
    });
    return completion.future;
  }

  Future<MathCanvasResult<void>> _resetViewFromController(
    MathCanvasController controller,
    int requestId,
  ) async {
    Future<MathCanvasResult<void>> commit() async {
      if (!_isCurrentControllerRequest(controller, requestId, viewport: true)) {
        return _notReadyResult();
      }
      await _resetView(controllerOperation: true);
      return mounted &&
              identical(controller, _boundController) &&
              requestedViewport == (-10.0, -10.0, 10.0, 10.0)
          ? const MathCanvasResult.success(null)
          : _notReadyResult();
    }

    if (WidgetsBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      return commit();
    }
    final completion = Completer<MathCanvasResult<void>>();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_isCurrentControllerRequest(controller, requestId, viewport: true)) {
        completion.complete(
          mounted && identical(_boundController, controller)
              ? const MathCanvasResult.success(null)
              : _notReadyResult(),
        );
        return;
      }
      await _settleControllerCompletion(completion, commit, field: 'viewport');
    });
    return completion.future;
  }

  Future<MathCanvasResult<void>> _setFormulasFromController(
    MathCanvasController controller,
    List<FormulaEntry> formulas,
    int requestId,
  ) async {
    if (!_isCurrentControllerRequest(controller, requestId, formula: true)) {
      return _notReadyResult();
    }
    Future<MathCanvasResult<void>> commit() async {
      final previousFormulaVersion = _formulaStateVersion;
      try {
        await setFormulas(formulas, updateController: false);
        return const MathCanvasResult.success(null);
      } catch (error, stack) {
        if (_formulaStateVersion != previousFormulaVersion) {
          final failure = MathCanvasError(
            MathCanvasErrorCategory.callbackFailure,
            'Coordinate callback failed: $error',
            field: 'onCoordinateUpdate',
          );
          controller.reportError(failure);
          _notifyControllerError(failure.message);
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'visual_math',
            ),
          );
          return const MathCanvasResult.success(null);
        }
        final failure = MathCanvasError(
          MathCanvasErrorCategory.renderFailure,
          'Unable to render formulas: $error',
          field: 'formulas',
        );
        controller.reportError(failure);
        _notifyControllerError(failure.message);
        return MathCanvasResult.failure(failure);
      }
    }

    if (WidgetsBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      return commit();
    }
    final completion = Completer<MathCanvasResult<void>>();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_isCurrentControllerRequest(controller, requestId, formula: true)) {
        completion.complete(
          mounted && identical(_boundController, controller)
              ? const MathCanvasResult.success(null)
              : _notReadyResult(),
        );
        return;
      }
      await _settleControllerCompletion(completion, commit, field: 'formulas');
    });
    return completion.future;
  }

  void _reportStateInputError(String message, String field) {
    _boundController?.reportError(
      MathCanvasError(
        MathCanvasErrorCategory.invalidInput,
        message,
        field: field,
      ),
    );
    if (_boundController != null) {
      _notifyControllerError(message);
    } else {
      widget.onError?.call(message);
    }
  }

  void _notifyControllerError(String message) {
    try {
      widget.onError?.call(message);
    } catch (_) {
      // User error reporting must not strand a controller operation.
    }
  }

  void _notifyReplayedCoordinates(MathCanvasController controller) {
    if (!mounted || !identical(_boundController, controller)) return;
    try {
      _notifyCoordinateUpdate();
    } catch (error, stack) {
      final failure = MathCanvasError(
        MathCanvasErrorCategory.callbackFailure,
        'onCoordinateUpdate callback failed: $error',
        field: 'onCoordinateUpdate',
      );
      controller.reportError(failure);
      _notifyControllerError(failure.message);
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'visual_math',
        ),
      );
    }
  }

  Future<bool> _replayControllerFormulas(
    MathCanvasController controller,
    Future<void> Function() replay,
  ) async {
    try {
      await replay();
      return true;
    } catch (error, stack) {
      final failure = MathCanvasError(
        MathCanvasErrorCategory.renderFailure,
        'Unable to replay controller formulas: $error',
        field: 'formulas',
      );
      controller.reportError(failure);
      _notifyControllerError(failure.message);
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'visual_math',
        ),
      );
      return false;
    }
  }

  Future<void> _settleControllerCompletion(
    Completer<MathCanvasResult<void>> completion,
    Future<MathCanvasResult<void>> Function() operation, {
    required String field,
  }) async {
    try {
      completion.complete(await operation());
    } catch (error) {
      completion.complete(
        MathCanvasResult.failure(
          MathCanvasError(
            MathCanvasErrorCategory.renderFailure,
            'Controller operation failed: $error',
            field: field,
          ),
        ),
      );
    }
  }

  void _notifyCoordinateUpdate() {
    final callback = widget.onCoordinateUpdate;
    if (callback == null) return;
    _coordinateCallbackDepth++;
    try {
      callback(_coordinateSnapshot());
    } finally {
      _coordinateCallbackDepth--;
    }
  }

  void _scheduleControllerAttachRetry(
    MathCanvasController controller, {
    bool validateInitialExpression = false,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !identical(widget.controller, controller)) return;
      if (_boundController != null || controller.isDisposed) {
        _controllerAttachRetryPending = false;
        return;
      }
      final error = _attachController(controller);
      if (error != null) {
        _controllerAttachRetryPending = false;
        controller.reportError(error);
        widget.onError?.call(error.message);
        return;
      }
      _boundController = controller;
      var replayedFormulas = false;
      final hadFormulaContent =
          _formulaEntries.isNotEmpty || _formulaCurves.isNotEmpty;
      final beforeViewport = _formulaStateVersion;
      final savedViewport = controller.viewport;
      if (savedViewport == null || !controller.hasViewportToAdopt) {
        controller.recordViewport(
          requestedViewport,
          visibleBounds,
          notify: false,
          invalidatePending: false,
        );
      } else {
        _hasControllerViewportToAdopt = true;
        _controllerViewportReplayWillRenderFormulas =
            controller.hasFormulas || controller.expression != null;
        controller.requireViewportAdoption();
        final result = await controller.setViewport(
          savedViewport.requestedXMin,
          savedViewport.requestedYMin,
          savedViewport.requestedXMax,
          savedViewport.requestedYMax,
        );
        if (!mounted || !identical(_boundController, controller)) return;
        if (result.isSuccess) {
          _hasControllerViewportToAdopt = false;
        } else {
          _recordActualViewport(controller);
        }
      }
      await controller.waitForPendingWrites();
      if (!mounted || !identical(_boundController, controller)) return;
      if (_formulaStateVersion != beforeViewport) {
        _controllerAttachRetryPending = false;
        await _completeInitialSetup();
        return;
      }
      if (!controller.hasFormulas) {
        final expressionToSeed = _expressionForController();
        final seedError =
            _formulaEntries.isNotEmpty &&
                _formulaEntries.every((formula) => formula.isValid)
            ? controller.seedFormulas(
                _formulaEntries,
                canSkipEqualWrite: _canSkipEqualControllerWrite,
              )
            : controller.seedExpression(
                expressionToSeed,
                canSkipEqualWrite: _canSkipEqualControllerWrite,
              );
        if (seedError != null) {
          _controllerInitialError = true;
          controller.reportError(seedError);
          _notifyControllerError(seedError.message);
          _controllerAttachRetryPending = false;
          await _completeInitialSetup();
          return;
        }
        if (controller.hasFormulas) {
          replayedFormulas = await _replayControllerFormulas(
            controller,
            () => setFormulas(
              controller.formulas,
              updateController: false,
              notifyCoordinateUpdate: false,
            ),
          );
        } else if (controller.expression != null) {
          replayedFormulas = await _replayControllerFormulas(
            controller,
            () => setExpression(
              controller.expression!,
              null,
              notifyCoordinateUpdate: false,
            ),
          );
        }
      } else {
        if (validateInitialExpression &&
            _initialExpression != null &&
            controller.expression != _initialExpression) {
          final formulaStateVersion = _formulaStateVersion;
          const conflict = MathCanvasError(
            MathCanvasErrorCategory.invalidInput,
            'initialExpression conflicts with the controller expression.',
            field: 'initialExpression',
          );
          controller.reportError(conflict);
          _notifyControllerError(conflict.message);
          if (_formulaStateVersion != formulaStateVersion) {
            _controllerAttachRetryPending = false;
            await _completeInitialSetup();
            return;
          }
        }
        if (controller.hasFormulas) {
          replayedFormulas = await _replayControllerFormulas(
            controller,
            () => setFormulas(
              controller.formulas,
              updateController: false,
              notifyCoordinateUpdate: false,
            ),
          );
        } else if (controller.expression != null ||
            _formulaEntries.isNotEmpty) {
          replayedFormulas = await _replayControllerFormulas(
            controller,
            () => setExpression(
              controller.expression ?? '',
              null,
              notifyCoordinateUpdate: false,
            ),
          );
        } else {
          controller.markExpressionRendered(
            null,
            canSkipEqualWrite: _canSkipEqualControllerWrite,
          );
          controller.markCanvasAdopted();
        }
      }
      await controller.waitForPendingWrites();
      if (!mounted || !identical(_boundController, controller)) return;
      final versionBeforePublish = _formulaStateVersion;
      controller.publishInitialization(controller.expression);
      _controllerAttachRetryPending = false;
      if (replayedFormulas &&
          versionBeforePublish == _formulaStateVersion &&
          (controller.formulas.isNotEmpty || hadFormulaContent)) {
        _notifyReplayedCoordinates(controller);
      }
      await _completeInitialSetup();
    });
  }

  @override
  void didUpdateWidget(MathCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(this);
      _boundController = null;
      final controller = widget.controller;
      if (controller != null) {
        final error = _attachController(controller);
        if (error != null) {
          if (error.category == MathCanvasErrorCategory.alreadyAttached) {
            _scheduleControllerAttachRetry(controller);
          } else {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && identical(widget.controller, controller)) {
                controller.reportError(error);
                widget.onError?.call(error.message);
              }
            });
          }
        } else {
          _boundController = controller;
          final savedViewport = controller.viewport;
          if (savedViewport == null || !controller.hasViewportToAdopt) {
            controller.recordViewport(
              requestedViewport,
              visibleBounds,
              notify: false,
              invalidatePending: false,
            );
          } else {
            _hasControllerViewportToAdopt = true;
            controller.requireViewportAdoption();
          }
          final currentExpression = _expressionForController();
          final hadExpression =
              controller.hasFormulas || controller.hasExpression;
          var shouldReplayFormulas = hadExpression;
          final attachFormulaGeneration = controller.formulaRequestGeneration;
          final attachViewportGeneration = controller.viewportRequestGeneration;
          if (!hadExpression) {
            final seedError =
                _formulaEntries.isNotEmpty &&
                    _formulaEntries.every((formula) => formula.isValid)
                ? controller.seedFormulas(
                    _formulaEntries,
                    canSkipEqualWrite: _canSkipEqualControllerWrite,
                  )
                : controller.seedExpression(
                    currentExpression,
                    canSkipEqualWrite: _canSkipEqualControllerWrite,
                  );
            if (seedError == null) {
              controller.publishInitialization(controller.expression);
              shouldReplayFormulas =
                  controller.hasFormulas && controller.formulas.isNotEmpty;
            } else {
              _controllerInitialError = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && identical(_boundController, controller)) {
                  controller.reportError(seedError);
                  widget.onError?.call(seedError.message);
                }
              });
            }
          }
          final needsViewportReplay = _hasControllerViewportToAdopt;
          _controllerViewportReplayWillRenderFormulas = shouldReplayFormulas;
          if (shouldReplayFormulas || _hasControllerViewportToAdopt) {
            if (shouldReplayFormulas) controller.requireCanvasAdoption();
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (mounted &&
                  identical(_boundController, controller) &&
                  !controller.isDisposed) {
                final viewport = controller.viewport;
                if (viewport != null &&
                    (needsViewportReplay ||
                        controller.viewportRequestGeneration !=
                            attachViewportGeneration)) {
                  final replaying =
                      controller.viewportRequestGeneration ==
                      attachViewportGeneration;
                  var result = replaying
                      ? await controller.setViewport(
                          viewport.requestedXMin,
                          viewport.requestedYMin,
                          viewport.requestedXMax,
                          viewport.requestedYMax,
                        )
                      : await controller.waitForPendingViewportWrites();
                  if (!mounted || !identical(_boundController, controller)) {
                    return;
                  }
                  if (needsViewportReplay &&
                      !replaying &&
                      result?.isSuccess == false &&
                      controller.viewport?.requestedXMin ==
                          viewport.requestedXMin &&
                      controller.viewport?.requestedYMin ==
                          viewport.requestedYMin &&
                      controller.viewport?.requestedXMax ==
                          viewport.requestedXMax &&
                      controller.viewport?.requestedYMax ==
                          viewport.requestedYMax) {
                    controller.requireViewportAdoption();
                    result = await controller.setViewport(
                      viewport.requestedXMin,
                      viewport.requestedYMin,
                      viewport.requestedXMax,
                      viewport.requestedYMax,
                    );
                    if (!mounted || !identical(_boundController, controller)) {
                      return;
                    }
                  }
                  if (result?.isSuccess == true) {
                    _hasControllerViewportToAdopt = false;
                  } else if (result?.isSuccess == false) {
                    _recordActualViewport(controller);
                  } else {
                    _hasControllerViewportToAdopt = false;
                  }
                }
                if (!shouldReplayFormulas ||
                    controller.formulaRequestGeneration !=
                        attachFormulaGeneration) {
                  return;
                }
                if (controller.hasFormulas) {
                  final hadFormulaContent =
                      _formulaEntries.isNotEmpty || _formulaCurves.isNotEmpty;
                  final replayed = await _replayControllerFormulas(
                    controller,
                    () => setFormulas(
                      controller.formulas,
                      updateController: false,
                      notifyCoordinateUpdate: false,
                    ),
                  );
                  if (!mounted ||
                      !identical(_boundController, controller) ||
                      controller.formulaRequestGeneration !=
                          attachFormulaGeneration) {
                    return;
                  }
                  if (!replayed) return;
                  controller.markExpressionRendered(
                    controller.expression,
                    canSkipEqualWrite:
                        controller.formulas.length == 1 &&
                        controller.formulas.single.visible &&
                        controller.formulas.single.isValid,
                  );
                  controller.markCanvasAdopted();
                  if (controller.formulas.isNotEmpty || hadFormulaContent) {
                    _notifyReplayedCoordinates(controller);
                  }
                } else if (controller.expression != null ||
                    _formulaEntries.isNotEmpty) {
                  final replayed = await _replayControllerFormulas(
                    controller,
                    () => setExpression(
                      controller.expression ?? '',
                      null,
                      notifyCoordinateUpdate: false,
                    ),
                  );
                  if (mounted &&
                      identical(_boundController, controller) &&
                      controller.formulaRequestGeneration ==
                          attachFormulaGeneration &&
                      replayed) {
                    controller.markExpressionRendered(
                      controller.expression,
                      canSkipEqualWrite: _canSkipEqualControllerWrite,
                    );
                    controller.markCanvasAdopted();
                    _notifyReplayedCoordinates(controller);
                  }
                } else {
                  controller.markExpressionRendered(
                    null,
                    canSkipEqualWrite: _canSkipEqualControllerWrite,
                  );
                  controller.markCanvasAdopted();
                }
              }
            });
          }
        }
      }
    }
  }

  @override
  void dispose() {
    _boundController?.detach(this);
    super.dispose();
  }

  // ==================================================================
  // Public API
  // ==================================================================

  /// Set all formulas to plot (replaces any existing formulas).
  Future<void> setFormulas(
    List<FormulaEntry> newFormulas, {
    bool updateController = true,
    bool notifyCoordinateUpdate = true,
  }) async {
    final validated = <FormulaEntry>[];
    for (var index = 0; index < newFormulas.length; index++) {
      final formula = newFormulas[index];
      if (formula.rawExpression.trim().isEmpty) {
        _reportStateInputError(
          'Expression is empty.',
          'formulas[$index].expression',
        );
        return;
      }
      final providedParameters = <String, double>{
        ...?formula.parsed?.parameterValues,
        ...formula.parameterValues,
      };
      if ((formula.parsed?.parameterValues.values.any(
                (value) => !value.isFinite,
              ) ??
              false) ||
          providedParameters.values.any((value) => !value.isFinite)) {
        _reportStateInputError(
          'Parameter values must be finite.',
          'formulas[$index].parameters',
        );
        return;
      }
      final retainedParameters = <String, double>{
        ...?formula.parsed?.explicitParameterValues,
        ...formula.parameterValues,
      };
      final effectiveParameters = <String, double>{
        ...?formula.parsed?.parameterValues,
        ...formula.parameterValues,
      };
      final parsed =
          MathExpression.fromInput(
            formula.rawExpression,
            parameterValues: effectiveParameters,
          ).withParameters(
            effectiveParameters,
            explicitParameterValues: retainedParameters,
          );
      if (!parsed.isValid) {
        _reportStateInputError(
          parsed.parseError ?? 'Expression is invalid.',
          'formulas[$index].expression',
        );
        return;
      }
      validated.add(
        formula
            .copyWith(
              parsed: parsed.immutableCopy(),
              hiddenPlot3D: formula.hiddenPlot3D?.immutableCopy(),
              parameterValues: Map.unmodifiable(retainedParameters),
            )
            .resolveDomainBounds(),
      );
    }
    if (_boundController != null) {
      for (var i = 0; i < validated.length; i++) {
        if (validated[i].hasInvalidDomain) {
          _reportStateInputError(
            'Invalid domain endpoint.',
            'formulas[$i].domain',
          );
          return;
        }
      }
    }
    final formulas = _withStableFormulaIdentities(validated);
    setState(() {
      _formulaEntries
        ..clear()
        ..addAll(formulas);
      _initializeNewFormulaSettings(formulas);
      _formulaCurves
        ..clear()
        ..addAll(
          formulas.where((formula) => formula.visible).map(_sampleFormula),
        );
      _characteristicPoints = _findCharacteristicPoints();
    });
    _formulaStateVersion++;
    final adoptedRevision = updateController
        ? _boundController?.adoptFormulas(
            formulas,
            canSkipEqualWrite: _canSkipEqualControllerWrite,
            deferNotification: true,
          )
        : null;
    try {
      if (notifyCoordinateUpdate) {
        _notifyCoordinateUpdate();
      }
    } finally {
      _boundController?.publishAdoptedExpression(adoptedRevision);
    }
  }

  List<FormulaEntry> _withStableFormulaIdentities(List<FormulaEntry> formulas) {
    final occurrences = <String, int>{};
    final identified = <FormulaEntry>[];
    for (final formula in formulas) {
      if (formula.identity != null) {
        identified.add(
          formula.copyWith(
            parsed: formula.parsed?.immutableCopy(),
            parameterValues: Map.unmodifiable(formula.parameterValues),
          ),
        );
        continue;
      }
      final signature = '${formula.rawExpression}:${formula.color.toARGB32()}';
      final occurrence = occurrences.update(
        signature,
        (count) => count + 1,
        ifAbsent: () => 0,
      );
      identified.add(
        formula.copyWith(
          identity: 'anonymous-formula:$signature:$occurrence',
          parsed: formula.parsed?.immutableCopy(),
          parameterValues: Map.unmodifiable(formula.parameterValues),
        ),
      );
    }
    return identified;
  }

  String? _expressionForController() {
    if (_formulaStateVersion == 0 && !_initialSetupCompleted) {
      return _initialExpression;
    }
    return _formulaEntries.length == 1
        ? (_formulaEntries.single.isValid
              ? _formulaEntries.single.rawExpression
              : null)
        : null;
  }

  bool get _canSkipEqualControllerWrite {
    if (_formulaStateVersion == 0 && !_initialSetupCompleted) {
      return _initialExpression == null ||
          MathExpression.fromInput(_initialExpression!).isValid;
    }
    if (_formulaEntries.isEmpty) return true;
    return _formulaEntries.length == 1 &&
        _formulaEntries.single.visible &&
        _formulaEntries.single.isValid;
  }

  void _initializeNewFormulaSettings(Iterable<FormulaEntry> formulas) {
    const categories = ['极值点', 'X轴交点', 'Y轴交点', '图像交点'];
    for (final formula in formulas) {
      final key = _formulaSettingsKey(formula);
      if (_initializedFormulaKeys.add(key)) {
        for (final category in categories) {
          _enabledFormulas.add('$key:$category');
        }
      }
    }
  }

  /// Backward-compat: set a single expression.
  Future<void> setExpression(
    String expression,
    Map<String, double>? parameters, {
    bool notifyCoordinateUpdate = true,
  }) async {
    if (expression.isEmpty) {
      await setFormulas([], notifyCoordinateUpdate: notifyCoordinateUpdate);
      return;
    }
    if (parameters?.values.any((value) => !value.isFinite) == true) {
      _reportStateInputError('Parameter values must be finite.', 'parameters');
      return;
    }
    final parsed = MathExpression.fromInput(
      expression,
      parameterValues: parameters ?? {},
    );
    if (!parsed.isValid) {
      _reportStateInputError(parsed.parseError ?? '表达式错误', 'expression');
      return;
    }
    final formula = FormulaEntry(
      rawExpression: expression,
      parsed: parsed,
      color: Colors.blue,
      autoColor: true,
      parameterValues: parameters ?? {},
    );
    await setFormulas([
      formula,
    ], notifyCoordinateUpdate: notifyCoordinateUpdate);
  }

  /// Update one or more parameter values on the current formulas.
  /// Invalid values leave the previously rendered formulas intact.
  Future<void> setParameters(Map<String, double> parameters) async {
    if (parameters.values.any((value) => !value.isFinite)) {
      _reportStateInputError('Parameter values must be finite.', 'parameters');
      return;
    }
    final controller = _boundController;
    if (controller != null &&
        !controller.isDisposed &&
        (controller.hasFormulas || _formulaEntries.isEmpty)) {
      await controller.setParameters(parameters);
      return;
    }
    final updated = <FormulaEntry>[];
    for (final formula in _formulaEntries) {
      final parsed = formula.parsed;
      if (parsed == null) {
        updated.add(formula);
        continue;
      }
      final values = <String, double>{
        ..._currentParameterValues(formula),
        ...parameters,
      };
      updated.add(
        formula.copyWith(
          parsed: parsed.withParameters(
            values,
            explicitParameterValues: {
              ...parsed.explicitParameterValues,
              ...formula.parameterValues,
              ...parameters,
            },
          ),
          parameterValues: {...formula.parameterValues, ...parameters},
        ),
      );
    }
    for (var i = 0; i < updated.length; i++) {
      if (updated[i].resolveDomainBounds().hasInvalidDomain) {
        _reportStateInputError(
          'Invalid domain endpoint.',
          'formulas[$i].domain',
        );
        return;
      }
    }
    await setFormulas(updated);
  }

  /// Update one parameter on every current formula that uses it.
  Future<void> setParameter(String name, double value) =>
      setParameters({name: value});

  /// Reset the viewport to the default bounds.
  Future<void> resetView() => _resetView(controllerOperation: false);

  Future<void> _resetView({required bool controllerOperation}) async {
    _requestedViewportOverride = null;
    _boundController?.markViewportForAdoption();
    setState(() {
      _xMin = -10;
      _yMin = -10;
      _xMax = 10;
      _yMax = 10;
      for (int i = 0; i < _formulaCurves.length; i++) {
        _formulaCurves[i] = _sampleFormula(_formulaCurves[i].formula);
      }
      _characteristicPoints = _findCharacteristicPoints();
    });
    _notifyCommittedViewportCallbacks(
      notifyCoordinateUpdate:
          !controllerOperation ||
          !_hasControllerViewportToAdopt ||
          _viewportFormulaReplayVersion != _formulaStateVersion,
      controllerOperation: controllerOperation,
    );
  }

  void _notifyCommittedViewportCallbacks({
    required bool notifyCoordinateUpdate,
    bool controllerOperation = false,
  }) {
    void deliver(String callbackField, VoidCallback callback) {
      try {
        callback();
      } catch (error, stack) {
        if (!controllerOperation) rethrow;
        final failure = MathCanvasError(
          MathCanvasErrorCategory.callbackFailure,
          '$callbackField callback failed: $error',
          field: callbackField,
        );
        _boundController?.reportError(failure);
        _notifyControllerError(failure.message);
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'visual_math',
          ),
        );
      }
    }

    try {
      deliver(
        'onViewportChange',
        () => _notifyViewportChange(controllerOperation: controllerOperation),
      );
    } finally {
      if (notifyCoordinateUpdate && mounted)
        deliver('onCoordinateUpdate', _notifyCoordinateUpdate);
    }
  }

  /// Fit the plotted formulas into the current canvas.
  Future<void> fitToView() async {
    if (_canvasWidth <= 0 || _canvasHeight <= 0) return;

    // Keep fitting to this finite domain, since expressions can be unbounded.
    final fittedCurves = _formulaCurves
        .map((curve) => _sampleFormula(curve.formula, includePanMargin: false))
        .toList();
    final points = fittedCurves
        .expand((curve) => curve.fitPoints)
        .where(
          (point) =>
              (point['x'] ?? double.nan).isFinite &&
              (point['y'] ?? double.nan).isFinite,
        );
    var xMin = double.infinity;
    var xMax = double.negativeInfinity;
    var yMin = double.infinity;
    var yMax = double.negativeInfinity;
    for (final point in points) {
      final x = point['x']!;
      final y = point['y']!;
      if (x < xMin) xMin = x;
      if (x > xMax) xMax = x;
      if (y < yMin) yMin = y;
      if (y > yMax) yMax = y;
    }
    if (!xMin.isFinite || !xMax.isFinite || !yMin.isFinite || !yMax.isFinite) {
      await resetView();
      return;
    }

    final aspectRatio = _canvasWidth / _canvasHeight;
    const padding = 1.1;
    var xRange = dart_math
        .max(
          dart_math.max(xMax - xMin, (yMax - yMin) * aspectRatio) * padding,
          0.1,
        )
        .toDouble();
    double midpoint(double min, double max) => min.isNegative == max.isNegative
        ? min + (max - min) / 2
        : (min + max) / 2;

    final centerX = midpoint(xMin, xMax);
    final centerY = midpoint(yMin, yMax);
    // The requested range can be too small to move either bound away from a
    // large center after floating-point rounding.
    const precisionMargin = 7.105427357601002e-15;
    final precisionMarginX = centerX.abs() * precisionMargin;
    final precisionMarginY = centerY.abs() * precisionMargin * aspectRatio;
    if (precisionMarginX.isFinite && precisionMarginY.isFinite) {
      xRange = dart_math.max(
        xRange,
        dart_math.max(precisionMarginX, precisionMarginY),
      );
    }
    var fittedXMin = centerX - xRange / 2;
    var fittedXMax = centerX + xRange / 2;
    var fittedYRange = xRange / aspectRatio;
    var fittedYMin = centerY - fittedYRange / 2;
    var fittedYMax = centerY + fittedYRange / 2;
    while (!fittedXMin.isFinite ||
        !fittedXMax.isFinite ||
        fittedXMax <= fittedXMin ||
        !fittedYMin.isFinite ||
        !fittedYMax.isFinite ||
        fittedYMax <= fittedYMin) {
      final expandedRange = xRange * 2;
      if (!expandedRange.isFinite || expandedRange <= xRange) {
        await resetView();
        return;
      }
      xRange = expandedRange;
      fittedXMin = centerX - xRange / 2;
      fittedXMax = centerX + xRange / 2;
      fittedYRange = xRange / aspectRatio;
      fittedYMin = centerY - fittedYRange / 2;
      fittedYMax = centerY + fittedYRange / 2;
    }
    setState(() {
      _requestedViewportOverride = null;
      _xMin = fittedXMin;
      _yMin = fittedYMin;
      _xMax = fittedXMax;
      _yMax = fittedYMax;
      _formulaCurves
        ..clear()
        ..addAll(fittedCurves);
      _resampleAll();
    });
    _recordControllerViewport(MathCanvasChangeSource.user);
    _notifyCoordinateUpdate();
    _notifyViewportChange(
      source: MathCanvasChangeSource.user,
      recordController: false,
    );
  }

  /// Zoom toward the canvas center by one toolbar step.
  void zoomIn() => _zoomByRangeFactor(1 / 1.2);

  /// Zoom away from the canvas center by one toolbar step.
  void zoomOut() => _zoomByRangeFactor(1.2);

  void _zoomByRangeFactor(double factor, {Offset? focalPoint}) {
    if (!factor.isFinite ||
        factor <= 0 ||
        _canvasWidth <= 0 ||
        _canvasHeight <= 0) {
      return;
    }
    final point = focalPoint ?? Offset(_canvasWidth / 2, _canvasHeight / 2);
    if (!_applyZoom(factor, point, point)) return;
    setState(_resampleAll);
    _recordControllerViewport(MathCanvasChangeSource.user);
    _notifyCoordinateUpdate();
    _notifyViewportChange(
      source: MathCanvasChangeSource.user,
      recordController: false,
    );
  }

  // Keep enough precision in both axes for later zoom-out operations to
  // increase the range, even when the viewport is far from the origin.
  bool _applyZoom(double factor, Offset previousPoint, Offset point) {
    if (!factor.isFinite ||
        factor <= 0 ||
        _canvasWidth <= 0 ||
        _canvasHeight <= 0) {
      return false;
    }
    final fx = _screenToMathX(previousPoint.dx);
    final fy = _screenToMathY(previousPoint.dy);
    final oldRange = _xMax - _xMin;
    final (oldYMin, oldYMax) = _effectiveYBounds();
    final aspect = _canvasWidth / _canvasHeight;
    const precisionMargin = 7.105427357601002e-15;
    final minimumRange = dart_math.max(
      double.minPositive * 32 * dart_math.max(1, aspect),
      dart_math.max(
        dart_math.max(_xMin.abs(), _xMax.abs()) * precisionMargin,
        dart_math.max(oldYMin.abs(), oldYMax.abs()) * precisionMargin * aspect,
      ),
    );
    var newRange = oldRange * factor;
    if (factor < 1) {
      newRange = dart_math.max(newRange, dart_math.min(oldRange, minimumRange));
    } else if (factor > 1) {
      newRange = dart_math.max(newRange, minimumRange);
    }
    final newYRange = newRange / aspect;
    final xMin = fx - point.dx / _canvasWidth * newRange;
    final xMax = xMin + newRange;
    final yMin = fy - (1 - point.dy / _canvasHeight) * newYRange;
    final yMax = yMin + newYRange;
    if (!xMin.isFinite ||
        !xMax.isFinite ||
        !yMin.isFinite ||
        !yMax.isFinite ||
        xMax <= xMin ||
        yMax <= yMin ||
        !(xMax - xMin).isFinite ||
        !(yMax - yMin).isFinite)
      return false;
    final (visibleMin, visibleMax) = _visibleYBounds(
      xMin,
      yMin,
      xMax,
      yMax,
      _canvasWidth,
      _canvasHeight,
    );
    if (visibleMax <= visibleMin) return false;
    _xMin = xMin;
    _xMax = xMax;
    _yMin = yMin;
    _yMax = yMax;
    _requestedViewportOverride = null;
    return true;
  }

  /// Set the horizontal bounds and vertical center of the viewport.
  ///
  /// The visible vertical range is adjusted to the canvas aspect ratio so
  /// that both axes use the same scale. Before layout, the requested bounds
  /// are reported until the canvas dimensions are known.
  Future<void> setViewport(
    double xMin,
    double yMin,
    double xMax,
    double yMax, {
    bool notifyCoordinateUpdate = true,
  }) async {
    await _setViewport(
      xMin,
      yMin,
      xMax,
      yMax,
      notifyCoordinateUpdate: notifyCoordinateUpdate,
      controllerOperation: false,
    );
  }

  Future<bool> _setViewport(
    double xMin,
    double yMin,
    double xMax,
    double yMax, {
    required bool controllerOperation,
    bool notifyCoordinateUpdate = true,
  }) async {
    final requestedBounds = (xMin, yMin, xMax, yMax);
    if (!xMin.isFinite ||
        !yMin.isFinite ||
        !xMax.isFinite ||
        !yMax.isFinite ||
        xMax <= xMin ||
        yMax <= yMin ||
        !(xMax - xMin).isFinite ||
        !(yMax - yMin).isFinite) {
      _reportStateInputError(
        'Viewport bounds must be finite with positive spans.',
        'viewport',
      );
      return false;
    }
    if (_hasCanvasDimensions && _canvasWidth > 0 && _canvasHeight > 0) {
      final aspect = _canvasWidth / _canvasHeight;
      final xRange = xMax - xMin;
      final yCenter = yMin + (yMax - yMin) / 2;
      var yRange = xRange / aspect;
      if (!aspect.isFinite ||
          aspect <= 0 ||
          !yCenter.isFinite ||
          !yRange.isFinite ||
          yRange <= 0) {
        _reportStateInputError(
          'Viewport bounds exceed the supported range.',
          'viewport',
        );
        return false;
      }
      var adjustedYMin = yCenter - yRange / 2;
      var adjustedYMax = yCenter + yRange / 2;
      if (adjustedYMin >= adjustedYMax) {
        // Expand the horizontal range when the requested vertical center
        // cannot represent an aspect-corrected span at the requested scale.
        final minimumRange = dart_math.max(
          double.minPositive * 32 * dart_math.max(1, aspect),
          dart_math.max(yMin.abs(), yMax.abs()) *
              7.105427357601002e-15 *
              aspect,
        );
        final xCenter = xMin + (xMax - xMin) / 2;
        final adjustedMin = xCenter - minimumRange / 2;
        final adjustedMax = xCenter + minimumRange / 2;
        if (!adjustedMin.isFinite ||
            !adjustedMax.isFinite ||
            adjustedMax <= adjustedMin ||
            !(adjustedMax - adjustedMin).isFinite) {
          _reportStateInputError(
            'Viewport bounds exceed the supported range.',
            'viewport',
          );
          return false;
        }
        xMin = adjustedMin;
        xMax = adjustedMax;
        yRange = (xMax - xMin) / aspect;
        adjustedYMin = yCenter - yRange / 2;
        adjustedYMax = yCenter + yRange / 2;
      }
      if (!yRange.isFinite ||
          yRange <= 0 ||
          !adjustedYMin.isFinite ||
          !adjustedYMax.isFinite ||
          adjustedYMax <= adjustedYMin ||
          !(adjustedYMax - adjustedYMin).isFinite) {
        _reportStateInputError(
          'Viewport bounds exceed the supported range.',
          'viewport',
        );
        return false;
      }
    }
    _boundController?.markViewportForAdoption();
    setState(() {
      _xMin = xMin;
      _yMin = yMin;
      _xMax = xMax;
      _yMax = yMax;
      for (int i = 0; i < _formulaCurves.length; i++) {
        _formulaCurves[i] = _sampleFormula(_formulaCurves[i].formula);
      }
      _characteristicPoints = _findCharacteristicPoints();
    });
    _requestedViewportOverride = requestedBounds;
    _notifyCommittedViewportCallbacks(
      notifyCoordinateUpdate: notifyCoordinateUpdate,
      controllerOperation: controllerOperation,
    );
    return true;
  }

  /// Vertical center in math coordinates, independent of canvas dimensions.
  double get viewportCenterY => _yMin + (_yMax - _yMin) / 2;

  /// Get the visible viewport bounds in math coordinates.
  (double xMin, double yMin, double xMax, double yMax) get viewport {
    final (yMin, yMax) = _effectiveYBounds();
    return (_xMin, yMin, _xMax, yMax);
  }

  /// Requested bounds before aspect-ratio adjustment of the visible y range.
  (double xMin, double yMin, double xMax, double yMax) get requestedViewport =>
      _requestedViewportOverride ?? (_xMin, _yMin, _xMax, _yMax);

  void _recordActualViewport(MathCanvasController controller) {
    controller.recordViewport(
      requestedViewport,
      visibleBounds,
      notify: false,
      invalidatePending: false,
    );
    controller.markViewportAdopted();
    _hasControllerViewportToAdopt = false;
  }

  (double, double, double, double)? _lastViewportCallback;
  void _notifyViewportChange({
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
    bool notifyController = true,
    bool controllerOperation = false,
    bool recordController = true,
  }) {
    final (xMin, yMin, xMax, yMax) = viewport;
    if (recordController) {
      _recordControllerViewport(
        source,
        notify: notifyController,
        invalidatePending: notifyController && !controllerOperation,
      );
    }
    if (!mounted || viewport != (xMin, yMin, xMax, yMax)) return;
    if (!notifyController && _lastViewportCallback == viewport) return;
    _lastViewportCallback = viewport;
    widget.onViewportChange?.call(xMin, yMin, xMax, yMax);
  }

  void _recordControllerViewport(
    MathCanvasChangeSource source, {
    bool notify = true,
    bool invalidatePending = true,
  }) {
    if (invalidatePending || source == MathCanvasChangeSource.host && notify)
      _gestureViewportPending = false;
    _boundController?.recordViewport(
      requestedViewport,
      visibleBounds,
      source: source,
      notify: notify,
      invalidatePending: invalidatePending,
    );
  }

  /// Get visible graph bounds, including the aspect-ratio-adjusted y range.
  (double xMin, double yMin, double xMax, double yMax) get visibleBounds {
    final (effectiveYMin, effectiveYMax) = _effectiveYBounds();
    return (_xMin, effectiveYMin, _xMax, effectiveYMax);
  }

  /// Get all current curve points (from all formulas).
  List<Map<String, double>> get curvePoints => List.unmodifiable(
    _formulaCurves
        .expand((fc) => fc.polylines.expand((pl) => pl))
        .map((point) => Map<String, double>.unmodifiable(point)),
  );

  List<Map<String, double>> _coordinateSnapshot() => [
    for (final point in curvePoints) Map<String, double>.of(point),
  ];

  /// Get the sampled line segments for each formula.
  List<List<Map<String, double>>> get curveSegments => List.unmodifiable([
    for (final formula in _formulaCurves)
      for (final segment in formula.polylines)
        List<Map<String, double>>.unmodifiable(
          segment.map((point) => Map<String, double>.unmodifiable(point)),
        ),
  ]);

  // ==================================================================
  // Build helpers for painter
  // ==================================================================

  /// Keep colors and dash styles aligned when a checked region boundary
  /// must be split at an invalid or uncertain sample.
  ({
    List<List<Map<String, double>>> lines,
    List<Color> colors,
    Set<List<Map<String, double>>> dashed,
  })
  _paintCurves(FormulaEntry? boundary, Map<FormulaEntry, String> rules) {
    final lines = <List<Map<String, double>>>[];
    final colors = <Color>[];
    final dashed = <List<Map<String, double>>>{};
    for (final curve in _formulaCurves) {
      if (identical(curve.formula, boundary)) continue;
      final radial = curve.formula.parsed?.polarRelation;
      final op = rules[curve.formula];
      final condition = op == null ? null : RegionCondition(curve.formula, op);
      void add(List<Map<String, double>> line) {
        if (line.isEmpty ||
            (line.length == 1 && !line.first.containsKey('endpoint')))
          return;
        lines.add(line);
        colors.add(curve.formula.color);
        if (op == '<' || op == '>' || radial == '<' || radial == '>')
          dashed.add(line);
      }

      for (final poly in curve.polylines) {
        if (condition == null) {
          add(poly);
          continue;
        }
        var line = <Map<String, double>>[];
        for (final point in poly) {
          if (!condition.canDraw(Offset(point['x']!, point['y']!))) {
            add(line);
            line = [];
          } else {
            line.add(point);
          }
        }
        add(line);
      }
    }
    return (lines: lines, colors: colors, dashed: dashed);
  }

  List<(double, double, Color)> _buildCharacteristicPoints() {
    if (!_showZeros && !_showExtrema) return const [];
    final result = <(double, double, Color)>[];
    for (final curve in _formulaCurves) {
      if (curve.formula.parsed?.type != MathExpressionType.explicit) continue;
      final expression = _expressionWithCurrentParameters(curve.formula);
      final factors = MathExpressionParser.touchingRootFactors(
        expression.normalizedExpression,
        variables: {'x', ...expression.parameters},
      );
      final powerBases = <double Function(double)>[];
      for (final factor in factors) {
        final base = MathExpression.fromInput(factor)
            .withParameters(expression.parameterValues);
        if (base.isValid) powerBases.add(base.evaluator);
      }
      for (final points in curve.polylines) {
        final touchingZeros = <double>[];
        for (var i = 1; i < points.length; i++) {
          final p0 = points[i - 1];
          final p1 = points[i];
          final x0 = p0['x']!;
          final y0 = p0['y']!;
          final x1 = p1['x']!;
          final y1 = p1['y']!;
          if (_showZeros && (y0 == 0 || y1 == 0 || y0.sign != y1.sign)) {
            final t = y1 == y0 ? 0.0 : (-y0 / (y1 - y0)).clamp(0.0, 1.0);
            result.add((x0 + (x1 - x0) * t, 0, curve.formula.color));
          }
          if (_showZeros && i + 1 < points.length) {
            final p2 = points[i + 1];
            final y2 = p2['y']!;
            // A touching root is a local minimum of |f| with no sign change.
            if (y0 != 0 &&
                y1 != 0 &&
                y2 != 0 &&
                y0.sign == y1.sign &&
                y1.sign == y2.sign &&
                y1.abs() <= y0.abs() &&
                y1.abs() <= y2.abs() &&
                (y1.abs() < y0.abs() || y1.abs() < y2.abs())) {
              try {
                final evaluate = expression.evaluator;
                var left = x0;
                var right = p2['x']!;
                for (var step = 0; step < 256; step++) {
                  final a = left + (right - left) / 3;
                  final b = right - (right - left) / 3;
                  final ya = evaluate(a).abs();
                  final yb = evaluate(b).abs();
                  if (!ya.isFinite || !yb.isFinite) break;
                  if (ya < yb) {
                    right = b;
                  } else {
                    left = a;
                  }
                }
                var x = x0 <= 0 && p2['x']! >= 0 && evaluate(0) == 0
                    ? 0.0
                    : (left + right) / 2;
                final residual = evaluate(x).abs();
                var baseCrosses = false;
                if (residual.isFinite) {
                  for (final powerBase in powerBases) {
                    var lo = x0;
                    var hi = p2['x']!;
                    var a = powerBase(lo);
                    final b = powerBase(hi);
                    if (!a.isFinite ||
                        !b.isFinite ||
                        (a != 0 && b != 0 && a.sign == b.sign))
                      continue;
                    if (a == 0) {
                      x = lo;
                    } else if (b == 0) {
                      x = hi;
                    } else {
                      for (var step = 0; step < 100; step++) {
                        final mid = lo + (hi - lo) / 2;
                        if (mid == lo || mid == hi) break;
                        final value = powerBase(mid);
                        if (!value.isFinite)
                          throw const FormatException('Invalid root probe');
                        if (value == 0) {
                          lo = hi = mid;
                          break;
                        }
                        if (value.sign == a.sign) {
                          lo = mid;
                          a = value;
                        } else {
                          hi = mid;
                        }
                      }
                      x = lo + (hi - lo) / 2;
                    }
                    baseCrosses = true;
                    if (touchingZeros.every(
                      (previous) =>
                          (x - previous).abs() > (x1 - x0).abs() * 1e-6,
                    )) {
                      result.add((x, 0, curve.formula.color));
                      touchingZeros.add(x);
                    }
                  }
                }
                if (residual == 0 &&
                    !baseCrosses &&
                    touchingZeros.every(
                      (previous) =>
                          (x - previous).abs() > (x1 - x0).abs() * 1e-6,
                    )) {
                  result.add((x, 0, curve.formula.color));
                  touchingZeros.add(x);
                }
              } catch (_) {
                // An invalid probe leaves this extremum uncertain.
              }
            }
          }
          if (_showExtrema && i + 1 < points.length) {
            final y2 = points[i + 1]['y']!;
            if ((y0 < y1 && y1 > y2) || (y0 > y1 && y1 < y2)) {
              result.add((x1, y1, curve.formula.color));
            }
          }
        }
      }
    }
    return result;
  }

  // ==================================================================
  // Internal: expression handling
  // ==================================================================

  /// How much extra to sample beyond the visible viewport, as a fraction
  /// of the viewport range on each side.
  ///
  /// A value of 1.0 means we sample 100% beyond each edge, so the total
  /// sampled range is 3× the viewport width. This ensures that during
  /// pan gestures the curves remain fully visible without requiring a
  /// costly resample on every frame.
  ///
  /// Tuned to cover one full canvas-width of finger travel before the
  /// edge of the sampled data is reached (pan is 1:1 with the finger),
  /// which comfortably accommodates normal interaction.
  static const double _renderMarginScale = 1.0;

  double _adjacentFloat(double value, {required bool upward}) {
    if (!value.isFinite) return value;
    if (value == 0) return upward ? double.minPositive : -double.minPositive;
    final data = ByteData(8)..setFloat64(0, value, Endian.big);
    var high = data.getUint32(0, Endian.big);
    var low = data.getUint32(4, Endian.big);
    if ((value > 0) == upward) {
      low++;
      if (low > 0xffffffff) {
        low = 0;
        high = high == 0xffffffff ? 0 : high + 1;
      }
    } else {
      if (low == 0) {
        low = 0xffffffff;
        high = high == 0 ? 0xffffffff : high - 1;
      } else {
        low--;
      }
    }
    data
      ..setUint32(0, high, Endian.big)
      ..setUint32(4, low, Endian.big);
    return data.getFloat64(0, Endian.big);
  }

  double _floatSpacing(double value) {
    final absolute = value.abs();
    final next = _adjacentFloat(absolute, upward: true);
    return next.isFinite
        ? next - absolute
        : absolute - _adjacentFloat(absolute, upward: false);
  }

  Map<String, double> _currentParameterValues(FormulaEntry formula) => {
    ...formula.parsed!.parameterValues,
    ...formula.parameterValues,
  };

  MathExpression _expressionWithCurrentParameters(FormulaEntry formula) {
    var parsed = formula.parsed!;
    final parameterValues = _currentParameterValues(formula);
    if (parsed.parameters.any(
      (name) => parameterValues[name] != parsed.parameterValues[name],
    )) {
      parsed = parsed.withParameters(parameterValues);
    }
    return parsed;
  }

  _FormulaCurve _sampleFormula(
    FormulaEntry formula, {
    bool includePanMargin = true,
  }) {
    final gaps = <(double, double, ParametricGap)>[];
    final lines = _sampleCurve(
      formula,
      includePanMargin: includePanMargin,
      onGap: (a, b, reason) {
        if (gaps.isNotEmpty && gaps.last.$2 == a && gaps.last.$3 == reason) {
          gaps.last = (gaps.last.$1, b, reason);
        } else {
          gaps.add((a, b, reason));
        }
      },
    );
    return _FormulaCurve(formula: formula, polylines: lines, gaps: gaps);
  }

  /// Sample a formula at the current viewport, optionally extending it by
  /// [_renderMarginScale] on each side for smooth drag rendering.
  ///
  /// For explicit functions this returns a single polyline; for implicit
  /// equations it returns many short contour segments (marching squares).
  List<List<Map<String, double>>> _sampleCurve(
    FormulaEntry formula, {
    required bool includePanMargin,
    required void Function(double, double, ParametricGap) onGap,
  }) {
    if (!formula.isValid) return [];
    final parameterValues = _currentParameterValues(formula);
    final parsed = _expressionWithCurrentParameters(formula);
    final marginScale = includePanMargin ? _renderMarginScale : 0.0;
    final marginX = (_xMax - _xMin) * marginScale;
    final domainStartExpression =
        formula.domainStartExpression?.trim().isNotEmpty == true
        ? formula.domainStartExpression
        : (formula.domainMinExpression.isNotEmpty
              ? formula.domainMinExpression
              : null);
    final domainEndExpression =
        formula.domainEndExpression?.trim().isNotEmpty == true
        ? formula.domainEndExpression
        : (formula.domainMaxExpression.isNotEmpty
              ? formula.domainMaxExpression
              : null);
    final parametric = parsed.type == MathExpressionType.parametric;
    final domainStart = parametric || domainStartExpression == null
        ? formula.domainMin
        : _resolveDomainValue(domainStartExpression, parameterValues);
    final domainEnd = parametric || domainEndExpression == null
        ? formula.domainMax
        : _resolveDomainValue(domainEndExpression, parameterValues);
    final useStart = parametric
        ? formula.usesLegacyTStart
        : formula.domainStartExpression?.trim().isNotEmpty == true;
    final useEnd = parametric
        ? formula.usesLegacyTEnd
        : formula.domainEndExpression?.trim().isNotEmpty == true;
    final includeDomainStart = useStart
        ? formula.includeDomainStart
        : formula.includeDomainMin;
    final includeDomainEnd = useEnd
        ? formula.includeDomainEnd
        : formula.includeDomainMax;
    if ((domainStartExpression?.trim().isNotEmpty == true &&
            domainStart == null) ||
        (domainEndExpression?.trim().isNotEmpty == true && domainEnd == null)) {
      return [];
    }
    if (parametric) {
      if (formula.hasInvalidDomain) return [];
      final lower = domainStart ?? 0.0;
      final upper = domainEnd ?? parsed.defaultParameterEnd;
      final tolerance = (_xMax - _xMin) / dart_math.max(1, _canvasWidth) * 0.5;
      // Approach an excluded boundary from inside, keeping the marker only
      // when successive estimates agree within the display tolerance.
      (double, bool) endpoint(double bound, bool included, bool upward) {
        if (included) return (bound, true);
        final nearest = _adjacentFloat(bound, upward: upward);
        var inset = dart_math.min(upper - lower, 1.0) * 1e-9;
        (double, double)? previous;
        var t = nearest;
        for (var step = 0; step < 24; step++) {
          t = upward
              ? dart_math.max(bound + inset, nearest)
              : dart_math.min(bound - inset, nearest);
          final point = parsed.parametricPoint(t);
          if (point != null &&
              previous != null &&
              (previous.$1 - point.$1).abs() <= tolerance &&
              (previous.$2 - point.$2).abs() <= tolerance)
            return (t, true);
          if (t == nearest) break;
          previous = point;
          inset /= 1000;
        }
        onGap(
          dart_math.min(t, bound),
          dart_math.max(t, bound),
          ParametricGap.uncertain,
        );
        return (t, false);
      }

      final (start, markStart) = endpoint(lower, includeDomainStart, true);
      final (end, markEnd) = endpoint(upper, includeDomainEnd, false);
      final (bottom, top) = _effectiveYBounds();
      final clipRadius =
          2 *
          (dart_math.max(_xMin.abs(), _xMax.abs()) +
              dart_math.max(bottom.abs(), top.abs()));
      final lines = parsed.samplePointSegments(
        polarClipRadius: clipRadius,
        xMin: start,
        xMax: end,
        numPoints: 65,
        onParametricGap: onGap,
        parametricTolerance: tolerance,
      );
      if (parsed.polarRelation != null) {
        for (final line in lines) {
          if (line.length == 1 &&
              line.first['t'] != start &&
              line.first['t'] != end) {
            line.first['endpoint'] = 1;
          }
        }
      }
      if (lines.isNotEmpty) {
        final first = lines.first.first, last = lines.last.last;
        if (markStart && first['t'] == start)
          first['endpoint'] = includeDomainStart ? 1 : 0;
        if (markEnd && last['t'] == end)
          last['endpoint'] = includeDomainEnd ? 1 : 0;
      }
      if (parsed.polarRelation == '=' && lines.isNotEmpty) {
        // An excluded angular endpoint may still belong to the curve at
        // another turn, including the opposite ray with a negative radius.
        final halfTurn = parsed.defaultParameterEnd / 2;
        final coincidence = tolerance * 1e-6;
        for (final endPoint in [lines.first.first, lines.last.last]) {
          if (endPoint['endpoint'] != 0) continue;
          if (endPoint['r']!.abs() < coincidence &&
              lines.any((line) {
                // Every ray reaches the same origin. Only infer a crossing
                // within one continuous run, never across a sampling gap.
                for (var i = 0; i < line.length; i++) {
                  final r = line[i]['r']!;
                  if (r == 0 && line[i]['endpoint'] != 0) return true;
                  if (i > 0 && r * line[i - 1]['r']! < 0) return true;
                }
                return false;
              })) {
            endPoint['revisited'] = 1;
            continue;
          }
          final fromStart = endPoint['t'] == start;
          for (var i = 1; i * halfTurn < upper - lower; i++) {
            final t = fromStart ? lower + i * halfTurn : upper - i * halfTurn;
            if (t <= lower || t >= upper) continue;
            final visit = parsed.parametricPoint(t);
            if (visit != null &&
                (visit.$1 - endPoint['x']!).abs() < coincidence &&
                (visit.$2 - endPoint['y']!).abs() < coincidence) {
              endPoint['revisited'] = 1;
              break;
            }
          }
        }
      }
      return lines;
    }
    var sampleMin = dart_math.max(
      _xMin - marginX,
      domainStart ?? double.negativeInfinity,
    );
    var sampleMax = dart_math.min(
      _xMax + marginX,
      domainEnd ?? double.infinity,
    );
    if (sampleMin >= sampleMax) return [];
    if (parsed.type == MathExpressionType.implicit) {
      final (effectiveYMin, effectiveYMax) = _effectiveYBounds();
      final marginY = (effectiveYMax - effectiveYMin) * marginScale;
      // Contour segments — each is a short line across one grid cell.
      // Extend bounds and proportionally increase grid cells so that
      // contour detail remains consistent across the visible area.
      final scale = 1.0 + 2.0 * marginScale;
      final contours = parsed.sampleContourSegments(
        xMin: sampleMin,
        xMax: sampleMax,
        yMin: effectiveYMin - marginY,
        yMax: effectiveYMax + marginY,
        gridX: (80 * scale).round().clamp(80, 200),
        gridY: (80 * scale).round().clamp(80, 200),
      );
      return [
        for (final segment in contours)
          if (_clipContourSegment(
                segment,
                domainStart: domainStart,
                domainEnd: domainEnd,
                includeStart: includeDomainStart,
                includeEnd: includeDomainEnd,
              )
              case final clipped?)
            clipped,
      ];
    }
    if (!(sampleMax - sampleMin).isFinite) {
      // The pan margin can make two individually finite endpoints whose
      // difference overflows. Explicit sampling rejects that range, so use
      // the visible viewport bounds in this case.
      sampleMin = dart_math.max(_xMin, domainStart ?? double.negativeInfinity);
      sampleMax = dart_math.min(_xMax, domainEnd ?? double.infinity);
      if (sampleMin >= sampleMax) return [];
    }
    // Sample well beyond viewport bounds to ensure curves reach the
    // canvas edges during pan/zoom without visible holes in the graph.
    // With _renderMarginScale=1.0, this yields scalePoints=3.0 (3× points).
    final scalePoints = 1.0 + 2.0 * marginScale;
    final segments = parsed.samplePointSegments(
      xMin: sampleMin,
      xMax: sampleMax,
      numPoints: (300 * scalePoints).round().clamp(300, 1200),
    );
    return [
      for (final segment in segments)
        [
          for (final point in segment)
            if ((domainStart == null ||
                    point['x']! > domainStart ||
                    (includeDomainStart && point['x'] == domainStart)) &&
                (domainEnd == null ||
                    point['x']! < domainEnd ||
                    (includeDomainEnd && point['x'] == domainEnd)))
              point,
        ],
    ];
  }

  List<Map<String, double>>? _clipContourSegment(
    List<Map<String, double>> segment, {
    required double? domainStart,
    required double? domainEnd,
    required bool includeStart,
    required bool includeEnd,
  }) {
    if (segment.length < 2) return null;
    final first = segment.first;
    final last = segment.last;
    final x0 = first['x']!;
    final dx = last['x']! - x0;
    if (dx == 0) {
      if (domainStart != null &&
          (x0 < domainStart || (!includeStart && x0 == domainStart))) {
        return null;
      }
      if (domainEnd != null &&
          (x0 > domainEnd || (!includeEnd && x0 == domainEnd))) {
        return null;
      }
      return [first, last];
    }

    var startT = 0.0;
    var endT = 1.0;
    if (domainStart != null) {
      final t = (domainStart - x0) / dx;
      if (dx > 0) {
        startT = dart_math.max(startT, t);
        if (!includeStart && t >= 0 && t <= 1) {
          startT = dart_math.max(startT, t + 1e-9);
        }
      } else {
        endT = dart_math.min(endT, t);
        if (!includeStart && t >= 0 && t <= 1) {
          endT = dart_math.min(endT, t - 1e-9);
        }
      }
    }
    if (domainEnd != null) {
      final t = (domainEnd - x0) / dx;
      if (dx > 0) {
        endT = dart_math.min(endT, t);
        if (!includeEnd && t >= 0 && t <= 1) {
          endT = dart_math.min(endT, t - 1e-9);
        }
      } else {
        startT = dart_math.max(startT, t);
        if (!includeEnd && t >= 0 && t <= 1) {
          startT = dart_math.max(startT, t + 1e-9);
        }
      }
    }
    if (startT >= endT) return null;

    Map<String, double> interpolate(double t) => {
      'x': x0 + dx * t,
      'y': first['y']! + (last['y']! - first['y']!) * t,
    };
    final clipped = [interpolate(startT), interpolate(endT)];
    for (final point in clipped) {
      final x = point['x']!;
      double? strictBoundary;
      if (!includeStart && domainStart != null && x <= domainStart) {
        strictBoundary = _adjacentFloat(domainStart, upward: true);
      } else if (!includeEnd && domainEnd != null && x >= domainEnd) {
        strictBoundary = _adjacentFloat(domainEnd, upward: false);
      }
      if (strictBoundary != null) {
        if (!strictBoundary.isFinite ||
            (domainStart != null && strictBoundary <= domainStart) ||
            (domainEnd != null && strictBoundary >= domainEnd)) {
          return null;
        }
        final t = (strictBoundary - x0) / dx;
        if (t < 0 || t > 1) return null;
        point['x'] = strictBoundary;
        point['y'] = first['y']! + (last['y']! - first['y']!) * t;
      }
    }
    if ((dx > 0 && clipped.first['x']! >= clipped.last['x']!) ||
        (dx < 0 && clipped.first['x']! <= clipped.last['x']!)) {
      return null;
    }
    return clipped;
  }

  double? _resolveDomainValue(String? source, Map<String, double> parameters) {
    return MathExpression.resolveDomainBound(source, parameters);
  }

  // ==================================================================
  // Gesture handling (pan + zoom)
  // ==================================================================

  void _onScaleStart(ScaleStartDetails details) {
    _lastFocalPoint = details.localFocalPoint;
    _gestureViewportPending = false;
    _lastScale = 1.0;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final beforeGesture = viewport;
    final focalPoint = details.localFocalPoint;
    final scale = details.scale;
    var nextFocalPoint = focalPoint;

    if (details.pointerCount == 1) {
      // Pan 1:1 — the graph tracks the finger exactly.
      //
      // GraphPainter renders both axes with the same pixels-per-unit
      // scale (canvasWidth / xRange; it re-derives the y range from the
      // viewport and canvas aspect ratio to keep units isotropic), so the
      // viewport must shift by that same math-per-pixel amount on both
      // axes. A plain 0.5 damping factor used to halve the movement.
      final dx = _lastFocalPoint == null
          ? 0.0
          : focalPoint.dx - _lastFocalPoint!.dx;
      final dy = _lastFocalPoint == null
          ? 0.0
          : focalPoint.dy - _lastFocalPoint!.dy;
      final perPixel = (_xMax - _xMin) / _canvasWidth;

      var xMin = _xMin - dx * perPixel;
      var xMax = _xMax - dx * perPixel;
      final (effectiveYMin, effectiveYMax) = _effectiveYBounds();
      var yMin = effectiveYMin + dy * perPixel;
      var yMax = effectiveYMax + dy * perPixel;
      if (!xMin.isFinite ||
          !xMax.isFinite ||
          xMax <= xMin ||
          !(xMax - xMin).isFinite) {
        xMin = _xMin;
        xMax = _xMax;
      }
      final (unchangedYMin, unchangedYMax) = _visibleYBounds(
        xMin,
        effectiveYMin,
        xMax,
        effectiveYMax,
        _canvasWidth,
        _canvasHeight,
      );
      if (unchangedYMax <= unchangedYMin) {
        xMin = _xMin;
        xMax = _xMax;
      }
      final (visibleMin, visibleMax) = _visibleYBounds(
        xMin,
        yMin,
        xMax,
        yMax,
        _canvasWidth,
        _canvasHeight,
      );
      if (!yMin.isFinite ||
          !yMax.isFinite ||
          yMax <= yMin ||
          !(yMax - yMin).isFinite ||
          visibleMax <= visibleMin) {
        yMin = effectiveYMin;
        yMax = effectiveYMax;
      }
      // Keep sub-ULP or rejected movement until each axis can move.
      final previous = _lastFocalPoint;
      if (previous != null) {
        nextFocalPoint = Offset(
          xMin == _xMin && xMax == _xMax ? previous.dx : focalPoint.dx,
          yMin == effectiveYMin && yMax == effectiveYMax
              ? previous.dy
              : focalPoint.dy,
        );
      }
      setState(() {
        _requestedViewportOverride = null;
        _xMin = xMin;
        _xMax = xMax;
        _yMin = yMin;
        _yMax = yMax;
      });
    } else if (_lastScale != null) {
      // Keep the math point under the previous focal point under the new one.
      final previousFocalPoint = _lastFocalPoint ?? focalPoint;
      final scaleChange = scale / _lastScale!;
      final oldXMin = _xMin;
      final oldXMax = _xMax;
      final (oldYMin, oldYMax) = _effectiveYBounds();
      setState(() {
        _applyZoom(1 / scaleChange, previousFocalPoint, focalPoint);
      });
      final (newYMin, newYMax) = _effectiveYBounds();
      nextFocalPoint = Offset(
        _xMin == oldXMin && _xMax == oldXMax
            ? previousFocalPoint.dx
            : focalPoint.dx,
        newYMin == oldYMin && newYMax == oldYMax
            ? previousFocalPoint.dy
            : focalPoint.dy,
      );
    }

    if (beforeGesture != viewport) {
      _recordControllerViewport(MathCanvasChangeSource.user, notify: false);
      _gestureViewportPending = true;
    }
    _lastFocalPoint = nextFocalPoint;
    _lastScale = scale;
  }

  void _onScaleEnd(ScaleEndDetails details) {
    _lastFocalPoint = null;
    _lastScale = null;
    // Resample all formulas after gesture ends for smooth result
    setState(() {
      _resampleAll();
    });
    if (_gestureViewportPending)
      _recordControllerViewport(MathCanvasChangeSource.user);
    _notifyCoordinateUpdate();
    _notifyViewportChange(
      source: MathCanvasChangeSource.user,
      recordController: false,
    );
  }

  /// Resample all formulas at the current viewport (updates _formulaCurves).
  void _resampleAll() {
    for (int i = 0; i < _formulaCurves.length; i++) {
      _formulaCurves[i] = _sampleFormula(_formulaCurves[i].formula);
    }
    _characteristicPoints = _findCharacteristicPoints();
  }

  Future<void> _handleViewSetting(String value) async {
    switch (value) {
      case 'ode':
        await showDialog<void>(
          context: context,
          builder: (_) => OdeDialog(resolve: _label),
        );
        return;
      case 'vectorField':
        await showDialog<void>(
          context: context,
          builder: (_) => VectorFieldDialog(spatial: false, resolve: _label),
        );
        return;
      case 'axes':
        setState(() => _showAxes = !_showAxes);
        widget.onDisplaySettingsChanged?.call();
        return;
      case 'grid':
        setState(() => _showGrid = !_showGrid);
        widget.onDisplaySettingsChanged?.call();
        return;
      case 'zeros':
        setState(() => _showZeros = !_showZeros);
        widget.onDisplaySettingsChanged?.call();
        return;
      case 'extrema':
        setState(() => _showExtrema = !_showExtrema);
        widget.onDisplaySettingsChanged?.call();
        return;
      case 'region':
        final rows = _inequalityFormulas(includeImplicit: true);
        if (rows.isEmpty) return;
        final current = _region;
        final selection = await chooseRegion(
          context,
          rows,
          current != null && current.rules.keys.every(rows.containsKey)
              ? current
              : null,
          _label,
        );
        if (mounted && selection != null)
          setState(() {
            _region = selection.rules.isEmpty ? null : selection;
            _inequality = null;
          });
        return;
      case 'inequality':
        final formulas = _inequalityFormulas();
        if (formulas.isEmpty) return;
        final choice = await chooseInequality(
          context,
          formulas,
          _visibleInequality(formulas),
          _label,
        );
        if (mounted && choice != null)
          setState(() {
            _inequality = choice.relation.isEmpty ? null : choice;
            _region = null;
          });
        return;
      case 'localAnalysis':
        widget.onLocalAnalysisChanged?.call(!widget.showLocalAnalysis);
        return;
      case 'intersections':
        final curves = _cartesianCurves.map((curve) => curve.formula).toList();
        if (curves.length < 2) return;
        final (left, bottom, right, top) = viewport;
        await showDialog<void>(
          context: context,
          builder: (_) => CurveIntersectionDialog(
            formulas: curves,
            bounds: Rect.fromLTRB(left, bottom, right, top),
            label: _label,
          ),
        );
        return;
      case 'area':
        widget.onDefiniteIntegralRequest?.call();
        return;
      case 'standardView':
        await resetView();
        return;
      case 'characteristicPoints':
        await _openCharacteristicSettings();
        return;
    }
  }

  // Mouse wheel zoom
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;

    // Scroll up zooms in; scroll down zooms out.
    final zoomFactor = 1.0 + event.scrollDelta.dy * 0.001;
    final clampedFactor = zoomFactor.clamp(0.1, 10.0).toDouble();
    _zoomByRangeFactor(clampedFactor, focalPoint: event.localPosition);
  }

  // ==================================================================
  // Coordinate conversion
  // ==================================================================

  double _screenToMathX(double screenX) {
    return screenX / _canvasWidth * (_xMax - _xMin) + _xMin;
  }

  double _screenToMathY(double screenY) {
    final (effectiveYMin, effectiveYMax) = _effectiveYBounds();
    return (1.0 - screenY / _canvasHeight) * (effectiveYMax - effectiveYMin) +
        effectiveYMin;
  }

  /// Match the aspect-corrected vertical bounds used by [GraphPainter].
  (double, double) _effectiveYBounds() {
    if (!_hasCanvasDimensions || _canvasWidth <= 0 || _canvasHeight <= 0) {
      return (_yMin, _yMax);
    }
    return _visibleYBounds(
      _xMin,
      _yMin,
      _xMax,
      _yMax,
      _canvasWidth,
      _canvasHeight,
    );
  }

  // ==================================================================
  // Build
  // ==================================================================

  /// Numeric markers currently displayed, exposed for focused widget tests.
  List<(double x, double y, String kind, Color color)>
  get characteristicPointsForTesting => [
    for (final point in _characteristicPoints)
      (point.x, point.y, point.kind, point.color),
  ];

  List<String> get formulaIdentitiesForTesting => [
    for (final curve in _formulaCurves) _formulaSettingsKey(curve.formula),
  ];

  bool _valuesMatchForIntersection(
    double firstY,
    double secondY, {
    double absoluteTolerance = 0,
  }) {
    final magnitude = dart_math.max(firstY.abs(), secondY.abs());
    final tolerance = dart_math.max(
      magnitude * 64 * 2.220446049250313e-16,
      absoluteTolerance,
    );
    return (firstY - secondY).abs() <= tolerance;
  }

  double? _tangentXAxisRoot(
    FormulaEntry formula,
    double low,
    double high, {
    required bool minimum,
  }) {
    double valueAt(double x) {
      try {
        return formula.parsed!.evaluator(x);
      } catch (_) {
        return double.nan;
      }
    }

    final midpoint = low / 2 + high / 2;
    final firstValue = valueAt(low);
    final middleValue = valueAt(midpoint);
    final lastValue = valueAt(high);
    final halfWidth = (high - low) / 2;
    if (!firstValue.isFinite ||
        !middleValue.isFinite ||
        !lastValue.isFinite ||
        halfWidth == 0) {
      return null;
    }
    final curvature =
        ((firstValue - 2 * middleValue + lastValue).abs() / halfWidth) /
        halfWidth;
    if (!curvature.isFinite) return null;
    var left = low;
    var right = high;
    for (var iteration = 0; iteration < 80; iteration++) {
      final firstThird = (2 * left + right) / 3;
      final secondThird = (left + 2 * right) / 3;
      final firstValue = valueAt(firstThird);
      final secondValue = valueAt(secondThird);
      if (!firstValue.isFinite || !secondValue.isFinite) return null;
      if ((minimum && firstValue < secondValue) ||
          (!minimum && firstValue > secondValue)) {
        right = secondThird;
      } else {
        left = firstThird;
      }
    }
    final rootX = (left + right) / 2;
    final rootY = valueAt(rootX);
    final xPrecision = _floatSpacing(rootX);
    final zeroTolerance =
        curvature * xPrecision * xPrecision * 256 +
        rootY.abs() * 64 * 2.220446049250313e-16;
    return rootY.isFinite &&
            zeroTolerance.isFinite &&
            rootY.abs() <= zeroTolerance
        ? rootX
        : null;
  }

  (double, double) _refineLocalExtremum(
    FormulaEntry formula,
    double low,
    double high, {
    required bool minimum,
    required double fallbackX,
    required double fallbackY,
  }) {
    double valueAt(double x) {
      try {
        return formula.parsed!.evaluator(x);
      } catch (_) {
        return double.nan;
      }
    }

    var left = low;
    var right = high;
    for (var iteration = 0; iteration < 96; iteration++) {
      final firstThird = left + (right - left) / 3;
      final secondThird = right - (right - left) / 3;
      if (firstThird == left || secondThird == right) break;
      final firstValue = valueAt(firstThird);
      final secondValue = valueAt(secondThird);
      if (!firstValue.isFinite || !secondValue.isFinite) {
        return (fallbackX, fallbackY);
      }
      if ((minimum && firstValue < secondValue) ||
          (!minimum && firstValue > secondValue)) {
        right = secondThird;
      } else {
        left = firstThird;
      }
    }
    final x = left / 2 + right / 2;
    final y = valueAt(x);
    return x.isFinite && y.isFinite ? (x, y) : (fallbackX, fallbackY);
  }

  // Existing axis and intersection analysis assumes x-domain bounds.
  Iterable<_FormulaCurve> get _cartesianCurves => _formulaCurves.where(
    (curve) => curve.formula.parsed?.type != MathExpressionType.parametric,
  );

  List<_GraphPoint> _findCharacteristicPoints() {
    final found = <_GraphPoint>[];
    const kinds = ['极值点', 'X轴交点', 'Y轴交点', '图像交点'];
    for (final curve in _cartesianCurves) {
      final formula = curve.formula;
      final enabled = <String>{
        for (final kind in kinds)
          if (_enabledFormulas.contains(
            '${_formulaSettingsKey(formula)}:$kind',
          ))
            kind,
      };
      for (final line in curve.polylines) {
        for (var i = 1; i < line.length; i++) {
          final a = line[i - 1], b = line[i];
          final ax = a['x']!, ay = a['y']!, bx = b['x']!, by = b['y']!;
          if (enabled.contains('X轴交点') &&
              ((ay <= 0 && by >= 0) || (by <= 0 && ay >= 0)) &&
              ay != by) {
            final rootX = ax + (bx - ax) * (-ay) / (by - ay);
            if (_includesDomainX(formula, rootX)) {
              found.add(
                _GraphPoint(
                  rootX,
                  0,
                  formula.color,
                  'X轴交点',
                  formula,
                  segment: (ax, bx),
                ),
              );
            }
          }
          if (enabled.contains('X轴交点') &&
              i < line.length - 1 &&
              formula.parsed?.type == MathExpressionType.explicit) {
            final cy = line[i + 1]['y']!;
            final isMinimum = (by <= ay && by < cy) || (by < ay && by <= cy);
            final isMaximum = (by >= ay && by > cy) || (by > ay && by >= cy);
            if (isMinimum || isMaximum) {
              final tangentX = _tangentXAxisRoot(
                formula,
                ax,
                line[i + 1]['x']!,
                minimum: isMinimum,
              );
              if (tangentX != null && _includesDomainX(formula, tangentX)) {
                found.add(
                  _GraphPoint(tangentX, 0, formula.color, 'X轴交点', formula),
                );
              }
            }
          }
          if (enabled.contains('Y轴交点') &&
              ((ax <= 0 && bx >= 0) || (bx <= 0 && ax >= 0)) &&
              ax != bx) {
            final rootY = ay + (by - ay) * (-ax) / (bx - ax);
            if (_includesDomainX(formula, 0)) {
              found.add(
                _GraphPoint(
                  0,
                  rootY,
                  formula.color,
                  'Y轴交点',
                  formula,
                  segment: (ay, by),
                ),
              );
            }
          }
          if (formula.parsed?.type == MathExpressionType.explicit &&
              enabled.contains('极值点') &&
              i < line.length - 1) {
            final cy = line[i + 1]['y']!;
            final isMinimum = (by <= ay && by < cy) || (by < ay && by <= cy);
            final isMaximum = (by >= ay && by > cy) || (by > ay && by >= cy);
            if ((isMinimum || isMaximum) && _includesDomainX(formula, bx)) {
              final refined = _refineLocalExtremum(
                formula,
                ax,
                line[i + 1]['x']!,
                minimum: isMinimum,
                fallbackX: bx,
                fallbackY: by,
              );
              if (_includesDomainX(formula, refined.$1)) {
                found.add(
                  _GraphPoint(
                    refined.$1,
                    refined.$2,
                    formula.color,
                    '极值点',
                    formula,
                    segment: (ax, line[i + 1]['x']!),
                  ),
                );
              }
            }
          }
        }
      }
    }
    final pairwiseFormulas = _cartesianCurves
        .where(
          (curve) => _enabledFormulas.contains(
            '${_formulaSettingsKey(curve.formula)}:图像交点',
          ),
        )
        .map((curve) => _formulaSettingsKey(curve.formula))
        .toSet();
    bool hasUnresolvedDomain(FormulaEntry formula) =>
        (formula.domainMinExpression.isNotEmpty && formula.domainMin == null) ||
        (formula.domainMaxExpression.isNotEmpty && formula.domainMax == null);
    bool hasInvalidDomain(FormulaEntry formula) =>
        formula.domainMin != null &&
        formula.domainMax != null &&
        formula.domainMax! <= formula.domainMin!;
    if (pairwiseFormulas.isNotEmpty) {
      final explicit = _cartesianCurves.toList();
      for (var a = 0; a < explicit.length; a++) {
        for (var b = a + 1; b < explicit.length; b++) {
          final firstEnabled = pairwiseFormulas.contains(
            _formulaSettingsKey(explicit[a].formula),
          );
          final secondEnabled = pairwiseFormulas.contains(
            _formulaSettingsKey(explicit[b].formula),
          );
          if (!firstEnabled && !secondEnabled) continue;
          final intersectionColor = firstEnabled
              ? explicit[a].formula.color
              : explicit[b].formula.color;
          if (hasUnresolvedDomain(explicit[a].formula) ||
              hasUnresolvedDomain(explicit[b].formula) ||
              hasInvalidDomain(explicit[a].formula) ||
              hasInvalidDomain(explicit[b].formula)) {
            continue;
          }
          if (explicit[a].formula.parsed?.type == MathExpressionType.explicit &&
              explicit[b].formula.parsed?.type == MathExpressionType.explicit) {
            final first = explicit[a].formula;
            final second = explicit[b].formula;
            final low = dart_math
                .max(
                  _xMin,
                  dart_math.max(
                    first.domainMin ?? _xMin,
                    second.domainMin ?? _xMin,
                  ),
                )
                .toDouble();
            final high = dart_math
                .min(
                  _xMax,
                  dart_math.min(
                    first.domainMax ?? _xMax,
                    second.domainMax ?? _xMax,
                  ),
                )
                .toDouble();
            if (high < low) continue;
            if (high == low) {
              if (_includesDomainX(first, low) &&
                  _includesDomainX(second, low)) {
                try {
                  final firstY = first.parsed!.evaluator(low);
                  final secondY = second.parsed!.evaluator(low);
                  if (firstY.isFinite &&
                      secondY.isFinite &&
                      _valuesMatchForIntersection(firstY, secondY)) {
                    found.add(
                      _GraphPoint(
                        low,
                        (firstY + secondY) / 2,
                        intersectionColor,
                        '图像交点',
                        explicit[a].formula,
                        other: explicit[b].formula,
                      ),
                    );
                  }
                } catch (_) {}
              }
              continue;
            }
            double differenceAt(double x) {
              try {
                return first.parsed!.evaluator(x) - second.parsed!.evaluator(x);
              } catch (_) {
                return double.nan;
              }
            }

            const samples = 500;
            var previousX = low;
            var previousDifference = differenceAt(low);
            final sampledDifferences = <(double, double)>[
              (low, previousDifference),
            ];
            for (var sample = 1; sample <= samples; sample++) {
              final x = low + (high - low) * sample / samples;
              final difference = differenceAt(x);
              if (difference.isFinite &&
                  previousDifference.isFinite &&
                  ((previousDifference <= 0 && difference >= 0) ||
                      (previousDifference >= 0 && difference <= 0)) &&
                  difference != previousDifference) {
                var left = previousX;
                var right = x;
                var leftDifference = previousDifference;
                var rootValid = true;
                if (previousDifference == 0) {
                  right = left;
                } else if (difference == 0) {
                  left = right;
                  leftDifference = difference;
                }
                for (var iteration = 0; iteration < 1024; iteration++) {
                  if (left == right) break;
                  final middle = left / 2 + right / 2;
                  if (middle == left || middle == right) break;
                  final middleDifference = differenceAt(middle);
                  if (!middleDifference.isFinite) {
                    rootValid = false;
                    break;
                  }
                  if (middleDifference == 0) {
                    left = middle;
                    right = middle;
                    break;
                  }
                  if ((leftDifference < 0 && middleDifference > 0) ||
                      (leftDifference > 0 && middleDifference < 0)) {
                    right = middle;
                  } else {
                    left = middle;
                    leftDifference = middleDifference;
                  }
                }
                final rootX = (left + right) / 2;
                final rootSlope =
                    (difference - previousDifference).abs() /
                    (x - previousX).abs();
                final rootSpacing = _floatSpacing(rootX);
                final rootTolerance = rootSlope * rootSpacing * 4;
                try {
                  final firstY = first.parsed!.evaluator(rootX);
                  final secondY = second.parsed!.evaluator(rootX);
                  if (rootValid &&
                      firstY.isFinite &&
                      secondY.isFinite &&
                      _valuesMatchForIntersection(
                        firstY,
                        secondY,
                        absoluteTolerance: rootTolerance,
                      ) &&
                      _includesDomainX(first, rootX) &&
                      _includesDomainX(second, rootX)) {
                    found.add(
                      _GraphPoint(
                        rootX,
                        (firstY + secondY) / 2,
                        intersectionColor,
                        '图像交点',
                        explicit[a].formula,
                        segment: (previousX, x),
                        other: explicit[b].formula,
                      ),
                    );
                  }
                } catch (_) {}
              }
              previousDifference = difference;
              sampledDifferences.add((x, difference));
              previousX = x;
            }
            if (sampledDifferences.every(
              (sample) => sample.$2.isFinite && sample.$2 == 0,
            )) {
              continue;
            }
            for (var i = 1; i < sampledDifferences.length - 1; i++) {
              final before = sampledDifferences[i - 1];
              final middle = sampledDifferences[i];
              final after = sampledDifferences[i + 1];
              if (!before.$2.isFinite ||
                  !middle.$2.isFinite ||
                  !after.$2.isFinite ||
                  ((before.$2 <= 0 && middle.$2 >= 0) ||
                      (before.$2 >= 0 && middle.$2 <= 0)) ||
                  ((middle.$2 <= 0 && after.$2 >= 0) ||
                      (middle.$2 >= 0 && after.$2 <= 0)) ||
                  middle.$2.abs() > before.$2.abs() ||
                  middle.$2.abs() > after.$2.abs())
                continue;
              var left = before.$1;
              var right = after.$1;
              for (var iteration = 0; iteration < 96; iteration++) {
                final firstThird = left + (right - left) / 3;
                final secondThird = right - (right - left) / 3;
                if (firstThird == left || secondThird == right) break;
                final firstValue = differenceAt(firstThird).abs();
                final secondValue = differenceAt(secondThird).abs();
                if (!firstValue.isFinite || !secondValue.isFinite) break;
                if (firstValue < secondValue) {
                  right = secondThird;
                } else {
                  left = firstThird;
                }
              }
              final tangentX = (left + right) / 2;
              final difference = differenceAt(tangentX);
              try {
                final firstY = first.parsed!.evaluator(tangentX);
                final secondY = second.parsed!.evaluator(tangentX);
                final tangentHalfWidth = (after.$1 - before.$1) / 2;
                final differenceCurvature = tangentHalfWidth > 0
                    ? ((before.$2 - 2 * middle.$2 + after.$2).abs() /
                              tangentHalfWidth) /
                          tangentHalfWidth
                    : double.nan;
                final xPrecision = _floatSpacing(tangentX);
                final tangentTolerance = differenceCurvature.isFinite
                    ? differenceCurvature * xPrecision * xPrecision * 256 +
                          dart_math.max(firstY.abs(), secondY.abs()) *
                              64 *
                              2.220446049250313e-16
                    : 0.0;
                if (difference.isFinite &&
                    firstY.isFinite &&
                    secondY.isFinite &&
                    tangentTolerance.isFinite &&
                    difference.abs() <= tangentTolerance &&
                    _includesDomainX(first, tangentX) &&
                    _includesDomainX(second, tangentX)) {
                  found.add(
                    _GraphPoint(
                      tangentX,
                      (firstY + secondY) / 2,
                      intersectionColor,
                      '图像交点',
                      explicit[a].formula,
                      segment: (before.$1, after.$1),
                      other: explicit[b].formula,
                    ),
                  );
                }
              } catch (_) {}
            }
            continue;
          }
          for (final lineA in explicit[a].polylines) {
            for (final lineB in explicit[b].polylines) {
              for (var i = 1; i < lineA.length; i++) {
                final p = lineA[i - 1], q = lineA[i];
                for (var j = 1; j < lineB.length; j++) {
                  final r = lineB[j - 1], s = lineB[j];
                  final x1 = p['x']!, y1 = p['y']!, x2 = q['x']!, y2 = q['y']!;
                  final x3 = r['x']!, y3 = r['y']!, x4 = s['x']!, y4 = s['y']!;
                  final firstCrossTerm = (x1 - x2) * (y3 - y4);
                  final secondCrossTerm = (y1 - y2) * (x3 - x4);
                  final denominator = firstCrossTerm - secondCrossTerm;
                  final determinantScale = dart_math.max(
                    firstCrossTerm.abs(),
                    secondCrossTerm.abs(),
                  );
                  if (determinantScale == 0 ||
                      denominator.abs() <=
                          determinantScale * 64 * 2.220446049250313e-16) {
                    continue;
                  }
                  final t =
                      ((x1 - x3) * (y3 - y4) - (y1 - y3) * (x3 - x4)) /
                      denominator;
                  final u =
                      -((x1 - x2) * (y1 - y3) - (y1 - y2) * (x1 - x3)) /
                      denominator;
                  if (t >= 0 && t <= 1 && u >= 0 && u <= 1) {
                    final x = x1 + t * (x2 - x1);
                    if (_includesDomainX(explicit[a].formula, x) &&
                        _includesDomainX(explicit[b].formula, x)) {
                      found.add(
                        _GraphPoint(
                          x,
                          y1 + t * (y2 - y1),
                          intersectionColor,
                          '图像交点',
                          explicit[a].formula,
                          other: explicit[b].formula,
                        ),
                      );
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    final bounds = _effectiveYBounds();
    final unique = <_GraphPoint>[];
    double coordinateTolerance(double value) => _floatSpacing(value);
    for (final point in found) {
      if (point.x < _xMin ||
          point.x > _xMax ||
          point.y < bounds.$1 ||
          point.y > bounds.$2)
        continue;
      final index = unique.indexWhere((other) {
        if (other.kind != point.kind) return false;
        final xTolerance = coordinateTolerance(
          dart_math.max(other.x.abs(), point.x.abs()),
        );
        final yTolerance = coordinateTolerance(
          dart_math.max(other.y.abs(), point.y.abs()),
        );
        return (other.x - point.x).abs() <= xTolerance &&
            (other.y - point.y).abs() <= yTolerance;
      });
      if (index < 0) {
        unique.add(point);
      } else {
        unique[index].coincident.add(point);
      }
    }
    return unique;
  }

  String _formulaSettingsKey(FormulaEntry formula) =>
      formula.identity ??
      '${formula.rawExpression}:${formula.color.toARGB32()}';

  bool _includesDomainX(FormulaEntry formula, double x) {
    if (!(formula.domainStartExpression?.trim().isNotEmpty == true
            ? formula.includeDomainStart
            : formula.includeDomainMin) &&
        formula.domainMin != null &&
        x <= formula.domainMin!)
      return false;
    if (!(formula.domainEndExpression?.trim().isNotEmpty == true
            ? formula.includeDomainEnd
            : formula.includeDomainMax) &&
        formula.domainMax != null &&
        x >= formula.domainMax!)
      return false;
    return true;
  }

  String get _samplingNote =>
      _label('弦线插值的各坐标抽查误差目标为 0.5 像素。有限采样可能遗漏自交、细小分支或间断，无法确认的区段可能留白。');

  String get _polarNote => _label(
    'θ 为弧度，deg 为角度。负半径曲线等价于极角加 π。不等式只取非负距离，多圈取并集。浅色射线表示采样间断处的边界归属无法确认。有限角度采样可能遗漏高频细节。',
  );

  String _sampleLabel(Map<String, double> point) => [
    for (final axis in [
      't',
      if (point.containsKey('r')) ...['theta', 'r'],
      'x',
      'y',
    ])
      '$axis = ${point[axis]}',
  ].join('\n');

  Widget _sampleList(_FormulaCurve curve) {
    if (curve.polylines.isEmpty && curve.gaps.isEmpty) {
      return Text(_label('未取得可绘制的连续采样段，请检查参数区间或函数定义域。'));
    }
    String gapLabel(ParametricGap reason) => switch (reason) {
      ParametricGap.invalid => _label('含无效采样点'),
      ParametricGap.uncertain => _label('数值无法确认'),
      ParametricGap.unresolved => _label('未达到误差目标'),
    };
    final op = curve.formula.parsed?.polarRelation;
    final status = op != null && op != '='
        ? _label('区域采样，视口外可能跳过误差检查')
        : _label('抽查误差达标');
    final rows = <Object>[
      for (final (a, b, reason) in curve.gaps)
        '${gapLabel(reason)}  t ∈ [$a, $b]',
      for (final line in curve.polylines) ...[
        if (line.length > 1)
          '$status  t ∈ [${line.first['t']}, ${line.last['t']}]',
        ...line,
      ],
    ];
    return SizedBox(
      height: 180,
      child: ListView.builder(
        primary: false,
        itemCount: rows.length,
        itemBuilder: (_, index) {
          final row = rows[index];
          return ListTile(
            title: Text(
              row is Map<String, double> ? _sampleLabel(row) : row.toString(),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openCharacteristicSettings() async {
    const categories = ['极值点', 'X轴交点', 'Y轴交点', '图像交点'];
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text(_label('特征点显示')),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (_cartesianCurves.isNotEmpty) ...[
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(_label('全部显示')),
                  ),
                  for (final category in categories)
                    CheckboxListTile(
                      dense: true,
                      tristate: true,
                      title: Text(_label(category)),
                      value: _categoryAggregate(category),
                      onChanged: (_) => refresh(() {
                        _setCategoryForAll(
                          category,
                          _categoryAggregate(category) != true,
                        );
                        setState(
                          () => _characteristicPoints =
                              _findCharacteristicPoints(),
                        );
                      }),
                    ),
                  const Divider(),
                ],
                for (final curve in _formulaCurves)
                  ExpansionTile(
                    key: PageStorageKey(_formulaSettingsKey(curve.formula)),
                    initiallyExpanded: true,
                    leading: CircleAvatar(
                      radius: 8,
                      backgroundColor: curve.formula.color,
                    ),
                    title: Text(curve.formula.rawExpression),
                    children: [
                      if (curve.formula.parsed?.type ==
                          MathExpressionType.parametric) ...[
                        if (curve.formula.parsed?.polarRelation != null)
                          Text(_polarNote),
                        Text(_samplingNote),
                        _sampleList(curve),
                      ] else
                        for (final category in categories)
                          CheckboxListTile(
                            dense: true,
                            title: Text(_label(category)),
                            value: _isCategoryEnabled(curve.formula, category),
                            onChanged: (value) => refresh(() {
                              _setFormulaCategory(
                                curve.formula,
                                category,
                                value ?? false,
                              );
                              setState(
                                () => _characteristicPoints =
                                    _findCharacteristicPoints(),
                              );
                            }),
                          ),
                    ],
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_label('完成')),
            ),
          ],
        ),
      ),
    );
  }

  bool _isCategoryEnabled(FormulaEntry formula, String category) =>
      _enabledFormulas.contains('${_formulaSettingsKey(formula)}:$category');

  /// Toggle one plotted formula category in focused state-level widget tests.
  void setFormulaCharacteristicForTesting(
    String formulaIdentity,
    String category,
    bool enabled,
  ) {
    final curve = _formulaCurves.firstWhere(
      (item) => _formulaSettingsKey(item.formula) == formulaIdentity,
    );
    setState(() {
      _setFormulaCategory(curve.formula, category, enabled);
      _characteristicPoints = _findCharacteristicPoints();
    });
  }

  bool? _categoryAggregate(String category) {
    if (_cartesianCurves.isEmpty) return true;
    final enabledCount = _cartesianCurves
        .where((curve) => _isCategoryEnabled(curve.formula, category))
        .length;
    if (enabledCount == 0) return false;
    if (enabledCount == _cartesianCurves.length) return true;
    return null;
  }

  void _setFormulaCategory(
    FormulaEntry formula,
    String category,
    bool enabled,
  ) {
    final key = '${_formulaSettingsKey(formula)}:$category';
    if (enabled) {
      _enabledFormulas.add(key);
    } else {
      _enabledFormulas.remove(key);
    }
  }

  void _setCategoryForAll(String category, bool enabled) {
    for (final curve in _cartesianCurves) {
      _setFormulaCategory(curve.formula, category, enabled);
    }
  }

  (String, String)? _exactCoordinates(_GraphPoint marker) {
    for (final point in [marker, ...marker.coincident]) {
      final parsed = point.formula.parsed;
      final other = point.other;
      bool contains(FormulaEntry formula, double x) =>
          (formula.domainMin == null || x >= formula.domainMin!) &&
          (formula.domainMax == null || x <= formula.domainMax!) &&
          _includesDomainX(formula, x);
      final exact =
          parsed == null ||
              parsed.parameters.isNotEmpty ||
              other?.parsed?.parameters.isNotEmpty == true
          ? null
          : exactGraphPoint(
              parsed.normalizedExpression,
              point.kind,
              point.x,
              point.y,
              other: other?.parsed?.normalizedExpression,
              segment: point.segment,
              unitsPerPixel: (_xMax - _xMin) / _canvasWidth,
              inDomain: (x) =>
                  contains(point.formula, x) &&
                  (other == null || contains(other, x)),
            );
      if (exact != null) return exact;
    }
    return null;
  }

  void _inspectCharacteristicPoint(Offset position) {
    final bounds = _effectiveYBounds();
    for (final point in _characteristicPoints) {
      final sx = (point.x - _xMin) / (_xMax - _xMin) * _canvasWidth;
      final sy =
          (bounds.$2 - point.y) / (bounds.$2 - bounds.$1) * _canvasHeight;
      if ((Offset(sx, sy) - position).distance < 16) {
        final exact = _exactCoordinates(point);
        var showExact = false;
        showDialog<void>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              scrollable: true,
              title: Text(_label(point.kind)),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    showExact && exact != null
                        ? 'x = ${exact.$1}\ny = ${exact.$2}'
                        : 'x = ${point.x.toStringAsFixed(8)}\ny = ${point.y.toStringAsFixed(8)}',
                  ),
                  if (exact == null)
                    Text(
                      _label('无法确定精确值，显示近似值'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
              actions: [
                if (exact != null)
                  TextButton(
                    onPressed: () => update(() => showExact = !showExact),
                    child: Text(_label(showExact ? '近似值' : '精确值')),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(_label('关闭')),
                ),
              ],
            ),
          ),
        );
        return;
      }
    }

    Map<String, double>? nearest;
    var distance = 16.0;
    for (final curve in _formulaCurves) {
      if (curve.formula.parsed?.type != MathExpressionType.parametric) continue;
      for (final line in curve.polylines) {
        for (final point in line) {
          final sx = (point['x']! - _xMin) / (_xMax - _xMin) * _canvasWidth;
          final sy =
              (bounds.$2 - point['y']!) /
              (bounds.$2 - bounds.$1) *
              _canvasHeight;
          final d = (Offset(sx, sy) - position).distance;
          if (d < distance && curve.hasBoundary(point)) {
            nearest = point;
            distance = d;
          }
        }
      }
    }
    final sample = nearest;
    if (sample == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(_label('参数曲线采样点')),
        content: Text(
          '${_sampleLabel(sample)}\n$_samplingNote${sample.containsKey("r") ? "\n$_polarNote" : ""}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_label('关闭')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final dimensionsChanged =
            !_hasCanvasDimensions ||
            width != _canvasWidth ||
            height != _canvasHeight;
        _canvasWidth = width;
        _canvasHeight = height;
        _hasCanvasDimensions = true;
        if (dimensionsChanged && width > 0 && height > 0) {
          final aspect = width / height;
          final yCenter = viewportCenterY;
          final yRange = (_xMax - _xMin) / aspect;
          if (yCenter - yRange / 2 >= yCenter + yRange / 2) {
            final minimumRange = dart_math.max(
              double.minPositive * 32 * dart_math.max(1, aspect),
              dart_math.max(_yMin.abs(), _yMax.abs()) *
                  7.105427357601002e-15 *
                  aspect,
            );
            final xCenter = _xMin + (_xMax - _xMin) / 2;
            final xMin = xCenter - minimumRange / 2;
            final xMax = xCenter + minimumRange / 2;
            if (xMin.isFinite &&
                xMax.isFinite &&
                xMax > xMin &&
                (xMax - xMin).isFinite) {
              _xMin = xMin;
              _xMax = xMax;
            }
          }
        }
        if (dimensionsChanged) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_hasControllerViewportToAdopt) {
              _notifyViewportChange(notifyController: false);
            }
          });
        }
        if (dimensionsChanged && _formulaCurves.isNotEmpty) {
          _resampleAll();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _notifyCoordinateUpdate();
          });
        }

        final formulas = _inequalityFormulas();
        final choice = _visibleInequality(formulas);
        final rows = _inequalityFormulas(includeImplicit: true);
        final selection = _region;
        final rules = <FormulaEntry, String>{
          if (selection != null && selection.rules.keys.every(rows.containsKey))
            for (final item in selection.rules.entries)
              rows[item.key]!: item.value,
        };
        final (left, bottom, right, top) = visibleBounds;
        final boundary = choice?.plane == true ? formulas[choice!.f] : null;
        final curves = _paintCurves(boundary, rules);
        final supportedDevices =
            widget.allowTouchGestures && widget.allowMouseGestures
            ? null
            : <PointerDeviceKind>{
                if (widget.allowTouchGestures) PointerDeviceKind.touch,
                if (widget.allowTouchGestures) PointerDeviceKind.stylus,
                if (widget.allowTouchGestures) PointerDeviceKind.invertedStylus,
                if (widget.allowMouseGestures) PointerDeviceKind.mouse,
                if (widget.allowMouseGestures) PointerDeviceKind.trackpad,
              };
        return GestureDetector(
          supportedDevices: supportedDevices,
          onTapUp: (details) =>
              _inspectCharacteristicPoint(details.localPosition),
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: Listener(
            onPointerSignal: widget.allowMouseGestures
                ? _onPointerSignal
                : null,
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(
                    MathUiTokens.cornerRadius,
                  ),
                  child: CustomPaint(
                    painter: GraphPainter(
                      xMin: _xMin,
                      yMin: _yMin,
                      xMax: _xMax,
                      yMax: _yMax,
                      curves: curves.lines,
                      polarRegions: [
                        for (final curve in _formulaCurves)
                          if (curve.formula.parsed?.polarRelation
                              case final String op when op != '=')
                            (curve.polylines, curve.formula.color, op),
                      ],
                      curveColors: curves.colors,
                      dashedCurves: curves.dashed,
                      showAxes: _showAxes,
                      showGrid: _showGrid,
                      characteristicPoints: _buildCharacteristicPoints(),
                      localAnalysis: widget.localAnalysis,
                      localAnalysisColor: widget.localAnalysisColor,
                      backgroundColor: cs.surface,
                      gridColor: cs.outlineVariant.withValues(alpha: 0.5),
                      axisColor: cs.onSurface,
                      labelColor: cs.onSurfaceVariant,
                    ),
                    size: Size(constraints.maxWidth, constraints.maxHeight),
                  ),
                ),
                if (rules.isNotEmpty)
                  Positioned.fill(
                    child: ImplicitRegionOverlay(
                      region: ImplicitRegion(
                        Rect.fromLTRB(left, bottom, right, top),
                        rules,
                        union: selection!.union,
                      ),
                      label: _label,
                    ),
                  ),
                if (choice != null)
                  Positioned.fill(
                    child: InequalityOverlay(
                      choice: choice,
                      formulas: formulas,
                      bounds: visibleBounds,
                      label: _label,
                    ),
                  ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: Material(
                    color: cs.surface,
                    elevation: 2,
                    shape: const CircleBorder(),
                    child: PopupMenuButton<String>(
                      tooltip: _label('视图设置'),
                      icon: const Icon(Icons.settings, size: 21),
                      onSelected: _handleViewSetting,
                      constraints: const BoxConstraints(minWidth: 232),
                      color: cs.surfaceContainerHigh,
                      surfaceTintColor: Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.35),
                          width: 0.5,
                        ),
                      ),
                      itemBuilder: (_) => [
                        _viewToggle(
                          value: 'axes',
                          icon: Icons.straighten,
                          label: _label('坐标轴'),
                          selected: _showAxes,
                        ),
                        _viewToggle(
                          value: 'grid',
                          icon: Icons.grid_on,
                          label: _label('网格'),
                          selected: _showGrid,
                        ),
                        _viewToggle(
                          value: 'zeros',
                          icon: Icons.radio_button_checked,
                          label: _label('零点'),
                          selected: _showZeros,
                        ),
                        _viewToggle(
                          value: 'extrema',
                          icon: Icons.change_history,
                          label: _label('极值点'),
                          selected: _showExtrema,
                        ),
                        if (formulas.isNotEmpty)
                          _viewToggle(
                            value: 'inequality',
                            icon: Icons.compare,
                            label: _label('不等式区域'),
                            selected: choice != null,
                          ),
                        if (rows.isNotEmpty)
                          _viewToggle(
                            value: 'region',
                            icon: Icons.layers_outlined,
                            label: _label('复合区域'),
                            selected: rules.isNotEmpty,
                          ),
                        if (widget.onLocalAnalysisChanged != null)
                          _viewToggle(
                            value: 'localAnalysis',
                            icon: Icons.functions,
                            label: _label('局部分析'),
                            selected: widget.showLocalAnalysis,
                          ),
                        PopupMenuItem(
                          value: 'ode',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.timeline, size: 20),
                            title: Text(_label('常微分方程与流线')),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'vectorField',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.multiple_stop, size: 20),
                            title: Text(_label('向量场')),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'characteristicPoints',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.tune, size: 20),
                            title: Text(_label('特征点显示')),
                          ),
                        ),
                        if (_cartesianCurves.length >= 2)
                          PopupMenuItem(
                            value: 'intersections',
                            child: ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.close, size: 20),
                              title: Text(_label('曲线交点')),
                            ),
                          ),
                        if (widget.onDefiniteIntegralRequest != null) ...[
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'area',
                            child: ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.area_chart, size: 20),
                              title: Text(_label('定积分与面积')),
                            ),
                          ),
                          const PopupMenuDivider(),
                        ] else
                          const PopupMenuDivider(),
                        PopupMenuItem(
                          value: 'standardView',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.home_outlined, size: 20),
                            title: Text(_label('标准视图')),
                          ),
                        ),
                      ],
                      style: IconButton.styleFrom(
                        fixedSize: const Size(40, 40),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  PopupMenuItem<String> _viewToggle({
    required String value,
    required IconData icon,
    required String label,
    required bool selected,
  }) => PopupMenuItem(
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
        if (selected) const Icon(Icons.check, size: 18),
      ],
    ),
  );
}

/// Arrow direction for axis tips.
enum ArrowDirection { up, right }

// ======================================================================
// GraphPainter — CustomPainter that renders the math graph
// ======================================================================

(double, double) _visibleYBounds(
  double xMin,
  double yMin,
  double xMax,
  double yMax,
  double width,
  double height,
) {
  if (width <= 0 || height <= 0) return (yMin, yMax);
  final aspectRatio = width / height;
  final xRange = xMax - xMin;
  if (!aspectRatio.isFinite || aspectRatio <= 0 || xRange <= 0) {
    return (yMin, yMax);
  }
  final yRange = xRange / aspectRatio;
  if (!yRange.isFinite) return (yMin, yMax);
  final yCenter = yMin + (yMax - yMin) / 2;
  final visibleMin = yCenter - yRange / 2;
  final visibleMax = yCenter + yRange / 2;
  if (!visibleMin.isFinite || !visibleMax.isFinite) return (yMin, yMax);
  return (visibleMin, visibleMax);
}

/// A [CustomPainter] that renders a mathematical graph with:
/// - Adaptive grid lines
/// - Coordinate axes with arrows
/// - Tick labels
/// - One or more function curves
class GraphPainter extends CustomPainter {
  /// Viewport bounds in math coordinates.
  final double xMin, yMin, xMax, yMax;

  /// Curve data: list of (x, y) coordinate pairs per curve.
  final List<List<Map<String, double>>> curves;

  /// Colors for each curve.
  final List<Color> curveColors;
  final Set<List<Map<String, double>>> dashedCurves;

  /// Group each inequality's runs to composite all turns just once.
  final List<(List<List<Map<String, double>>>, Color, String)> polarRegions;
  final bool showAxes;
  final bool showGrid;
  final List<(double, double, Color)> characteristicPoints;
  final LocalDerivativeResult? localAnalysis;
  final Color localAnalysisColor;

  final Color backgroundColor;
  final Color gridColor;
  final Color axisColor;
  final Color labelColor;

  const GraphPainter({
    required this.xMin,
    required this.yMin,
    required this.xMax,
    required this.yMax,
    this.curves = const [],
    this.curveColors = const [],
    this.dashedCurves = const {},
    this.polarRegions = const [],
    this.showAxes = true,
    this.showGrid = true,
    this.characteristicPoints = const [],
    this.localAnalysis,
    this.localAnalysisColor = Colors.deepOrange,
    this.backgroundColor = Colors.white,
    this.gridColor = const Color(0x80CCCCCC),
    this.axisColor = Colors.black87,
    this.labelColor = Colors.grey,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackground(canvas, size);
    final (eYMin, eYMax) = _visibleYBounds(
      xMin,
      yMin,
      xMax,
      yMax,
      size.width,
      size.height,
    );
    if (showGrid) _drawGrid(canvas, size, eYMin, eYMax, showAxes: showAxes);
    if (showAxes) _drawAxes(canvas, size, eYMin, eYMax);
    _drawCurves(canvas, size, eYMin, eYMax);
    _drawCharacteristicPoints(canvas, size, eYMin, eYMax);
    _drawLocalAnalysis(canvas, size, eYMin, eYMax);
  }

  @override
  bool shouldRepaint(covariant GraphPainter oldDelegate) {
    return oldDelegate.xMin != xMin ||
        oldDelegate.yMin != yMin ||
        oldDelegate.xMax != xMax ||
        oldDelegate.yMax != yMax ||
        oldDelegate.curves != curves ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.axisColor != axisColor ||
        oldDelegate.labelColor != labelColor ||
        oldDelegate.curveColors != curveColors ||
        oldDelegate.dashedCurves != dashedCurves ||
        oldDelegate.polarRegions != polarRegions ||
        oldDelegate.showAxes != showAxes ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.characteristicPoints != characteristicPoints ||
        oldDelegate.localAnalysis != localAnalysis ||
        oldDelegate.localAnalysisColor != localAnalysisColor;
  }

  // ==================================================================
  // Coordinate conversion
  // ==================================================================

  double _mathToScreenX(double mathX, double width) {
    return (mathX - xMin) / (xMax - xMin) * width;
  }

  double _mathToScreenY(
    double mathY,
    double height,
    double eYMin,
    double eYMax,
  ) {
    return (1.0 - (mathY - eYMin) / (eYMax - eYMin)) * height;
  }

  Offset _mathToScreen(
    double mathX,
    double mathY,
    Size size,
    double eYMin,
    double eYMax,
  ) {
    return Offset(
      _mathToScreenX(mathX, size.width),
      _mathToScreenY(mathY, size.height, eYMin, eYMax),
    );
  }

  // ==================================================================
  // Background
  // ==================================================================

  void _drawBackground(Canvas canvas, Size size) {
    final paint = Paint()..color = backgroundColor;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint);
  }

  // ==================================================================
  // Adaptive grid
  // ==================================================================

  /// Calculate a "nice" grid spacing based on the viewport range.
  /// Returns values like 0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50...
  static double _niceStep(double range, int targetTicks) {
    if (range <= 0) return 1.0;
    final roughStep = range / targetTicks;
    if (!roughStep.isFinite) return double.maxFinite;
    if (roughStep <= 0) return double.minPositive;
    final magnitude = dart_math.pow(
      10,
      (dart_math.log(roughStep) / dart_math.ln10).floor(),
    );
    final residual = roughStep / magnitude;

    double niceStep;
    if (residual <= 1.5) {
      niceStep = 1;
    } else if (residual <= 3.5) {
      niceStep = 2;
    } else if (residual <= 7.5) {
      niceStep = 5;
    } else {
      niceStep = 10;
    }

    final step = niceStep * magnitude;
    return step > 0 && step.isFinite ? step : double.minPositive;
  }

  double _firstGridTick(double minimum, double step) {
    final quotient = minimum / step;
    if (!quotient.isFinite) return minimum;
    final tick = quotient.ceil() * step;
    return tick.isFinite ? tick : minimum;
  }

  void _drawGrid(
    Canvas canvas,
    Size size,
    double eYMin,
    double eYMax, {
    required bool showAxes,
  }) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.5;

    // Use the same step for both axes so they have the same number of cells.
    final step = _niceStep((xMax - xMin) / 2 + (eYMax - eYMin) / 2, 8);

    // Vertical grid lines (the axis replaces the zero line when shown).
    double gx = _firstGridTick(xMin, step);
    while (gx <= xMax) {
      if (!showAxes || gx.abs() > 1e-10) {
        final screenX = _mathToScreenX(gx, size.width);
        canvas.drawLine(
          Offset(screenX, 0),
          Offset(screenX, size.height),
          gridPaint,
        );
      }
      final next = gx + step;
      if (!next.isFinite || next <= gx) break;
      gx = next;
    }

    // Horizontal grid lines use effective y bounds for a 1:1 aspect ratio.
    double gy = _firstGridTick(eYMin, step);
    while (gy <= eYMax) {
      if (!showAxes || gy.abs() > 1e-10) {
        final screenY = _mathToScreenY(gy, size.height, eYMin, eYMax);
        canvas.drawLine(
          Offset(0, screenY),
          Offset(size.width, screenY),
          gridPaint,
        );
      }
      final next = gy + step;
      if (!next.isFinite || next <= gy) break;
      gy = next;
    }
  }

  // ==================================================================
  // Axes
  // ==================================================================

  void _drawAxes(Canvas canvas, Size size, double eYMin, double eYMax) {
    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final arrowPaint = Paint()
      ..color = axisColor
      ..style = PaintingStyle.fill;

    final labelTextStyle = TextStyle(
      color: labelColor,
      fontSize: 10,
      fontWeight: FontWeight.w400,
    );

    // X-axis (y = 0)
    if (eYMin <= 0 && eYMax >= 0) {
      final y0 = _mathToScreenY(0, size.height, eYMin, eYMax);
      canvas.drawLine(Offset(0, y0), Offset(size.width, y0), axisPaint);

      // X-axis arrow
      _drawArrow(
        canvas,
        Offset(size.width, y0),
        arrowPaint,
        direction: ArrowDirection.right,
      );

      // X-axis label
      final textPainter = TextPainter(
        text: TextSpan(text: 'x', style: labelTextStyle),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(size.width - textPainter.width - 4, y0 - 16),
      );
    }

    // Y-axis (x = 0)
    if (xMin <= 0 && xMax >= 0) {
      final x0 = _mathToScreenX(0, size.width);
      canvas.drawLine(Offset(x0, 0), Offset(x0, size.height), axisPaint);

      // Y-axis arrow
      _drawArrow(
        canvas,
        Offset(x0, 0),
        arrowPaint,
        direction: ArrowDirection.up,
      );

      // Y-axis label
      final textPainter = TextPainter(
        text: TextSpan(text: 'y', style: labelTextStyle),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      textPainter.paint(canvas, Offset(x0 + 6, 4));
    }

    // Tick labels
    _drawTickLabels(canvas, size, labelTextStyle, eYMin, eYMax);
  }

  void _drawTickLabels(
    Canvas canvas,
    Size size,
    TextStyle style,
    double eYMin,
    double eYMax,
  ) {
    // Use the same step for both axes so they have the same number of cells.
    final step = _niceStep((xMax - xMin) / 2 + (eYMax - eYMin) / 2, 8);

    // X-axis tick labels
    final xAxisVisible = eYMin <= 0 && eYMax >= 0;
    final y0 = xAxisVisible
        ? _mathToScreenY(0, size.height, eYMin, eYMax)
        : size.height - 3;

    final labelBounds = <Rect>[];
    final fallbackLabels = <(TextPainter, Offset)>[];
    void placeLabel(TextPainter painter, Offset offset, bool axisVisible) {
      if (axisVisible) {
        painter.paint(canvas, offset);
        labelBounds.add(offset & painter.size);
      } else if (painter.width <= size.width && painter.height <= size.height) {
        fallbackLabels.add((painter, offset));
      }
    }

    double tx = _firstGridTick(xMin, step);
    while (tx <= xMax) {
      if (tx.abs() > step * 1e-10) {
        final screenX = _mathToScreenX(tx, size.width);
        final label = _formatNumber(tx, step);
        final textPainter = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: TextDirection.ltr,
        );
        textPainter.layout();
        final offset = Offset(
          xAxisVisible
              ? screenX - textPainter.width / 2
              : (screenX - textPainter.width / 2).clamp(
                  0.0,
                  dart_math.max(0.0, size.width - textPainter.width),
                ),
          xAxisVisible
              ? y0 + 4
              : dart_math.max(0.0, size.height - textPainter.height - 8),
        );
        placeLabel(textPainter, offset, xAxisVisible);

        // Small tick mark
        if (xAxisVisible)
          canvas.drawLine(
            Offset(screenX, y0 - 3),
            Offset(screenX, y0 + 3),
            Paint()
              ..color = axisColor
              ..strokeWidth = 1,
          );
      }
      final next = tx + step;
      if (!next.isFinite || next <= tx) break;
      tx = next;
    }

    // Y-axis tick labels
    final yAxisVisible = xMin <= 0 && xMax >= 0;
    final x0 = yAxisVisible ? _mathToScreenX(0, size.width) : 3;

    double ty = _firstGridTick(eYMin, step);
    while (ty <= eYMax) {
      if (ty.abs() > step * 1e-10) {
        final screenY = _mathToScreenY(ty, size.height, eYMin, eYMax);
        final label = _formatNumber(ty, step);
        final textPainter = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: TextDirection.ltr,
        );
        textPainter.layout();
        final offset = Offset(
          yAxisVisible
              ? x0 - textPainter.width - 6
              : dart_math.min(
                  8.0,
                  dart_math.max(0.0, size.width - textPainter.width),
                ),
          yAxisVisible
              ? screenY - textPainter.height / 2
              : (screenY - textPainter.height / 2).clamp(
                  0.0,
                  dart_math.max(0.0, size.height - textPainter.height),
                ),
        );
        placeLabel(textPainter, offset, yAxisVisible);

        // Small tick mark
        if (yAxisVisible)
          canvas.drawLine(
            Offset(x0 - 3, screenY),
            Offset(x0 + 3, screenY),
            Paint()
              ..color = axisColor
              ..strokeWidth = 1,
          );
      }
      final next = ty + step;
      if (!next.isFinite || next <= ty) break;
      ty = next;
    }

    for (final (painter, offset) in fallbackLabels) {
      final bounds = offset & painter.size;
      if (!labelBounds.any((rect) => rect.overlaps(bounds))) {
        painter.paint(canvas, offset);
        labelBounds.add(bounds);
      }
    }

    // Origin label
    if (xMin <= 0 && xMax >= 0 && eYMin <= 0 && eYMax >= 0) {
      final x0v = _mathToScreenX(0, size.width);
      final y0v = _mathToScreenY(0, size.height, eYMin, eYMax);
      final textPainter = TextPainter(
        text: TextSpan(text: '0', style: style),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      final offset = Offset(
        (x0v + 4).clamp(
          0.0,
          dart_math.max(0.0, size.width - textPainter.width),
        ),
        (y0v + 4).clamp(
          0.0,
          dart_math.max(0.0, size.height - textPainter.height),
        ),
      );
      textPainter.paint(canvas, offset);
    }
  }

  // ==================================================================
  // Arrow helper
  // ==================================================================

  void _drawArrow(
    Canvas canvas,
    Offset tip,
    Paint paint, {
    required ArrowDirection direction,
  }) {
    final arrowSize = 8.0;
    final path = Path();

    if (direction == ArrowDirection.right) {
      path.moveTo(tip.dx, tip.dy);
      path.lineTo(tip.dx - arrowSize, tip.dy - arrowSize / 2);
      path.lineTo(tip.dx - arrowSize, tip.dy + arrowSize / 2);
    } else {
      path.moveTo(tip.dx, tip.dy);
      path.lineTo(tip.dx - arrowSize / 2, tip.dy + arrowSize);
      path.lineTo(tip.dx + arrowSize / 2, tip.dy + arrowSize);
    }

    path.close();
    canvas.drawPath(path, paint);
  }

  // ==================================================================
  // Curves
  // ==================================================================

  void _drawLocalAnalysis(
    Canvas canvas,
    Size size,
    double effectiveYMin,
    double effectiveYMax,
  ) {
    final analysis = localAnalysis;
    final y = analysis?.y;
    if (analysis == null || y == null || !analysis.x.isFinite || !y.isFinite) {
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final linePaint = Paint()
      ..color = localAnalysisColor.withValues(alpha: 0.8)
      ..strokeWidth = 1.8;
    final point = _mathToScreen(
      analysis.x,
      y,
      size,
      effectiveYMin,
      effectiveYMax,
    );
    final vertical =
        analysis.status == LocalDerivativeStatus.possibleVerticalTangent;
    if (analysis.hasFiniteTangent) {
      final slope = analysis.derivative!;
      _drawLineInViewport(
        canvas,
        size,
        effectiveYMin,
        effectiveYMax,
        slope: slope,
        intercept: y - slope * analysis.x,
        paint: linePaint,
      );
      if (slope.abs() <= 1e-10) {
        _drawLineInViewport(
          canvas,
          size,
          effectiveYMin,
          effectiveYMax,
          verticalX: analysis.x,
          paint: linePaint..color = localAnalysisColor.withValues(alpha: 0.52),
        );
      } else {
        final normalSlope = -1 / slope;
        _drawLineInViewport(
          canvas,
          size,
          effectiveYMin,
          effectiveYMax,
          slope: normalSlope,
          intercept: y - normalSlope * analysis.x,
          paint: linePaint..color = localAnalysisColor.withValues(alpha: 0.52),
        );
      }
    } else if (vertical) {
      _drawLineInViewport(
        canvas,
        size,
        effectiveYMin,
        effectiveYMax,
        verticalX: analysis.x,
        paint: linePaint,
      );
      _drawLineInViewport(
        canvas,
        size,
        effectiveYMin,
        effectiveYMax,
        slope: 0,
        intercept: y,
        paint: linePaint..color = localAnalysisColor.withValues(alpha: 0.52),
      );
    }
    canvas.drawCircle(point, 6, Paint()..color = backgroundColor);
    canvas.drawCircle(point, 4, Paint()..color = localAnalysisColor);
    canvas.restore();
  }

  void _drawLineInViewport(
    Canvas canvas,
    Size size,
    double effectiveYMin,
    double effectiveYMax, {
    double? slope,
    double? intercept,
    double? verticalX,
    required Paint paint,
  }) {
    final candidates = <(double, double)>[];
    if (verticalX != null) {
      if (verticalX >= xMin && verticalX <= xMax) {
        candidates
          ..add((verticalX, effectiveYMin))
          ..add((verticalX, effectiveYMax));
      }
    } else if (slope != null &&
        intercept != null &&
        slope.isFinite &&
        intercept.isFinite) {
      void add(double x, double y) {
        if (x.isFinite &&
            y.isFinite &&
            x >= xMin &&
            x <= xMax &&
            y >= effectiveYMin &&
            y <= effectiveYMax) {
          candidates.add((x, y));
        }
      }

      if (slope.abs() > 1e-15) {
        add((effectiveYMin - intercept) / slope, effectiveYMin);
        add((effectiveYMax - intercept) / slope, effectiveYMax);
      }
      add(xMin, slope * xMin + intercept);
      add(xMax, slope * xMax + intercept);
    }
    if (candidates.length < 2) return;
    final first = candidates.first;
    var second = candidates[1];
    var farthest = -1.0;
    for (final candidate in candidates.skip(1)) {
      final distance =
          dart_math.pow(candidate.$1 - first.$1, 2) +
          dart_math.pow(candidate.$2 - first.$2, 2);
      if (distance > farthest) {
        farthest = distance.toDouble();
        second = candidate;
      }
    }
    canvas.drawLine(
      _mathToScreen(first.$1, first.$2, size, effectiveYMin, effectiveYMax),
      _mathToScreen(second.$1, second.$2, size, effectiveYMin, effectiveYMax),
      paint,
    );
  }

  void _drawCharacteristicPoints(
    Canvas canvas,
    Size size,
    double eYMin,
    double eYMax,
  ) {
    for (final point in characteristicPoints) {
      final screen = _mathToScreen(point.$1, point.$2, size, eYMin, eYMax);
      if (screen.dx < 0 ||
          screen.dx > size.width ||
          screen.dy < 0 ||
          screen.dy > size.height)
        continue;
      canvas.drawCircle(screen, 4, Paint()..color = point.$3);
      canvas.drawCircle(
        screen,
        4,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25,
      );
    }
  }

  void _drawCurves(Canvas canvas, Size size, double eYMin, double eYMax) {
    // Clip to canvas bounds so lines at the very edge are cleanly clipped
    // rather than drawing beyond the visible area.
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height));

    final endpoints = <(Offset, Color, bool)>[];
    final radialEdges = <List<Map<String, double>>>{};
    for (final (runs, color, op) in polarRegions) {
      radialEdges.addAll(runs);
      final exterior = op == '>' || op == '≥';
      // All sectors wind in the same direction. Nonzero winding unions
      // repetitions and overlapping turns without stacking opacity.
      final area = Path();
      final origin = _mathToScreen(0, 0, size, eYMin, eYMax);
      // All rays share the origin. A zero-area singleton (r ≤ 0) or
      // puncture (r > 0) cannot be represented by a filled path alone.
      final bounds = runs
          .expand((run) => run)
          .where((p) => p['endpoint'] != 0)
          .map((p) => p['r']!);
      if (bounds.contains(0) &&
          (Offset.zero & size).inflate(4.5).contains(origin)) {
        if (op == '≤' && !bounds.any((r) => r > 0))
          endpoints.add((origin, color, true));
        if (op == '>' && !bounds.any((r) => r < 0))
          endpoints.add((origin, color, false));
      }
      final far = 2 * (origin.distance + size.longestSide * 2);
      final scale = size.width / (xMax - xMin);
      Offset ray(Map<String, double> point, {bool outer = false}) {
        final angle = point['theta']!;
        final length = outer ? far : (point['r']! * scale).clamp(0.0, far);
        return origin + Offset.fromDirection(-angle, length);
      }

      for (final run in runs) {
        if (run.length < 2) continue;
        area.addPolygon([
          for (final point in run) ray(point, outer: exterior),
          if (exterior)
            for (final point in run.reversed) ray(point)
          else
            origin,
        ], true);
      }
      canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.2));
      if (runs.isEmpty) continue;
      final first = runs.first.first, last = runs.last.last;
      final span = last['theta']! - first['theta']!;
      // Clip strokes against the union so a later turn can cover both
      // an earlier boundary and part of the angular cut of a spiral.
      // A layer avoids quadratic path intersection work for coincident turns.
      canvas.saveLayer(Offset.zero & size, Paint());
      final edge = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3;
      final strict = op == '<' || op == '>';
      for (final run in runs) {
        if (run.length < 2) continue;
        final boundary = [for (final p in run) ray(p)];
        if (strict) {
          // regionDashes sizes its budget from the path length. Give each
          // revolution its own budget so repeated turns retain the same pitch.
          var start = 0;
          for (var i = 1; i < run.length; i++) {
            if (i == run.length - 1 ||
                run[i]['theta']! - run[start]['theta']! >= 2 * dart_math.pi) {
              canvas.drawPath(
                regionDashes(boundary.sublist(start, i + 1), size),
                edge,
              );
              start = i;
            }
          }
        } else {
          canvas.drawPath(Path()..addPolygon(boundary, false), edge);
        }
      }
      // Each finite run contributes two sampled rays. Do not bridge
      // uncertain intervals between runs or extend either limit into a gap.
      final uncertainEdge = Paint()
        ..color = color.withValues(alpha: 0.35)
        ..strokeWidth = 2;
      void cut(Map<String, double> end) {
        final a = ray(end), b = exterior ? ray(end, outer: true) : origin;
        if (a == b) return;
        if (!end.containsKey('endpoint')) {
          // Finite sampling alone cannot certify which side owns a jump.
          canvas.drawLine(a, b, uncertainEdge);
        } else if (end['endpoint'] == 0) {
          canvas.drawPath(regionDashes([a, b], size), edge);
        } else {
          canvas.drawLine(a, b, edge);
        }
      }

      for (final run in runs) {
        cut(run.first);
        if (run.length > 1) {
          cut(run.last);
        } else {
          final p = run.single;
          final r = p['r']!;
          if (r <= 0 || p['endpoint'] != 1) continue;
          final center = ray(p);
          if (!(Offset.zero & size).inflate(4.5).contains(center)) continue;
          // An isolated included angle has no adjoining boundary stroke
          // to convey whether the radial limit itself belongs to the ray.
          final bound = _coveredRadius(runs, p['theta']!, exterior);
          if (exterior ? r <= bound : r >= bound)
            endpoints.add((center, color, !strict));
        }
      }
      canvas.drawPath(area, Paint()..blendMode = BlendMode.dstOut);
      canvas.restore();
      // A missing or isolated sample can leave a subpixel slit. Restore
      // only the common radial extent left uncovered by other visits.
      void restoreSlit(
        Map<String, double> left,
        Map<String, double> right,
        double angle,
        double width,
        bool known,
      ) {
        final point = {'theta': angle};
        final radius = exterior
            ? dart_math.max(left['r']!, right['r']!)
            : dart_math.min(left['r']!, right['r']!);
        final limit = ray({...point, 'r': radius});
        if (width * (exterior ? far : (limit - origin).distance) > 1) return;
        final covered = _coveredRadius(runs, point['theta']!, exterior);
        if (exterior ? radius >= covered : radius <= covered) return;
        final reach = ray({...point, 'r': covered});
        if (known) {
          canvas.drawPath(regionDashes([limit, reach], size), edge);
        } else {
          canvas.drawLine(limit, reach, uncertainEdge);
        }
      }

      for (var i = 1; i < runs.length; i++) {
        if (runs[i - 1].length < 2) continue;
        final isolated = runs[i].length == 1;
        final next = isolated ? i + 1 : i;
        if (next >= runs.length || runs[next].length < 2) continue;
        final left = runs[i - 1].last, right = runs[next].first;
        final angle = isolated
            ? runs[i].single['theta']!
            : (left['theta']! + right['theta']!) / 2;
        restoreSlit(
          left,
          right,
          angle,
          right['theta']! - left['theta']!,
          isolated,
        );
      }
      // Across a whole turn, the first and last continuous runs are also
      // neighbors. Isolated endpoint values contribute to coverage, not
      // to the limiting radii on either side of the seam.
      const turn = 2 * dart_math.pi;
      final turns = (span / turn).round();
      final continuous = runs.where((line) => line.length > 1);
      if (turns > 0 && continuous.isNotEmpty) {
        final left = continuous.last.last, right = continuous.first.first;
        final gap = turns * turn + right['theta']! - left['theta']!;
        final known =
            first.containsKey('endpoint') && last.containsKey('endpoint');
        if (gap >= -1e-10 && (!known || (span - turns * turn).abs() < 1e-10)) {
          restoreSlit(
            left,
            right,
            known ? first['theta']! : right['theta']! - gap / 2,
            gap.abs(),
            known,
          );
        }
      }
    }

    for (int c = 0; c < curves.length; c++) {
      final points = curves[c];
      if (points.isEmpty ||
          (points.length < 2 && !points.first.containsKey('endpoint')))
        continue;

      final color = c < curveColors.length ? curveColors[c] : Colors.blue;

      final curvePaint = Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      if (points.first.containsKey('t')) {
        if (radialEdges.contains(points)) continue;
        _drawParametricCurve(canvas, size, eYMin, eYMax, points, curvePaint);
        for (final point in [
          points.first,
          if (points.length > 1) points.last,
        ]) {
          if (!point.containsKey('endpoint')) continue;
          final center = _mathToScreen(
            point['x']!,
            point['y']!,
            size,
            eYMin,
            eYMax,
          );
          if ((Offset.zero & size).inflate(4.5).contains(center)) {
            endpoints.add((
              center,
              color,
              point['endpoint'] == 1 || point['revisited'] == 1,
            ));
          }
        }
        continue;
      }
      final path = Path();
      final dashPoints = dashedCurves.contains(points) ? <Offset?>[] : null;
      bool inSegment = false;
      bool pathHasContent = false;

      for (int i = 0; i < points.length; i++) {
        final x = points[i]['x']!;
        final y = points[i]['y']!;
        final screenPos = _mathToScreen(x, y, size, eYMin, eYMax);

        // Clamp coordinates to a generous bound to keep the segment
        // continuous for points near the canvas edge. Only break the
        // segment for truly invalid coordinates (NaN or Infinity).
        if (screenPos.dx.isFinite && screenPos.dy.isFinite) {
          final clampedX = screenPos.dx.clamp(-10000.0, size.width + 10000.0);
          final clampedY = screenPos.dy.clamp(-10000.0, size.height + 10000.0);

          if (dashPoints != null) {
            dashPoints.add(Offset(clampedX, clampedY));
            continue;
          }
          if (!inSegment) {
            path.moveTo(clampedX, clampedY);
            inSegment = true;
            pathHasContent = true;
          } else {
            path.lineTo(clampedX, clampedY);
          }
        } else {
          dashPoints?.add(null);
          inSegment = false;
        }
      }

      if (dashPoints != null) {
        final strokes = regionDashes(dashPoints, size);
        canvas.drawPath(strokes, curvePaint..strokeCap = StrokeCap.butt);
      } else if (pathHasContent) {
        canvas.drawPath(path, curvePaint);
      }
    }

    // Include coincident closed ends even when the curve has multiple runs.
    for (final closed in [false, true]) {
      for (final (center, color, included) in endpoints) {
        if (included != closed) continue;
        canvas.drawCircle(center, 4.5, Paint()..color = color);
        if (!closed)
          canvas.drawCircle(center, 2.5, Paint()..color = backgroundColor);
      }
    }
    canvas.restore();
  }

  // ==================================================================
  // Clip both coordinates with the same segment parameter. Independent
  // clamping could turn a remote, steep segment into a visible diagonal.
  (Offset, Offset)? _clipEdge(Offset a, Offset b, Rect rect) {
    final delta = b - a;
    if (!a.isFinite || !delta.isFinite) return null;
    var start = 0.0, end = 1.0;
    bool restrict(double origin, double step, double lo, double hi) {
      if (step == 0) return origin >= lo && origin <= hi;
      final u = (lo - origin) / step, v = (hi - origin) / step;
      start = dart_math.max(start, dart_math.min(u, v));
      end = dart_math.min(end, dart_math.max(u, v));
      return start < end;
    }

    if (!restrict(a.dx, delta.dx, rect.left, rect.right) ||
        !restrict(a.dy, delta.dy, rect.top, rect.bottom))
      return null;
    return (a + delta * start, a + delta * end);
  }

  void _drawParametricCurve(
    Canvas canvas,
    Size size,
    double y0,
    double y1,
    List<Map<String, double>> points,
    Paint stroke,
  ) {
    Offset screen(Map<String, double> point) =>
        _mathToScreen(point['x']!, point['y']!, size, y0, y1);
    final paint = Paint()..color = stroke.color;
    final rect = Offset.zero & size;
    var previous = screen(points.first);
    var untilArrow = 32.0;
    for (final point in points.skip(1)) {
      final next = screen(point);
      final edge = _clipEdge(previous, next, rect.inflate(2));
      previous = next;
      if (edge == null) continue;
      final (from, to) = edge;
      canvas.drawLine(from, to, stroke);
      final delta = to - from;
      final distance = delta.distance;
      if (!distance.isFinite || distance == 0) continue;
      final direction = delta / distance;
      while (untilArrow <= distance) {
        final tip = from + direction * untilArrow;
        final base = tip - direction * 10;
        final wing = Offset(-direction.dy, direction.dx) * 5;
        canvas.drawPath(
          Path()..addPolygon([tip, base + wing, base - wing], true),
          paint,
        );
        untilArrow += 142;
      }
      untilArrow -= distance;
    }
  }

  // ==================================================================
  // Number formatting
  // ==================================================================

  static String _formatNumber(double value, double step) {
    if (value == 0) return '0';
    if (value == value.roundToDouble()) {
      return value.toStringAsFixed(0);
    }

    final decimalPlaces = (-dart_math.log(step) / dart_math.ln10).ceil();
    if (decimalPlaces > 20) {
      final significantDigits =
          ((dart_math.log(value.abs()) - dart_math.log(step)) / dart_math.ln10)
              .ceil()
              .clamp(1, 20) +
          1;
      final preciseLabel = value.toStringAsPrecision(significantDigits);
      final exponentIndex = preciseLabel.indexOf('e');
      final mantissa = exponentIndex < 0
          ? preciseLabel
          : preciseLabel.substring(0, exponentIndex);
      final conciseMantissa = mantissa.contains('.')
          ? mantissa
                .replaceFirst(RegExp(r'0+$'), '')
                .replaceFirst(RegExp(r'\.$'), '')
          : mantissa;
      return exponentIndex < 0
          ? conciseMantissa
          : '$conciseMantissa${preciseLabel.substring(exponentIndex)}';
    }

    final label = value.toStringAsFixed(decimalPlaces);
    if (!label.contains('.')) return label;
    return label
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}
