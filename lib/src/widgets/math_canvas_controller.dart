import 'dart:async';
import 'dart:math' as dart_math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/widgets.dart' show WidgetsBinding;

import '../models/math_expression.dart';
import '../models/formula_entry.dart';
import '../models/math_3d_object.dart';
import '../models/math_3d_scene.dart';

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

FormulaEntry _snapshotFormula(FormulaEntry formula) => formula.copyWith(
  parsed: formula.parsed?.immutableCopy(),
  hiddenPlot3D: formula.hiddenPlot3D?.immutableCopy(),
  parameterValues: Map.unmodifiable(formula.parameterValues),
);

/// The origin of a state change reported by a canvas controller.
enum MathCanvasChangeSource { initialization, host, user }

/// A stable, machine-readable category for a rejected controller operation.
enum MathCanvasErrorCategory {
  notReady,
  alreadyAttached,
  disposed,
  invalidInput,
  renderFailure,
  callbackFailure,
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

/// Requested and aspect-corrected bounds for a 2D plot.
@immutable
class MathCanvasViewport {
  const MathCanvasViewport({
    required this.requestedXMin,
    required this.requestedYMin,
    required this.requestedXMax,
    required this.requestedYMax,
    required this.visibleXMin,
    required this.visibleYMin,
    required this.visibleXMax,
    required this.visibleYMax,
  });

  final double requestedXMin, requestedYMin, requestedXMax, requestedYMax;
  final double visibleXMin, visibleYMin, visibleXMax, visibleYMax;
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
    if (_disposed || _initializationPublished || _canvasCommittedSinceAttach) {
      return;
    }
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
  Map<String, double> _orphanParameters = const {};
  String? _expression;
  bool _hasExpression = false;
  bool _canSkipEqualExpressionWrite = true;
  bool _canvasNeedsAdoption = false;
  int _revision = 0;
  int _requestId = 0;
  int _formulaRequestId = 0;
  int _viewportRequestId = 0;
  int? _pendingAdoptedRevision;
  MathCanvasChangeSource _pendingAdoptedSource = MathCanvasChangeSource.host;
  List<FormulaEntry> _formulas = const [];
  List<FormulaEntry>? _pendingFormulas;
  Map<String, double> _pendingBindings = const {};
  Map<String, double> get _writeBindings =>
      _pendingFormulas == null ? _orphanParameters : _pendingBindings;
  Completer<MathCanvasResult<void>>? _pendingFormulaCompletion;
  bool _hasFormulas = false;
  MathCanvasViewport? _viewport;
  MathCanvasViewport? _pendingViewport;
  Completer<MathCanvasResult<void>>? _pendingViewportCompletion;
  Completer<MathCanvasResult<void>>? _pendingResetCompletion;
  bool _pendingViewReset = false;
  bool _canvasNeedsViewportAdoption = false;
  bool _viewportShouldBeAdopted = false;
  Future<MathCanvasResult<void>> Function(List<FormulaEntry>, int)?
  _setFormulas;
  Future<MathCanvasResult<void>> Function(double, double, double, double, int)?
  _setViewport;
  Future<MathCanvasResult<void>> Function(int)? _resetView;
  ValueChanged<String>? _onError;
  bool Function()? _isInCoordinateCallback;
  Future<MathCanvasResult<void>> Function(String? expression, int requestId)?
  _setExpression;

  /// Expression currently committed to the canvas, if any.
  String? get expression => _expression;
  bool get hasExpression => _hasExpression;
  List<FormulaEntry> get formulas => List.unmodifiable(_formulas);
  bool get hasFormulas => _hasFormulas;

  @internal
  Future<void> waitForPendingWrites() async {
    do {
      await waitForPendingFormulaWrites();
      await waitForPendingViewportWrites();
    } while (_pendingFormulaCompletion != null ||
        _pendingViewportCompletion != null ||
        _pendingResetCompletion != null);
  }

  Future<void> waitForPendingFormulaWrites() async {
    while (_pendingFormulaCompletion != null) {
      final pending = _pendingFormulaCompletion!.future;
      await pending;
    }
  }

  @internal
  Future<MathCanvasResult<void>?> waitForPendingViewportWrites() async {
    MathCanvasResult<void>? lastResult;
    while (_pendingViewportCompletion != null ||
        _pendingResetCompletion != null) {
      final pending =
          _pendingViewportCompletion?.future ?? _pendingResetCompletion!.future;
      lastResult = await pending;
    }
    return lastResult;
  }

  Map<String, double> get parameters => Map.unmodifiable({
    ..._orphanParameters,
    for (final formula in _formulas) ...formula.parameterValues,
    // A shared map on an unrelated row must not shadow a live binding.
    for (final formula in _formulas)
      for (final name in {
        ...?formula.parsed?.parameters,
        ..._domainParameterNames(formula),
      })
        name: _effectiveFormulaParameter(formula, name) ?? 1.0,
  });
  MathCanvasViewport? get viewport => _viewport;
  int get requestGeneration => _requestId;
  void requireCanvasAdoption() => _canvasNeedsAdoption = true;
  void markCanvasAdopted() => _canvasNeedsAdoption = false;
  bool get hasViewportToAdopt => _viewportShouldBeAdopted;
  int get formulaRequestGeneration => _formulaRequestId;
  int get viewportRequestGeneration => _viewportRequestId;
  void markViewportForAdoption() => _viewportShouldBeAdopted = true;
  void markViewportAdopted() => _viewportShouldBeAdopted = false;
  void requireViewportAdoption() => _canvasNeedsViewportAdoption = true;

  @override
  void publishInitialization(String? value) {
    if (isDisposed || _initializationPublished) return;
    if (_canvasCommittedSinceAttach && _lastChange == null) {
      _initializationPublished = true;
      _emit(value, MathCanvasChangeSource.initialization);
      return;
    }
    super.publishInitialization(value);
  }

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
  bool isLatestFormulaRequest(int requestId) =>
      !isDisposed && requestId == _formulaRequestId;
  bool isLatestViewportRequest(int requestId) =>
      !isDisposed && requestId == _viewportRequestId;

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
      _formulas = expression == null
          ? const []
          : [
              _snapshotFormula(
                _formulaFor(expression, parameters: _orphanParameters),
              ),
            ];
      _hasFormulas = true;
      return null;
    }
  }

  /// Seed retained formula rows before a canvas is mounted.
  MathCanvasError? seedFormulas(
    List<FormulaEntry> formulas, {
    bool canSkipEqualWrite = true,
  }) {
    if (isDisposed || _hasFormulas) return null;
    final seeded = <FormulaEntry>[];
    for (var i = 0; i < formulas.length; i++) {
      final formula = formulas[i];
      if (formula.rawExpression.trim().isEmpty) {
        return MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Expression is empty.',
          field: 'formulas[$i].expression',
        );
      }
      if ((formula.parsed?.parameterValues.values.any(
                (value) => !value.isFinite,
              ) ??
              false) ||
          formula.parameterValues.values.any((value) => !value.isFinite)) {
        return const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Parameter values must be finite.',
          field: 'parameters',
        );
      }
      final parameters = <String, double>{
        ..._effectiveFormulaParameters(formula),
      };
      final expressionNames = _formulaParameterNames(formula);
      final domainParameters = _domainParameterNames(formula);
      final explicitParameters = <String, double>{
        for (final entry in _orphanParameters.entries)
          if (expressionNames.contains(entry.key) ||
              domainParameters.contains(entry.key))
            entry.key: entry.value,
        ...?formula.parsed?.explicitParameterValues,
        ...formula.parameterValues,
      };
      if (formula.rawExpression.isNotEmpty &&
          parameters.values.any((value) => !value.isFinite)) {
        return const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Parameter values must be finite.',
          field: 'parameters',
        );
      }
      final parsed = MathExpression.fromInput(
        formula.rawExpression,
        parameterValues: parameters,
      ).withParameters(parameters, explicitParameterValues: explicitParameters);
      if (!parsed.isValid) {
        return MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          parsed.parseError ?? 'Expression is invalid.',
          field: 'formulas[$i].expression',
        );
      }
      final row = formula
          .copyWith(parsed: parsed, parameterValues: explicitParameters)
          .resolveDomainBounds();
      if (row.hasInvalidDomain)
        return MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Invalid domain endpoint.',
          field: 'formulas[$i].domain',
        );
      seeded.add(row);
    }
    _formulas = List.unmodifiable(seeded.map(_snapshotFormula));
    _retainFormulaParameters(_formulas, useEffectiveValues: true);
    _hasFormulas = true;
    final expression = _formulas.length == 1 && _formulas.single.isValid
        ? _formulas.single.rawExpression
        : null;
    _expression = expression;
    _hasExpression = true;
    _canSkipEqualExpressionWrite = canSkipEqualWrite;
    return null;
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
    _formulaRequestId = _requestId;
    _pendingFormulas = null;
    _pendingFormulaCompletion = null;
    final adoptedFormulas = expression == null
        ? const <FormulaEntry>[]
        : [
            _snapshotFormula(
              _formulaFor(expression, parameters: _orphanParameters),
            ),
          ];
    final formulasChanged =
        !_hasFormulas || !_sameFormulaList(_formulas, adoptedFormulas);
    if (_expression == expression && !formulasChanged) {
      _hasExpression = true;
      _canvasNeedsAdoption = false;
      if (_canSkipEqualExpressionWrite != canSkipEqualWrite) {
        _canSkipEqualExpressionWrite = canSkipEqualWrite;
      }
      return null;
    }
    _expression = expression;
    _hasExpression = true;
    _formulas = List.unmodifiable(adoptedFormulas);
    _retainFormulaParameters(_formulas);
    _hasFormulas = true;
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

  /// Synchronize all formula rows after a legacy State update.
  int? adoptFormulas(
    List<FormulaEntry> formulas, {
    bool canSkipEqualWrite = true,
    bool deferNotification = false,
  }) {
    if (isDisposed) return null;
    final snapshot = List<FormulaEntry>.unmodifiable(
      formulas.map(_snapshotFormula),
    );
    final expression = snapshot.length == 1 && snapshot.single.isValid
        ? snapshot.single.rawExpression
        : null;
    final formulasChanged =
        !_hasFormulas || !_sameFormulaList(_formulas, snapshot);
    _requestId++;
    _formulaRequestId = _requestId;
    _pendingFormulas = null;
    if (_expression == expression && !formulasChanged) {
      _canSkipEqualExpressionWrite = canSkipEqualWrite;
      _canvasNeedsAdoption = false;
      return null;
    }
    _noteCanvasCommit();
    _expression = expression;
    _hasExpression = true;
    _formulas = snapshot;
    _retainFormulaParameters(snapshot, useEffectiveValues: true);
    _hasFormulas = true;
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
  Future<MathCanvasResult<void>> setExpression(
    String? expression, {
    Map<String, double> parameters = const {},
  }) async {
    if (isDisposed) {
      return _disposedResult();
    }
    if (parameters.values.any((value) => !value.isFinite)) {
      return _inputFailure('Parameter values must be finite.', 'parameters');
    }
    final normalizedExpression = expression?.isEmpty == true
        ? null
        : expression;
    final callbackPending = _isInCoordinateCallback?.call() == true
        ? (_pendingFormulas ?? _formulas)
        : null;
    final pendingParameters =
        callbackPending != null &&
            normalizedExpression != null &&
            callbackPending.length == 1 &&
            callbackPending.single.rawExpression == normalizedExpression
        ? {
            ...?callbackPending.single.parsed?.parameterValues,
            ...callbackPending.single.parameterValues,
          }
        : const <String, double>{};
    final effectiveParameters = Map<String, double>.unmodifiable({
      ..._writeBindings,
      ...pendingParameters,
      ...parameters,
    });
    final parsed = normalizedExpression == null
        ? null
        : MathExpression.fromInput(
            normalizedExpression,
            parameterValues: effectiveParameters,
          );
    if (parsed != null && !parsed.isValid) {
      return _inputFailure(
        parsed.parseError ?? 'Expression is invalid.',
        'expression',
      );
    }
    final normalizedParameters = parsed == null
        ? const <String, double>{}
        : <String, double>{
            ...parsed.parameterValues,
            ..._writeBindings,
            ...pendingParameters,
            ...parameters,
          };
    if (_isInCoordinateCallback?.call() == true) {
      final pending = _pendingFormulas;
      if (pending != null &&
          ((normalizedExpression == null && pending.isEmpty) ||
              (normalizedExpression != null &&
                  pending.length == 1 &&
                  pending.single.rawExpression == normalizedExpression &&
                  mapEquals(normalizedParameters, {
                    ...?pending.single.parsed?.parameterValues,
                    ..._orphanParameters,
                    ...pending.single.parameterValues,
                  })))) {
        return const MathCanvasResult.success(null);
      }
      if (pending == null &&
          _expression == normalizedExpression &&
          _formulas.length == 1 &&
          _formulas.single.rawExpression == normalizedExpression &&
          mapEquals(normalizedParameters, {
            ...?_formulas.single.parsed?.parameterValues,
            ..._orphanParameters,
            ..._formulas.single.parameterValues,
          })) {
        return const MathCanvasResult.success(null);
      }
    }
    if (_hasExpression &&
        _expression == normalizedExpression &&
        _pendingFormulas == null &&
        _pendingAdoptedRevision == _revision &&
        _formulas.length == 1 &&
        mapEquals(normalizedParameters, {
          ...?_formulas.single.parsed?.parameterValues,
          ..._orphanParameters,
          ..._formulas.single.parameterValues,
        })) {
      return const MathCanvasResult.success(null);
    }
    final requestedFormulas = parsed == null
        ? const <FormulaEntry>[]
        : <FormulaEntry>[
            _snapshotFormula(
              FormulaEntry(
                rawExpression: expression!,
                identity:
                    _formulas.length == 1 &&
                        _formulas.single.rawExpression == expression &&
                        _formulas.single.identity?.startsWith(
                              'anonymous-formula:',
                            ) ==
                            true
                    ? _formulas.single.identity
                    : null,
                parsed: parsed,
                parameterValues: effectiveParameters,
              ),
            ),
          ];
    if (_pendingFormulas != null &&
        _sameFormulaList(_pendingFormulas!, requestedFormulas)) {
      final pending = _pendingFormulaCompletion?.future;
      if (pending != null) return pending;
      return const MathCanvasResult.success(null);
    }
    if (_pendingFormulas == null &&
        _hasExpression &&
        _expression == normalizedExpression &&
        _canSkipEqualExpressionWrite &&
        !_canvasNeedsAdoption &&
        _formulas.length == 1 &&
        _formulas.single.visible &&
        _formulas.single.isValid &&
        _sameFormulaList(_formulas, requestedFormulas)) {
      return const MathCanvasResult.success(null);
    }
    if (parsed == null) return setFormulas(const []);
    if (!_canSkipEqualExpressionWrite) _canvasNeedsAdoption = true;
    return setFormulas(requestedFormulas);
  }

  /// Replace every formula. An empty list explicitly clears the plot.
  Future<MathCanvasResult<void>> setFormulas(
    List<FormulaEntry> formulas,
  ) async {
    if (isDisposed) return _disposedResult();
    if (_pendingFormulas == null &&
        _hasFormulas &&
        !_canvasNeedsAdoption &&
        _sameFormulaList(_formulas, formulas)) {
      return const MathCanvasResult.success(null);
    }
    final retained = {..._writeBindings};
    final validated = <FormulaEntry>[];
    for (var i = 0; i < formulas.length; i++) {
      final formula = formulas[i];
      if (formula.rawExpression.trim().isEmpty) {
        return _inputFailure('Expression is empty.', 'formulas[$i].expression');
      }
      if ((formula.parsed?.parameterValues.values.any(
                (value) => !value.isFinite,
              ) ??
              false) ||
          formula.parameterValues.values.any((value) => !value.isFinite)) {
        return _inputFailure(
          'Parameter values must be finite.',
          'formulas[$i].parameters',
        );
      }
      final parameters = <String, double>{
        ...?formula.parsed?.parameterValues,
        ...retained,
        ...?formula.parsed?.explicitParameterValues,
        ...formula.parameterValues,
      };
      final domainParameters = _domainParameterNames(formula);
      final expressionNames = _formulaParameterNames(formula);
      final explicitParameters = <String, double>{
        for (final entry in retained.entries)
          if (domainParameters.contains(entry.key) ||
              expressionNames.contains(entry.key))
            entry.key: entry.value,
        ...?formula.parsed?.explicitParameterValues,
        ...formula.parameterValues,
      };
      if (parameters.values.any((value) => !value.isFinite)) {
        return _inputFailure(
          'Parameter values must be finite.',
          'formulas[$i].parameters',
        );
      }
      final parsed = MathExpression.fromInput(
        formula.rawExpression,
        parameterValues: parameters,
      ).withParameters(parameters, explicitParameterValues: explicitParameters);
      if (!parsed.isValid) {
        return _inputFailure(
          parsed.parseError ?? 'Expression is invalid.',
          'formulas[$i].expression',
        );
      }
      final resolved = formula
          .copyWith(
            parsed: parsed.immutableCopy(),
            parameterValues: explicitParameters,
          )
          .resolveDomainBounds();
      if (resolved.hasInvalidDomain) {
        return _inputFailure('Invalid domain endpoint.', 'formulas[$i].domain');
      }
      validated.add(resolved);
    }
    final snapshot = List<FormulaEntry>.unmodifiable(
      validated.map(_snapshotFormula),
    );
    if (_pendingFormulas != null &&
        _sameFormulaList(_pendingFormulas!, snapshot)) {
      final pending = _pendingFormulaCompletion?.future;
      if (pending != null) return pending;
      return const MathCanvasResult.success(null);
    }
    if (_pendingFormulas == null &&
        !_canvasNeedsAdoption &&
        _hasFormulas &&
        _sameFormulaList(_formulas, snapshot)) {
      return const MathCanvasResult.success(null);
    }
    if (_setFormulas == null &&
        _setExpression != null &&
        snapshot.isNotEmpty &&
        (snapshot.length != 1 ||
            !_sameFormulaList(snapshot, [
              _formulaFor(snapshot.single.rawExpression),
            ]))) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'This attached canvas only accepts plain expressions.',
          field: 'formulas',
        ),
      );
    }
    final requestId = ++_requestId;
    _formulaRequestId = requestId;
    final bindings = _reconcileBindings(snapshot, retained);
    _pendingBindings = bindings;
    _pendingFormulas = snapshot;
    final completion = _trackOperation();
    _pendingFormulaCompletion = completion;
    // A detached controller is itself the source of truth. Commit its
    // snapshot synchronously so an immediately attached canvas cannot miss a
    // write while this async API is crossing its first await.
    if (_setFormulas == null && _setExpression == null) {
      _pendingFormulas = null;
      _commitFormulas(snapshot, bindings);
      const success = MathCanvasResult<void>.success(null);
      if (!completion.isCompleted) completion.complete(success);
      if (identical(_pendingFormulaCompletion, completion)) {
        _pendingFormulaCompletion = null;
      }
      return success;
    }
    MathCanvasResult<void> result;
    try {
      late final Future<MathCanvasResult<void>> operation;
      if (_setFormulas != null) {
        operation = _setFormulas!(snapshot, requestId);
      } else if (_setExpression != null) {
        final expression = snapshot.isEmpty
            ? null
            : snapshot.single.rawExpression;
        operation = _setExpression!(expression, requestId);
      } else {
        operation = Future.value(const MathCanvasResult.success(null));
      }
      result = await operation;
    } catch (error) {
      if (identical(_pendingFormulas, snapshot)) _pendingFormulas = null;
      final failure = _inputFailure(
        'Unable to render formulas: $error',
        'formulas',
        publish: requestId == _formulaRequestId,
      );
      if (!completion.isCompleted) completion.complete(failure);
      if (identical(_pendingFormulaCompletion, completion)) {
        _pendingFormulaCompletion = null;
      }
      return failure;
    }
    if (identical(_pendingFormulas, snapshot)) _pendingFormulas = null;
    if (!result.isSuccess || requestId != _formulaRequestId || isDisposed) {
      if (!completion.isCompleted) completion.complete(result);
      if (identical(_pendingFormulaCompletion, completion)) {
        _pendingFormulaCompletion = null;
      }
      return result;
    }
    _commitFormulas(snapshot, _pendingBindings);
    const success = MathCanvasResult<void>.success(null);
    if (!completion.isCompleted) completion.complete(success);
    if (identical(_pendingFormulaCompletion, completion)) {
      _pendingFormulaCompletion = null;
    }
    return success;
  }

  void _commitFormulas(
    List<FormulaEntry> snapshot,
    Map<String, double> bindings,
  ) {
    _noteCanvasCommit();
    _formulas = snapshot;
    _orphanParameters = bindings;
    _hasFormulas = true;
    _canvasNeedsAdoption = false;
    final expression = snapshot.length == 1 && snapshot.single.isValid
        ? snapshot.single.rawExpression
        : null;
    _expression = expression;
    _hasExpression = true;
    _revision++;
    _canSkipEqualExpressionWrite =
        snapshot.isEmpty ||
        (snapshot.length == 1 &&
            snapshot.single.visible &&
            snapshot.single.isValid);
    _emit(expression, MathCanvasChangeSource.host);
  }

  void _retainFormulaParameters(
    List<FormulaEntry> formulas, {
    bool useEffectiveValues = false,
  }) {
    _orphanParameters = _reconcileBindings(
      formulas,
      _orphanParameters,
      useEffectiveValues: useEffectiveValues,
    );
  }

  Map<String, double> _reconcileBindings(
    List<FormulaEntry> formulas,
    Map<String, double> base, {
    bool useEffectiveValues = false,
  }) {
    final retained = Map<String, double>.of(base);
    final names = <String>{
      for (final formula in formulas)
        ...?formula.parsed?.explicitParameterValues.keys,
      for (final formula in formulas) ...formula.parameterValues.keys,
      if (useEffectiveValues) ...{
        for (final formula in formulas) ...?formula.parsed?.parameters,
        for (final formula in formulas) ..._domainParameterNames(formula),
      },
    };
    final domains = {
      for (final row in formulas) row: _domainParameterNames(row),
    };
    for (final name in names) {
      final active = formulas.where(
        (formula) =>
            formula.parsed?.parameters.contains(name) == true ||
            domains[formula]!.contains(name),
      );
      final users = active.isNotEmpty
          ? active
          : formulas.where((row) => row.parameterValues.containsKey(name));
      final values = [
        for (final formula in users) _effectiveFormulaParameter(formula, name),
      ];
      if (values.isNotEmpty &&
          values.every((value) => value != null) &&
          values.skip(1).every((value) => value == values.first)) {
        retained[name] = values.first!;
      } else if (values.isNotEmpty) {
        retained.remove(name);
      }
    }
    return Map.unmodifiable(retained);
  }

  double? _effectiveFormulaParameter(FormulaEntry formula, String name) {
    if (formula.parameterValues.containsKey(name)) {
      return formula.parameterValues[name];
    }
    final parsed = formula.parsed;
    if (parsed?.explicitParameterValues.containsKey(name) == true) {
      return parsed!.explicitParameterValues[name];
    }
    if (parsed?.parameters.contains(name) == true) {
      return parsed!.parameterValues[name];
    }
    for (final source in [
      if (formula.domainStartExpression?.trim().isNotEmpty == true)
        formula.domainStartExpression
      else
        formula.domainMinExpression,
      if (formula.domainEndExpression?.trim().isNotEmpty == true)
        formula.domainEndExpression
      else
        formula.domainMaxExpression,
    ]) {
      if (source == null || source.isEmpty) continue;
      final bound = MathExpression.fromInput(
        source,
        parameterValues: formula.parameterValues,
      );
      if (bound.parameters.contains(name)) {
        return bound.parameterValues[name];
      }
    }
    return _orphanParameters[name];
  }

  bool _sameFormulaList(List<FormulaEntry> first, List<FormulaEntry> second) {
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      final a = first[i];
      final b = second[i];
      if (a.rawExpression != b.rawExpression ||
          a.id != b.id ||
          a.identity != b.identity ||
          a.color != b.color ||
          a.autoColor != b.autoColor ||
          a.visible != b.visible ||
          a.domainStartExpression != b.domainStartExpression ||
          a.domainEndExpression != b.domainEndExpression ||
          a.includeDomainStart != b.includeDomainStart ||
          a.includeDomainEnd != b.includeDomainEnd ||
          a.domainMin != b.domainMin ||
          a.domainMax != b.domainMax ||
          a.includeDomainMin != b.includeDomainMin ||
          a.includeDomainMax != b.includeDomainMax ||
          a.domainMinExpression != b.domainMinExpression ||
          a.domainMaxExpression != b.domainMaxExpression ||
          !_sameNullableObject(a.hiddenPlot3D, b.hiddenPlot3D) ||
          !mapEquals(
            a.parsed?.parameterValues ?? const <String, double>{},
            b.parsed?.parameterValues ?? const <String, double>{},
          ) ||
          !mapEquals(
            a.parsed?.explicitParameterValues ?? const <String, double>{},
            b.parsed?.explicitParameterValues ?? const <String, double>{},
          ) ||
          !mapEquals(a.parameterValues, b.parameterValues)) {
        return false;
      }
    }
    return true;
  }

  bool _sameNullableObject(Object3D? first, Object3D? second) =>
      first == null || second == null
      ? first == null && second == null
      : _sameObject(first, second);

  FormulaEntry _formulaFor(
    String expression, {
    Map<String, double> parameters = const {},
  }) {
    final parsed = MathExpression.fromInput(
      expression,
      parameterValues: parameters,
    );
    return FormulaEntry(
      rawExpression: expression,
      parsed: parsed,
      parameterValues: parameters,
    );
  }

  Map<String, double> _effectiveFormulaParameters(FormulaEntry formula) {
    return {
      ...?formula.parsed?.parameterValues,
      ..._orphanParameters,
      ...?formula.parsed?.explicitParameterValues,
      ...formula.parameterValues,
    };
  }

  Set<String> _domainParameterNames(FormulaEntry formula) => {
    for (final source in [
      if (formula.domainStartExpression?.trim().isNotEmpty == true)
        formula.domainStartExpression
      else
        formula.domainMinExpression,
      if (formula.domainEndExpression?.trim().isNotEmpty == true)
        formula.domainEndExpression
      else
        formula.domainMaxExpression,
    ])
      if (source != null && source.isNotEmpty)
        ...MathExpression.fromInput(source).parameters,
  };

  Set<String> _formulaParameterNames(FormulaEntry formula) =>
      MathExpression.fromInput(formula.rawExpression).parameters;

  Future<MathCanvasResult<void>> setParameter(String name, double value) =>
      setParameters({name: value});

  Future<MathCanvasResult<void>> setParameters(
    Map<String, double> parameters,
  ) async {
    if (isDisposed) return _disposedResult();
    if (parameters.values.any((value) => !value.isFinite)) {
      return _inputFailure('Parameter values must be finite.', 'parameters');
    }
    final base = _pendingFormulas ?? _formulas;
    if (base.isEmpty) {
      final updated = Map<String, double>.unmodifiable({
        ..._writeBindings,
        ...parameters,
      });
      if (_pendingFormulas != null) {
        _pendingBindings = updated;
        return _pendingFormulaCompletion!.future;
      }
      if (mapEquals(_writeBindings, updated)) {
        return const MathCanvasResult.success(null);
      }
      _orphanParameters = updated;
      _revision++;
      _noteCanvasCommit();
      _emit(_expression, MathCanvasChangeSource.host);
      return const MathCanvasResult.success(null);
    }
    final dependencies = {
      for (final row in base)
        row: {...?row.parsed?.parameters, ..._domainParameterNames(row)},
    };
    final used = dependencies.values.expand((names) => names).toSet();
    final updated = <FormulaEntry>[];
    for (final row in base) {
      final edits = {
        for (final e in parameters.entries)
          if (dependencies[row]!.contains(e.key) ||
              row.parameterValues.containsKey(e.key) ||
              !used.contains(e.key))
            e.key: e.value,
      };
      final explicit = {
        ...?row.parsed?.explicitParameterValues,
        ...row.parameterValues,
        ...edits,
      };
      updated.add(
        row.copyWith(
          parameterValues: Map.unmodifiable(explicit),
          parsed: row.parsed?.withParameters({
            ...?row.parsed?.parameterValues,
            ...explicit,
          }, explicitParameterValues: explicit),
        ),
      );
    }
    return setFormulas(updated);
  }

  Future<MathCanvasResult<void>> setViewport(
    double xMin,
    double yMin,
    double xMax,
    double yMax,
  ) async {
    if (isDisposed) return _disposedResult();
    if (_canvas != null && _setViewport == null)
      return _inputFailure(
        'Attached canvas does not support viewport.',
        'viewport',
      );
    if (![xMin, yMin, xMax, yMax].every((value) => value.isFinite) ||
        xMax <= xMin ||
        yMax <= yMin ||
        !(xMax - xMin).isFinite ||
        !(yMax - yMin).isFinite) {
      return _inputFailure(
        'Viewport bounds must be finite with positive spans.',
        'viewport',
      );
    }
    final requested = (xMin, yMin, xMax, yMax);
    if (_pendingViewport != null &&
        _sameRequested(_pendingViewport!, requested)) {
      final pending = _pendingViewportCompletion?.future;
      if (pending != null) return pending;
      return const MathCanvasResult.success(null);
    }
    if (_pendingViewReset &&
        xMin == -10 &&
        yMin == -10 &&
        xMax == 10 &&
        yMax == 10) {
      final pending = _pendingResetCompletion?.future;
      if (pending != null) return pending;
      return const MathCanvasResult.success(null);
    }
    if (_pendingViewport == null &&
        !_canvasNeedsViewportAdoption &&
        _viewport != null &&
        !_pendingViewReset &&
        _sameRequested(_viewport!, requested)) {
      _viewportShouldBeAdopted = true;
      return const MathCanvasResult.success(null);
    }
    final replay =
        _canvasNeedsViewportAdoption &&
        _viewport != null &&
        _sameRequested(_viewport!, requested);
    final previous = _viewport;
    final requestId = ++_requestId;
    _viewportRequestId = requestId;
    _replayRequest = replay ? requestId : null;
    _pendingViewReset = false;
    _pendingResetCompletion = null;
    _pendingViewport = MathCanvasViewport(
      requestedXMin: xMin,
      requestedYMin: yMin,
      requestedXMax: xMax,
      requestedYMax: yMax,
      visibleXMin: xMin,
      visibleYMin: yMin,
      visibleXMax: xMax,
      visibleYMax: yMax,
    );
    final completion = _trackOperation();
    _pendingViewportCompletion = completion;
    if (_setViewport == null) {
      _viewport = _pendingViewport;
      _pendingViewport = null;
      _canvasNeedsViewportAdoption = false;
      _viewportShouldBeAdopted = true;
      _noteCanvasCommit();
      _emit(_expression, MathCanvasChangeSource.host);
      const success = MathCanvasResult<void>.success(null);
      if (!completion.isCompleted) completion.complete(success);
      if (identical(_pendingViewportCompletion, completion)) {
        _pendingViewportCompletion = null;
      }
      return success;
    }
    MathCanvasResult<void> result;
    try {
      result =
          await (_setViewport?.call(xMin, yMin, xMax, yMax, requestId) ??
              Future.value(const MathCanvasResult.success(null)));
    } catch (error) {
      if (identical(_pendingViewportCompletion, completion) &&
          _pendingViewport != null &&
          _sameRequested(_pendingViewport!, requested)) {
        _pendingViewport = null;
      }
      final failure = _inputFailure(
        'Unable to update viewport: $error',
        'viewport',
        publish: requestId == _viewportRequestId,
      );
      if (!completion.isCompleted) completion.complete(failure);
      if (identical(_pendingViewportCompletion, completion)) {
        _pendingViewportCompletion = null;
      }
      return failure;
    }
    if (identical(_pendingViewportCompletion, completion) &&
        _pendingViewport != null &&
        _sameRequested(_pendingViewport!, requested)) {
      _pendingViewport = null;
    }
    if (!result.isSuccess || requestId != _viewportRequestId || isDisposed) {
      if (!completion.isCompleted) completion.complete(result);
      if (identical(_pendingViewportCompletion, completion)) {
        _pendingViewportCompletion = null;
      }
      return result;
    }
    _canvasNeedsViewportAdoption = false;
    _viewportShouldBeAdopted = true;
    if (!replay || (_lastChange != null && _lastChange!.value == _expression))
      _noteCanvasCommit();
    if (_viewport == null || !_sameRequested(_viewport!, requested)) {
      _viewport =
          _pendingViewport ??
          MathCanvasViewport(
            requestedXMin: xMin,
            requestedYMin: yMin,
            requestedXMax: xMax,
            requestedYMax: yMax,
            visibleXMin: xMin,
            visibleYMin: yMin,
            visibleXMax: xMax,
            visibleYMax: yMax,
          );
    }
    if (!replay &&
        _publishedViewportRequest != requestId &&
        !_sameViewport(previous, _viewport)) {
      _emit(_expression, MathCanvasChangeSource.host);
    }
    const success = MathCanvasResult<void>.success(null);
    if (!completion.isCompleted) completion.complete(success);
    if (identical(_pendingViewportCompletion, completion)) {
      _pendingViewportCompletion = null;
    }
    return success;
  }

  bool _sameRequested(
    MathCanvasViewport viewport,
    (double, double, double, double) requested,
  ) =>
      viewport.requestedXMin == requested.$1 &&
      viewport.requestedYMin == requested.$2 &&
      viewport.requestedXMax == requested.$3 &&
      viewport.requestedYMax == requested.$4;

  bool _hasDefaultRequestedViewport(MathCanvasViewport? viewport) =>
      viewport != null &&
      viewport.requestedXMin == -10 &&
      viewport.requestedYMin == -10 &&
      viewport.requestedXMax == 10 &&
      viewport.requestedYMax == 10;

  bool _sameViewport(MathCanvasViewport? first, MathCanvasViewport? second) =>
      identical(first, second) ||
      (first != null &&
          second != null &&
          first.requestedXMin == second.requestedXMin &&
          first.requestedYMin == second.requestedYMin &&
          first.requestedXMax == second.requestedXMax &&
          first.requestedYMax == second.requestedYMax &&
          first.visibleXMin == second.visibleXMin &&
          first.visibleYMin == second.visibleYMin &&
          first.visibleXMax == second.visibleXMax &&
          first.visibleYMax == second.visibleYMax);

  int? _replayRequest;
  int? _publishedViewportRequest;

  /// Synchronize viewport readback after a canvas gesture or resize.
  void recordViewport(
    (double, double, double, double) requested,
    (double, double, double, double) visible, {
    MathCanvasChangeSource source = MathCanvasChangeSource.user,
    bool notify = true,
    bool invalidatePending = true,
  }) {
    if (isDisposed) return;
    if (invalidatePending) {
      _viewportRequestId = ++_requestId;
      _pendingViewport = null;
      _pendingViewReset = false;
      _pendingViewportCompletion = null;
      _pendingResetCompletion = null;
    }
    if (source == MathCanvasChangeSource.user) {
      _viewportShouldBeAdopted = true;
    }
    final priorViewport = _viewport;
    _viewport = MathCanvasViewport(
      requestedXMin: requested.$1,
      requestedYMin: requested.$2,
      requestedXMax: requested.$3,
      requestedYMax: requested.$4,
      visibleXMin: visible.$1,
      visibleYMin: visible.$2,
      visibleXMax: visible.$3,
      visibleYMax: visible.$4,
    );
    if (notify &&
        _viewportRequestId != _replayRequest &&
        (invalidatePending || !_sameViewport(priorViewport, _viewport))) {
      _publishedViewportRequest = _viewportRequestId;
      _noteCanvasCommit();
      _emit(_expression, source);
    }
  }

  Future<MathCanvasResult<void>> resetView() async {
    if (isDisposed) return _disposedResult();
    if (_canvas != null && _resetView == null && _setViewport != null)
      return setViewport(-10, -10, 10, 10);
    if (_canvas != null && _resetView == null)
      return _inputFailure(
        'Attached canvas does not support resetView.',
        'resetView',
      );
    const defaultViewport = MathCanvasViewport(
      requestedXMin: -10,
      requestedYMin: -10,
      requestedXMax: 10,
      requestedYMax: 10,
      visibleXMin: -10,
      visibleYMin: -10,
      visibleXMax: 10,
      visibleYMax: 10,
    );
    if (_pendingViewReset) {
      final pending = _pendingResetCompletion?.future;
      if (pending != null) return pending;
      return const MathCanvasResult.success(null);
    }
    if (_pendingViewport != null &&
        _hasDefaultRequestedViewport(_pendingViewport)) {
      final pending = _pendingViewportCompletion?.future;
      if (pending != null) return pending;
    }
    if (!_canvasNeedsViewportAdoption &&
        ((_pendingViewport != null &&
                _hasDefaultRequestedViewport(_pendingViewport)) ||
            (_pendingViewport == null &&
                _hasDefaultRequestedViewport(_viewport)))) {
      _viewportShouldBeAdopted = true;
      return const MathCanvasResult.success(null);
    }
    final previous = _viewport;
    final requestId = ++_requestId;
    _viewportRequestId = requestId;
    _pendingViewport = null;
    _pendingViewportCompletion = null;
    _pendingViewReset = true;
    final completion = _trackOperation();
    _pendingResetCompletion = completion;
    if (_resetView == null) {
      _viewport = defaultViewport;
      _pendingViewReset = false;
      _canvasNeedsViewportAdoption = false;
      _viewportShouldBeAdopted = true;
      _noteCanvasCommit();
      if (_publishedViewportRequest != requestId &&
          !_sameViewport(previous, _viewport)) {
        _emit(_expression, MathCanvasChangeSource.host);
      }
      const success = MathCanvasResult<void>.success(null);
      if (!completion.isCompleted) completion.complete(success);
      if (identical(_pendingResetCompletion, completion)) {
        _pendingResetCompletion = null;
      }
      return success;
    }
    MathCanvasResult<void> result;
    try {
      result =
          await (_resetView?.call(requestId) ??
              Future.value(const MathCanvasResult.success(null)));
    } catch (error) {
      if (identical(_pendingResetCompletion, completion)) {
        _pendingViewReset = false;
      }
      final failure = _inputFailure(
        'Unable to reset viewport: $error',
        'viewport',
        publish: requestId == _viewportRequestId,
      );
      if (!completion.isCompleted) completion.complete(failure);
      if (identical(_pendingResetCompletion, completion)) {
        _pendingResetCompletion = null;
      }
      return failure;
    }
    if (identical(_pendingResetCompletion, completion)) {
      _pendingViewReset = false;
    }
    if (!result.isSuccess || requestId != _viewportRequestId || isDisposed) {
      if (!completion.isCompleted) completion.complete(result);
      if (identical(_pendingResetCompletion, completion)) {
        _pendingResetCompletion = null;
      }
      return result;
    }
    _canvasNeedsViewportAdoption = false;
    _viewportShouldBeAdopted = true;
    _noteCanvasCommit();
    if (identical(previous, _viewport)) _viewport = defaultViewport;
    if (_publishedViewportRequest != requestId &&
        !_sameViewport(previous, _viewport)) {
      _emit(_expression, MathCanvasChangeSource.host);
    }
    const success = MathCanvasResult<void>.success(null);
    if (!completion.isCompleted) completion.complete(success);
    if (identical(_pendingResetCompletion, completion)) {
      _pendingResetCompletion = null;
    }
    return success;
  }

  MathCanvasResult<void> _disposedResult() => const MathCanvasResult.failure(
    MathCanvasError(
      MathCanvasErrorCategory.disposed,
      'Controller has been disposed.',
    ),
  );

  MathCanvasResult<void> _inputFailure(
    String message,
    String field, {
    bool publish = true,
  }) {
    final error = MathCanvasError(
      MathCanvasErrorCategory.invalidInput,
      message,
      field: field,
    );
    if (!publish || isDisposed) return MathCanvasResult.failure(error);
    final onError = _onError;
    reportError(error);
    try {
      onError?.call(message);
    } catch (_) {
      // Error reporting must not replace the typed operation result.
    }
    return MathCanvasResult.failure(error);
  }

  /// Attach a canvas state. Canvas widgets call this from their lifecycle.
  MathCanvasError? attach(
    Object canvas,
    Future<MathCanvasResult<void>> Function(String? expression, int requestId)
    setter, {
    Future<MathCanvasResult<void>> Function(List<FormulaEntry>, int)?
    setFormulas,
    Future<MathCanvasResult<void>> Function(
      double,
      double,
      double,
      double,
      int,
    )?
    setViewport,
    Future<MathCanvasResult<void>> Function(int)? resetView,
    ValueChanged<String>? onError,
    bool Function()? isInCoordinateCallback,
  }) {
    final error = _canAttach(canvas);
    if (error != null) return error;
    _attached(canvas);
    _setExpression = setter;
    _setFormulas = setFormulas;
    _setViewport = setViewport;
    _resetView = resetView;
    _onError = onError;
    _isInCoordinateCallback = isInCoordinateCallback;
    return null;
  }

  /// Detach a canvas state so this controller can be safely rebound.
  void detach(Object canvas) {
    final wasAttached = identical(_canvas, canvas);
    _detached(canvas);
    if (wasAttached) {
      _releaseBinding(
        const MathCanvasResult<void>.failure(
          MathCanvasError(
            MathCanvasErrorCategory.notReady,
            'Canvas detached before the operation completed.',
          ),
        ),
      );
    }
  }

  // Superseded delegates may still have duplicate callers awaiting completion.
  final _outstanding = <Completer<MathCanvasResult<void>>>{};

  Completer<MathCanvasResult<void>> _trackOperation() {
    final operation = Completer<MathCanvasResult<void>>();
    _outstanding.add(operation);
    operation.future.then((_) => _outstanding.remove(operation));
    return operation;
  }

  void _releaseBinding(MathCanvasResult<void> detachedFailure) {
    _requestId++;
    _formulaRequestId = _requestId;
    _viewportRequestId = _requestId;
    for (final operation in _outstanding) {
      if (!operation.isCompleted) operation.complete(detachedFailure);
    }
    _outstanding.clear();
    _pendingFormulas = null;
    _pendingFormulaCompletion = null;
    _pendingViewport = null;
    _pendingViewportCompletion = null;
    _pendingViewReset = false;
    _pendingResetCompletion = null;
    _setExpression = null;
    _setFormulas = null;
    _setViewport = null;
    _resetView = null;
    _onError = null;
    _isInCoordinateCallback = null;
  }

  @override
  void dispose() {
    _releaseBinding(_disposedResult());
    super.dispose();
  }
}

/// Controller contract for a 3D [MathCanvas3D].
class MathCanvas3DController extends _CanvasController<List<Object3D>> {
  int _changeNotificationDepth = 0;
  MathCanvasChange<List<Object3D>>? _lastDispatchedChange;

  @override
  void notifyListeners() {
    final change = lastChange;
    final isChangeDispatch = !identical(change, _lastDispatchedChange);
    _lastDispatchedChange = change;
    if (isChangeDispatch) _changeNotificationDepth++;
    try {
      super.notifyListeners();
    } finally {
      if (isChangeDispatch) _changeNotificationDepth--;
    }
  }

  List<Object3D> _objects = const [];
  List<Object3D> _objectSource = const [];
  List<Object3D>? _pendingObjects;
  bool _hasObjects = false;
  Camera3D _camera = const Camera3D();
  Camera3D _committedCamera = const Camera3D();
  bool _hasCamera = false;
  bool _hasCommittedCamera = false;
  ProjectionType _projectionType = ProjectionType.parallel;
  ProjectionType _committedProjectionType = ProjectionType.parallel;
  bool _hasProjectionType = false;
  bool _hasCommittedProjectionType = false;
  Object3D? _selectedObject;
  Object3D? _selectedPoint;
  int? _selectedObjectIndex;
  int? _selectedPointIndex;
  int _cameraRequestId = 0;
  int _projectionRequestId = 0;
  int? _canvasCameraCommitRequestId;
  int? _canvasProjectionCommitRequestId;
  int? _applyingCameraRequestId;
  Camera3D? _applyingCameraRequestValue;
  int? _applyingProjectionRequestId;
  ProjectionType? _applyingProjectionRequestValue;
  Camera3D? _pendingCameraValue;
  Completer<MathCanvasResult<void>>? _pendingCameraCompletion;
  int? _pendingCameraRequestId;
  ProjectionType? _pendingProjectionValue;
  Completer<MathCanvasResult<void>>? _pendingProjectionCompletion;
  int? _pendingProjectionRequestId;
  Future<MathCanvasResult<void>> Function(Camera3D, int requestId)? _setCamera;
  Future<MathCanvasResult<void>> Function(ProjectionType, int requestId)?
  _setProjectionType;
  Camera3D get camera =>
      _applyingCameraRequestValue ??
      (_pendingCameraCompletion != null && _hasCommittedCamera
          ? _committedCamera
          : _camera);
  Camera3D get committedCamera =>
      _hasCommittedCamera ? _committedCamera : _camera;
  bool isLatestCameraRequest(int requestId) =>
      !isDisposed && requestId == _cameraRequestId;

  void restoreCommittedCameraAfterFailure(int requestId) {
    if (_applyingCameraRequestId == requestId) {
      _applyingCameraRequestId = null;
      _applyingCameraRequestValue = null;
    }
    if (isLatestCameraRequest(requestId)) {
      _restoreCommittedCamera();
      if (_canvasCameraCommitRequestId == requestId) {
        _canvasCameraCommitRequestId = null;
      }
    }
  }

  void beginCanvasCameraRequest(int requestId, Camera3D camera) {
    if (!isLatestCameraRequest(requestId)) return;
    _applyingCameraRequestId = requestId;
    _applyingCameraRequestValue = _normalizeCommittedCamera(camera);
  }

  void commitCameraRequestFromCanvas(int requestId, Camera3D camera) {
    if (!isLatestCameraRequest(requestId) ||
        !_validCamera(camera, minimumDistance: 0.1)) {
      return;
    }
    final committed = _normalizeCommittedCamera(camera);
    _camera = committed;
    _committedCamera = committed;
    _hasCamera = true;
    _hasCommittedCamera = true;
    if (_applyingCameraRequestId == requestId) {
      _applyingCameraRequestId = null;
      _applyingCameraRequestValue = null;
    }
    _canvasCameraCommitRequestId = requestId;
    _noteCanvasCommit();
    _emit(_objects, MathCanvasChangeSource.host);
  }

  bool get hasCamera => _hasCamera;
  ProjectionType get projectionType =>
      _applyingProjectionRequestValue ??
      (_pendingProjectionCompletion != null && _hasCommittedProjectionType
          ? _committedProjectionType
          : _projectionType);
  ProjectionType get committedProjectionType =>
      _hasCommittedProjectionType ? _committedProjectionType : _projectionType;
  bool isLatestProjectionRequest(int requestId) =>
      !isDisposed && requestId == _projectionRequestId;

  void restoreCommittedProjectionAfterFailure(int requestId) {
    if (_applyingProjectionRequestId == requestId) {
      _applyingProjectionRequestId = null;
      _applyingProjectionRequestValue = null;
    }
    if (isLatestProjectionRequest(requestId)) {
      _restoreCommittedProjectionType();
      if (_canvasProjectionCommitRequestId == requestId) {
        _canvasProjectionCommitRequestId = null;
      }
    }
  }

  void beginCanvasProjectionRequest(int requestId, ProjectionType type) {
    if (!isLatestProjectionRequest(requestId)) return;
    _applyingProjectionRequestId = requestId;
    _applyingProjectionRequestValue = type;
  }

  void commitProjectionRequestFromCanvas(int requestId, ProjectionType type) {
    if (!isLatestProjectionRequest(requestId)) return;
    _projectionType = type;
    _committedProjectionType = type;
    _hasProjectionType = true;
    _hasCommittedProjectionType = true;
    if (_applyingProjectionRequestId == requestId) {
      _applyingProjectionRequestId = null;
      _applyingProjectionRequestValue = null;
    }
    _canvasProjectionCommitRequestId = requestId;
    _noteCanvasCommit();
    _emit(_objects, MathCanvasChangeSource.host);
  }

  bool get hasProjectionType => _hasProjectionType;
  Object3D? get selectedObject => _selectedObject?.immutableCopy();
  Object3D? get selectedPoint => _selectedPoint?.immutableCopy();
  Object3D? get selection => selectedPoint ?? selectedObject;
  int? selectedObjectIndexIn(List<Object3D> objects) => _selectionIndex(
    _selectedObject,
    objects,
    preferredIndex: _selectedObjectIndex,
  );
  int? selectedPointIndexIn(List<Object3D> objects) => _selectionIndex(
    _selectedPoint,
    objects,
    requiredType: Object3DType.point,
    preferredIndex: _selectedPointIndex,
  );

  /// Whether [candidate] is the uniquely retained selected occurrence.
  bool retainsSelection(Object3D candidate, {bool pointSelection = false}) {
    final selected = pointSelection ? _selectedPoint : _selectedObject;
    final selectedIndex = pointSelection
        ? _selectedPointIndex
        : _selectedObjectIndex;
    if (selected == null || selectedIndex == null) return false;
    final exactMatchingIndices = <int>[];
    final matchingIndices = <int>[];
    for (var index = 0; index < _objects.length; index++) {
      if (_sameObject(_objects[index], candidate)) {
        exactMatchingIndices.add(index);
      }
      if (_sameObjectIgnoringDocumentId(_objects[index], candidate)) {
        matchingIndices.add(index);
      }
    }
    if (_sameObject(selected, candidate) &&
        exactMatchingIndices.length == 1 &&
        exactMatchingIndices.single == selectedIndex) {
      return true;
    }
    return _sameObjectIgnoringDocumentId(selected, candidate) &&
        matchingIndices.length == 1 &&
        matchingIndices.single == selectedIndex;
  }

  /// Finds the sole object in [objects] that corresponds to [candidate].
  int? uniqueObjectIndex(Object3D candidate, List<Object3D> objects) {
    List<int> matchingIndices(bool ignoreDocumentId) => [
      for (var index = 0; index < objects.length; index++)
        if (ignoreDocumentId
            ? _sameObjectIgnoringDocumentId(objects[index], candidate)
            : _sameObject(objects[index], candidate))
          index,
    ];

    final exactMatches = matchingIndices(false);
    if (exactMatches.length == 1) return exactMatches.single;
    if (exactMatches.isNotEmpty) return null;
    final metadataMatches = matchingIndices(true);
    return metadataMatches.length == 1 ? metadataMatches.single : null;
  }

  bool _sameObjectIgnoringDocumentId(Object3D first, Object3D second) =>
      _sameObject(first.copyWith(documentId: second.documentId), second);

  /// Whether [replacement] differs from [original] only by its document ID.
  bool isDocumentMetadataCopy(Object3D original, Object3D replacement) =>
      original.documentId.isEmpty &&
      replacement.documentId.isNotEmpty &&
      _sameObjectIgnoringDocumentId(original, replacement);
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
    final idCounts = <String, int>{};
    for (final object in current) {
      if (object.documentId.isNotEmpty) {
        idCounts.update(
          object.documentId,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }
    return List<Object3D>.unmodifiable([
      for (var index = 0; index < incoming.length; index++)
        (() {
          final object = incoming[index];
          final atIndex = index < current.length ? current[index] : null;
          final losesSelectedOccurrence =
              index == _selectedObjectIndex || index == _selectedPointIndex;
          final matchingCurrentCount = losesSelectedOccurrence
              ? current
                    .where((candidate) => _sameObject(candidate, object))
                    .length
              : 0;
          final matchingIncomingCount = losesSelectedOccurrence
              ? incoming
                    .where((candidate) => _sameObject(candidate, object))
                    .length
              : 0;
          final ambiguousOccurrenceRemoved =
              matchingCurrentCount > 1 &&
              matchingIncomingCount < matchingCurrentCount;
          Object3D? existing;
          if (atIndex != null &&
              !ambiguousOccurrenceRemoved &&
              _sameObject(atIndex, object)) {
            existing = atIndex;
          } else if (object.documentId.isNotEmpty &&
              idCounts[object.documentId] == 1) {
            final byUniqueId = byId[object.documentId];
            if (byUniqueId != null && _sameObject(byUniqueId, object)) {
              existing = byUniqueId;
            }
          }
          existing ??= object.documentId.isEmpty
              ? atIndex
              : idCounts[object.documentId] == 1
              ? byId[object.documentId]
              : null;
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
    final error = validateObjects(objects);
    if (error != null) {
      reportError(error);
      return;
    }
    if (!isDisposed && !_hasObjects) {
      _objects = List<Object3D>.unmodifiable(
        objects.map((object) => object.immutableCopy()),
      );
      _objectSource = _objects;
      _hasObjects = true;
    }
  }

  /// Validate scene geometry before adopting it into the controller.
  static MathCanvasError? validateObjects(List<Object3D> objects) {
    bool finitePoint(Point3D point) =>
        point.x.isFinite && point.y.isFinite && point.z.isFinite;
    bool finiteVector(Vector3D vector) =>
        vector.x.isFinite && vector.y.isFinite && vector.z.isFinite;

    for (var index = 0; index < objects.length; index++) {
      final object = objects[index];
      final hasIncompleteFormulaGeometry =
          (object.formulaRowId ?? object.detachedFormulaRowId) != null &&
          object.label != null &&
          object.indices.isEmpty;
      var valid =
          object.opacity.isFinite &&
          object.opacity >= 0 &&
          object.opacity <= 1 &&
          object.edgeWidth.isFinite &&
          finitePoint(object.point) &&
          finitePoint(object.pointA) &&
          finitePoint(object.pointB) &&
          object.planeA.isFinite &&
          object.planeB.isFinite &&
          object.planeC.isFinite &&
          object.planeD.isFinite &&
          object.vertices.every(finitePoint) &&
          object.normals.every(finiteVector) &&
          finitePoint(object.sphereCenter) &&
          object.sphereRadius.isFinite &&
          finiteVector(object.vector) &&
          (object.conic == null || _validConic(object.conic!));
      switch (object.type) {
        case Object3DType.point:
          valid = valid && finitePoint(object.point);
        case Object3DType.line:
          valid =
              valid && finitePoint(object.pointA) && finitePoint(object.pointB);
        case Object3DType.plane:
          valid =
              valid &&
              object.planeA.isFinite &&
              object.planeB.isFinite &&
              object.planeC.isFinite &&
              object.planeD.isFinite &&
              (object.planeA != 0 || object.planeB != 0 || object.planeC != 0);
        case Object3DType.surface:
        case Object3DType.polyhedron:
          valid =
              valid &&
              object.vertices.every(finitePoint) &&
              ((object.vertices.length >= 3 && object.indices.length >= 3) ||
                  (object.type == Object3DType.surface &&
                      hasIncompleteFormulaGeometry)) &&
              object.indices.length % 3 == 0 &&
              object.indices.every(
                (meshIndex) =>
                    meshIndex >= 0 && meshIndex < object.vertices.length,
              ) &&
              object.normals.every(finiteVector);
        case Object3DType.curve:
          valid =
              valid &&
              object.vertices.every(finitePoint) &&
              (object.vertices.isNotEmpty || hasIncompleteFormulaGeometry) &&
              object.curveStarts.every(
                (start) => start > 0 && start < object.vertices.length,
              ) &&
              object.curveStarts.toSet().length == object.curveStarts.length &&
              object.curveStarts.asMap().entries.every(
                (entry) =>
                    entry.key == 0 ||
                    object.curveStarts[entry.key - 1] < entry.value,
              ) &&
              (object.conic == null || _validConic(object.conic!));
        case Object3DType.sphere:
          valid =
              valid &&
              finitePoint(object.sphereCenter) &&
              object.sphereRadius.isFinite;
        case Object3DType.vector:
          valid =
              valid && finitePoint(object.point) && finiteVector(object.vector);
      }
      if (!valid) {
        return MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Scene object at index $index contains invalid geometry.',
          field: 'objects[$index]',
        );
      }
    }
    return null;
  }

  static bool _validConic(Conic3D conic) =>
      conic.origin.x.isFinite &&
      conic.origin.y.isFinite &&
      conic.origin.z.isFinite &&
      conic.axisU.x.isFinite &&
      conic.axisU.y.isFinite &&
      conic.axisU.z.isFinite &&
      conic.axisV.x.isFinite &&
      conic.axisV.y.isFinite &&
      conic.axisV.z.isFinite &&
      conic.quadraticX.isFinite &&
      conic.quadraticXY.isFinite &&
      conic.quadraticY.isFinite &&
      conic.linearX.isFinite &&
      conic.linearY.isFinite &&
      conic.constant.isFinite;

  void seedCamera(Camera3D camera) {
    if (isDisposed || _hasCamera) return;
    if (!_validCamera(camera)) {
      reportError(
        const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Camera values must be finite, distance must be positive, and position must differ from target.',
          field: 'camera',
        ),
      );
      return;
    }
    _camera = _normalizeCommittedCamera(camera);
    _committedCamera = _camera;
    _hasCamera = true;
    _hasCommittedCamera = true;
  }

  void seedProjectionType(ProjectionType type) {
    if (isDisposed || _hasProjectionType) return;
    _projectionType = type;
    _committedProjectionType = type;
    _hasProjectionType = true;
    _hasCommittedProjectionType = true;
  }

  static bool _validCamera(Camera3D camera, {double minimumDistance = 0.1}) {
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
      distance: camera.distance.clamp(minimumDistance, double.maxFinite),
      theta: camera.theta,
      phi: camera.phi
          .clamp(-dart_math.pi * 0.49, dart_math.pi * 0.49)
          .toDouble(),
    );
    final position = normalized.position;
    return position.x.isFinite &&
        position.y.isFinite &&
        position.z.isFinite &&
        position != normalized.target &&
        normalized.viewMatrix().every((value) => value.isFinite);
  }

  static Camera3D _snapshotCamera(Camera3D camera) => Camera3D(
    target: Point3D(camera.target.x, camera.target.y, camera.target.z),
    distance: camera.distance,
    theta: camera.theta,
    phi: camera.phi,
  );

  static Camera3D _normalizeCamera(Camera3D camera) => Camera3D(
    target: Point3D(camera.target.x, camera.target.y, camera.target.z),
    distance: camera.distance.clamp(0.25, double.maxFinite).toDouble(),
    theta: camera.theta,
    phi: camera.phi.clamp(-dart_math.pi * 0.49, dart_math.pi * 0.49).toDouble(),
  );

  static Camera3D _normalizeCommittedCamera(Camera3D camera) => Camera3D(
    target: Point3D(camera.target.x, camera.target.y, camera.target.z),
    distance: camera.distance.clamp(0.1, double.maxFinite).toDouble(),
    theta: camera.theta,
    phi: camera.phi.clamp(-dart_math.pi * 0.49, dart_math.pi * 0.49).toDouble(),
  );

  Future<MathCanvasResult<void>> setCamera(Camera3D camera) async {
    if (isDisposed) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.disposed,
          'Controller has been disposed.',
        ),
      );
    }
    if (!_validCamera(camera, minimumDistance: 0.25)) {
      const error = MathCanvasError(
        MathCanvasErrorCategory.invalidInput,
        'Camera values must be finite, distance must be positive, and position must differ from target.',
        field: 'camera',
      );
      reportError(error);
      return const MathCanvasResult.failure(error);
    }
    final requestedRaw = _snapshotCamera(camera);
    final hasPendingCameraRequest =
        _pendingCameraCompletion != null &&
        _pendingCameraRequestId == _cameraRequestId;
    final echoesCommittedCamera =
        hasPendingCameraRequest &&
        _pendingCameraRequestId == _cameraRequestId &&
        _canvasCameraCommitRequestId != _cameraRequestId &&
        _hasCommittedCamera &&
        _sameCamera(_committedCamera, requestedRaw);
    final requestIsBeingApplied = _applyingCameraRequestId == _cameraRequestId;
    if (echoesCommittedCamera && !requestIsBeingApplied) {
      _cameraRequestId++;
      _camera = _committedCamera;
      _hasCamera = true;
      return const MathCanvasResult.success(null);
    }
    final requested = echoesCommittedCamera
        ? _committedCamera
        : _normalizeCamera(camera);
    if (hasPendingCameraRequest &&
        _pendingCameraValue != null &&
        _sameCamera(_pendingCameraValue!, requested)) {
      return await _pendingCameraCompletion!.future;
    }
    if (!echoesCommittedCamera &&
        _hasCamera &&
        (_sameCamera(_camera, requestedRaw) ||
            _sameCamera(_camera, requested))) {
      return const MathCanvasResult.success(null);
    }

    final requestId = ++_cameraRequestId;
    _camera = requested;
    _hasCamera = true;
    final setter = _setCamera;
    final completion = setter == null
        ? null
        : Completer<MathCanvasResult<void>>();
    if (completion != null) {
      unawaited(
        completion.future.then<void>(
          (_) {},
          onError: (Object _, StackTrace __) {},
        ),
      );
      _pendingCameraValue = requested;
      _pendingCameraCompletion = completion;
      _pendingCameraRequestId = requestId;
    }
    try {
      if (setter != null) {
        final result = await setter(requested, requestId);
        if (!result.isSuccess) {
          if (requestId == _cameraRequestId) _restoreCommittedCamera();
          completion!.complete(result);
          return result;
        }
      }
      if (requestId != _cameraRequestId || isDisposed) {
        const success = MathCanvasResult<void>.success(null);
        completion?.complete(success);
        return success;
      }
      if (_canvasCameraCommitRequestId == requestId) {
        const success = MathCanvasResult<void>.success(null);
        completion?.complete(success);
        return success;
      }
      _camera = requested;
      _hasCamera = true;
      _committedCamera = requested;
      _hasCommittedCamera = true;
      _noteCanvasCommit();
      _emit(_objects, MathCanvasChangeSource.host);
      const success = MathCanvasResult<void>.success(null);
      completion?.complete(success);
      return success;
    } catch (error, stackTrace) {
      if (requestId == _cameraRequestId) _restoreCommittedCamera();
      completion?.completeError(error, stackTrace);
      rethrow;
    } finally {
      if (identical(_pendingCameraCompletion, completion)) {
        _pendingCameraCompletion = null;
        _pendingCameraValue = null;
        _pendingCameraRequestId = null;
      }
    }
  }

  Future<MathCanvasResult<void>> setProjectionType(ProjectionType type) async {
    if (isDisposed) {
      return const MathCanvasResult.failure(
        MathCanvasError(
          MathCanvasErrorCategory.disposed,
          'Controller has been disposed.',
        ),
      );
    }
    if (_pendingProjectionCompletion != null &&
        _pendingProjectionRequestId == _projectionRequestId &&
        _pendingProjectionValue == type) {
      return await _pendingProjectionCompletion!.future;
    }
    if (_hasProjectionType && _projectionType == type) {
      return const MathCanvasResult.success(null);
    }

    final requestId = ++_projectionRequestId;
    _projectionType = type;
    _hasProjectionType = true;
    final setter = _setProjectionType;
    final completion = setter == null
        ? null
        : Completer<MathCanvasResult<void>>();
    if (completion != null) {
      unawaited(
        completion.future.then<void>(
          (_) {},
          onError: (Object _, StackTrace __) {},
        ),
      );
      _pendingProjectionValue = type;
      _pendingProjectionCompletion = completion;
      _pendingProjectionRequestId = requestId;
    }
    try {
      if (setter != null) {
        final result = await setter(type, requestId);
        if (!result.isSuccess) {
          if (requestId == _projectionRequestId) {
            _restoreCommittedProjectionType();
          }
          completion!.complete(result);
          return result;
        }
      }
      if (requestId != _projectionRequestId || isDisposed) {
        const success = MathCanvasResult<void>.success(null);
        completion?.complete(success);
        return success;
      }
      if (_canvasProjectionCommitRequestId == requestId) {
        const success = MathCanvasResult<void>.success(null);
        completion?.complete(success);
        return success;
      }
      _projectionType = type;
      _hasProjectionType = true;
      _committedProjectionType = type;
      _hasCommittedProjectionType = true;
      _noteCanvasCommit();
      _emit(_objects, MathCanvasChangeSource.host);
      const success = MathCanvasResult<void>.success(null);
      completion?.complete(success);
      return success;
    } catch (error, stackTrace) {
      if (requestId == _projectionRequestId) {
        _restoreCommittedProjectionType();
      }
      completion?.completeError(error, stackTrace);
      rethrow;
    } finally {
      if (identical(_pendingProjectionCompletion, completion)) {
        _pendingProjectionCompletion = null;
        _pendingProjectionValue = null;
        _pendingProjectionRequestId = null;
      }
    }
  }

  void adoptCamera(Camera3D camera, {required MathCanvasChangeSource source}) {
    if (isDisposed) return;
    if (!_validCamera(camera)) {
      reportError(
        const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Camera values must be finite, distance must be positive, and position must differ from target.',
          field: 'camera',
        ),
      );
      return;
    }
    final next = _normalizeCommittedCamera(camera);
    final pendingHostRequest =
        _pendingCameraCompletion != null &&
        _pendingCameraRequestId == _cameraRequestId &&
        _canvasCameraCommitRequestId != _cameraRequestId;
    final changed = source == MathCanvasChangeSource.user
        ? !_hasCommittedCamera ||
              !_sameCamera(_committedCamera, next) ||
              pendingHostRequest
        : !_hasCamera || !_sameCamera(_camera, next) || pendingHostRequest;
    _camera = next;
    _committedCamera = next;
    _hasCommittedCamera = true;
    _hasCamera = true;
    if (changed) {
      _applyingCameraRequestId = null;
      _applyingCameraRequestValue = null;
      _noteCanvasCommit();
      _cameraRequestId++;
      _emit(_objects, source);
    }
  }

  bool _sameCamera(Camera3D first, Camera3D second) =>
      _samePoint(first.target, second.target) &&
      _sameDouble(first.distance, second.distance) &&
      _sameDouble(first.theta, second.theta) &&
      _sameDouble(first.phi, second.phi);

  void adoptProjectionType(
    ProjectionType type, {
    required MathCanvasChangeSource source,
  }) {
    if (isDisposed) return;
    final pendingHostRequest =
        _pendingProjectionCompletion != null &&
        _pendingProjectionRequestId == _projectionRequestId &&
        _canvasProjectionCommitRequestId != _projectionRequestId;
    final changed = source == MathCanvasChangeSource.user
        ? !_hasCommittedProjectionType ||
              _committedProjectionType != type ||
              pendingHostRequest
        : !_hasProjectionType || _projectionType != type || pendingHostRequest;
    _projectionType = type;
    _committedProjectionType = type;
    _hasCommittedProjectionType = true;
    _hasProjectionType = true;
    if (changed) {
      _applyingProjectionRequestId = null;
      _applyingProjectionRequestValue = null;
      _noteCanvasCommit();
      _projectionRequestId++;
      _emit(_objects, source);
    }
  }

  void _restoreCommittedCamera() {
    _camera = _committedCamera;
    _hasCamera = _hasCommittedCamera;
  }

  void _restoreCommittedProjectionType() {
    _projectionType = _committedProjectionType;
    _hasProjectionType = _hasCommittedProjectionType;
  }

  void adoptSelection(
    Object3D? object,
    Object3D? point, {
    required MathCanvasChangeSource source,
    bool notify = true,
    int? selectedObjectIndex,
    int? selectedPointIndex,
  }) {
    if (isDisposed) return;
    if (point?.type != Object3DType.point) point = null;
    var nextObjectIndex = object == null
        ? null
        : selectedObjectIndex ??
              _selectionIndexForAdoption(
                object,
                _selectedObject,
                _selectedObjectIndex,
                _objects,
              );
    var nextPointIndex = point == null
        ? null
        : selectedPointIndex ??
              _selectionIndexForAdoption(
                point,
                _selectedPoint,
                _selectedPointIndex,
                _objects,
                requiredType: Object3DType.point,
              );
    if (selectedObjectIndex != null) {
      nextObjectIndex = _validatedSelectionIndex(
        object,
        selectedObjectIndex,
        _objects,
      );
    }
    if (selectedPointIndex != null) {
      nextPointIndex = _validatedSelectionIndex(
        point,
        selectedPointIndex,
        _objects,
        requiredType: Object3DType.point,
      );
    }
    if (object != null && nextObjectIndex == null) object = null;
    if (point != null && nextPointIndex == null) point = null;
    if (object == null) nextObjectIndex = null;
    if (point == null) nextPointIndex = null;
    final sameObject = _sameNullableObject(_selectedObject, object);
    final samePoint = _sameNullableObject(_selectedPoint, point);
    if (sameObject &&
        samePoint &&
        _selectedObjectIndex == nextObjectIndex &&
        _selectedPointIndex == nextPointIndex) {
      return;
    }
    _selectedObject = object?.immutableCopy();
    _selectedPoint = point?.immutableCopy();
    _selectedObjectIndex = nextObjectIndex;
    _selectedPointIndex = nextPointIndex;
    if (notify) {
      _noteCanvasCommit();
      _emit(_objects, source);
    }
  }

  int? _selectionIndexForAdoption(
    Object3D value,
    Object3D? previousValue,
    int? previousIndex,
    List<Object3D> objects, {
    Object3DType? requiredType,
  }) {
    bool compatible(Object3D object) =>
        requiredType == null || object.type == requiredType;
    for (var index = 0; index < objects.length; index++) {
      if (compatible(objects[index]) && identical(objects[index], value)) {
        return index;
      }
    }
    if (previousValue != null &&
        previousIndex != null &&
        previousIndex >= 0 &&
        previousIndex < objects.length &&
        compatible(objects[previousIndex]) &&
        _sameObject(previousValue, value) &&
        _sameObject(objects[previousIndex], previousValue)) {
      return previousIndex;
    }
    final matchingIndices = <int>[];
    for (var index = 0; index < objects.length; index++) {
      if (compatible(objects[index]) && _sameObject(objects[index], value)) {
        matchingIndices.add(index);
      }
    }
    return matchingIndices.length == 1 ? matchingIndices.single : null;
  }

  int? _validatedSelectionIndex(
    Object3D? value,
    int index,
    List<Object3D> objects, {
    Object3DType? requiredType,
  }) {
    if (value == null || index < 0 || index >= objects.length) return null;
    final object = objects[index];
    if (requiredType != null && object.type != requiredType) return null;
    return _sameObject(object, value) ? index : null;
  }

  bool _sameNullableObject(Object3D? first, Object3D? second) => first == null
      ? second == null
      : second != null && _sameObject(first, second);

  int? _selectionIndex(
    Object3D? selection,
    List<Object3D> objects, {
    Object3DType? requiredType,
    List<Object3D>? previousObjects,
    int? preferredIndex,
  }) {
    if (selection == null) return null;
    bool compatible(Object3D object) =>
        requiredType == null || object.type == requiredType;
    final previousMatches = (previousObjects ?? _objects).where(
      (object) => compatible(object) && _sameObject(object, selection),
    );
    final currentMatches = objects.where(
      (object) => compatible(object) && _sameObject(object, selection),
    );
    // Structurally identical occurrences cannot be distinguished after one
    // disappears if the retained selection's exact instance is unknown.
    if (previousMatches.length > 1 &&
        currentMatches.length < previousMatches.length) {
      return null;
    }
    if (preferredIndex != null &&
        preferredIndex >= 0 &&
        preferredIndex < objects.length &&
        compatible(objects[preferredIndex]) &&
        _sameObject(objects[preferredIndex], selection)) {
      return preferredIndex;
    }
    if (preferredIndex != null) {
      final previousMatches = (previousObjects ?? _objects).where(
        (object) => compatible(object) && _sameObject(object, selection),
      );
      // If several anonymous objects were structurally identical, losing the
      // selected occurrence cannot be repaired by choosing its old sibling.
      // This also applies when the old slot remains occupied by a different
      // object after the scene is replaced.
      if (previousMatches.length > 1) return null;
    }
    if (currentMatches.length > 1) return null;
    if (currentMatches.isNotEmpty) {
      return objects.indexWhere(
        (object) => compatible(object) && _sameObject(object, selection),
      );
    }
    if (selection.documentId.isEmpty) return null;
    final previousIdMatches = (previousObjects ?? _objects).where(
      (object) =>
          compatible(object) && object.documentId == selection.documentId,
    );
    if (previousIdMatches.length != 1) return null;
    final matchingIdIndices = <int>[];
    for (var index = 0; index < objects.length; index++) {
      final object = objects[index];
      if (compatible(object) && object.documentId == selection.documentId) {
        matchingIdIndices.add(index);
      }
    }
    return matchingIdIndices.length == 1 ? matchingIdIndices.single : null;
  }

  void _reconcileSelection(
    List<Object3D> objects, {
    required List<Object3D> previousObjects,
  }) {
    int? find(Object3D? selected, int? preferredIndex) {
      final index = _selectionIndex(
        selected,
        objects,
        previousObjects: previousObjects,
        preferredIndex: preferredIndex,
      );
      return index;
    }

    final selectedObjectIndex = find(_selectedObject, _selectedObjectIndex);
    final selectedPointIndex = _selectionIndex(
      _selectedPoint,
      objects,
      requiredType: Object3DType.point,
      previousObjects: previousObjects,
      preferredIndex: _selectedPointIndex,
    );
    _selectedObject = selectedObjectIndex == null
        ? null
        : objects[selectedObjectIndex].immutableCopy();
    _selectedPoint = selectedPointIndex == null
        ? null
        : objects[selectedPointIndex].immutableCopy();
    _selectedObjectIndex = selectedObjectIndex;
    _selectedPointIndex = selectedPointIndex;
  }

  /// Update generated document IDs without superseding a pending scene write.
  void adoptObjectDocumentMetadata(
    List<Object3D> objects, {
    bool deferForCanvasCommit = false,
  }) {
    if (isDisposed || deferForCanvasCommit) return;
    final inputError = validateObjects(objects);
    if (inputError != null) {
      reportError(inputError);
      return;
    }
    if (objects.length != _objects.length ||
        List.generate(objects.length, (index) => index).any(
          (index) => !_sameObject(
            objects[index].copyWith(documentId: _objects[index].documentId),
            _objects[index],
          ),
        )) {
      reportError(
        const MathCanvasError(
          MathCanvasErrorCategory.invalidInput,
          'Document metadata adoption may only change document IDs.',
          field: 'objects',
        ),
      );
      return;
    }
    final selectedObjectIndex = selectedObjectIndexIn(_objects);
    final selectedPointIndex = selectedPointIndexIn(_objects);
    final snapshot = List<Object3D>.unmodifiable(
      objects.map((object) => object.immutableCopy()),
    );
    if (_sameObjects(snapshot, _objects)) return;
    _noteCanvasCommit();
    _objects = snapshot;
    _selectedObject =
        selectedObjectIndex != null &&
            selectedObjectIndex >= 0 &&
            selectedObjectIndex < _objects.length
        ? _objects[selectedObjectIndex].immutableCopy()
        : null;
    _selectedPoint =
        selectedPointIndex != null &&
            selectedPointIndex >= 0 &&
            selectedPointIndex < _objects.length &&
            _objects[selectedPointIndex].type == Object3DType.point
        ? _objects[selectedPointIndex].immutableCopy()
        : null;
    _selectedObjectIndex = _selectedObject == null ? null : selectedObjectIndex;
    _selectedPointIndex = _selectedPoint == null ? null : selectedPointIndex;
    _objectSource = _objects;
    _hasObjects = true;
    // Metadata changes are observable host updates, but must not advance the
    // scene revision or request generation while a scene write is pending.
    // A deferred scene notification already covers this snapshot; let its
    // publisher retain the original host or user source.
    if (_pendingAdoptedRevision != _revision) {
      if (_changeNotificationDepth > 0 && lastChange != null) {
        final change = MathCanvasChange(_objects, lastChange!.source);
        _lastChange = change;
        _lastDispatchedChange = change;
      } else {
        _emit(_objects, MathCanvasChangeSource.host);
      }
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
    final inputError = validateObjects(objects);
    if (inputError != null) {
      reportError(inputError);
      return null;
    }
    _noteCanvasCommit();
    // Invalidate pending controller writes even when the legacy value is equal.
    _requestId++;
    if (_sameObjects(objects, _objects)) {
      if (!preserveCanvasNeedsAdoption) _canvasNeedsAdoption = false;
      _objectSource = List<Object3D>.unmodifiable(objects);
      _hasObjects = true;
      return null;
    }
    final previousObjects = _objects;
    _objects = List<Object3D>.unmodifiable(
      objects.map((object) => object.immutableCopy()),
    );
    _reconcileSelection(_objects, previousObjects: previousObjects);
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
    final inputError = validateObjects(objects);
    if (inputError != null) {
      reportError(inputError);
      return MathCanvasResult.failure(inputError);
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
    final previousObjects = _objects;
    _objects = List<Object3D>.unmodifiable(
      snapshot.map((object) => object.immutableCopy()),
    );
    _reconcileSelection(_objects, previousObjects: previousObjects);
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
    setter, {
    Future<MathCanvasResult<void>> Function(Camera3D, int requestId)?
    cameraSetter,
    Future<MathCanvasResult<void>> Function(ProjectionType, int requestId)?
    projectionSetter,
  }) {
    final error = _canAttach(canvas);
    if (error != null) return error;
    _attached(canvas);
    _setObjects = setter;
    _setCamera = cameraSetter;
    _setProjectionType = projectionSetter;
    return null;
  }

  void detach(Object canvas) {
    final wasAttached = identical(_canvas, canvas);
    _detached(canvas);
    if (wasAttached) {
      _cameraRequestId++;
      _projectionRequestId++;
      _restoreCommittedCamera();
      _restoreCommittedProjectionType();
      _setObjects = null;
      _setCamera = null;
      _setProjectionType = null;
    }
  }

  @override
  void dispose() {
    _setObjects = null;
    _setCamera = null;
    _setProjectionType = null;
    super.dispose();
  }
}
