import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/widgets.dart' show WidgetsBinding;

import '../models/math_expression.dart';
import '../models/math_3d_object.dart';

bool _sameConic(Conic3D? first, Conic3D? second) {
  if (identical(first, second)) return true;
  if (first == null || second == null) return false;
  return _samePoint(first.origin, second.origin) &&
      _sameVector(first.axisU, second.axisU) &&
      _sameVector(first.axisV, second.axisV) &&
      _sameDouble(first.quadraticX, second.quadraticX) &&
      _sameDouble(first.quadraticXY, second.quadraticXY) &&
      _sameDouble(first.quadraticY, second.quadraticY) &&
      _sameDouble(first.linearX, second.linearX) &&
      _sameDouble(first.linearY, second.linearY) &&
      _sameDouble(first.constant, second.constant);
}

bool _sameDouble(double first, double second) =>
    first == second || (first.isNaN && second.isNaN);

bool _samePoint(Point3D? first, Point3D? second) {
  if (identical(first, second)) return true;
  if (first == null || second == null) return false;
  return _sameDouble(first.x, second.x) &&
      _sameDouble(first.y, second.y) &&
      _sameDouble(first.z, second.z);
}

bool _sameVector(Vector3D? first, Vector3D? second) {
  if (identical(first, second)) return true;
  if (first == null || second == null) return false;
  return _sameDouble(first.x, second.x) &&
      _sameDouble(first.y, second.y) &&
      _sameDouble(first.z, second.z);
}

bool _samePoints(List<Point3D> first, List<Point3D> second) =>
    first.length == second.length &&
    List.generate(
      first.length,
      (index) => index,
    ).every((index) => _samePoint(first[index], second[index]));

bool _sameVectors(List<Vector3D> first, List<Vector3D> second) =>
    first.length == second.length &&
    List.generate(
      first.length,
      (index) => index,
    ).every((index) => _sameVector(first[index], second[index]));

bool _sameObject(Object3D first, Object3D second) {
  if (identical(first, second)) return true;
  return first.type == second.type &&
      first.documentId == second.documentId &&
      first.formulaRowId == second.formulaRowId &&
      first.detachedFormulaRowId == second.detachedFormulaRowId &&
      first.lineKind == second.lineKind &&
      _samePoint(first.point, second.point) &&
      _samePoint(first.pointA, second.pointA) &&
      _samePoint(first.pointB, second.pointB) &&
      _sameDouble(first.planeA, second.planeA) &&
      _sameDouble(first.planeB, second.planeB) &&
      _sameDouble(first.planeC, second.planeC) &&
      _sameDouble(first.planeD, second.planeD) &&
      _samePoints(first.vertices, second.vertices) &&
      listEquals(first.indices, second.indices) &&
      _sameVectors(first.normals, second.normals) &&
      listEquals(first.curveStarts, second.curveStarts) &&
      _sameConic(first.conic, second.conic) &&
      _samePoint(first.sphereCenter, second.sphereCenter) &&
      _sameDouble(first.sphereRadius, second.sphereRadius) &&
      _sameVector(first.vector, second.vector) &&
      first.color == second.color &&
      _sameDouble(first.opacity, second.opacity) &&
      _sameDouble(first.edgeWidth, second.edgeWidth) &&
      first.showEdges == second.showEdges &&
      first.label == second.label &&
      first.generatedLabelSource == second.generatedLabelSource &&
      first.transformOrigin == second.transformOrigin &&
      first.visible == second.visible &&
      first.isTextAnnotation == second.isTextAnnotation;
}

bool _sameObjects(List<Object3D> first, List<Object3D> second) =>
    first.length == second.length &&
    List.generate(
      first.length,
      (index) => index,
    ).every((index) => _sameObject(first[index], second[index]));

/// The origin of a state change reported by a canvas controller.
enum MathCanvasChangeSource { initialization, host, user }

/// A stable, machine-readable category for a rejected controller operation.
enum MathCanvasErrorCategory {
  notReady,
  alreadyAttached,
  disposed,
  invalidInput,
}

/// A typed error returned by a canvas controller operation.
@immutable
class MathCanvasError {
  const MathCanvasError(this.category, this.message, {this.field});

  final MathCanvasErrorCategory category;
  final String message;
  final String? field;
}

/// Result of a controller operation. A null [error] means it succeeded.
@immutable
class MathCanvasResult<T> {
  const MathCanvasResult.success(this.value) : error = null;
  const MathCanvasResult.failure(MathCanvasError error)
    : value = null,
      error = error;

  final T? value;
  final MathCanvasError? error;
  bool get isSuccess => error == null;
}

/// Immutable notification describing a committed controller update.
@immutable
class MathCanvasChange<T> {
  const MathCanvasChange(this.value, this.source);

  final T value;
  final MathCanvasChangeSource source;
}

/// Shared lifecycle and immutable change stream for canvas controllers.
abstract class _CanvasController<T> extends ChangeNotifier {
  bool _disposed = false;
  Object? _canvas;
  MathCanvasChange<T>? _lastChange;
  MathCanvasError? _lastError;
  int _notificationVersion = 0;
  bool _canvasCommittedSinceAttach = false;

  bool get isDisposed => _disposed;
  MathCanvasChange<T>? get lastChange => _lastChange;
  MathCanvasError? get lastError => _lastError;
  bool _initializationPublished = false;

  void publishInitialization(T value) {
    if (_disposed || _initializationPublished || _canvasCommittedSinceAttach)
      return;
    _initializationPublished = true;
    _emit(value, MathCanvasChangeSource.initialization);
  }

  /// Record a rejected declarative input for the host to inspect.
  void reportError(MathCanvasError error) {
    if (_disposed) return;
    _lastError = error;
    _notifyWhenReady();
  }

  MathCanvasError? _canAttach(Object canvas) {
    if (_disposed) {
      return const MathCanvasError(
        MathCanvasErrorCategory.disposed,
        'Controller has been disposed.',
      );
    }
    if (_canvas != null && !identical(_canvas, canvas)) {
      return const MathCanvasError(
        MathCanvasErrorCategory.alreadyAttached,
        'Controller is already attached to another canvas.',
      );
    }
    return null;
  }

  void _attached(Object canvas) {
    _canvas = canvas;
    _canvasCommittedSinceAttach = false;
  }

  void _noteCanvasCommit() => _canvasCommittedSinceAttach = true;
  void _detached(Object canvas) {
    if (identical(_canvas, canvas)) _canvas = null;
  }

  void _emit(T value, MathCanvasChangeSource source) {
    if (_disposed) return;
    _lastChange = MathCanvasChange<T>(value, source);
    _notifyWhenReady();
  }

  void _notifyWhenReady() {
    final version = ++_notificationVersion;
    void notifyIfCurrent() {
      if (!_disposed && version == _notificationVersion) notifyListeners();
    }

    WidgetsBinding? binding;
    try {
      binding = WidgetsBinding.instance;
    } on Error {
      binding = null;
    }
    if (binding == null) {
      notifyIfCurrent();
      return;
    }
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => notifyIfCurrent());
      return;
    }
    notifyIfCurrent();
  }

  @override
  void dispose() {
    _disposed = true;
    _notificationVersion++;
    _canvas = null;
    super.dispose();
  }
}

/// Controller contract for a 2D [MathCanvas].
class MathCanvasController extends _CanvasController<String?> {
  String? _expression;
  bool _hasExpression = false;
  bool _canSkipEqualExpressionWrite = true;
  bool _canvasNeedsAdoption = false;
  int _revision = 0;
  int _requestId = 0;
  int? _pendingAdoptedRevision;
  MathCanvasChangeSource _pendingAdoptedSource = MathCanvasChangeSource.host;
  Future<MathCanvasResult<void>> Function(String? expression, int requestId)?
  _setExpression;

  /// Expression currently committed to the canvas, if any.
  String? get expression => _expression;
  bool get hasExpression => _hasExpression;
  int get requestGeneration => _requestId;
  void requireCanvasAdoption() => _canvasNeedsAdoption = true;
  void markCanvasAdopted() => _canvasNeedsAdoption = false;

  /// Record that a canvas has rendered the current expression successfully.
  void markExpressionRendered(
    String? expression, {
    required bool canSkipEqualWrite,
  }) {
    if (isDisposed || _expression != expression) return;
    _canSkipEqualExpressionWrite = canSkipEqualWrite;
    _canvasNeedsAdoption = false;
  }

  /// Whether [requestId] still identifies the newest controller write.
  bool isLatestExpressionRequest(int requestId) =>
      !isDisposed && requestId == _requestId;

  /// Seed an initial declarative value without emitting a change notification.
  MathCanvasError? seedExpression(
    String? expression, {
    bool canSkipEqualWrite = true,
  }) {
    if (isDisposed || _hasExpression) return null;
    if (expression?.isEmpty == true) expression = null;
    if (expression != null && !MathExpression.fromInput(expression).isValid) {
      return const MathCanvasError(
        MathCanvasErrorCategory.invalidInput,
        'Expression is invalid.',
        field: 'expression',
      );
    } else {
      _expression = expression;
      _hasExpression = true;
      _canSkipEqualExpressionWrite = canSkipEqualWrite;
      return null;
    }
  }

  /// Synchronize a successful legacy State update with this controller.
  int? adoptExpression(
    String? expression, {
    bool canSkipEqualWrite = true,
    bool deferNotification = false,
  }) {
    if (isDisposed) return null;
    _noteCanvasCommit();
    // Any explicit legacy write supersedes work queued by an earlier controller call.
    _requestId++;
    if (_expression == expression) {
      _hasExpression = true;
      _canvasNeedsAdoption = false;
      if (_canSkipEqualExpressionWrite != canSkipEqualWrite) {
        _canSkipEqualExpressionWrite = canSkipEqualWrite;
      }
      return null;
    }
    _expression = expression;
    _hasExpression = true;
    _canvasNeedsAdoption = false;
    _canSkipEqualExpressionWrite = canSkipEqualWrite;
    _revision++;
    if (deferNotification) {
      _pendingAdoptedRevision = _revision;
      _pendingAdoptedSource = MathCanvasChangeSource.host;
    } else {
      _pendingAdoptedRevision = null;
      _emit(expression, MathCanvasChangeSource.host);
    }
    return _revision;
  }

  void publishAdoptedExpression(int? revision) {
    if (revision == null ||
        isDisposed ||
        revision != _revision ||
        _pendingAdoptedRevision != revision)
      return;
    _pendingAdoptedRevision = null;
    _emit(_expression, _pendingAdoptedSource);
  }

  /// Set one expression. Before attachment, this updates the initial value.
  Future<MathCanvasResult<void>> setExpression(String? expression) async {
    if (isDisposed) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.disposed,
          'Controller has been disposed.',
        ),
      );
    }
    if (expression != null && !MathExpression.fromInput(expression).isValid) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Expression is invalid.',
          field: 'expression',
        ),
      );
    }
    final requestId = ++_requestId;
    if (_hasExpression &&
        _expression == expression &&
        _canSkipEqualExpressionWrite &&
        !_canvasNeedsAdoption) {
      return const MathCanvasResult.success(null);
    }
    final setter = _setExpression;
    final revision = _revision;
    if (setter != null) {
      final result = await setter(expression, requestId);
      if (!result.isSuccess) return result;
      if (requestId != _requestId) {
        return const MathCanvasResult.success(null);
      }
      if (_revision != revision) {
        return const MathCanvasResult.success(null);
      }
    }
    if (_expression == expression) {
      _hasExpression = true;
      if (setter == null && expression == null) {
        _canSkipEqualExpressionWrite = true;
      }
      return const MathCanvasResult.success(null);
    }
    _expression = expression;
    _hasExpression = true;
    _revision++;
    _emit(expression, MathCanvasChangeSource.host);
    return const MathCanvasResult.success(null);
  }

  /// Attach a canvas state. Canvas widgets call this from their lifecycle.
  MathCanvasError? attach(
    Object canvas,
    Future<MathCanvasResult<void>> Function(String? expression, int requestId)
    setter,
  ) {
    final error = _canAttach(canvas);
    if (error != null) return error;
    _attached(canvas);
    _setExpression = setter;
    return null;
  }

  /// Detach a canvas state so this controller can be safely rebound.
  void detach(Object canvas) {
    final wasAttached = identical(_canvas, canvas);
    _detached(canvas);
    if (wasAttached) _setExpression = null;
  }

  @override
  void dispose() {
    _setExpression = null;
    super.dispose();
  }
}

/// Controller contract for a 3D [MathCanvas3D].
class MathCanvas3DController extends _CanvasController<List<Object3D>> {
  List<Object3D> _objects = const [];
  List<Object3D> _objectSource = const [];
  List<Object3D>? _pendingObjects;
  bool _hasObjects = false;
  bool _canvasNeedsAdoption = false;
  int _revision = 0;
  int _requestId = 0;
  int? _pendingAdoptedRevision;
  MathCanvasChangeSource _pendingAdoptedSource = MathCanvasChangeSource.host;
  List<Object3D> get objects => List<Object3D>.unmodifiable(_objects);
  bool get hasObjects => _hasObjects;
  int get requestGeneration => _requestId;
  void requireCanvasAdoption() => _canvasNeedsAdoption = true;
  void markCanvasAdopted() => _canvasNeedsAdoption = false;

  @override
  void publishInitialization(List<Object3D> value) {
    super.publishInitialization(
      List<Object3D>.unmodifiable(
        value.map((object) => object.immutableCopy()),
      ),
    );
  }

  /// Whether [objects] still match the latest requested update.
  bool isCurrentObjects(List<Object3D> objects, int requestId) =>
      !isDisposed &&
      requestId == _requestId &&
      (identical(objects, _pendingObjects) ||
          identical(objects, _objectSource) ||
          _sameObjects(objects, _pendingObjects ?? _objectSource));

  /// Whether a scene has the same geometry and appearance as [objects].
  bool hasSameObjects(List<Object3D> objects) =>
      _sameObjects(objects, _objects);

  /// Reuse unchanged objects from [current] while accepting controller snapshots.
  /// This keeps State-owned index relationships stable for append-only writes.
  List<Object3D> preserveCanvasObjectIdentities(
    List<Object3D> incoming,
    List<Object3D> current, {
    bool freezeUnchanged = false,
  }) {
    final byId = <String, Object3D>{
      for (final object in current)
        if (object.documentId.isNotEmpty) object.documentId: object,
    };
    return List<Object3D>.unmodifiable([
      for (var index = 0; index < incoming.length; index++)
        (() {
          final object = incoming[index];
          final existing = object.documentId.isNotEmpty
              ? byId[object.documentId]
              : (index < current.length ? current[index] : null);
          if (existing != null && _sameObject(existing, object)) {
            return freezeUnchanged ? existing.immutableCopy() : existing;
          }
          return object.immutableCopy();
        })(),
    ]);
  }

  bool preservesCanvasObjectPrefix(
    List<Object3D> next,
    List<Object3D> current,
  ) =>
      next.length >= current.length &&
      List.generate(
        current.length,
        (index) => index,
      ).every((index) => _sameObject(next[index], current[index]));

  /// Seed a declarative initial scene without emitting a host change event.
  void seedObjects(List<Object3D> objects) {
    if (!isDisposed && !_hasObjects) {
      _objects = List<Object3D>.unmodifiable(
        objects.map((object) => object.immutableCopy()),
      );
      _objectSource = _objects;
      _hasObjects = true;
    }
  }

  /// Update generated document IDs without superseding a pending scene write.
  void adoptObjectDocumentMetadata(
    List<Object3D> objects, {
    bool deferForCanvasCommit = false,
  }) {
    if (isDisposed || deferForCanvasCommit) return;
    final snapshot = List<Object3D>.unmodifiable(
      objects.map((object) => object.immutableCopy()),
    );
    if (_sameObjects(snapshot, _objects)) return;
    _noteCanvasCommit();
    _objects = snapshot;
    _objectSource = _objects;
    _hasObjects = true;
    // Metadata changes are observable host updates, but must not advance the
    // scene revision or request generation while a scene write is pending.
    // A deferred scene notification already covers this snapshot; let its
    // publisher retain the original host or user source.
    if (_pendingAdoptedRevision != _revision) {
      _emit(_objects, MathCanvasChangeSource.host);
    }
  }

  /// Synchronize a successful legacy State update with this controller.
  int? adoptObjects(
    List<Object3D> objects, {
    MathCanvasChangeSource source = MathCanvasChangeSource.host,
    bool deferNotification = false,
    bool preserveCanvasNeedsAdoption = false,
  }) {
    if (isDisposed) return null;
    _noteCanvasCommit();
    // Invalidate pending controller writes even when the legacy value is equal.
    _requestId++;
    if (_sameObjects(objects, _objects)) {
      if (!preserveCanvasNeedsAdoption) _canvasNeedsAdoption = false;
      _objectSource = List<Object3D>.unmodifiable(objects);
      _hasObjects = true;
      return null;
    }
    _objects = List<Object3D>.unmodifiable(
      objects.map((object) => object.immutableCopy()),
    );
    _objectSource = _objects;
    _hasObjects = true;
    if (!preserveCanvasNeedsAdoption) _canvasNeedsAdoption = false;
    _revision++;
    if (deferNotification) {
      _pendingAdoptedRevision = _revision;
      _pendingAdoptedSource = source;
    } else {
      _pendingAdoptedRevision = null;
      _emit(_objects, source);
    }
    return _revision;
  }

  void publishAdoptedObjects(int? revision) {
    if (revision == null ||
        isDisposed ||
        revision != _revision ||
        _pendingAdoptedRevision != revision)
      return;
    _pendingAdoptedRevision = null;
    _emit(_objects, _pendingAdoptedSource);
  }

  Future<MathCanvasResult<void>> setObjects(List<Object3D> objects) async {
    if (isDisposed) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.disposed,
          'Controller has been disposed.',
        ),
      );
    }
    final snapshot = List<Object3D>.unmodifiable(
      objects.map((object) => object.immutableCopy()),
    );
    final requestId = ++_requestId;
    if (_sameObjects(snapshot, _objects) && !_canvasNeedsAdoption) {
      _pendingObjects = null;
      _hasObjects = true;
      return const MathCanvasResult.success(null);
    }
    final setter = _setObjects;
    final revision = _revision;
    if (setter != null) {
      _pendingObjects = snapshot;
      final result = await setter(snapshot, requestId);
      if (identical(_pendingObjects, snapshot)) _pendingObjects = null;
      if (!result.isSuccess) return result;
      if (requestId != _requestId) {
        return const MathCanvasResult.success(null);
      }
    }
    if (_revision != revision || _sameObjects(snapshot, _objects)) {
      return const MathCanvasResult.success(null);
    }
    _objects = List<Object3D>.unmodifiable(
      snapshot.map((object) => object.immutableCopy()),
    );
    _objectSource = _objects;
    _hasObjects = true;
    _revision++;
    _emit(_objects, MathCanvasChangeSource.host);
    return const MathCanvasResult.success(null);
  }

  Future<MathCanvasResult<void>> Function(
    List<Object3D> objects,
    int requestId,
  )?
  _setObjects;

  MathCanvasError? attach(
    Object canvas,
    Future<MathCanvasResult<void>> Function(List<Object3D>, int requestId)
    setter,
  ) {
    final error = _canAttach(canvas);
    if (error != null) return error;
    _attached(canvas);
    _setObjects = setter;
    return null;
  }

  void detach(Object canvas) {
    final wasAttached = identical(_canvas, canvas);
    _detached(canvas);
    if (wasAttached) _setObjects = null;
  }

  @override
  void dispose() {
    _setObjects = null;
    super.dispose();
  }
}
