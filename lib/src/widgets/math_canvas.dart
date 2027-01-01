import 'dart:async';
import 'dart:convert';
import 'dart:math' as dart_math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

import '../models/math_expression.dart' show MathExpression, MathExpressionType;
import '../models/math_expression_parser.dart' show MathExpressionParser;
import '../models/formula_entry.dart';
import '../models/math_2d_advanced.dart';
import '../models/math_2d_construction.dart';
import '../models/math_2d_tool.dart';
import '../models/math_2d_media.dart';
import '../models/math_parameter.dart';
import '../models/math_document_content.dart';
import '../models/math_local_analysis.dart'
    show LocalDerivativeResult, LocalDerivativeStatus;
import 'math_ui_tokens.dart';
import 'plot_tools.dart';
import 'math_canvas_controller.dart';

part 'math_canvas_media.dart';
part 'math_canvas_advanced.dart';

class _CanvasScaleGestureRecognizer extends ScaleGestureRecognizer {
  // Flutter's scale recognizer bypasses supportedDevices for native pan/zoom.
  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) =>
      (supportedDevices?.contains(event.kind) ?? true) &&
      super.isPointerPanZoomAllowed(event);
}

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

  /// Document-backed 2D construction records drawn above plotted formulae.
  final List<MathSceneRecord> constructionRecords;

  /// Active construction tool. Null leaves the canvas in normal navigation.
  final Math2DToolId? constructionTool;

  /// Side count used by the regular polygon tool.
  final int polygonSides;

  /// Called after a completed construction gesture.
  final ValueChanged<MathSceneRecord>? onConstructionCreated;

  /// Commits a multi-record gesture as one undoable transaction.
  final ValueChanged<List<MathSceneRecord>>? onConstructionCommitted;

  /// Updates a persistent construction record after an edit gesture.
  final ValueChanged<MathSceneRecord>? onConstructionUpdated;

  /// Deletes an object and its dependent construction records.
  final ValueChanged<String>? onConstructionDeleted;

  /// Lets an embedding workspace exit the selected tool from its step prompt.
  final VoidCallback? onConstructionCancelled;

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
    this.constructionRecords = const [],
    this.constructionTool,
    this.polygonSides = 6,
    this.onConstructionCreated,
    this.onConstructionCommitted,
    this.onConstructionUpdated,
    this.onConstructionDeleted,
    this.onConstructionCancelled,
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
  final (double, double, double, double, double, double, double) samplingBounds;
  final bool parameterDragPreview;
  const _FormulaCurve({
    required this.formula,
    required this.polylines,
    required this.samplingBounds,
    this.parameterDragPreview = false,
  });
}

class _GraphPoint {
  final double x, y;
  final Color color;
  final String kind;
  const _GraphPoint(this.x, this.y, this.color, this.kind);
}

/// The state class for [MathCanvas], exposing methods that can be
/// called from the parent widget to control the canvas.
class MathCanvasState extends State<MathCanvas> {
  MathCanvasController? _boundController;
  bool _controllerInitialError = false;
  bool _initialSetupCompleted = false;
  String? _initialExpression;
  int _formulaStateVersion = 0;
  int _curveSamplingCountForTesting = 0;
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
  static const _categories = ['极值点', 'X轴交点', 'Y轴交点', '图像交点'];
  final _enabledCategories = <String>{};
  final _categoryOverrides = <(String, String), bool>{};
  List<_GraphPoint> _characteristicPoints = [];

  // Gesture state
  Offset? _lastFocalPoint;
  bool _gestureViewportPending = false;
  double? _lastScale;
  bool _isReady = false;
  final List<MathSceneRecord> _constructionPoints = [];
  MathSceneRecord? _dragPreview;
  MathSceneRecord? _dragStartRecord;
  List<MathSceneRecord> _dragBatchPreview = const [];
  MathSceneRecord? _styleSource;
  String? _selectedConstructionId;
  int? _constructionPointer;
  final Set<int> _activeConstructionPointers = {};
  bool _suppressConstructionUntilPointersUp = false;
  int _constructionId = 0;
  final _mediaKey = GlobalKey<_MediaLayerState>();
  String? _advancedError;
  int _advancedRevision = 0;

  void _updateAdvanced(VoidCallback update) => setState(update);

  void cancelConstruction() {
    _mediaKey.currentState?.cancel();
    if (!mounted) return;
    setState(() {
      _constructionPoints.clear();
      _advancedRevision++;
      _advancedError = null;
      _styleSource = null;
      _selectedConstructionId = null;
      _constructionPointer = null;
      _activeConstructionPointers.clear();
      _suppressConstructionUntilPointersUp = false;
      _dragStartRecord = null;
      _dragPreview = null;
      _dragBatchPreview = const [];
    });
  }

  void _handleConstructionTap(Offset position) {
    final tool = widget.constructionTool;
    if (tool == null ||
        (widget.onConstructionCreated == null &&
            widget.onConstructionCommitted == null &&
            widget.onConstructionUpdated == null &&
            widget.onConstructionDeleted == null)) {
      _inspectCharacteristicPoint(position);
      return;
    }
    final (effectiveYMin, effectiveYMax) = _effectiveYBounds();
    final viewport = Math2DViewport(
      _xMin,
      effectiveYMin,
      _xMax,
      effectiveYMax,
      _canvasWidth,
      _canvasHeight,
    );
    final hit = Math2DConstruction.nearestPoint(
      Math2DPoint(position.dx, position.dy),
      [...widget.constructionRecords, ..._constructionPoints],
      viewport,
      includeHidden: tool == Math2DToolId.toggleObject,
    );
    if (AdvancedScene.supports(tool)) {
      _advancedTap(tool, viewport, Math2DPoint(position.dx, position.dy), hit);
      return;
    }
    final hitPath = Math2DConstruction.nearestPath(
      Math2DPoint(position.dx, position.dy),
      widget.constructionRecords,
      viewport,
      includeHidden: tool == Math2DToolId.toggleObject,
    );
    final objectHit =
        hitPath ??
        _advancedHit(
          viewport,
          Math2DPoint(position.dx, position.dy),
          includeHidden: tool == Math2DToolId.toggleObject,
        );
    if (tool == Math2DToolId.pointOnObject && hitPath != null) {
      final point = Math2DConstruction.constrainToPath(
        'p06-on-${DateTime.now().microsecondsSinceEpoch}-${_constructionId++}',
        viewport.toMath(Math2DPoint(position.dx, position.dy)),
        hitPath,
        widget.constructionRecords,
      );
      widget.onConstructionCommitted?.call([point]);
      return;
    }
    if (tool == Math2DToolId.selectObject &&
        (hit != null || objectHit != null)) {
      setState(() => _selectedConstructionId = hit?.id ?? objectHit!.id);
      return;
    }
    if (tool == Math2DToolId.attachDetachPoint && hit != null) {
      final rigidVertex =
          hit.payload['constraint'] != 'path' &&
          widget.constructionRecords.any(
            (record) =>
                record.kind == 'polygon' &&
                record.payload['rigid'] == true &&
                record.dependencyIds.contains(hit.id),
          );
      final canAttach =
          hitPath != null &&
          hit.dependencyIds.isEmpty &&
          hit.payload['rule'] == null &&
          !rigidVertex &&
          !Math2DConstruction.dependsOn(
            hitPath,
            hit.id,
            widget.constructionRecords,
          );
      final constrained = hit.payload['constraint'] == 'path' || !canAttach
          ? null
          : Math2DConstruction.constrainToPath(
              hit.id,
              Math2DConstruction.resolvePoint(hit, widget.constructionRecords),
              hitPath,
              widget.constructionRecords,
            );
      final updated = hit.payload['constraint'] == 'path'
          ? Math2DConstruction.detachPoint(hit, widget.constructionRecords)
          : constrained?.copyWith(
              style: hit.style,
              visible: hit.visible,
              label: hit.label,
              payload: {...hit.payload, ...constrained.payload},
            );
      if (updated != null) widget.onConstructionUpdated?.call(updated);
      return;
    }
    if (tool == Math2DToolId.deleteObject &&
        (hit != null || objectHit != null)) {
      widget.onConstructionDeleted?.call(hit?.id ?? objectHit!.id);
      return;
    }
    final selected = hit ?? objectHit;
    if (tool == Math2DToolId.toggleObject && selected != null) {
      widget.onConstructionUpdated?.call(
        selected.copyWith(visible: !selected.visible),
      );
      return;
    }
    if (tool == Math2DToolId.toggleLabels && selected != null) {
      widget.onConstructionUpdated?.call(
        selected.copyWith(
          payload: {
            ...selected.payload,
            'showLabel': selected.payload['showLabel'] == false,
          },
        ),
      );
      return;
    }
    if (tool == Math2DToolId.copyStyle && selected != null) {
      if (_styleSource == null) {
        setState(() => _styleSource = selected);
      } else {
        widget.onConstructionUpdated?.call(
          MathSceneRecord(
            id: selected.id,
            kind: selected.kind,
            dependencyIds: selected.dependencyIds,
            parameters: selected.parameters,
            style: _styleSource!.style,
            visible: selected.visible,
            label: selected.label,
            payload: selected.payload,
          ),
        );
        setState(() => _styleSource = null);
      }
      return;
    }
    if ({Math2DToolId.polyline, Math2DToolId.list}.contains(tool) &&
        _constructionPoints.length >= 2) {
      final first = _constructionPoints.first;
      final location = Math2DConstruction.resolvePoint(first, [
        ...widget.constructionRecords,
        ..._constructionPoints,
      ]);
      final at = viewport.toCanvas(location);
      if ((Offset(at.x, at.y) - position).distance <= 12) {
        _finishConstruction(tool);
        return;
      }
    }
    if (const {
          Math2DToolId.polygon,
          Math2DToolId.regularPolygon,
          Math2DToolId.vectorPolygon,
          Math2DToolId.rigidPolygon,
        }.contains(tool) &&
        _constructionPoints.length >= 3) {
      final first = _constructionPoints.first;
      final location = Math2DConstruction.resolvePoint(first, [
        ...widget.constructionRecords,
        ..._constructionPoints,
      ]);
      final at = viewport.toCanvas(location);
      if ((Offset(at.x, at.y) - position).distance <= 12) {
        _finishConstruction(tool);
        return;
      }
    }
    if ((tool == Math2DToolId.perpendicularLine ||
            tool == Math2DToolId.parallelLine) &&
        _constructionPoints.length == 1 &&
        hitPath?.kind == 'path' &&
        const {
          Math2DToolId.segment,
          Math2DToolId.line,
          Math2DToolId.ray,
          Math2DToolId.vector,
          Math2DToolId.fixedLengthSegment,
          Math2DToolId.equalVector,
        }.map((toolId) => toolId.name).contains(hitPath!.payload['tool']) &&
        hitPath.dependencyIds.length >= 2) {
      final byId = {
        for (final record in widget.constructionRecords) record.id: record,
      };
      final first = byId[hitPath.dependencyIds[0]];
      final second = byId[hitPath.dependencyIds[1]];
      if (first != null && second != null) {
        setState(() => _constructionPoints.addAll([first, second]));
        _finishConstruction(tool);
      }
      return;
    }
    if ((tool == Math2DToolId.perpendicularLine ||
            tool == Math2DToolId.parallelLine) &&
        _constructionPoints.isNotEmpty)
      return;
    final point =
        hit ??
        Math2DConstruction.point(
          'p06-p-${DateTime.now().microsecondsSinceEpoch}-${_constructionId++}',
          viewport.toMath(Math2DPoint(position.dx, position.dy)),
        );
    if (tool == Math2DToolId.complexPoint) {
      if (hit == null) {
        widget.onConstructionCommitted?.call([
          Math2DConstruction.complexPoint(
            'p06-complex-${DateTime.now().microsecondsSinceEpoch}-${_constructionId++}',
            viewport.toMath(Math2DPoint(position.dx, position.dy)),
          ),
        ]);
      }
      return;
    }
    if (tool == Math2DToolId.point) {
      if (hit == null) {
        if (widget.onConstructionCommitted != null) {
          widget.onConstructionCommitted!([point]);
        } else {
          widget.onConstructionCreated?.call(point);
        }
      }
      return;
    }
    const derivedPointTools = {
      Math2DToolId.midpoint,
      Math2DToolId.perpendicularLine,
      Math2DToolId.perpendicularBisector,
      Math2DToolId.parallelLine,
      Math2DToolId.angleBisector,
      Math2DToolId.fixedLengthSegment,
      Math2DToolId.equalVector,
    };
    if (tool == Math2DToolId.list) {
      if (_constructionPoints.length >= 2 &&
          hit?.id == _constructionPoints.first.id) {
        _finishConstruction(tool);
        return;
      }
      if (_constructionPoints.any((candidate) => candidate.id == point.id))
        return;
      if (_constructionPoints.length >= 128) {
        widget.onError?.call('A point list supports at most 128 points.');
        setState(_constructionPoints.clear);
        return;
      }
      setState(() => _constructionPoints.add(point));
      return;
    }
    if (derivedPointTools.contains(tool)) {
      if (_constructionPoints.any((candidate) => candidate.id == point.id))
        return;
      final required = switch (tool) {
        Math2DToolId.midpoint ||
        Math2DToolId.perpendicularBisector ||
        Math2DToolId.fixedLengthSegment => 2,
        _ => 3,
      };
      setState(() => _constructionPoints.add(point));
      if (_constructionPoints.length == required) _finishConstruction(tool);
      return;
    }
    const paths = {
      Math2DToolId.segment,
      Math2DToolId.line,
      Math2DToolId.ray,
      Math2DToolId.vector,
      Math2DToolId.fixedLengthSegment,
      Math2DToolId.equalVector,
    };
    const polygons = {
      Math2DToolId.polygon,
      Math2DToolId.regularPolygon,
      Math2DToolId.vectorPolygon,
      Math2DToolId.rigidPolygon,
    };
    if (!paths.contains(tool) &&
        !polygons.contains(tool) &&
        tool != Math2DToolId.polyline)
      return;
    if (_constructionPoints.any((candidate) => candidate.id == point.id))
      return;
    if ((polygons.contains(tool) || tool == Math2DToolId.polyline) &&
        _constructionPoints.length >= 128) {
      widget.onError?.call('A path supports at most 128 vertices.');
      setState(_constructionPoints.clear);
      return;
    }
    setState(() => _constructionPoints.add(point));
    if (paths.contains(tool) && _constructionPoints.length == 2)
      _finishConstruction(tool);
    if (tool == Math2DToolId.regularPolygon && _constructionPoints.length == 2)
      _finishConstruction(tool);
  }

  void _finishConstruction(Math2DToolId tool) {
    if (_constructionPoints.length >= 2 &&
        (widget.onConstructionCreated != null ||
            widget.onConstructionCommitted != null)) {
      final points = <MathSceneRecord>[];
      final additions = <MathSceneRecord>[];
      for (final point in _constructionPoints) {
        if (!widget.constructionRecords.any(
          (record) => record.id == point.id,
        )) {
          additions.add(point);
        }
        points.add(point);
      }
      final id =
          'p06-${tool.name}-${DateTime.now().microsecondsSinceEpoch}-${_constructionId++}';
      try {
        if (tool == Math2DToolId.regularPolygon && points.length == 2) {
          additions.addAll(
            Math2DConstruction.regularPolygon(
              id: id,
              first: points.first,
              second: points.last,
              sides: widget.polygonSides,
              records: widget.constructionRecords,
            ),
          );
        } else if ((tool == Math2DToolId.rigidPolygon ||
                tool == Math2DToolId.vectorPolygon) &&
            points.any((point) => point.dependencyIds.isNotEmpty)) {
          throw ArgumentError(
            'Rigid and vector polygons require independent vertices.',
          );
        } else if (tool == Math2DToolId.midpoint) {
          additions.add(Math2DConstruction.midpoint(id, points[0], points[1]));
        } else if (tool == Math2DToolId.list) {
          additions.add(Math2DConstruction.pointList(id, points));
        } else if (tool == Math2DToolId.fixedLengthSegment) {
          additions.addAll(
            Math2DConstruction.fixedLengthSegment(
              id,
              points[0],
              points[1],
              records: widget.constructionRecords,
            ),
          );
        } else if (tool == Math2DToolId.equalVector) {
          additions.addAll(
            Math2DConstruction.equalVector(
              id,
              points[0],
              points[1],
              points[2],
              records: widget.constructionRecords,
            ),
          );
        } else if (const {
          Math2DToolId.perpendicularLine,
          Math2DToolId.perpendicularBisector,
          Math2DToolId.parallelLine,
          Math2DToolId.angleBisector,
        }.contains(tool)) {
          additions.addAll(
            Math2DConstruction.constructionLine(
              id: id,
              tool: tool,
              inputs: points,
              records: widget.constructionRecords,
            ),
          );
        } else {
          additions.add(
            Math2DConstruction.path(id: id, tool: tool, points: points),
          );
        }
      } on ArgumentError catch (error) {
        widget.onError?.call(
          error.message?.toString() ?? 'Invalid construction.',
        );
        setState(_constructionPoints.clear);
        return;
      } on FormatException catch (error) {
        widget.onError?.call(error.message);
        setState(_constructionPoints.clear);
        return;
      }
      if (widget.onConstructionCommitted != null) {
        widget.onConstructionCommitted!(List.unmodifiable(additions));
      } else {
        for (final record in additions) {
          widget.onConstructionCreated!(record);
        }
      }
    }
    setState(_constructionPoints.clear);
  }

  bool get showAxes => _showAxes;
  bool get showGrid => _showGrid;
  bool get showZeros => _categoryAggregate('X轴交点') == true;
  bool get showExtrema => _categoryAggregate('极值点') == true;

  void setDisplaySettings({
    required bool showAxes,
    required bool showGrid,
    required bool showZeros,
    required bool showExtrema,
  }) {
    setState(() {
      _showAxes = showAxes;
      _showGrid = showGrid;
      _setCategoryForAll('X轴交点', showZeros);
      _setCategoryForAll('极值点', showExtrema);
      _characteristicPoints = _findCharacteristicPoints();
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
          _formulaCurves.add(_sampledFormulaCurve(formula));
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
    if (oldWidget.constructionTool != widget.constructionTool) {
      _constructionPoints.clear();
      _advancedRevision++;
      _advancedError = null;
      _styleSource = null;
      _selectedConstructionId = null;
      _constructionPointer = null;
      _activeConstructionPointers.clear();
      _suppressConstructionUntilPointersUp = false;
      _dragStartRecord = null;
      _dragPreview = null;
      _dragBatchPreview = const [];
    }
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
    if (oldWidget.constructionTool == widget.constructionTool &&
        _constructionPoints.isNotEmpty) {
      final oldIds = oldWidget.constructionRecords
          .map((record) => record.id)
          .toSet();
      final current = {
        for (final record in widget.constructionRecords) record.id: record,
      };
      final pendingIds = _constructionPoints.map((point) => point.id).toSet();
      final removedPendingPoint = _constructionPoints.any(
        (point) => oldIds.contains(point.id) && !current.containsKey(point.id),
      );
      final missingDependency = _constructionPoints.any(
        (point) => point.dependencyIds.any(
          (id) => !pendingIds.contains(id) && !current.containsKey(id),
        ),
      );
      if (removedPendingPoint || missingDependency) {
        _constructionPoints.clear();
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
    bool isParameterDragPreview = false,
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
      final previousCurves = {
        for (final curve in _formulaCurves)
          _formulaSettingsKey(curve.formula): curve,
      };
      _formulaCurves
        ..clear()
        ..addAll(
          formulas.where((formula) => formula.visible).map((formula) {
            final previous = previousCurves[_formulaSettingsKey(formula)];
            if (previous != null &&
                (_canReuseSample(previous, formula) ||
                    _canReuseSample(
                      previous,
                      formula,
                      isParameterDragPreview: isParameterDragPreview,
                    ))) {
              return _FormulaCurve(
                formula: formula,
                polylines: previous.polylines,
                samplingBounds: previous.samplingBounds,
                parameterDragPreview: previous.parameterDragPreview,
              );
            }
            return _sampledFormulaCurve(
              formula,
              isParameterDragPreview: isParameterDragPreview,
            );
          }),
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
        _formulaCurves[i] = _sampledFormulaCurve(_formulaCurves[i].formula);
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
        .map(
          (curve) =>
              _sampledFormulaCurve(curve.formula, includePanMargin: false),
        )
        .toList();
    final points = fittedCurves
        .expand((curve) => curve.polylines)
        .expand((polyline) => polyline)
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
        _formulaCurves[i] = _sampledFormulaCurve(_formulaCurves[i].formula);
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

  /// Flatten all formula polylines into a list for the painter.
  List<List<Map<String, double>>> _buildCurvesList() {
    final result = <List<Map<String, double>>>[];
    for (final fc in _formulaCurves) {
      for (final poly in fc.polylines) {
        if (poly.length >= 2) result.add(poly);
      }
    }
    return result;
  }

  /// Build a parallel list of colors matching [_buildCurvesList].
  List<Color> _buildColorsList() {
    final result = <Color>[];
    for (final fc in _formulaCurves) {
      for (final poly in fc.polylines) {
        if (poly.length >= 2) result.add(fc.formula.color);
      }
    }
    return result;
  }

  List<_GraphPoint> _buildTouchingZeroMarkers() {
    final result = <_GraphPoint>[];
    for (final curve in _formulaCurves) {
      if (curve.formula.parsed?.type != MathExpressionType.explicit) continue;
      if (!_isCategoryEnabled(curve.formula, 'X轴交点')) continue;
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
          if (i + 1 < points.length) {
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
                      if (_includesDomainX(curve.formula, x)) {
                        result.add(
                          _GraphPoint(x, 0, curve.formula.color, 'X轴交点'),
                        );
                      }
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
                  if (_includesDomainX(curve.formula, x)) {
                    result.add(_GraphPoint(x, 0, curve.formula.color, 'X轴交点'));
                  }
                  touchingZeros.add(x);
                }
              } catch (_) {
                // An invalid probe leaves this extremum uncertain.
              }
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

  (double, double, double, double, double, double, double)
  get _currentSamplingBounds => (
    _xMin,
    _xMax,
    _yMin,
    _yMax,
    _canvasWidth,
    _canvasHeight,
    _renderMarginScale,
  );

  _FormulaCurve _sampledFormulaCurve(
    FormulaEntry formula, {
    bool includePanMargin = true,
    bool isParameterDragPreview = false,
  }) {
    final previewImplicit =
        isParameterDragPreview &&
        formula.parsed?.type == MathExpressionType.implicit;
    _curveSamplingCountForTesting++;
    return _FormulaCurve(
      formula: formula,
      polylines: _sampleCurve(
        formula,
        includePanMargin: !previewImplicit && includePanMargin,
        implicitPreviewMarginScale: previewImplicit ? 0.01 : null,
        implicitGridCells: previewImplicit ? 68 : null,
      ),
      samplingBounds: (
        _xMin,
        _xMax,
        _yMin,
        _yMax,
        _canvasWidth,
        _canvasHeight,
        includePanMargin ? _renderMarginScale : 0,
      ),
      parameterDragPreview: previewImplicit,
    );
  }

  bool _canReuseSample(
    _FormulaCurve previous,
    FormulaEntry formula, {
    bool isParameterDragPreview = false,
  }) {
    final old = previous.formula;
    final previewImplicit =
        isParameterDragPreview &&
        formula.parsed?.type == MathExpressionType.implicit;
    if (previous.samplingBounds != _currentSamplingBounds ||
        previous.parameterDragPreview != previewImplicit ||
        !old.visible ||
        !formula.visible ||
        old.identity != formula.identity ||
        old.rawExpression != formula.rawExpression ||
        old.parsed?.type != formula.parsed?.type ||
        old.isValid != formula.isValid ||
        old.hasInvalidDomain ||
        formula.hasInvalidDomain ||
        old.domainMin != formula.domainMin ||
        old.domainMax != formula.domainMax ||
        old.domainMinExpression != formula.domainMinExpression ||
        old.domainMaxExpression != formula.domainMaxExpression ||
        old.domainStartExpression != formula.domainStartExpression ||
        old.domainEndExpression != formula.domainEndExpression ||
        old.includeDomainMin != formula.includeDomainMin ||
        old.includeDomainMax != formula.includeDomainMax ||
        old.includeDomainStart != formula.includeDomainStart ||
        old.includeDomainEnd != formula.includeDomainEnd) {
      return false;
    }
    final oldParameters = _currentParameterValues(old);
    final newParameters = _currentParameterValues(formula);
    final oldRelevantNames = old.parsed!.parameters.toSet();
    final newRelevantNames = formula.parsed!.parameters.toSet();
    if (oldRelevantNames.length != newRelevantNames.length ||
        !oldRelevantNames.containsAll(newRelevantNames)) {
      return false;
    }
    for (final name in oldRelevantNames) {
      if (oldParameters[name] != newParameters[name]) return false;
    }
    return true;
  }

  /// Sample a formula at the current viewport, optionally extending it by
  /// [_renderMarginScale] on each side for smooth drag rendering.
  ///
  /// For explicit functions this returns a single polyline; for implicit
  /// equations it returns many short contour segments (marching squares).
  List<List<Map<String, double>>> _sampleCurve(
    FormulaEntry formula, {
    bool includePanMargin = true,
    double? implicitPreviewMarginScale,
    int? implicitGridCells,
  }) {
    if (!formula.isValid) return [];
    final parameterValues = _currentParameterValues(formula);
    final parsed = _expressionWithCurrentParameters(formula);
    final marginScale = includePanMargin
        ? _renderMarginScale
        : implicitPreviewMarginScale ?? 0.0;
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
    final domainStart = domainStartExpression == null
        ? formula.domainMin
        : _resolveDomainValue(domainStartExpression, parameterValues);
    final domainEnd = domainEndExpression == null
        ? formula.domainMax
        : _resolveDomainValue(domainEndExpression, parameterValues);
    final includeDomainStart =
        formula.domainStartExpression?.trim().isNotEmpty == true
        ? formula.includeDomainStart
        : formula.includeDomainMin;
    final includeDomainEnd =
        formula.domainEndExpression?.trim().isNotEmpty == true
        ? formula.includeDomainEnd
        : formula.includeDomainMax;
    if ((domainStartExpression?.trim().isNotEmpty == true &&
            domainStart == null) ||
        (domainEndExpression?.trim().isNotEmpty == true && domainEnd == null)) {
      return [];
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
      var gridX = implicitGridCells ?? (80 * scale).round().clamp(80, 200);
      if (implicitGridCells != null) {
        final fullSampleMin = dart_math.max(
          _xMin - (_xMax - _xMin) * _renderMarginScale,
          domainStart ?? double.negativeInfinity,
        );
        final fullSampleMax = dart_math.min(
          _xMax + (_xMax - _xMin) * _renderMarginScale,
          domainEnd ?? double.infinity,
        );
        final fullSampleWidth = fullSampleMax - fullSampleMin;
        final previewSampleWidth = sampleMax - sampleMin;
        if (fullSampleWidth.isFinite &&
            fullSampleWidth > 0 &&
            previewSampleWidth.isFinite) {
          gridX = (200 * previewSampleWidth / fullSampleWidth).round().clamp(
            implicitGridCells,
            200,
          );
        }
      }
      final contours = parsed.sampleContourSegments(
        xMin: sampleMin,
        xMax: sampleMax,
        yMin: effectiveYMin - marginY,
        yMax: effectiveYMax + marginY,
        gridX: gridX,
        gridY: implicitGridCells ?? (80 * scale).round().clamp(80, 200),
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

  void _onConstructionPointerDown(PointerDownEvent event) {
    _activeConstructionPointers.add(event.pointer);
    if (_suppressConstructionUntilPointersUp ||
        _activeConstructionPointers.length > 1) {
      setState(() {
        _suppressConstructionUntilPointersUp = true;
        _constructionPointer = null;
        _dragStartRecord = null;
        _dragPreview = null;
        _dragBatchPreview = const [];
      });
      return;
    }
    final deviceAllowed = switch (event.kind) {
      PointerDeviceKind.touch ||
      PointerDeviceKind.stylus ||
      PointerDeviceKind.invertedStylus => widget.allowTouchGestures,
      _ => widget.allowMouseGestures,
    };
    if (!deviceAllowed) return;
    if (widget.constructionTool != Math2DToolId.move &&
        widget.constructionTool != Math2DToolId.selectObject)
      return;
    final (minY, maxY) = _effectiveYBounds();
    final hit = Math2DConstruction.nearestPoint(
      Math2DPoint(event.localPosition.dx, event.localPosition.dy),
      widget.constructionRecords,
      Math2DViewport(_xMin, minY, _xMax, maxY, _canvasWidth, _canvasHeight),
      tolerance: 14,
    );
    if (hit == null) return;
    final dragTarget =
        hit.payload['rule'] == 'fixedLength' && hit.dependencyIds.length == 2
        ? widget.constructionRecords
                  .where((record) => record.id == hit.dependencyIds.last)
                  .firstOrNull ??
              hit
        : hit;
    _constructionPointer = event.pointer;
    _dragStartRecord = dragTarget;
    _dragPreview = dragTarget;
  }

  void _onConstructionPointerMove(PointerMoveEvent event) {
    if (_constructionPointer != event.pointer || _dragStartRecord == null)
      return;
    _updateConstructionDrag(event.localPosition);
  }

  void _onConstructionPointerUp(PointerEvent event) {
    _activeConstructionPointers.remove(event.pointer);
    if (_suppressConstructionUntilPointersUp) {
      if (_activeConstructionPointers.isEmpty) {
        _suppressConstructionUntilPointersUp = false;
        _constructionPointer = null;
        _dragStartRecord = null;
        _dragPreview = null;
        _dragBatchPreview = const [];
      }
      return;
    }
    if (_constructionPointer != event.pointer) return;
    final dragged = _dragPreview;
    if (dragged != null && _hasConstructionDragChanges()) {
      if (_dragBatchPreview.isNotEmpty &&
          widget.onConstructionCommitted != null) {
        widget.onConstructionCommitted!(List.unmodifiable(_dragBatchPreview));
      } else {
        widget.onConstructionUpdated?.call(dragged);
      }
    }
    setState(() {
      _constructionPointer = null;
      _dragPreview = null;
      _dragBatchPreview = const [];
      _dragStartRecord = null;
    });
  }

  bool _hasConstructionDragChanges() {
    if (_dragBatchPreview.isEmpty) return false;
    final recordsById = {
      for (final record in widget.constructionRecords) record.id: record,
    };
    for (final edited in _dragBatchPreview) {
      final original = recordsById[edited.id];
      if (original == null ||
          original.parameters.length != edited.parameters.length ||
          edited.parameters.entries.any(
            (entry) => original.parameters[entry.key] != entry.value,
          )) {
        return true;
      }
    }
    return false;
  }

  void _onConstructionPointerCancel(PointerCancelEvent event) {
    _activeConstructionPointers.remove(event.pointer);
    if (_suppressConstructionUntilPointersUp) {
      if (_activeConstructionPointers.isEmpty) {
        _suppressConstructionUntilPointersUp = false;
        _constructionPointer = null;
        _dragPreview = null;
        _dragBatchPreview = const [];
        _dragStartRecord = null;
      }
      return;
    }
    if (_constructionPointer != event.pointer) return;
    setState(() {
      _constructionPointer = null;
      _dragPreview = null;
      _dragBatchPreview = const [];
      _dragStartRecord = null;
    });
  }

  void _updateConstructionDrag(Offset position) {
    final (minY, maxY) = _effectiveYBounds();
    final viewport = Math2DViewport(
      _xMin,
      minY,
      _xMax,
      maxY,
      _canvasWidth,
      _canvasHeight,
    );
    final candidate = viewport.toMath(Math2DPoint(position.dx, position.dy));
    final start = _dragStartRecord!;
    final target =
        start.payload['constraint'] == 'path' && start.dependencyIds.isNotEmpty
        ? widget.constructionRecords
              .where((record) => record.id == start.dependencyIds.first)
              .firstOrNull
        : null;
    final moved = target == null
        ? start.copyWith(
            parameters: {
              ...start.parameters,
              'x': candidate.x,
              'y': candidate.y,
            },
          )
        : Math2DConstruction.constrainToPath(
            start.id,
            candidate,
            target,
            widget.constructionRecords,
          ).copyWith(
            style: start.style,
            label: start.label,
            visible: start.visible,
            payload: {
              ...start.payload,
              ...Math2DConstruction.constrainToPath(
                start.id,
                candidate,
                target,
                widget.constructionRecords,
              ).payload,
            },
          );
    final point = Math2DConstruction.resolvePoint(moved, [
      ...widget.constructionRecords.where((record) => record.id != moved.id),
      moved,
    ]);
    final rigidCandidates = widget.constructionRecords
        .where(
          (record) =>
              record.kind == 'polygon' && record.payload['rigid'] == true,
        )
        .toList();
    final movedPointIds = <String>{start.id};
    final rigids = <MathSceneRecord>[];
    final rootsById = <String, MathSceneRecord>{};
    final expandedPointIds = <String>{};
    var foundConnectedGeometry = true;
    while (foundConnectedGeometry) {
      foundConnectedGeometry = false;
      for (final polygon in rigidCandidates) {
        if (!rigids.contains(polygon) &&
            polygon.dependencyIds.any(movedPointIds.contains)) {
          rigids.add(polygon);
          final previousPointCount = movedPointIds.length;
          movedPointIds.addAll(polygon.dependencyIds);
          if (movedPointIds.length != previousPointCount) {
            foundConnectedGeometry = true;
          }
          foundConnectedGeometry = true;
        }
      }
      final recordsById = {
        for (final record in widget.constructionRecords) record.id: record,
      };
      void addIndependentRoots(String id) {
        if (!expandedPointIds.add(id)) return;
        if (movedPointIds.add(id)) foundConnectedGeometry = true;
        final record = recordsById[id];
        if (record == null) return;
        if (record.dependencyIds.isEmpty) {
          rootsById[id] = record;
          return;
        }
        for (final dependencyId in record.dependencyIds) {
          addIndependentRoots(dependencyId);
        }
      }

      for (final polygon in rigids) {
        for (final id in polygon.dependencyIds) {
          addIndependentRoots(id);
        }
      }
    }
    final previous = Math2DConstruction.resolvePoint(
      start,
      widget.constructionRecords,
    );
    final desired = target == null ? candidate : point;
    final deltaX = desired.x - previous.x;
    final deltaY = desired.y - previous.y;
    if (rigids.isNotEmpty) {
      _dragBatchPreview = [
        for (final candidate in rootsById.values)
          candidate.copyWith(
            parameters: {
              ...candidate.parameters,
              'x': (candidate.parameters['x'] ?? 0) + deltaX,
              'y': (candidate.parameters['y'] ?? 0) + deltaY,
            },
          ),
      ];
      _dragPreview = moved;
      setState(() {});
      return;
    }
    final translatedById = <String, MathSceneRecord>{start.id: moved};
    for (final polygon in rigids) {
      for (final id in polygon.dependencyIds) {
        if (id == start.id) continue;
        final other = widget.constructionRecords
            .where((record) => record.id == id)
            .firstOrNull;
        if (other != null) {
          translatedById[id] = other.copyWith(
            parameters: {
              ...other.parameters,
              'x': (other.parameters['x'] ?? 0) + deltaX,
              'y': (other.parameters['y'] ?? 0) + deltaY,
            },
          );
        }
      }
    }
    _dragBatchPreview = translatedById.values.toList();
    _dragPreview = moved;
    setState(() {});
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount == 1 &&
        _dragStartRecord != null &&
        (widget.onConstructionUpdated != null ||
            widget.onConstructionCommitted != null)) {
      _updateConstructionDrag(details.localFocalPoint);
      _lastFocalPoint = details.localFocalPoint;
      return;
    }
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
    final dragged = _dragPreview;
    if (dragged != null &&
        widget.onConstructionUpdated != null &&
        _hasConstructionDragChanges()) {
      if (_dragBatchPreview.isNotEmpty &&
          widget.onConstructionCommitted != null) {
        widget.onConstructionCommitted!(List.unmodifiable(_dragBatchPreview));
      } else {
        widget.onConstructionUpdated!(dragged);
      }
    }
    if (_dragStartRecord != null) {
      setState(() {
        _dragPreview = null;
        _dragBatchPreview = const [];
        _dragStartRecord = null;
      });
      _lastFocalPoint = null;
      _lastScale = null;
      return;
    }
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
      _formulaCurves[i] = _sampledFormulaCurve(_formulaCurves[i].formula);
    }
    _characteristicPoints = _findCharacteristicPoints();
  }

  Future<void> _handleViewSetting(String value) async {
    switch (value) {
      case 'axes':
        setState(() => _showAxes = !_showAxes);
        widget.onDisplaySettingsChanged?.call();
        return;
      case 'grid':
        setState(() => _showGrid = !_showGrid);
        widget.onDisplaySettingsChanged?.call();
        return;
      case 'zeros':
      case 'extrema':
        final category = value == 'zeros' ? 'X轴交点' : '极值点';
        setState(() {
          _setCategoryForAll(category, _categoryAggregate(category) != true);
          _characteristicPoints = _findCharacteristicPoints();
        });
        widget.onDisplaySettingsChanged?.call();
        return;
      case 'localAnalysis':
        widget.onLocalAnalysisChanged?.call(!widget.showLocalAnalysis);
        return;
    }
  }

  // Mouse wheel zoom
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;

    // Scroll up zooms in; scroll down zooms out.
    final zoomFactor = dart_math.exp(event.scrollDelta.dy * 0.001);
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

  // The viewport can move within the sampled margin before the next resample.
  Iterable<_GraphPoint> get _visibleCharacteristicPoints {
    final (minY, maxY) = _effectiveYBounds();
    return _characteristicPoints.where(
      (point) =>
          point.x >= _xMin &&
          point.x <= _xMax &&
          point.y >= minY &&
          point.y <= maxY,
    );
  }

  /// Numeric markers currently displayed, exposed for focused widget tests.
  List<(double x, double y, String kind, Color color)>
  get characteristicPointsForTesting => [
    for (final point in _visibleCharacteristicPoints)
      (point.x, point.y, point.kind, point.color),
  ];

  List<String> get formulaIdentitiesForTesting => [
    for (final curve in _formulaCurves) _formulaSettingsKey(curve.formula),
  ];

  int get curveSamplingCountForTesting => _curveSamplingCountForTesting;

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

  List<_GraphPoint> _findCharacteristicPoints() {
    final found = _buildTouchingZeroMarkers();
    for (final curve in _formulaCurves) {
      final formula = curve.formula;
      final enabled = {
        for (final kind in _categories)
          if (_isCategoryEnabled(formula, kind)) kind,
      };
      for (final line in curve.polylines) {
        for (var i = 1; i < line.length; i++) {
          final a = line[i - 1], b = line[i];
          final ax = a['x']!, ay = a['y']!, bx = b['x']!, by = b['y']!;
          if (enabled.contains('X轴交点') &&
              ((ay <= 0 && by >= 0) || (by <= 0 && ay >= 0)) &&
              ay != by) {
            final t = (-ay / (by - ay)).clamp(0.0, 1.0);
            final rootX = ax + (bx - ax) * t;
            if (_includesDomainX(formula, rootX)) {
              found.add(_GraphPoint(rootX, 0, formula.color, 'X轴交点'));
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
              // The plot already supplies factor-confirmed touches. Only
              // include extra tangent candidates that evaluate to zero, so
              // rounding tolerance cannot make a near miss interactive.
              if (tangentX != null &&
                  _includesDomainX(formula, tangentX) &&
                  _expressionWithCurrentParameters(formula)
                          .evaluator(tangentX) ==
                      0) {
                found.add(_GraphPoint(tangentX, 0, formula.color, 'X轴交点'));
              }
            }
          }
          if (enabled.contains('Y轴交点') &&
              ((ax <= 0 && bx >= 0) || (bx <= 0 && ax >= 0)) &&
              ax != bx) {
            final t = (-ax / (bx - ax)).clamp(0.0, 1.0);
            final rootY = ay + (by - ay) * t;
            if (_includesDomainX(formula, 0)) {
              found.add(_GraphPoint(0, rootY, formula.color, 'Y轴交点'));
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
                  _GraphPoint(refined.$1, refined.$2, formula.color, '极值点'),
                );
              }
            }
          }
        }
      }
    }
    final pairwiseFormulas = _formulaCurves
        .where((curve) => _isCategoryEnabled(curve.formula, '图像交点'))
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
      final explicit = _formulaCurves;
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
    final unique = <_GraphPoint>[];
    double coordinateTolerance(double value) => _floatSpacing(value);
    for (final point in found) {
      if (!point.x.isFinite || !point.y.isFinite) continue;
      if (unique.any((other) {
        if (other.kind != point.kind) return false;
        final xTolerance = coordinateTolerance(
          dart_math.max(other.x.abs(), point.x.abs()),
        );
        final yTolerance = coordinateTolerance(
          dart_math.max(other.y.abs(), point.y.abs()),
        );
        return (other.x - point.x).abs() <= xTolerance &&
            (other.y - point.y).abs() <= yTolerance;
      }))
        continue;
      unique.add(point);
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

  Future<void> _openCharacteristicSettings() async {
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
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(_label('全部显示')),
                ),
                for (final category in _categories)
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
                        () =>
                            _characteristicPoints = _findCharacteristicPoints(),
                      );
                      widget.onDisplaySettingsChanged?.call();
                    }),
                  ),
                const Divider(),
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
                      for (final category in _categories)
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
                            widget.onDisplaySettingsChanged?.call();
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
      _categoryOverrides[(_formulaSettingsKey(formula), category)] ??
      _enabledCategories.contains(category);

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
    if (_formulaCurves.isEmpty) return _enabledCategories.contains(category);
    final enabledCount = _formulaCurves
        .where((curve) => _isCategoryEnabled(curve.formula, category))
        .length;
    if (enabledCount == 0) return false;
    if (enabledCount == _formulaCurves.length) return true;
    return null;
  }

  void _setFormulaCategory(
    FormulaEntry formula,
    String category,
    bool enabled,
  ) {
    _categoryOverrides[(_formulaSettingsKey(formula), category)] = enabled;
  }

  void _setCategoryForAll(String category, bool enabled) {
    if (enabled) {
      _enabledCategories.add(category);
    } else {
      _enabledCategories.remove(category);
    }
    _categoryOverrides.removeWhere((key, _) => key.$2 == category);
  }

  void _inspectCharacteristicPoint(Offset position) {
    final bounds = _effectiveYBounds();
    _GraphPoint? nearest;
    var distance = double.infinity;
    for (final point in _visibleCharacteristicPoints) {
      final sx = (point.x - _xMin) / (_xMax - _xMin) * _canvasWidth;
      final sy =
          (bounds.$2 - point.y) / (bounds.$2 - bounds.$1) * _canvasHeight;
      final candidateDistance = (Offset(sx, sy) - position).distance;
      // The last painted marker is on top when targets coincide.
      if (candidateDistance < 16 && candidateDistance <= distance) {
        nearest = point;
        distance = candidateDistance;
      }
    }
    final point = nearest;
    if (point == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_label(point.kind)),
        content: Text(
          'x = ${point.x.toStringAsFixed(8)}\ny = ${point.y.toStringAsFixed(8)}',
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
        final settings = MediaQuery.maybeGestureSettingsOf(context);
        final canvas = RawGestureDetector(
          gestures: {
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  TapGestureRecognizer.new,
                  (recognizer) {
                    recognizer
                      ..supportedDevices = supportedDevices
                      ..gestureSettings = settings
                      ..onTapUp = (details) =>
                          _handleConstructionTap(details.localPosition);
                  },
                ),
            _CanvasScaleGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  _CanvasScaleGestureRecognizer
                >(_CanvasScaleGestureRecognizer.new, (recognizer) {
                  recognizer
                    ..supportedDevices = supportedDevices
                    ..gestureSettings = settings
                    ..onStart = _onScaleStart
                    ..onUpdate = _onScaleUpdate
                    ..onEnd = _onScaleEnd;
                }),
          },
          child: Listener(
            onPointerDown: _onConstructionPointerDown,
            onPointerMove: _onConstructionPointerMove,
            onPointerUp: _onConstructionPointerUp,
            onPointerCancel: _onConstructionPointerCancel,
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
                      curves: _buildCurvesList(),
                      curveColors: _buildColorsList(),
                      showAxes: _showAxes,
                      showGrid: _showGrid,
                      characteristicPoints: [
                        for (final point in _visibleCharacteristicPoints)
                          (point.x, point.y, point.color),
                      ],
                      localAnalysis: widget.localAnalysis,
                      localAnalysisColor: widget.localAnalysisColor,
                      constructionRecords: widget.constructionRecords,
                      advancedFormulas: List.of(_formulaEntries),
                      previewPoints: [
                        ..._constructionPoints.where((r) => r.kind == 'point'),
                        ..._dragBatchPreview,
                      ],
                      selectedConstructionId:
                          AdvancedScene.supports(widget.constructionTool) &&
                              _constructionPoints.isNotEmpty
                          ? _constructionPoints.last.id
                          : _selectedConstructionId,
                      backgroundColor: cs.surface,
                      gridColor: cs.outlineVariant.withValues(alpha: 0.5),
                      axisColor: cs.onSurface,
                      labelColor: cs.onSurfaceVariant,
                    ),
                    size: Size(constraints.maxWidth, constraints.maxHeight),
                  ),
                ),
                if (AdvancedScene.supports(widget.constructionTool))
                  _advancedPrompt(widget.constructionTool!),
                Positioned(
                  right: 8,
                  top: 8,
                  child: Material(
                    color: cs.surface,
                    elevation: 2,
                    shape: const CircleBorder(),
                    child: PlotToolsButton(
                      canvasWidth: constraints.maxWidth,
                      title: _label('绘图工具'),
                      sections: [
                        PlotToolSection(_label('分析与测量'), [
                          PlotTool(
                            Icons.radio_button_checked,
                            _label('零点'),
                            () => _handleViewSetting('zeros'),
                            enabled: showZeros,
                          ),
                          PlotTool(
                            Icons.change_history,
                            _label('极值点'),
                            () => _handleViewSetting('extrema'),
                            enabled: showExtrema,
                          ),
                          PlotTool(
                            Icons.tune,
                            _label('特征点显示'),
                            _openCharacteristicSettings,
                            opensDialog: true,
                          ),
                          if (widget.onLocalAnalysisChanged != null)
                            PlotTool(
                              Icons.functions,
                              _label('局部分析'),
                              () => _handleViewSetting('localAnalysis'),
                              enabled: widget.showLocalAnalysis,
                            ),
                          if (widget.onDefiniteIntegralRequest != null)
                            PlotTool(
                              Icons.area_chart_outlined,
                              _label('定积分与面积'),
                              widget.onDefiniteIntegralRequest!,
                              opensDialog: true,
                            ),
                        ]),
                        PlotToolSection(_label('视图与显示'), [
                          PlotTool(
                            Icons.straighten,
                            _label('坐标轴'),
                            () => _handleViewSetting('axes'),
                            enabled: _showAxes,
                          ),
                          PlotTool(
                            Icons.grid_on,
                            _label('网格'),
                            () => _handleViewSetting('grid'),
                            enabled: _showGrid,
                          ),
                          PlotTool(
                            Icons.center_focus_strong,
                            _label('标准视图'),
                            () => resetView(),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        final (bottom, top) = _effectiveYBounds();
        return Stack(
          children: [
            canvas,
            Positioned.fill(
              child: _MediaLayer(
                key: _mediaKey,
                canvas: widget,
                devices: supportedDevices,
                viewport: Math2DViewport(
                  _xMin,
                  bottom,
                  _xMax,
                  top,
                  _canvasWidth,
                  _canvasHeight,
                ),
                reset: resetView,
              ),
            ),
          ],
        );
      },
    );
  }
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
  final bool showAxes;
  final bool showGrid;
  final List<(double, double, Color)> characteristicPoints;
  final LocalDerivativeResult? localAnalysis;
  final Color localAnalysisColor;

  final Color backgroundColor;
  final Color gridColor;
  final Color axisColor;
  final Color labelColor;
  final List<MathSceneRecord> constructionRecords;
  final List<FormulaEntry> advancedFormulas;
  final List<MathSceneRecord> previewPoints;
  final String? selectedConstructionId;

  const GraphPainter({
    required this.xMin,
    required this.yMin,
    required this.xMax,
    required this.yMax,
    this.curves = const [],
    this.curveColors = const [],
    this.showAxes = true,
    this.showGrid = true,
    this.characteristicPoints = const [],
    this.localAnalysis,
    this.localAnalysisColor = Colors.deepOrange,
    this.backgroundColor = Colors.white,
    this.gridColor = const Color(0x80CCCCCC),
    this.axisColor = Colors.black87,
    this.labelColor = Colors.grey,
    this.constructionRecords = const [],
    this.advancedFormulas = const [],
    this.previewPoints = const [],
    this.selectedConstructionId,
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
    _drawConstructions(canvas, size, eYMin, eYMax);
    _drawLocalAnalysis(canvas, size, eYMin, eYMax);
  }

  void _drawConstructions(
    Canvas canvas,
    Size size,
    double eYMin,
    double eYMax,
  ) {
    final mapping = Math2DViewport(
      xMin,
      eYMin,
      xMax,
      eYMax,
      size.width,
      size.height,
    );
    final records = [...constructionRecords, ...previewPoints];
    _drawAdvanced(canvas, size, mapping, records);
    final points = <String, Offset>{};
    final pointRecords = records
        .where((record) => record.kind == 'point')
        .toList();
    final resolvedPoints = Math2DConstruction.resolvePoints(
      pointRecords,
      records,
    );
    for (var index = 0; index < pointRecords.length; index++) {
      final record = pointRecords[index];
      if (!record.parameters.containsKey('x') ||
          !record.parameters.containsKey('y'))
        continue;
      final at = mapping.toCanvas(resolvedPoints[index]);
      points[record.id] = Offset(at.x, at.y);
    }
    for (final record in records.where(
      (record) => record.kind == 'path' || record.kind == 'polygon',
    )) {
      if (!record.visible) continue;
      final vertices = [
        for (final id in record.dependencyIds)
          if (points[id] != null) points[id]!,
      ];
      if (vertices.length < 2) continue;
      final colorValue = record.style['color'];
      final color = colorValue is int
          ? Color(colorValue)
          : const Color(0xff2457c5);
      final rawStrokeWidth = record.style['strokeWidth'];
      final strokeWidth = rawStrokeWidth is num && rawStrokeWidth.isFinite
          ? rawStrokeWidth.toDouble()
          : 2.0;
      final stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth > 0 ? strokeWidth : 2;
      if (record.id == selectedConstructionId) stroke.strokeWidth += 2;
      final path = Path()..moveTo(vertices.first.dx, vertices.first.dy);
      for (final vertex in vertices.skip(1)) {
        path.lineTo(vertex.dx, vertex.dy);
      }
      final tool = record.payload['tool'];
      if (record.kind == 'path' &&
          vertices.length == 2 &&
          (tool == Math2DToolId.line.name || tool == Math2DToolId.ray.name)) {
        final start = vertices.first;
        final end = vertices.last;
        final clipped = Math2DConstruction.clipLineToRect(
          Math2DPoint(start.dx, start.dy),
          Math2DPoint(end.dx, end.dy),
          size.width,
          size.height,
          ray: tool == Math2DToolId.ray.name,
        );
        if (clipped != null) {
          path.reset();
          path.moveTo(clipped.first.x, clipped.first.y);
          path.lineTo(clipped.last.x, clipped.last.y);
        }
      }
      if (record.kind == 'polygon') {
        path.close();
        final rawFillOpacity = record.style['fillOpacity'];
        final opacity =
            (rawFillOpacity is num && rawFillOpacity.isFinite
                    ? rawFillOpacity.toDouble()
                    : 0.12)
                .clamp(0.0, 1.0);
        canvas.drawPath(
          path,
          Paint()
            ..color = color.withValues(alpha: opacity)
            ..style = PaintingStyle.fill,
        );
      }
      canvas.drawPath(path, stroke);
      final isVector =
          tool == Math2DToolId.vector.name ||
          tool == Math2DToolId.equalVector.name;
      final vectorPolygon = tool == Math2DToolId.vectorPolygon.name;
      if ((isVector && vertices.length == 2) || vectorPolygon) {
        final edgeCount = vectorPolygon ? vertices.length : 1;
        for (var edge = 0; edge < edgeCount; edge++) {
          _drawVectorHead(
            canvas,
            vertices[edge],
            vertices[(edge + 1) % vertices.length],
            color,
          );
        }
      }
      if (record.payload['showLabel'] != false) {
        final label = record.label?.trim().isNotEmpty == true
            ? record.label!
            : record.id;
        final center = Offset(
          vertices.map((point) => point.dx).reduce((a, b) => a + b) /
              vertices.length,
          vertices.map((point) => point.dy).reduce((a, b) => a + b) /
              vertices.length,
        );
        final text = TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(color: Color(0xff2457c5), fontSize: 12),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: size.width);
        text.paint(canvas, center + const Offset(5, -16));
      }
    }
    for (final entry in points.entries) {
      final record = records
          .where((candidate) => candidate.id == entry.key)
          .firstOrNull;
      if (record == null ||
          (!record.visible &&
              !previewPoints.any((point) => point.id == entry.key)))
        continue;
      final preview = previewPoints.any((point) => point.id == entry.key);
      final styleColor = record.style['color'];
      final paint = Paint()
        ..color = preview
            ? const Color(0xff2457c5).withValues(alpha: 0.65)
            : styleColor is int
            ? Color(styleColor)
            : const Color(0xff2457c5);
      canvas.drawCircle(
        entry.value,
        entry.key == selectedConstructionId ? 7 : 4.5,
        paint,
      );
      if (entry.key == selectedConstructionId) {
        canvas.drawCircle(
          entry.value,
          11,
          Paint()
            ..color = paint.color.withValues(alpha: 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
      if (record.payload['showLabel'] != false) {
        final text = TextPainter(
          text: TextSpan(
            text: record.label?.trim().isNotEmpty == true
                ? record.label
                : record.id,
            style: const TextStyle(color: Color(0xff2457c5), fontSize: 12),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: size.width);
        text.paint(canvas, entry.value + const Offset(7, -18));
      }
    }
    final previewVertices = [
      for (final point in previewPoints)
        if (points[point.id] != null) points[point.id]!,
    ];
    final previewPaint = Paint()
      ..color = const Color(0xff2457c5).withValues(alpha: 0.68)
      ..strokeWidth = 2;
    for (var index = 0; index + 1 < previewVertices.length; index++) {
      final clipped = _clipSegmentToCanvas(
        previewVertices[index],
        previewVertices[index + 1],
        size,
      );
      if (clipped != null) {
        _drawDashedLine(canvas, clipped.$1, clipped.$2, previewPaint);
      }
    }
  }

  (Offset, Offset)? _clipSegmentToCanvas(Offset start, Offset end, Size size) {
    final clipped = Math2DConstruction.clipSegmentToRect(
      Math2DPoint(start.dx, start.dy),
      Math2DPoint(end.dx, end.dy),
      size.width,
      size.height,
    );
    if (clipped == null) return null;
    return (
      Offset(clipped.first.x, clipped.first.y),
      Offset(clipped.last.x, clipped.last.y),
    );
  }

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    final delta = end - start;
    final distance = delta.distance;
    if (!distance.isFinite || distance <= 0) return;
    final direction = delta / distance;
    for (double offset = 0; offset < distance; offset += 10) {
      final stop = dart_math.min(offset + 6, distance);
      canvas.drawLine(
        start + direction * offset,
        start + direction * stop,
        paint,
      );
    }
  }

  void _drawVectorHead(Canvas canvas, Offset start, Offset tip, Color color) {
    final direction = tip - start;
    if (direction.distance <= 0) return;
    final unit = direction / direction.distance;
    final perpendicular = Offset(-unit.dy, unit.dx);
    final base = tip - unit * 9;
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(base.dx + perpendicular.dx * 4, base.dy + perpendicular.dy * 4)
      ..lineTo(base.dx - perpendicular.dx * 4, base.dy - perpendicular.dy * 4)
      ..close();
    canvas.drawPath(arrow, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant GraphPainter oldDelegate) {
    return oldDelegate.constructionRecords != constructionRecords ||
        oldDelegate.previewPoints != previewPoints ||
        oldDelegate.advancedFormulas != advancedFormulas ||
        oldDelegate.selectedConstructionId != selectedConstructionId ||
        oldDelegate.xMin != xMin ||
        oldDelegate.yMin != yMin ||
        oldDelegate.xMax != xMax ||
        oldDelegate.yMax != yMax ||
        oldDelegate.curves != curves ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.axisColor != axisColor ||
        oldDelegate.labelColor != labelColor ||
        oldDelegate.curveColors != curveColors ||
        oldDelegate.showAxes != showAxes ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.characteristicPoints != characteristicPoints ||
        oldDelegate.localAnalysis != localAnalysis ||
        oldDelegate.localAnalysisColor != localAnalysisColor ||
        oldDelegate.constructionRecords != constructionRecords ||
        oldDelegate.previewPoints != previewPoints ||
        oldDelegate.selectedConstructionId != selectedConstructionId;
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

    for (int c = 0; c < curves.length; c++) {
      final points = curves[c];
      if (points.length < 2) continue;

      final color = c < curveColors.length ? curveColors[c] : Colors.blue;

      final curvePaint = Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final path = Path();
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

          if (!inSegment) {
            path.moveTo(clampedX, clampedY);
            inSegment = true;
            pathHasContent = true;
          } else {
            path.lineTo(clampedX, clampedY);
          }
        } else {
          inSegment = false;
        }
      }

      if (pathHasContent) {
        canvas.drawPath(path, curvePaint);
      }
    }

    canvas.restore();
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
