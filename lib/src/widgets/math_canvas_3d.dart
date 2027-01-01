import 'dart:math' as dart_math;
import 'dart:async';
import 'dart:ui' show PointMode, PointerDeviceKind;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, listEquals;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

import '../models/math_3d_object.dart';
import '../geometry/sphere_intersection_curve.dart';
import '../models/formula_entry.dart';
import '../models/math_3d_scene.dart';
import '../models/math_3d_tool.dart';
import '../models/math_3d_relationship.dart';
import '../models/math_3d_construction.dart';
import 'math_ui_tokens.dart';
import 'plot_tools.dart';
import 'math_canvas_controller.dart';

// Re-export so pages can use these without direct imports
export '../models/math_3d_scene.dart' show ProjectionType;
export '../models/math_3d_tool.dart' show ConstructionTool;

// ScaleGestureRecognizer accepts pan/zoom even when supportedDevices excludes
// trackpads. Only the canvas Listener should handle these navigation gestures.
class _CanvasScaleRecognizer extends ScaleGestureRecognizer {
  _CanvasScaleRecognizer() : super(dragStartBehavior: DragStartBehavior.start);

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;
}

typedef _CircleInfo = ({
  Point3D center,
  double radius,
  double radiusSquared,
  Vector3D normal,
});

/// Callback types for canvas → parent communication.
typedef On3DReady = void Function();
typedef On3DViewportChange = void Function();
typedef On3DObjectCreated = void Function(Object3D object);
typedef On3DSceneChange = void Function();
typedef On3DSelectionChange = void Function(Object3D? object);
typedef On3DToolInstruction = void Function(String instruction);

const double _planeGridRange = 5.0;
const double _pointMarkerRadius = 4.0;

Color solidEdgeContrastColor(Color fillColor) {
  final target = fillColor.computeLuminance() < 0.5
      ? Colors.white
      : Colors.black;
  return Color.lerp(fillColor.withValues(alpha: 1), target, 0.45)!;
}

double _perspectiveFarPlane(
  List<Object3D> objects,
  Point3D target,
  double cameraDistance, {
  Object3D? preview,
  bool includeHidden = false,
}) {
  var furthestDistance = 0.0;
  void include(Point3D point, {double padding = 0}) {
    final distance = point.distanceTo(target) + padding;
    if (distance.isFinite) {
      furthestDistance = dart_math.max(furthestDistance, distance).toDouble();
    }
  }

  for (final object in [...objects, if (preview != null) preview]) {
    if (!includeHidden && !object.visible) continue;
    switch (object.type) {
      case Object3DType.point:
        include(object.point);
      case Object3DType.line:
        include(object.pointA);
        if (object.lineKind == Line3DKind.segment) include(object.pointB);
      case Object3DType.plane:
        final equation = _normalizedPlaneEquation(object);
        if (equation == null) break;
        final a = equation.normal.x;
        final b = equation.normal.y;
        final c = equation.normal.z;
        final d = equation.d;
        if (c.abs() >= a.abs() && c.abs() >= b.abs()) {
          for (final x in [-_planeGridRange, _planeGridRange]) {
            for (final y in [-_planeGridRange, _planeGridRange]) {
              include(Point3D(x, y, (d - a * x - b * y) / c));
            }
          }
        } else if (b.abs() >= a.abs()) {
          for (final x in [-_planeGridRange, _planeGridRange]) {
            for (final z in [-_planeGridRange, _planeGridRange]) {
              include(Point3D(x, (d - a * x - c * z) / b, z));
            }
          }
        } else {
          for (final y in [-_planeGridRange, _planeGridRange]) {
            for (final z in [-_planeGridRange, _planeGridRange]) {
              include(Point3D((d - b * y - c * z) / a, y, z));
            }
          }
        }
      case Object3DType.surface:
      case Object3DType.polyhedron:
      case Object3DType.curve:
        for (final point in object.vertices) {
          include(point);
        }
      case Object3DType.sphere:
        include(object.sphereCenter, padding: object.sphereRadius.abs());
      case Object3DType.vector:
        include(object.point);
        include(object.point + object.vector);
    }
  }

  final margin = dart_math.max(1.0, furthestDistance * 0.01).toDouble();
  final far = cameraDistance + furthestDistance + margin;
  if (!far.isFinite) return double.maxFinite;
  return dart_math.max(1000.0, far).toDouble();
}

List<Point3D> _clipPolygonToDepthRange(
  List<Point3D> polygon,
  Camera3D camera,
  Projection3D projection,
) {
  if (projection.type != ProjectionType.perspective || polygon.isEmpty) {
    return polygon;
  }

  List<Point3D> clipAgainst(
    List<Point3D> input,
    double boundary,
    bool keepGreater,
  ) {
    if (input.isEmpty) return input;
    final output = <Point3D>[];
    var previous = input.last;
    var previousDepth = worldToScreen(previous, camera, projection).z;
    var previousInside = keepGreater
        ? previousDepth >= boundary
        : previousDepth <= boundary;
    for (final current in input) {
      final currentDepth = worldToScreen(current, camera, projection).z;
      final currentInside = keepGreater
          ? currentDepth >= boundary
          : currentDepth <= boundary;
      if (currentInside != previousInside) {
        final fraction =
            (boundary - previousDepth) / (currentDepth - previousDepth);
        output.add(previous + (current - previous) * fraction);
      }
      if (currentInside) output.add(current);
      previous = current;
      previousDepth = currentDepth;
      previousInside = currentInside;
    }
    return output;
  }

  final nearClipped = clipAgainst(polygon, projection.near, true);
  return clipAgainst(nearClipped, projection.far, false);
}

List<Point3D> _clipSegmentToDepthRange(
  Point3D start,
  Point3D end,
  Camera3D camera,
  Projection3D projection,
) {
  if (projection.type != ProjectionType.perspective) return [start, end];
  final startDepth = worldToScreen(start, camera, projection).z;
  final endDepth = worldToScreen(end, camera, projection).z;
  if ((startDepth < projection.near && endDepth < projection.near) ||
      (startDepth > projection.far && endDepth > projection.far)) {
    return const [];
  }
  final delta = end - start;
  Point3D atDepth(double depth) =>
      start + delta * ((depth - startDepth) / (endDepth - startDepth));
  return [
    if (startDepth < projection.near)
      atDepth(projection.near)
    else if (startDepth > projection.far)
      atDepth(projection.far)
    else
      start,
    if (endDepth < projection.near)
      atDepth(projection.near)
    else if (endDepth > projection.far)
      atDepth(projection.far)
    else
      end,
  ];
}

bool _withinDepthRange(ScreenPoint point, Projection3D projection) =>
    projection.type != ProjectionType.perspective ||
    (point.z >= projection.near && point.z <= projection.far);

({Vector3D normal, double d, double normalSquared, Point3D origin})?
_normalizedPlaneEquation(Object3D plane) {
  final a = plane.planeA;
  final b = plane.planeB;
  final c = plane.planeC;
  final d = plane.planeD;
  if (!a.isFinite || !b.isFinite || !c.isFinite || !d.isFinite) return null;
  final scale = dart_math
      .max(a.abs(), dart_math.max(b.abs(), c.abs()))
      .toDouble();
  if (scale == 0 || !scale.isFinite) return null;
  final normal = Vector3D(a / scale, b / scale, c / scale);
  final normalizedD = d / scale;
  final normalSquared = normal.dot(normal);
  if (!normalizedD.isFinite || !normalSquared.isFinite || normalSquared == 0) {
    return null;
  }
  return (
    normal: normal,
    d: normalizedD,
    normalSquared: normalSquared,
    origin: Point3D(
      normal.x * normalizedD / normalSquared,
      normal.y * normalizedD / normalSquared,
      normal.z * normalizedD / normalSquared,
    ),
  );
}

bool _withinRenderedPlaneGrid(Object3D plane, Point3D point) {
  const tolerance = 1e-9;
  final equation = _normalizedPlaneEquation(plane);
  if (equation == null) return false;
  final normal = equation.normal;
  if (normal.z.abs() >= normal.x.abs() && normal.z.abs() >= normal.y.abs()) {
    return point.x.abs() <= _planeGridRange + tolerance &&
        point.y.abs() <= _planeGridRange + tolerance;
  }
  if (normal.y.abs() >= normal.x.abs()) {
    return point.x.abs() <= _planeGridRange + tolerance &&
        point.z.abs() <= _planeGridRange + tolerance;
  }
  return point.y.abs() <= _planeGridRange + tolerance &&
      point.z.abs() <= _planeGridRange + tolerance;
}

bool _pointInTriangle3D(Point3D point, Point3D a, Point3D b, Point3D c) {
  final ab = b - a;
  final ac = c - a;
  final ap = point - a;
  final abLength = ab.magnitude;
  final acLength = ac.magnitude;
  if (!abLength.isFinite ||
      !acLength.isFinite ||
      abLength == 0 ||
      acLength == 0) {
    return false;
  }
  final unitAb = ab * (1 / abLength);
  final unitAc = ac * (1 / acLength);
  final sine = unitAb.cross(unitAc).magnitude;
  if (!sine.isFinite || sine < 1e-9) return false;
  final dot01 = unitAb.dot(unitAc);
  final dot20 = ap.dot(unitAb);
  final dot21 = ap.dot(unitAc);
  final denominator = sine * sine;
  final u = (dot20 - dot01 * dot21) / (denominator * abLength);
  final v = (dot21 - dot01 * dot20) / (denominator * acLength);
  return u >= -1e-8 && v >= -1e-8 && u + v <= 1 + 1e-8;
}

Vector3D? _normalizedTriangleNormal(Point3D a, Point3D b, Point3D c) {
  final ab = b - a;
  final ac = c - a;
  final abLength = ab.magnitude;
  final acLength = ac.magnitude;
  if (!abLength.isFinite ||
      !acLength.isFinite ||
      abLength == 0 ||
      acLength == 0) {
    return null;
  }
  final cross = (ab * (1 / abLength)).cross(ac * (1 / acLength));
  final sine = cross.magnitude;
  if (!sine.isFinite || sine < 1e-9) return null;
  return cross * (1 / sine);
}

enum PointDragMode { plane, height }

enum _NavigationGesture { none, orbit, pan }

class _SolidSourceDependency {
  final ConstructionTool tool;
  final List<Point3D> points;
  final List<int?> sourcePointIndices;
  final Vector3D workingPlaneNormal;
  final int polygonSides;

  _SolidSourceDependency({
    required this.tool,
    required List<Point3D> points,
    required List<int?> sourcePointIndices,
    required this.workingPlaneNormal,
    required this.polygonSides,
  }) : points = List.of(points),
       sourcePointIndices = List.of(sourcePointIndices);
}

enum _ViewAction {
  fit,
  zoomIn,
  zoomOut,
  toggleAxes,
  togglePlane,
  toggleGrid,
  parallelProjection,
  perspectiveProjection,
  standardView,
  topView,
  frontView,
  sideView,
}

/// A 3D rendering canvas using Flutter's CustomPainter.
///
/// Renders a 3D scene with:
/// - Orbital camera controls (drag to rotate, scroll to zoom)
/// - Coordinate axes with labels
/// - Coordinate plane and optional grid on the xOy-plane
/// - Points, lines, planes, surfaces, spheres, polyhedra
/// - Parallel and perspective projection
///
/// Uses painter's algorithm (back-to-front sorting) for correct occlusion
/// since we don't have a depth buffer on 2D Canvas.
class MathCanvas3D extends StatefulWidget {
  /// Optional host-owned controller for dynamic scene updates.
  final MathCanvas3DController? controller;
  final On3DReady? onReady;
  final On3DViewportChange? onViewportChange;
  final On3DObjectCreated? onObjectCreated;
  final On3DSceneChange? onSceneChanged;
  final VoidCallback? onObjectVisibilityToggled;

  /// Called with the current scene after a user interaction or scene update.
  final ValueChanged<List<Object3D>>? onSceneUpdated;
  final On3DSelectionChange? onSelectionChanged;
  final On3DToolInstruction? onToolInstruction;

  /// Objects to display when the canvas is first mounted.
  final List<Object3D> initialObjects;

  /// Camera state to use when the canvas is first mounted.
  final Camera3D initialCamera;
  final ConstructionTool currentTool;
  final int polygonSides;
  final bool allowTouchGestures;
  final bool allowMouseGestures;
  final String Function(String sourceText)? labelResolver;

  /// Whether unresolved construction prompts should use English guidance.
  final bool constructionFallbackToEnglish;
  final Widget Function(BuildContext context, Widget dialog)? dialogBuilder;
  final Widget Function(BuildContext context, String message)? errorBuilder;

  const MathCanvas3D({
    super.key,
    this.controller,
    this.onReady,
    this.onViewportChange,
    this.onObjectCreated,
    this.onSceneChanged,
    this.onObjectVisibilityToggled,
    this.onSceneUpdated,
    this.onSelectionChanged,
    this.onToolInstruction,
    this.initialObjects = const [],
    this.initialCamera = const Camera3D(),
    this.currentTool = ConstructionTool.move,
    this.polygonSides = 6,
    this.allowTouchGestures = true,
    this.allowMouseGestures = true,
    this.labelResolver,
    this.constructionFallbackToEnglish = false,
    this.dialogBuilder,
    this.errorBuilder,
  });

  @override
  State<MathCanvas3D> createState() => MathCanvas3DState();
}

/// The state class for [MathCanvas3D], exposing methods for parent control.
class MathCanvas3DState extends State<MathCanvas3D> {
  MathCanvas3DController? _boundController;
  MathCanvas3DController? _liveController() {
    final controller = _boundController;
    if (controller?.isDisposed == true) {
      _boundController = null;
      _controlledObjectsAreFrozen = false;
      return null;
    }
    return controller;
  }

  static const double _defaultDistance = 10;

  String _label(String source) => widget.labelResolver?.call(source) ?? source;

  String? _displayLabel(Object3D object) {
    final label = object.label;
    final source = object.generatedLabelSource;
    return source == null ? label : _label(source);
  }

  Widget _dialog(BuildContext context, Widget child) =>
      widget.dialogBuilder?.call(context, child) ?? child;

  Widget _error(String message) =>
      widget.errorBuilder?.call(context, _label(message)) ??
      Text(_label(message));
  static const double _defaultTheta = dart_math.pi * 0.75;
  static const double _defaultPhi = dart_math.pi / 6;
  static const double _orthographicDistanceScale = 0.6;
  static const double _hitScreenDistanceTieTolerance = 8;
  static const double _hitDepthTieTolerance = 1e-6;

  // Camera state
  double _cameraDistance = _defaultDistance;
  double _cameraTheta = _defaultTheta;
  double _cameraPhi = _defaultPhi;
  Point3D _cameraTarget = Point3D.origin;
  Camera3D _resetCamera = const Camera3D();

  // Visual state
  ProjectionType _projectionType = ProjectionType.parallel;
  bool _showAxes = true;
  bool _showPlane = true;
  bool _showGrid = false;
  bool _showLabels = true;

  // Scene objects
  final List<Object3D> _objects = [];
  int? _selectedObjectIndex;
  int _objectsVersion = 0;
  bool _completingConstruction = false;
  MathCanvasChangeSource? _objectCallbackSource;
  bool _suppressControllerAdoption = false;
  Object3D? _selectionCallbackCandidate;
  int? _selectionCallbackCandidateIndex;
  bool _selectionCallbackIsPoint = false;
  Object3D? _selectionCallbackReconciledSelection;
  int? _selectionCallbackReconciledIndex;
  String? _selectionCallbackGeneratedDocumentId;
  bool _controlledObjectsAreFrozen = false;
  final Map<int, int> _pointAttachments = {};
  final Map<int, _SolidSourceDependency> _constructionDependencies = {};
  int _nextDocumentObjectId = 0;
  int? _styleSourceIndex;
  int? _intersectionSourceIndex;
  int? _pointIntersectionSourceIndex;
  int? _conicSourceIndex;
  int? _attachmentPointIndex;

  /// Get the list of objects (unmodifiable).
  List<Object3D> get objects => List.unmodifiable(_objects);

  String _newDocumentObjectId(Set<String> used) {
    String id;
    do {
      id = 'object-${_nextDocumentObjectId++}';
    } while (used.contains(id));
    return id;
  }

  void ensureDocumentIds() {
    var changed = false;
    final used = _objects
        .map((object) => object.documentId)
        .where((id) => id.isNotEmpty)
        .toSet();
    for (var i = 0; i < _objects.length; i++) {
      if (_objects[i].documentId.isNotEmpty) continue;
      final id = _newDocumentObjectId(used);
      used.add(id);
      final previous = _objects[i];
      final updated = previous.copyWith(documentId: id);
      _objects[i] = updated;
      if ((identical(previous, _selectionCallbackCandidate) &&
              i == _selectionCallbackCandidateIndex) ||
          (identical(previous, _selectionCallbackReconciledSelection) &&
              i == _selectionCallbackReconciledIndex)) {
        _selectionCallbackGeneratedDocumentId = id;
        _selectionCallbackReconciledSelection = updated;
      }
      changed = true;
    }
    if (changed && !_suppressControllerAdoption) {
      final controller = _boundController;
      if (controller != null &&
          _pointEditPointer != null &&
          _pointBeforeDrag != null &&
          _selectedPointIndex != null &&
          _selectedPointIndex! < _objects.length) {
        final controllerObjects = controller.objects;
        final committedObjects = List<Object3D>.from(_objects);
        if (controllerObjects.length == _objects.length) {
          for (var index = 0; index < committedObjects.length; index++) {
            committedObjects[index] = controllerObjects[index].copyWith(
              documentId: _objects[index].documentId,
            );
          }
        } else {
          committedObjects[_selectedPointIndex!] = _pointBeforeDrag!;
        }
        _pointBeforeDrag = _pointBeforeDrag!.copyWith(
          documentId: _objects[_selectedPointIndex!].documentId,
        );
        committedObjects[_selectedPointIndex!] = _pointBeforeDrag!;
        controller.adoptObjectDocumentMetadata(
          committedObjects,
          deferForCanvasCommit: _completingConstruction,
        );
      } else {
        controller?.adoptObjectDocumentMetadata(
          _objects,
          deferForCanvasCommit: _completingConstruction,
        );
      }
    }
  }

  List<PointAttachment> get documentPointAttachments {
    ensureDocumentIds();
    return [
      for (final entry in _pointAttachments.entries)
        if (entry.key < _objects.length && entry.value < _objects.length)
          PointAttachment(
            pointId: _objects[entry.key].documentId,
            targetId: _objects[entry.value].documentId,
          ),
    ];
  }

  List<ConstructionDependency> get documentConstructionDependencies {
    ensureDocumentIds();
    return [
      for (final entry in _constructionDependencies.entries)
        if (entry.key < _objects.length)
          ConstructionDependency(
            objectId: _objects[entry.key].documentId,
            tool: entry.value.tool,
            inputPoints: entry.value.points,
            sourcePointIds: [
              for (final index in entry.value.sourcePointIndices)
                index != null && index >= 0 && index < _objects.length
                    ? _objects[index].documentId
                    : null,
            ],
            workingPlaneNormal: entry.value.workingPlaneNormal,
            polygonSides: entry.value.polygonSides,
          ),
    ];
  }

  void restoreDocumentRelationships({
    required List<PointAttachment> pointAttachments,
    required List<ConstructionDependency> constructionDependencies,
  }) {
    ensureDocumentIds();
    final indexById = {
      for (var i = 0; i < _objects.length; i++) _objects[i].documentId: i,
    };
    _pointAttachments.clear();
    for (final relation in pointAttachments) {
      final pointIndex = indexById[relation.pointId];
      final targetIndex = indexById[relation.targetId];
      if (pointIndex == null || targetIndex == null) continue;
      _pointAttachments[pointIndex] = targetIndex;
    }

    _constructionDependencies.clear();
    for (final dependency in constructionDependencies) {
      final objectIndex = indexById[dependency.objectId];
      if (objectIndex == null) continue;
      final sourcePointIndices = <int?>[];
      var hasMissingSource = false;
      for (final id in dependency.sourcePointIds) {
        final sourceIndex = id == null ? null : indexById[id];
        if (id != null && sourceIndex == null) {
          hasMissingSource = true;
          break;
        }
        sourcePointIndices.add(sourceIndex);
      }
      if (hasMissingSource) continue;
      _constructionDependencies[objectIndex] = _SolidSourceDependency(
        tool: dependency.tool,
        points: dependency.inputPoints,
        sourcePointIndices: sourcePointIndices,
        workingPlaneNormal: dependency.workingPlaneNormal,
        polygonSides: dependency.polygonSides,
      );
    }
  }

  // Construction state
  ConstructionState? _construction;
  Object3D? _constructionPreview;
  Point3D? _constructionPreviewPoint;
  final List<int?> _constructionPointSources = [];
  ConstructionTool _currentTool = ConstructionTool.move;

  // Construction gesture tracking (for 3D point placement with height)
  Point3D? _constGroundPos; // ground (z=0) position during construction
  double _constHeight = 0; // height offset from ground during drag
  Offset? _constStartPoint; // screen position where point gesture started
  Vector3D? _constPlaneNormal; // stable working-plane normal for this gesture
  bool _constPointPlaced = false; // whether the point was committed

  // Point editing uses the original pointer-down position, avoiding gesture
  // slop offsets and keeping mouse and touch behavior identical.
  int? _selectedPointIndex;
  PointDragMode _pointDragMode = PointDragMode.plane;
  int? _pointEditPointer;
  Object3D? _pointBeforeDrag;
  List<Object3D>? _pointSceneBeforeDrag;
  Map<int, List<Point3D>>? _constructionPointsBeforeDrag;
  Set<int>? _pointDragAffectedIndices;
  Offset? _pointerDownPosition;
  bool _pointWasSelected = false;
  bool _pointMoved = false;
  bool _pointDragApplied = false;
  bool _objectActionGestureMoved = false;
  bool _suppressScale = false;
  bool _multiTouch = false;
  bool _multiTouchCameraChanged = false;
  bool _trackpadScale = false;
  final Set<int> _activePointers = {};

  Object3D? get selectedPoint =>
      _selectedPointIndex == null ? null : _objects[_selectedPointIndex!];
  Object3D? get selectedObject =>
      _selectedObjectIndex == null ? null : _objects[_selectedObjectIndex!];

  void _restoreControllerSelection(MathCanvas3DController controller) {
    _selectedObjectIndex = controller.selectedObjectIndexIn(_objects);
    _selectedPointIndex = controller.selectedPointIndexIn(_objects);
  }

  PointDragMode get pointDragMode => _pointDragMode;

  void _resolvePointDragBeforeHostCommit({bool restoreCommittedScene = false}) {
    _liveController();
    final selectedIndex = _selectedPointIndex;
    final baseline = _pointBeforeDrag;
    if (_boundController == null ||
        _pointEditPointer == null ||
        baseline == null ||
        selectedIndex == null ||
        selectedIndex >= _objects.length) {
      return;
    }
    if (!_pointDragApplied) {
      // A host style update during a pressed but stationary gesture becomes
      // the new drag baseline, so the first actual movement preserves it.
      _pointBeforeDrag = _objects[selectedIndex];
      return;
    }
    setState(() {
      if (restoreCommittedScene) {
        _objects
          ..clear()
          ..addAll(_boundController!.objects);
        _boundController!.markCanvasAdopted();
        for (final dependency in _constructionDependencies.values) {
          for (
            var index = 0;
            index < dependency.sourcePointIndices.length;
            index++
          ) {
            final sourceIndex = dependency.sourcePointIndices[index];
            if (sourceIndex != null &&
                sourceIndex >= 0 &&
                sourceIndex < _objects.length) {
              dependency.points[index] = _objects[sourceIndex].point;
            }
          }
        }
      } else {
        _objects[selectedIndex] = _objects[selectedIndex].copyWith(
          point: baseline.point,
        );
        _propagateConstructionAndAttachmentMoves(selectedIndex);
      }
      _objectsVersion++;
      _pointEditPointer = null;
      _pointBeforeDrag = null;
      _pointSceneBeforeDrag = null;
      _constructionPointsBeforeDrag = null;
      _pointDragAffectedIndices = null;
      _pointWasSelected = false;
      _pointMoved = false;
      _pointDragApplied = false;
    });
  }

  void _notifySceneChanged({
    bool includeSceneSnapshot = true,
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
    VoidCallback? beforeSceneCallbacks,
  }) {
    _liveController();
    if (includeSceneSnapshot && source == MathCanvasChangeSource.host) {
      _resolvePointDragBeforeHostCommit();
    }
    final controller = _boundController;
    final adoptedRevision = includeSceneSnapshot
        ? controller?.adoptObjects(
            _objects,
            source: source,
            deferNotification: true,
          )
        : null;
    if (includeSceneSnapshot) {
      controller?.adoptSelection(
        selectedObject,
        selectedPoint,
        source: source,
        notify: false,
        selectedObjectIndex: _selectedObjectIndex,
        selectedPointIndex: _selectedPointIndex,
      );
    }
    try {
      beforeSceneCallbacks?.call();
      widget.onSceneChanged?.call();
      if (includeSceneSnapshot) {
        widget.onSceneUpdated?.call(
          List.unmodifiable(_objects.map((object) => object.immutableCopy())),
        );
      }
    } finally {
      controller?.publishAdoptedObjects(adoptedRevision);
    }
  }

  void updateSelectedObjectStyle({
    int? color,
    double? edgeWidth,
    bool? showEdges,
  }) {
    _updateSelectedObjectStyle(
      color: color,
      edgeWidth: edgeWidth,
      showEdges: showEdges,
      source: MathCanvasChangeSource.host,
    );
  }

  void _updateSelectedObjectStyle({
    int? color,
    double? edgeWidth,
    bool? showEdges,
    required MathCanvasChangeSource source,
  }) {
    final index = _selectedObjectIndex;
    if (index == null || index < 0 || index >= _objects.length) return;
    final controller = _liveController();
    if (controller != null && edgeWidth != null && !edgeWidth.isFinite) {
      controller.reportError(
        const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Object edge width must be finite.',
          field: 'edgeWidth',
        ),
      );
      return;
    }
    final styledObject = _objects[index].copyWith(
      color: color,
      edgeWidth: edgeWidth,
      showEdges: showEdges,
    );
    final candidateObjects = List<Object3D>.of(_objects)
      ..[index] = styledObject;
    if (controller != null) {
      final inputError = MathCanvas3DController.validateObjects(
        candidateObjects,
      );
      if (inputError != null) {
        controller.reportError(inputError);
        return;
      }
    }
    setState(() {
      _objects[index] = styledObject;
      _objectsVersion++;
    });
    _notifySceneChanged(source: source);
  }

  void deleteSelectedObject() =>
      _deleteSelectedObject(source: MathCanvasChangeSource.host);

  void _deleteSelectedObject({required MathCanvasChangeSource source}) {
    final index = _selectedObjectIndex;
    if (index == null || index < 0 || index >= _objects.length) return;
    _removeObjectAt(index, source: source);
  }

  // Gesture state
  Offset? _lastFocalPoint;
  double?
  _initialScaleDistance; // camera distance at gesture start (for stable zoom)
  final FocusNode _focusNode = FocusNode(debugLabel: 'MathCanvas3D');
  int? _mousePointer;
  Offset? _lastMousePosition;
  _NavigationGesture _mouseGesture = _NavigationGesture.none;
  double? _panZoomInitialDistance;
  bool _isReady = false;

  // Canvas size
  double _canvasWidth = 1;
  double _canvasHeight = 1;

  // ==================================================================
  // Public API
  // ==================================================================

  /// Get the current camera state.
  Camera3D get camera => Camera3D(
    target: _cameraTarget,
    distance: _cameraDistance,
    theta: _cameraTheta,
    phi: _cameraPhi,
  );

  void _adoptCurrentCamera(MathCanvasChangeSource source) {
    _boundController?.adoptCamera(camera, source: source);
  }

  bool _isUsableCamera(
    Camera3D camera, {
    double minimumDistance = 0.25,
    double maximumDistance = double.maxFinite,
  }) {
    if (!camera.distance.isFinite ||
        camera.distance <= 0 ||
        !camera.theta.isFinite ||
        !camera.phi.isFinite ||
        !camera.target.x.isFinite ||
        !camera.target.y.isFinite ||
        !camera.target.z.isFinite) {
      return false;
    }
    final normalized = Camera3D(
      target: camera.target,
      distance: camera.distance
          .clamp(minimumDistance, maximumDistance)
          .toDouble(),
      theta: camera.theta,
      phi: camera.phi.clamp(-dart_math.pi * 0.49, dart_math.pi * 0.49),
    );
    final position = normalized.position;
    return position.x.isFinite &&
        position.y.isFinite &&
        position.z.isFinite &&
        position != normalized.target &&
        normalized.viewMatrix().every((value) => value.isFinite);
  }

  /// Replace the current camera state.
  void setCamera(Camera3D camera) {
    if (!_isUsableCamera(camera)) {
      _boundController?.reportError(
        const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Camera values must be finite, distance must be positive, and position must differ from target.',
          field: 'camera',
        ),
      );
      return;
    }
    _applyCamera(camera, notifyController: true);
  }

  void _applyCamera(
    Camera3D camera, {
    required bool notifyController,
    bool notifyViewport = true,
    double minimumDistance = 0.25,
  }) {
    if (!_isUsableCamera(camera, minimumDistance: minimumDistance)) {
      return;
    }
    setState(() {
      _cameraTarget = camera.target;
      _cameraDistance = camera.distance
          .clamp(minimumDistance, double.maxFinite)
          .toDouble();
      _cameraTheta = camera.theta;
      _cameraPhi = camera.phi.clamp(-dart_math.pi * 0.49, dart_math.pi * 0.49);
    });
    if (notifyController) {
      _boundController?.adoptCamera(
        this.camera,
        source: MathCanvasChangeSource.host,
      );
    }
    if (notifyViewport) widget.onViewportChange?.call();
  }

  Future<MathCanvasResult<void>> _setCameraFromController(
    Camera3D camera,
    int requestId,
  ) async {
    final controller = _boundController;
    if (!mounted || controller == null) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.notReady,
          'Canvas is not ready to accept camera updates.',
        ),
      );
    }
    if (!controller.isLatestCameraRequest(requestId)) {
      return const MathCanvasResult.success(null);
    }
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      final completion = Completer<MathCanvasResult<void>>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_boundController, controller)) {
          completion.complete(
            const MathCanvasResult.failure(
              MathCanvasError(
                MathCanvasErrorCategory.notReady,
                'Canvas detached before the camera was committed.',
              ),
            ),
          );
          return;
        }
        if (!controller.isLatestCameraRequest(requestId)) {
          completion.complete(const MathCanvasResult.success(null));
          return;
        }
        try {
          controller.beginCanvasCameraRequest(requestId, camera);
          _applyCamera(camera, notifyController: false, minimumDistance: 0.1);
          controller.commitCameraRequestFromCanvas(requestId, this.camera);
          completion.complete(const MathCanvasResult.success(null));
        } catch (error, stackTrace) {
          if (controller.isLatestCameraRequest(requestId)) {
            _applyCamera(
              controller.committedCamera,
              notifyController: false,
              notifyViewport: false,
              minimumDistance: 0.1,
            );
            controller.restoreCommittedCameraAfterFailure(requestId);
          }
          completion.completeError(error, stackTrace);
        }
      });
      return completion.future;
    }
    try {
      controller.beginCanvasCameraRequest(requestId, camera);
      _applyCamera(camera, notifyController: false, minimumDistance: 0.1);
      controller.commitCameraRequestFromCanvas(requestId, this.camera);
    } catch (_) {
      if (controller.isLatestCameraRequest(requestId)) {
        _applyCamera(
          controller.committedCamera,
          notifyController: false,
          notifyViewport: false,
          minimumDistance: 0.1,
        );
        controller.restoreCommittedCameraAfterFailure(requestId);
      }
      rethrow;
    }
    return const MathCanvasResult.success(null);
  }

  /// Get the current projection type.
  ProjectionType get projectionType => _projectionType;

  /// Whether axes are visible.
  bool get showAxes => _showAxes;

  /// Whether grid is visible.
  bool get showGrid => _showGrid;

  /// Whether the xOy coordinate plane is visible.
  bool get showPlane => _showPlane;

  bool get showLabels => _showLabels;

  /// Restore persisted canvas display toggles.
  void setDisplaySettings({
    required bool showAxes,
    required bool showPlane,
    required bool showGrid,
    required bool showLabels,
  }) {
    setState(() {
      _showAxes = showAxes;
      _showPlane = showPlane;
      _showGrid = showGrid;
      _showLabels = showLabels;
    });
  }

  /// Number of objects in the scene.
  int get objectCount => _objects.length;

  /// Set the projection type.
  void setProjectionType(
    ProjectionType type, {
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
  }) {
    setState(() {
      _projectionType = type;
    });
    _boundController?.adoptProjectionType(type, source: source);
    widget.onViewportChange?.call();
  }

  Future<MathCanvasResult<void>> _setProjectionTypeFromController(
    ProjectionType type,
    int requestId,
  ) async {
    final controller = _boundController;
    if (!mounted || controller == null) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.notReady,
          'Canvas is not ready to accept projection updates.',
        ),
      );
    }
    if (!controller.isLatestProjectionRequest(requestId)) {
      return const MathCanvasResult.success(null);
    }
    void commit() {
      if (!mounted ||
          !identical(_boundController, controller) ||
          !controller.isLatestProjectionRequest(requestId)) {
        return;
      }
      controller.beginCanvasProjectionRequest(requestId, type);
      setState(() => _projectionType = type);
      widget.onViewportChange?.call();
      controller.commitProjectionRequestFromCanvas(requestId, type);
    }

    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      final completion = Completer<MathCanvasResult<void>>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_boundController, controller)) {
          completion.complete(
            const MathCanvasResult.failure(
              MathCanvasError(
                MathCanvasErrorCategory.notReady,
                'Canvas detached before the projection was committed.',
              ),
            ),
          );
          return;
        }
        if (!controller.isLatestProjectionRequest(requestId)) {
          completion.complete(const MathCanvasResult.success(null));
          return;
        }
        try {
          commit();
          completion.complete(const MathCanvasResult.success(null));
        } catch (error, stackTrace) {
          if (controller.isLatestProjectionRequest(requestId)) {
            setState(
              () => _projectionType = controller.committedProjectionType,
            );
            controller.restoreCommittedProjectionAfterFailure(requestId);
          }
          completion.completeError(error, stackTrace);
        }
      });
      return completion.future;
    }
    try {
      commit();
    } catch (_) {
      if (controller.isLatestProjectionRequest(requestId)) {
        setState(() => _projectionType = controller.committedProjectionType);
        controller.restoreCommittedProjectionAfterFailure(requestId);
      }
      rethrow;
    }
    return const MathCanvasResult.success(null);
  }

  /// Toggle axis visibility.
  void toggleAxes() {
    setState(() {
      _showAxes = !_showAxes;
    });
    widget.onViewportChange?.call();
  }

  /// Toggle grid visibility.
  void toggleGrid() {
    setState(() {
      _showGrid = !_showGrid;
    });
    widget.onViewportChange?.call();
  }

  /// Toggle xOy-plane visibility.
  void togglePlane() {
    setState(() {
      _showPlane = !_showPlane;
    });
    widget.onViewportChange?.call();
  }

  /// Run a toolbox command that does not need a canvas click.
  void performToolCommand(ConstructionTool tool) {
    switch (tool) {
      case ConstructionTool.showHideLabels:
        setState(() => _showLabels = !_showLabels);
      case ConstructionTool.viewDirection:
        _chooseViewDirection();
      default:
        break;
    }
    if (tool == ConstructionTool.showHideLabels) {
      _notifySceneChanged(includeSceneSnapshot: false);
    }
  }

  Future<void> _chooseViewDirection() async {
    final action = await showDialog<_ViewAction>(
      context: context,
      builder: (dialogContext) => _dialog(
        dialogContext,
        SimpleDialog(
          title: Text(_label('视图方向')),
          children: [
            _viewDirectionOption(
              dialogContext,
              _ViewAction.standardView,
              '标准视图',
            ),
            _viewDirectionOption(dialogContext, _ViewAction.topView, '俯视 xOy'),
            _viewDirectionOption(
              dialogContext,
              _ViewAction.frontView,
              '正视 xOz',
            ),
            _viewDirectionOption(dialogContext, _ViewAction.sideView, '侧视 yOz'),
          ],
        ),
      ),
    );
    if (action != null && mounted) _handleViewAction(action);
  }

  Widget _viewDirectionOption(
    BuildContext dialogContext,
    _ViewAction action,
    String label,
  ) {
    return SimpleDialogOption(
      onPressed: () => Navigator.of(dialogContext).pop(action),
      child: Text(_label(label)),
    );
  }

  /// Reset the camera to the default view.
  void resetView({
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
  }) {
    if (!_isUsableCamera(_resetCamera, minimumDistance: 0.1)) return;
    setState(() {
      _cameraDistance = _resetCamera.distance;
      _cameraTheta = _resetCamera.theta;
      _cameraPhi = _resetCamera.phi;
      _cameraTarget = _resetCamera.target;
    });
    _adoptCurrentCamera(source);
    widget.onViewportChange?.call();
  }

  /// Zoom in by one GeoGebra-style toolbar step.
  void zoomIn({MathCanvasChangeSource source = MathCanvasChangeSource.host}) =>
      _zoomBy(1.2, source: source);

  /// Zoom out by one GeoGebra-style toolbar step.
  void zoomOut({MathCanvasChangeSource source = MathCanvasChangeSource.host}) =>
      _zoomBy(1 / 1.2, source: source);

  /// Fit finite scene objects into the current viewport.
  void fitToView({
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
  }) {
    final points = <Point3D>[];
    for (final object in _objects) {
      if (!object.visible) continue;
      switch (object.type) {
        case Object3DType.point:
          points.add(object.point);
        case Object3DType.line:
          if (object.lineKind == Line3DKind.segment) {
            points.addAll([object.pointA, object.pointB]);
          } else {
            // The second point defines direction for a ray or infinite line;
            // using it as a bound would make fit depend on that direction's
            // arbitrary magnitude.
            points.add(object.pointA);
          }
        case Object3DType.plane:
          final equation = _normalizedPlaneEquation(object);
          if (equation == null) break;
          final a = equation.normal.x;
          final b = equation.normal.y;
          final c = equation.normal.z;
          final d = equation.d;
          if (c.abs() >= a.abs() && c.abs() >= b.abs()) {
            for (final x in [-_planeGridRange, _planeGridRange]) {
              for (final y in [-_planeGridRange, _planeGridRange]) {
                points.add(Point3D(x, y, (d - a * x - b * y) / c));
              }
            }
          } else if (b.abs() >= a.abs()) {
            for (final x in [-_planeGridRange, _planeGridRange]) {
              for (final z in [-_planeGridRange, _planeGridRange]) {
                points.add(Point3D(x, (d - a * x - c * z) / b, z));
              }
            }
          } else {
            for (final y in [-_planeGridRange, _planeGridRange]) {
              for (final z in [-_planeGridRange, _planeGridRange]) {
                points.add(Point3D((d - b * y - c * z) / a, y, z));
              }
            }
          }
        case Object3DType.surface:
        case Object3DType.polyhedron:
        case Object3DType.curve:
          points.addAll(object.vertices);
        case Object3DType.sphere:
          final c = object.sphereCenter;
          final r = object.sphereRadius.abs();
          points.addAll([
            for (final x in [-r, r])
              for (final y in [-r, r])
                for (final z in [-r, r]) Point3D(c.x + x, c.y + y, c.z + z),
          ]);
        case Object3DType.vector:
          points.addAll([object.point, object.point + object.vector]);
      }
    }

    if (points.isEmpty) {
      resetView(source: source);
      return;
    }

    var minX = double.infinity;
    var minY = double.infinity;
    var minZ = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    var maxZ = -double.infinity;
    for (final point in points) {
      if (!point.x.isFinite || !point.y.isFinite || !point.z.isFinite) continue;
      minX = dart_math.min(minX, point.x);
      minY = dart_math.min(minY, point.y);
      minZ = dart_math.min(minZ, point.z);
      maxX = dart_math.max(maxX, point.x);
      maxY = dart_math.max(maxY, point.y);
      maxZ = dart_math.max(maxZ, point.z);
    }
    if (!minX.isFinite) return;

    final maxExtent = dart_math.max(
      dart_math.max(maxX - minX, maxY - minY),
      maxZ - minZ,
    );
    if (!maxExtent.isFinite) return;
    var target = Point3D(minX, minY, minZ).midpoint(Point3D(maxX, maxY, maxZ));
    var cameraDistance = dart_math.max(4.0, maxExtent * 1.35).toDouble();
    if (_canvasWidth > 0 && _canvasHeight > 0) {
      final viewMatrix = camera.viewMatrix();
      final right = Vector3D(viewMatrix[0], viewMatrix[4], viewMatrix[8]);
      final up = Vector3D(viewMatrix[1], viewMatrix[5], viewMatrix[9]);
      final forward = (camera.target - camera.position).normalized();
      var minRight = double.infinity;
      var minUp = double.infinity;
      var maxRight = double.negativeInfinity;
      var maxUp = double.negativeInfinity;
      for (final point in points) {
        if (!point.x.isFinite || !point.y.isFinite || !point.z.isFinite) {
          continue;
        }
        final offset = point - target;
        final projectedRight = offset.dot(right);
        final projectedUp = offset.dot(up);
        if (!projectedRight.isFinite || !projectedUp.isFinite) continue;
        minRight = dart_math.min(minRight, projectedRight);
        maxRight = dart_math.max(maxRight, projectedRight);
        minUp = dart_math.min(minUp, projectedUp);
        maxUp = dart_math.max(maxUp, projectedUp);
      }
      if (minRight.isFinite && minUp.isFinite) {
        final aspect = _canvasWidth / _canvasHeight;
        final halfWidth = (maxRight - minRight) / 2;
        final halfHeight = (maxUp - minUp) / 2;
        final centerRight = (minRight + maxRight) / 2;
        final centerUp = (minUp + maxUp) / 2;
        target = target + right * centerRight + up * centerUp;
        if (_projectionType == ProjectionType.parallel) {
          final requiredScale = dart_math.max(halfHeight, halfWidth / aspect);
          cameraDistance = dart_math
              .max(4.0, requiredScale * 1.1 / _orthographicDistanceScale)
              .toDouble();
        } else {
          const fitMargin = 0.9;
          final tanHalfFov = dart_math.tan(dart_math.pi / 6);
          var requiredDistance = 4.0;
          for (final point in points) {
            if (!point.x.isFinite || !point.y.isFinite || !point.z.isFinite) {
              continue;
            }
            final offset = point - target;
            final forwardOffset = offset.dot(forward);
            final projectedRight = offset.dot(right).abs();
            final projectedUp = offset.dot(up).abs();
            requiredDistance = dart_math
                .max(
                  requiredDistance,
                  projectedRight / (fitMargin * tanHalfFov * aspect) -
                      forwardOffset,
                )
                .toDouble();
            requiredDistance = dart_math
                .max(
                  requiredDistance,
                  projectedUp / (fitMargin * tanHalfFov) - forwardOffset,
                )
                .toDouble();
            requiredDistance = dart_math
                .max(requiredDistance, 0.1 - forwardOffset)
                .toDouble();
          }
          cameraDistance = requiredDistance;
        }
      }
    }
    if (!target.x.isFinite ||
        !target.y.isFinite ||
        !target.z.isFinite ||
        !cameraDistance.isFinite ||
        cameraDistance <= 0) {
      return;
    }
    final fittedCamera = Camera3D(
      target: target,
      distance: cameraDistance,
      theta: _cameraTheta,
      phi: _cameraPhi,
    );
    // The view direction or translation can collapse/overflow even if every
    // input field and the camera position are finite.
    if (!_isUsableCamera(fittedCamera, minimumDistance: cameraDistance)) {
      return;
    }
    setState(() {
      _cameraTarget = target;
      _cameraDistance = cameraDistance;
    });
    _adoptCurrentCamera(source);
    widget.onViewportChange?.call();
  }

  /// Set the objects to render.
  void setObjects(
    List<Object3D> objects, {
    bool notify = true,
    bool preserveControllerSelection = false,
  }) {
    final controller = _liveController();
    // Preserve the legacy imperative State API for uncontrolled canvases.
    // Controller driven scenes have a typed validation path in
    // MathCanvas3DController.setObjects; keep this guard here as well for
    // writes that arrive through a controlled canvas boundary.
    if (controller != null) {
      final inputError = MathCanvas3DController.validateObjects(objects);
      if (inputError != null) {
        controller.reportError(inputError);
        return;
      }
    }
    final nextObjects =
        _boundController?.preserveCanvasObjectIdentities(
          objects,
          _objects,
          freezeUnchanged: !_controlledObjectsAreFrozen,
        ) ??
        objects;
    final hadSelection =
        _selectedObjectIndex != null || _selectedPointIndex != null;
    final previousSelectedObjectIndex = _selectedObjectIndex;
    final previousSelectedPointIndex = _selectedPointIndex;
    final previousSelectedObject = selectedObject;
    final previousSelectedPoint = selectedPoint;
    final previousCanvasObjects = List<Object3D>.of(_objects);
    final restoresCommittedDrag =
        _pointDragApplied &&
        controller != null &&
        controller.preservesCanvasObjectPrefix(objects, controller.objects);
    final preservesExistingObjects = controller != null
        ? controller.preservesCanvasObjectPrefix(nextObjects, _objects) ||
              (_pointDragApplied &&
                  controller.preservesCanvasObjectPrefix(
                    nextObjects,
                    controller.objects,
                  ))
        : nextObjects.length >= _objects.length &&
              List.generate(_objects.length, (index) => index).every(
                (index) => identical(nextObjects[index], _objects[index]),
              );
    setState(() {
      _pointEditPointer = null;
      _pointBeforeDrag = null;
      _pointSceneBeforeDrag = null;
      _constructionPointsBeforeDrag = null;
      _pointDragAffectedIndices = null;
      _pointWasSelected = false;
      _pointMoved = false;
      _pointDragApplied = false;
      if (_boundController == null ||
          !preservesExistingObjects ||
          _selectedPointIndex == null ||
          _selectedPointIndex! >= nextObjects.length) {
        _selectedPointIndex = null;
      }
      if (!preservesExistingObjects ||
          _selectedObjectIndex == null ||
          _selectedObjectIndex! >= nextObjects.length) {
        _selectedObjectIndex = null;
      }
      if (!preservesExistingObjects) {
        _constructionPointSources.fillRange(
          0,
          _constructionPointSources.length,
          null,
        );
        _pointAttachments.clear();
        _constructionDependencies.clear();
        _attachmentPointIndex = null;
        _styleSourceIndex = null;
        _intersectionSourceIndex = null;
        _pointIntersectionSourceIndex = null;
        _conicSourceIndex = null;
      }
      _objects
        ..clear()
        ..addAll(nextObjects);
      int? remapSelection(
        Object3D? previous,
        int? oldIndex, {
        required bool isPointSelection,
      }) {
        if (previous == null) return null;
        // Legacy uncontrolled replacements clear point selections, while
        // object selections remain attached only when the entire old scene
        // remains an identical prefix.
        if (controller == null && isPointSelection) return null;
        if (controller == null && !preservesExistingObjects) return null;
        final controllerSelection = isPointSelection
            ? controller?.selectedPoint
            : controller?.selectedObject;
        final controllerIndex = isPointSelection
            ? controller?.selectedPointIndexIn(nextObjects)
            : controller?.selectedObjectIndexIn(nextObjects);
        if (controllerSelection != null) return controllerIndex;
        final previousEquivalentCount = previousCanvasObjects
            .where(
              (object) =>
                  object == previous &&
                  (!isPointSelection || object.type == Object3DType.point),
            )
            .length;
        final nextEquivalentCount = nextObjects
            .where(
              (object) =>
                  object == previous &&
                  (!isPointSelection || object.type == Object3DType.point),
            )
            .length;
        if (previousEquivalentCount > 1 &&
            nextEquivalentCount < previousEquivalentCount) {
          return null;
        }
        if (oldIndex != null &&
            oldIndex >= 0 &&
            oldIndex < nextObjects.length &&
            List.generate(oldIndex + 1, (index) => index).every(
              (index) =>
                  identical(previousCanvasObjects[index], nextObjects[index]),
            )) {
          return oldIndex;
        }
        if (preservesExistingObjects &&
            oldIndex != null &&
            oldIndex >= 0 &&
            oldIndex < _objects.length &&
            (!isPointSelection ||
                _objects[oldIndex].type == Object3DType.point) &&
            _objects[oldIndex] == previous) {
          return oldIndex;
        }
        if (controller != null) {
          final byIdentity = _objects.indexWhere(
            (object) =>
                identical(object, previous) &&
                (!isPointSelection || object.type == Object3DType.point),
          );
          if (byIdentity >= 0) return byIdentity;
        }
        if (controller != null && previous.documentId.isNotEmpty) {
          final oldIdCount = previousCanvasObjects
              .where(
                (object) =>
                    object.documentId == previous.documentId &&
                    (!isPointSelection || object.type == Object3DType.point),
              )
              .length;
          final newIdIndices = <int>[];
          for (var index = 0; index < _objects.length; index++) {
            final object = _objects[index];
            if (object.documentId == previous.documentId &&
                (!isPointSelection || object.type == Object3DType.point)) {
              newIdIndices.add(index);
            }
          }
          if (oldIdCount == 1 && newIdIndices.length == 1) {
            return newIdIndices.single;
          }
        }
        if (preservesExistingObjects &&
            oldIndex != null &&
            oldIndex < _objects.length) {
          return oldIndex;
        }
        return null;
      }

      _selectedObjectIndex = remapSelection(
        previousSelectedObject,
        previousSelectedObjectIndex,
        isPointSelection: false,
      );
      _selectedPointIndex = remapSelection(
        previousSelectedPoint,
        previousSelectedPointIndex,
        isPointSelection: true,
      );
      final callbackCandidate = _selectionCallbackCandidate;
      final callbackSelectionIndex = callbackCandidate == null
          ? null
          : controller?.uniqueObjectIndex(callbackCandidate, nextObjects);
      final callbackIsPointSelection = _selectionCallbackIsPoint;
      final selectedCallbackIndex = callbackIsPointSelection
          ? _selectedPointIndex
          : _selectedObjectIndex;
      if (callbackCandidate != null &&
          callbackSelectionIndex != null &&
          callbackSelectionIndex < _objects.length &&
          callbackSelectionIndex == selectedCallbackIndex) {
        _selectionCallbackReconciledSelection =
            _objects[callbackSelectionIndex];
        _selectionCallbackReconciledIndex = callbackSelectionIndex;
      }
      if (restoresCommittedDrag &&
          _selectedPointIndex != null &&
          _selectedPointIndex! < _objects.length) {
        // Restore mutable dependency inputs advanced by the transient drag,
        // while preserving the exact objects supplied by the controller.
        for (final dependency in _constructionDependencies.values) {
          for (
            var index = 0;
            index < dependency.sourcePointIndices.length;
            index++
          ) {
            final sourceIndex = dependency.sourcePointIndices[index];
            if (sourceIndex != null &&
                sourceIndex >= 0 &&
                sourceIndex < _objects.length) {
              dependency.points[index] = _objects[sourceIndex].point;
            }
          }
        }
      }
      _objectsVersion++;
    });
    if (_boundController != null) _controlledObjectsAreFrozen = true;
    final source = _objectCallbackSource ?? MathCanvasChangeSource.host;
    if (notify && !_completingConstruction) {
      _notifySceneChanged(source: source);
    } else if (!_completingConstruction && !_suppressControllerAdoption) {
      final adoptedRevision = _boundController?.adoptObjects(
        _objects,
        source: source,
        deferNotification: true,
      );
      if (!preserveControllerSelection) {
        _boundController?.adoptSelection(
          selectedObject,
          selectedPoint,
          source: source,
          notify: false,
          selectedObjectIndex: _selectedObjectIndex,
          selectedPointIndex: _selectedPointIndex,
        );
      }
      _boundController?.publishAdoptedObjects(adoptedRevision);
    } else if (_completingConstruction && !_suppressControllerAdoption) {
      _boundController?.requireCanvasAdoption();
    }
    if (notify &&
        hadSelection &&
        _selectedObjectIndex == null &&
        _selectedPointIndex == null) {
      widget.onSelectionChanged?.call(null);
    }
  }

  /// Refreshes the worksheet cloud without cancelling a construction that
  /// is still collecting inputs from the scene.
  void replaceWorksheetPoints(
    List<Object3D> points, {
    List<PointAttachment> recoveredAttachments = const [],
    List<ConstructionDependency> recoveredDependencies = const [],
  }) {
    // Only restore displaced links. Later user edits take precedence.
    final attachments = {
      for (final link in [...recoveredAttachments, ...documentPointAttachments])
        link.pointId: link,
    }.values.toList();
    final dependencies = {
      for (final link in [
        ...recoveredDependencies,
        ...documentConstructionDependencies,
      ])
        link.objectId: link,
    }.values.toList();
    final next = [
      for (final object in _objects)
        if (!object.documentId.startsWith('worksheet-p09:')) object,
      ...points,
    ];
    final byId = {for (var i = 0; i < next.length; i++) next[i].documentId: i};
    int? remap(int? i) => i == null ? null : byId[_objects[i].documentId];
    final selectedPoint = remap(_selectedPointIndex);
    final selectedObject = remap(_selectedObjectIndex);
    final attachment = remap(_attachmentPointIndex);
    final style = remap(_styleSourceIndex);
    final intersection = remap(_intersectionSourceIndex);
    final pointIntersection = remap(_pointIntersectionSourceIndex);
    final conic = remap(_conicSourceIndex);
    final sources = _constructionPointSources.map(remap).toList();
    setObjects(next, notify: false);
    restoreDocumentRelationships(
      pointAttachments: attachments,
      constructionDependencies: dependencies,
    );
    final linkedIds = {
      for (final dependency in dependencies) ...dependency.sourcePointIds,
      for (final attachment in attachments) attachment.targetId,
    };
    for (final point in points) {
      if (linkedIds.contains(point.documentId)) {
        _propagateConstructionAndAttachmentMoves(byId[point.documentId]!);
      }
    }
    _selectedPointIndex = selectedPoint;
    _selectedObjectIndex = selectedObject;
    _attachmentPointIndex = attachment;
    _styleSourceIndex = style;
    _intersectionSourceIndex = intersection;
    _pointIntersectionSourceIndex = pointIntersection;
    _conicSourceIndex = conic;
    _constructionPointSources.setAll(0, sources);
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      if (source != null) _construction?.updatePoint(i, _objects[source].point);
    }
    _constructionPreview = _construction?.previewObject;
  }

  /// Replaces one scene object while keeping attachments and construction
  /// dependencies associated with the scene's stable document IDs.
  void replaceObject(Object3D previous, Object3D replacement) {
    ensureDocumentIds();
    final index = _objects.indexWhere(
      (object) =>
          identical(object, previous) ||
          (previous.documentId.isNotEmpty &&
              object.documentId == previous.documentId),
    );
    if (index < 0) return;
    final old = _objects[index];
    final attachments = documentPointAttachments;
    final dependencies = documentConstructionDependencies;
    final next = replacement.documentId == old.documentId
        ? replacement
        : replacement.copyWith(documentId: old.documentId);
    final objects = List<Object3D>.of(_objects)..[index] = next;
    setObjects(objects, notify: false);
    restoreDocumentRelationships(
      pointAttachments: attachments,
      constructionDependencies: dependencies,
    );
    _notifySceneChanged(source: MathCanvasChangeSource.user);
  }

  /// Removes one scene object and lets the canvas remap the remaining links.
  void removeObject(Object3D object) {
    final index = _objects.indexWhere(
      (candidate) =>
          identical(candidate, object) ||
          (object.documentId.isNotEmpty &&
              candidate.documentId == object.documentId),
    );
    if (index >= 0) {
      _removeObjectAt(index, source: MathCanvasChangeSource.user);
    }
  }

  Future<MathCanvasResult<void>> _setObjectsFromController(
    MathCanvas3DController controller,
    List<Object3D> objects,
    int requestId,
  ) async {
    if (!mounted || !identical(_boundController, controller)) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.notReady,
          'Canvas is no longer attached to this controller.',
        ),
      );
    }
    if (!controller.isCurrentObjects(objects, requestId)) {
      return const MathCanvasResult.success(null);
    }
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      final completion = Completer<MathCanvasResult<void>>();
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (mounted &&
            identical(_boundController, controller) &&
            controller.isCurrentObjects(objects, requestId)) {
          try {
            setObjects(objects, preserveControllerSelection: true);
            completion.complete(const MathCanvasResult.success(null));
          } catch (error, stackTrace) {
            completion.completeError(error, stackTrace);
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
                'Canvas detached before the scene was committed.',
              ),
            ),
          );
        }
      });
      return completion.future;
    }
    setObjects(objects, preserveControllerSelection: true);
    return const MathCanvasResult.success(null);
  }

  void _scheduleControllerAttachRetry(
    MathCanvas3DController controller, {
    bool validateInitialObjects = false,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(widget.controller, controller) ||
          _boundController != null ||
          controller.isDisposed) {
        return;
      }
      final error = controller.attach(
        this,
        (objects, requestId) =>
            _setObjectsFromController(controller, objects, requestId),
        cameraSetter: _setCameraFromController,
        projectionSetter: _setProjectionTypeFromController,
      );
      if (error != null) {
        controller.reportError(error);
        return;
      }
      _boundController = controller;
      if (!controller.hasCamera) controller.seedCamera(camera);
      if (!controller.hasProjectionType) {
        controller.seedProjectionType(_projectionType);
      }
      final attachCamera = controller.committedCamera;
      _resetCamera = attachCamera;
      _applyCamera(
        attachCamera,
        notifyController: false,
        notifyViewport: false,
        minimumDistance: 0.1,
      );
      _projectionType = controller.committedProjectionType;
      final hadObjects = controller.hasObjects;
      if (!hadObjects) {
        controller.seedObjects(_objects);
        controller.adoptSelection(
          selectedObject,
          selectedPoint,
          source: MathCanvasChangeSource.initialization,
          notify: false,
          selectedObjectIndex: _selectedObjectIndex,
          selectedPointIndex: _selectedPointIndex,
        );
        controller.publishInitialization(controller.objects);
        setObjects(
          controller.objects,
          notify: false,
          preserveControllerSelection: true,
        );
      } else {
        if (validateInitialObjects &&
            widget.initialObjects.isNotEmpty &&
            !controller.hasSameObjects(widget.initialObjects)) {
          controller.reportError(
            const MathCanvasError(
              MathCanvasErrorCategory.invalidInput,
              'initialObjects conflicts with the controller objects.',
              field: 'initialObjects',
            ),
          );
        }
        setObjects(
          controller.objects,
          notify: false,
          preserveControllerSelection: true,
        );
      }
      setState(() => _restoreControllerSelection(controller));
    });
  }

  /// Apply a formula row color to its existing 3D plot, if any.
  void setFormulaColor(String formulaRowId, int color, {bool notify = true}) {
    if (!_objects.any((object) => object.formulaRowId == formulaRowId)) return;
    _resolvePointDragBeforeHostCommit(restoreCommittedScene: true);
    final index = _objects.indexWhere((o) => o.formulaRowId == formulaRowId);
    if (index < 0) return;
    setState(() {
      _objects[index] = _objects[index].copyWith(color: color);
      _objectsVersion++;
    });
    if (notify) {
      _notifySceneChanged();
    } else {
      _resolvePointDragBeforeHostCommit();
      final adoptedRevision = _boundController?.adoptObjects(
        _objects,
        source: MathCanvasChangeSource.host,
        deferNotification: true,
      );
      _boundController?.adoptSelection(
        selectedObject,
        selectedPoint,
        source: MathCanvasChangeSource.host,
        notify: false,
        selectedObjectIndex: _selectedObjectIndex,
        selectedPointIndex: _selectedPointIndex,
      );
      _boundController?.publishAdoptedObjects(adoptedRevision);
    }
  }

  /// Replace plotted objects while retaining constructed objects and their
  /// relationships. Remove from the end so construction indices stay valid.
  void replaceFormulaObjects(List<Object3D> objects) {
    final controller = _liveController();
    if (controller != null) {
      final inputError = MathCanvas3DController.validateObjects(objects);
      if (inputError != null) {
        controller.reportError(inputError);
        return;
      }
    }
    _resolvePointDragBeforeHostCommit(restoreCommittedScene: true);
    final wasSuppressingControllerAdoption = _suppressControllerAdoption;
    VoidCallback? selectionCallback;
    _suppressControllerAdoption = true;
    try {
      selectionCallback = _replaceFormulaObjects(objects);
    } finally {
      _suppressControllerAdoption = wasSuppressingControllerAdoption;
    }
    _notifySceneChanged(beforeSceneCallbacks: selectionCallback);
  }

  VoidCallback? _replaceFormulaObjects(List<Object3D> objects) {
    ensureDocumentIds();
    final previousScene = List<Object3D>.of(_objects);
    final previousPoint = selectedPoint;
    final previousObject = selectedObject;
    Object3D? at(int? index) => index == null ? null : _objects[index];
    final previousAttachment = at(_attachmentPointIndex);
    final previousStyle = at(_styleSourceIndex);
    final previousIntersection = at(_intersectionSourceIndex);
    final previousPointIntersection = at(_pointIntersectionSourceIndex);
    final previousConic = at(_conicSourceIndex);
    final hadSelection =
        _selectedObjectIndex != null || _selectedPointIndex != null;
    final attachments = documentPointAttachments;
    final dependencies = documentConstructionDependencies;
    for (var i = _objects.length - 1; i >= 0; i--) {
      if (_objects[i].formulaRowId != null) {
        _removeObjectAt(i, notify: false);
      }
    }
    final preservedSelectedPointIndex = _selectedPointIndex;
    final preservedSelectedObjectIndex = _selectedObjectIndex;
    final preservedObjectCount = _objects.length;
    setObjects([..._objects, ...objects], notify: false);
    int? selectedIndex(
      Object3D? previous, {
      bool requirePoint = false,
      bool controllerPointSelection = false,
      bool controllerObjectSelection = false,
    }) {
      if (previous == null) return null;
      bool compatible(Object3D object) =>
          !requirePoint || object.type == Object3DType.point;
      final controller = _boundController;
      final retainedSelection = controllerPointSelection
          ? controller?.selectedPoint
          : controllerObjectSelection
          ? controller?.selectedObject
          : null;
      final retainedIndex = controllerPointSelection
          ? controller?.selectedPointIndexIn(_objects)
          : controllerObjectSelection
          ? controller?.selectedObjectIndexIn(_objects)
          : null;
      final preservedIndex = controllerPointSelection
          ? preservedSelectedPointIndex
          : controllerObjectSelection
          ? preservedSelectedObjectIndex
          : null;
      if (preservedIndex != null &&
          preservedIndex < preservedObjectCount &&
          preservedIndex < _objects.length &&
          compatible(_objects[preservedIndex]) &&
          identical(_objects[preservedIndex], previous)) {
        return preservedIndex;
      }
      if (retainedSelection != null && retainedIndex != null) {
        return retainedIndex;
      }
      final previousEquivalentCount = previousScene
          .where((object) => compatible(object) && object == previous)
          .length;
      final nextEquivalentCount = _objects
          .where((object) => compatible(object) && object == previous)
          .length;
      if (previousEquivalentCount > 1 &&
          nextEquivalentCount < previousEquivalentCount) {
        return null;
      }
      final index = _objects.indexWhere(
        (object) => compatible(object) && identical(object, previous),
      );
      if (index >= 0) return index;
      if (retainedSelection != null) return retainedIndex;
      if (previous.documentId.isEmpty) return null;
      final oldIdCount = previousScene
          .where(
            (object) =>
                compatible(object) && object.documentId == previous.documentId,
          )
          .length;
      final newIdIndices = <int>[];
      for (var index = 0; index < _objects.length; index++) {
        if (compatible(_objects[index]) &&
            _objects[index].documentId == previous.documentId) {
          newIdIndices.add(index);
        }
      }
      return oldIdCount == 1 && newIdIndices.length == 1
          ? newIdIndices.single
          : null;
    }

    setState(() {
      _selectedPointIndex = selectedIndex(
        previousPoint,
        requirePoint: true,
        controllerPointSelection: true,
      );
      _selectedObjectIndex = selectedIndex(
        previousObject,
        controllerObjectSelection: true,
      );
      _attachmentPointIndex = selectedIndex(previousAttachment);
      _styleSourceIndex = selectedIndex(previousStyle);
      _intersectionSourceIndex = selectedIndex(previousIntersection);
      _pointIntersectionSourceIndex = selectedIndex(previousPointIntersection);
      _conicSourceIndex = selectedIndex(previousConic);
    });
    final ids = _objects.map((object) => object.documentId).toSet();
    restoreDocumentRelationships(
      pointAttachments: attachments
          .where(
            (attachment) =>
                ids.contains(attachment.pointId) &&
                ids.contains(attachment.targetId),
          )
          .toList(),
      constructionDependencies: [
        for (final dependency in dependencies)
          if (ids.contains(dependency.objectId))
            ConstructionDependency(
              objectId: dependency.objectId,
              tool: dependency.tool,
              inputPoints: dependency.inputPoints,
              sourcePointIds: [
                for (final id in dependency.sourcePointIds)
                  if (id == null || ids.contains(id)) id else null,
              ],
              workingPlaneNormal: dependency.workingPlaneNormal,
              polygonSides: dependency.polygonSides,
            ),
      ],
    );
    for (var i = 0; i < _objects.length; i++) {
      if (objects.any(
        (object) => object.documentId == _objects[i].documentId,
      )) {
        _propagateConstructionAndAttachmentMoves(i);
      }
    }
    final construction = _construction;
    if (construction != null) {
      final previewPoint = _constructionPreview != null
          ? _constructionPreviewPoint
          : null;
      for (var i = 0; i < _constructionPointSources.length; i++) {
        final source = _constructionPointSources[i];
        if (source != null &&
            source >= 0 &&
            source < _objects.length &&
            _objects[source].type == Object3DType.point) {
          construction.updatePoint(i, _objects[source].point);
        }
      }
      if (previewPoint != null) {
        construction.updatePreviewPoint(
          previewPoint,
          workingPlaneNormal: _constPlaneNormal,
        );
      }
      _constructionPreview = construction.previewObject;
    }
    final currentSelection = selectedPoint ?? selectedObject;
    if (hadSelection &&
        !identical(currentSelection, previousPoint ?? previousObject)) {
      return () => widget.onSelectionChanged?.call(currentSelection);
    }
    return null;
  }

  /// Clear all objects.
  void clearObjects() {
    final hadSelection =
        _selectedObjectIndex != null || _selectedPointIndex != null;
    setState(() {
      _selectedPointIndex = null;
      _selectedObjectIndex = null;
      _pointEditPointer = null;
      _pointBeforeDrag = null;
      _pointSceneBeforeDrag = null;
      _constructionPointsBeforeDrag = null;
      _pointDragAffectedIndices = null;
      _pointAttachments.clear();
      _constructionDependencies.clear();
      _constructionPointSources.fillRange(
        0,
        _constructionPointSources.length,
        null,
      );
      _attachmentPointIndex = null;
      _styleSourceIndex = null;
      _intersectionSourceIndex = null;
      _pointIntersectionSourceIndex = null;
      _conicSourceIndex = null;
      _objects.clear();
      _objectsVersion++;
    });
    _notifySceneChanged();
    if (hadSelection) widget.onSelectionChanged?.call(null);
  }

  /// Add a surface mesh to the scene.
  void setSurface({
    required List<Point3D> vertices,
    required List<int> indices,
    List<Vector3D>? normals,
    int color = 0xFFAAAAAA,
    double opacity = 1.0,
  }) {
    final surface = Object3D.surface(
      vertices: vertices,
      indices: indices,
      normals: normals,
      color: color,
      opacity: opacity,
    );
    final controller = _liveController();
    if (controller != null) {
      final inputError = MathCanvas3DController.validateObjects([surface]);
      if (inputError != null) {
        controller.reportError(inputError);
        return;
      }
    }
    _resolvePointDragBeforeHostCommit(restoreCommittedScene: true);
    setState(() {
      _objects.add(
        _boundController == null ? surface : surface.immutableCopy(),
      );
      _objectsVersion++;
    });
    _notifySceneChanged();
  }

  /// Get the current construction state (null if no tool is active).
  ConstructionState? get constructionState => _construction;

  /// Get the transient object shown while the active tool awaits input.
  Object3D? get constructionPreview => _constructionPreview;

  /// Get the active construction tool.
  ConstructionTool get activeTool => _currentTool;

  /// Get the current construction instruction.
  String? get constructionInstructionSource =>
      _construction?.currentInstruction;

  /// Get the current construction instruction resolved for this host language.
  String? get constructionInstruction {
    final instruction = constructionInstructionSource;
    if (instruction == null) return null;
    final resolved = _label(instruction);
    if (widget.constructionFallbackToEnglish &&
        resolved == instruction &&
        RegExp(r'[\u4e00-\u9fff]').hasMatch(instruction)) {
      final validationMessage = _construction!.validationMessage;
      if (validationMessage != null) {
        final englishValidationMessage =
            ConstructionWorkflow.englishInstruction(validationMessage);
        if (englishValidationMessage != validationMessage) {
          return englishValidationMessage;
        }
        return 'That selection is invalid. Try a different point.';
      }
      final englishInstruction = ConstructionWorkflow.englishInstruction(
        instruction,
      );
      return englishInstruction == instruction
          ? 'Select the next point for this construction.'
          : englishInstruction;
    }
    return resolved;
  }

  /// Set the active construction tool.
  void setTool(ConstructionTool tool, {bool notifyInstruction = true}) {
    var sceneRolledBack = false;
    setState(() {
      sceneRolledBack = _cancelPointDrag();
      _selectedPointIndex = null;
      _selectedObjectIndex = null;
      _currentTool = tool;
      _styleSourceIndex = null;
      _intersectionSourceIndex = null;
      _pointIntersectionSourceIndex = null;
      _conicSourceIndex = null;
      _attachmentPointIndex = null;
      if (ToolInfo.all[tool]!.behavior != ToolBehavior.construction) {
        _construction = null;
        _constructionPreview = null;
        _constructionPointSources.clear();
      } else {
        _construction = ConstructionState(
          tool: tool,
          polygonSides: widget.polygonSides,
        );
        _constructionPreview = null;
        _constructionPointSources.clear();
      }
      _constPointPlaced = false;
      _constGroundPos = null;
      _constStartPoint = null;
      _constPlaneNormal = null;
      _constructionPreview = null;
    });
    if (sceneRolledBack && _liveController() == null) {
      _notifySceneChanged();
    }
    _boundController?.adoptSelection(
      null,
      null,
      source: MathCanvasChangeSource.host,
      selectedObjectIndex: null,
      selectedPointIndex: null,
    );
    if (notifyInstruction) {
      widget.onToolInstruction?.call(
        _construction?.currentInstruction ?? ToolInfo.all[tool]!.tooltip,
      );
    }
    if (selectedPoint == null && selectedObject == null) {
      widget.onSelectionChanged?.call(null);
    }
  }

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    final attachError = controller?.attach(
      this,
      (objects, requestId) =>
          _setObjectsFromController(controller, objects, requestId),
      cameraSetter: _setCameraFromController,
      projectionSetter: _setProjectionTypeFromController,
    );
    if (attachError != null) {
      if (attachError.category == MathCanvasErrorCategory.alreadyAttached &&
          controller != null) {
        _scheduleControllerAttachRetry(
          controller,
          validateInitialObjects: true,
        );
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(widget.controller, controller)) {
            controller?.reportError(attachError);
          }
        });
      }
    } else if (controller != null) {
      _boundController = controller;
    }
    final boundController = _boundController;
    final initialObjectsError = MathCanvas3DController.validateObjects(
      widget.initialObjects,
    );
    if (boundController != null) {
      if (initialObjectsError != null) {
        boundController.reportError(initialObjectsError);
      } else if (!boundController.hasObjects) {
        boundController.seedObjects(widget.initialObjects);
      } else if (widget.initialObjects.isNotEmpty &&
          !boundController.hasSameObjects(widget.initialObjects)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(widget.controller, boundController)) {
            boundController.reportError(
              const MathCanvasError(
                MathCanvasErrorCategory.invalidInput,
                'initialObjects conflicts with the controller objects.',
                field: 'initialObjects',
              ),
            );
          }
        });
      }
    }
    _objects.addAll(
      _boundController?.objects ??
          (initialObjectsError == null ? widget.initialObjects : const []),
    );
    if (_boundController != null) {
      _restoreControllerSelection(_boundController!);
    }
    _boundController?.markCanvasAdopted();
    _controlledObjectsAreFrozen = _boundController != null;
    final hasCommittedControllerCamera = _boundController?.hasCamera == true;
    final camera = hasCommittedControllerCamera
        ? _boundController!.committedCamera
        : widget.initialCamera;
    final cameraMaximumDistance = hasCommittedControllerCamera
        ? double.maxFinite
        : 1000.0;
    if (_isUsableCamera(
      camera,
      minimumDistance: 0.1,
      maximumDistance: cameraMaximumDistance,
    )) {
      _resetCamera = Camera3D(
        target: camera.target,
        distance: camera.distance.clamp(0.1, cameraMaximumDistance).toDouble(),
        theta: camera.theta,
        phi: camera.phi.clamp(-dart_math.pi * 0.49, dart_math.pi * 0.49),
      );
    } else {
      _boundController?.reportError(
        const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Initial camera values must be finite, distance must be positive, and position must differ from target.',
          field: 'initialCamera',
        ),
      );
    }
    if (_boundController != null) {
      _boundController!.seedCamera(_resetCamera);
      _boundController!.seedProjectionType(_projectionType);
      _resetCamera = _boundController!.committedCamera;
      _projectionType = _boundController!.committedProjectionType;
    }
    _cameraTarget = _resetCamera.target;
    _cameraDistance = _resetCamera.distance;
    _cameraTheta = _resetCamera.theta;
    _cameraPhi = _resetCamera.phi;
    // Initialize tool from widget, which also creates construction state
    _currentTool = widget.currentTool;
    if (ToolInfo.all[_currentTool]!.behavior == ToolBehavior.construction) {
      _construction = ConstructionState(
        tool: _currentTool,
        polygonSides: widget.polygonSides,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_isReady) {
        setState(() => _isReady = true);
        final controller = _boundController;
        controller?.publishInitialization(controller.objects);
        widget.onReady?.call();
      }
    });
  }

  @override
  void didUpdateWidget(MathCanvas3D oldWidget) {
    super.didUpdateWidget(oldWidget);
    _liveController();
    if (oldWidget.controller != widget.controller && _pointDragApplied) {
      final committedObjects = _boundController?.objects;
      if (committedObjects == null) {
        setState(() {
          _cancelPointDrag();
        });
      } else {
        setState(() {
          _objects
            ..clear()
            ..addAll(committedObjects);
          for (final dependency in _constructionDependencies.values) {
            for (
              var index = 0;
              index < dependency.sourcePointIndices.length;
              index++
            ) {
              final sourceIndex = dependency.sourcePointIndices[index];
              if (sourceIndex != null &&
                  sourceIndex >= 0 &&
                  sourceIndex < _objects.length) {
                dependency.points[index] = _objects[sourceIndex].point;
              }
            }
          }
          _objectsVersion++;
          _pointEditPointer = null;
          _pointBeforeDrag = null;
          _pointSceneBeforeDrag = null;
          _constructionPointsBeforeDrag = null;
          _pointDragAffectedIndices = null;
          _pointWasSelected = false;
          _pointMoved = false;
          _pointDragApplied = false;
        });
      }
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(this);
      _boundController = null;
      _controlledObjectsAreFrozen = false;
      final controller = widget.controller;
      if (controller != null) {
        final error = controller.attach(
          this,
          (objects, requestId) =>
              _setObjectsFromController(controller, objects, requestId),
          cameraSetter: _setCameraFromController,
          projectionSetter: _setProjectionTypeFromController,
        );
        if (error != null) {
          if (error.category == MathCanvasErrorCategory.alreadyAttached) {
            _scheduleControllerAttachRetry(controller);
          } else {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && identical(widget.controller, controller)) {
                controller.reportError(error);
              }
            });
          }
        } else {
          _boundController = controller;
          if (!controller.hasCamera) controller.seedCamera(camera);
          if (!controller.hasProjectionType) {
            controller.seedProjectionType(_projectionType);
          }
          _resetCamera = controller.committedCamera;
          _applyCamera(
            controller.committedCamera,
            notifyController: false,
            notifyViewport: false,
            minimumDistance: 0.1,
          );
          _projectionType = controller.committedProjectionType;
          final hadObjects = controller.hasObjects;
          if (!hadObjects) {
            controller.seedObjects(_objects);
            controller.adoptSelection(
              selectedObject,
              selectedPoint,
              source: MathCanvasChangeSource.initialization,
              notify: false,
              selectedObjectIndex: _selectedObjectIndex,
              selectedPointIndex: _selectedPointIndex,
            );
            controller.publishInitialization(controller.objects);
            setObjects(
              controller.objects,
              notify: false,
              preserveControllerSelection: true,
            );
          }
          if (hadObjects) {
            controller.requireCanvasAdoption();
            // Replace the outgoing scene before parent post-frame callbacks can
            // read relationship metadata and accidentally adopt it into this
            // newly bound controller.
            setObjects(
              controller.objects,
              notify: false,
              preserveControllerSelection: true,
            );
          }
          setState(() => _restoreControllerSelection(controller));
        }
      }
    }
    if (_currentTool != widget.currentTool) {
      setTool(widget.currentTool, notifyInstruction: false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onToolInstruction?.call(
            _construction?.currentInstruction ?? '',
          );
        }
      });
    } else if (widget.polygonSides != oldWidget.polygonSides &&
        widget.currentTool == ConstructionTool.regularPolygon) {
      _construction?.updatePolygonSides(widget.polygonSides);
      if (_constGroundPos != null && _constructionPreviewPoint != null) {
        _construction?.updatePreviewPoint(
          _constructionPreviewPoint!,
          workingPlaneNormal: _constPlaneNormal,
        );
      }
      _constructionPreview = _construction?.previewObject;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onToolInstruction?.call(
            _construction?.currentInstruction ?? '',
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _boundController?.detach(this);
    _construction = null;
    _focusNode.dispose();
    super.dispose();
  }

  // ==================================================================
  // Gesture handling
  // ==================================================================

  bool get _toolSupportsPointEditing =>
      _currentTool == ConstructionTool.move ||
      _currentTool == ConstructionTool.point;

  bool get _panModifierPressed {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight) ||
        keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight);
  }

  double _pointSelectionDistance(
    Object3D object,
    Offset position,
    Offset anchor,
  ) {
    final label = object.label;
    if (!object.isTextAnnotation || label == null) {
      return (anchor - position).distance;
    }
    final painter = TextPainter(
      text: TextSpan(text: label, style: const TextStyle(fontSize: 11)),
      textDirection: TextDirection.ltr,
    )..layout();
    final bounds = Rect.fromLTWH(
      anchor.dx,
      anchor.dy,
      painter.width,
      painter.height,
    );
    final closestPoint = Offset(
      position.dx.clamp(bounds.left, bounds.right).toDouble(),
      position.dy.clamp(bounds.top, bounds.bottom).toDouble(),
    );
    return (closestPoint - position).distance;
  }

  int? _hitPoint(Offset position) {
    int? nearest;
    var distance = 20.0;
    var nearestDepth = double.infinity;
    final projection = _currentProjection();
    for (var i = _objects.length - 1; i >= 0; i--) {
      final object = _objects[i];
      if (!object.visible ||
          object.type != Object3DType.point ||
          object.opacity <= 0 ||
          ((object.color >> 24) & 0xFF) == 0)
        continue;
      final screen = worldToScreen(object.point, camera, projection);
      if (!screen.x.isFinite || !screen.y.isFinite || !screen.z.isFinite) {
        continue;
      }
      if (_projectionType == ProjectionType.perspective &&
          (screen.z < projection.near || screen.z > projection.far)) {
        continue;
      }
      if (_projectionType == ProjectionType.perspective &&
          (object.point - camera.position).dot(
                (_cameraTarget - camera.position).normalized(),
              ) <=
              0)
        continue;
      final gap = _pointSelectionDistance(
        object,
        position,
        Offset(screen.x, screen.y),
      );
      if (gap >= 20 ||
          _isPointOccludedByOpaqueSurface(
            object.point,
            screenPosition: object.isTextAnnotation ? position : null,
          )) {
        continue;
      }
      final overlapsNearest =
          (gap - distance).abs() <= _hitScreenDistanceTieTolerance;
      if (nearest == null ||
          gap < distance - _hitScreenDistanceTieTolerance ||
          (overlapsNearest &&
              (screen.z < nearestDepth ||
                  (screen.z == nearestDepth && gap < distance)))) {
        nearest = i;
        distance = gap;
        nearestDepth = screen.z;
      }
    }
    return nearest;
  }

  bool _isPointOccludedByOpaqueSurface(
    Point3D point, {
    Offset? screenPosition,
    Map<Object3D, Set<int>>? candidateSupportTriangles,
  }) {
    final projection = _currentProjection();
    final projectedPoint = worldToScreen(point, camera, projection);
    if (!projectedPoint.x.isFinite ||
        !projectedPoint.y.isFinite ||
        !projectedPoint.z.isFinite) {
      return false;
    }
    final ray = _screenRay(
      screenPosition?.dx ?? projectedPoint.x,
      screenPosition?.dy ?? projectedPoint.y,
    );

    for (final object in _objects) {
      if (!object.visible ||
          (object.type != Object3DType.surface &&
              object.type != Object3DType.polyhedron) ||
          (((object.color >> 24) & 0xFF) / 255.0) * object.opacity < 0.999) {
        continue;
      }
      for (var i = 0; i + 2 < object.indices.length; i += 3) {
        if (candidateSupportTriangles?[object]?.contains(i) == true) {
          continue;
        }
        final ia = object.indices[i];
        final ib = object.indices[i + 1];
        final ic = object.indices[i + 2];
        if (ia < 0 ||
            ia >= object.vertices.length ||
            ib < 0 ||
            ib >= object.vertices.length ||
            ic < 0 ||
            ic >= object.vertices.length) {
          continue;
        }
        final a = object.vertices[ia];
        final b = object.vertices[ib];
        final c = object.vertices[ic];
        final normal = _normalizedTriangleNormal(a, b, c);
        if (normal == null) continue;
        final hit = intersectRayPlane(
          ray,
          point: a,
          normal: normal,
          allowBehind: projection.type == ProjectionType.parallel,
        );
        if (hit == null) {
          continue;
        }
        final hitDepth = worldToScreen(hit, camera, projection).z;
        if (!hitDepth.isFinite || hitDepth >= projectedPoint.z - 1e-8) {
          continue;
        }
        if (projection.type == ProjectionType.perspective &&
            (hitDepth < projection.near || hitDepth > projection.far)) {
          continue;
        }
        if (_pointInTriangle3D(hit, a, b, c)) return true;
      }
    }
    return false;
  }

  int? _hitObjectIndex(
    Offset position, {
    bool includeHidden = false,
    bool includeTransparent = false,
  }) {
    final projection = _currentProjection(includeHidden: includeHidden);
    final ray = _screenRay(position.dx, position.dy);
    var nearestIndex = -1;
    var nearestDistance = 24.0;
    var nearestDepth = double.infinity;

    Offset screen(Point3D point) {
      final projected = worldToScreen(point, camera, projection);
      return Offset(projected.x, projected.y);
    }

    double depthAt(Point3D point) => worldToScreen(point, camera, projection).z;

    double segmentDistance(Offset point, Offset a, Offset b) {
      final direction = b - a;
      final lengthSquared = direction.distanceSquared;
      if (lengthSquared < 1e-9) return (point - a).distance;
      final t =
          (((point - a).dx * direction.dx + (point - a).dy * direction.dy) /
                  lengthSquared)
              .clamp(0.0, 1.0)
              .toDouble();
      return (point - (a + direction * t)).distance;
    }

    double depthOnSegmentAtScreen(
      Offset point,
      Point3D start,
      Point3D end,
      double startDepth,
      double endDepth,
    ) {
      final screenStart = screen(start);
      final screenEnd = screen(end);
      final screenDirection = screenEnd - screenStart;
      final screenLengthSquared = screenDirection.distanceSquared;
      var fraction = screenLengthSquared < 1e-9
          ? 0.0
          : (((point - screenStart).dx * screenDirection.dx +
                        (point - screenStart).dy * screenDirection.dy) /
                    screenLengthSquared)
                .clamp(0.0, 1.0)
                .toDouble();
      if (projection.type == ProjectionType.perspective &&
          startDepth > 0 &&
          endDepth > 0) {
        fraction =
            fraction *
            startDepth /
            ((1 - fraction) * endDepth + fraction * startDepth);
      }
      return startDepth + (endDepth - startDepth) * fraction;
    }

    bool isVisibleDepth(double depth) =>
        depth.isFinite &&
        (projection.type == ProjectionType.parallel ||
            (depth >= projection.near && depth <= projection.far));

    bool insideTriangle(Offset point, Offset a, Offset b, Offset c) {
      final d1 =
          (point.dx - b.dx) * (a.dy - b.dy) + (a.dx - b.dx) * (point.dy - b.dy);
      final d2 =
          (point.dx - c.dx) * (b.dy - c.dy) + (b.dx - c.dx) * (point.dy - c.dy);
      final d3 =
          (point.dx - a.dx) * (c.dy - a.dy) + (c.dx - a.dx) * (point.dy - a.dy);
      final hasNegative = d1 < 0 || d2 < 0 || d3 < 0;
      final hasPositive = d1 > 0 || d2 > 0 || d3 > 0;
      return !(hasNegative && hasPositive);
    }

    for (var i = _objects.length - 1; i >= 0; i--) {
      final object = _objects[i];
      if ((!object.visible && !includeHidden) ||
          (!includeTransparent &&
              (object.opacity <= 0 || ((object.color >> 24) & 0xFF) == 0))) {
        continue;
      }
      var distance = double.infinity;
      var hitDepth = switch (object.type) {
        Object3DType.point => depthAt(object.point),
        Object3DType.line => depthAt(object.pointA.midpoint(object.pointB)),
        Object3DType.vector => depthAt(object.point + object.vector * 0.5),
        Object3DType.curve => double.infinity,
        Object3DType.surface || Object3DType.polyhedron => double.infinity,
        Object3DType.sphere => depthAt(object.sphereCenter),
        Object3DType.plane => double.infinity,
      };
      switch (object.type) {
        case Object3DType.point:
          distance =
              _isPointOccludedByOpaqueSurface(
                object.point,
                screenPosition: object.isTextAnnotation ? position : null,
              )
              ? double.infinity
              : _pointSelectionDistance(object, position, screen(object.point));
        case Object3DType.line:
          final clipped = clipLineToView(object, camera, projection);
          if (clipped.length == 2) {
            final startDepth = depthAt(clipped[0]);
            final endDepth = depthAt(clipped[1]);
            distance = segmentDistance(
              position,
              screen(clipped[0]),
              screen(clipped[1]),
            );
            hitDepth = depthOnSegmentAtScreen(
              position,
              clipped[0],
              clipped[1],
              startDepth,
              endDepth,
            );
          }
        case Object3DType.vector:
          final clipped = clipLineToView(
            Object3D.line(
              object.point,
              object.point + object.vector,
              lineKind: Line3DKind.segment,
            ),
            camera,
            projection,
          );
          if (clipped.length == 2) {
            final startDepth = depthAt(clipped[0]);
            final endDepth = depthAt(clipped[1]);
            distance = segmentDistance(
              position,
              screen(clipped[0]),
              screen(clipped[1]),
            );
            hitDepth = depthOnSegmentAtScreen(
              position,
              clipped[0],
              clipped[1],
              startDepth,
              endDepth,
            );
          }
        case Object3DType.curve:
          for (var j = 1; j < object.vertices.length; j++) {
            if (object.curveStarts.contains(j)) continue;
            final clipped = clipLineToView(
              Object3D.line(
                object.vertices[j - 1],
                object.vertices[j],
                lineKind: Line3DKind.segment,
              ),
              camera,
              projection,
            );
            if (clipped.length != 2) continue;
            final start = clipped[0];
            final end = clipped[1];
            final startProjection = worldToScreen(start, camera, projection);
            final endProjection = worldToScreen(end, camera, projection);
            if (!startProjection.x.isFinite ||
                !startProjection.y.isFinite ||
                !startProjection.z.isFinite ||
                !endProjection.x.isFinite ||
                !endProjection.y.isFinite ||
                !endProjection.z.isFinite) {
              continue;
            }
            final screenStart = Offset(startProjection.x, startProjection.y);
            final screenDirection = Offset(
              endProjection.x - startProjection.x,
              endProjection.y - startProjection.y,
            );
            final screenLengthSquared = screenDirection.distanceSquared;
            final screenOffset = position - screenStart;
            var fraction = screenLengthSquared < 1e-9
                ? 0.0
                : ((screenOffset.dx * screenDirection.dx +
                              screenOffset.dy * screenDirection.dy) /
                          screenLengthSquared)
                      .clamp(0.0, 1.0)
                      .toDouble();
            if (projection.type == ProjectionType.perspective &&
                startProjection.z > 0 &&
                endProjection.z > 0) {
              fraction =
                  fraction *
                  startProjection.z /
                  ((1 - fraction) * endProjection.z +
                      fraction * startProjection.z);
            }
            final candidate = start + (end - start) * fraction;
            final candidateDistance = (screen(candidate) - position).distance;
            final candidateDepth = depthAt(candidate);
            if (candidateDistance < distance ||
                ((candidateDistance - distance).abs() <=
                        _hitScreenDistanceTieTolerance &&
                    candidateDepth < hitDepth)) {
              distance = candidateDistance;
              hitDepth = candidateDepth;
            }
          }
        case Object3DType.surface:
        case Object3DType.polyhedron:
          for (var j = 0; j + 2 < object.indices.length; j += 3) {
            final ia = object.indices[j];
            final ib = object.indices[j + 1];
            final ic = object.indices[j + 2];
            if (ia >= 0 &&
                ib >= 0 &&
                ic >= 0 &&
                ia < object.vertices.length &&
                ib < object.vertices.length &&
                ic < object.vertices.length) {
              final a = object.vertices[ia];
              final b = object.vertices[ib];
              final c = object.vertices[ic];
              final normal = _normalizedTriangleNormal(a, b, c);
              if (normal == null) continue;
              final clipped = _clipPolygonToDepthRange(
                [a, b, c],
                camera,
                projection,
              );
              if (clipped.length < 3) continue;
              final projected = clipped.map(screen).toList();
              final projectedDepths = clipped.map(depthAt).toList();
              var insideClippedTriangle = false;
              for (var fan = 1; fan + 1 < projected.length; fan++) {
                if (insideTriangle(
                  position,
                  projected[0],
                  projected[fan],
                  projected[fan + 1],
                )) {
                  insideClippedTriangle = true;
                  break;
                }
              }
              if (insideClippedTriangle) {
                final hit = intersectRayPlane(
                  ray,
                  point: a,
                  normal: normal,
                  allowBehind: projection.type == ProjectionType.parallel,
                );
                if (hit != null && _pointInTriangle3D(hit, a, b, c)) {
                  final candidateDepth = depthAt(hit);
                  if (isVisibleDepth(candidateDepth)) {
                    distance = 0;
                    hitDepth = dart_math
                        .min(hitDepth, candidateDepth)
                        .toDouble();
                  }
                }
                continue;
              }
              for (var edge = 0; edge < projected.length; edge++) {
                final next = (edge + 1) % projected.length;
                final edgeDistance = segmentDistance(
                  position,
                  projected[edge],
                  projected[next],
                );
                final edgeDepth = depthOnSegmentAtScreen(
                  position,
                  clipped[edge],
                  clipped[next],
                  projectedDepths[edge],
                  projectedDepths[next],
                );
                if (edgeDistance < distance && isVisibleDepth(edgeDepth)) {
                  distance = edgeDistance;
                  hitDepth = edgeDepth;
                }
              }
            }
          }
        case Object3DType.sphere:
          final sphereHit = _sphereIntersectionAtScreen(
            object,
            position,
            projection,
          );
          if (sphereHit != null) {
            distance = 0;
            hitDepth = depthAt(sphereHit);
          } else {
            final center = screen(object.sphereCenter);
            final radius = object.sphereRadius.abs();
            final view = camera.viewMatrix();
            final right = Vector3D(view[0], view[4], view[8]);
            final up = Vector3D(view[1], view[5], view[9]);
            final horizontalRadius = dart_math.max(
              (screen(object.sphereCenter + right * radius) - center).distance,
              (screen(object.sphereCenter + right * -radius) - center).distance,
            );
            final verticalRadius = dart_math.max(
              (screen(object.sphereCenter + up * radius) - center).distance,
              (screen(object.sphereCenter + up * -radius) - center).distance,
            );
            final projectedRadius = dart_math.max(
              horizontalRadius,
              verticalRadius,
            );
            final centerDistance = (center - position).distance;
            hitDepth = depthAt(_pointOnSphereAtScreen(object, position));
            distance = centerDistance <= projectedRadius + 12
                ? dart_math
                      .max(0.0, centerDistance - projectedRadius)
                      .toDouble()
                : double.infinity;
          }
        case Object3DType.plane:
          final equation = _normalizedPlaneEquation(object);
          if (equation != null) {
            final hit = intersectRayPlane(
              ray,
              point: equation.origin,
              normal: equation.normal,
              allowBehind: projection.type == ProjectionType.parallel,
            );
            if (hit != null && _withinRenderedPlaneGrid(object, hit)) {
              distance = 0;
              hitDepth = depthAt(hit);
            }
          }
      }
      final overlapsNearest =
          (distance - nearestDistance).abs() <= _hitScreenDistanceTieTolerance;
      final pointWinsMarkerOverlap =
          nearestIndex >= 0 &&
          object.type == Object3DType.point &&
          _objects[nearestIndex].type != Object3DType.point &&
          distance <= _pointMarkerRadius &&
          (hitDepth - nearestDepth).abs() <= _hitDepthTieTolerance;
      final nearestPointWinsMarkerOverlap =
          nearestIndex >= 0 &&
          _objects[nearestIndex].type == Object3DType.point &&
          object.type != Object3DType.point &&
          nearestDistance <= _pointMarkerRadius &&
          (hitDepth - nearestDepth).abs() <= _hitDepthTieTolerance;
      if (distance < 24 &&
          isVisibleDepth(hitDepth) &&
          !nearestPointWinsMarkerOverlap &&
          (nearestIndex < 0 ||
              distance < nearestDistance - _hitScreenDistanceTieTolerance ||
              (overlapsNearest &&
                  (hitDepth < nearestDepth ||
                      (hitDepth == nearestDepth &&
                          distance < nearestDistance))) ||
              pointWinsMarkerOverlap)) {
        nearestDistance = distance;
        nearestDepth = hitDepth;
        nearestIndex = i;
      }
    }
    return nearestIndex < 0 ? null : nearestIndex;
  }

  Point3D? _sphereIntersectionAtScreen(
    Object3D sphere,
    Offset position,
    Projection3D projection,
  ) {
    final ray = _screenRay(position.dx, position.dy);
    final center = sphere.sphereCenter;
    final radius = sphere.sphereRadius.abs();
    if (!radius.isFinite) return null;
    final centerToRay = center - ray.origin;
    final alongRay = centerToRay.dot(ray.direction);
    final closest = ray.origin + ray.direction * alongRay;
    final radial = closest - center;
    final distanceToRay = radial.magnitude;
    if (!distanceToRay.isFinite || distanceToRay > radius) return null;
    final offset = dart_math.sqrt(
      dart_math.max(0.0, radius * radius - distanceToRay * distanceToRay),
    );
    Point3D? nearest;
    var nearestDepth = double.infinity;
    for (final rayDistance in [alongRay - offset, alongRay + offset]) {
      if (!rayDistance.isFinite ||
          (projection.type == ProjectionType.perspective && rayDistance < 0)) {
        continue;
      }
      final candidate = ray.pointAt(rayDistance);
      final depth = worldToScreen(candidate, camera, projection).z;
      if (!depth.isFinite ||
          (projection.type == ProjectionType.perspective &&
              (depth < projection.near || depth > projection.far))) {
        continue;
      }
      if (depth < nearestDepth) {
        nearest = candidate;
        nearestDepth = depth;
      }
    }
    return nearest;
  }

  Point3D _pointOnSphereAtScreen(Object3D sphere, Offset position) {
    final hit = _sphereIntersectionAtScreen(
      sphere,
      position,
      _currentProjection(),
    );
    if (hit != null) return hit;
    final ray = _screenRay(position.dx, position.dy);
    final center = sphere.sphereCenter;
    final radius = sphere.sphereRadius.abs();
    final centerToRay = center - ray.origin;
    final alongRay = centerToRay.dot(ray.direction);
    final closest = ray.origin + ray.direction * alongRay;
    final radial = closest - center;
    final distanceToRay = radial.magnitude;
    if (distanceToRay > 0) return center + radial * (radius / distanceToRay);
    return center + ray.direction * -radius;
  }

  Point3D? _pointOnMeshAtScreen(Object3D mesh, Offset position) {
    final ray = _screenRay(position.dx, position.dy);
    final projection = _currentProjection();
    Point3D? nearest;
    var nearestDistance = double.infinity;
    for (var i = 0; i + 2 < mesh.indices.length; i += 3) {
      final ia = mesh.indices[i];
      final ib = mesh.indices[i + 1];
      final ic = mesh.indices[i + 2];
      if (ia < 0 ||
          ia >= mesh.vertices.length ||
          ib < 0 ||
          ib >= mesh.vertices.length ||
          ic < 0 ||
          ic >= mesh.vertices.length) {
        continue;
      }
      final a = mesh.vertices[ia];
      final b = mesh.vertices[ib];
      final c = mesh.vertices[ic];
      final normal = _normalizedTriangleNormal(a, b, c);
      if (normal == null) continue;
      final hit = intersectRayPlane(
        ray,
        point: a,
        normal: normal,
        allowBehind: _projectionType == ProjectionType.parallel,
      );
      if (hit == null || !_pointInTriangle3D(hit, a, b, c)) continue;
      final hitDepth = worldToScreen(hit, camera, projection).z;
      if (!hitDepth.isFinite ||
          (projection.type == ProjectionType.perspective &&
              (hitDepth < projection.near || hitDepth > projection.far))) {
        continue;
      }
      final distance = (hit - ray.origin).dot(ray.direction);
      if ((_projectionType == ProjectionType.parallel || distance >= 0) &&
          distance < nearestDistance) {
        nearest = hit;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  Point3D _constrainPointToObject(Point3D point, Object3D object) {
    if (object.type == Object3DType.point) return object.point;
    if (object.type == Object3DType.sphere) {
      final direction = (point - object.sphereCenter).normalized();
      return object.sphereCenter +
          (direction.magnitude == 0 ? Vector3D.unitX : direction) *
              object.sphereRadius.abs();
    }
    if (object.type == Object3DType.plane) {
      final equation = _normalizedPlaneEquation(object);
      if (equation != null) {
        final signedOffset =
            (point - equation.origin).dot(equation.normal) /
            equation.normalSquared;
        return point + equation.normal * -signedOffset;
      }
    }
    if (object.type == Object3DType.line ||
        object.type == Object3DType.vector) {
      final a = object.type == Object3DType.vector
          ? object.point
          : object.pointA;
      final b = object.type == Object3DType.vector
          ? object.point + object.vector
          : object.pointB;
      final direction = b - a;
      final lengthSquared = direction.dot(direction);
      if (direction.x == 0 && direction.y == 0 && direction.z == 0) return a;
      var t = (point - a).dot(direction) / lengthSquared;
      if (object.type == Object3DType.vector ||
          object.lineKind == Line3DKind.segment) {
        t = t.clamp(0.0, 1.0).toDouble();
      } else if (object.lineKind == Line3DKind.ray) {
        t = dart_math.max(0.0, t).toDouble();
      }
      return a + direction * t;
    }
    if ((object.type == Object3DType.surface ||
            object.type == Object3DType.polyhedron) &&
        object.indices.length >= 3) {
      var nearest = point;
      var found = false;
      for (var i = 0; i + 2 < object.indices.length; i += 3) {
        final ia = object.indices[i];
        final ib = object.indices[i + 1];
        final ic = object.indices[i + 2];
        if (ia < 0 ||
            ib < 0 ||
            ic < 0 ||
            ia >= object.vertices.length ||
            ib >= object.vertices.length ||
            ic >= object.vertices.length)
          continue;
        final candidate = _closestPointOnTriangle(
          point,
          object.vertices[ia],
          object.vertices[ib],
          object.vertices[ic],
        );
        if (!candidate.x.isFinite ||
            !candidate.y.isFinite ||
            !candidate.z.isFinite) {
          continue;
        }
        if (!found || _isCloserTo(point, candidate, nearest)) {
          nearest = candidate;
          found = true;
        }
      }
      if (found) return nearest;
    }
    if (object.vertices.length >= 2) {
      var nearest = object.vertices.first;
      for (var i = 1; i < object.vertices.length; i++) {
        if (object.type == Object3DType.curve &&
            object.curveStarts.contains(i)) {
          continue;
        }
        final candidate = _closestPointOnSegment(
          point,
          object.vertices[i - 1],
          object.vertices[i],
        );
        if (_isCloserTo(point, candidate, nearest)) {
          nearest = candidate;
        }
      }
      if (object.type == Object3DType.curve && object.conic != null) {
        return _projectPointOntoConic(object.conic!, nearest) ?? nearest;
      }
      return nearest;
    }
    return point;
  }

  Point3D _pointOnObjectAtScreen(
    Object3D object,
    Offset position,
    Point3D fallbackPoint,
  ) {
    switch (object.type) {
      case Object3DType.point:
        return object.point;
      case Object3DType.sphere:
        return _pointOnSphereAtScreen(object, position);
      case Object3DType.surface:
      case Object3DType.polyhedron:
        return _pointOnMeshAtScreen(object, position) ??
            _constrainPointToObject(fallbackPoint, object);
      case Object3DType.plane:
        final equation = _normalizedPlaneEquation(object);
        if (equation != null) {
          final hit = intersectRayPlane(
            _screenRay(position.dx, position.dy),
            point: equation.origin,
            normal: equation.normal,
            allowBehind: _projectionType == ProjectionType.parallel,
          );
          if (hit != null) return hit;
        }
        return _constrainPointToObject(fallbackPoint, object);
      case Object3DType.line:
      case Object3DType.vector:
        return _pointOnLineAtScreen(object, position);
      case Object3DType.curve:
        return _pointOnCurveAtScreen(object, position) ??
            _constrainPointToObject(fallbackPoint, object);
    }
  }

  Point3D _pointOnLineAtScreen(Object3D object, Offset position) {
    final start = object.type == Object3DType.vector
        ? object.point
        : object.pointA;
    final direction = object.type == Object3DType.vector
        ? object.vector
        : object.pointB - object.pointA;
    final lengthSquared = direction.dot(direction);
    if (direction.x == 0 && direction.y == 0 && direction.z == 0) return start;

    final ray = _screenRay(position.dx, position.dy);
    final rayLengthSquared = ray.direction.dot(ray.direction);
    final directionDot = ray.direction.dot(direction);
    final offset = ray.origin - start;
    final rayOffset = ray.direction.dot(offset);
    final lineOffset = direction.dot(offset);
    final denominator =
        rayLengthSquared * lengthSquared - directionDot * directionDot;
    var parameter =
        denominator.abs() <= rayLengthSquared * lengthSquared * 1e-12
        ? lineOffset / lengthSquared
        : (rayLengthSquared * lineOffset - directionDot * rayOffset) /
              denominator;

    double clampToLine(double value) {
      if (object.type == Object3DType.vector ||
          object.lineKind == Line3DKind.segment) {
        return value.clamp(0.0, 1.0).toDouble();
      }
      if (object.lineKind == Line3DKind.ray) {
        return dart_math.max(0.0, value).toDouble();
      }
      return value;
    }

    parameter = clampToLine(parameter);
    final rayParameter =
        (directionDot * parameter - rayOffset) / rayLengthSquared;
    if (_projectionType == ProjectionType.perspective && rayParameter < 0) {
      parameter = clampToLine(lineOffset / lengthSquared);
    }
    return start + direction * parameter;
  }

  Point3D? _pointOnCurveAtScreen(Object3D object, Offset position) {
    final projection = _currentProjection();
    Point3D? nearest;
    var nearestDistance = double.infinity;
    var nearestDepth = double.infinity;
    for (var i = 1; i < object.vertices.length; i++) {
      if (object.curveStarts.contains(i)) continue;
      final clipped = clipLineToView(
        Object3D.line(
          object.vertices[i - 1],
          object.vertices[i],
          lineKind: Line3DKind.segment,
        ),
        camera,
        projection,
      );
      if (clipped.length != 2) continue;
      final start = clipped[0];
      final end = clipped[1];
      final startScreen = worldToScreen(start, camera, projection);
      final endScreen = worldToScreen(end, camera, projection);
      if (!startScreen.x.isFinite ||
          !startScreen.y.isFinite ||
          !startScreen.z.isFinite ||
          !endScreen.x.isFinite ||
          !endScreen.y.isFinite ||
          !endScreen.z.isFinite) {
        continue;
      }
      final screenDirection = Offset(
        endScreen.x - startScreen.x,
        endScreen.y - startScreen.y,
      );
      final screenLengthSquared = screenDirection.distanceSquared;
      final screenOffset = position - Offset(startScreen.x, startScreen.y);
      final fraction = screenLengthSquared < 1e-12
          ? 0.0
          : ((screenOffset.dx * screenDirection.dx +
                        screenOffset.dy * screenDirection.dy) /
                    screenLengthSquared)
                .clamp(0.0, 1.0)
                .toDouble();
      var worldFraction = fraction;
      if (projection.type == ProjectionType.perspective &&
          startScreen.z > 0 &&
          endScreen.z > 0) {
        worldFraction =
            fraction *
            startScreen.z /
            ((1 - fraction) * endScreen.z + fraction * startScreen.z);
      }
      final candidate = start + (end - start) * worldFraction;
      final pointOnCurve = object.conic == null
          ? candidate
          : _projectPointOntoConic(object.conic!, candidate) ?? candidate;
      final candidateScreen = worldToScreen(pointOnCurve, camera, projection);
      if (!candidateScreen.x.isFinite ||
          !candidateScreen.y.isFinite ||
          !candidateScreen.z.isFinite ||
          (projection.type == ProjectionType.perspective &&
              (candidateScreen.z < projection.near ||
                  candidateScreen.z > projection.far))) {
        continue;
      }
      final distance =
          (Offset(candidateScreen.x, candidateScreen.y) - position).distance;
      if (!distance.isFinite) continue;
      if (distance < nearestDistance - _hitScreenDistanceTieTolerance ||
          ((distance - nearestDistance).abs() <=
                  _hitScreenDistanceTieTolerance &&
              candidateScreen.z < nearestDepth)) {
        nearest = pointOnCurve;
        nearestDistance = distance;
        nearestDepth = candidateScreen.z;
      }
    }
    return nearest;
  }

  Point3D _closestPointOnSegment(Point3D point, Point3D a, Point3D b) {
    final direction = b - a;
    final scale = dart_math.max(
      direction.x.abs(),
      dart_math.max(direction.y.abs(), direction.z.abs()),
    );
    if (scale == 0) return a;
    final scaledDirection = Vector3D(
      direction.x / scale,
      direction.y / scale,
      direction.z / scale,
    );
    final offset = point - a;
    final t =
        (offset.dot(scaledDirection) /
                scale /
                scaledDirection.dot(scaledDirection))
            .clamp(0.0, 1.0)
            .toDouble();
    return a + direction * t;
  }

  double _projectionDistance(Point3D a, Point3D b) {
    final d = a - b;
    final scale = dart_math.max(d.x.abs(), dart_math.max(d.y.abs(), d.z.abs()));
    if (scale == 0 || !scale.isFinite) return scale;
    final x = d.x / scale;
    final y = d.y / scale;
    final z = d.z / scale;
    return scale * dart_math.sqrt(x * x + y * y + z * z);
  }

  bool _isCloserTo(Point3D point, Point3D candidate, Point3D nearest) {
    final candidateDistance = _projectionDistance(point, candidate);
    final nearestDistance = _projectionDistance(point, nearest);
    if (candidateDistance != nearestDistance) {
      return candidateDistance < nearestDistance;
    }
    final difference = candidate - nearest;
    final scale = dart_math.max(
      difference.x.abs(),
      dart_math.max(difference.y.abs(), difference.z.abs()),
    );
    if (scale == 0 || !scale.isFinite) return false;
    final fromCandidate = point - candidate;
    final fromNearest = point - nearest;
    final offsetScale = dart_math.max(
      dart_math.max(fromCandidate.x.abs(), fromNearest.x.abs()),
      dart_math.max(
        dart_math.max(fromCandidate.y.abs(), fromNearest.y.abs()),
        dart_math.max(fromCandidate.z.abs(), fromNearest.z.abs()),
      ),
    );
    final divisor = offsetScale > 8e307 ? 2.0 : 1.0;
    return (difference.x / scale) *
                (fromCandidate.x / divisor + fromNearest.x / divisor) +
            (difference.y / scale) *
                (fromCandidate.y / divisor + fromNearest.y / divisor) +
            (difference.z / scale) *
                (fromCandidate.z / divisor + fromNearest.z / divisor) >
        0;
  }

  Point3D _closestPointOnTriangle(
    Point3D point,
    Point3D a,
    Point3D b,
    Point3D c,
  ) {
    final ab = b - a;
    final ac = c - a;
    if (_normalizedTriangleNormal(a, b, c) == null) {
      final candidates = [
        a,
        b,
        c,
        _closestPointOnSegment(point, a, b),
        _closestPointOnSegment(point, b, c),
        _closestPointOnSegment(point, c, a),
      ];
      return candidates.reduce(
        (nearest, candidate) =>
            _isCloserTo(point, candidate, nearest) ? candidate : nearest,
      );
    }
    final ap = point - a;
    final d1 = ab.dot(ap);
    final d2 = ac.dot(ap);
    if (d1 <= 0 && d2 <= 0) return a;

    final bp = point - b;
    final d3 = ab.dot(bp);
    final d4 = ac.dot(bp);
    if (d3 >= 0 && d4 <= d3) return b;

    final vc = d1 * d4 - d3 * d2;
    if (vc <= 0 && d1 >= 0 && d3 <= 0) {
      return a + ab * (d1 / (d1 - d3));
    }

    final cp = point - c;
    final d5 = ab.dot(cp);
    final d6 = ac.dot(cp);
    if (d6 >= 0 && d5 <= d6) return c;

    final vb = d5 * d2 - d1 * d6;
    if (vb <= 0 && d2 >= 0 && d6 <= 0) {
      return a + ac * (d2 / (d2 - d6));
    }

    final va = d3 * d6 - d5 * d4;
    if (va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0) {
      final t = (d4 - d3) / (d4 - d3 + d5 - d6);
      return b + (c - b) * t;
    }

    final inverseSum = 1 / (va + vb + vc);
    final v = vb * inverseSum;
    final w = vc * inverseSum;
    return a + ab * v + ac * w;
  }

  void _performObjectAction(Offset position) {
    final tool = _currentTool;
    final index = _hitObjectIndex(
      position,
      includeHidden: tool == ConstructionTool.showHideObject,
      includeTransparent: tool == ConstructionTool.showHideObject,
    );
    if (index == null) return;
    var sceneChanged = false;
    VoidCallback? beforeSceneCallbacks;
    void instruction(String message, {bool afterSceneChange = false}) {
      if (afterSceneChange) {
        beforeSceneCallbacks = () => widget.onToolInstruction?.call(message);
      } else {
        widget.onToolInstruction?.call(message);
      }
    }

    switch (tool) {
      case ConstructionTool.deleteObject:
        _removeObjectAt(index, notify: false);
        sceneChanged = true;
      case ConstructionTool.showHideObject:
        setState(() {
          _objects[index] = _objects[index].copyWith(
            visible: !_objects[index].visible,
          );
          _objectsVersion++;
        });
        beforeSceneCallbacks = widget.onObjectVisibilityToggled;
        sceneChanged = true;
      case ConstructionTool.volume:
        final volume = _objectVolume(_objects[index]);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: _error(
              volume == null
                  ? '该对象不是封闭立体，无法测量体积'
                  : '${_displayLabel(_objects[index]) ?? _label('对象')} · ${_label('体积')} ${volume.toStringAsFixed(3)}',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      case ConstructionTool.intersectionPoint:
        if (_pointIntersectionSourceIndex == null) {
          _pointIntersectionSourceIndex = index;
          widget.onToolInstruction?.call('再点击第二个相交对象');
        } else {
          final first = _objects[_pointIntersectionSourceIndex!];
          final points = _createIntersectionPoints(first, _objects[index]);
          _pointIntersectionSourceIndex = null;
          if (points.isEmpty) {
            ScaffoldMessenger.maybeOf(context)
                ?.showSnackBar(SnackBar(content: _error('这两个对象没有可显示的离散交点')));
          } else {
            for (final point in points) {
              sceneChanged =
                  _appendCreatedObject(
                    Object3D.point(point, color: 0xFFD81B60),
                    notify: false,
                  ) ||
                  sceneChanged;
            }
          }
          instruction(
            ToolInfo.all[tool]!.tooltip,
            afterSceneChange: sceneChanged,
          );
        }
      case ConstructionTool.tangentLine:
      case ConstructionTool.polarDiameter:
        sceneChanged = _performConicLineAction(
          index,
          tangent: tool == ConstructionTool.tangentLine,
          reportInstruction: instruction,
        );
      case ConstructionTool.intersectionCurve:
        if (_intersectionSourceIndex == null) {
          _intersectionSourceIndex = index;
          widget.onToolInstruction?.call('再点击与之相交的平面或球面');
        } else {
          final first = _objects[_intersectionSourceIndex!];
          final intersection = _createIntersectionCurve(first, _objects[index]);
          _intersectionSourceIndex = null;
          if (intersection != null) {
            sceneChanged = _appendCreatedObject(intersection, notify: false);
          } else {
            ScaffoldMessenger.maybeOf(context)
                ?.showSnackBar(SnackBar(content: _error('这两个对象没有可显示的交线')));
          }
          instruction(
            ToolInfo.all[tool]!.tooltip,
            afterSceneChange: sceneChanged,
          );
        }
      case ConstructionTool.copyStyle:
        if (_styleSourceIndex == null) {
          _styleSourceIndex = index;
          widget.onToolInstruction?.call('再点击目标对象');
        } else {
          final source = _objects[_styleSourceIndex!];
          final target = _objects[index];
          if (target.color != source.color ||
              target.opacity != source.opacity) {
            setState(() {
              _objects[index] = target.copyWith(
                color: source.color,
                opacity: source.opacity,
              );
              _objectsVersion++;
            });
            sceneChanged = true;
          }
          _styleSourceIndex = null;
          instruction(
            ToolInfo.all[tool]!.tooltip,
            afterSceneChange: sceneChanged,
          );
        }
      case ConstructionTool.attachDetachPoint:
        if (_attachmentPointIndex != null) {
          if (_attachmentPointIndex == index) {
            _attachmentPointIndex = null;
            widget.onToolInstruction?.call('已取消附着');
          } else if (_wouldCreateAttachmentCycle(
            _attachmentPointIndex!,
            index,
          )) {
            _attachmentPointIndex = null;
            widget.onToolInstruction?.call('附着关系不能形成循环');
          } else {
            setState(() {
              final pointIndex = _attachmentPointIndex!;
              final point = _objects[pointIndex];
              _objects[pointIndex] = point.copyWith(
                point: _constrainPointToObject(point.point, _objects[index]),
              );
              _pointAttachments[pointIndex] = index;
              _propagateConstructionAndAttachmentMoves(pointIndex);
              _attachmentPointIndex = null;
              _objectsVersion++;
            });
            sceneChanged = true;
            instruction('点已附着到对象', afterSceneChange: true);
          }
        } else if (_objects[index].type == Object3DType.point) {
          if (_pointAttachments.containsKey(index)) {
            setState(() {
              _pointAttachments.remove(index);
              _objectsVersion++;
            });
            sceneChanged = true;
            instruction('点已脱离对象', afterSceneChange: true);
          } else if (_attachmentPointIndex == null) {
            _attachmentPointIndex = index;
            widget.onToolInstruction?.call('再点击要附着到的对象');
          }
        }
      case ConstructionTool.unfoldNet:
        final unfolded = _unfoldPolyhedron(_objects[index]);
        if (unfolded != null) {
          sceneChanged = _appendCreatedObject(unfolded, notify: false);
        }
      default:
        break;
    }
    if (sceneChanged) {
      _notifySceneChanged(
        source: MathCanvasChangeSource.user,
        beforeSceneCallbacks: beforeSceneCallbacks,
      );
    } else if (tool == ConstructionTool.copyStyle) {
      // Preserve the legacy interaction callback without reporting a scene
      // payload when style selection produces no geometry change.
      _notifySceneChanged(
        includeSceneSnapshot: false,
        source: MathCanvasChangeSource.user,
      );
    }
  }

  bool _appendCreatedObject(Object3D object, {bool notify = true}) {
    final canonicalToolName = ToolInfo.all[_currentTool]!.name;
    final toolName = _label(canonicalToolName);
    var number = 1;
    while (_objects.any(
      (existing) =>
          existing.generatedLabelSource == '$canonicalToolName$number' ||
          existing.label == '$toolName$number',
    )) {
      number++;
    }
    final labelled = object.label == null
        ? object.copyWith(
            label: '$toolName$number',
            generatedLabelSource: '$canonicalToolName$number',
          )
        : object;
    if (widget.onObjectCreated != null) {
      final previousSource = _objectCallbackSource;
      _objectCallbackSource = MathCanvasChangeSource.user;
      try {
        widget.onObjectCreated!(labelled);
      } finally {
        _objectCallbackSource = previousSource;
      }
      return false;
    } else {
      setState(() {
        _objects.add(labelled);
        _objectsVersion++;
      });
      if (notify) {
        _notifySceneChanged(source: MathCanvasChangeSource.user);
      }
      return true;
    }
  }

  bool _performConicLineAction(
    int index, {
    required bool tangent,
    required void Function(String message, {bool afterSceneChange})
    reportInstruction,
  }) {
    final sourceIndex = _conicSourceIndex;
    final isPolarDiameter = _currentTool == ConstructionTool.polarDiameter;
    if (sourceIndex == null) {
      final source = _objects[index];
      final canSelectPoint =
          source.type == Object3DType.point && !source.isTextAnnotation;
      final canSelectLine = isPolarDiameter && source.type == Object3DType.line;
      if (!canSelectPoint && !canSelectLine) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: _error(isPolarDiameter ? '请先选择一个点或直线' : '请先选择一个点')),
        );
      } else {
        _conicSourceIndex = index;
        widget.onToolInstruction?.call(
          tangent
              ? '再点击圆或圆锥曲线'
              : canSelectLine
              ? '再点击圆锥曲线生成共轭径线'
              : '再点击圆锥曲线生成极线',
        );
      }
      return false;
    }

    final source = _objects[sourceIndex];
    final conicObject = _objects[index];
    final conic = conicObject.conic;
    _conicSourceIndex = null;
    Object3D? line;
    if (conic != null) {
      if (source.type == Object3DType.point &&
          !source.isTextAnnotation &&
          _pointInConicPlane(conic, source.point) &&
          (!tangent ||
              (_pointOnConic(conic, source.point) &&
                  _pointOnConicPath(conicObject, source.point)))) {
        line = _createPolarLine(
          conic,
          source.point,
          label: _label(tangent ? '切线' : '极线'),
        )?.copyWith(generatedLabelSource: tangent ? '切线' : '极线');
      } else if (isPolarDiameter && source.type == Object3DType.line) {
        line = _createConjugateDiameter(conic, source);
      }
    }

    if (line == null) {
      final message = tangent
          ? '请选取圆或圆锥曲线上的点'
          : source.type == Object3DType.line
          ? '请选择位于圆锥曲线平面内的直线和具有中心的圆锥曲线'
          : '请选择曲线平面内能确定有限极线的点';
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: _error(message)));
      reportInstruction(ToolInfo.all[_currentTool]!.tooltip);
      return false;
    }
    final sceneChanged = _appendCreatedObject(line, notify: false);
    reportInstruction(
      ToolInfo.all[_currentTool]!.tooltip,
      afterSceneChange: sceneChanged,
    );
    return sceneChanged;
  }

  bool _pointInConicPlane(Conic3D conic, Point3D point) {
    final normal = _conicPlaneNormal(conic);
    if (normal == null) return false;
    return (point - conic.origin).dot(normal).abs() <
        _conicPlaneTolerance(conic, point, minimum: 1e-6);
  }

  Vector3D? _conicPlaneNormal(Conic3D conic) {
    final normal = conic.axisU.cross(conic.axisV);
    final magnitude = normal.magnitude;
    if (!magnitude.isFinite || magnitude == 0) return null;
    return normal * (1 / magnitude);
  }

  double _conicPlaneTolerance(
    Conic3D conic,
    Point3D point, {
    required double minimum,
  }) {
    final coordinateScale =
        [
          conic.origin.x.abs(),
          conic.origin.y.abs(),
          conic.origin.z.abs(),
          point.x.abs(),
          point.y.abs(),
          point.z.abs(),
        ].fold<double>(
          1,
          (scale, coordinate) => dart_math.max(scale, coordinate).toDouble(),
        );
    return dart_math
        .max(minimum, coordinateScale * 1.7763568394002505e-15)
        .toDouble();
  }

  Point3D? _projectPointOntoConic(Conic3D conic, Point3D point) {
    final coordinates = _conicCoordinates(conic, point - conic.origin);
    if (coordinates == null) return null;
    var x = coordinates.x;
    var y = coordinates.y;
    for (var i = 0; i < 12; i++) {
      final value =
          conic.quadraticX * x * x +
          conic.quadraticXY * x * y +
          conic.quadraticY * y * y +
          conic.linearX * x +
          conic.linearY * y +
          conic.constant;
      final gradientX =
          2 * conic.quadraticX * x + conic.quadraticXY * y + conic.linearX;
      final gradientY =
          conic.quadraticXY * x + 2 * conic.quadraticY * y + conic.linearY;
      final gradientSquared = gradientX * gradientX + gradientY * gradientY;
      final gradientScaleX =
          (2 * conic.quadraticX * x).abs() +
          (conic.quadraticXY * y).abs() +
          conic.linearX.abs();
      final gradientScaleY =
          (conic.quadraticXY * x).abs() +
          (2 * conic.quadraticY * y).abs() +
          conic.linearY.abs();
      final gradientScale = dart_math.sqrt(
        gradientScaleX * gradientScaleX + gradientScaleY * gradientScaleY,
      );
      if (!value.isFinite ||
          !gradientSquared.isFinite ||
          !gradientScale.isFinite ||
          dart_math.sqrt(gradientSquared) <= gradientScale * 1e-12) {
        return null;
      }

      final terms = [
        conic.quadraticX * x * x,
        conic.quadraticXY * x * y,
        conic.quadraticY * y * y,
        conic.linearX * x,
        conic.linearY * y,
        conic.constant,
      ];
      final scale = terms.fold<double>(0, (sum, term) => sum + term.abs());
      if (value.abs() <= scale * 1e-12) break;

      final correction = value / gradientSquared;
      x -= correction * gradientX;
      y -= correction * gradientY;
      if (!x.isFinite || !y.isFinite) return null;
    }

    final projected = conic.origin + conic.axisU * x + conic.axisV * y;
    return _pointOnConic(conic, projected) ? projected : null;
  }

  bool _pointOnConic(Conic3D conic, Point3D point) {
    final coordinates = _conicCoordinates(conic, point - conic.origin);
    if (coordinates == null) return false;
    final x = coordinates.x;
    final y = coordinates.y;
    final terms = [
      conic.quadraticX * x * x,
      conic.quadraticXY * x * y,
      conic.quadraticY * y * y,
      conic.linearX * x,
      conic.linearY * y,
      conic.constant,
    ];
    final value = terms.fold<double>(0, (sum, term) => sum + term);
    final scale = terms.fold<double>(0, (sum, term) => sum + term.abs());
    return value.abs() <= scale * 1e-6;
  }

  ({double x, double y})? _conicCoordinates(Conic3D conic, Vector3D offset) {
    final normal = conic.axisU.cross(conic.axisV);
    final normalSquared = normal.dot(normal);
    if (!normalSquared.isFinite || normalSquared == 0) return null;
    final x = offset.cross(conic.axisV).dot(normal) / normalSquared;
    final y = conic.axisU.cross(offset).dot(normal) / normalSquared;
    if (!x.isFinite || !y.isFinite) return null;
    return (x: x, y: y);
  }

  _CircleInfo? _circleInfo(Conic3D conic) {
    final quadraticScale = dart_math.max(
      conic.quadraticX.abs(),
      conic.quadraticY.abs(),
    );
    if (quadraticScale == 0 ||
        (conic.quadraticX - conic.quadraticY).abs() > quadraticScale * 1e-10 ||
        conic.quadraticXY.abs() > quadraticScale * 1e-10) {
      return null;
    }
    final axisU = conic.axisU;
    final axisV = conic.axisV;
    if ((axisU.magnitude - 1).abs() > 1e-8 ||
        (axisV.magnitude - 1).abs() > 1e-8 ||
        axisU.dot(axisV).abs() > 1e-8) {
      return null;
    }
    final quadratic = (conic.quadraticX + conic.quadraticY) / 2;
    final centerX = -conic.linearX / (2 * quadratic);
    final centerY = -conic.linearY / (2 * quadratic);
    final radiusSquared =
        centerX * centerX + centerY * centerY - conic.constant / quadratic;
    final normal = axisU.cross(axisV).normalized();
    if (!radiusSquared.isFinite ||
        radiusSquared <= 0 ||
        normal.magnitude < 1e-9) {
      return null;
    }
    return (
      center: conic.origin + axisU * centerX + axisV * centerY,
      radius: dart_math.sqrt(radiusSquared),
      radiusSquared: radiusSquared,
      normal: normal,
    );
  }

  bool _pointOnConicPath(Object3D curve, Point3D point) {
    final circle = curve.conic == null ? null : _circleInfo(curve.conic!);
    if (circle != null) {
      final radial = point - circle.center;
      final coordinateScale = <double>[
        point.x.abs(),
        point.y.abs(),
        point.z.abs(),
        circle.center.x.abs(),
        circle.center.y.abs(),
        circle.center.z.abs(),
      ].fold<double>(0, (scale, value) => dart_math.max(scale, value));
      final angularTolerance = dart_math.max(
        1e-12,
        coordinateScale * 2.220446049250313e-16 / circle.radius,
      );
      double angle(Vector3D a, Vector3D b) =>
          dart_math.atan2(a.cross(b).dot(circle.normal), a.dot(b));

      for (var i = 1; i < curve.vertices.length; i++) {
        if (curve.curveStarts.contains(i)) continue;
        final start = curve.vertices[i - 1] - circle.center;
        final end = curve.vertices[i] - circle.center;
        final span = angle(start, end);
        final offset = angle(start, radial);
        if (span != 0 && angle(end, radial).abs() <= angularTolerance) {
          return true;
        }
        if (span == 0 && point.distanceTo(curve.vertices[i - 1]) <= 1e-9) {
          return true;
        }
        if (span > 0 &&
                offset >= -angularTolerance &&
                offset <= span + angularTolerance ||
            span < 0 &&
                offset <= angularTolerance &&
                offset >= span - angularTolerance) {
          return true;
        }
      }
      return false;
    }

    for (var i = 1; i < curve.vertices.length; i++) {
      if (curve.curveStarts.contains(i)) continue;
      final start = curve.vertices[i - 1];
      final end = curve.vertices[i];
      final direction = end - start;
      final segmentLength = start.distanceTo(end);
      if (!segmentLength.isFinite || segmentLength == 0) continue;
      final unitDirection = direction * (1 / segmentLength);
      final along = (point - start)
          .dot(unitDirection)
          .clamp(0.0, segmentLength)
          .toDouble();
      final closest = start + unitDirection * along;
      final coordinateScale =
          <double>[
            point.x.abs(),
            point.y.abs(),
            point.z.abs(),
            start.x.abs(),
            start.y.abs(),
            start.z.abs(),
            end.x.abs(),
            end.y.abs(),
            end.z.abs(),
            1.0,
          ].fold<double>(
            1,
            (scale, coordinate) => dart_math.max(scale, coordinate).toDouble(),
          );
      if (point.distanceTo(closest) <=
          segmentLength * 0.02 + coordinateScale * 1e-15) {
        return true;
      }
    }
    return false;
  }

  Object3D? _createPolarLine(
    Conic3D conic,
    Point3D point, {
    required String label,
  }) {
    final coordinates = _conicCoordinates(conic, point - conic.origin);
    if (coordinates == null) return null;
    final x = coordinates.x;
    final y = coordinates.y;
    final lineX =
        2 * conic.quadraticX * x + conic.quadraticXY * y + conic.linearX;
    final lineY =
        conic.quadraticXY * x + 2 * conic.quadraticY * y + conic.linearY;
    final lineConstant =
        conic.linearX * x + conic.linearY * y + 2 * conic.constant;

    if (lineX == 0 && lineY == 0) {
      return null;
    }

    late final double localX;
    late final double localY;
    late final Vector3D direction;
    if (lineX.abs() >= lineY.abs()) {
      localX = -lineConstant / lineX;
      localY = 0;
      direction = conic.axisV - conic.axisU * (lineY / lineX);
    } else {
      localX = 0;
      localY = -lineConstant / lineY;
      direction = conic.axisU - conic.axisV * (lineX / lineY);
    }
    final start = conic.origin + conic.axisU * localX + conic.axisV * localY;
    return Object3D.line(
      start,
      start + direction,
      lineKind: Line3DKind.line,
      color: 0xFF4CAF50,
      label: label,
    );
  }

  Object3D? _createConjugateDiameter(Conic3D conic, Object3D sourceLine) {
    if (!_pointInConicPlane(conic, sourceLine.pointA) ||
        !_pointInConicPlane(conic, sourceLine.pointB)) {
      return null;
    }

    final sourceDirection = sourceLine.pointB - sourceLine.pointA;
    final directionCoordinates = _conicCoordinates(conic, sourceDirection);
    if (directionCoordinates == null) return null;
    final directionX = directionCoordinates.x;
    final directionY = directionCoordinates.y;
    final directionScale = dart_math
        .max(directionX.abs(), directionY.abs())
        .toDouble();
    if (!directionScale.isFinite || directionScale == 0) return null;
    final dx = directionX / directionScale;
    final dy = directionY / directionScale;

    final quadraticScale = dart_math
        .max(
          conic.quadraticX.abs(),
          dart_math.max(conic.quadraticXY.abs(), conic.quadraticY.abs()),
        )
        .toDouble();
    if (!quadraticScale.isFinite || quadraticScale == 0) return null;
    final quadraticX = conic.quadraticX / quadraticScale;
    final quadraticXY = conic.quadraticXY / quadraticScale;
    final quadraticY = conic.quadraticY / quadraticScale;
    final linearX = conic.linearX / quadraticScale;
    final linearY = conic.linearY / quadraticScale;
    if (!linearX.isFinite || !linearY.isFinite) return null;

    final determinant = 4 * quadraticX * quadraticY - quadraticXY * quadraticXY;
    final determinantScale =
        (4 * quadraticX * quadraticY).abs() + quadraticXY * quadraticXY;
    if (!determinant.isFinite ||
        determinantScale == 0 ||
        determinant.abs() <= determinantScale * 1e-12) {
      return null;
    }

    final centerX =
        (-2 * quadraticY * linearX + quadraticXY * linearY) / determinant;
    final centerY =
        (-2 * quadraticX * linearY + quadraticXY * linearX) / determinant;
    if (!centerX.isFinite || !centerY.isFinite) return null;

    final formX = quadraticX * dx + quadraticXY * dy / 2;
    final formY = quadraticXY * dx / 2 + quadraticY * dy;
    final formScale = dart_math.max(formX.abs(), formY.abs()).toDouble();
    if (!formScale.isFinite || formScale == 0) return null;

    final center = conic.origin + conic.axisU * centerX + conic.axisV * centerY;
    final diameterDirection =
        conic.axisU * (-formY / formScale) + conic.axisV * (formX / formScale);
    if (!center.x.isFinite ||
        !center.y.isFinite ||
        !center.z.isFinite ||
        !diameterDirection.x.isFinite ||
        !diameterDirection.y.isFinite ||
        !diameterDirection.z.isFinite ||
        diameterDirection.magnitude == 0) {
      return null;
    }

    return Object3D.line(
      center,
      center + diameterDirection,
      lineKind: Line3DKind.line,
      color: 0xFF4CAF50,
      label: _label('共轭径线'),
    ).copyWith(generatedLabelSource: '共轭径线');
  }

  Object3D? _createIntersectionCurve(Object3D first, Object3D second) {
    final firstPlane = first.type == Object3DType.plane ? first : null;
    final secondPlane = second.type == Object3DType.plane ? second : null;
    final firstSphere = first.type == Object3DType.sphere ? first : null;
    final secondSphere = second.type == Object3DType.sphere ? second : null;

    if (firstPlane != null && secondPlane != null) {
      final equation1 = _normalizedPlaneEquation(firstPlane);
      final equation2 = _normalizedPlaneEquation(secondPlane);
      if (equation1 == null || equation2 == null) return null;
      final length1 = dart_math.sqrt(equation1.normalSquared);
      final length2 = dart_math.sqrt(equation2.normalSquared);
      final n1 = equation1.normal * (1 / length1);
      final n2 = equation2.normal * (1 / length2);
      final d1 = equation1.d / length1;
      final d2 = equation2.d / length2;
      final direction = n1.cross(n2);
      final denominator = direction.dot(direction);
      if (!denominator.isFinite || denominator == 0) return null;
      final pointVector =
          (n2.cross(direction) * d1 + direction.cross(n1) * d2) *
          (1 / denominator);
      final point = Point3D(pointVector.x, pointVector.y, pointVector.z);
      final lineDirection = direction.normalized();
      if (!point.x.isFinite ||
          !point.y.isFinite ||
          !point.z.isFinite ||
          !lineDirection.x.isFinite ||
          !lineDirection.y.isFinite ||
          !lineDirection.z.isFinite ||
          lineDirection.magnitude == 0) {
        return null;
      }
      return Object3D.line(
        point,
        point + lineDirection,
        lineKind: Line3DKind.line,
        color: 0xFF1565C0,
      );
    }

    if (firstSphere != null && secondPlane != null) {
      return _spherePlaneIntersection(firstSphere, secondPlane);
    }
    if (firstPlane != null && secondSphere != null) {
      return _spherePlaneIntersection(secondSphere, firstPlane);
    }
    if (firstSphere != null && secondSphere != null) {
      return _sphereSphereIntersection(firstSphere, secondSphere);
    }
    return null;
  }

  List<Point3D> _createIntersectionPoints(Object3D first, Object3D second) {
    if (identical(first, second)) return const [];

    double directionMagnitude(Vector3D direction) {
      final scale = dart_math.max(
        direction.x.abs(),
        dart_math.max(direction.y.abs(), direction.z.abs()),
      );
      if (scale == 0) return 0;
      final x = direction.x / scale;
      final y = direction.y / scale;
      final z = direction.z / scale;
      return scale * dart_math.sqrt(x * x + y * y + z * z);
    }

    ({
      Point3D origin,
      Vector3D direction,
      double minT,
      double maxT,
      double parameterScale,
    })?
    lineInfo(Object3D object) {
      if (object.type != Object3DType.line &&
          object.type != Object3DType.vector)
        return null;
      final origin = object.type == Object3DType.vector
          ? object.point
          : object.pointA;
      var direction = object.type == Object3DType.vector
          ? object.vector
          : object.pointB - object.pointA;
      var segmentMaxT = 1.0;
      var parameterScale = 1.0;
      if (object.type == Object3DType.line &&
          (!direction.x.isFinite ||
              !direction.y.isFinite ||
              !direction.z.isFinite ||
              !directionMagnitude(direction).isFinite)) {
        // Halve before subtracting so opposite-sign finite endpoints do not
        // overflow. Quarter the delta only when its magnitude would overflow.
        direction = Vector3D(
          object.pointB.x / 2 - object.pointA.x / 2,
          object.pointB.y / 2 - object.pointA.y / 2,
          object.pointB.z / 2 - object.pointA.z / 2,
        );
        segmentMaxT = 2;
        parameterScale = 2;
        if (!directionMagnitude(direction).isFinite) {
          direction = Vector3D(
            object.pointB.x / 4 - object.pointA.x / 4,
            object.pointB.y / 4 - object.pointA.y / 4,
            object.pointB.z / 4 - object.pointA.z / 4,
          );
          segmentMaxT = 4;
          parameterScale = 4;
        }
      }
      if (!origin.x.isFinite ||
          !origin.y.isFinite ||
          !origin.z.isFinite ||
          !direction.x.isFinite ||
          !direction.y.isFinite ||
          !direction.z.isFinite) {
        return null;
      }
      if (direction.x == 0 && direction.y == 0 && direction.z == 0) {
        return null;
      }
      if (object.type == Object3DType.vector ||
          object.lineKind == Line3DKind.segment) {
        return (
          origin: origin,
          direction: direction,
          minT: 0,
          maxT: segmentMaxT,
          parameterScale: parameterScale,
        );
      }
      return (
        origin: origin,
        direction: direction,
        minT: object.lineKind == Line3DKind.ray ? 0 : double.negativeInfinity,
        maxT: double.infinity,
        parameterScale: parameterScale,
      );
    }

    double intersectionTolerance(
      Point3D first,
      Point3D second,
      double geometryScale,
    ) {
      final coordinateScale =
          [
            first.x.abs(),
            first.y.abs(),
            first.z.abs(),
            second.x.abs(),
            second.y.abs(),
            second.z.abs(),
          ].fold<double>(
            0,
            (scale, coordinate) => dart_math.max(scale, coordinate).toDouble(),
          );
      return dart_math
          .max(geometryScale * 1e-12, coordinateScale * 1.7763568394002505e-15)
          .toDouble();
    }

    double coordinateOnLine(double origin, double direction, double t) {
      final product = direction * t;
      final point = origin + product;
      if (product.isFinite && point.isFinite) return point;
      final scale = dart_math.max(origin.abs(), direction.abs());
      if (scale == 0) return 0;
      return scale * (origin / scale + (direction / scale) * t);
    }

    Point3D pointOnLine(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      line,
      double t,
    ) => Point3D(
      coordinateOnLine(line.origin.x, line.direction.x, t),
      coordinateOnLine(line.origin.y, line.direction.y, t),
      coordinateOnLine(line.origin.z, line.direction.z, t),
    );

    double finiteLineScale(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      line,
    ) {
      if (!line.minT.isFinite || !line.maxT.isFinite) return 0;
      final scale =
          (line.maxT - line.minT).abs() * directionMagnitude(line.direction);
      return scale.isFinite ? scale : 0;
    }

    bool inRange(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      line,
      double t,
    ) {
      if (!t.isFinite) return false;
      final magnitude = directionMagnitude(line.direction);
      if (!magnitude.isFinite || magnitude == 0) return false;
      final point = pointOnLine(line, t);
      if (![
        point.x,
        point.y,
        point.z,
      ].every((coordinate) => coordinate.isFinite)) {
        return false;
      }
      if (t < line.minT) {
        if (!line.minT.isFinite) return false;
        final boundary = pointOnLine(line, line.minT);
        if (point.distanceTo(boundary) >
            intersectionTolerance(boundary, point, 0)) {
          return false;
        }
      }
      if (t > line.maxT) {
        if (!line.maxT.isFinite) return false;
        final boundary = pointOnLine(line, line.maxT);
        if (point.distanceTo(boundary) >
            intersectionTolerance(boundary, point, 0)) {
          return false;
        }
      }
      return true;
    }

    bool pointLiesOnObject(Point3D point, Object3D object) {
      switch (object.type) {
        case Object3DType.point:
          return !object.isTextAnnotation &&
              point.distanceTo(object.point) <=
                  intersectionTolerance(point, object.point, 1.0);
        case Object3DType.line:
        case Object3DType.vector:
          final line = lineInfo(object);
          if (line == null) return false;
          final directionSquared = line.direction.dot(line.direction);
          if (!directionSquared.isFinite || directionSquared == 0) return false;
          final t =
              (point - line.origin).dot(line.direction) / directionSquared;
          if (!inRange(line, t)) return false;
          final closest = line.origin + line.direction * t;
          final featureScale =
              object.type == Object3DType.vector ||
                  object.lineKind == Line3DKind.segment
              ? line.direction.magnitude
              : 1.0;
          return point.distanceTo(closest) <=
              intersectionTolerance(point, closest, featureScale);
        case Object3DType.plane:
          final equation = _normalizedPlaneEquation(object);
          if (equation == null) return false;
          final distance =
              (point - equation.origin).dot(equation.normal).abs() /
              dart_math.sqrt(equation.normalSquared);
          return distance <= intersectionTolerance(point, equation.origin, 1.0);
        case Object3DType.sphere:
          final radius = object.sphereRadius.abs();
          final radialDistance = point.distanceTo(object.sphereCenter);
          return radialDistance.isFinite &&
              (radialDistance - radius).abs() <=
                  intersectionTolerance(
                    point,
                    object.sphereCenter,
                    dart_math.max(radius, radialDistance).toDouble(),
                  );
        case Object3DType.surface:
        case Object3DType.polyhedron:
          for (var i = 0; i + 2 < object.indices.length; i += 3) {
            final ia = object.indices[i];
            final ib = object.indices[i + 1];
            final ic = object.indices[i + 2];
            if (ia < 0 ||
                ia >= object.vertices.length ||
                ib < 0 ||
                ib >= object.vertices.length ||
                ic < 0 ||
                ic >= object.vertices.length) {
              continue;
            }
            final a = object.vertices[ia];
            final b = object.vertices[ib];
            final c = object.vertices[ic];
            final normal = _normalizedTriangleNormal(a, b, c);
            if (normal == null) continue;
            final scale = dart_math
                .max(
                  (b - a).magnitude,
                  dart_math.max((c - b).magnitude, (a - c).magnitude),
                )
                .toDouble();
            if ((point - a).dot(normal).abs() <=
                    intersectionTolerance(point, a, scale) &&
                _pointInTriangle3D(point, a, b, c)) {
              return true;
            }
          }
          return false;
        case Object3DType.curve:
          final conic = object.conic;
          if (conic != null) {
            return _pointInConicPlane(conic, point) &&
                _pointOnConic(conic, point) &&
                _pointOnConicPath(object, point);
          }
          for (var i = 1; i < object.vertices.length; i++) {
            if (object.curveStarts.contains(i)) continue;
            final start = object.vertices[i - 1];
            final direction = object.vertices[i] - start;
            final lengthSquared = direction.dot(direction);
            if (!lengthSquared.isFinite || lengthSquared == 0) continue;
            final t = (point - start).dot(direction) / lengthSquared;
            if (t < 0 || t > 1) continue;
            final closest = start + direction * t;
            if (point.distanceTo(closest) <=
                intersectionTolerance(point, closest, direction.magnitude)) {
              return true;
            }
          }
          return false;
      }
    }

    List<Point3D> collinearLineIntersectionPoints(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      firstLine,
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      secondLine,
    ) {
      final firstLengthSquared = firstLine.direction.dot(firstLine.direction);
      final secondLengthSquared = secondLine.direction.dot(
        secondLine.direction,
      );
      if (!firstLengthSquared.isFinite ||
          !secondLengthSquared.isFinite ||
          firstLengthSquared == 0 ||
          secondLengthSquared == 0) {
        return const [];
      }
      final geometryScale = dart_math
          .max(finiteLineScale(firstLine), finiteLineScale(secondLine))
          .toDouble();
      final secondOriginOffset = secondLine.origin - firstLine.origin;
      final secondOriginOnFirst =
          firstLine.origin +
          firstLine.direction *
              (secondOriginOffset.dot(firstLine.direction) /
                  firstLengthSquared);
      if (secondOriginOnFirst.distanceTo(secondLine.origin) >
          intersectionTolerance(
            secondOriginOnFirst,
            secondLine.origin,
            geometryScale,
          )) {
        return const [];
      }

      final secondParameterOffset =
          secondOriginOffset.dot(firstLine.direction) / firstLengthSquared;
      final secondParameterScale =
          secondLine.direction.dot(firstLine.direction) / firstLengthSquared;
      if (!secondParameterOffset.isFinite ||
          !secondParameterScale.isFinite ||
          secondParameterScale == 0) {
        return const [];
      }

      double mapSecondParameter(double parameter) =>
          secondParameterOffset + secondParameterScale * parameter;

      final mappedStart = secondLine.minT.isFinite
          ? mapSecondParameter(secondLine.minT)
          : secondParameterScale > 0
          ? double.negativeInfinity
          : double.infinity;
      final mappedEnd = secondLine.maxT.isFinite
          ? mapSecondParameter(secondLine.maxT)
          : secondParameterScale > 0
          ? double.infinity
          : double.negativeInfinity;
      final overlapStart = dart_math
          .max(firstLine.minT, dart_math.min(mappedStart, mappedEnd))
          .toDouble();
      final overlapEnd = dart_math
          .min(firstLine.maxT, dart_math.max(mappedStart, mappedEnd))
          .toDouble();
      if (!overlapStart.isFinite || !overlapEnd.isFinite) return const [];

      final firstOverlapPoint =
          firstLine.origin + firstLine.direction * overlapStart;
      final secondOverlapPoint =
          firstLine.origin + firstLine.direction * overlapEnd;
      return firstOverlapPoint.distanceTo(secondOverlapPoint) <=
              intersectionTolerance(
                firstOverlapPoint,
                secondOverlapPoint,
                geometryScale,
              )
          ? [firstOverlapPoint.midpoint(secondOverlapPoint)]
          : const [];
    }

    (BigInt, int) sumBinaryTerms(List<(BigInt, int)> terms) {
      if (terms.isEmpty) return (BigInt.zero, 0);
      final exponent = terms.map((p) => p.$2).reduce(dart_math.min);
      var sum = BigInt.zero;
      for (final (value, power) in terms) {
        sum += value << (power - exponent);
      }
      return (sum, exponent);
    }

    (BigInt, int) binaryDouble(double value) {
      final bytes = ByteData(8)..setFloat64(0, value);
      final high = bytes.getUint32(0);
      final low = bytes.getUint32(4);
      final exponent = (high >> 20) & 0x7ff;
      var significand = (BigInt.from(high & 0xfffff) << 32) | BigInt.from(low);
      if (exponent != 0) significand |= BigInt.one << 52;
      if ((high & 0x80000000) != 0) significand = -significand;
      return (significand, exponent == 0 ? -1074 : exponent - 1075);
    }

    // Sum products of finite binary doubles without rounding away a small
    // residual when much larger terms cancel.
    (BigInt, int) sumProducts(List<(double, double)> terms) {
      final products = <(BigInt, int)>[];
      for (final (left, right) in terms) {
        final (a, aExponent) = binaryDouble(left);
        final (b, bExponent) = binaryDouble(right);
        if (a != BigInt.zero && b != BigInt.zero) {
          products.add((a * b, aExponent + bExponent));
        }
      }
      return sumBinaryTerms(products);
    }

    double scaleByPowerOfTwo(double value, int power) {
      // Split the scale so an intermediate power of two stays representable.
      final firstPower = power.clamp(-1022, 1023);
      return value *
          dart_math.pow(2.0, firstPower) *
          dart_math.pow(2.0, power - firstPower);
    }

    double ratio(BigInt value, BigInt divisor, int exponent) {
      if (value == BigInt.zero) return 0;
      final numerator = value.abs();
      final denominator = divisor.abs();
      final negative = value.isNegative != divisor.isNegative;
      final estimate = numerator.bitLength - denominator.bitLength;
      final belowEstimate = estimate >= 0
          ? numerator < (denominator << estimate)
          : (numerator << -estimate) < denominator;
      final valueExponent = exponent + estimate - (belowEstimate ? 1 : 0);
      if (valueExponent > 1023) {
        return negative ? double.negativeInfinity : double.infinity;
      }
      if (valueExponent < -1075) return negative ? -0.0 : 0.0;

      // Round the quotient once, to the nearest representable significand.
      final quantum = dart_math.max(valueExponent - 52, -1074);
      final shift = exponent - quantum;
      final scaledNumerator = numerator << dart_math.max(shift, 0);
      final scaledDenominator = denominator << dart_math.max(-shift, 0);
      final quotient = scaledNumerator ~/ scaledDenominator;
      final twiceRemainder = (scaledNumerator % scaledDenominator) << 1;
      final roundUp =
          twiceRemainder > scaledDenominator ||
          twiceRemainder == scaledDenominator && quotient.isOdd;
      final rounded = (roundUp ? quotient + BigInt.one : quotient).toDouble();
      return scaleByPowerOfTwo(negative ? -rounded : rounded, quantum);
    }

    Point3D? linePlaneIntersection(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      line,
      Object3D plane,
      Object3D lineObject,
    ) {
      final equation = _normalizedPlaneEquation(plane);
      if (equation == null) return null;
      // Keep the supplied binary coefficients exact while summing products:
      // normalization and rounded dot products can turn parallel into crossing
      // (or vice versa) when their components nearly cancel.
      final direction = line.direction;
      final origin = line.origin;
      if (![
        direction.x,
        direction.y,
        direction.z,
        origin.x,
        origin.y,
        origin.z,
      ].every((value) => value.isFinite))
        return null;
      final (denominator, denominatorExponent) = sumProducts([
        if (lineObject.type == Object3DType.line) ...[
          (plane.planeA, lineObject.pointB.x),
          (plane.planeB, lineObject.pointB.y),
          (plane.planeC, lineObject.pointB.z),
          (-plane.planeA, lineObject.pointA.x),
          (-plane.planeB, lineObject.pointA.y),
          (-plane.planeC, lineObject.pointA.z),
        ] else ...[
          (plane.planeA, direction.x),
          (plane.planeB, direction.y),
          (plane.planeC, direction.z),
        ],
      ]);
      if (denominator == BigInt.zero) return null;
      final (numerator, numeratorExponent) = sumProducts([
        (plane.planeD, 1),
        (-plane.planeA, origin.x),
        (-plane.planeB, origin.y),
        (-plane.planeC, origin.z),
      ]);
      final t = ratio(
        numerator,
        denominator,
        numeratorExponent - denominatorExponent,
      );
      if (!inRange(line, t * line.parameterScale)) return null;

      // A rounded t can lose the entire offset from the origin after
      // cancellation. Combine start + delta * t over a common denominator.
      final useEndpoint = lineObject.type == Object3DType.line;
      double coordinate(double start, double endOrDelta) {
        final (a, ae) = binaryDouble(start);
        final (b, be) = binaryDouble(endOrDelta);
        final (value, exponent) = sumBinaryTerms([
          (a * denominator, ae + denominatorExponent),
          (b * numerator, be + numeratorExponent),
          if (useEndpoint) (-a * numerator, ae + numeratorExponent),
        ]);
        return ratio(value, denominator, exponent - denominatorExponent);
      }

      final end = lineObject.pointB;
      return Point3D(
        coordinate(origin.x, useEndpoint ? end.x : direction.x),
        coordinate(origin.y, useEndpoint ? end.y : direction.y),
        coordinate(origin.z, useEndpoint ? end.z : direction.z),
      );
    }

    List<Point3D> lineSphereIntersections(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      line,
      Point3D center,
      double radius,
      Object3D lineObject, {
      double? circleRadiusSquared,
      double circleRoundoff = 0,
    }) {
      final directionScale = dart_math.max(
        line.direction.x.abs(),
        dart_math.max(line.direction.y.abs(), line.direction.z.abs()),
      );
      if (!center.x.isFinite ||
          !center.y.isFinite ||
          !center.z.isFinite ||
          !radius.isFinite) {
        return const [];
      }

      final origin = line.origin;
      final end = lineObject.pointB;
      final exactDirection = lineObject.type == Object3DType.line
          ? [
              [end.x, -origin.x],
              [end.y, -origin.y],
              [end.z, -origin.z],
            ]
          : [
              [line.direction.x],
              [line.direction.y],
              [line.direction.z],
            ];
      final centerOffset = [
        [center.x, -origin.x],
        [center.y, -origin.y],
        [center.z, -origin.z],
      ];
      (BigInt, int) squaredLength(List<List<double>> components) =>
          sumProducts([
            for (final terms in components)
              for (final term in terms)
                for (final other in terms) (term, other),
          ]);
      final (directionSquared, directionExponent) = squaredLength(
        exactDirection,
      );
      final (offsetSquared, offsetExponent) = squaredLength(centerOffset);
      // Conics store radius² directly. Taking a square root and squaring
      // again can turn an exact diagonal tangent into two crossings.
      final (radiusSquared, radiusExponent) = circleRadiusSquared == null
          ? sumProducts([(radius, radius)])
          : binaryDouble(circleRadiusSquared);
      final (centerProjection, projectionExponent) = sumProducts([
        for (var i = 0; i < centerOffset.length; i++)
          for (final offset in centerOffset[i])
            for (final direction in exactDirection[i]) (offset, direction),
      ]);

      // Keep the quadratic discriminant exact. Normalizing the coordinates
      // first can lose a small perpendicular offset or turn tangency into
      // two crossings.
      final scaledRadiusSquared = radiusSquared * directionSquared;
      final scaledRadiusExponent = radiusExponent + directionExponent;
      final (chordNumerator, chordExponent) = sumBinaryTerms([
        (scaledRadiusSquared, scaledRadiusExponent),
        (-offsetSquared * directionSquared, offsetExponent + directionExponent),
        (centerProjection * centerProjection, 2 * projectionExponent),
      ]);
      const tangentTolerance = 1e-12;
      if (chordNumerator.isNegative) {
        // Keep the sphere tolerance. A conic already supplies its radius²
        // and basis roundoff, so allow only that much error on either side
        // of tangency rather than snapping a representable miss onto it.
        final negativeLimit = circleRadiusSquared == null
            ? 2 * tangentTolerance / (1 - tangentTolerance)
            : circleRoundoff;
        if (scaledRadiusSquared == BigInt.zero ||
            ratio(
                  -chordNumerator,
                  scaledRadiusSquared,
                  chordExponent - scaledRadiusExponent,
                ) >
                negativeLimit) {
          return const [];
        }
      }
      (BigInt, int) scaleCoordinate(double coordinate) {
        final (value, exponent) = binaryDouble(coordinate);
        return (value * directionSquared, exponent + directionExponent);
      }

      final originCoordinates = [origin.x, origin.y, origin.z];
      final directionCoordinates = [
        for (final terms in exactDirection)
          sumProducts([for (final term in terms) (term, 1)]),
      ];
      // The projected point is origin + direction * dot(center-origin,
      // direction)/|direction|². Keep its numerator intact until the chord
      // offset has been added, so the large terms can cancel exactly.
      final projected = <(BigInt, int)>[];
      for (var i = 0; i < originCoordinates.length; i++) {
        final (directionValue, directionPower) = directionCoordinates[i];
        projected.add(
          sumBinaryTerms([
            scaleCoordinate(originCoordinates[i]),
            (
              directionValue * centerProjection,
              directionPower + projectionExponent,
            ),
          ]),
        );
      }
      bool isRoundedAxisTangency() {
        // Preserve an ordinary decimal tangent when the single axis offset
        // rounds to the radius. Several squared components can round away a
        // genuine positive chord, so use the exact result in that case.
        final centerCoordinates = [center.x, center.y, center.z];
        var nonzeroComponents = 0;
        for (var i = 0; i < projected.length; i++) {
          final (projectedValue, projectedPower) = projected[i];
          final (value, exponent) = sumBinaryTerms([
            scaleCoordinate(centerCoordinates[i]),
            (-projectedValue, projectedPower),
          ]);
          if (value == BigInt.zero) continue;
          nonzeroComponents++;
          if (nonzeroComponents > 1 ||
              ratio(
                    value,
                    directionSquared,
                    exponent - directionExponent,
                  ).abs() !=
                  radius) {
            return false;
          }
        }
        return nonzeroComponents == 1;
      }

      BigInt integerSquareRoot(BigInt value) {
        var estimate = BigInt.one << ((value.bitLength + 1) ~/ 2);
        while (true) {
          final next = (estimate + value ~/ estimate) >> 1;
          if (next >= estimate) return estimate;
          estimate = next;
        }
      }

      // Resolve rounding in the conic before clipping. A short segment
      // may contain the tangent but neither of the two spurious crossings.
      final roundedCircleTangent =
          circleRadiusSquared != null &&
          chordNumerator > BigInt.zero &&
          ratio(
                chordNumerator,
                scaledRadiusSquared,
                chordExponent - scaledRadiusExponent,
              ) <=
              circleRoundoff;
      final isSecant = chordNumerator > BigInt.zero && !roundedCircleTangent;
      // The dominant coordinate orders points on the line without the
      // cancellation of a parameter measured from a distant origin.
      final axis = line.direction.x.abs() == directionScale
          ? 0
          : line.direction.y.abs() == directionScale
          ? 1
          : 2;
      double coordinate(Point3D point) => [point.x, point.y, point.z][axis];
      double component(Vector3D vector) => [vector.x, vector.y, vector.z][axis];

      final directionSign = component(line.direction) > 0 ? 1 : -1;

      Point3D? clipAtBoundary(
        Point3D intersection,
        (BigInt, int) candidateCoordinate,
        int side,
        Point3D boundaryBase,
        Vector3D boundaryOffset,
        int outsideSign,
      ) {
        final boundary = boundaryBase + boundaryOffset;
        final value = coordinate(intersection);
        final limit = coordinate(boundary);
        final displayedOutside = outsideSign < 0
            ? value < limit
            : value > limit;
        // Compare before rounding either the crossing or the vector end.
        final (difference, _) = sumBinaryTerms([
          candidateCoordinate,
          scaleCoordinate(-coordinate(boundaryBase)),
          scaleCoordinate(-component(boundaryOffset)),
        ]);
        final distanceToBoundary = boundary.distanceTo(intersection);
        final closeToBoundary =
            distanceToBoundary.isFinite &&
            distanceToBoundary <=
                dart_math.max(
                  intersectionTolerance(boundary, intersection, radius),
                  2 * double.minPositive,
                );
        if (roundedCircleTangent || !closeToBoundary) {
          return displayedOutside || difference.sign == outsideSign
              ? null
              : intersection;
        }

        // Near an endpoint, rounding in the chord itself can change which
        // side it falls on. Evaluate the sphere equation at the endpoint to
        // tell whether it precedes, follows, or lies between the two roots.
        final offsets = [
          [boundaryBase.x, boundaryOffset.x, -center.x],
          [boundaryBase.y, boundaryOffset.y, -center.y],
          [boundaryBase.z, boundaryOffset.z, -center.z],
        ];
        final (sphereSide, _) = sumBinaryTerms([
          (-radiusSquared, radiusExponent),
          squaredLength(offsets),
        ]);
        final (projection, _) = sumProducts([
          for (var i = 0; i < offsets.length; i++)
            for (final term in offsets[i])
              for (final direction in exactDirection[i]) (term, direction),
        ]);
        if (sphereSide == BigInt.zero &&
            (projection.sign == side || projection.sign == 0 || !isSecant)) {
          return boundary;
        }

        final crossingSide = sphereSide <= BigInt.zero && isSecant
            ? side * directionSign
            : projection.sign == 0
            ? difference.sign
            : -projection.sign * directionSign;
        if (crossingSide == outsideSign) return null;
        return displayedOutside ? boundary : intersection;
      }

      Point3D pointFromCoordinates(List<(BigInt, int)> coordinates) {
        final parts = [
          for (final (value, exponent) in coordinates)
            ratio(value, directionSquared, exponent - directionExponent),
        ];
        return Point3D(parts[0], parts[1], parts[2]);
      }

      (List<(BigInt, int)>, Point3D) reconstructCrossing(int side) {
        if (!isSecant) return (projected, pointFromCoordinates(projected));
        final exponentParity = chordExponent.isOdd ? 1 : 0;
        final radicand = chordNumerator << exponentParity;
        var extraBits = dart_math.max(0, 2 * 53 - radicand.bitLength ~/ 2);

        List<(BigInt, int)> coordinatesAt(BigInt root, int exponent) {
          final signedRoot = side < 0 ? -root : root;
          return [
            for (var i = 0; i < projected.length; i++)
              sumBinaryTerms([
                projected[i],
                (
                  directionCoordinates[i].$1 * signedRoot,
                  directionCoordinates[i].$2 + exponent,
                ),
              ]),
          ];
        }

        // An integer square root bounds the exact root between consecutive
        // scaled integers. Refine until even coordinates with cancellation
        // round to the same double at both bounds. A nonzero direction
        // times an irrational root cannot land on a binary rounding tie.
        while (true) {
          final scaledRadicand = radicand << (2 * extraBits);
          final root = integerSquareRoot(scaledRadicand);
          final exponent = (chordExponent - exponentParity) ~/ 2 - extraBits;
          final coordinates = coordinatesAt(root, exponent);
          final point = pointFromCoordinates(coordinates);
          if (root * root == scaledRadicand ||
              point ==
                  pointFromCoordinates(
                    coordinatesAt(root + BigInt.one, exponent),
                  )) {
            return (coordinates, point);
          }
          extraBits += dart_math.max(extraBits, 53);
        }
      }

      final intersections = <Point3D>[];
      for (final side in [-1, if (isSecant) 1]) {
        final (coordinates, intersection) = reconstructCrossing(side);
        if (!intersection.x.isFinite ||
            !intersection.y.isFinite ||
            !intersection.z.isFinite) {
          continue;
        }
        final aboveStart = line.minT.isFinite
            ? clipAtBoundary(
                intersection,
                coordinates[axis],
                side,
                line.origin,
                Vector3D.zero,
                -directionSign,
              )
            : intersection;
        if (aboveStart == null) continue;
        final belowEnd = line.maxT.isFinite
            ? clipAtBoundary(
                intersection,
                coordinates[axis],
                side,
                lineObject.type == Object3DType.vector
                    ? line.origin
                    : lineObject.pointB,
                lineObject.type == Object3DType.vector
                    ? line.direction
                    : Vector3D.zero,
                directionSign,
              )
            : intersection;
        if (belowEnd == null) continue;
        final clipped = belowEnd == intersection ? aboveStart : belowEnd;
        if (!intersections.contains(clipped)) {
          intersections.add(clipped);
        }
      }
      // Clip both true roots first. An approximate tangent may straddle
      // an endpoint even though only one crossing is on the segment.
      if (intersections.length == 2 &&
          ratio(
                chordNumerator,
                scaledRadiusSquared,
                chordExponent - scaledRadiusExponent,
              ) <=
              tangentTolerance &&
          isRoundedAxisTangency()) {
        return [pointFromCoordinates(projected)];
      }
      return intersections;
    }

    List<Point3D> lineConicIntersections(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      line,
      Object3D lineObject,
      Conic3D conic,
    ) {
      final normal = _conicPlaneNormal(conic);
      if (normal == null) return const [];
      final offset = line.origin - conic.origin;
      final planeOffset = offset.dot(normal);
      final planeSlope = line.direction.dot(normal);
      bool liesOnConicPlane(Point3D point) =>
          (point - conic.origin).dot(normal).abs() <=
          _conicPlaneTolerance(conic, point, minimum: 1e-9);

      final directionMagnitude = line.direction.magnitude;
      if (!directionMagnitude.isFinite || directionMagnitude == 0) {
        return const [];
      }
      if (planeSlope.abs() > directionMagnitude * 1e-12) {
        final t = -planeOffset / planeSlope;
        if (!inRange(line, t)) return const [];
        final intersection = line.origin + line.direction * t;
        return _pointOnConic(conic, intersection) &&
                liesOnConicPlane(intersection)
            ? [intersection]
            : const [];
      }
      if (planeOffset.abs() >
          _conicPlaneTolerance(conic, line.origin, minimum: 1e-9)) {
        return const [];
      }

      // A coplanar line cuts the circle at the same points as its sphere.
      // Distant anchors can erase the separation between the two roots
      // of the ordinary quadratic, so compute the chord directly.
      if (conic.quadraticX == conic.quadraticY && conic.quadraticXY == 0) {
        final circle = _circleInfo(conic);
        final u = conic.axisU;
        final v = conic.axisV;
        final basisRoundoff =
            (u.dot(u) - 1).abs() + (v.dot(v) - 1).abs() + 2 * u.dot(v).abs();
        // A scaled or skew basis needs the general conic solver below.
        const epsilon = 2.220446049250313e-16;
        if (circle != null && basisRoundoff <= 8 * epsilon) {
          return lineSphereIntersections(
                line,
                circle.center,
                circle.radius,
                lineObject,
                circleRadiusSquared: circle.radiusSquared,
                // The stored radius² can itself round up, even in an
                // exact basis, as with a diagonal tangent to radius 1.6.
                circleRoundoff: basisRoundoff + epsilon,
              )
              .where(
                (point) =>
                    liesOnConicPlane(point) && _pointOnConic(conic, point),
              )
              .toList();
        }
      }

      final originCoordinates = _conicCoordinates(conic, offset);
      final directionCoordinates = _conicCoordinates(conic, line.direction);
      if (originCoordinates == null || directionCoordinates == null) {
        return const [];
      }
      final x = originCoordinates.x;
      final y = originCoordinates.y;
      final dx = directionCoordinates.x;
      final dy = directionCoordinates.y;
      final quadraticTerms = [
        conic.quadraticX * dx * dx,
        conic.quadraticXY * dx * dy,
        conic.quadraticY * dy * dy,
      ];
      final quadratic = quadraticTerms.fold<double>(
        0,
        (sum, term) => sum + term,
      );
      final quadraticScale = quadraticTerms.fold<double>(
        0,
        (sum, term) => sum + term.abs(),
      );
      final linearTerms = [
        2 * conic.quadraticX * x * dx,
        conic.quadraticXY * x * dy,
        conic.quadraticXY * y * dx,
        2 * conic.quadraticY * y * dy,
        conic.linearX * dx,
        conic.linearY * dy,
      ];
      final linear = linearTerms.fold<double>(0, (sum, term) => sum + term);
      final linearScale = linearTerms.fold<double>(
        0,
        (sum, term) => sum + term.abs(),
      );
      final constant =
          conic.quadraticX * x * x +
          conic.quadraticXY * x * y +
          conic.quadraticY * y * y +
          conic.linearX * x +
          conic.linearY * y +
          conic.constant;

      final parameters = <double>[];
      if (quadratic.abs() <= quadraticScale * 1e-12) {
        if (linearScale == 0 || linear.abs() <= linearScale * 1e-12) {
          return const [];
        }
        parameters.add(-constant / linear);
      } else {
        final discriminant = linear * linear - 4 * quadratic * constant;
        final discriminantTolerance =
            (linear * linear + (4 * quadratic * constant).abs()) * 1e-12;
        if (discriminant < -discriminantTolerance) return const [];
        final adjustedDiscriminant = discriminant.abs() <= discriminantTolerance
            ? 0.0
            : discriminant;
        final root = dart_math.sqrt(dart_math.max(0, adjustedDiscriminant));
        if (root == 0) {
          parameters.add(-linear / (2 * quadratic));
        } else {
          final stableNumerator =
              -0.5 * (linear + (linear >= 0 ? root : -root));
          if (stableNumerator == 0) {
            parameters.add(-linear / (2 * quadratic));
          } else {
            parameters
              ..add(stableNumerator / quadratic)
              ..add(constant / stableNumerator);
          }
        }
      }

      final intersections = <Point3D>[];
      for (final t in parameters) {
        if (!t.isFinite || !inRange(line, t)) continue;
        final intersection = line.origin + line.direction * t;
        if (_pointOnConic(conic, intersection) &&
            liesOnConicPlane(intersection)) {
          intersections.add(intersection);
        }
      }
      return intersections;
    }

    bool isClosedCircle(Object3D object, double radius) {
      if (object.type != Object3DType.curve ||
          object.conic == null ||
          object.curveStarts.isNotEmpty ||
          object.vertices.length < 4) {
        return false;
      }
      final closureTolerance = dart_math.max(1e-12, radius * 1e-7);
      return object.vertices.first.distanceTo(object.vertices.last) <=
          closureTolerance;
    }

    List<Point3D> circleIntersections(
      _CircleInfo firstCircle,
      _CircleInfo secondCircle,
    ) {
      final centerOffset = secondCircle.center - firstCircle.center;
      var coordinateScale = 0.0;
      for (final coordinate in [
        firstCircle.center.x.abs(),
        firstCircle.center.y.abs(),
        firstCircle.center.z.abs(),
        secondCircle.center.x.abs(),
        secondCircle.center.y.abs(),
        secondCircle.center.z.abs(),
      ]) {
        coordinateScale = dart_math.max(coordinateScale, coordinate).toDouble();
      }
      final scale = dart_math
          .max(
            firstCircle.radius,
            dart_math.max(secondCircle.radius, centerOffset.magnitude),
          )
          .toDouble();
      final tolerance = dart_math
          .max(1e-15, dart_math.max(scale * 1e-9, coordinateScale * 1e-14))
          .toDouble();
      final normalCross = firstCircle.normal.cross(secondCircle.normal);
      final normalCrossMagnitude = normalCross.magnitude;

      bool liesOnBoth(Point3D point) =>
          ((point - firstCircle.center).magnitude - firstCircle.radius).abs() <=
              tolerance * 2 &&
          ((point - secondCircle.center).magnitude - secondCircle.radius)
                  .abs() <=
              tolerance * 2 &&
          (point - firstCircle.center).dot(firstCircle.normal).abs() <=
              tolerance * 2 &&
          (point - secondCircle.center).dot(secondCircle.normal).abs() <=
              tolerance * 2;

      if (normalCrossMagnitude == 0) {
        if (centerOffset.dot(firstCircle.normal).abs() > tolerance) {
          return const [];
        }
        final inPlaneOffset =
            centerOffset -
            firstCircle.normal * centerOffset.dot(firstCircle.normal);
        final distance = inPlaneOffset.magnitude;
        if (distance <= tolerance ||
            distance > firstCircle.radius + secondCircle.radius + tolerance ||
            distance <
                (firstCircle.radius - secondCircle.radius).abs() - tolerance) {
          return const [];
        }
        final axis = inPlaneOffset * (1 / distance);
        final along =
            (firstCircle.radius * firstCircle.radius -
                secondCircle.radius * secondCircle.radius +
                distance * distance) /
            (2 * distance);
        var heightSquared =
            firstCircle.radius * firstCircle.radius - along * along;
        final squaredTolerance =
            tolerance * dart_math.max(firstCircle.radius, tolerance) * 2;
        if (heightSquared < -squaredTolerance) return const [];
        heightSquared = dart_math.max(0, heightSquared).toDouble();
        final base = firstCircle.center + axis * along;
        final height = dart_math.sqrt(heightSquared);
        if (height <= tolerance) {
          return liesOnBoth(base) ? [base] : const [];
        }
        final perpendicular = firstCircle.normal.cross(axis).normalized();
        return [
          for (final point in [
            base + perpendicular * height,
            base + perpendicular * -height,
          ])
            if (liesOnBoth(point)) point,
        ];
      }

      final lineDirection = normalCross.normalized();
      final firstPlaneOffset = firstCircle.normal.dot(
        firstCircle.center.toVector(),
      );
      final secondPlaneOffset = secondCircle.normal.dot(
        secondCircle.center.toVector(),
      );
      final lineOriginVector = firstCircle.center == secondCircle.center
          ? firstCircle.center.toVector()
          : (secondCircle.normal.cross(lineDirection) * firstPlaneOffset +
                    lineDirection.cross(firstCircle.normal) *
                        secondPlaneOffset) *
                (1 / normalCrossMagnitude);
      final lineOrigin = Point3D(
        lineOriginVector.x,
        lineOriginVector.y,
        lineOriginVector.z,
      );
      final closestToCenter =
          lineOrigin +
          lineDirection * (firstCircle.center - lineOrigin).dot(lineDirection);
      final centerDistance = closestToCenter.distanceTo(firstCircle.center);
      var heightSquared =
          firstCircle.radius * firstCircle.radius -
          centerDistance * centerDistance;
      final squaredTolerance =
          tolerance * dart_math.max(firstCircle.radius, tolerance) * 2;
      if (heightSquared < -squaredTolerance) return const [];
      heightSquared = dart_math.max(0, heightSquared).toDouble();
      final height = dart_math.sqrt(heightSquared);
      final candidates = height <= tolerance
          ? [closestToCenter]
          : [
              closestToCenter + lineDirection * height,
              closestToCenter + lineDirection * -height,
            ];
      return [
        for (final point in candidates)
          if (liesOnBoth(point)) point,
      ];
    }

    List<Point3D> lineMeshIntersections(
      ({
        Point3D origin,
        Vector3D direction,
        double minT,
        double maxT,
        double parameterScale,
      })
      line,
      Object3D mesh,
    ) {
      final intersections = <({Point3D point, double scale})>[];
      final directionLength = line.direction.magnitude;
      if (!directionLength.isFinite || directionLength == 0) {
        return const [];
      }
      for (var i = 0; i + 2 < mesh.indices.length; i += 3) {
        final ia = mesh.indices[i];
        final ib = mesh.indices[i + 1];
        final ic = mesh.indices[i + 2];
        if (ia < 0 ||
            ia >= mesh.vertices.length ||
            ib < 0 ||
            ib >= mesh.vertices.length ||
            ic < 0 ||
            ic >= mesh.vertices.length) {
          continue;
        }
        final a = mesh.vertices[ia];
        final b = mesh.vertices[ib];
        final c = mesh.vertices[ic];
        final triangleScale = dart_math
            .max(
              (b - a).magnitude,
              dart_math.max((c - b).magnitude, (a - c).magnitude),
            )
            .toDouble();
        final normal = _normalizedTriangleNormal(a, b, c);
        if (normal == null) continue;
        final denominator = normal.dot(line.direction);
        if (denominator.abs() <= directionLength * 1e-10) {
          continue;
        }
        final t = normal.dot(a - line.origin) / denominator;
        if (!inRange(line, t)) continue;
        final intersection = line.origin + line.direction * t;
        if (_pointInTriangle3D(intersection, a, b, c) &&
            intersections.every(
              (existing) =>
                  existing.point.distanceTo(intersection) >
                  intersectionTolerance(
                    existing.point,
                    intersection,
                    dart_math.max(existing.scale, triangleScale).toDouble(),
                  ),
            )) {
          intersections.add((point: intersection, scale: triangleScale));
        }
      }
      return [for (final intersection in intersections) intersection.point];
    }

    List<Object3D> curveSegments(Object3D curve) {
      final segments = <Object3D>[];
      for (var i = 1; i < curve.vertices.length; i++) {
        if (curve.curveStarts.contains(i)) continue;
        segments.add(
          Object3D.line(
            curve.vertices[i - 1],
            curve.vertices[i],
            lineKind: Line3DKind.segment,
            color: curve.color,
          ),
        );
      }
      return segments;
    }

    ({Point3D start, Point3D end, double tolerance})? coincidentSegmentOverlap(
      Object3D first,
      Object3D second,
    ) {
      final firstStart = first.pointA;
      final firstEnd = first.pointB;
      final secondStart = second.pointA;
      final secondEnd = second.pointB;
      final firstDirection = firstEnd - firstStart;
      final secondDirection = secondEnd - secondStart;
      final firstLength = firstDirection.magnitude;
      final secondLength = secondDirection.magnitude;
      if (!firstLength.isFinite ||
          !secondLength.isFinite ||
          firstLength == 0 ||
          secondLength == 0) {
        return null;
      }

      final scale = dart_math.max(firstLength, secondLength).toDouble();
      final tolerance = dart_math.max(
        intersectionTolerance(firstStart, secondStart, scale),
        intersectionTolerance(firstEnd, secondEnd, scale),
      );
      final firstAxis = firstDirection * (1 / firstLength);
      final secondAxis = secondDirection * (1 / secondLength);
      if (firstAxis.cross(secondAxis).magnitude > 1e-12) return null;

      final startOffset = secondStart - firstStart;
      final endOffset = secondEnd - firstStart;
      final startProjection = startOffset.dot(firstAxis);
      final endProjection = endOffset.dot(firstAxis);
      final startDeviation =
          (startOffset - firstAxis * startProjection).magnitude;
      final endDeviation = (endOffset - firstAxis * endProjection).magnitude;
      if (startDeviation > tolerance || endDeviation > tolerance) return null;

      final overlapStart = dart_math
          .max(0, dart_math.min(startProjection, endProjection))
          .toDouble();
      final overlapEnd = dart_math
          .min(firstLength, dart_math.max(startProjection, endProjection))
          .toDouble();
      if (overlapEnd - overlapStart <= tolerance) return null;
      return (
        start: firstStart + firstAxis * overlapStart,
        end: firstStart + firstAxis * overlapEnd,
        tolerance: tolerance,
      );
    }

    bool liesOnCoincidentOverlap(
      Point3D point,
      ({Point3D start, Point3D end, double tolerance}) overlap,
    ) {
      final direction = overlap.end - overlap.start;
      final lengthSquared = direction.dot(direction);
      if (lengthSquared == 0) return false;
      final fraction = (point - overlap.start).dot(direction) / lengthSquared;
      final fractionTolerance =
          overlap.tolerance / dart_math.sqrt(lengthSquared);
      if (fraction < -fractionTolerance || fraction > 1 + fractionTolerance) {
        return false;
      }
      final closest =
          overlap.start + direction * fraction.clamp(0.0, 1.0).toDouble();
      return point.distanceTo(closest) <= overlap.tolerance;
    }

    bool liesOnSampledCurve(Object3D curve, Point3D point) {
      if (curve.conic != null && _circleInfo(curve.conic!) != null) {
        return _pointOnConicPath(curve, point);
      }
      Vector3D? tangentAt(Point3D endpoint) {
        final conic = curve.conic;
        if (conic == null) return null;
        final coordinates = _conicCoordinates(conic, endpoint - conic.origin);
        if (coordinates == null) return null;
        final gradientX =
            2 * conic.quadraticX * coordinates.x +
            conic.quadraticXY * coordinates.y +
            conic.linearX;
        final gradientY =
            conic.quadraticXY * coordinates.x +
            2 * conic.quadraticY * coordinates.y +
            conic.linearY;
        final tangent = conic.axisU * -gradientY + conic.axisV * gradientX;
        if (!tangent.magnitude.isFinite || tangent.magnitude == 0) return null;
        return tangent * (1 / tangent.magnitude);
      }

      double endpointTolerance(
        Point3D endpoint,
        Vector3D tangent,
        double pathTolerance,
      ) {
        final tangentCoordinateScale =
            (point.x.abs() + endpoint.x.abs()) * tangent.x.abs() +
            (point.y.abs() + endpoint.y.abs()) * tangent.y.abs() +
            (point.z.abs() + endpoint.z.abs()) * tangent.z.abs() +
            1;
        return dart_math.min(
          tangentCoordinateScale * 2.220446049250313e-16,
          pathTolerance * 0.1,
        );
      }

      for (var i = 1; i < curve.vertices.length; i++) {
        if (curve.curveStarts.contains(i)) continue;
        final start = curve.vertices[i - 1];
        final direction = curve.vertices[i] - start;
        final lengthSquared = direction.dot(direction);
        if (lengthSquared < 1e-18) {
          if (point.distanceTo(start) <= 1e-9) return true;
          continue;
        }
        final fraction = (point - start).dot(direction) / lengthSquared;
        if (fraction < -1e-9 || fraction > 1 + 1e-9) continue;
        final closest = start + direction * fraction.clamp(0.0, 1.0).toDouble();
        final tolerance = dart_math.max(
          1e-9,
          dart_math.sqrt(lengthSquared) * 0.02,
        );
        if (point.distanceTo(closest) > tolerance) continue;

        final isPathStart = i == 1 || curve.curveStarts.contains(i - 1);
        if (isPathStart) {
          final tangent = tangentAt(start);
          if (tangent != null) {
            final pathTangent = direction.dot(tangent) < 0
                ? tangent * -1
                : tangent;
            final precisionTolerance = endpointTolerance(
              start,
              pathTangent,
              tolerance,
            );
            if ((point - start).dot(pathTangent) < -precisionTolerance) {
              continue;
            }
          }
        }
        final isPathEnd =
            i == curve.vertices.length - 1 || curve.curveStarts.contains(i + 1);
        if (isPathEnd) {
          final endpoint = curve.vertices[i];
          final tangent = tangentAt(endpoint);
          if (tangent != null) {
            final pathTangent = direction.dot(tangent) < 0
                ? tangent * -1
                : tangent;
            final precisionTolerance = endpointTolerance(
              endpoint,
              pathTangent,
              tolerance,
            );
            if ((point - endpoint).dot(pathTangent) > precisionTolerance) {
              continue;
            }
          }
        }
        return true;
      }
      return false;
    }

    double intersectionFeatureScale(Object3D object) {
      final line = lineInfo(object);
      if (line == null ||
          (object.type != Object3DType.vector &&
              object.lineKind != Line3DKind.segment)) {
        return 0;
      }
      return line.direction.magnitude;
    }

    if (first.type == Object3DType.point) {
      return !first.isTextAnnotation && pointLiesOnObject(first.point, second)
          ? [first.point]
          : const [];
    }
    if (second.type == Object3DType.point) {
      return !second.isTextAnnotation && pointLiesOnObject(second.point, first)
          ? [second.point]
          : const [];
    }

    final conicFirstLine = lineInfo(first);
    final conicSecondLine = lineInfo(second);
    if (first.type == Object3DType.curve &&
        first.conic != null &&
        conicSecondLine != null) {
      return lineConicIntersections(
        conicSecondLine,
        second,
        first.conic!,
      ).where((point) => liesOnSampledCurve(first, point)).toList();
    }
    if (second.type == Object3DType.curve &&
        second.conic != null &&
        conicFirstLine != null) {
      return lineConicIntersections(
        conicFirstLine,
        first,
        second.conic!,
      ).where((point) => liesOnSampledCurve(second, point)).toList();
    }
    if (first.type == Object3DType.curve &&
        second.type == Object3DType.curve &&
        first.conic != null &&
        second.conic != null) {
      final firstCircle = _circleInfo(first.conic!);
      final secondCircle = _circleInfo(second.conic!);
      if (firstCircle != null &&
          secondCircle != null &&
          isClosedCircle(first, firstCircle.radius) &&
          isClosedCircle(second, secondCircle.radius)) {
        return circleIntersections(firstCircle, secondCircle);
      }
    }

    if (first.type == Object3DType.curve || second.type == Object3DType.curve) {
      final firstSegments = first.type == Object3DType.curve
          ? curveSegments(first)
          : [first];
      final secondSegments = second.type == Object3DType.curve
          ? curveSegments(second)
          : [second];
      final intersections = <({Point3D point, double scale})>[];
      final coincidentOverlaps =
          <({Point3D start, Point3D end, double tolerance})>[];
      for (final firstSegment in firstSegments) {
        for (final secondSegment in secondSegments) {
          if (first.type == Object3DType.curve &&
              second.type == Object3DType.curve) {
            final overlap = coincidentSegmentOverlap(
              firstSegment,
              secondSegment,
            );
            if (overlap != null) coincidentOverlaps.add(overlap);
          }
          final scale = dart_math
              .max(
                intersectionFeatureScale(firstSegment),
                intersectionFeatureScale(secondSegment),
              )
              .toDouble();
          for (final intersection in _createIntersectionPoints(
            firstSegment,
            secondSegment,
          )) {
            if (intersections.every(
              (existing) =>
                  existing.point.distanceTo(intersection) >
                  intersectionTolerance(
                    existing.point,
                    intersection,
                    dart_math.max(existing.scale, scale).toDouble(),
                  ),
            )) {
              intersections.add((point: intersection, scale: scale));
            }
          }
        }
      }
      return [
        for (final intersection in intersections)
          if (coincidentOverlaps.every(
            (overlap) => !liesOnCoincidentOverlap(intersection.point, overlap),
          ))
            intersection.point,
      ];
    }

    final firstLine = lineInfo(first);
    final secondLine = lineInfo(second);
    if (firstLine != null && secondLine != null) {
      final w = firstLine.origin - secondLine.origin;
      final a = firstLine.direction.dot(firstLine.direction);
      final b = firstLine.direction.dot(secondLine.direction);
      final c = secondLine.direction.dot(secondLine.direction);
      final d = firstLine.direction.dot(w);
      final e = secondLine.direction.dot(w);
      final denominator = a * c - b * b;
      final denominatorScale = a * c;
      if (denominatorScale == 0 ||
          denominator.abs() <= denominatorScale * 1e-12) {
        return collinearLineIntersectionPoints(firstLine, secondLine);
      }
      final firstT = (b * e - c * d) / denominator;
      final secondT = (a * e - b * d) / denominator;
      if (!inRange(firstLine, firstT) || !inRange(secondLine, secondT)) {
        return const [];
      }
      final firstPoint = firstLine.origin + firstLine.direction * firstT;
      final secondPoint = secondLine.origin + secondLine.direction * secondT;
      final scale = dart_math
          .max(finiteLineScale(firstLine), finiteLineScale(secondLine))
          .toDouble();
      final tolerance = intersectionTolerance(firstPoint, secondPoint, scale);
      if (firstPoint.distanceTo(secondPoint) <= tolerance) {
        return [firstPoint.midpoint(secondPoint)];
      }

      // Reconstructing an origin crossing as start + direction * t can
      // leave a residual larger than the tolerance at zero. Check the
      // defining points directly instead of widening the skew tolerance.
      bool passesThroughOrigin(Object3D object) =>
          object.type == Object3DType.line &&
          object.lineKind == Line3DKind.line &&
          ConstructionState.areCollinear(
            object.pointA,
            object.pointB,
            Point3D.origin,
          );

      return denominator.isFinite &&
              passesThroughOrigin(first) &&
              passesThroughOrigin(second)
          ? const [Point3D.origin]
          : const [];
    }

    if (firstLine == null && secondLine == null) {
      final intersection = _createIntersectionCurve(first, second);
      if (intersection != null && intersection.type == Object3DType.point) {
        return [intersection.point];
      }
    }

    final line = firstLine ?? secondLine;
    final other = firstLine == null ? first : second;
    if (line == null) return const [];
    if (other.type == Object3DType.plane) {
      final point = linePlaneIntersection(
        line,
        other,
        firstLine != null ? first : second,
      );
      return point == null ? const [] : [point];
    }
    if (other.type == Object3DType.sphere) {
      return lineSphereIntersections(
        line,
        other.sphereCenter,
        other.sphereRadius.abs(),
        firstLine != null ? first : second,
      );
    }
    if (other.type == Object3DType.surface ||
        other.type == Object3DType.polyhedron) {
      return lineMeshIntersections(line, other);
    }
    return const [];
  }

  Object3D? _spherePlaneIntersection(Object3D sphere, Object3D plane) {
    return spherePlaneIntersectionCurve(sphere, plane);
  }

  Object3D? _sphereSphereIntersection(Object3D first, Object3D second) {
    return sphereSphereIntersectionCurve(first, second);
  }

  void _removeObjectAt(
    int index, {
    bool notify = true,
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
  }) {
    final hadSelection =
        _selectedObjectIndex != null || _selectedPointIndex != null;
    setState(() {
      final dependencies = <int, _SolidSourceDependency>{};
      for (final entry in _constructionDependencies.entries) {
        if (entry.key == index) continue;
        final dependency = entry.value;
        for (var i = 0; i < dependency.sourcePointIndices.length; i++) {
          final sourceIndex = dependency.sourcePointIndices[i];
          if (sourceIndex == index) {
            dependency.sourcePointIndices[i] = null;
          } else if (sourceIndex != null && sourceIndex > index) {
            dependency.sourcePointIndices[i] = sourceIndex - 1;
          }
        }
        dependencies[entry.key > index ? entry.key - 1 : entry.key] =
            dependency;
      }
      _constructionDependencies
        ..clear()
        ..addAll(dependencies);
      _objects.removeAt(index);
      for (var i = 0; i < _constructionPointSources.length; i++) {
        final source = _constructionPointSources[i];
        if (source == index) {
          _constructionPointSources[i] = null;
        } else if (source != null && source > index) {
          _constructionPointSources[i] = source - 1;
        }
      }
      if (_selectedPointIndex == index) {
        _selectedPointIndex = null;
      } else if (_selectedPointIndex != null && _selectedPointIndex! > index) {
        _selectedPointIndex = _selectedPointIndex! - 1;
      }
      if (_selectedObjectIndex == index) {
        _selectedObjectIndex = null;
      } else if (_selectedObjectIndex != null &&
          _selectedObjectIndex! > index) {
        _selectedObjectIndex = _selectedObjectIndex! - 1;
      }
      final attachments = Map<int, int>.from(_pointAttachments);
      _pointAttachments
        ..clear()
        ..addEntries(
          attachments.entries
              .where((entry) => entry.key != index && entry.value != index)
              .map(
                (entry) => MapEntry(
                  entry.key > index ? entry.key - 1 : entry.key,
                  entry.value > index ? entry.value - 1 : entry.value,
                ),
              ),
        );
      if (_attachmentPointIndex == index) _attachmentPointIndex = null;
      if (_attachmentPointIndex != null && _attachmentPointIndex! > index) {
        _attachmentPointIndex = _attachmentPointIndex! - 1;
      }
      if (_styleSourceIndex == index) {
        _styleSourceIndex = null;
      } else if (_styleSourceIndex != null && _styleSourceIndex! > index) {
        _styleSourceIndex = _styleSourceIndex! - 1;
      }
      if (_intersectionSourceIndex == index) {
        _intersectionSourceIndex = null;
      } else if (_intersectionSourceIndex != null &&
          _intersectionSourceIndex! > index) {
        _intersectionSourceIndex = _intersectionSourceIndex! - 1;
      }
      if (_pointIntersectionSourceIndex == index) {
        _pointIntersectionSourceIndex = null;
      } else if (_pointIntersectionSourceIndex != null &&
          _pointIntersectionSourceIndex! > index) {
        _pointIntersectionSourceIndex = _pointIntersectionSourceIndex! - 1;
      }
      if (_conicSourceIndex == index) {
        _conicSourceIndex = null;
      } else if (_conicSourceIndex != null && _conicSourceIndex! > index) {
        _conicSourceIndex = _conicSourceIndex! - 1;
      }
      _objectsVersion++;
    });
    if (notify) {
      _notifySceneChanged(
        source: source,
        beforeSceneCallbacks: hadSelection
            ? () {
                final selectedIndex =
                    _selectedPointIndex ?? _selectedObjectIndex;
                widget.onSelectionChanged?.call(
                  selectedIndex == null ? null : _objects[selectedIndex],
                );
              }
            : null,
      );
    }
  }

  bool _wouldCreateAttachmentCycle(
    int pointIndex,
    int targetIndex, {
    bool includeUpstreamCycles = true,
  }) {
    final visiting = <int>{};
    final visited = <int>{};
    bool visit(int index) {
      if (index < 0 || index >= _objects.length) return false;
      if (index == pointIndex) return true;
      if (visiting.contains(index)) return includeUpstreamCycles;
      if (visited.contains(index)) return false;
      visiting.add(index);
      final attachment = _pointAttachments[index];
      if (attachment != null && visit(attachment)) return true;
      final dependency = _constructionDependencies[index];
      if (dependency != null) {
        for (final source in dependency.sourcePointIndices) {
          if (source != null && visit(source)) return true;
        }
      }
      visiting.remove(index);
      visited.add(index);
      return false;
    }

    return visit(targetIndex);
  }

  int? _sourcePointIndexAt(Point3D position) {
    for (var i = 0; i < _objects.length; i++) {
      final object = _objects[i];
      if (object.type == Object3DType.point &&
          !object.isTextAnnotation &&
          object.visible &&
          object.opacity > 0 &&
          ((object.color >> 24) & 0xFF) > 0 &&
          object.point.distanceTo(position) <= 1e-8) {
        return i;
      }
    }
    return null;
  }

  void _propagateConstructionAndAttachmentMoves(int sourceIndex) {
    // Visit all reachable dependents in dependency order, including both kinds
    // of relationship. A visited set also bounds malformed cyclic documents.
    final visited = <int>{};
    final order = <int>[];
    void visit(int index) {
      if (index < 0 || index >= _objects.length || !visited.add(index)) return;
      for (final entry in _constructionDependencies.entries) {
        if (entry.value.sourcePointIndices.contains(index)) visit(entry.key);
      }
      for (final entry in _pointAttachments.entries) {
        if (entry.value == index) visit(entry.key);
      }
      order.add(index);
    }

    visit(sourceIndex);
    final changed = <int>{sourceIndex};
    for (final solidIndex in order.reversed) {
      if (solidIndex == sourceIndex) continue;
      final dependency = _constructionDependencies[solidIndex];
      if (dependency != null &&
          dependency.sourcePointIndices.any(changed.contains)) {
        final polygonHasClosingInput =
            dependency.tool == ConstructionTool.polygon &&
            dependency.points.length ==
                _objects[solidIndex].vertices.length + 1 &&
            dependency.sourcePointIndices.first != null &&
            dependency.sourcePointIndices.first ==
                dependency.sourcePointIndices.last;
        // A legacy extra input could be either a closing click or a vertex
        // lost by an earlier reconstruction. Keep the current geometry when
        // those cases cannot be distinguished.
        if (dependency.tool == ConstructionTool.polygon &&
            !polygonHasClosingInput &&
            dependency.points.length > _objects[solidIndex].vertices.length) {
          continue;
        }
        if (polygonHasClosingInput) {
          dependency.points.removeLast();
          dependency.sourcePointIndices.removeLast();
        }
        for (var i = 0; i < dependency.sourcePointIndices.length; i++) {
          final sourceIndex = dependency.sourcePointIndices[i];
          if (sourceIndex == null ||
              sourceIndex < 0 ||
              sourceIndex >= _objects.length) {
            continue;
          }
          final sourcePoint = _objects[sourceIndex];
          if (sourcePoint.type == Object3DType.point &&
              !sourcePoint.isTextAnnotation) {
            dependency.points[i] = sourcePoint.point;
          }
        }

        final original = _objects[solidIndex];
        final construction = ConstructionState(
          tool: dependency.tool,
          polygonSides: dependency.polygonSides,
        );
        var acceptedAllPoints = true;
        final inputCount = dependency.points.length;
        for (var i = 0; i < inputCount; i++) {
          final previousCount = construction.points.length;
          final closesCurve =
              i == dependency.points.length - 1 &&
              const {
                ConstructionTool.locus,
                ConstructionTool.polyline,
              }.contains(dependency.tool);
          construction.addPoint(
            closesCurve ? dependency.points.first : dependency.points[i],
            workingPlaneNormal: dependency.workingPlaneNormal,
            closeToFirstPoint: closesCurve,
            allowWorldClosure: false,
          );
          if (construction.points.length != previousCount + 1 ||
              (dependency.tool == ConstructionTool.polygon &&
                  construction.result != null)) {
            acceptedAllPoints = false;
            break;
          }
        }
        if (acceptedAllPoints &&
            (dependency.tool == ConstructionTool.area ||
                dependency.tool == ConstructionTool.polygon) &&
            inputCount >= 3) {
          construction.addPoint(
            dependency.points.first,
            workingPlaneNormal: dependency.workingPlaneNormal,
            closeToFirstPoint: true,
          );
        }
        final updated = construction.result;
        if (acceptedAllPoints && updated != null) {
          final isMeasurement = const {
            ConstructionTool.area,
            ConstructionTool.angle,
            ConstructionTool.distance,
          }.contains(dependency.tool);
          _objects[solidIndex] = updated.copyWith(
            documentId: original.documentId,
            label: isMeasurement && updated.label != null
                ? _label(updated.label!)
                : original.label,
            generatedLabelSource: isMeasurement
                ? updated.label ?? original.generatedLabelSource
                : original.generatedLabelSource,
            color: original.color,
            opacity: original.opacity,
            edgeWidth: original.edgeWidth,
            showEdges: original.showEdges,
            visible: original.visible,
          );
          if (_pointEditPointer != null) {
            _pointDragAffectedIndices?.add(solidIndex);
          }
          changed.add(solidIndex);
        }
      }
      final targetIndex = _pointAttachments[solidIndex];
      if (targetIndex != null &&
          changed.contains(targetIndex) &&
          targetIndex >= 0 &&
          targetIndex < _objects.length) {
        final point = _objects[solidIndex];
        if (point.type == Object3DType.point) {
          final position = _constrainPointToObject(
            point.point,
            _objects[targetIndex],
          );
          if (position != point.point) {
            _objects[solidIndex] = point.copyWith(point: position);
            if (_pointEditPointer != null) {
              _pointDragAffectedIndices?.add(solidIndex);
            }
            changed.add(solidIndex);
          }
        }
      }
    }
  }

  double? _objectVolume(Object3D object) {
    if (object.type == Object3DType.sphere) {
      final radius = object.sphereRadius.abs();
      return 4 / 3 * dart_math.pi * radius * radius * radius;
    }
    if (object.type != Object3DType.polyhedron || !_isClosedMesh(object)) {
      return null;
    }

    final faceCount = object.indices.length ~/ 3;
    final adjacentFaces = List.generate(faceCount, (_) => <int>{});
    final edgeFaces = <String, List<int>>{};
    String edgeKey(int first, int second) =>
        first < second ? '$first:$second' : '$second:$first';
    for (var face = 0; face < faceCount; face++) {
      final offset = face * 3;
      final a = object.indices[offset];
      final b = object.indices[offset + 1];
      final c = object.indices[offset + 2];
      for (final edge in [(a, b), (b, c), (c, a)]) {
        edgeFaces.putIfAbsent(edgeKey(edge.$1, edge.$2), () => []).add(face);
      }
    }
    for (final faces in edgeFaces.values) {
      if (faces.length == 2) {
        adjacentFaces[faces[0]].add(faces[1]);
        adjacentFaces[faces[1]].add(faces[0]);
      }
    }

    final visitedFaces = <int>{};
    var totalVolume = 0.0;
    for (var seed = 0; seed < faceCount; seed++) {
      if (!visitedFaces.add(seed)) continue;

      final firstIndex = object.indices[seed * 3];
      final reference = object.vertices[firstIndex];
      final pendingFaces = <int>[seed];
      var componentVolume = 0.0;
      while (pendingFaces.isNotEmpty) {
        final face = pendingFaces.removeLast();
        final offset = face * 3;
        final a = object.vertices[object.indices[offset]] - reference;
        final b = object.vertices[object.indices[offset + 1]] - reference;
        final c = object.vertices[object.indices[offset + 2]] - reference;
        componentVolume += a.dot(b.cross(c)) / 6;
        for (final adjacent in adjacentFaces[face]) {
          if (visitedFaces.add(adjacent)) pendingFaces.add(adjacent);
        }
      }
      totalVolume += componentVolume.abs();
    }
    return totalVolume;
  }

  bool _isClosedMesh(Object3D object) {
    if (object.indices.length < 12 || object.indices.length % 3 != 0) {
      return false;
    }
    final edgeUseCount = <String, int>{};
    final edgeDirectionBalance = <String, int>{};
    void countEdge(int first, int second) {
      final key = first < second ? '$first:$second' : '$second:$first';
      edgeUseCount.update(key, (count) => count + 1, ifAbsent: () => 1);
      final direction = first < second ? 1 : -1;
      edgeDirectionBalance.update(
        key,
        (balance) => balance + direction,
        ifAbsent: () => direction,
      );
    }

    for (var i = 0; i + 2 < object.indices.length; i += 3) {
      final a = object.indices[i];
      final b = object.indices[i + 1];
      final c = object.indices[i + 2];
      if (a < 0 ||
          b < 0 ||
          c < 0 ||
          a >= object.vertices.length ||
          b >= object.vertices.length ||
          c >= object.vertices.length) {
        return false;
      }
      countEdge(a, b);
      countEdge(b, c);
      countEdge(c, a);
    }
    return edgeUseCount.entries.every(
      (edge) => edge.value == 2 && edgeDirectionBalance[edge.key] == 0,
    );
  }

  Object3D? _unfoldPolyhedron(Object3D object) {
    if (object.type != Object3DType.polyhedron ||
        object.indices.length < 3 ||
        object.indices.length % 3 != 0) {
      return null;
    }
    final triangles = <List<int>>[];
    final edgeFaces = <String, List<int>>{};

    String edgeKey(int first, int second) =>
        first < second ? '$first:$second' : '$second:$first';

    for (var i = 0; i + 2 < object.indices.length; i += 3) {
      final triangle = [
        object.indices[i],
        object.indices[i + 1],
        object.indices[i + 2],
      ];
      if (triangle.any(
        (index) => index < 0 || index >= object.vertices.length,
      )) {
        return null;
      }
      final faceIndex = triangles.length;
      triangles.add(triangle);
      for (var edge = 0; edge < 3; edge++) {
        final key = edgeKey(triangle[edge], triangle[(edge + 1) % 3]);
        edgeFaces.putIfAbsent(key, () => []).add(faceIndex);
      }
    }

    final unfoldedFaces = List<List<Offset>?>.filled(triangles.length, null);
    var componentOffsetX = 0.0;
    for (var start = 0; start < triangles.length; start++) {
      if (unfoldedFaces[start] != null) continue;
      final triangle = triangles[start];
      final a = object.vertices[triangle[0]];
      final b = object.vertices[triangle[1]];
      final c = object.vertices[triangle[2]];
      final edgeLength = a.distanceTo(b);
      if (edgeLength < 1e-9) continue;
      final distanceAC = a.distanceTo(c);
      final distanceBC = b.distanceTo(c);
      final along =
          (distanceAC * distanceAC -
              distanceBC * distanceBC +
              edgeLength * edgeLength) /
          (2 * edgeLength);
      final height = dart_math.sqrt(
        dart_math.max(0, distanceAC * distanceAC - along * along),
      );
      unfoldedFaces[start] = [
        Offset(componentOffsetX, 0),
        Offset(componentOffsetX + edgeLength, 0),
        Offset(componentOffsetX + along, height),
      ];
      final queue = <int>[start];
      var queueIndex = 0;
      var componentMaxX = componentOffsetX + edgeLength + along.abs();

      while (queueIndex < queue.length) {
        final parentIndex = queue[queueIndex++];
        final parentIds = triangles[parentIndex];
        final parentPoints = unfoldedFaces[parentIndex]!;
        for (var edge = 0; edge < 3; edge++) {
          final sharedA = parentIds[edge];
          final sharedB = parentIds[(edge + 1) % 3];
          final key = edgeKey(sharedA, sharedB);
          for (final childIndex in edgeFaces[key] ?? const <int>[]) {
            if (childIndex == parentIndex || unfoldedFaces[childIndex] != null)
              continue;
            final childIds = triangles[childIndex];
            final parentAIndex = parentIds.indexOf(sharedA);
            final parentBIndex = parentIds.indexOf(sharedB);
            final parentThirdIndex = 3 - parentAIndex - parentBIndex;
            final childAIndex = childIds.indexOf(sharedA);
            final childBIndex = childIds.indexOf(sharedB);
            if (childAIndex < 0 || childBIndex < 0) continue;
            final childThirdIndex = 3 - childAIndex - childBIndex;
            final pointA = parentPoints[parentAIndex];
            final pointB = parentPoints[parentBIndex];
            final edgeVector = pointB - pointA;
            final flatEdgeLength = edgeVector.distance;
            if (flatEdgeLength < 1e-9) continue;
            final direction = Offset(
              edgeVector.dx / flatEdgeLength,
              edgeVector.dy / flatEdgeLength,
            );
            final thirdPoint3D = object.vertices[childIds[childThirdIndex]];
            final sharedPointA3D = object.vertices[sharedA];
            final sharedPointB3D = object.vertices[sharedB];
            final distanceA = thirdPoint3D.distanceTo(sharedPointA3D);
            final distanceB = thirdPoint3D.distanceTo(sharedPointB3D);
            final childAlong =
                (distanceA * distanceA -
                    distanceB * distanceB +
                    flatEdgeLength * flatEdgeLength) /
                (2 * flatEdgeLength);
            final childHeight = dart_math.sqrt(
              dart_math.max(0, distanceA * distanceA - childAlong * childAlong),
            );
            final parentThird = parentPoints[parentThirdIndex];
            final parentSide =
                edgeVector.dx * (parentThird.dy - pointA.dy) -
                edgeVector.dy * (parentThird.dx - pointA.dx);
            final outward =
                Offset(-direction.dy, direction.dx) *
                (parentSide >= 0 ? -1 : 1);
            final childPoints = List<Offset>.filled(3, Offset.zero);
            childPoints[childAIndex] = pointA;
            childPoints[childBIndex] = pointB;
            childPoints[childThirdIndex] =
                pointA + direction * childAlong + outward * childHeight;
            unfoldedFaces[childIndex] = childPoints;
            for (final point in childPoints) {
              componentMaxX = dart_math.max(componentMaxX, point.dx).toDouble();
            }
            queue.add(childIndex);
          }
        }
      }
      componentOffsetX = componentMaxX + 1;
    }

    final vertices = <Point3D>[];
    final indices = <int>[];
    var minX = double.infinity;
    var maxX = -double.infinity;
    var minY = double.infinity;
    var maxY = -double.infinity;
    for (final face in unfoldedFaces) {
      if (face == null) continue;
      for (final point in face) {
        minX = dart_math.min(minX, point.dx).toDouble();
        maxX = dart_math.max(maxX, point.dx).toDouble();
        minY = dart_math.min(minY, point.dy).toDouble();
        maxY = dart_math.max(maxY, point.dy).toDouble();
      }
    }
    if (!minX.isFinite) return null;
    final centerX = (minX + maxX) / 2;
    final centerY = (minY + maxY) / 2;
    final view = camera.viewMatrix();
    final right = Vector3D(view[0], view[4], view[8]).normalized();
    final up = Vector3D(view[1], view[5], view[9]).normalized();
    final viewCenter = camera.target;
    for (final face in unfoldedFaces) {
      if (face == null) continue;
      final firstIndex = vertices.length;
      vertices.addAll(
        face.map(
          (point) =>
              viewCenter +
              right * (point.dx - centerX) +
              up * (point.dy - centerY),
        ),
      );
      indices.addAll([firstIndex, firstIndex + 1, firstIndex + 2]);
    }
    if (indices.isEmpty) return null;
    return Object3D.polyhedron(
      vertices: vertices,
      indices: indices,
      color: object.color,
      label: _label('展开图'),
    ).copyWith(generatedLabelSource: '展开图');
  }

  bool _cancelPointDrag() {
    _liveController();
    var rolledBack = false;
    if (_pointDragApplied &&
        _pointBeforeDrag != null &&
        _selectedPointIndex != null) {
      final committedObjects = _boundController?.objects;
      if (committedObjects != null) {
        _objects
          ..clear()
          ..addAll(committedObjects);
        _boundController!.markCanvasAdopted();
        for (final dependency in _constructionDependencies.values) {
          for (
            var index = 0;
            index < dependency.sourcePointIndices.length;
            index++
          ) {
            final sourceIndex = dependency.sourcePointIndices[index];
            if (sourceIndex != null &&
                sourceIndex >= 0 &&
                sourceIndex < _objects.length) {
              dependency.points[index] = _objects[sourceIndex].point;
            }
          }
        }
      } else {
        final originalScene = _pointSceneBeforeDrag;
        if (originalScene != null) {
          for (final index in _pointDragAffectedIndices ?? const <int>{}) {
            if (index < 0 ||
                index >= originalScene.length ||
                index >= _objects.length) {
              continue;
            }
            final original = originalScene[index];
            final current = _objects[index];
            final dependencyTool = _constructionDependencies[index]?.tool;
            final isMeasurement = const {
              ConstructionTool.distance,
              ConstructionTool.area,
              ConstructionTool.angle,
            }.contains(dependencyTool);
            final presentationUnchanged =
                original.documentId == current.documentId &&
                original.formulaRowId == current.formulaRowId &&
                original.detachedFormulaRowId == current.detachedFormulaRowId &&
                original.color == current.color &&
                original.opacity == current.opacity &&
                original.edgeWidth == current.edgeWidth &&
                original.showEdges == current.showEdges &&
                (isMeasurement || original.label == current.label) &&
                (isMeasurement ||
                    original.generatedLabelSource ==
                        current.generatedLabelSource) &&
                original.visible == current.visible &&
                original.transformOrigin == current.transformOrigin;
            _objects[index] = presentationUnchanged
                ? original
                : original.copyWith(
                    documentId: current.documentId,
                    formulaRowId: current.formulaRowId,
                    detachedFormulaRowId: current.detachedFormulaRowId,
                    color: current.color,
                    opacity: current.opacity,
                    edgeWidth: current.edgeWidth,
                    showEdges: current.showEdges,
                    label: isMeasurement ? original.label : current.label,
                    generatedLabelSource: isMeasurement
                        ? original.generatedLabelSource
                        : current.generatedLabelSource,
                    visible: current.visible,
                    transformOrigin: current.transformOrigin,
                  );
          }
          final dependencyPoints = _constructionPointsBeforeDrag;
          if (dependencyPoints != null) {
            for (final entry in dependencyPoints.entries) {
              final dependency = _constructionDependencies[entry.key];
              if (dependency != null) {
                dependency.points
                  ..clear()
                  ..addAll(entry.value);
              }
            }
          }
        } else {
          _objects[_selectedPointIndex!] = _pointBeforeDrag!;
          _propagateConstructionAndAttachmentMoves(_selectedPointIndex!);
        }
      }
      _objectsVersion++;
      rolledBack = true;
    }
    _pointBeforeDrag = null;
    _pointSceneBeforeDrag = null;
    _constructionPointsBeforeDrag = null;
    _pointDragAffectedIndices = null;
    _pointEditPointer = null;
    _pointMoved = false;
    _pointDragApplied = false;
    return rolledBack;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!_interactionAllowed(event.kind)) return;
    _focusNode.requestFocus();
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      var sceneRolledBack = false;
      setState(() {
        sceneRolledBack = _cancelPointDrag();
        _multiTouch = true;
        _constGroundPos = null;
        _constStartPoint = null;
        _constructionPreview = null;
      });
      if (sceneRolledBack) {
        _notifySceneChanged(source: MathCanvasChangeSource.user);
      }
      return;
    }
    _multiTouch = false;
    _suppressScale = false;
    _pointerDownPosition = event.localPosition;
    _objectActionGestureMoved = false;
    final secondary = event.buttons & kSecondaryMouseButton != 0;
    final primary = event.buttons & kPrimaryMouseButton != 0;
    final mayEditPoint =
        event.kind != PointerDeviceKind.mouse || (primary && !secondary);
    if (mayEditPoint && !_panModifierPressed && _toolSupportsPointEditing) {
      final hit = _hitPoint(event.localPosition);
      final objectHit = hit == null && _currentTool == ConstructionTool.move
          ? _hitObjectIndex(event.localPosition)
          : null;
      _pointWasSelected = hit != null && hit == _selectedPointIndex;
      setState(() {
        _selectedPointIndex = hit;
        _selectedObjectIndex = objectHit;
        if (hit != null) {
          if (!_pointWasSelected) _pointDragMode = PointDragMode.plane;
          _pointEditPointer = event.pointer;
          _pointBeforeDrag = _objects[hit];
          _pointSceneBeforeDrag = List<Object3D>.of(_objects);
          _pointDragAffectedIndices = {hit};
          _constructionPointsBeforeDrag = {
            for (final entry in _constructionDependencies.entries)
              entry.key: List<Point3D>.of(entry.value.points),
          };
          _pointMoved = false;
          _pointDragApplied = false;
          _suppressScale = true;
        }
        if (objectHit != null) _suppressScale = true;
      });
      final selectionForCallback = selectedPoint ?? selectedObject;
      String? generatedDocumentId;
      Object3D? reconciledSelection;
      int? reconciledIndex;
      _selectionCallbackCandidate = selectionForCallback;
      _selectionCallbackCandidateIndex = hit ?? objectHit;
      _selectionCallbackIsPoint = hit != null;
      _selectionCallbackReconciledSelection = null;
      _selectionCallbackReconciledIndex = null;
      _selectionCallbackGeneratedDocumentId = null;
      try {
        _boundController?.adoptSelection(
          selectedObject,
          selectedPoint,
          source: MathCanvasChangeSource.user,
          selectedObjectIndex: _selectedObjectIndex,
          selectedPointIndex: _selectedPointIndex,
        );
      } finally {
        generatedDocumentId = _selectionCallbackGeneratedDocumentId;
        reconciledSelection = _selectionCallbackReconciledSelection;
        reconciledIndex = _selectionCallbackReconciledIndex;
        _selectionCallbackCandidate = null;
        _selectionCallbackCandidateIndex = null;
        _selectionCallbackIsPoint = false;
        _selectionCallbackReconciledSelection = null;
        _selectionCallbackReconciledIndex = null;
        _selectionCallbackGeneratedDocumentId = null;
      }
      final currentSelection = selectedPoint ?? selectedObject;
      final controller = _boundController;
      final pointSelection = hit != null;
      final currentSelectionIndex = pointSelection
          ? _selectedPointIndex
          : _selectedObjectIndex;
      final controllerSelectionIndex = pointSelection
          ? controller?.selectedPointIndexIn(controller.objects)
          : controller?.selectedObjectIndexIn(controller.objects);
      final controllerSelection = pointSelection
          ? controller?.selectedPoint
          : controller?.selectedObject;
      final controllerRetainedSelection =
          generatedDocumentId == null &&
          selectionForCallback != null &&
          currentSelection != null &&
          currentSelectionIndex == controllerSelectionIndex &&
          controller?.retainsSelection(
                selectionForCallback,
                pointSelection: pointSelection,
              ) ==
              true &&
          controller?.retainsSelection(
                currentSelection,
                pointSelection: pointSelection,
              ) ==
              true;
      final metadataOccurrenceRetained =
          selectionForCallback != null &&
          currentSelection != null &&
          generatedDocumentId != null &&
          currentSelection.documentId == generatedDocumentId &&
          controller?.isDocumentMetadataCopy(
                selectionForCallback,
                currentSelection,
              ) ==
              true &&
          currentSelectionIndex != null &&
          (controllerSelectionIndex == currentSelectionIndex ||
              (currentSelectionIndex == reconciledIndex &&
                  identical(currentSelection, reconciledSelection))) &&
          controllerSelection?.documentId == generatedDocumentId &&
          (controller == null ||
              (currentSelectionIndex < controller.objects.length &&
                  controller.objects[currentSelectionIndex].documentId ==
                      generatedDocumentId &&
                  controller.objects
                          .where(
                            (object) =>
                                object.documentId == generatedDocumentId,
                          )
                          .length ==
                      1 &&
                  controller.retainsSelection(
                    currentSelection,
                    pointSelection: pointSelection,
                  )));
      if (identical(currentSelection, selectionForCallback) ||
          controllerRetainedSelection ||
          metadataOccurrenceRetained) {
        widget.onSelectionChanged?.call(currentSelection);
      }
      if (hit != null || objectHit != null) return;
    }
    if (event.kind != PointerDeviceKind.mouse) return;
    final navigationTool =
        ToolInfo.all[_currentTool]!.behavior == ToolBehavior.navigation;
    final mayNavigate = navigationTool || secondary || _panModifierPressed;
    if (!mayNavigate || (!primary && !secondary)) return;
    _mousePointer = event.pointer;
    _lastMousePosition = event.localPosition;
    _mouseGesture = secondary
        ? _NavigationGesture.orbit
        : (_currentTool == ConstructionTool.panView || _panModifierPressed
              ? _NavigationGesture.pan
              : _NavigationGesture.orbit);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_interactionAllowed(event.kind)) return;
    if (!_objectActionGestureMoved &&
        ToolInfo.all[_currentTool]!.behavior == ToolBehavior.objectAction &&
        _pointerDownPosition != null &&
        (event.localPosition - _pointerDownPosition!).distance >= 5) {
      _objectActionGestureMoved = true;
    }
    if (event.pointer == _pointEditPointer && !_multiTouch) {
      final delta = event.localPosition - _pointerDownPosition!;
      if (!_pointMoved && delta.distance < 5) return;
      _pointMoved = true;
      final index = _selectedPointIndex!;
      final dependency = _constructionDependencies[index];
      // Keep points in restored cycles editable, but lock their dependents.
      if (dependency != null &&
          dependency.tool == ConstructionTool.midpoint &&
          dependency.sourcePointIndices.whereType<int>().isNotEmpty &&
          !dependency.sourcePointIndices.whereType<int>().any(
            (source) => _wouldCreateAttachmentCycle(
              index,
              source,
              includeUpstreamCycles: false,
            ),
          )) {
        return;
      }
      final start = _pointBeforeDrag!.point;
      Point3D position;
      if (_pointDragMode == PointDragMode.height) {
        final projection = _currentProjection();
        final a = worldToScreen(start, camera, projection);
        // Keep the reference in front of the eye even at the closest zoom.
        final heightStep = projection.type == ProjectionType.perspective
            ? dart_math.min(1.0, a.z / 2)
            : 1.0;
        final b = worldToScreen(
          start + Vector3D.unitZ * heightStep,
          camera,
          projection,
        );
        final axis = Offset(b.x - a.x, b.y - a.y);
        // Looking straight down makes the z axis collapse to a screen point.
        // Keep an intuitive upward drag in that view as well.
        var dz = axis.distanceSquared > 16
            ? (delta.dx * axis.dx + delta.dy * axis.dy) / axis.distanceSquared
            : -delta.dy * _computeScaleForCanvas() * 2 / _canvasHeight;
        if (projection.type == ProjectionType.perspective &&
            axis.distanceSquared > 16) {
          final denominator = (1 - dz) * b.z + dz * a.z;
          if (denominator <= 1e-6) return;
          dz = dz * a.z / denominator;
        }
        if (axis.distanceSquared > 16) dz *= heightStep;
        position = Point3D(start.x, start.y, start.z + dz);
      } else {
        final startRay = _screenRay(
          _pointerDownPosition!.dx,
          _pointerDownPosition!.dy,
        );
        final ray = _screenRay(event.localPosition.dx, event.localPosition.dy);
        final a = _intersectWorkingPlane(
          startRay,
          point: start,
          normal: Vector3D.unitZ,
        );
        final b = _intersectWorkingPlane(
          ray,
          point: start,
          normal: Vector3D.unitZ,
        );
        if (ray.direction.z.abs() > 0.02 && a != null && b != null) {
          final offset = b - a;
          position = Point3D(start.x + offset.x, start.y + offset.y, start.z);
        } else {
          // A horizontal plane is edge-on in front/side views.
          final view = camera.viewMatrix();
          final right = Vector3D(view[0], view[4], 0).normalized();
          position =
              start +
              right * (delta.dx * _computeScaleForCanvas() * 2 / _canvasHeight);
        }
      }
      if (![position.x, position.y, position.z].every((v) => v.isFinite))
        return;
      final attachedObject = _pointAttachments[_selectedPointIndex!];
      if (attachedObject != null &&
          attachedObject >= 0 &&
          attachedObject < _objects.length) {
        position = _constrainPointToObject(position, _objects[attachedObject]);
      }
      setState(() {
        final selectedIndex = _selectedPointIndex!;
        _objects[selectedIndex] = _pointBeforeDrag!.copyWith(point: position);
        _propagateConstructionAndAttachmentMoves(selectedIndex);
        _objectsVersion++;
        if (position != start) _pointDragApplied = true;
      });
      if (_pointDragApplied) _boundController?.requireCanvasAdoption();
      return;
    }
    if (event.pointer != _mousePointer || _lastMousePosition == null) return;
    final delta = event.localPosition - _lastMousePosition!;
    _lastMousePosition = event.localPosition;
    if (delta == Offset.zero) return;
    switch (_mouseGesture) {
      case _NavigationGesture.orbit:
        _orbitBy(delta);
      case _NavigationGesture.pan:
        _panBy(delta);
      case _NavigationGesture.none:
        break;
    }
  }

  void _onPointerUp(PointerEvent event) {
    _activePointers.remove(event.pointer);
    if (_activePointers.isEmpty && _multiTouchCameraChanged) {
      _multiTouchCameraChanged = false;
      widget.onViewportChange?.call();
    }
    if (event.pointer == _pointEditPointer) {
      final sceneChanged = _pointDragApplied;
      setState(() {
        if (!_pointMoved && _pointWasSelected) {
          _pointDragMode = _pointDragMode == PointDragMode.plane
              ? PointDragMode.height
              : PointDragMode.plane;
        }
        _pointBeforeDrag = null;
        _pointSceneBeforeDrag = null;
        _constructionPointsBeforeDrag = null;
        _pointDragAffectedIndices = null;
        _pointEditPointer = null;
        _pointDragApplied = false;
      });
      if (sceneChanged) {
        _notifySceneChanged(source: MathCanvasChangeSource.user);
      }
      widget.onViewportChange?.call();
    }
    if (event.pointer != _mousePointer) return;
    _mousePointer = null;
    _lastMousePosition = null;
    _mouseGesture = _NavigationGesture.none;
    widget.onViewportChange?.call();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (!_interactionAllowed(event.kind) &&
        !_activePointers.contains(event.pointer) &&
        event.pointer != _pointEditPointer &&
        event.pointer != _mousePointer) {
      return;
    }
    _activePointers.remove(event.pointer);
    var sceneRolledBack = false;
    setState(() {
      sceneRolledBack = _cancelPointDrag();
      _suppressScale = true;
      _constGroundPos = null;
      _constStartPoint = null;
      _constructionPreview = null;
    });
    if (sceneRolledBack) {
      _notifySceneChanged(source: MathCanvasChangeSource.user);
    }
    _onPointerUp(event);
  }

  void _orbitBy(Offset delta) {
    final nextTheta = _cameraTheta + delta.dx * 0.008;
    final nextPhi = (_cameraPhi + delta.dy * 0.008).clamp(
      -dart_math.pi * 0.49,
      dart_math.pi * 0.49,
    );
    if (!_isUsableCamera(
      Camera3D(
        target: _cameraTarget,
        distance: _cameraDistance,
        theta: nextTheta,
        phi: nextPhi,
      ),
      minimumDistance: _cameraDistance,
    )) {
      return;
    }
    setState(() {
      _cameraTheta = nextTheta;
      _cameraPhi = nextPhi;
    });
    _adoptCurrentCamera(MathCanvasChangeSource.user);
  }

  Camera3D _panCamera(Camera3D cam, Offset delta) {
    final projection = _projectionType == ProjectionType.parallel
        ? Projection3D.parallel(
            width: _canvasWidth,
            height: _canvasHeight,
            scale: cam.distance * _orthographicDistanceScale,
          )
        : _currentProjection();
    return cam.pan(deltaX: delta.dx, deltaY: delta.dy, projection: projection);
  }

  void _panBy(Offset delta) {
    final panned = _panCamera(camera, delta);
    if (!_isUsableCamera(
      Camera3D(
        target: panned.target,
        distance: _cameraDistance,
        theta: _cameraTheta,
        phi: _cameraPhi,
      ),
      minimumDistance: _cameraDistance,
    )) {
      return;
    }
    setState(() => _cameraTarget = panned.target);
    _adoptCurrentCamera(MathCanvasChangeSource.user);
  }

  void _zoomBy(
    double factor, {
    Offset? focalPoint,
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
  }) {
    if (!factor.isFinite || factor <= 0) return;
    final oldDistance = _cameraDistance;
    final newDistance = (oldDistance / factor)
        .clamp(0.25, double.maxFinite)
        .toDouble();
    if ((newDistance - oldDistance).abs() < 1e-10) return;

    var newTarget = _cameraTarget;
    if (focalPoint != null &&
        _projectionType == ProjectionType.parallel &&
        _canvasWidth > 0 &&
        _canvasHeight > 0) {
      final view = camera.viewMatrix();
      final right = Vector3D(view[0], view[4], view[8]);
      final up = Vector3D(view[1], view[5], view[9]);
      final ndcX = 2 * focalPoint.dx / _canvasWidth - 1;
      final ndcY = 1 - 2 * focalPoint.dy / _canvasHeight;
      final aspect = _canvasWidth / _canvasHeight;
      final oldHalfHeight = oldDistance * _orthographicDistanceScale;
      final newHalfHeight = newDistance * _orthographicDistanceScale;
      final difference = oldHalfHeight - newHalfHeight;
      final shift =
          right * (ndcX * difference * aspect) + up * (ndcY * difference);
      newTarget = _cameraTarget + shift;
    }

    if (!_isUsableCamera(
      Camera3D(
        target: newTarget,
        distance: newDistance,
        theta: _cameraTheta,
        phi: _cameraPhi,
      ),
    )) {
      return;
    }

    setState(() {
      _cameraDistance = newDistance;
      _cameraTarget = newTarget;
    });
    _adoptCurrentCamera(source);
    widget.onViewportChange?.call();
  }

  void _setView({required double theta, required double phi}) {
    if (!_isUsableCamera(
      Camera3D(
        target: _cameraTarget,
        distance: _cameraDistance,
        theta: theta,
        phi: phi,
      ),
      minimumDistance: _cameraDistance,
    )) {
      return;
    }
    setState(() {
      _cameraTheta = theta;
      _cameraPhi = phi;
    });
    _adoptCurrentCamera(MathCanvasChangeSource.user);
    widget.onViewportChange?.call();
  }

  void _onScaleStart(ScaleStartDetails details) {
    // The raw pan/zoom listener already handles trackpad gestures.
    _trackpadScale = details.kind == PointerDeviceKind.trackpad;
    if (_mousePointer != null || _trackpadScale) return;
    _lastFocalPoint = details.localFocalPoint;
    _initialScaleDistance = _cameraDistance;
    if (_suppressScale || _multiTouch) return;

    final behavior = ToolInfo.all[_currentTool]!.behavior;
    if (behavior == ToolBehavior.objectAction) {
      _constStartPoint = details.localFocalPoint;
      _lastFocalPoint = details.localFocalPoint;
      return;
    }

    // In construction mode, start tracking a point on the active working
    // plane. The first point uses a coordinate plane; later points use a
    // screen-facing plane through the previous construction point.
    if (behavior == ToolBehavior.construction && _construction != null) {
      _constStartPoint = _pointerDownPosition ?? details.localFocalPoint;
      _constGroundPos = _screenToConstructionPlane(
        _constStartPoint!.dx,
        _constStartPoint!.dy,
        snap: true,
        normalOverride: _constructionPlaneNormal,
      );
      _constPlaneNormal = _constructionPlaneNormal;
      _constHeight = 0;
      _constPointPlaced = false;
      _updateConstructionPreview(_constGroundPos);
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_mousePointer != null || _trackpadScale) return;
    final focalPoint = details.localFocalPoint;
    final scale = details.scale;
    if (details.pointerCount < 2 && (_suppressScale || _multiTouch)) return;

    final behavior = ToolInfo.all[_currentTool]!.behavior;
    if (behavior == ToolBehavior.objectAction && details.pointerCount == 1) {
      _lastFocalPoint = focalPoint;
      return;
    }

    // ===== Construction mode: tap → point on a working plane, drag →
    // adjust height or move across the screen-facing construction plane.
    if (behavior == ToolBehavior.construction &&
        _construction != null &&
        !_constPointPlaced &&
        !_multiTouch &&
        details.pointerCount == 1) {
      if (_constGroundPos != null && _constStartPoint != null) {
        final preview = _constructionPointForDrag(focalPoint);
        _updateConstructionPreview(preview);
      }
      _lastFocalPoint = focalPoint;
      return; // Don't orbit during construction
    }

    // ===== Standard orbit/pan/zoom (Move tool or no construction active)
    if (details.pointerCount == 1) {
      // Single finger: orbit
      final dx = _lastFocalPoint == null
          ? 0.0
          : (focalPoint.dx - _lastFocalPoint!.dx);
      final dy = _lastFocalPoint == null
          ? 0.0
          : (focalPoint.dy - _lastFocalPoint!.dy);

      if (_currentTool == ConstructionTool.panView) {
        _panBy(Offset(dx, dy));
      } else {
        _orbitBy(Offset(dx, dy));
      }
    } else if (details.pointerCount >= 2) {
      // GeoGebra combines two-finger translation and pinch in one gesture.
      final delta = _lastFocalPoint == null
          ? Offset.zero
          : focalPoint - _lastFocalPoint!;
      final startDistance = _initialScaleDistance ?? _cameraDistance;
      final newDistance = (startDistance / scale)
          .clamp(0.25, double.maxFinite)
          .toDouble();
      final panned = _panCamera(
        Camera3D(
          target: _cameraTarget,
          distance: newDistance,
          theta: _cameraTheta,
          phi: _cameraPhi,
        ),
        delta,
      );
      if (!_isUsableCamera(
        Camera3D(
          target: panned.target,
          distance: newDistance,
          theta: _cameraTheta,
          phi: _cameraPhi,
        ),
      )) {
        _lastFocalPoint = focalPoint;
        return;
      }
      if (newDistance != _cameraDistance || delta != Offset.zero) {
        _multiTouchCameraChanged = true;
      }
      setState(() {
        _cameraDistance = newDistance;
        _cameraTarget = panned.target;
      });
      _adoptCurrentCamera(MathCanvasChangeSource.user);
    }

    _lastFocalPoint = focalPoint;
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (_mousePointer != null || _trackpadScale) return;
    if (_suppressScale || _multiTouch) {
      _lastFocalPoint = null;
      _constGroundPos = null;
      _constStartPoint = null;
      _objectActionGestureMoved = false;
      return;
    }
    final behavior = ToolInfo.all[_currentTool]!.behavior;
    if (behavior == ToolBehavior.objectAction && _constStartPoint != null) {
      if (!_objectActionGestureMoved) {
        _performObjectAction(_lastFocalPoint ?? _constStartPoint!);
      }
      _objectActionGestureMoved = false;
      _constStartPoint = null;
      _lastFocalPoint = null;
      widget.onViewportChange?.call();
      return;
    }
    // ===== Construction mode: finalize the point with the latest spatial
    // position. A second sphere point therefore remains in 3D instead of
    // falling back to z=0.
    if (behavior == ToolBehavior.construction &&
        _construction != null &&
        !_constPointPlaced &&
        _constGroundPos != null) {
      _constPointPlaced = true;
      final finalPos = _constructionPointForDrag(
        _lastFocalPoint ?? _constStartPoint!,
      );
      _handleConstructionPoint(finalPos);

      _constGroundPos = null;
      _constStartPoint = null;
      _constPlaneNormal = null;
      _lastFocalPoint = null;
      widget.onViewportChange?.call();
      return;
    }

    // Handle the case where user just tapped without dragging
    if (behavior == ToolBehavior.construction &&
        _construction != null &&
        !_constPointPlaced &&
        _constGroundPos == null &&
        _constStartPoint != null) {
      // Place point on the active working plane at the tap position.
      _constPointPlaced = true;
      final groundPos = _screenToConstructionPlane(
        _constStartPoint!.dx,
        _constStartPoint!.dy,
        snap: true,
      );
      _handleConstructionPoint(groundPos);

      _constGroundPos = null;
      _constStartPoint = null;
      _constPlaneNormal = null;
      _lastFocalPoint = null;
      widget.onViewportChange?.call();
      return;
    }

    _lastFocalPoint = null;
    _constStartPoint = null;
    _constGroundPos = null;
    _constPlaneNormal = null;
    _constructionPreview = null;
    widget.onViewportChange?.call();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (!widget.allowMouseGestures) return;
    if (event is PointerScrollEvent) {
      // Wheel up zooms in, wheel down zooms out. Exponential scaling keeps
      // mouse wheels and high-resolution touchpads consistent.
      final factor = dart_math.exp(-event.scrollDelta.dy * 0.0015);
      _zoomBy(
        factor,
        focalPoint: event.localPosition,
        source: MathCanvasChangeSource.user,
      );
    }
  }

  void _onPointerPanZoomStart(PointerPanZoomStartEvent event) {
    if (!widget.allowMouseGestures) return;
    _focusNode.requestFocus();
    _panZoomInitialDistance = _cameraDistance;
  }

  void _onPointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (!widget.allowMouseGestures) return;
    final initialDistance = _panZoomInitialDistance ?? _cameraDistance;
    final newDistance = (initialDistance / event.scale)
        .clamp(0.25, double.maxFinite)
        .toDouble();
    final panned = _panCamera(
      Camera3D(
        target: _cameraTarget,
        distance: newDistance,
        theta: _cameraTheta,
        phi: _cameraPhi,
      ),
      event.panDelta,
    );
    if (!_isUsableCamera(
      Camera3D(
        target: panned.target,
        distance: newDistance,
        theta: _cameraTheta,
        phi: _cameraPhi,
      ),
    )) {
      return;
    }
    setState(() {
      _cameraDistance = newDistance;
      _cameraTarget = panned.target;
    });
    _adoptCurrentCamera(MathCanvasChangeSource.user);
  }

  void _onPointerPanZoomEnd(PointerPanZoomEndEvent event) {
    if (!widget.allowMouseGestures) return;
    _panZoomInitialDistance = null;
    widget.onViewportChange?.call();
  }

  bool _interactionAllowed(PointerDeviceKind kind) => switch (kind) {
    PointerDeviceKind.mouse ||
    PointerDeviceKind.trackpad => widget.allowMouseGestures,
    PointerDeviceKind.touch ||
    PointerDeviceKind.stylus ||
    PointerDeviceKind.invertedStylus => widget.allowTouchGestures,
    _ => widget.allowMouseGestures || widget.allowTouchGestures,
  };

  // ==================================================================
  // Construction click handling
  // ==================================================================

  /// Compute the orthographic scale matching the painter's projection.
  double _computeScaleForCanvas() {
    return _cameraDistance.clamp(0.25, double.maxFinite) *
        _orthographicDistanceScale;
  }

  Ray3D _screenRay(double screenX, double screenY) {
    final cam = camera;
    final viewMatrix = cam.viewMatrix();
    final pos = cam.position;
    final right = Vector3D(viewMatrix[0], viewMatrix[4], viewMatrix[8]);
    final up = Vector3D(viewMatrix[1], viewMatrix[5], viewMatrix[9]);
    final forward = (_cameraTarget - pos).normalized();
    final ndcX = 2 * screenX / _canvasWidth - 1;
    final ndcY = 1 - 2 * screenY / _canvasHeight;
    final aspect = _canvasWidth / _canvasHeight;

    if (_projectionType == ProjectionType.parallel) {
      final halfHeight = _computeScaleForCanvas();
      final offset =
          right * (ndcX * halfHeight * aspect) + up * (ndcY * halfHeight);
      return Ray3D(pos + offset, forward);
    }

    final tanHalfFov = dart_math.tan(dart_math.pi / 6);
    return Ray3D(
      pos,
      (forward +
              right * (ndcX * tanHalfFov * aspect) +
              up * (ndcY * tanHalfFov))
          .normalized(),
    );
  }

  Point3D? _intersectWorkingPlane(
    Ray3D ray, {
    required Point3D point,
    required Vector3D normal,
  }) => intersectRayPlane(
    ray,
    point: point,
    normal: normal,
    allowBehind: _projectionType == ProjectionType.parallel,
  );

  Projection3D _currentProjection({bool includeHidden = false}) {
    return _projectionType == ProjectionType.parallel
        ? Projection3D.parallel(
            width: _canvasWidth,
            height: _canvasHeight,
            scale: _computeScaleForCanvas(),
          )
        : Projection3D.perspective(
            width: _canvasWidth,
            height: _canvasHeight,
            fov: 60,
            far: _perspectiveFarPlane(
              _objects,
              _cameraTarget,
              _cameraDistance,
              preview: _constructionPreview,
              includeHidden: includeHidden,
            ),
          );
  }

  Vector3D get _constructionPlaneNormal {
    if ((_construction?.points ?? const <Point3D>[]).isEmpty) {
      return Vector3D.unitZ;
    }
    return (_cameraTarget - camera.position).normalized();
  }

  Point3D? _nearestSnappedPoint(double screenX, double screenY) {
    if (_canvasWidth <= 0 || _canvasHeight <= 0) return null;
    final projection = _currentProjection();
    bool pointInDepthRange(Point3D point) {
      final depth = worldToScreen(point, camera, projection).z;
      return projection.type == ProjectionType.parallel ||
          (depth >= projection.near && depth <= projection.far);
    }

    final candidates = <Point3D>[
      if (pointInDepthRange(Point3D.origin)) Point3D.origin,
    ];
    if (const {
      ConstructionTool.polygon,
      ConstructionTool.area,
      ConstructionTool.polyline,
      ConstructionTool.locus,
    }.contains(_currentTool)) {
      final points = _construction?.points ?? const <Point3D>[];
      if (points.isNotEmpty && pointInDepthRange(points.first)) {
        candidates.add(points.first);
      }
    }
    final surfaceCandidates = <Point3D>[];
    final parallelSphereHits = Set<Point3D>.identity();
    final segmentCandidates = Set<Point3D>.identity();
    final occlusionSensitiveCandidates = Set<Point3D>.identity();
    final occlusionCandidateSupportTriangles =
        Map<Point3D, Map<Object3D, Set<int>>>.identity();

    void addSegmentCandidate(
      Point3D a,
      Point3D b, {
      bool excludeOccluded = false,
      Object3D? occlusionSurface,
      Set<int>? supportTriangles,
    }) {
      if (projection.type == ProjectionType.perspective) {
        final depthA = worldToScreen(a, camera, projection).z;
        final depthB = worldToScreen(b, camera, projection).z;
        final delta = depthB - depthA;
        if (!depthA.isFinite || !depthB.isFinite) return;
        if (delta.abs() < 1e-12) {
          if (depthA < projection.near || depthA > projection.far) return;
        } else {
          final nearT = (projection.near - depthA) / delta;
          final farT = (projection.far - depthA) / delta;
          final start = dart_math.max(0.0, dart_math.min(nearT, farT));
          final end = dart_math.min(1.0, dart_math.max(nearT, farT));
          if (start > end) return;
          final edge = b - a;
          b = a + edge * end;
          a = a + edge * start;
        }
      }
      final aScreen = worldToScreen(a, camera, projection);
      final bScreen = worldToScreen(b, camera, projection);
      final dx = bScreen.x - aScreen.x;
      final dy = bScreen.y - aScreen.y;
      final lengthSquared = dx * dx + dy * dy;
      final t = lengthSquared < 1e-9
          ? 0.0
          : ((screenX - aScreen.x) * dx + (screenY - aScreen.y) * dy) /
                lengthSquared;
      var clampedT = t.clamp(0.0, 1.0).toDouble();
      if (projection.type == ProjectionType.perspective &&
          aScreen.z > 0 &&
          bScreen.z > 0) {
        clampedT =
            clampedT *
            aScreen.z /
            ((1 - clampedT) * bScreen.z + clampedT * aScreen.z);
      }
      final candidate = Point3D(
        a.x + (b.x - a.x) * clampedT,
        a.y + (b.y - a.y) * clampedT,
        a.z + (b.z - a.z) * clampedT,
      );
      candidates.add(candidate);
      segmentCandidates.add(candidate);
      if (excludeOccluded) {
        occlusionSensitiveCandidates.add(candidate);
        if (occlusionSurface != null) {
          occlusionCandidateSupportTriangles
              .putIfAbsent(candidate, () => Map<Object3D, Set<int>>.identity())
              .putIfAbsent(occlusionSurface, () => <int>{})
              .addAll(supportTriangles ?? const <int>{});
        }
      }
    }

    final ray = _screenRay(screenX, screenY);
    for (final object in _objects) {
      if (!object.visible ||
          object.opacity <= 0 ||
          ((object.color >> 24) & 0xFF) == 0) {
        continue;
      }
      switch (object.type) {
        case Object3DType.point:
          if (pointInDepthRange(object.point)) {
            candidates.add(object.point);
            occlusionSensitiveCandidates.add(object.point);
          }
        case Object3DType.line:
          candidates.addAll([object.pointA, object.pointB]);
          occlusionSensitiveCandidates.addAll([object.pointA, object.pointB]);
          final endpoints = clipLineToView(object, camera, projection);
          if (endpoints.length == 2)
            addSegmentCandidate(
              endpoints[0],
              endpoints[1],
              excludeOccluded: true,
            );
        case Object3DType.surface:
        case Object3DType.polyhedron:
          final vertexSupportTriangles = List.generate(
            object.vertices.length,
            (_) => <int>{},
          );
          final edgeSupportTriangles = <(int, int), Set<int>>{};
          (int, int) edgeKey(int first, int second) =>
              first < second ? (first, second) : (second, first);
          for (var i = 0; i + 2 < object.indices.length; i += 3) {
            final a = object.indices[i];
            final b = object.indices[i + 1];
            final c = object.indices[i + 2];
            if (a < 0 ||
                a >= object.vertices.length ||
                b < 0 ||
                b >= object.vertices.length ||
                c < 0 ||
                c >= object.vertices.length) {
              continue;
            }
            for (final vertex in [a, b, c]) {
              vertexSupportTriangles[vertex].add(i);
            }
            for (final edge in [(a, b), (b, c), (c, a)]) {
              edgeSupportTriangles
                  .putIfAbsent(edgeKey(edge.$1, edge.$2), () => <int>{})
                  .add(i);
            }
          }
          for (var i = 0; i < object.vertices.length; i++) {
            final vertex = object.vertices[i];
            candidates.add(vertex);
            occlusionSensitiveCandidates.add(vertex);
            occlusionCandidateSupportTriangles
                .putIfAbsent(vertex, () => Map<Object3D, Set<int>>.identity())
                .putIfAbsent(object, () => <int>{})
                .addAll(vertexSupportTriangles[i]);
          }
          if (object.type == Object3DType.polyhedron) {
            occlusionSensitiveCandidates.addAll(object.vertices);
            if (object.showEdges && object.edgeWidth > 0) {
              final edgeNormals = <(int, int), List<Vector3D>>{};
              void addEdge(int first, int second, Vector3D normal) {
                final key = first < second ? (first, second) : (second, first);
                edgeNormals.putIfAbsent(key, () => []).add(normal);
              }

              for (var i = 0; i + 2 < object.indices.length; i += 3) {
                final a = object.indices[i];
                final b = object.indices[i + 1];
                final c = object.indices[i + 2];
                if (a < 0 ||
                    a >= object.vertices.length ||
                    b < 0 ||
                    b >= object.vertices.length ||
                    c < 0 ||
                    c >= object.vertices.length) {
                  continue;
                }
                final first = object.vertices[a];
                final second = object.vertices[b];
                final third = object.vertices[c];
                final normal = _normalizedTriangleNormal(first, second, third);
                if (normal == null ||
                    _clipPolygonToDepthRange(
                          [first, second, third],
                          camera,
                          projection,
                        ).length <
                        3) {
                  continue;
                }
                addEdge(a, b, normal);
                addEdge(b, c, normal);
                addEdge(c, a, normal);
              }

              for (final entry in edgeNormals.entries) {
                final normals = entry.value;
                final firstNormal = normals.first;
                final isCrease =
                    normals.length == 1 ||
                    normals.any(
                      (normal) => firstNormal.dot(normal).abs() < 0.9999,
                    );
                if (!isCrease) continue;
                final (first, second) = entry.key;
                addSegmentCandidate(
                  object.vertices[first],
                  object.vertices[second],
                  excludeOccluded: true,
                  occlusionSurface: object,
                  supportTriangles: edgeSupportTriangles[entry.key],
                );
              }
            }
          } else {
            for (var i = 0; i + 2 < object.indices.length; i += 3) {
              final a = object.indices[i];
              final b = object.indices[i + 1];
              final c = object.indices[i + 2];
              if (a < 0 ||
                  a >= object.vertices.length ||
                  b < 0 ||
                  b >= object.vertices.length ||
                  c < 0 ||
                  c >= object.vertices.length) {
                continue;
              }
              addSegmentCandidate(
                object.vertices[a],
                object.vertices[b],
                excludeOccluded: true,
                occlusionSurface: object,
                supportTriangles: edgeSupportTriangles[edgeKey(a, b)],
              );
              addSegmentCandidate(
                object.vertices[b],
                object.vertices[c],
                excludeOccluded: true,
                occlusionSurface: object,
                supportTriangles: edgeSupportTriangles[edgeKey(b, c)],
              );
              addSegmentCandidate(
                object.vertices[c],
                object.vertices[a],
                excludeOccluded: true,
                occlusionSurface: object,
                supportTriangles: edgeSupportTriangles[edgeKey(c, a)],
              );
            }
          }
        case Object3DType.curve:
          candidates.addAll(object.vertices);
          occlusionSensitiveCandidates.addAll(object.vertices);
          for (var i = 1; i < object.vertices.length; i++) {
            if (!object.curveStarts.contains(i)) {
              addSegmentCandidate(
                object.vertices[i - 1],
                object.vertices[i],
                excludeOccluded: true,
              );
            }
          }
        case Object3DType.sphere:
          candidates.add(object.sphereCenter);
          final centerToRay = object.sphereCenter - ray.origin;
          final alongRay = centerToRay.dot(ray.direction);
          final closest = ray.origin + ray.direction * alongRay;
          final perpendicular = closest - object.sphereCenter;
          final scale = dart_math.max(
            perpendicular.x.abs(),
            dart_math.max(perpendicular.y.abs(), perpendicular.z.abs()),
          );
          final distanceToRay = scale == 0
              ? 0.0
              : Vector3D(
                      perpendicular.x / scale,
                      perpendicular.y / scale,
                      perpendicular.z / scale,
                    ).magnitude *
                    scale;
          final radius = object.sphereRadius.abs();
          if (distanceToRay <= radius) {
            final ratio = radius == 0 ? 0.0 : distanceToRay / radius;
            final offset =
                radius * dart_math.sqrt(dart_math.max(0.0, 1 - ratio * ratio));
            if (projection.type != ProjectionType.perspective) {
              final hit = ray.pointAt(alongRay - offset);
              if (hit.x.isFinite && hit.y.isFinite && hit.z.isFinite) {
                surfaceCandidates.add(hit);
                parallelSphereHits.add(hit);
              }
              break;
            }
            for (final hitDistance in [alongRay - offset, alongRay + offset]) {
              if (hitDistance < 0) continue;
              final hit = ray.pointAt(hitDistance);
              final depth = worldToScreen(hit, camera, projection).z;
              if (projection.type == ProjectionType.perspective &&
                  (depth < projection.near || depth > projection.far)) {
                continue;
              }
              surfaceCandidates.add(hit);
              break;
            }
          }
        case Object3DType.vector:
          final endpoint = object.point + object.vector;
          candidates.addAll([object.point, endpoint]);
          occlusionSensitiveCandidates.addAll([object.point, endpoint]);
          addSegmentCandidate(object.point, endpoint, excludeOccluded: true);
        case Object3DType.plane:
          final equation = _normalizedPlaneEquation(object);
          if (equation == null) break;
          final hit = _intersectWorkingPlane(
            ray,
            point: equation.origin,
            normal: equation.normal,
          );
          if (hit != null && _withinRenderedPlaneGrid(object, hit)) {
            surfaceCandidates.add(hit);
            occlusionSensitiveCandidates.add(hit);
          }
      }
    }

    Point3D? nearestIn(List<Point3D> points, {bool resolveDepth = false}) {
      Point3D? nearest;
      var nearestDistance = 14.0;
      var nearestDepth = double.infinity;
      for (final candidate in points) {
        final screen = worldToScreen(candidate, camera, projection);
        final nearTolerance = segmentCandidates.contains(candidate)
            ? 1e-9 * dart_math.max(1.0, projection.near.abs())
            : 0.0;
        final farTolerance = segmentCandidates.contains(candidate)
            ? 1e-9 * dart_math.max(1.0, projection.far.abs())
            : 0.0;
        if (projection.type == ProjectionType.perspective &&
            (!screen.z.isFinite ||
                screen.z < projection.near - nearTolerance ||
                screen.z > projection.far + farTolerance)) {
          continue;
        }
        final dx = screen.x - screenX;
        final dy = screen.y - screenY;
        // Parallel sphere hits lie on the screen ray even when large world
        // coordinates lose their small perpendicular offset on reprojection.
        final pixelDistance = parallelSphereHits.contains(candidate)
            ? 0.0
            : dart_math.sqrt(dx * dx + dy * dy);
        if (pixelDistance < 14.0 &&
            occlusionSensitiveCandidates.contains(candidate) &&
            _isPointOccludedByOpaqueSurface(
              candidate,
              candidateSupportTriangles:
                  occlusionCandidateSupportTriangles[candidate],
            )) {
          continue;
        }
        final pixelTie =
            resolveDepth && (pixelDistance - nearestDistance).abs() <= 1e-7;
        final candidateIsSegment = segmentCandidates.contains(candidate);
        final nearestIsSegment =
            nearest != null && segmentCandidates.contains(nearest);
        final preferPointFeature =
            pixelTie && nearestIsSegment && !candidateIsSegment;
        final preferFrontmostPoint =
            pixelTie &&
            !nearestIsSegment &&
            !candidateIsSegment &&
            screen.z < nearestDepth;
        if (pixelDistance < 14.0 &&
            (pixelDistance < nearestDistance - (resolveDepth ? 1e-7 : 0) ||
                preferPointFeature ||
                preferFrontmostPoint)) {
          nearestDistance = pixelDistance;
          nearestDepth = screen.z;
          nearest = candidate;
        }
      }
      return nearest;
    }

    // Resolve equal screen-space hits by camera depth for every candidate
    // type. Independent points are only one source of snap candidates; mesh
    // vertices and line/curve endpoints can overlap them as well.
    final nearestCandidate = nearestIn(candidates, resolveDepth: true);
    return nearestCandidate ?? nearestIn(surfaceCandidates, resolveDepth: true);
  }

  Point3D _screenToConstructionPlane(
    double screenX,
    double screenY, {
    required bool snap,
    Vector3D? normalOverride,
  }) {
    if (snap && _currentTool != ConstructionTool.point) {
      final snapped = _nearestSnappedPoint(screenX, screenY);
      if (snapped != null) return snapped;
    }

    final ray = _screenRay(screenX, screenY);
    final points = _construction?.points ?? const <Point3D>[];
    final normal =
        normalOverride ??
        (points.isEmpty ? Vector3D.unitZ : _constructionPlaneNormal);
    final planePoint = points.isEmpty ? Point3D.origin : points.last;
    final hit = _intersectWorkingPlane(ray, point: planePoint, normal: normal);
    if (hit != null) return hit;

    final ground = _intersectWorkingPlane(
      ray,
      point: Point3D.origin,
      normal: Vector3D.unitZ,
    );
    if (ground != null) return ground;

    // In a front or side view the camera ray is parallel to xOy. Choose the
    // visible vertical coordinate plane so a click still carries both a
    // horizontal and a vertical coordinate instead of collapsing to target.
    final verticalNormal = ray.direction.x.abs() > ray.direction.y.abs()
        ? Vector3D.unitX
        : Vector3D.unitY;
    final verticalPlane = _intersectWorkingPlane(
      ray,
      point: _cameraTarget,
      normal: verticalNormal,
    );
    final fallback = verticalPlane ?? _cameraTarget;
    return _currentTool == ConstructionTool.point
        ? Point3D(fallback.x, fallback.y, 0)
        : fallback;
  }

  Point3D _constructionPointForDrag(Offset focalPoint) {
    final points = _construction?.points ?? const <Point3D>[];
    if (points.isNotEmpty) {
      final snapped = _nearestSnappedPoint(focalPoint.dx, focalPoint.dy);
      if (snapped != null) return snapped;
      final point = _screenToConstructionPlane(
        focalPoint.dx,
        focalPoint.dy,
        snap: true,
        normalOverride: _constPlaneNormal,
      );
      return _snapToConstructionGeometry(point);
    }

    final pixelsPerWorldUnit =
        _canvasHeight / (_cameraDistance * _orthographicDistanceScale * 2);
    _constHeight =
        -((focalPoint.dy - (_constStartPoint?.dy ?? focalPoint.dy)) /
            pixelsPerWorldUnit);
    final base = _constGroundPos ?? Point3D.origin;
    return Point3D(base.x, base.y, base.z + _constHeight);
  }

  Point3D _snapToConstructionGeometry(Point3D point) {
    double snap(double value) {
      final step = value.abs() < 5 ? 0.5 : 1.0;
      final rounded = (value / step).round() * step;
      return (value - rounded).abs() < 0.08 ? rounded : value;
    }

    final points = _construction?.points ?? const <Point3D>[];
    final normal = _constPlaneNormal;
    if (points.isNotEmpty && normal != null && normal.magnitude > 1e-9) {
      final view = camera.viewMatrix();
      final right = Vector3D(view[0], view[4], view[8]).normalized();
      final up = right.cross(normal).normalized();
      final anchor = points.last;
      final relative = point - anchor;
      final snappedU = snap(relative.dot(right));
      final snappedV = snap(relative.dot(up));
      return anchor + right * snappedU + up * snappedV;
    }

    return Point3D(snap(point.x), snap(point.y), snap(point.z));
  }

  void _updateConstructionPreview(Point3D? point) {
    if (point == null || _construction == null) return;
    setState(() {
      _constructionPreviewPoint = point;
      _construction!.updatePreviewPoint(
        point,
        workingPlaneNormal: _constPlaneNormal,
      );
      _constructionPreview = _construction?.previewObject;
      _objectsVersion++;
    });
  }

  /// Handle a placed 3D point during construction.
  /// Advances the construction state and creates the object when ready.
  bool _isConstructionClosureClick() {
    const closureTools = {
      ConstructionTool.polygon,
      ConstructionTool.locus,
      ConstructionTool.polyline,
      ConstructionTool.area,
    };
    final construction = _construction;
    final position = _lastFocalPoint ?? _constStartPoint;
    if (construction == null ||
        !closureTools.contains(_currentTool) ||
        construction.points.length < 3 ||
        position == null) {
      return false;
    }
    final projection = _currentProjection();
    final first = worldToScreen(construction.points.first, camera, projection);
    if (!_isConstructionPointVisible(first, projection)) return false;
    const closureRadius = 14.0;
    final dx = first.x - position.dx;
    final dy = first.y - position.dy;
    return dx * dx + dy * dy <= closureRadius * closureRadius;
  }

  bool _isConstructionPointVisible(ScreenPoint point, Projection3D projection) {
    return point.x.isFinite &&
        point.y.isFinite &&
        point.x >= 0 &&
        point.x <= projection.width &&
        point.y >= 0 &&
        point.y <= projection.height &&
        (projection.type != ProjectionType.perspective ||
            (point.z.isFinite &&
                point.z >= projection.near &&
                point.z <= projection.far));
  }

  bool _isFirstConstructionPointVisible() {
    final points = _construction?.points;
    if (points == null || points.isEmpty) return true;
    final projection = _currentProjection();
    final first = worldToScreen(points.first, camera, projection);
    return _isConstructionPointVisible(first, projection);
  }

  void _handleConstructionPoint(Point3D worldPt) {
    if (_currentTool == ConstructionTool.text) {
      _showTextInput(worldPt);
      _constPointPlaced = false;
      return;
    }
    final construction = _construction;
    if (construction == null) return;

    int? pointOnObjectTargetIndex;
    if (_currentTool == ConstructionTool.pointOnObject) {
      final selectionPosition = _constStartPoint;
      final targetIndex = selectionPosition == null
          ? null
          : _hitObjectIndex(selectionPosition);
      if (targetIndex == null) {
        construction.rejectMissingPointTarget();
        _constPointPlaced = false;
        widget.onToolInstruction?.call(construction.currentInstruction);
        return;
      }
      pointOnObjectTargetIndex = targetIndex;
      final target = _objects[targetIndex];
      final placementPosition = _lastFocalPoint ?? selectionPosition;
      if (placementPosition != null) {
        worldPt = _pointOnObjectAtScreen(target, placementPosition, worldPt);
      } else {
        worldPt = _constrainPointToObject(worldPt, target);
      }
    }
    final previousPointCount = construction.points.length;
    final sourcePointIndex = _sourcePointIndexAt(worldPt);
    final closeToFirstPoint = _isConstructionClosureClick();
    final action = construction.addPoint(
      worldPt,
      workingPlaneNormal: _constPlaneNormal,
      closeToFirstPoint: closeToFirstPoint,
      allowWorldClosure: _isFirstConstructionPointVisible(),
    );
    if (construction.points.isEmpty) {
      _constructionPointSources.clear();
    } else if (construction.points.length > previousPointCount) {
      _constructionPointSources.add(sourcePointIndex);
    }
    switch (action) {
      case ConstructionAction.complete:
        final result = construction.result;
        if (result != null) {
          final canonicalName = ToolInfo.all[_currentTool]!.name;
          final name = _label(canonicalName);
          var number = 1;
          while (_objects.any(
            (object) =>
                object.generatedLabelSource == '$canonicalName$number' ||
                object.label == '$name$number',
          )) {
            number++;
          }
          final keepMeasurement = const {
            ConstructionTool.angle,
            ConstructionTool.distance,
            ConstructionTool.area,
          }.contains(_currentTool);
          final canonicalLabel = keepMeasurement
              ? result.label ?? canonicalName
              : '$canonicalName$number';
          final obj = result.copyWith(
            label: keepMeasurement ? _label(canonicalLabel) : '$name$number',
            generatedLabelSource: canonicalLabel,
            documentId: _newDocumentObjectId(
              _objects.map((object) => object.documentId).toSet(),
            ),
          );
          if (widget.onObjectCreated != null) {
            final objectVersionBeforeCallback = _objectsVersion;
            _completingConstruction = true;
            Object? callbackError;
            StackTrace? callbackStack;
            try {
              widget.onObjectCreated!(obj);
            } catch (error, stack) {
              callbackError = error;
              callbackStack = stack;
            } finally {
              _completingConstruction = false;
            }
            if (callbackError != null) {
              final controller = _boundController;
              if (_objectsVersion != objectVersionBeforeCallback) {
                final revision = controller?.adoptObjects(
                  _objects,
                  source: MathCanvasChangeSource.user,
                  deferNotification: true,
                );
                controller?.publishAdoptedObjects(revision);
              } else {
                controller?.adoptObjectDocumentMetadata(_objects);
              }
              Error.throwWithStackTrace(callbackError, callbackStack!);
            }
          } else {
            setState(() {
              _objects.add(obj);
              _objectsVersion++;
            });
          }
          final objectIndex = _objects.indexWhere(
            (object) => object.documentId == obj.documentId,
          );
          if (objectIndex >= 0 &&
              _constructionPointSources.any((index) => index != null)) {
            _constructionDependencies[objectIndex] = _SolidSourceDependency(
              tool: _currentTool,
              points: _currentTool == ConstructionTool.polygon
                  ? construction.points
                        .take(construction.points.length - 1)
                        .toList()
                  : construction.points,
              sourcePointIndices: _currentTool == ConstructionTool.polygon
                  ? _constructionPointSources
                        .take(_constructionPointSources.length - 1)
                        .toList()
                  : _constructionPointSources,
              workingPlaneNormal: _constPlaneNormal ?? Vector3D.unitZ,
              polygonSides: widget.polygonSides,
            );
          }
          VoidCallback? selectionCallback;
          if (_currentTool == ConstructionTool.point ||
              _currentTool == ConstructionTool.pointOnObject) {
            final index = _objects.indexWhere(
              (object) => object.documentId == obj.documentId,
            );
            if (index >= 0) {
              setState(() {
                _selectedPointIndex = index;
                _pointDragMode = PointDragMode.height;
                if (pointOnObjectTargetIndex != null) {
                  _pointAttachments[index] = pointOnObjectTargetIndex;
                }
              });
              selectionCallback = () =>
                  widget.onSelectionChanged?.call(_objects[index]);
            }
          }
          _notifySceneChanged(
            source: MathCanvasChangeSource.user,
            beforeSceneCallbacks: selectionCallback,
          );
        }
        _construction = ConstructionState(
          tool: _currentTool,
          polygonSides: widget.polygonSides,
        );
        _constructionPointSources.clear();
        break;
      case ConstructionAction.advanceStep:
        // Continue to next step
        break;
      case ConstructionAction.awaitInput:
        // Wait for more input
        break;
      case ConstructionAction.reset:
        _construction = ConstructionState(
          tool: _currentTool,
          polygonSides: widget.polygonSides,
        );
        _constructionPointSources.clear();
        break;
    }
    widget.onToolInstruction?.call(_construction?.currentInstruction ?? '');

    // Reset the placement guard so the next gesture can place a point
    // (needed for tap-based construction where _onScaleStart won't fire again)
    _constPointPlaced = false;

    // Update preview objects
    _objectsVersion++;
    _constructionPreview = _construction?.previewObject;
  }

  Future<void> _showTextInput(Point3D point) async {
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _dialog(
        dialogContext,
        _TextAnnotationDialog(
          title: _label('添加文本'),
          hint: _label('输入要显示的内容'),
          cancelLabel: _label('取消'),
          addLabel: _label('添加'),
        ),
      ),
    );
    if (!mounted || text == null || text.trim().isEmpty) return;
    _appendCreatedObject(
      Object3D.text(point, text: text.trim(), color: 0xFF1565C0),
    );
  }

  // ==================================================================
  // Build
  // ==================================================================

  void _handleViewAction(_ViewAction action) {
    switch (action) {
      case _ViewAction.fit:
        fitToView(source: MathCanvasChangeSource.user);
      case _ViewAction.zoomIn:
        zoomIn(source: MathCanvasChangeSource.user);
      case _ViewAction.zoomOut:
        zoomOut(source: MathCanvasChangeSource.user);
      case _ViewAction.toggleAxes:
        toggleAxes();
      case _ViewAction.togglePlane:
        togglePlane();
      case _ViewAction.toggleGrid:
        toggleGrid();
      case _ViewAction.parallelProjection:
        setProjectionType(
          ProjectionType.parallel,
          source: MathCanvasChangeSource.user,
        );
      case _ViewAction.perspectiveProjection:
        setProjectionType(
          ProjectionType.perspective,
          source: MathCanvasChangeSource.user,
        );
      case _ViewAction.standardView:
        resetView(source: MathCanvasChangeSource.user);
      case _ViewAction.topView:
        _setView(theta: _defaultTheta, phi: dart_math.pi * 0.49);
      case _ViewAction.frontView:
        _setView(theta: dart_math.pi, phi: 0);
      case _ViewAction.sideView:
        _setView(theta: dart_math.pi / 2, phi: 0);
    }
  }

  Widget _floatingControl({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 2,
        shape: const CircleBorder(),
        child: IconButton(
          icon: Icon(icon, size: 21),
          tooltip: tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            fixedSize: const Size(40, 40),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ),
    );
  }

  Widget _tool(
    IconData icon,
    String label,
    _ViewAction action, {
    bool? enabled,
    bool? selected,
  }) => PlotTool(
    icon,
    _label(label),
    () => _handleViewAction(action),
    enabled: enabled,
    selected: selected,
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        _canvasWidth = constraints.maxWidth;
        _canvasHeight = constraints.maxHeight;
        // Leave the middle of a very short canvas free for orbit gestures.
        final horizontalControls = constraints.maxHeight < 200;
        final editablePoint = _toolSupportsPointEditing ? selectedPoint : null;
        // Selection panels reserve space for a single column of controls.
        final hasSelectionPanel =
            editablePoint != null ||
            (_currentTool == ConstructionTool.move && selectedObject != null);
        final zoomInMenu =
            constraints.maxHeight < 104 ||
            (horizontalControls &&
                (constraints.maxWidth < 152 || hasSelectionPanel));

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
        return Focus(
          focusNode: _focusNode,
          child: MouseRegion(
            cursor: _currentTool == ConstructionTool.move
                ? SystemMouseCursors.grab
                : SystemMouseCursors.precise,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: _onPointerDown,
                    onPointerMove: _onPointerMove,
                    onPointerUp: _onPointerUp,
                    onPointerCancel: _onPointerCancel,
                    onPointerSignal: _onPointerSignal,
                    onPointerPanZoomStart: _onPointerPanZoomStart,
                    onPointerPanZoomUpdate: _onPointerPanZoomUpdate,
                    onPointerPanZoomEnd: _onPointerPanZoomEnd,
                    child: RawGestureDetector(
                      behavior: HitTestBehavior.opaque,
                      gestures: {
                        _CanvasScaleRecognizer:
                            GestureRecognizerFactoryWithHandlers<
                              _CanvasScaleRecognizer
                            >(_CanvasScaleRecognizer.new, (recognizer) {
                              recognizer
                                ..supportedDevices = supportedDevices
                                ..gestureSettings =
                                    MediaQuery.maybeGestureSettingsOf(context)
                                ..onStart = _onScaleStart
                                ..onUpdate = _onScaleUpdate
                                ..onEnd = _onScaleEnd;
                            }),
                      },
                      child: CustomPaint(
                        painter: MathCanvas3DPainter(
                          cameraDistance: _cameraDistance,
                          cameraTheta: _cameraTheta,
                          cameraPhi: _cameraPhi,
                          cameraTarget: _cameraTarget,
                          projectionType: _projectionType,
                          showAxes: _showAxes,
                          showPlane: _showPlane,
                          showGrid: _showGrid,
                          showLabels: _showLabels,
                          objects: _objects,
                          labelResolver: widget.labelResolver,
                          resolvedGeneratedLabels: [
                            for (final object in _objects)
                              object.generatedLabelSource == null
                                  ? null
                                  : _displayLabel(object),
                          ],
                          selectedPoint: editablePoint,
                          pointDragMode: _pointDragMode,
                          constructionPreview: _constructionPreview,
                          objectsVersion: _objectsVersion,
                          canvasWidth: _canvasWidth,
                          canvasHeight: _canvasHeight,
                          backgroundColor: cs.surface,
                          axisColor: cs.onSurface,
                          gridColor: cs.outlineVariant.withValues(alpha: 0.45),
                          labelColor: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  if (editablePoint != null)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      right: 60,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: TextButton.icon(
                          key: const ValueKey('point-drag-mode'),
                          style: TextButton.styleFrom(
                            backgroundColor: cs.surfaceContainerHigh,
                            foregroundColor: cs.onSurface,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                MathUiTokens.cornerRadius,
                              ),
                            ),
                          ),
                          icon: Icon(
                            _pointDragMode == PointDragMode.height
                                ? Icons.height
                                : Icons.open_with,
                            size: 20,
                          ),
                          onPressed: () => setState(() {
                            _pointDragMode =
                                _pointDragMode == PointDragMode.plane
                                ? PointDragMode.height
                                : PointDragMode.plane;
                          }),
                          label: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_displayLabel(editablePoint) ?? _label('点')} · ${_label(_pointDragMode == PointDragMode.height ? '高度移动' : '平面移动')} · ${_label('点击切换')}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              Text(
                                'x ${editablePoint.point.x.toStringAsFixed(2)}  y ${editablePoint.point.y.toStringAsFixed(2)}  z ${editablePoint.point.z.toStringAsFixed(2)}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_currentTool == ConstructionTool.move &&
                      selectedObject != null)
                    Positioned(
                      top: 8,
                      left: 8,
                      bottom: 8,
                      right: 60,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 340),
                          child: _SolidStyleControls(
                            key: const ValueKey('solid-style-controls'),
                            object: selectedObject!,
                            labelResolver: widget.labelResolver,
                            dialogBuilder: widget.dialogBuilder,
                            onColorChanged: (color) =>
                                _updateSelectedObjectStyle(
                                  color: color,
                                  source: MathCanvasChangeSource.user,
                                ),
                            onEdgeWidthChanged: (width) =>
                                _updateSelectedObjectStyle(
                                  edgeWidth: width,
                                  source: MathCanvasChangeSource.user,
                                ),
                            onShowEdgesChanged: (showEdges) =>
                                _updateSelectedObjectStyle(
                                  showEdges: showEdges,
                                  source: MathCanvasChangeSource.user,
                                ),
                            onDelete: () => _deleteSelectedObject(
                              source: MathCanvasChangeSource.user,
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    key: const ValueKey('plot-tools'),
                    top: 8,
                    right: 8,
                    child: Material(
                      color: cs.surface,
                      elevation: 2,
                      shape: const CircleBorder(),
                      child: PlotToolsButton(
                        canvasWidth: constraints.maxWidth,
                        title: _label('3D 绘图工具'),
                        sections: [
                          if (zoomInMenu)
                            PlotToolSection(_label('缩放'), [
                              _tool(Icons.fit_screen, '缩放至适合', _ViewAction.fit),
                              _tool(Icons.add, '放大', _ViewAction.zoomIn),
                              _tool(Icons.remove, '缩小', _ViewAction.zoomOut),
                            ]),
                          PlotToolSection(_label('显示与投影'), [
                            _tool(
                              Icons.straighten,
                              '坐标轴',
                              _ViewAction.toggleAxes,
                              enabled: _showAxes,
                            ),
                            _tool(
                              Icons.crop_square,
                              'xOy 平面',
                              _ViewAction.togglePlane,
                              enabled: _showPlane,
                            ),
                            _tool(
                              Icons.grid_on,
                              '网格',
                              _ViewAction.toggleGrid,
                              enabled: _showGrid,
                            ),
                            _tool(
                              Icons.view_in_ar,
                              '平行投影',
                              _ViewAction.parallelProjection,
                              selected:
                                  _projectionType == ProjectionType.parallel,
                            ),
                            _tool(
                              Icons.threed_rotation,
                              '透视投影',
                              _ViewAction.perspectiveProjection,
                              selected:
                                  _projectionType == ProjectionType.perspective,
                            ),
                          ]),
                          PlotToolSection(_label('视图方向'), [
                            _tool(
                              Icons.center_focus_strong,
                              '标准视图',
                              _ViewAction.standardView,
                            ),
                            _tool(
                              Icons.crop_square,
                              '俯视 xOy',
                              _ViewAction.topView,
                            ),
                            _tool(
                              Icons.crop_landscape,
                              '正视 xOz',
                              _ViewAction.frontView,
                            ),
                            _tool(
                              Icons.crop_portrait,
                              '侧视 yOz',
                              _ViewAction.sideView,
                            ),
                          ]),
                        ],
                      ),
                    ),
                  ),
                  if (!zoomInMenu)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Flex(
                        direction: horizontalControls
                            ? Axis.horizontal
                            : Axis.vertical,
                        mainAxisSize: MainAxisSize.min,
                        spacing: horizontalControls ? 4 : 0,
                        children: [
                          _floatingControl(
                            icon: Icons.filter_center_focus,
                            tooltip: _label('缩放至适合'),
                            onPressed: () =>
                                fitToView(source: MathCanvasChangeSource.user),
                          ),
                          _floatingControl(
                            icon: Icons.zoom_in,
                            tooltip: _label('放大'),
                            onPressed: () =>
                                zoomIn(source: MathCanvasChangeSource.user),
                          ),
                          _floatingControl(
                            icon: Icons.zoom_out,
                            tooltip: _label('缩小'),
                            onPressed: () =>
                                zoomOut(source: MathCanvasChangeSource.user),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ======================================================================
// MathCanvas3DPainter
// ======================================================================

class _SolidStyleControls extends StatefulWidget {
  final Object3D object;
  final ValueChanged<int> onColorChanged;
  final ValueChanged<double> onEdgeWidthChanged;
  final ValueChanged<bool> onShowEdgesChanged;
  final VoidCallback onDelete;
  final String Function(String sourceText)? labelResolver;
  final Widget Function(BuildContext context, Widget dialog)? dialogBuilder;

  const _SolidStyleControls({
    super.key,
    required this.object,
    required this.onColorChanged,
    required this.onEdgeWidthChanged,
    required this.onShowEdgesChanged,
    required this.onDelete,
    this.labelResolver,
    this.dialogBuilder,
  });

  @override
  State<_SolidStyleControls> createState() => _SolidStyleControlsState();
}

class _SolidStyleControlsState extends State<_SolidStyleControls> {
  late final TextEditingController _edgeWidthController;

  bool get _hasEdges => widget.object.type == Object3DType.polyhedron;

  String _label(String source) => widget.labelResolver?.call(source) ?? source;

  Widget _dialog(BuildContext context, Widget child) =>
      widget.dialogBuilder?.call(context, child) ?? child;

  @override
  void initState() {
    super.initState();
    _edgeWidthController = TextEditingController(
      text: _formatEdgeWidth(widget.object.edgeWidth),
    );
  }

  @override
  void didUpdateWidget(_SolidStyleControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.edgeWidth != widget.object.edgeWidth) {
      _edgeWidthController.text = _formatEdgeWidth(widget.object.edgeWidth);
    }
  }

  @override
  void dispose() {
    _edgeWidthController.dispose();
    super.dispose();
  }

  String _formatEdgeWidth(double width) =>
      width.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  void _commitEdgeWidth(String value) {
    final parsed = double.tryParse(value);
    if (parsed == null || !parsed.isFinite) {
      _edgeWidthController.text = _formatEdgeWidth(widget.object.edgeWidth);
      return;
    }
    final width = parsed.clamp(0.0, maxSolidEdgeWidth).toDouble();
    _edgeWidthController.text = _formatEdgeWidth(width);
    widget.onEdgeWidthChanged(width);
  }

  void _showColorPicker() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => _dialog(
        dialogContext,
        AlertDialog(
          title: Text(_label('选择颜色')),
          content: Wrap(
            spacing: MathUiTokens.canvasInset,
            runSpacing: MathUiTokens.canvasInset,
            children: [
              for (var index = 0; index < formulaPalette.length; index++)
                Builder(
                  builder: (context) {
                    final color = formulaPalette[index];
                    final selected = widget.object.color == color.toARGB32();
                    return Semantics(
                      button: true,
                      selected: selected,
                      label: _label('物体颜色 ${index + 1}'),
                      child: SizedBox.square(
                        dimension: MathUiTokens.swatchTapTarget,
                        child: InkWell(
                          key: ValueKey('solid-color-$index'),
                          customBorder: const CircleBorder(),
                          onTap: () {
                            widget.onColorChanged(color.toARGB32());
                            Navigator.pop(dialogContext);
                          },
                          child: Center(
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: selected
                                    ? Border.all(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        width: 3,
                                      )
                                    : null,
                              ),
                              child: selected
                                  ? Icon(
                                      Icons.check,
                                      color: color.computeLuminance() > 0.5
                                          ? Colors.black
                                          : Colors.white,
                                      size: 20,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_label('取消')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
      ),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.object.generatedLabelSource == null
                        ? widget.object.label ?? _label('立体图形')
                        : _label(widget.object.generatedLabelSource!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                IconButton(
                  key: const ValueKey('solid-delete'),
                  tooltip: _label('删除对象'),
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onDelete,
                  icon: Icon(Icons.delete_outline, color: cs.error),
                ),
              ],
            ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const ValueKey('solid-fill-color'),
                      tooltip: _label('选择填充颜色'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _showColorPicker,
                      icon: Icon(
                        Icons.palette_outlined,
                        color: Color(widget.object.color),
                      ),
                    ),
                    Flexible(child: Text(_label('填充色'))),
                  ],
                ),
                if (_hasEdges)
                  SizedBox(
                    width: 86,
                    height: 50,
                    child: TextField(
                      key: const ValueKey('solid-edge-width'),
                      controller: _edgeWidthController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[-0-9.]')),
                      ],
                      textAlign: TextAlign.center,
                      onSubmitted: _commitEdgeWidth,
                      onTapOutside: (event) {
                        _commitEdgeWidth(_edgeWidthController.text);
                        final isMobilePlatform =
                            switch (defaultTargetPlatform) {
                              TargetPlatform.android ||
                              TargetPlatform.iOS ||
                              TargetPlatform.fuchsia => true,
                              _ => false,
                            };
                        if (!isMobilePlatform ||
                            event.kind != PointerDeviceKind.touch ||
                            kIsWeb) {
                          FocusScope.of(context).unfocus();
                        }
                      },
                      decoration: InputDecoration(
                        labelText: _label('棱宽 (0–6)'),
                        suffixText: 'px',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
              ],
            ),
            if (_hasEdges)
              Row(
                children: [
                  Checkbox(
                    key: const ValueKey('solid-show-edges'),
                    value: widget.object.showEdges,
                    onChanged: (value) {
                      if (value != null) widget.onShowEdgesChanged(value);
                    },
                    visualDensity: VisualDensity.compact,
                  ),
                  Flexible(child: Text(_label('显示棱'))),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// CustomPainter that renders a 3D scene onto a 2D Canvas.
///
/// Uses painter's algorithm (back-to-front sorting) for correct occlusion.
class MathCanvas3DPainter extends CustomPainter {
  final double cameraDistance;
  final double cameraTheta;
  final double cameraPhi;
  final Point3D cameraTarget;
  final ProjectionType projectionType;
  final bool showAxes;
  final bool showPlane;
  final bool showGrid;
  final bool showLabels;
  final List<Object3D> objects;
  final String Function(String sourceText)? labelResolver;
  final List<String?> resolvedGeneratedLabels;
  final Object3D? constructionPreview;
  final Object3D? selectedPoint;
  final PointDragMode pointDragMode;
  final int objectsVersion;
  final double canvasWidth;
  final double canvasHeight;
  final Color backgroundColor;
  final Color axisColor;
  final Color gridColor;
  final Color labelColor;

  const MathCanvas3DPainter({
    this.cameraDistance = 10,
    this.cameraTheta = dart_math.pi * 0.75,
    this.cameraPhi = dart_math.pi / 6,
    this.cameraTarget = Point3D.origin,
    this.projectionType = ProjectionType.parallel,
    this.showAxes = true,
    this.showPlane = true,
    this.showGrid = false,
    this.showLabels = true,
    this.objects = const [],
    this.labelResolver,
    this.resolvedGeneratedLabels = const [],
    this.constructionPreview,
    this.selectedPoint,
    this.pointDragMode = PointDragMode.plane,
    this.objectsVersion = 0,
    this.canvasWidth = 800,
    this.canvasHeight = 600,
    this.backgroundColor = Colors.white,
    this.axisColor = Colors.black87,
    this.gridColor = const Color(0x4DCCCCCC),
    this.labelColor = Colors.grey,
  });

  String _displayLabel(Object3D object) {
    final source = object.generatedLabelSource;
    if (source == null) return object.label ?? '';
    return labelResolver?.call(source) ?? source;
  }

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackground(canvas, size);

    // Build camera and projection
    final camera = Camera3D(
      target: cameraTarget,
      distance: cameraDistance,
      theta: cameraTheta,
      phi: cameraPhi,
    );
    final projection = projectionType == ProjectionType.parallel
        ? Projection3D.parallel(
            width: size.width,
            height: size.height,
            scale: _computeScale(),
          )
        : Projection3D.perspective(
            width: size.width,
            height: size.height,
            fov: 60,
            far: _perspectiveFarPlane(
              objects,
              cameraTarget,
              cameraDistance,
              preview: constructionPreview,
            ),
          );

    if (showPlane) {
      _drawCoordinatePlane(canvas, camera, projection);
    }

    // Draw grid on the xOy-plane.
    if (showGrid) {
      _drawGrid(canvas, size, camera, projection);
    }

    // Draw axes
    if (showAxes) {
      _drawAxes(canvas, size, camera, projection);
    }

    // Draw objects (sorted back-to-front)
    _drawObjects(canvas, size, camera, projection);
    final point = selectedPoint?.point;
    if (point != null) {
      final screen = worldToScreen(point, camera, projection);
      if (!screen.x.isFinite || !screen.y.isFinite || !screen.z.isFinite) {
        return;
      }
      if (projection.type == ProjectionType.perspective &&
          (screen.z <= 0 ||
              screen.z < projection.near ||
              screen.z > projection.far)) {
        return;
      }
      final center = Offset(screen.x, screen.y);
      final guide = Paint()
        ..color = const Color(0xFF7C4DFF)
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke;
      canvas.drawCircle(center, 10, guide);
      final groundSegment = _clipSegmentToDepthRange(
        point,
        Point3D(point.x, point.y, 0),
        camera,
        projection,
      );
      if (groundSegment.length == 2) {
        final clippedGround = worldToScreen(
          groundSegment[1],
          camera,
          projection,
        );
        if (clippedGround.x.isFinite &&
            clippedGround.y.isFinite &&
            clippedGround.z.isFinite) {
          canvas.drawLine(
            center,
            Offset(clippedGround.x, clippedGround.y),
            guide..color = const Color(0x807C4DFF),
          );
        }
      }
      guide.color = const Color(0xFF7C4DFF);
      final axisStep = projection.type == ProjectionType.perspective
          ? dart_math.min(1.0, screen.z.abs() * 0.5).toDouble()
          : 1.0;
      Offset projectedAxis(Vector3D axis) {
        final axisEnd = worldToScreen(
          point + axis * axisStep,
          camera,
          projection,
        );
        final projected = Offset(axisEnd.x - center.dx, axisEnd.y - center.dy);
        final length = projected.distance;
        if (length < 1e-8 || !length.isFinite) return Offset.zero;
        return projected * (28 / length);
      }

      final List<Offset> directions;
      if (pointDragMode == PointDragMode.height) {
        directions = [const Offset(0, 28), const Offset(0, -28)];
      } else {
        final xAxis = projectedAxis(Vector3D.unitX);
        final yAxis = projectedAxis(Vector3D.unitY);
        directions = [xAxis, -xAxis, yAxis, -yAxis];
      }
      for (final direction in directions) {
        canvas.drawLine(center + direction * 0.5, center + direction, guide);
        _drawArrowHead(
          canvas,
          center,
          center + direction,
          Paint()..color = guide.color,
        );
      }
    }
  }

  /// Compute a reasonable scale based on camera distance.
  double _computeScale() {
    return cameraDistance.clamp(0.25, double.maxFinite) *
        MathCanvas3DState._orthographicDistanceScale;
  }

  // ==================================================================
  // Background
  // ==================================================================

  void _drawBackground(Canvas canvas, Size size) {
    final paint = Paint()..color = backgroundColor;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint);
  }

  // ==================================================================
  // Grid
  // ==================================================================

  void _drawCoordinatePlane(
    Canvas canvas,
    Camera3D camera,
    Projection3D projection,
  ) {
    final extent = dart_math.max(6.0, camera.distance * 1.2);
    final center = camera.target;
    final clipped = _clipPolygonToDepthRange(
      [
        Point3D(center.x - extent, center.y - extent, 0),
        Point3D(center.x + extent, center.y - extent, 0),
        Point3D(center.x + extent, center.y + extent, 0),
        Point3D(center.x - extent, center.y + extent, 0),
      ],
      camera,
      projection,
    );
    if (clipped.length < 3) return;
    final corners = clipped
        .map((point) => worldToScreen(point, camera, projection))
        .toList();
    final path = Path()..moveTo(corners[0].x, corners[0].y);
    for (final corner in corners.skip(1)) {
      path.lineTo(corner.x, corner.y);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = axisColor.withValues(alpha: 0.08)
        ..style = PaintingStyle.fill,
    );
  }

  void _drawGrid(
    Canvas canvas,
    Size size,
    Camera3D camera,
    Projection3D projection,
  ) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.5;

    // Keep the grid around the view target so panning does not reveal a blank
    // canvas. Increase spacing at larger scales to bound painting work.
    final gridRange = dart_math.max(
      10.0,
      dart_math.min(camera.distance, double.maxFinite / 4) * 1.5,
    );
    final gridCenter = camera.target;
    const maxHalfLines = 50;
    final step = dart_math.max(1.0, gridRange / maxHalfLines);
    final lines = <List<Offset>>[];
    final startX = gridCenter.x - gridRange;
    final startY = gridCenter.y - gridRange;
    final remainderX = startX.remainder(step);
    final remainderY = startY.remainder(step);
    final anchorX = startX - remainderX + (remainderX > 0 ? step : 0);
    final anchorY = startY - remainderY + (remainderY > 0 ? step : 0);

    void addLine(Point3D start, Point3D end) {
      final clipped = _clipSegmentToDepthRange(start, end, camera, projection);
      if (clipped.length != 2) return;
      final p1 = worldToScreen(clipped[0], camera, projection);
      final p2 = worldToScreen(clipped[1], camera, projection);
      lines.add([Offset(p1.x, p1.y), Offset(p2.x, p2.y)]);
    }

    // Lines along X (constant Y).
    for (var i = 0; i <= 2 * maxHalfLines; i++) {
      final y = anchorY + i * step;
      if (y > gridCenter.y + gridRange) break;
      addLine(
        Point3D(gridCenter.x - gridRange, y, 0),
        Point3D(gridCenter.x + gridRange, y, 0),
      );
    }

    // Lines along Y (constant X).
    for (var i = 0; i <= 2 * maxHalfLines; i++) {
      final x = anchorX + i * step;
      if (x > gridCenter.x + gridRange) break;
      addLine(
        Point3D(x, gridCenter.y - gridRange, 0),
        Point3D(x, gridCenter.y + gridRange, 0),
      );
    }

    for (final line in lines) {
      canvas.drawLine(line[0], line[1], paint);
    }
  }

  // ==================================================================
  // Axes
  // ==================================================================

  void _drawAxes(
    Canvas canvas,
    Size size,
    Camera3D camera,
    Projection3D projection,
  ) {
    const axisLength = 6.0;
    const origin = Point3D.origin;

    final axes = [
      (
        'x',
        const Point3D(-axisLength, 0, 0),
        const Point3D(axisLength, 0, 0),
        const Color(0xFFE32636),
        const Offset(9, 1),
      ),
      (
        'y',
        const Point3D(0, -axisLength, 0),
        const Point3D(0, axisLength, 0),
        const Color(0xFF18862A),
        const Offset(7, -10),
      ),
      (
        'z',
        const Point3D(0, 0, -axisLength),
        const Point3D(0, 0, axisLength),
        const Color(0xFF1649E8),
        const Offset(7, -4),
      ),
    ];

    for (final (label, start, tip, color, labelOffset) in axes) {
      final clipped = _clipSegmentToDepthRange(start, tip, camera, projection);
      if (clipped.length != 2) continue;
      final startScreen = worldToScreen(clipped[0], camera, projection);
      final tipScreen = worldToScreen(clipped[1], camera, projection);
      final tipVisible = _withinDepthRange(
        worldToScreen(tip, camera, projection),
        projection,
      );
      final startPt = Offset(startScreen.x, startScreen.y);
      final tipPt = Offset(tipScreen.x, tipScreen.y);
      final axisPaint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      final arrowPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;

      canvas.drawLine(startPt, tipPt, axisPaint);
      if (tipVisible) _drawArrowHead(canvas, startPt, tipPt, arrowPaint);

      for (var value = -5; value <= 5; value++) {
        if (value == 0) continue;
        final point = switch (label) {
          'x' => Point3D(value.toDouble(), 0, 0),
          'y' => Point3D(0, value.toDouble(), 0),
          _ => Point3D(0, 0, value.toDouble()),
        };
        final screen = worldToScreen(point, camera, projection);
        if (!_withinDepthRange(screen, projection)) continue;
        final axisDirection = (tipPt - startPt);
        if (axisDirection.distance < 1) continue;
        final normal =
            Offset(-axisDirection.dy, axisDirection.dx) /
            axisDirection.distance;
        final center = Offset(screen.x, screen.y);
        canvas.drawLine(center - normal * 3, center + normal * 3, axisPaint);

        final tickPainter = TextPainter(
          text: TextSpan(
            text: '$value',
            style: TextStyle(color: color, fontSize: 10),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tickPainter.paint(canvas, center + normal * 5);
      }

      if (!tipVisible) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      );
      tp.layout();
      tp.paint(canvas, tipPt + labelOffset);
    }

    final originScreen = worldToScreen(origin, camera, projection);
    if (_withinDepthRange(originScreen, projection)) {
      canvas.drawCircle(
        Offset(originScreen.x, originScreen.y),
        2.5,
        Paint()..color = labelColor,
      );
    }
  }

  void _drawArrowHead(Canvas canvas, Offset from, Offset to, Paint paint) {
    final direction = (to - from);
    final length = direction.distance;
    if (length < 1) return;

    final unit = direction / length;
    final perp = Offset(-unit.dy, unit.dx);
    final arrowSize = 8.0;

    final tip = to;
    final base = to - unit * arrowSize;
    final left = base + perp * arrowSize * 0.4;
    final right = base - perp * arrowSize * 0.4;

    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();

    canvas.drawPath(path, paint);
  }

  // ==================================================================
  // Objects rendering with painter's algorithm
  // ==================================================================

  void _drawObjects(
    Canvas canvas,
    Size size,
    Camera3D camera,
    Projection3D projection,
  ) {
    // Collect all renderables with depth info
    final renderables = <_Renderable>[];

    for (final obj in objects) {
      if (!obj.visible) continue;
      switch (obj.type) {
        case Object3DType.point:
          _collectPoint(renderables, obj, camera, projection);
        case Object3DType.line:
          _collectLine(renderables, obj, camera, projection);
        case Object3DType.plane:
          _collectPlane(renderables, obj, camera, projection);
        case Object3DType.surface:
          _collectSurface(renderables, obj, camera, projection);
        case Object3DType.sphere:
          _collectSphere(renderables, obj, camera, projection);
        case Object3DType.polyhedron:
          _collectPolyhedron(renderables, obj, camera, projection);
        case Object3DType.vector:
          _collectVector(renderables, obj, camera, projection);
        case Object3DType.curve:
          _collectCurve(renderables, obj, camera, projection);
      }
      if (showLabels &&
          (obj.label != null || obj.generatedLabelSource != null) &&
          obj.type != Object3DType.point) {
        _collectObjectLabel(renderables, obj, camera, projection);
      }
    }

    final preview = constructionPreview;
    if (preview != null) {
      switch (preview.type) {
        case Object3DType.point:
          _collectPoint(renderables, preview, camera, projection);
        case Object3DType.line:
          _collectLine(renderables, preview, camera, projection);
        case Object3DType.plane:
          _collectPlane(renderables, preview, camera, projection);
        case Object3DType.surface:
          _collectSurface(renderables, preview, camera, projection);
        case Object3DType.sphere:
          _collectSphere(renderables, preview, camera, projection);
        case Object3DType.polyhedron:
          _collectPolyhedron(renderables, preview, camera, projection);
        case Object3DType.vector:
          _collectVector(renderables, preview, camera, projection);
        case Object3DType.curve:
          _collectCurve(renderables, preview, camera, projection);
      }
    }

    // Sort back-to-front (larger z = farther = drawn first)
    renderables.sort((a, b) => b.depth.compareTo(a.depth));

    // Draw in order
    for (final r in renderables) {
      r.draw(canvas);
    }
  }

  void _collectPoint(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    final screen = worldToScreen(obj.point, camera, projection);
    if (projection.type == ProjectionType.perspective &&
        (screen.z <= 0 ||
            screen.z < projection.near ||
            screen.z > projection.far)) {
      return;
    }
    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final color = Color(obj.color).withValues(alpha: objAlpha * obj.opacity);
    renderables.add(
      _Renderable(
        depth: screen.z,
        draw: (canvas) {
          final paint = Paint()
            ..color = color
            ..style = PaintingStyle.fill;
          if (!obj.isTextAnnotation) {
            canvas.drawCircle(
              Offset(screen.x, screen.y),
              _pointMarkerRadius,
              paint,
            );
          }

          if ((showLabels || obj.isTextAnnotation) &&
              (obj.label != null || obj.generatedLabelSource != null)) {
            final tp = TextPainter(
              text: TextSpan(
                text: _displayLabel(obj),
                style: TextStyle(color: color, fontSize: 11),
              ),
              textDirection: TextDirection.ltr,
            );
            tp.layout();
            final labelPosition = obj.isTextAnnotation
                ? Offset(screen.x, screen.y)
                : Offset(screen.x + 6, screen.y - 6);
            tp.paint(canvas, labelPosition);
          }
        },
      ),
    );
  }

  void _collectObjectLabel(
    List<_Renderable> renderables,
    Object3D object,
    Camera3D camera,
    Projection3D projection,
  ) {
    final anchor = switch (object.type) {
      Object3DType.line => _lineLabelAnchor(object, camera, projection),
      Object3DType.plane => _planeLabelAnchor(object, camera, projection),
      Object3DType.sphere => _sphereLabelAnchor(object, camera, projection),
      Object3DType.vector => _lineLabelAnchor(
        Object3D.line(
          object.point,
          object.point + object.vector,
          lineKind: Line3DKind.segment,
        ),
        camera,
        projection,
      ),
      Object3DType.surface => _frontmostTriangleCentroid(
        object,
        camera,
        projection,
      ),
      Object3DType.curve => _curveLabelAnchor(object, camera, projection),
      Object3DType.polyhedron => _frontmostTriangleCentroid(
        object,
        camera,
        projection,
      ),
      Object3DType.point => object.point,
    };
    if (anchor == null) return;
    final screen = worldToScreen(anchor, camera, projection);
    final alpha = ((object.color >> 24) & 0xFF) / 255.0;
    final color = Color(object.color).withValues(alpha: alpha * object.opacity);
    renderables.add(
      _Renderable(
        depth:
            object.type == Object3DType.polyhedron ||
                object.type == Object3DType.surface
            ? screen.z - 1e-6
            : screen.z,
        draw: (canvas) {
          final painter = TextPainter(
            text: TextSpan(
              text: _displayLabel(object),
              style: TextStyle(color: color, fontSize: 11),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          painter.paint(canvas, Offset(screen.x + 6, screen.y - 6));
        },
      ),
    );
  }

  Point3D? _frontmostTriangleCentroid(
    Object3D object,
    Camera3D camera,
    Projection3D projection,
  ) {
    Point3D? anchor;
    var nearestDepth = double.infinity;

    bool isVisible(ScreenPoint screen) =>
        screen.x.isFinite &&
        screen.y.isFinite &&
        screen.z.isFinite &&
        screen.x >= 0 &&
        screen.x <= canvasWidth &&
        screen.y >= 0 &&
        screen.y <= canvasHeight &&
        (projection.type != ProjectionType.perspective ||
            (screen.z >= projection.near && screen.z <= projection.far));

    void consider(Point3D point) {
      final screen = worldToScreen(point, camera, projection);
      if (isVisible(screen) && screen.z < nearestDepth) {
        anchor = point;
        nearestDepth = screen.z;
      }
    }

    for (var i = 0; i + 2 < object.indices.length; i += 3) {
      final ia = object.indices[i];
      final ib = object.indices[i + 1];
      final ic = object.indices[i + 2];
      if (ia < 0 ||
          ia >= object.vertices.length ||
          ib < 0 ||
          ib >= object.vertices.length ||
          ic < 0 ||
          ic >= object.vertices.length) {
        continue;
      }
      final a = object.vertices[ia];
      final b = object.vertices[ib];
      final c = object.vertices[ic];
      final center = Point3D(
        (a.x + b.x + c.x) / 3,
        (a.y + b.y + c.y) / 3,
        (a.z + b.z + c.z) / 3,
      );
      consider(center);
    }

    if (anchor != null) return anchor;

    // If a projected face covers the viewport center, anchor its label there
    // even when the triangle itself is larger than the viewport.
    final viewportCenterRay = Ray3D(
      camera.position,
      (camera.target - camera.position).normalized(),
    );
    for (var i = 0; i + 2 < object.indices.length; i += 3) {
      final ia = object.indices[i];
      final ib = object.indices[i + 1];
      final ic = object.indices[i + 2];
      if (ia < 0 ||
          ia >= object.vertices.length ||
          ib < 0 ||
          ib >= object.vertices.length ||
          ic < 0 ||
          ic >= object.vertices.length) {
        continue;
      }
      final a = object.vertices[ia];
      final b = object.vertices[ib];
      final c = object.vertices[ic];
      final normal = _normalizedTriangleNormal(a, b, c);
      if (normal != null) {
        final hit = intersectRayPlane(
          viewportCenterRay,
          point: a,
          normal: normal,
          allowBehind: projection.type == ProjectionType.parallel,
        );
        if (hit != null && _pointInTriangle3D(hit, a, b, c)) consider(hit);
      }
      for (final edge in [(a, b), (b, c), (c, a)]) {
        final clipped = clipLineToView(
          Object3D.line(edge.$1, edge.$2),
          camera,
          projection,
        );
        for (final point in clipped) {
          consider(point);
        }
      }
    }
    return anchor;
  }

  Point3D? _planeLabelAnchor(
    Object3D plane,
    Camera3D camera,
    Projection3D projection,
  ) {
    final equation = _normalizedPlaneEquation(plane);
    if (equation == null) return null;
    final a = equation.normal.x;
    final b = equation.normal.y;
    final c = equation.normal.z;
    final d = equation.d;
    var nearest = double.infinity;
    Point3D? anchor;
    final viewportCenter = Offset(canvasWidth / 2, canvasHeight / 2);

    void considerSegment(Point3D start, Point3D end) {
      final clipped = clipLineToView(
        Object3D.line(start, end),
        camera,
        projection,
      );
      if (clipped.length != 2) return;
      final candidate = clipped[0].midpoint(clipped[1]);
      final screen = worldToScreen(candidate, camera, projection);
      if (!screen.x.isFinite || !screen.y.isFinite || !screen.z.isFinite) {
        return;
      }
      if (projection.type == ProjectionType.perspective &&
          (screen.z < projection.near || screen.z > projection.far)) {
        return;
      }
      final distance =
          (Offset(screen.x, screen.y) - viewportCenter).distanceSquared;
      if (distance < nearest) {
        nearest = distance;
        anchor = candidate;
      }
    }

    for (var fixed = -_planeGridRange; fixed <= _planeGridRange; fixed += 1.0) {
      if (c.abs() >= a.abs() && c.abs() >= b.abs()) {
        considerSegment(
          Point3D(
            -_planeGridRange,
            fixed,
            (d + a * _planeGridRange - b * fixed) / c,
          ),
          Point3D(
            _planeGridRange,
            fixed,
            (d - a * _planeGridRange - b * fixed) / c,
          ),
        );
        considerSegment(
          Point3D(
            fixed,
            -_planeGridRange,
            (d - a * fixed + b * _planeGridRange) / c,
          ),
          Point3D(
            fixed,
            _planeGridRange,
            (d - a * fixed - b * _planeGridRange) / c,
          ),
        );
      } else if (b.abs() >= a.abs()) {
        considerSegment(
          Point3D(
            -_planeGridRange,
            (d + a * _planeGridRange - c * fixed) / b,
            fixed,
          ),
          Point3D(
            _planeGridRange,
            (d - a * _planeGridRange - c * fixed) / b,
            fixed,
          ),
        );
        considerSegment(
          Point3D(
            fixed,
            (d - a * fixed + c * _planeGridRange) / b,
            -_planeGridRange,
          ),
          Point3D(
            fixed,
            (d - a * fixed - c * _planeGridRange) / b,
            _planeGridRange,
          ),
        );
      } else {
        considerSegment(
          Point3D(
            (d + b * _planeGridRange - c * fixed) / a,
            -_planeGridRange,
            fixed,
          ),
          Point3D(
            (d - b * _planeGridRange - c * fixed) / a,
            _planeGridRange,
            fixed,
          ),
        );
        considerSegment(
          Point3D(
            (d - b * fixed + c * _planeGridRange) / a,
            fixed,
            -_planeGridRange,
          ),
          Point3D(
            (d - b * fixed - c * _planeGridRange) / a,
            fixed,
            _planeGridRange,
          ),
        );
      }
    }
    return anchor;
  }

  Point3D? _lineLabelAnchor(
    Object3D line,
    Camera3D camera,
    Projection3D projection,
  ) {
    final endpoints = clipLineToView(line, camera, projection);
    if (endpoints.length != 2) return null;
    return endpoints[0].midpoint(endpoints[1]);
  }

  Point3D? _sphereLabelAnchor(
    Object3D sphere,
    Camera3D camera,
    Projection3D projection,
  ) {
    const segments = 16;
    final center = sphere.sphereCenter;
    final radius = sphere.sphereRadius;
    final viewportCenter = Offset(canvasWidth / 2, canvasHeight / 2);
    var nearest = double.infinity;
    Point3D? anchor;
    Point3D spherePoint(double theta, double phi) => Point3D(
      center.x + radius * dart_math.cos(phi) * dart_math.cos(theta),
      center.y + radius * dart_math.sin(phi),
      center.z + radius * dart_math.cos(phi) * dart_math.sin(theta),
    );

    void considerPath(List<Point3D> points) {
      for (var i = 1; i < points.length; i++) {
        final clipped = clipLineToView(
          Object3D.line(points[i - 1], points[i], lineKind: Line3DKind.segment),
          camera,
          projection,
        );
        if (clipped.length != 2) continue;
        final candidate = clipped[0].midpoint(clipped[1]);
        final screen = worldToScreen(candidate, camera, projection);
        if (!screen.x.isFinite || !screen.y.isFinite || !screen.z.isFinite) {
          continue;
        }
        final distance =
            (Offset(screen.x, screen.y) - viewportCenter).distanceSquared;
        if (distance < nearest) {
          nearest = distance;
          anchor = candidate;
        }
      }
    }

    for (var i = 0; i < segments; i++) {
      final theta = i * 2 * dart_math.pi / segments;
      considerPath([
        for (var j = 0; j <= segments; j++)
          spherePoint(theta, -dart_math.pi / 2 + j * dart_math.pi / segments),
      ]);
    }

    for (var j = 1; j < segments; j++) {
      final phi = -dart_math.pi / 2 + j * dart_math.pi / segments;
      considerPath([
        for (var i = 0; i <= segments; i++)
          spherePoint(i * 2 * dart_math.pi / segments, phi),
      ]);
    }
    return anchor;
  }

  Point3D? _curveLabelAnchor(
    Object3D curve,
    Camera3D camera,
    Projection3D projection,
  ) {
    Point3D? nearest;
    var nearestCenterDistance = double.infinity;
    final viewportCenter = Offset(canvasWidth / 2, canvasHeight / 2);
    for (var i = 1; i < curve.vertices.length; i++) {
      if (curve.curveStarts.contains(i)) continue;
      final clipped = clipLineToView(
        Object3D.line(curve.vertices[i - 1], curve.vertices[i]),
        camera,
        projection,
      );
      if (clipped.length != 2) continue;
      final anchor = clipped[0].midpoint(clipped[1]);
      final screen = worldToScreen(anchor, camera, projection);
      if (!screen.x.isFinite || !screen.y.isFinite || !screen.z.isFinite) {
        continue;
      }
      if (projection.type == ProjectionType.perspective &&
          (screen.z < projection.near || screen.z > projection.far)) {
        continue;
      }
      if (screen.x < 0 ||
          screen.x > canvasWidth ||
          screen.y < 0 ||
          screen.y > canvasHeight) {
        continue;
      }
      final centerDistance =
          (Offset(screen.x, screen.y) - viewportCenter).distanceSquared;
      if (centerDistance < nearestCenterDistance) {
        nearest = anchor;
        nearestCenterDistance = centerDistance;
      }
    }
    return nearest;
  }

  void _collectLine(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    final endpoints = clipLineToView(obj, camera, projection);
    if (endpoints.length != 2) return;
    final a = worldToScreen(endpoints[0], camera, projection);
    final b = worldToScreen(endpoints[1], camera, projection);
    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final color = Color(obj.color).withValues(alpha: objAlpha * obj.opacity);
    final avgZ = (a.z + b.z) / 2;

    renderables.add(
      _Renderable(
        depth: avgZ,
        draw: (canvas) {
          final paint = Paint()
            ..color = color
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke;
          canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), paint);
        },
      ),
    );
  }

  void _collectPlane(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    // Render a plane as a grid of lines on the plane surface
    final equation = _normalizedPlaneEquation(obj);
    if (equation == null) return;
    final a = equation.normal.x;
    final b = equation.normal.y;
    final c = equation.normal.z;
    final d = equation.d;
    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final color = Color(obj.color).withValues(alpha: objAlpha * obj.opacity);

    // Generate grid points on the plane within a range
    // Plane: ax + by + cz = d
    // Solve for the axis with largest coefficient for numeric stability
    const range = _planeGridRange;
    const step = 1.0;
    final lines = <List<Offset>>[];
    var totalZ = 0.0;
    var count = 0;

    void addClippedPath(List<Point3D> points) {
      for (var i = 1; i < points.length; i++) {
        final clipped = clipLineToView(
          Object3D.line(points[i - 1], points[i]),
          camera,
          projection,
        );
        if (clipped.length != 2) continue;
        final start = worldToScreen(clipped[0], camera, projection);
        final end = worldToScreen(clipped[1], camera, projection);
        lines.add([Offset(start.x, start.y), Offset(end.x, end.y)]);
        totalZ += start.z + end.z;
        count += 2;
      }
    }

    if (c.abs() >= a.abs() && c.abs() >= b.abs()) {
      // z = (d - ax - by) / c
      // Lines along X (constant Y)
      for (double y = -range; y <= range; y += step) {
        final pts = <Point3D>[];
        for (double x = -range; x <= range; x += step * 0.5) {
          final z = (d - a * x - b * y) / c;
          pts.add(Point3D(x, y, z));
        }
        addClippedPath(pts);
      }
      // Lines along Y (constant X)
      for (double x = -range; x <= range; x += step) {
        final pts = <Point3D>[];
        for (double y = -range; y <= range; y += step * 0.5) {
          final z = (d - a * x - b * y) / c;
          pts.add(Point3D(x, y, z));
        }
        addClippedPath(pts);
      }
    } else if (b.abs() >= a.abs()) {
      // y = (d - ax - cz) / b  — vertical plane, free variable z
      for (double z = -range; z <= range; z += step) {
        final pts = <Point3D>[];
        for (double x = -range; x <= range; x += step * 0.5) {
          final y = (d - a * x - c * z) / b;
          pts.add(Point3D(x, y, z));
        }
        addClippedPath(pts);
      }
      for (double x = -range; x <= range; x += step) {
        final pts = <Point3D>[];
        for (double z = -range; z <= range; z += step * 0.5) {
          final y = (d - a * x - c * z) / b;
          pts.add(Point3D(x, y, z));
        }
        addClippedPath(pts);
      }
    } else {
      // x = (d - by - cz) / a  — vertical plane, free variable z
      for (double z = -range; z <= range; z += step) {
        final pts = <Point3D>[];
        for (double y = -range; y <= range; y += step * 0.5) {
          final x = (d - b * y - c * z) / a;
          pts.add(Point3D(x, y, z));
        }
        addClippedPath(pts);
      }
      for (double y = -range; y <= range; y += step) {
        final pts = <Point3D>[];
        for (double z = -range; z <= range; z += step * 0.5) {
          final x = (d - b * y - c * z) / a;
          pts.add(Point3D(x, y, z));
        }
        addClippedPath(pts);
      }
    }

    final avgZ = count > 0 ? totalZ / count : 0.0;

    renderables.add(
      _Renderable(
        depth: avgZ,
        draw: (canvas) {
          final paint = Paint()
            ..color = color
            ..strokeWidth = 1
            ..style = PaintingStyle.stroke;
          for (final pts in lines) {
            if (pts.length >= 2) {
              canvas.drawPoints(PointMode.polygon, pts, paint);
            }
          }
        },
      ),
    );
  }

  void _collectSurface(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    final vertices = obj.vertices;
    final indices = obj.indices;
    if (vertices.isEmpty || indices.length < 3) return;

    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final color = Color(obj.color).withValues(alpha: objAlpha * obj.opacity);
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = color.withValues(alpha: objAlpha * obj.opacity * 0.3)
      ..strokeWidth = 0.5
      ..style = PaintingStyle.stroke;

    // Create triangle renderables
    for (int i = 0; i + 2 < indices.length; i += 3) {
      final i0 = indices[i];
      final i1 = indices[i + 1];
      final i2 = indices[i + 2];
      if (i0 < 0 ||
          i0 >= vertices.length ||
          i1 < 0 ||
          i1 >= vertices.length ||
          i2 < 0 ||
          i2 >= vertices.length) {
        continue;
      }
      final clipped = _clipPolygonToDepthRange(
        [vertices[i0], vertices[i1], vertices[i2]],
        camera,
        projection,
      );
      if (clipped.length < 3) continue;
      final projected = clipped
          .map((point) => worldToScreen(point, camera, projection))
          .toList();
      final fillPaths = <Path>[];
      for (var fan = 1; fan + 1 < projected.length; fan++) {
        final p0 = projected[0];
        final p1 = projected[fan];
        final p2 = projected[fan + 1];
        fillPaths.add(
          Path()
            ..moveTo(p0.x, p0.y)
            ..lineTo(p1.x, p1.y)
            ..lineTo(p2.x, p2.y)
            ..close(),
        );
      }
      final outlinePath = Path()..moveTo(projected.first.x, projected.first.y);
      for (final point in projected.skip(1)) {
        outlinePath.lineTo(point.x, point.y);
      }
      outlinePath.close();
      final avgDepth =
          projected.fold<double>(0, (sum, point) => sum + point.z) /
          projected.length;

      renderables.add(
        _Renderable(
          depth: avgDepth,
          draw: (canvas) {
            for (final path in fillPaths) {
              canvas.drawPath(path, fillPaint);
            }
            canvas.drawPath(outlinePath, strokePaint);
          },
        ),
      );
    }
  }

  void _collectSphere(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    final center = obj.sphereCenter;
    final radius = obj.sphereRadius;
    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final color = Color(obj.color).withValues(alpha: objAlpha * obj.opacity);
    final segments = 16;

    // Generate wireframe sphere: latitude and longitude lines
    final lines = <List<Offset>>[];
    var totalZ = 0.0;
    var count = 0;

    void addClippedPath(List<Point3D> points) {
      for (var i = 1; i < points.length; i++) {
        final clipped = clipLineToView(
          Object3D.line(points[i - 1], points[i]),
          camera,
          projection,
        );
        if (clipped.length != 2) continue;
        final start = worldToScreen(clipped[0], camera, projection);
        final end = worldToScreen(clipped[1], camera, projection);
        lines.add([Offset(start.x, start.y), Offset(end.x, end.y)]);
        totalZ += start.z + end.z;
        count += 2;
      }
    }

    // Longitude lines (around Y axis)
    for (int i = 0; i < segments; i++) {
      final theta = i * 2 * dart_math.pi / segments;
      final worldPoints = <Point3D>[];
      for (int j = 0; j <= segments; j++) {
        final phi = -dart_math.pi / 2 + j * dart_math.pi / segments;
        final x = center.x + radius * dart_math.cos(phi) * dart_math.cos(theta);
        final y = center.y + radius * dart_math.sin(phi);
        final z = center.z + radius * dart_math.cos(phi) * dart_math.sin(theta);
        worldPoints.add(Point3D(x, y, z));
      }
      addClippedPath(worldPoints);
    }

    // Latitude lines
    for (int j = 1; j < segments; j++) {
      final phi = -dart_math.pi / 2 + j * dart_math.pi / segments;
      final worldPoints = <Point3D>[];
      for (int i = 0; i <= segments; i++) {
        final theta = i * 2 * dart_math.pi / segments;
        final x = center.x + radius * dart_math.cos(phi) * dart_math.cos(theta);
        final y = center.y + radius * dart_math.sin(phi);
        final z = center.z + radius * dart_math.cos(phi) * dart_math.sin(theta);
        worldPoints.add(Point3D(x, y, z));
      }
      addClippedPath(worldPoints);
    }

    final avgZ = count > 0
        ? totalZ / count
        : (worldToScreen(center, camera, projection).z);
    if (lines.isEmpty) return;

    renderables.add(
      _Renderable(
        depth: avgZ,
        draw: (canvas) {
          final paint = Paint()
            ..color = color
            ..strokeWidth = 1
            ..style = PaintingStyle.stroke;
          for (final pts in lines) {
            canvas.drawPoints(PointMode.polygon, pts, paint);
          }
        },
      ),
    );
  }

  void _collectPolyhedron(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    final vertices = obj.vertices;
    final indices = obj.indices;
    if (vertices.isEmpty || indices.length < 3) return;

    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final fillColor = Color(obj.color)
        .withValues(alpha: objAlpha * obj.opacity);
    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    final edgeNormals = <(int, int), List<Vector3D>>{};
    final edgeFaces = <(int, int), List<int>>{};
    final facePaths = <List<Path>>[];
    final faceDepths = <double>[];
    final faceEdges = <List<(Offset, Offset)>>[];
    void addEdge(int first, int second, Vector3D normal, int faceIndex) {
      final key = first < second ? (first, second) : (second, first);
      edgeNormals.putIfAbsent(key, () => []).add(normal);
      edgeFaces.putIfAbsent(key, () => []).add(faceIndex);
    }

    for (var i = 0; i + 2 < indices.length; i += 3) {
      final ia = indices[i];
      final ib = indices[i + 1];
      final ic = indices[i + 2];
      if (ia < 0 ||
          ib < 0 ||
          ic < 0 ||
          ia >= vertices.length ||
          ib >= vertices.length ||
          ic >= vertices.length) {
        continue;
      }
      final a = vertices[ia];
      final b = vertices[ib];
      final c = vertices[ic];
      final normal = _normalizedTriangleNormal(a, b, c);
      if (normal == null) continue;

      final clipped = _clipPolygonToDepthRange([a, b, c], camera, projection);
      if (clipped.length < 3) continue;
      final projected = clipped
          .map((point) => worldToScreen(point, camera, projection))
          .toList();
      final paths = <Path>[];
      for (var fan = 1; fan + 1 < projected.length; fan++) {
        paths.add(
          Path()
            ..moveTo(projected[0].x, projected[0].y)
            ..lineTo(projected[fan].x, projected[fan].y)
            ..lineTo(projected[fan + 1].x, projected[fan + 1].y)
            ..close(),
        );
      }
      final depth =
          projected.fold<double>(0, (sum, point) => sum + point.z) /
          projected.length;
      final faceIndex = facePaths.length;
      facePaths.add(paths);
      faceDepths.add(depth);
      faceEdges.add([]);
      addEdge(ia, ib, normal, faceIndex);
      addEdge(ib, ic, normal, faceIndex);
      addEdge(ic, ia, normal, faceIndex);
    }

    final edgePaint = Paint()
      ..color = solidEdgeContrastColor(Color(obj.color))
          .withValues(alpha: objAlpha * obj.opacity)
      ..strokeWidth = obj.edgeWidth.clamp(0.0, maxSolidEdgeWidth).toDouble()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    if (obj.showEdges && obj.edgeWidth > 0) {
      for (final entry in edgeNormals.entries) {
        final normals = entry.value;
        final firstNormal = normals.first;
        final isCrease =
            normals.length == 1 ||
            normals.any((normal) => firstNormal.dot(normal).abs() < 0.9999);
        if (!isCrease) continue;

        final (first, second) = entry.key;
        final clipped = clipLineToView(
          Object3D.line(
            vertices[first],
            vertices[second],
            lineKind: Line3DKind.segment,
          ),
          camera,
          projection,
        );
        if (clipped.length != 2) continue;
        final start = worldToScreen(clipped[0], camera, projection);
        final end = worldToScreen(clipped[1], camera, projection);
        final incidentFaces = edgeFaces[entry.key]!;
        final ownerFace = incidentFaces.reduce(
          (first, second) =>
              faceDepths[first] <= faceDepths[second] ? first : second,
        );
        faceEdges[ownerFace].add((
          Offset(start.x, start.y),
          Offset(end.x, end.y),
        ));
      }
    }

    for (var faceIndex = 0; faceIndex < facePaths.length; faceIndex++) {
      final paths = facePaths[faceIndex];
      final edges = faceEdges[faceIndex];
      renderables.add(
        _Renderable(
          depth: faceDepths[faceIndex],
          draw: (canvas) {
            for (final path in paths) {
              canvas.drawPath(path, fillPaint);
            }
            for (final (start, end) in edges) {
              canvas.drawLine(start, end, edgePaint);
            }
          },
        ),
      );
    }
  }

  void _collectVector(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    final origin = obj.point;
    final tip = origin + obj.vector;
    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final color = Color(obj.color).withValues(alpha: objAlpha * obj.opacity);

    final clipped = clipLineToView(
      Object3D.line(origin, tip),
      camera,
      projection,
    );
    if (clipped.length != 2) return;
    final originScreen = worldToScreen(clipped[0], camera, projection);
    final tipScreen = worldToScreen(clipped[1], camera, projection);
    final avgZ = (originScreen.z + tipScreen.z) / 2;
    final tipIsVisible = clipped[1].distanceTo(tip) <= 1e-9;

    renderables.add(
      _Renderable(
        depth: avgZ,
        draw: (canvas) {
          final paint = Paint()
            ..color = color
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke;

          final from = Offset(originScreen.x, originScreen.y);
          final to = Offset(tipScreen.x, tipScreen.y);
          canvas.drawLine(from, to, paint);

          // Arrow head
          if (tipIsVisible) _drawArrowHeadStatic(canvas, from, to, color);
        },
      ),
    );
  }

  void _drawArrowHeadStatic(
    Canvas canvas,
    Offset from,
    Offset to,
    Color color,
  ) {
    final direction = (to - from);
    final length = direction.distance;
    if (length < 5) return;

    final unit = direction / length;
    final perp = Offset(-unit.dy, unit.dx);
    final arrowSize = 10.0;

    final tip = to;
    final base = to - unit * arrowSize;
    final left = base + perp * arrowSize * 0.4;
    final right = base - perp * arrowSize * 0.4;

    final paint = Paint()..color = color;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _collectCurve(
    List<_Renderable> renderables,
    Object3D obj,
    Camera3D camera,
    Projection3D projection,
  ) {
    final vertices = obj.vertices;
    if (vertices.length < 2) return;

    final objAlpha = ((obj.color >> 24) & 0xFF) / 255.0;
    final color = Color(obj.color).withValues(alpha: objAlpha * obj.opacity);
    final curveStarts = obj.curveStarts
        .where((start) => start > 0 && start < vertices.length)
        .toSet();
    var pathStart = 0;

    void addPath(int pathEnd) {
      if (pathEnd - pathStart < 2) {
        pathStart = pathEnd;
        return;
      }
      final projectedSegments = <(Offset, Offset)>[];
      var totalDepth = 0.0;
      for (var i = pathStart + 1; i < pathEnd; i++) {
        final clipped = clipLineToView(
          Object3D.line(vertices[i - 1], vertices[i]),
          camera,
          projection,
        );
        if (clipped.length != 2) continue;
        final start = worldToScreen(clipped[0], camera, projection);
        final end = worldToScreen(clipped[1], camera, projection);
        projectedSegments.add((Offset(start.x, start.y), Offset(end.x, end.y)));
        totalDepth += start.z + end.z;
      }
      pathStart = pathEnd;
      if (projectedSegments.isEmpty) return;
      renderables.add(
        _Renderable(
          depth: totalDepth / (projectedSegments.length * 2),
          draw: (canvas) {
            final paint = Paint()
              ..color = color
              ..strokeWidth = 2
              ..style = PaintingStyle.stroke;
            final path = Path();
            for (final (start, end) in projectedSegments) {
              path
                ..moveTo(start.dx, start.dy)
                ..lineTo(end.dx, end.dy);
            }
            canvas.drawPath(path, paint);
          },
        ),
      );
    }

    for (var i = 1; i < vertices.length; i++) {
      if (curveStarts.contains(i)) addPath(i);
    }
    addPath(vertices.length);
  }

  // ==================================================================
  // shouldRepaint
  // ==================================================================

  @override
  bool shouldRepaint(MathCanvas3DPainter oldDelegate) {
    return oldDelegate.cameraDistance != cameraDistance ||
        oldDelegate.cameraTheta != cameraTheta ||
        oldDelegate.cameraPhi != cameraPhi ||
        oldDelegate.cameraTarget != cameraTarget ||
        oldDelegate.projectionType != projectionType ||
        oldDelegate.showAxes != showAxes ||
        oldDelegate.showPlane != showPlane ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.showLabels != showLabels ||
        oldDelegate.objects != objects ||
        oldDelegate.objectsVersion != objectsVersion ||
        oldDelegate.canvasWidth != canvasWidth ||
        oldDelegate.canvasHeight != canvasHeight ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.axisColor != axisColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.labelColor != labelColor ||
        oldDelegate.labelResolver != labelResolver ||
        !listEquals(
          oldDelegate.resolvedGeneratedLabels,
          resolvedGeneratedLabels,
        ) ||
        oldDelegate.constructionPreview != constructionPreview ||
        oldDelegate.selectedPoint != selectedPoint ||
        oldDelegate.pointDragMode != pointDragMode;
  }
}

// ======================================================================
// Internal types
// ======================================================================

/// A renderable element with depth for z-sorting.
class _Renderable {
  final double depth;
  final void Function(Canvas canvas) draw;

  const _Renderable({required this.depth, required this.draw});
}

class _TextAnnotationDialog extends StatefulWidget {
  final String title;
  final String hint;
  final String cancelLabel;
  final String addLabel;

  const _TextAnnotationDialog({
    required this.title,
    required this.hint,
    required this.cancelLabel,
    required this.addLabel,
  });

  @override
  State<_TextAnnotationDialog> createState() => _TextAnnotationDialogState();
}

class _TextAnnotationDialogState extends State<_TextAnnotationDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: InputDecoration(hintText: widget.hint),
      onSubmitted: (value) => Navigator.of(context).pop(value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(widget.cancelLabel),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_controller.text),
        child: Text(widget.addLabel),
      ),
    ],
  );
}
