import 'dart:async';
import 'dart:convert';
import 'dart:math' as dart_math;

import 'package:flutter/foundation.dart'
    show
        ValueListenable,
        ValueNotifier,
        defaultTargetPlatform,
        kIsWeb,
        listEquals;
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/math_2d_tool.dart';
import '../models/math_2d_advanced.dart';
import '../models/math_2d_construction.dart';
import '../models/math_3d_object.dart';
import '../models/math_3d_relationship.dart';
import '../models/math_3d_scene.dart';
import '../models/math_3d_tool.dart';
import '../models/definite_integral.dart';
import '../models/math_drawing_controller.dart';
import '../models/math_drawing_document.dart';
import '../models/math_document_content.dart';
import '../models/math_drawing_storage.dart';
import '../models/math_drawing_state.dart';
import '../models/math_expression.dart' show MathExpression, MathExpressionType;
import '../models/math_local_analysis.dart';
import '../models/math_expression_3d.dart';
import '../models/math_parameter.dart';
import '../models/formula_entry.dart';
import '../widgets/math_canvas.dart';
import '../widgets/math_canvas_3d.dart';
import '../widgets/math_canvas_controls.dart';
import '../widgets/math_3d_toolbar.dart';
import '../widgets/math_tool_picker_grid.dart';
import '../widgets/math_formula_field.dart';
import '../widgets/math_algebra_row.dart';
import '../widgets/math_keyboard.dart';
import '../widgets/math_parameter_controls.dart';
import '../widgets/math_ui_tokens.dart';
import '../widgets/math_worksheet.dart';
import '../models/worksheet_analysis.dart';
import '../widgets/math_data_panel.dart';
import 'math_workspace_options.dart';

/// A complete math workspace with formula editing, graphing, and 3D geometry.
///
/// Use [initialExpression] to seed the first formula. On platforms where the
/// embedded MathLive WebView is unavailable, formula entry uses the built-in
/// source editor and formula preview fallback.
class MathDrawingPage extends StatefulWidget {
  /// Initial expression shown in the first formula row, if any.
  final String? initialExpression;

  /// Saved document to open when the workspace is first created.
  final MathDrawingDocument? initialDocument;

  /// Whether to show the platform WebView editor when it is supported.
  final bool initialShowWebView;

  /// Initial input mode; defaults to the platform's supported editor mode.
  final bool? initialMathematicalMode;

  /// Notifies the host when the user changes the mathematical input mode.
  final ValueChanged<bool>? onMathematicalModeChanged;

  /// Optional host controller for formulas, canvas state, commands, and events.
  final MathDrawingController? controller;

  /// App-private drawing storage, replaceable by hosts with custom backends.
  final MathDrawingStorage documentStorage;

  /// Configures the available views and composable workspace regions.
  final MathWorkspaceOptions options;

  /// Opt into guarding root Back. Return false to veto exit while the host
  /// is changing a file, before evaluating the editor's unsaved changes.
  final bool Function()? canExitRoot;

  /// Creates a math workspace.
  const MathDrawingPage({
    super.key,
    this.canExitRoot,
    this.initialExpression,
    this.initialDocument,
    this.initialShowWebView = true,
    this.initialMathematicalMode,
    this.onMathematicalModeChanged,
    this.controller,
    this.documentStorage = const MathDrawingStorage(),
    this.options = const MathWorkspaceOptions(),
  });

  @override
  State<MathDrawingPage> createState() => MathDrawingPageState();
}

class MathDrawingPageState extends State<MathDrawingPage>
    with SingleTickerProviderStateMixin
    implements PopEntry<Object?> {
  late final TabController _tabController;
  final GlobalKey<MathCanvasState> _canvasKey = GlobalKey();
  final GlobalKey<MathCanvas3DState> _canvas3DKey = GlobalKey();
  final GlobalKey _math3DToolbarKey = GlobalKey();
  final GlobalKey<MathFormulaFieldState> _fallbackEditorKey = GlobalKey();

  late ViewMode _currentView;

  // 3D construction state
  ConstructionTool _current3DTool = ConstructionTool.move;
  ConstructionTool? _toolBeforeObjectToggle;
  int _polygonSides = 6;
  String _toolInstruction = '';

  /// All formula rows (each is equal).
  final List<_FormulaState> _formulas = [];
  bool _autoColorCycleStarted = false;
  final _formulaListKey = GlobalKey();
  final ScrollController _formulaScroll = ScrollController();
  bool _showLocalAnalysis = false;
  final _analysisViewportRevision = ValueNotifier<int>(0);
  final TextEditingController _analysisXController = TextEditingController(
    text: '0',
  );
  _FormulaState? _activeFormula;
  _FormulaState? _focusAfterLoad;
  final _loadingFocus = FocusNode(skipTraversal: true);
  int _focusRequest = 0;
  bool _mathMode = true;
  bool _keyboardVisible = false;
  bool get _keyboardOpen =>
      _keyboardVisible &&
      (widget.options.showKeyboard || widget.options.keyboardBuilder != null) &&
      _activeFormula != null;
  bool? _reportedKeyboardVisibility;
  bool _keyboardDismissalRequested = false;
  int _editorActivation = 0;
  bool _modeTouched = false;
  Size? _lastWorkspaceViewportSize;
  static const _modePreference = 'math_drawing_mathematical_input';
  final Map<String, MathParameter> _parameters = {};
  String? _draggingParameter;
  Set<String> _activeParameterNames = {};
  List<FormulaEntry> _plottedFormulas = [];
  String? _analysisFormulaIdentity;
  bool _needsRestore3DReplot = false;
  _WorkspacePanel? _panelFor2D = _WorkspacePanel.formula;
  _WorkspacePanel? _panelFor3D = _WorkspacePanel.formula;
  Math2DToolId? _active2DTool;
  Math2DWorkspaceAction? _active2DAction;

  // Keep explicit host selection nullable while the built-in canvas defaults
  // to Move when no one-shot workspace action is selected.
  Math2DToolId? get _canvas2DTool =>
      _active2DTool ?? (_active2DAction == null ? Math2DToolId.move : null);
  double _panelHeight2D = 220;
  double _panelHeight3D = 220;
  bool _panelHeightResized2D = false;
  bool _panelHeightResized3D = false;

  _WorkspacePanel? get _activePanel =>
      _currentView == ViewMode.mode2D ? _panelFor2D : _panelFor3D;
  double get _activePanelHeight =>
      _currentView == ViewMode.mode2D ? _panelHeight2D : _panelHeight3D;
  bool get _activePanelHeightWasResized => _currentView == ViewMode.mode2D
      ? _panelHeightResized2D
      : _panelHeightResized3D;

  void _invalidatePlots() {
    _drawingRevision++;
  }

  String? _plotError;
  bool _formulaPlotErrorVisible = false;
  String? _formulaPlotErrorMessage;
  final Set<Object> _formulaPlotSnackBarTokens = {};
  Object? _visibleFormulaPlotSnackBarToken;
  String? _formulaPlotKeyboardNotice;
  Timer? _formulaPlotNoticeTimer;
  final _keyboardNotice = ValueNotifier<String?>(null);
  Timer? _noticeTimer;
  List<Object3D> _lastReportedScene = const [];
  MathDrawingSnapshot? _restoredSnapshot;
  final _displacedAttachments = <String, PointAttachment>{};
  final _displacedDependencies = <String, ConstructionDependency>{};
  final _previewSelection = <String, Map<String, dynamic>>{};
  final _previewBase = <String, MathWorksheetData?>{};
  final _dataUndo = <String, List<Map<String, dynamic>>>{};
  final _dataRedo = <String, List<Map<String, dynamic>>>{};
  MathSceneHistory _localSceneHistory = MathSceneHistory();
  Set<String> _sceneSliderParameterNames = {};
  final Map<String, MathWorksheetData> _worksheets = {};
  final Map<String, MathWorksheetHistory> _worksheetHistory = {};
  final ValueNotifier<List<Offset>> _worksheetPoints2D = ValueNotifier(
    const [],
  );
  MathDrawingDocument? _currentDocument;
  Map<String, dynamic> _detachedExtensions = const {};
  String? _savedDrawingFingerprint;

  /// Document commands for hosts supplying a custom app bar.
  String? get documentName => _currentDocument?.name;
  bool get saving => _pendingDrawingSave != null;
  Future<void>? _pendingRename;
  bool get renaming => _pendingRename != null;

  /// Keep host rename and editor saves from replacing each other's target.
  Future<void> renameDrawing(Future<void> Function(String) rename) async {
    final name = documentName;
    if (name == null || _handlingBack || saving || renaming) return;
    final operation = rename(name);
    setState(() {
      _pendingRename = operation;
    });
    try {
      await operation;
    } finally {
      if (mounted) setState(() => _pendingRename = null);
    }
  }

  /// Close the built-in keyboard when the host hides the editor.
  void dismissKeyboard() {
    if (_keyboardVisible || _activeFormula?.webEditorActive == true) {
      _dismissKeyboard();
    } else {
      _focusRequest++;
      _focusAfterLoad = null;
    }
  }

  bool get _isDirty =>
      _savedDrawingFingerprint == null ||
      _currentDrawingFingerprint() != _savedDrawingFingerprint;

  /// Dirty status for a custom app bar, refreshed after canvas-only edits.
  bool get hasChanges => _dirtyAtBuild = _isDirty;

  Future<void> saveDrawing({bool saveAs = false}) async {
    if (!_handlingBack && !saving && !renaming) {
      await _saveDrawing(saveAs: saveAs);
    }
  }

  /// Notify the editor after a successful move, or deletion (null).
  void fileChanged(String name, String? replacement) {
    final current = _currentDocument;
    if (current == null || current.name != name) return;
    setState(() {
      _drawingDocumentGeneration++;
      if (replacement == null) {
        _detachedExtensions = current.extensions;
        _currentDocument = null;
        _savedDrawingFingerprint = null;
      } else {
        _currentDocument = MathDrawingDocument(
          name: replacement,
          drawing: current.drawing,
          extensions: current.extensions,
        );
      }
    });
  }

  // Canvas changes can arrive without rebuilding the workspace. Only request
  // a new frame for the custom title when its dirty indicator changes.
  bool? _dirtyAtBuild;
  bool _checkScheduled = false;
  Timer? _dirtyRecheck;
  void _refreshTitle() {
    if (_checkScheduled || _dirtyAtBuild == null) return;
    void check() {
      if (mounted && _dirtyAtBuild != null && _dirtyAtBuild != _isDirty) {
        setState(() {});
      }
    }

    // Show the first change immediately. During a drag, checking whether
    // the user returned to the saved scene can wait until motion stops.
    _dirtyRecheck?.cancel();
    if (_dirtyAtBuild!) {
      _dirtyRecheck = Timer(const Duration(milliseconds: 150), check);
      return;
    }
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      check();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _restorePending = false;
  int _restoreRequest = 0;
  bool _recordingRestoreBaseline = false;
  bool _deferredRestoreViewportChange = false;
  final List<VoidCallback> _deferredRestoreCallbacks = [];
  int _drawingRevision = 0;
  int _drawingOpenRequest = 0;
  Completer<void>? _openSaveValidation;
  _PausedNativeEditors? _activeOpenPauses;
  VoidCallback? _recheckOpenAfterInputSettles;
  int _drawingDocumentGeneration = 0;
  Future<String?>? _pendingDrawingSave;
  String? _pendingSaveName;
  final _writesByName = <String, Future<String?>>{};
  ValueChanged<MathDrawingDocument>? _recordSaveDuringOpen;
  Completer<void>? _saveRouteChanged;
  final Set<ModalRoute<Object?>> _workspaceDialogs = {};

  ModalRoute<Object?>? _route;
  bool _handlingBack = false;
  bool Function()? _canCompleteWorkspacePop;

  @override
  late final _WorkspacePopNotifier canPopNotifier = _WorkspacePopNotifier(
    () => _canPopWorkspace,
  );

  @override
  void initState() {
    super.initState();
    _currentView = widget.options.initialView;
    _localSceneHistory = MathSceneHistory(
      widget.controller?.sceneRecords ??
          widget.initialDocument?.drawing.sceneRecords ??
          const [],
    );
    final formulaPanelAvailable =
        widget.options.showFormulaEditor ||
        widget.options.formulaEditorBuilder != null ||
        ((widget.options.showParameterControls ||
                widget.options.parameterControlsBuilder != null) &&
            _activeParameterNames.isNotEmpty) ||
        widget.initialDocument?.drawing.sceneRecords.isNotEmpty == true ||
        widget.initialDocument?.drawing.scene3D.any(
              (object) => object.formulaRowId == null,
            ) ==
            true ||
        widget.controller?.sceneRecords.isNotEmpty == true ||
        widget.controller?.scene3D.any(
              (object) => object.formulaRowId == null,
            ) ==
            true;
    if (!formulaPanelAvailable) {
      _panelFor2D = null;
      _panelFor3D = null;
    }
    if (!widget.options.show2D &&
        widget.options.show3D &&
        (widget.options.show3DTools ||
            widget.options.threeDToolsBuilder != null)) {
      _panelFor3D = _WorkspacePanel.tools;
    }
    _tabController = TabController(
      length: 2,
      initialIndex: _currentView == ViewMode.mode2D ? 0 : 1,
      vsync: this,
    );
    _tabController.addListener(_onTabChanged);

    final linuxHost = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
    _mathMode =
        widget.initialMathematicalMode ??
        (linuxHost ? true : MathFormulaField.supported);
    if (widget.initialMathematicalMode == null &&
        (linuxHost || MathFormulaField.supported) &&
        widget.options.persistence.enabled) {
      unawaited(_restoreMode());
    }
    // Start with one formula row
    _formulas.add(
      _FormulaState(
        controller: TextEditingController(text: widget.initialExpression ?? ''),
        color: formulaPalette[0],
        autoColor: true,
        visible: true,
      ),
    );
    widget.controller?.attach(
      initialSnapshot: _makeSnapshot(),
      plot: _plotExplicitly,
      reset2D: () => _canvasKey.currentState?.resetView(),
      reset3D: () => _canvas3DKey.currentState?.resetView(),
      fit2D: () => _canvasKey.currentState?.fitToView(),
      zoomIn2D: () => _canvasKey.currentState?.zoomIn(),
      zoomOut2D: () => _canvasKey.currentState?.zoomOut(),
      fit3D: () => _canvas3DKey.currentState?.fitToView(),
      zoomIn3D: () => _canvas3DKey.currentState?.zoomIn(),
      zoomOut3D: () => _canvas3DKey.currentState?.zoomOut(),
      setViewport2D: (viewport) => _canvasKey.currentState?.setViewport(
        viewport.xMin,
        viewport.yMin,
        viewport.xMax,
        viewport.yMax,
      ),
      setCamera3D: (camera) => _canvas3DKey.currentState?.setCamera(camera),
      setProjection3D: (projection) =>
          _canvas3DKey.currentState?.setProjectionType(projection),
      setScene3D: _setScene3D,
      setTool: _controllerSetActiveTool,
      setView: _controllerSetActiveView,
      setFormulas: _setFormulas,
      setParameters: _setParameters,
      setSceneRecords: _setSceneRecords,
      restore: _restoreSnapshot,
    );
    final document = widget.initialDocument;
    if (document != null) {
      _currentDocument = document;
      _restoreSnapshot(document.drawing, markSaved: true);
    } else {
      _savedDrawingFingerprint = _currentDrawingFingerprint();
    }
    _syncController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewportSize = MediaQuery.sizeOf(context);
    if (_lastWorkspaceViewportSize != null &&
        _lastWorkspaceViewportSize != viewportSize &&
        _keyboardOpen) {
      _ensureActiveFormulaVisible();
    }
    _lastWorkspaceViewportSize = viewportSize;
    final route = ModalRoute.of(context);
    _notifySaveRouteChanged();
    if (route == _route) return;
    _route?.unregisterPopEntry(this);
    _route = route;
    route?.registerPopEntry(this);
  }

  @override
  void didUpdateWidget(MathDrawingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMathematicalMode != widget.initialMathematicalMode &&
        widget.initialMathematicalMode != null) {
      _modeTouched = true;
      _mathMode = widget.initialMathematicalMode!;
      if (!_mathMode) _keyboardVisible = false;
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach();
      widget.controller?.attach(
        initialSnapshot: _makeSnapshot(),
        plot: _plotExplicitly,
        reset2D: () => _canvasKey.currentState?.resetView(),
        reset3D: () => _canvas3DKey.currentState?.resetView(),
        fit2D: () => _canvasKey.currentState?.fitToView(),
        zoomIn2D: () => _canvasKey.currentState?.zoomIn(),
        zoomOut2D: () => _canvasKey.currentState?.zoomOut(),
        fit3D: () => _canvas3DKey.currentState?.fitToView(),
        zoomIn3D: () => _canvas3DKey.currentState?.zoomIn(),
        zoomOut3D: () => _canvas3DKey.currentState?.zoomOut(),
        setViewport2D: (viewport) => _canvasKey.currentState?.setViewport(
          viewport.xMin,
          viewport.yMin,
          viewport.xMax,
          viewport.yMax,
        ),
        setCamera3D: (camera) => _canvas3DKey.currentState?.setCamera(camera),
        setProjection3D: (projection) =>
            _canvas3DKey.currentState?.setProjectionType(projection),
        setScene3D: _setScene3D,
        setTool: _controllerSetActiveTool,
        setView: _controllerSetActiveView,
        setFormulas: _setFormulas,
        setParameters: _setParameters,
        setSceneRecords: _setSceneRecords,
        restore: _restoreSnapshot,
      );
      _syncController();
    }
  }

  @override
  void dispose() {
    _cancelOpenSaveValidation();
    _notifySaveRouteChanged();
    for (final dialog in _workspaceDialogs) {
      _removeWorkspaceDialog(dialog);
    }
    _workspaceDialogs.clear();
    _route?.unregisterPopEntry(this);
    _dirtyRecheck?.cancel();
    _noticeTimer?.cancel();
    _keyboardNotice.dispose();
    canPopNotifier.dispose();
    for (final f in _formulas) {
      f.controller.dispose();
      f.domainMinController.dispose();
      f.domainMaxController.dispose();
    }
    _loadingFocus.dispose();
    _formulaScroll.dispose();
    _analysisXController.dispose();
    _analysisViewportRevision.dispose();
    _worksheetPoints2D.dispose();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    widget.controller?.detach();
    super.dispose();
  }

  Future<void> _restoreMode() async {
    final preferences = await SharedPreferences.getInstance();
    if (mounted && !_modeTouched) {
      setState(
        () => _mathMode =
            preferences.getBool(
              widget.options.persistence.key(_modePreference),
            ) ??
            true,
      );
    }
  }

  void _storeLoadingText(_FormulaState formula) {
    if (formula.loadingText.isEmpty) return;
    final text = formula.loadingText;
    formula.loadingText = '';
    if (formula.controller.text.isEmpty) {
      _setFormulaExpression(_formulas.indexOf(formula), text);
    }
  }

  void _setMode(bool mathematical, _FormulaState formula) {
    if (!mathematical) {
      for (final row in _formulas) {
        _storeLoadingText(row);
      }
    }
    _activeFormula?.cancelPendingClipboardCommands();
    _focusRequest++;
    _focusAfterLoad = null;
    if (mathematical) {
      _editorActivation++;
    } else if (_activeFormula != formula &&
        _activeFormula?.webEditorActive == true) {
      if (_activeEditor case final previousEditor?) {
        unawaited(_dismissEditor(previousEditor));
      }
    }
    _modeTouched = true;
    _keyboardDismissalRequested = false;
    setState(() {
      _mathMode = mathematical;
      _changeActiveFormula(formula);
      _keyboardVisible =
          mathematical &&
          (widget.options.showKeyboard ||
              widget.options.keyboardBuilder != null);
    });
    if (mathematical) _ensureFormulaVisible(formula);
    if (widget.options.persistence.enabled) {
      unawaited(
        SharedPreferences.getInstance().then(
          (prefs) => prefs.setBool(
            widget.options.persistence.key(_modePreference),
            mathematical,
          ),
        ),
      );
    }
    widget.onMathematicalModeChanged?.call(mathematical);
  }

  void _openMathKeyboard(_FormulaState formula) {
    _setMode(true, formula);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      bool current() =>
          mounted &&
          _mathMode &&
          _activeFormula == formula &&
          _keyboardVisible &&
          _isWorkspaceRouteCurrent;
      if (current()) {
        unawaited(
          formula.editorKey.currentState?.focusInput(isCurrent: current),
        );
      }
    });
  }

  void _revertFormula(_FormulaState formula) {
    final index = _formulas.indexOf(formula);
    if (index >= 0) {
      _setFormulaExpression(index, formula.committedText(_currentView));
    }
  }

  void _cancelCurrentFormulaEdit() {
    final formula = _activeFormula;
    if (formula != null) _revertFormula(formula);
  }

  void _ensureFormulaVisible(_FormulaState formula) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final rowContext = formula.rowKey.currentContext;
      if (mounted && rowContext != null) {
        Scrollable.ensureVisible(
          rowContext,
          alignment: 0,
          duration: const Duration(milliseconds: 120),
        );
      }
    });
  }

  void _activateFormula(_FormulaState formula) {
    if (!_mathMode) return;
    _keyboardDismissalRequested = false;
    final activation = ++_editorActivation;
    final previous = _activeFormula;
    if (previous != null && previous != formula) {
      // Each retained WebView has its own document and focus. Queue blur
      // after any edit that can still focus the previous MathLive field.
      previous.webEditorActive = false;
      final editor = previous.editorKey.currentState;
      if (editor != null && !editor.inputPausedForOpen) {
        unawaited(editor.dismiss(isCurrent: () => _activeFormula != previous));
      }
    }
    final editor = formula.editorKey.currentState;
    if (editor?.supportsStructuredEditing == true &&
        !editor!.inputPausedForOpen) {
      formula.recordNativeActivation(editor, activation);
    }
    _modeTouched = true;
    final keyboardWasHidden = !_keyboardVisible;
    if (!keyboardWasHidden && _activeFormula == formula) return;
    setState(() {
      _changeActiveFormula(formula);
      _keyboardVisible =
          widget.options.showKeyboard || widget.options.keyboardBuilder != null;
    });
    if (keyboardWasHidden) {
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
    }
    _ensureFormulaVisible(formula);
  }

  void _changeActiveFormula(_FormulaState? formula) {
    final previous = _activeFormula;
    if (formula == previous) return;
    _clearFormulaError();
    _focusAfterLoad = null;
    previous?.cancelPendingClipboardCommands();
    _activeFormula = formula;
  }

  Future<bool> _flushEditors({
    bool Function()? isCurrent,
    _PausedNativeEditors? pausedEditors,
    Set<_FormulaState>? unreadRows,
    Iterable<_FormulaState>? rows,
    bool wasMathematical = false,
  }) async {
    final editorActivation = _editorActivation;
    final inactiveSnapshots = <_FormulaState, int>{};
    var synced = true;
    for (final formula in List<_FormulaState>.of(rows ?? _formulas)) {
      if (isCurrent?.call() == false) break;
      // Include accepted keys in snapshots even before the first import.
      _storeLoadingText(formula);
      final activation = formula.webActivationAwaitingFlush;
      final editor = formula.editorKey.currentState;
      final nativeEditor = editor?.supportsStructuredEditing == true;
      final nativeWasReady = editor?.hasLoadedNativeEditor == true;
      final bool? flushed;
      final bool sampled;
      if (pausedEditors != null && nativeEditor) {
        final draft = (editor!, editor.nativeGeneration, editor.revision);
        pausedEditors[editor] = (
          editor.nativeGeneration,
          nativeWasReady,
          editor.revision,
        );
        flushed = await editor.pauseInputForOpen(pausedEditors);
        if (isCurrent?.call() == false) return false;
        sampled = flushed != null;
        if (sampled) {
          formula.unreadNativeOpenDraft = null;
        } else if (nativeWasReady && (wasMathematical || _mathMode)) {
          formula.unreadNativeOpenDraft = draft;
        }
      } else {
        flushed = await editor?.flushSnapshot(
          reportFailure: unreadRows == null,
          canReadForOpen: unreadRows == null ? null : isCurrent,
        );
        if (isCurrent?.call() == false) return false;
        sampled = flushed == true;
        if (nativeEditor && sampled) formula.unreadNativeOpenDraft = null;
      }
      if (formula.hasUnreadNativeOpenDraft) {
        unreadRows?.add(formula);
        synced = false;
      }
      if (formula.webActivationAwaitingFlush == null) continue;
      if (!nativeEditor ||
          !sampled ||
          formula.webActivationAwaitingFlush != activation) {
        unreadRows?.add(formula);
        synced = false;
      } else if (flushed == true &&
          activation != null &&
          !formula.webEditorActive) {
        inactiveSnapshots[formula] = activation;
      }
    }
    if (isCurrent?.call() == false) return false;
    if (editorActivation == _editorActivation) {
      for (final MapEntry(key: formula, value: activation)
          in inactiveSnapshots.entries) {
        if (formula.webActivationAwaitingFlush == activation) {
          formula.webActivationAwaitingFlush = null;
        }
      }
    }
    return synced &&
        (unreadRows != null ||
            !_formulas.any((row) => row.hasPendingOpenInput));
  }

  bool _coversNativeEditors(_PausedNativeEditors pausedEditors) {
    for (final formula in _formulas) {
      final editor = formula.editorKey.currentState;
      if (editor?.supportsStructuredEditing == true &&
          pausedEditors[editor] !=
              (
                editor!.nativeGeneration,
                editor.hasLoadedNativeEditor,
                editor.revision,
              )) {
        return false;
      }
    }
    return true;
  }

  Future<({Set<_FormulaState> unread, Set<_FormulaState> failedReads})?>
  _flushEditorsForOpen(
    bool Function() isLive, {
    _PausedNativeEditors? pausedEditors,
    bool Function()? isVisible,
  }) async {
    bool workspaceIsVisible() => isVisible?.call() ?? _isWorkspaceRouteCurrent;
    while (isLive()) {
      await _waitForVisibleWorkspace(isLive, isVisible: workspaceIsVisible);
      if (!isLive()) return null;

      for (final formula in _formulas) {
        if (formula != _activeFormula) formula.cancelPendingClipboardCommands();
      }

      final activation = _editorActivation;
      final restore = _restoreRequest;
      final wasMathematical = _mathMode;
      final formulas = List<_FormulaState>.of(_formulas);
      bool isStable() =>
          workspaceIsVisible() &&
          _editorActivation == activation &&
          _restoreRequest == restore &&
          listEquals(formulas, _formulas);

      final unreadRows = <_FormulaState>{};
      await _flushEditors(isCurrent: isLive, unreadRows: unreadRows);
      if (!isLive()) return null;
      if (!isStable()) continue;

      final formula = _activeFormula;
      if (formula != null && formula.webEditorActive) {
        // A focused row can change after its snapshot while another row is
        // still being read. Blur it and take its final snapshot last.
        final editor = formula.editorKey.currentState;
        final blurred =
            editor?.supportsStructuredEditing == true &&
            await editor!.blurAndFlushForOpen(isLive);
        if (!isLive()) return null;
        if (!isStable()) continue;
        if (blurred) {
          formula.webEditorActive = false;
          formula.webActivationAwaitingFlush = null;
          unreadRows.remove(formula);
        } else {
          unreadRows.add(formula);
        }
      }
      if (pausedEditors != null) {
        // Close the gap between sampling MathLive and replacing the drawing.
        // Every live row stays paused until this Open releases its editors.
        unreadRows.clear();
        await _flushEditors(
          isCurrent: isLive,
          pausedEditors: pausedEditors,
          unreadRows: unreadRows,
          wasMathematical: wasMathematical,
        );
        if (!isLive()) return null;
        if (!isStable() || !_coversNativeEditors(pausedEditors)) continue;

        // A clipboard read can fail and settle while another row's snapshot
        // is pending. Refresh that evidence once, while input remains paused.
        final pendingInputRows = _formulas
            .where(
              (row) =>
                  row.editorKey.currentState?.hasPendingNativeInput == true,
            )
            .toList();
        if (pendingInputRows.isNotEmpty) {
          unreadRows.removeAll(pendingInputRows);
          await _flushEditors(
            isCurrent: isLive,
            pausedEditors: pausedEditors,
            unreadRows: unreadRows,
            rows: pendingInputRows,
            wasMathematical: wasMathematical,
          );
          if (!isLive()) return null;
          if (!isStable() || !_coversNativeEditors(pausedEditors)) continue;
        }
      }
      final failedReads = Set<_FormulaState>.of(unreadRows);
      unreadRows.addAll(_formulas.where((row) => row.hasPendingOpenInput));
      return (unread: unreadRows, failedReads: failedReads);
    }
    return null;
  }

  MathDrawingSnapshot _makeSnapshot({
    Map<_FormulaState, String> formulaDrafts = const {},
  }) {
    final formulas = [
      for (final formula in _formulas)
        _formulaEntryForSnapshot(formula, formulaDrafts[formula]),
    ];
    final viewport =
        _canvasKey.currentState?.viewport ??
        (
          _restoredSnapshot?.viewport2D.xMin ?? -10.0,
          _restoredSnapshot?.viewport2D.yMin ?? -10.0,
          _restoredSnapshot?.viewport2D.xMax ?? 10.0,
          _restoredSnapshot?.viewport2D.yMax ?? 10.0,
        );
    _canvas3DKey.currentState?.ensureDocumentIds();
    return MathDrawingSnapshot(
      formulas: formulas,
      parameters: _parameters,
      activeView: _currentView,
      activeTool: _current3DTool,
      polygonSides3D: _polygonSides,
      viewport2D: Viewport(
        xMin: viewport.$1,
        yMin: viewport.$2,
        xMax: viewport.$3,
        yMax: viewport.$4,
      ),
      camera3D:
          _canvas3DKey.currentState?.camera ??
          _restoredSnapshot?.camera3D ??
          const Camera3D(),
      projection3D:
          _canvas3DKey.currentState?.projectionType ??
          _restoredSnapshot?.projection3D ??
          ProjectionType.parallel,
      showAxes3D:
          _canvas3DKey.currentState?.showAxes ??
          _restoredSnapshot?.showAxes3D ??
          true,
      showPlane3D:
          _canvas3DKey.currentState?.showPlane ??
          _restoredSnapshot?.showPlane3D ??
          true,
      showGrid3D:
          _canvas3DKey.currentState?.showGrid ??
          _restoredSnapshot?.showGrid3D ??
          false,
      showLabels3D:
          _canvas3DKey.currentState?.showLabels ??
          _restoredSnapshot?.showLabels3D ??
          true,
      scene3D:
          _canvas3DKey.currentState?.objects ??
          _restoredSnapshot?.scene3D ??
          const [],
      pointAttachments3D:
          _canvas3DKey.currentState?.documentPointAttachments ??
          _restoredSnapshot?.pointAttachments3D ??
          const [],
      constructionDependencies3D:
          _canvas3DKey.currentState?.documentConstructionDependencies ??
          _restoredSnapshot?.constructionDependencies3D ??
          const [],
      showAxes2D:
          _canvasKey.currentState?.showAxes ??
          _restoredSnapshot?.showAxes2D ??
          true,
      showGrid2D:
          _canvasKey.currentState?.showGrid ??
          _restoredSnapshot?.showGrid2D ??
          true,
      showZeros2D:
          _canvasKey.currentState?.showZeros ??
          _restoredSnapshot?.showZeros2D ??
          false,
      showLocalAnalysis2D: _showLocalAnalysis,
      showExtrema2D:
          _canvasKey.currentState?.showExtrema ??
          _restoredSnapshot?.showExtrema2D ??
          false,
      sceneRecords: _restoredSnapshot?.sceneRecords ?? const [],
      worksheets: _worksheets,
    );
  }

  double _drawingViewportCenterY(MathDrawingSnapshot snapshot) {
    final viewport = snapshot.viewport2D;
    return _canvasKey.currentState?.viewportCenterY ??
        viewport.yMin + (viewport.yMax - viewport.yMin) / 2;
  }

  String? _drawingFingerprint(MathDrawingSnapshot snapshot, double centerY) {
    try {
      final document = MathDrawingDocument(
        name: '__untitled__',
        drawing: snapshot,
      );
      final content = document.toJson()['drawing'] as Map<String, dynamic>;
      // Only the center and horizontal bounds persist through layout changes.
      content['viewport2D'] = {
        'xMin': snapshot.viewport2D.xMin,
        'xMax': snapshot.viewport2D.xMax,
        'centerY': centerY,
      };
      return jsonEncode(content);
    } on FormatException {
      return null;
    } on JsonUnsupportedObjectError {
      return null;
    }
  }

  String? _currentDrawingFingerprint({
    Map<_FormulaState, String> formulaDrafts = const {},
  }) {
    final snapshot = _makeSnapshot(formulaDrafts: formulaDrafts);
    return _drawingFingerprint(snapshot, _drawingViewportCenterY(snapshot));
  }

  FormulaEntry _formulaEntryForSnapshot(
    _FormulaState formula, [
    String? draft,
  ]) {
    final source = draft ?? formula.controller.text;
    final parsed = MathExpression.fromInput(source);
    final parameterNames = {
      ...parsed.parameters,
      ..._domainParameterNames(
        formula.domainStartExpression,
        formula.domainEndExpression,
      ),
    };
    return FormulaEntry(
      id: formula.id,
      rawExpression: source,
      parsed: parsed,
      color: formula.color,
      autoColor: formula.autoColor,
      visible: formula.visible,
      hiddenPlot3D: formula.hiddenPlot3D,
      domainStartExpression: formula.domainStartExpression,
      domainEndExpression: formula.domainEndExpression,
      includeDomainStart: formula.includeDomainStart,
      includeDomainEnd: formula.includeDomainEnd,
      domainMin: _resolveDomainEndpoint(formula.domainMinController.text),
      domainMax: _resolveDomainEndpoint(formula.domainMaxController.text),
      domainMinExpression: formula.domainMinController.text,
      domainMaxExpression: formula.domainMaxController.text,
      includeDomainMin: formula.includeDomainMin,
      includeDomainMax: formula.includeDomainMax,
      identity: formula.identity,
      parameterValues: {
        for (final name in parameterNames)
          if (_parameters.containsKey(name)) name: _parameters[name]!.value,
      },
    );
  }

  Set<String> _domainParameterNames(String? start, String? end) => {
    for (final source in [start, end])
      if (source != null && source.trim().isNotEmpty)
        ...MathExpression.fromInput(source).parameters
            .where((name) => name != 'x' && name != 'y'),
  };

  void _setSceneRecords(List<MathSceneRecord> records) {
    final previousRecordIds = _localSceneHistory.records
        .map((record) => record.id)
        .toSet();
    final hasNewRecord = records.any(
      (record) => !previousRecordIds.contains(record.id),
    );
    final sliderNames = {
      ..._sceneSliderParameterNames,
      for (final record in records)
        if (_sceneSliderParameterName(record) case final name?) name,
    };
    final oldSliderValues = {
      for (final name in sliderNames) name: _parameters[name]?.value,
    };
    _localSceneHistory = MathSceneHistory(records);
    _reconcileSceneSliderParameters(records: records);
    _restoredSnapshot = _makeSnapshot().withSceneRecords(records);
    if (hasNewRecord) {
      if (_currentView == ViewMode.mode2D && _panelFor2D == null) {
        _panelFor2D = _WorkspacePanel.formula;
      } else if (_currentView == ViewMode.mode3D && _panelFor3D == null) {
        _panelFor3D = _WorkspacePanel.formula;
      }
    }
    final sliderChanged = oldSliderValues.entries.any(
      (entry) => entry.value != _parameters[entry.key]?.value,
    );
    if (sliderChanged) {
      _refreshParameterCurves();
      _refreshParameterPlots3D();
    }
    _syncController();
    if (mounted) setState(() {});
  }

  void _syncController({_FormulaState? draftRow}) {
    if (_recordingRestoreBaseline) return;
    _refreshLinkedWorksheetPoints();
    _refreshTitle();
    _drawingRevision++;
    if (draftRow != null) draftRow.draftUpdates++;
    final controller = widget.controller;
    if (controller != null) controller.publish(_makeSnapshot());
    // A replacement source can invalidate pending edits for the old draft.
    _recheckOpenAfterInputSettles?.call();
  }

  void _setActiveTool(
    ConstructionTool tool, {
    bool collapseToolsPanel = false,
  }) {
    if (tool == ConstructionTool.showHideObject &&
        _current3DTool != ConstructionTool.showHideObject) {
      _toolBeforeObjectToggle = _current3DTool;
    } else if (tool != ConstructionTool.showHideObject) {
      _toolBeforeObjectToggle = null;
    }
    setState(() {
      if (collapseToolsPanel) _panelFor3D = null;
      if (_current3DTool != tool) _drawingRevision++;
      _current3DTool = tool;
      _toolInstruction = '';
    });
    _syncController();
    _canvas3DKey.currentState?.setTool(tool);
    widget.controller?.onToolChanged?.call(tool);
  }

  void _controllerSetActiveTool(ConstructionTool tool) {
    _setActiveTool(tool);
    if (tool != ConstructionTool.move && widget.options.show3DTools) {
      setState(() => _panelFor3D = _WorkspacePanel.tools);
    }
  }

  String _resolveToolInstruction(String source) {
    final labels = widget.options.presentation.labels;
    final resolved = labels.resolve(source);
    final validationMessage =
        _canvas3DKey.currentState?.constructionState?.validationMessage;
    final remainsChinese =
        resolved == source && RegExp(r'[\u4e00-\u9fff]').hasMatch(source);
    if (!labels.fallbackToEnglish || !remainsChinese) return resolved;
    if (validationMessage != null) {
      final englishValidationMessage = ConstructionWorkflow.englishInstruction(
        validationMessage,
      );
      return englishValidationMessage == validationMessage
          ? 'The selected input was not accepted. Follow the current step and try another selection.'
          : englishValidationMessage;
    }
    final workflowInstruction = ConstructionWorkflow.englishInstruction(source);
    return workflowInstruction == source
        ? 'Continue with the current tool action.'
        : workflowInstruction;
  }

  String? _currentToolInstruction() {
    final canvas = _canvas3DKey.currentState;
    final constructionInstruction = canvas?.constructionInstruction;
    if (constructionInstruction != null) return constructionInstruction;
    final source = canvas?.constructionInstructionSource ?? _toolInstruction;
    return source.isEmpty ? null : _resolveToolInstruction(source);
  }

  void _controllerSetActiveView(ViewMode view) {
    if (_tabController.index != (view == ViewMode.mode2D ? 0 : 1)) {
      _tabController.animateTo(view == ViewMode.mode2D ? 0 : 1);
    }
  }

  void _setScene3D(List<Object3D> objects) {
    _canvas3DKey.currentState?.setObjects(objects);
    _publish3DChange();
  }

  void _handle3DObjectVisibilityToggled() {
    if (_current3DTool != ConstructionTool.showHideObject) return;
    // A restored object-action mode has no transient tool to resume.
    final previous = _toolBeforeObjectToggle ?? ConstructionTool.move;
    _toolBeforeObjectToggle = null;
    _setActiveTool(previous);
  }

  void _publish3DChange() {
    if (_recordingRestoreBaseline) return;
    _refreshTitle();
    _drawingRevision++;
    final controller = widget.controller;
    if (controller == null) return;
    final previousScene = _lastReportedScene;
    final previousSnapshot = controller.snapshot;
    final snapshot = _makeSnapshot();
    // Snapshot capture may assign stable document IDs and replace scene
    // objects with immutable copies. Compare the post-capture scene so that
    // this bookkeeping does not report one edit twice.
    final currentScene =
        _canvas3DKey.currentState?.objects ?? const <Object3D>[];
    controller.publish(snapshot);
    final camera = snapshot.camera3D;
    final sceneChanged =
        previousScene.length != currentScene.length ||
        List.generate(
          previousScene.length,
          (index) => index,
        ).any((index) => !identical(previousScene[index], currentScene[index]));
    _lastReportedScene = List.of(currentScene);
    if (sceneChanged) controller.onSceneChanged?.call(snapshot.scene3D);
    final cameraChanged =
        previousSnapshot != null &&
        (previousSnapshot.camera3D.target != camera.target ||
            previousSnapshot.camera3D.distance != camera.distance ||
            previousSnapshot.camera3D.theta != camera.theta ||
            previousSnapshot.camera3D.phi != camera.phi ||
            previousSnapshot.projection3D != snapshot.projection3D);
    if (cameraChanged) controller.onViewportChanged?.call(snapshot);
  }

  void _setFormulas(List<FormulaEntry> formulas) {
    _draggingParameter = null;
    setState(() {
      final removingExistingRows =
          formulas.isNotEmpty &&
          formulas.length < _formulas.length &&
          formulas.map((entry) => entry.id).toSet().length == formulas.length &&
          formulas.every(
            (entry) => _formulas.any(
              (existing) =>
                  existing.id == entry.id &&
                  existing.controller.text == entry.rawExpression &&
                  existing.color == entry.color &&
                  existing.autoColor == entry.autoColor &&
                  existing.visible == entry.visible &&
                  identical(existing.hiddenPlot3D, entry.hiddenPlot3D) &&
                  existing.domainStartExpression ==
                      (entry.domainStartExpression ?? '') &&
                  existing.domainEndExpression ==
                      (entry.domainEndExpression ?? '') &&
                  existing.includeDomainStart == entry.includeDomainStart &&
                  existing.includeDomainEnd == entry.includeDomainEnd,
            ),
          );
      if (!removingExistingRows) _autoColorCycleStarted = false;
      for (final formula in _formulas) {
        formula.controller.dispose();
        formula.domainMinController.dispose();
        formula.domainMaxController.dispose();
      }
      _invalidatePlots();
      _formulas
        ..clear()
        ..addAll([for (final entry in formulas) _formulaStateFromEntry(entry)]);
      _changeActiveFormula(null);
      _keyboardVisible = false;
      if (_formulas.isEmpty) {
        _formulas.add(
          _FormulaState(
            controller: TextEditingController(),
            color: formulaPalette[0],
          ),
        );
      }
    });
    _syncController();
  }

  void _setParameters(Map<String, MathParameter> parameters) {
    _draggingParameter = null;
    final wasInvalid = _hasInvalidDomainOrder();
    setState(() {
      _drawingRevision++;
      _parameters
        ..clear()
        ..addAll(parameters);
      _activeParameterNames = {
        ..._sceneSliderParameterNames,
        ...parameters.keys,
        ..._current3DParameterNames(),
        for (final entry in _plottedFormulas) ...{
          ...entry.parsed!.parameters.where(
            (name) => name != 'x' && name != 'y',
          ),
          ..._domainParameterNames(
            entry.domainStartExpression,
            entry.domainEndExpression,
          ),
        },
      };
      for (final name in _activeParameterNames) {
        _parameters.putIfAbsent(name, MathParameter.new);
      }
    });
    _persistSceneSliderParameters();
    _refreshParameterCurves();
    _refreshParameterPlots3D();
    if (!wasInvalid && _hasInvalidDomainOrder()) {
      _showError('参数变化后，定义域端点或范围无效。');
    }
    _syncController();
  }

  String? _sceneSliderParameterName(MathSceneRecord record) {
    if (record.kind != 'slider') return null;
    final parameter = record.payload['parameter'];
    if (parameter is String && parameter.trim().isNotEmpty) {
      return parameter.trim();
    }
    final legacyLabel = record.label;
    return legacyLabel?.trim().isNotEmpty == true ? legacyLabel!.trim() : null;
  }

  void _persistSceneSliderParameters() {
    final records =
        widget.controller?.sceneRecords ?? _localSceneHistory.records;
    final updates = [
      for (final record in records)
        if (_sceneSliderParameterName(record) case final name?
            when _parameters.containsKey(name) &&
                _mathParameterForSceneSlider(record) != null)
          record.copyWith(
            parameters: {
              ...record.parameters,
              'value': _parameters[name]!.value,
              'min': _parameters[name]!.min,
              'max': _parameters[name]!.max,
              'step': _parameters[name]!.step,
            },
          ),
    ];
    if (updates.isEmpty) return;
    final controller = widget.controller;
    if (controller != null) {
      controller.setSceneRecords(updates);
    } else {
      _localSceneHistory.putAll(updates);
      _restoredSnapshot = _makeSnapshot().withSceneRecords(
        _localSceneHistory.records,
      );
    }
  }

  void _restoreSnapshot(
    MathDrawingSnapshot snapshot, {
    bool markSaved = false,
  }) {
    _toolBeforeObjectToggle = null;
    final request = ++_restoreRequest;
    if (_recordingRestoreBaseline) {
      // A superseded restore cannot establish the current drawing as saved.
      _savedDrawingFingerprint = null;
      _deferredRestoreCallbacks.clear();
      _deferredRestoreViewportChange = false;
    }
    _recordingRestoreBaseline = markSaved;
    _restorePending = true;
    _restoredSnapshot = snapshot;
    _displacedAttachments.clear();
    _displacedDependencies.clear();
    _previewSelection.clear();
    _previewBase.clear();
    _dataUndo.clear();
    _dataRedo.clear();
    _localSceneHistory = MathSceneHistory(snapshot.sceneRecords);
    _worksheets
      ..clear()
      ..addAll(snapshot.worksheets);
    for (final sheet in _worksheets.values) {
      // A deleted source must not be revived by a newly allocated row.
      final ids = sheet.analysisOptions['formulaColumnIds'];
      if (ids is Map)
        _FormulaState._knownIds.addAll(ids.values.whereType<String>());
    }
    for (final history in _worksheetHistory.values) {
      history.clear();
    }
    _worksheetPoints2D.value = _worksheetGraphPoints(
      snapshot.worksheets['2d'],
      mode: '2d',
    );
    _showLocalAnalysis = snapshot.showLocalAnalysis2D;
    final restoredView = switch (snapshot.activeView) {
      ViewMode.mode2D when widget.options.show2D => ViewMode.mode2D,
      ViewMode.mode3D when widget.options.show3D => ViewMode.mode3D,
      _ => widget.options.initialView,
    };
    _needsRestore3DReplot = restoredView == ViewMode.mode2D;
    setState(() {
      _autoColorCycleStarted = false;
      for (final formula in _formulas) {
        formula.controller.dispose();
        formula.domainMinController.dispose();
        formula.domainMaxController.dispose();
      }
      _invalidatePlots();
      _formulas
        ..clear()
        ..addAll([
          for (final entry in snapshot.formulas)
            _formulaStateFromEntry(entry)
              ..committedText2D = restoredView == ViewMode.mode2D
                  ? entry.rawExpression.trim()
                  : ''
              ..committedText3D = restoredView == ViewMode.mode3D
                  ? entry.rawExpression.trim()
                  : ''
              // The saved scene is authoritative for a visible blank row.
              // Older files may still carry a removed surface in this cache.
              ..hiddenPlot3D =
                  entry.visible && entry.rawExpression.trim().isEmpty
                  ? null
                  : entry.hiddenPlot3D,
        ]);
      _changeActiveFormula(null);
      _keyboardVisible = false;
      if (_formulas.isEmpty) {
        _formulas.add(
          _FormulaState(
            controller: TextEditingController(),
            color: formulaPalette[0],
          ),
        );
      }
      _parameters
        ..clear()
        ..addAll(snapshot.parameters);
      _currentView = restoredView;
      _current3DTool = snapshot.activeTool;
      final restoredMode = restoredView == ViewMode.mode2D ? '2D' : '3D';
      final hasAlgebraRows =
          snapshot.sceneRecords.any(
            (record) => _sceneRecordMode(record) == restoredMode,
          ) ||
          (restoredView == ViewMode.mode3D &&
              snapshot.scene3D.any((object) => object.formulaRowId == null));
      if (hasAlgebraRows) {
        if (restoredView == ViewMode.mode2D && _panelFor2D == null) {
          _panelFor2D = _WorkspacePanel.formula;
        } else if (restoredView == ViewMode.mode3D && _panelFor3D == null) {
          _panelFor3D = _WorkspacePanel.formula;
        }
      }
      if (restoredView == ViewMode.mode3D &&
          snapshot.activeTool != ConstructionTool.move &&
          (widget.options.show3DTools ||
              widget.options.threeDToolsBuilder != null)) {
        _panelFor3D = _WorkspacePanel.tools;
      }
      _polygonSides = snapshot.polygonSides3D;
      _activeParameterNames = _parameters.keys.toSet();
    });
    _reconcileSceneSliderParameters(records: snapshot.sceneRecords);
    final restoredRevision = _drawingRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request != _restoreRequest) return;
      final finishBaseline = markSaved
          ? () => _recordRestoreBaseline(
              unchanged: _drawingRevision == restoredRevision,
            )
          : null;
      _restorePending = false;
      _canvasKey.currentState?.setViewport(
        snapshot.viewport2D.xMin,
        snapshot.viewport2D.yMin,
        snapshot.viewport2D.xMax,
        snapshot.viewport2D.yMax,
      );
      _canvas3DKey.currentState?.setCamera(snapshot.camera3D);
      _canvas3DKey.currentState?.setProjectionType(snapshot.projection3D);
      _canvas3DKey.currentState?.setDisplaySettings(
        showAxes: snapshot.showAxes3D,
        showPlane: snapshot.showPlane3D,
        showGrid: snapshot.showGrid3D,
        showLabels: snapshot.showLabels3D,
      );
      _canvasKey.currentState?.setDisplaySettings(
        showAxes: snapshot.showAxes2D,
        showGrid: snapshot.showGrid2D,
        showZeros: snapshot.showZeros2D,
        showExtrema: snapshot.showExtrema2D,
      );
      _canvas3DKey.currentState?.setObjects(snapshot.scene3D);
      _refreshWorksheetPoints3D();
      _restoreWorksheetRelationships(snapshot);
      _canvas3DKey.currentState?.setTool(snapshot.activeTool);
      _publish3DChange();
      _tabController.animateTo(restoredView == ViewMode.mode2D ? 0 : 1);
      _plottedFormulas = [];
      unawaited(_canvasKey.currentState?.setFormulas([]) ?? Future.value());
      if (restoredView == ViewMode.mode2D) {
        // The restored source is already in the Dart controllers. Normalize
        // the drawing before the saved fingerprint is captured this frame.
        _plotCurrentView(explicitPlot: false, beforePublish: finishBaseline);
      } else {
        // Rebuild formula geometry from its source in the saved view. Parsing
        // a valid 3D parametric formula as a 2D expression can fail, so only
        // formulas valid in 2D are also plotted on the offstage canvas.
        _plotAll2D(skipInvalid: true);
        _plotAll3D(skipInvalid: true, preserveInvalidSavedObjects: true);
        finishBaseline?.call();
        _syncController();
      }
    });
    _syncController();
  }

  void _recordRestoreBaseline({required bool unchanged}) {
    _savedDrawingFingerprint = unchanged ? _currentDrawingFingerprint() : null;
    _recordingRestoreBaseline = false;
    final callbacks = List<VoidCallback>.of(_deferredRestoreCallbacks);
    _deferredRestoreCallbacks.clear();
    _publish3DChange();
    for (final callback in callbacks) {
      callback();
    }
    if (_deferredRestoreViewportChange) {
      _deferredRestoreViewportChange = false;
      _report2DViewportChange();
    }
  }

  void _notifyHost(VoidCallback callback) {
    if (_recordingRestoreBaseline) {
      _deferredRestoreCallbacks.add(callback);
    } else {
      callback();
    }
  }

  void _report2DViewportChange() {
    if (_recordingRestoreBaseline) {
      _deferredRestoreViewportChange = true;
      return;
    }
    _syncController();
    if (_worksheetPoints2D.value.isNotEmpty) {
      _worksheetPoints2D.value = List.of(_worksheetPoints2D.value);
    }
    if (mounted && _showLocalAnalysis) _analysisViewportRevision.value++;
    widget.controller?.onViewportChanged?.call(_makeSnapshot());
  }

  Future<T?> _showWorkspaceDialog<T>({required WidgetBuilder builder}) async {
    ModalRoute<T>? dialog;
    try {
      return await showDialog<T>(
        context: context,
        builder: (dialogContext) {
          final route = ModalRoute.of<T>(dialogContext);
          if (!mounted) {
            if (route != null) _removeWorkspaceDialog(route);
            return const SizedBox.shrink();
          }
          if (route != null) {
            dialog = route;
            _workspaceDialogs.add(route);
          }
          return builder(dialogContext);
        },
      );
    } finally {
      _workspaceDialogs.remove(dialog);
      _notifySaveRouteChanged();
    }
  }

  void _removeWorkspaceDialog(ModalRoute<Object?> dialog) {
    // The navigator can still be updating its history during disposal.
    scheduleMicrotask(() {
      final navigator = dialog.navigator;
      if (navigator != null && navigator.mounted && dialog.isActive) {
        navigator.removeRoute(dialog);
      }
    });
  }

  Widget _drawingDecisionDialog(
    BuildContext context, {
    required Widget title,
    required Widget content,
    required List<Widget> actions,
  }) {
    final view = MediaQuery.of(context);
    final height = view.size.height - view.viewInsets.vertical;
    return AlertDialog(
      scrollable: true,
      insetPadding: EdgeInsets.symmetric(
        horizontal: 40,
        vertical: height < 320 ? 8 : 24,
      ),
      title: title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          content,
          OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            children: actions,
          ),
        ],
      ),
    );
  }

  Future<String?> _askDocumentName({required bool saveAs}) async {
    final resolve = widget.options.presentation.labels.resolve;
    var value = '';
    var validationMessage = '';
    void submit(BuildContext context, StateSetter setDialogState) {
      final name = value.trim();
      if (name.isEmpty) {
        setDialogState(() => validationMessage = resolve('请输入绘图名称后继续。'));
        return;
      }
      Navigator.pop(context, name);
    }

    return _showWorkspaceDialog<String>(
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => _drawingDecisionDialog(
          context,
          title: Text(resolve(saveAs ? '另存为' : '保存绘图')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                autofocus: true,
                onSubmitted: (_) => submit(context, setDialogState),
                onChanged: (text) {
                  value = text;
                  if (validationMessage.isNotEmpty && text.trim().isNotEmpty) {
                    setDialogState(() => validationMessage = '');
                  }
                },
                decoration: InputDecoration(
                  labelText: resolve('名称'),
                  hintText: _currentDocument?.name,
                ),
              ),
              if (validationMessage.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  validationMessage,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(resolve('取消')),
            ),
            TextButton(
              onPressed: () => submit(context, setDialogState),
              child: Text(resolve('继续')),
            ),
          ],
        ),
      ),
    );
  }

  Future<String?> _saveDrawing({int? openRequest, bool saveAs = false}) async {
    if (_pendingDrawingSave case final pending?) {
      if (openRequest == null) return pending;
      final generation = _drawingDocumentGeneration;
      final leaving = _handlingBack;
      final saved = await pending;
      if (saved != null ||
          generation != _drawingDocumentGeneration ||
          !_isCurrentDrawingRequest(openRequest, leaving: leaving)) {
        return saved;
      }
      // The current request chose Save independently of the earlier write.
      // A superseded request may no longer be allowed to offer overwrite.
      return _saveDrawing(openRequest: openRequest);
    }
    final save = _writeDrawing(openRequest: openRequest, saveAs: saveAs);
    setState(() {
      _pendingDrawingSave = save;
    });
    try {
      return await save;
    } finally {
      _writesByName.removeWhere((_, write) => identical(write, save));
      if (mounted && identical(_pendingDrawingSave, save)) {
        _pendingSaveName = null;
        setState(() => _pendingDrawingSave = null);
      }
    }
  }

  void _notifySaveRouteChanged() {
    _saveRouteChanged?.complete();
    _saveRouteChanged = null;
  }

  Future<void> _waitForVisibleWorkspace(
    bool Function() canWait, {
    bool Function()? isVisible,
  }) async {
    // A drawing list or host dialog can cover this route while storage
    // finishes. Present the result once the drawing is visible again.
    while (canWait() && !(isVisible?.call() ?? _isWorkspaceRouteCurrent)) {
      final changed = _saveRouteChanged ??= Completer<void>();
      // A host dialog may close without notifying this workspace, including
      // when it is pushed and dismissed before the next layout.
      final retry = Timer(
        const Duration(milliseconds: 100),
        _notifySaveRouteChanged,
      );
      await changed.future;
      retry.cancel();
    }
  }

  Future<String?> _writeDrawing({
    int? openRequest,
    required bool saveAs,
  }) async {
    final generation = _drawingDocumentGeneration;
    bool isCurrentDocument() =>
        mounted && generation == _drawingDocumentGeneration;
    bool isCurrentSave() =>
        isCurrentDocument() &&
        (openRequest == null || openRequest == _drawingOpenRequest);
    bool canContinue() => isCurrentSave() && _isWorkspaceRouteCurrent;

    final savingForOpen = openRequest != null && !_handlingBack;
    final pausedEditors = savingForOpen ? _activeOpenPauses : null;
    Future<Set<_FormulaState>?> readForSave() async {
      final canceled = Completer<void>();
      _openSaveValidation = canceled;
      try {
        return await Future.any([
          _flushEditorsForOpen(
            () => isCurrentSave() && !canceled.isCompleted,
            pausedEditors: pausedEditors,
          ).then((result) => result?.unread),
          canceled.future.then((_) => null),
        ]);
      } finally {
        if (identical(_openSaveValidation, canceled))
          _openSaveValidation = null;
      }
    }

    final synced = savingForOpen
        ? (await readForSave())?.isEmpty
        : await _flushEditors();
    await _waitForVisibleWorkspace(isCurrentSave);
    if (!canContinue() || synced == null) return null;
    if (!synced && (savingForOpen || _hasUnflushedWebInput)) {
      _showError('无法读取公式编辑器中的更改，请重试。');
      return null;
    }
    final current = _currentDocument;
    final inPlace = !saveAs && current != null;
    final name = inPlace
        ? current.name
        : await _askDocumentName(saveAs: saveAs);
    if (!canContinue() || name == null || name.isEmpty) return null;
    if (savingForOpen && !inPlace) {
      final unreadAfterNaming = await readForSave();
      if (!canContinue() || unreadAfterNaming == null) return null;
      if (unreadAfterNaming.isNotEmpty) {
        _showError('无法读取公式编辑器中的更改，请重试。');
        return null;
      }
    }
    final document = MathDrawingDocument(
      name: name,
      drawing: _makeSnapshot(),
      extensions: current?.extensions ?? _detachedExtensions,
    );
    final savedFingerprint = _drawingFingerprint(
      document.drawing,
      _drawingViewportCenterY(document.drawing),
    );
    if (savedFingerprint == null) {
      _showError('绘图数据无效，无法保存。');
      return null;
    }
    if (inPlace && savedFingerprint == _savedDrawingFingerprint) {
      return savedFingerprint;
    }
    // Opening another file frees the toolbar, but cannot cancel an
    // already-started write. Serialize subsequent access to its destination.
    if (_writesByName[name] case final previous?) {
      await previous;
      await _waitForVisibleWorkspace(isCurrentSave);
      if (!canContinue()) return null;
    }
    _pendingSaveName = name;
    _writesByName[name] = _pendingDrawingSave!;
    try {
      if (inPlace) {
        if (!await widget.documentStorage.saveIfCurrent(document, current)) {
          await _waitForVisibleWorkspace(isCurrentSave);
          if (canContinue()) _showError('原绘图已被移除或更改，请另存为。');
          return null;
        }
      } else {
        await widget.documentStorage.save(document);
      }
    } on DuplicateDrawingException {
      await _waitForVisibleWorkspace(isCurrentSave);
      if (!canContinue()) return null;
      final resolve = widget.options.presentation.labels.resolve;
      final overwrite = await _showWorkspaceDialog<bool>(
        builder: (context) => _drawingDecisionDialog(
          context,
          title: Text(resolve('同名绘图已存在')),
          content: Text(resolve('要覆盖“{name}”吗？').replaceAll('{name}', name)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(resolve('取消')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(resolve('覆盖')),
            ),
          ],
        ),
      );
      if (!canContinue() || overwrite != true) return null;
      try {
        await widget.documentStorage.save(document, overwrite: true);
      } catch (error) {
        await _waitForVisibleWorkspace(isCurrentSave);
        if (canContinue()) _showStorageError('无法保存绘图。', error);
        return null;
      }
    } catch (error) {
      await _waitForVisibleWorkspace(isCurrentSave);
      if (canContinue()) _showStorageError('无法保存绘图。', error);
      return null;
    }
    // A write that already started can finish even if another drawing opens.
    if (!isCurrentDocument()) return null;
    setState(() => _currentDocument = document);
    _savedDrawingFingerprint = savedFingerprint;
    _recordSaveDuringOpen?.call(document);
    return savedFingerprint;
  }

  bool _cancelOpenSaveValidation() {
    final validation = _openSaveValidation;
    if (validation == null) return false;
    _openSaveValidation = null;
    validation.complete();
    return true;
  }

  int _beginDrawingRequest() {
    _cancelOpenSaveValidation();
    return ++_drawingOpenRequest;
  }

  bool _isLiveDrawingRequest(int request, {bool leaving = false}) =>
      mounted && request == _drawingOpenRequest && leaving == _handlingBack;

  bool _isCurrentDrawingRequest(int request, {bool leaving = false}) =>
      _isLiveDrawingRequest(request, leaving: leaving) &&
      _isWorkspaceRouteCurrent;

  bool get _isWorkspaceRouteCurrent {
    // A dialog on a parent navigator can cover a nested workspace even
    // while the drawing remains the nested navigator's current route.
    var route = _route;
    while (route != null) {
      if (!route.isCurrent) return false;
      final navigator = route.navigator;
      route = navigator == null ? null : ModalRoute.of(navigator.context);
    }
    return true;
  }

  ({String? fingerprint, int coveredUpdates}) _discardedDraftFingerprint(
    Map<_FormulaState, _DiscardedFormulaDraft> drafts,
  ) {
    final sources = <_FormulaState, String>{};
    var coveredUpdates = 0;
    for (final MapEntry(key: formula, value: draft) in drafts.entries) {
      if (formula.draftIdentity == draft.identity) {
        sources[formula] = draft.source;
        coveredUpdates += formula.draftUpdates - draft.updates;
      }
    }
    return (
      fingerprint: _currentDrawingFingerprint(formulaDrafts: sources),
      coveredUpdates: coveredUpdates,
    );
  }

  Future<bool> _confirmUnsavedChanges(
    int request, {
    int? backActivation,
    String? baselineFingerprint,
    int? baselineRevision,
    Future<bool> Function()? loadAfterUnreadDiscard,
    _PausedNativeEditors? pausedEditors,
    Map<_FormulaState, _DiscardedFormulaDraft>? approvedUnreadDrafts,
    ValueChanged<_DrawingOpenApproval>? onApproved,
  }) async {
    final leaving = backActivation != null;
    bool isCurrent() =>
        _isCurrentDrawingRequest(request, leaving: leaving) &&
        (!leaving ||
            (!_keyboardVisible && backActivation == _editorActivation));

    // When the workspace is uncovered, a failed pause may have left a
    // native row editable. Only reuse approval for a confirmed pause.
    approvedUnreadDrafts?.removeWhere(
      (formula, _) => !formula.hasConfirmedOpenPause,
    );

    bool approve() {
      if (onApproved != null) {
        final approved = _discardedDraftFingerprint(
          approvedUnreadDrafts ?? const {},
        );
        onApproved((
          fingerprint: approved.fingerprint,
          revision: _drawingRevision - approved.coveredUpdates,
        ));
      }
      return true;
    }

    final approvedAtStart = {
      for (final MapEntry(key: formula, value: draft)
          in (approvedUnreadDrafts ??
                  const <_FormulaState, _DiscardedFormulaDraft>{})
              .entries)
        if (formula.draftIdentity == draft.identity)
          formula: (
            identity: draft.identity,
            source: draft.source,
            updates: baselineRevision == null
                ? formula.draftUpdates
                : draft.updates,
          ),
    };
    final initialRevision = baselineRevision ?? _drawingRevision;
    final initialRestore = _restoreRequest;
    final Set<_FormulaState> unreadRows;
    final Set<_FormulaState> failedReads;
    final bool hasUnreadEdits;
    if (leaving) {
      var blurred = true;
      final formula = _activeFormula;
      if (formula != null && formula.webEditorActive) {
        blurred = await formula.editorKey.currentState?.blurAndFlush() == true;
        if (!isCurrent()) return false;
        if (blurred) formula.webEditorActive = false;
      }
      final synced = await _flushEditors();
      if (!isCurrent()) return false;
      unreadRows = {};
      failedReads = {};
      hasUnreadEdits = !blurred || (!synced && _hasUnflushedWebInput);
    } else {
      final result = await _flushEditorsForOpen(
        () => _isLiveDrawingRequest(request),
        pausedEditors: pausedEditors,
      );
      if (!isCurrent() || result == null) return false;
      unreadRows = result.unread;
      failedReads = result.failedReads;
      hasUnreadEdits = unreadRows.isNotEmpty;
    }
    if (approvedAtStart.isNotEmpty &&
        unreadRows.every(
          (formula) =>
              approvedAtStart[formula]?.identity == formula.draftIdentity,
        )) {
      final current = _discardedDraftFingerprint(approvedAtStart);
      if (initialRestore == _restoreRequest &&
          (baselineFingerprint == null
              ? initialRevision == _drawingRevision - current.coveredUpdates
              : baselineFingerprint == current.fingerprint)) {
        return approve();
      }
    }
    final currentFingerprint = _currentDrawingFingerprint();
    final canSave = currentFingerprint != null && !hasUnreadEdits;
    // A revert to the old disk contents is still an edit if a pending
    // overwrite is about to replace those contents.
    if (canSave &&
        currentFingerprint == _savedDrawingFingerprint &&
        _pendingSaveName != null &&
        _pendingSaveName == _currentDocument?.name) {
      if (await _pendingDrawingSave == null || !isCurrent()) return false;
      return _confirmUnsavedChanges(
        request,
        backActivation: backActivation,
        loadAfterUnreadDiscard: loadAfterUnreadDiscard,
        pausedEditors: pausedEditors,
        approvedUnreadDrafts: approvedUnreadDrafts,
        onApproved: onApproved,
      );
    }
    if (canSave &&
        (currentFingerprint == baselineFingerprint ||
            currentFingerprint == _savedDrawingFingerprint)) {
      return approve();
    }
    final decisionRevision = _drawingRevision;
    final decisionRestore = _restoreRequest;
    var validatedActivation = _editorActivation;
    final unreadDrafts = {
      for (final formula in unreadRows) formula: formula.draftForOpen,
    };
    var loading = false;
    final watchUnreadInput = !leaving && hasUnreadEdits;
    Set<_FormulaState>? unreadAfterLoad;
    ModalRoute<_UnsavedDecision>? confirmationRoute;
    var recheckQueued = false;
    Future<void> recheckWhenPendingInputSettles() async {
      final dialog = confirmationRoute;
      if (!watchUnreadInput ||
          loading ||
          recheckQueued ||
          dialog == null ||
          unreadRows.any(
            (row) =>
                _formulas.contains(row) &&
                (row.hasPendingOpenInput ||
                    (failedReads.contains(row) &&
                        unreadDrafts[row]?.identity == row.draftIdentity &&
                        row.editorKey.currentState?.hasSettledOpenDraft !=
                            true)),
          )) {
        return;
      }
      recheckQueued = true;
      bool isLive() => dialog.isActive && _isLiveDrawingRequest(request);
      await _waitForVisibleWorkspace(isLive, isVisible: () => dialog.isCurrent);
      if (isLive() && dialog.isCurrent && !loading) {
        dialog.navigator?.pop(_UnsavedDecision.recheck);
      }
    }

    void onPendingInputSettled() => unawaited(recheckWhenPendingInputSettles());
    if (watchUnreadInput) {
      _recheckOpenAfterInputSettles = onPendingInputSettled;
    }
    final resolve = widget.options.presentation.labels.resolve;
    final decision =
        await _showWorkspaceDialog<_UnsavedDecision>(
          builder: (context) => StatefulBuilder(
            builder: (context, setDialogState) {
              if (watchUnreadInput && confirmationRoute == null) {
                confirmationRoute = ModalRoute.of<_UnsavedDecision>(context);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  onPendingInputSettled();
                });
              }
              return _drawingDecisionDialog(
                context,
                title: Text(resolve('有未保存的更改')),
                content: Text(
                  resolve(
                    hasUnreadEdits
                        ? '无法读取公式编辑器中的更改。要放弃更改，还是取消后重试？'
                        : currentFingerprint == null
                        ? '绘图数据无法保存。要放弃更改，还是取消后继续编辑？'
                        : leaving
                        ? '离开绘图前，如何处理当前更改？'
                        : '打开其他绘图前，如何处理当前更改？',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(resolve('取消')),
                  ),
                  TextButton(
                    onPressed: loading
                        ? null
                        : () async {
                            if (!hasUnreadEdits ||
                                loadAfterUnreadDiscard == null) {
                              Navigator.pop(context, _UnsavedDecision.discard);
                              return;
                            }
                            // Keep the workspace covered while loading a target
                            // when the native draft cannot be checked again.
                            final dialog = ModalRoute.of<_UnsavedDecision>(
                              context,
                            )!;
                            setDialogState(() => loading = true);
                            final targetAvailable =
                                await loadAfterUnreadDiscard();
                            bool isLive() =>
                                dialog.isActive &&
                                _isLiveDrawingRequest(request);
                            bool isVisible() => dialog.isCurrent;
                            if (targetAvailable &&
                                pausedEditors != null &&
                                (!_coversNativeEditors(pausedEditors) ||
                                    validatedActivation != _editorActivation)) {
                              final result = await _flushEditorsForOpen(
                                isLive,
                                pausedEditors: pausedEditors,
                                isVisible: isVisible,
                              );
                              unreadAfterLoad = result?.unread;
                              if (unreadAfterLoad != null) {
                                validatedActivation = _editorActivation;
                              }
                            }
                            await _waitForVisibleWorkspace(
                              isLive,
                              isVisible: isVisible,
                            );
                            if (isVisible()) {
                              dialog.navigator?.pop(
                                targetAvailable
                                    ? _UnsavedDecision.discard
                                    : _UnsavedDecision.targetUnavailable,
                              );
                            }
                          },
                    child: Text(resolve('放弃')),
                  ),
                  TextButton(
                    onPressed: canSave
                        ? () => Navigator.pop(context, _UnsavedDecision.save)
                        : null,
                    child: Text(resolve('保存')),
                  ),
                ],
              );
            },
          ),
        ).whenComplete(() {
          if (identical(_recheckOpenAfterInputSettles, onPendingInputSettled)) {
            _recheckOpenAfterInputSettles = null;
          }
        });
    if (decision == null) return false;
    final coveredAfterDecision = !leaving && !_isWorkspaceRouteCurrent;
    if (coveredAfterDecision) {
      await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
    }
    if (!isCurrent()) return false;
    // The caller reports an unavailable target without using a draft approval.
    if (decision == _UnsavedDecision.targetUnavailable) return true;
    if (decision == _UnsavedDecision.recheck) {
      return _confirmUnsavedChanges(
        request,
        baselineFingerprint: baselineFingerprint,
        baselineRevision: baselineRevision,
        loadAfterUnreadDiscard: loadAfterUnreadDiscard,
        pausedEditors: pausedEditors,
        approvedUnreadDrafts: approvedUnreadDrafts,
        onApproved: onApproved,
      );
    }
    if (decision == _UnsavedDecision.discard) {
      // A notification from an unread row can arrive while the dialog
      // covers the workspace. Discard already includes that row's draft.
      final current = _discardedDraftFingerprint(unreadDrafts);
      final newUnreadDraft =
          unreadAfterLoad?.any(
            (formula) =>
                unreadDrafts[formula]?.identity != formula.draftIdentity,
          ) ??
          false;
      final changed =
          newUnreadDraft ||
          (coveredAfterDecision &&
              unreadDrafts.keys.any(
                (formula) => !formula.hasConfirmedOpenPause,
              )) ||
          decisionRestore != _restoreRequest ||
          validatedActivation != _editorActivation ||
          (currentFingerprint == null
              ? decisionRevision != _drawingRevision - current.coveredUpdates
              : currentFingerprint != current.fingerprint);
      approvedUnreadDrafts?.addAll(unreadDrafts);
      if (changed) {
        return _confirmUnsavedChanges(
          request,
          backActivation: backActivation,
          baselineFingerprint: leaving
              ? baselineFingerprint
              : currentFingerprint,
          baselineRevision: leaving ? null : decisionRevision,
          loadAfterUnreadDiscard: loadAfterUnreadDiscard,
          pausedEditors: pausedEditors,
          approvedUnreadDrafts: approvedUnreadDrafts,
          onApproved: onApproved,
        );
      }
      return approve();
    }
    final savedFingerprint = await _saveDrawing(openRequest: request);
    if (savedFingerprint != null) {
      await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
    }
    if (!isCurrent() || savedFingerprint == null) {
      return false;
    }
    return _confirmUnsavedChanges(
      request,
      backActivation: backActivation,
      baselineFingerprint: savedFingerprint,
      loadAfterUnreadDiscard: loadAfterUnreadDiscard,
      pausedEditors: pausedEditors,
      approvedUnreadDrafts: approvedUnreadDrafts,
      onApproved: onApproved,
    );
  }

  bool get _guardsRouteExit {
    final route = _route;
    return widget.options.showScaffold &&
        route != null &&
        (!route.isFirst || widget.canExitRoot != null) &&
        !route.willHandlePopInternally;
  }

  bool get _hasUnflushedWebInput => _formulas.any(
    (formula) =>
        formula.webActivationAwaitingFlush != null ||
        formula.hasUnreadNativeOpenDraft ||
        formula.hasPendingOpenInput,
  );

  bool get _canPopWorkspace {
    if (_canCompleteWorkspacePop case final canComplete?) return canComplete();
    if (_keyboardVisible) return false;
    if (!_guardsRouteExit) return true;
    // Keep root Back routed through Flutter even on platforms that decide
    // whether to delegate the gesture before the next edit is published.
    if (widget.canExitRoot != null && _route!.isFirst) return false;
    // The WebView may still have an edit to flush after its keypad closes.
    return !_handlingBack &&
        !_restorePending &&
        _activeOpenPauses == null &&
        _pendingDrawingSave == null &&
        !_hasUnflushedWebInput &&
        _savedDrawingFingerprint != null &&
        _currentDrawingFingerprint() == _savedDrawingFingerprint;
  }

  @override
  void onPopInvoked(bool didPop) => onPopInvokedWithResult(didPop, null);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) return;
    if (_keyboardVisible) {
      _dismissKeyboard(invalidatePendingActivation: false);
    } else if (_guardsRouteExit && !_handlingBack && !_canPopWorkspace) {
      if (_route!.isFirst && widget.canExitRoot?.call() == false) return;
      unawaited(_confirmRouteExit(_route!, result));
    }
  }

  Future<void> _confirmRouteExit(
    ModalRoute<Object?> route,
    Object? result,
  ) async {
    _handlingBack = true;
    final canceledOpenValidation = _cancelOpenSaveValidation();
    if (_activeOpenPauses case final pauses?) {
      for (final row in _formulas) {
        if (row.editorKey.currentState case final editor?
            when !editor.hasConfirmedInputPause &&
                pauses[editor] ==
                    (editor.nativeGeneration, true, editor.revision)) {
          row.unreadNativeOpenDraft = (
            editor,
            editor.nativeGeneration,
            editor.revision,
          );
        }
      }
    }
    _releaseSupersededOpenPauses();
    final activation = _editorActivation;
    bool editorStayedInactive() =>
        !_keyboardVisible && activation == _editorActivation;
    try {
      // Pause the older open request without invalidating its save. The
      // write may still need to ask about overwriting or report an error.
      if (_pendingRename case final pending?) await pending;
      final pendingSave = _pendingDrawingSave;
      final saveFinished =
          pendingSave == null ||
          await pendingSave != null ||
          canceledOpenValidation;
      if (_restorePending && mounted) {
        await WidgetsBinding.instance.endOfFrame;
      }
      final request = _beginDrawingRequest();
      if (!saveFinished ||
          _restorePending ||
          !editorStayedInactive() ||
          !_isCurrentDrawingRequest(request, leaving: true) ||
          !await _confirmUnsavedChanges(request, backActivation: activation) ||
          !editorStayedInactive() ||
          !_isCurrentDrawingRequest(request, leaving: true) ||
          !_guardsRouteExit ||
          !identical(_route, route)) {
        return;
      }
      final approvedFingerprint = _currentDrawingFingerprint();
      final approvedRevision = _drawingRevision;
      final approvedRestore = _restoredSnapshot;
      // Let the navigator recheck host vetoes. The host may await, so this
      // approval remains valid only while the route and drawing still match.
      _canCompleteWorkspacePop = () =>
          editorStayedInactive() &&
          (!route.isFirst || widget.canExitRoot?.call() != false) &&
          _isCurrentDrawingRequest(request, leaving: true) &&
          _guardsRouteExit &&
          !_restorePending &&
          identical(_route, route) &&
          identical(_restoredSnapshot, approvedRestore) &&
          (approvedFingerprint == null
              ? _drawingRevision == approvedRevision
              : _currentDrawingFingerprint() == approvedFingerprint);
      final handled = await route.navigator?.maybePop(result);
      if (handled == false && route.isFirst && _canCompleteWorkspacePop!()) {
        await SystemNavigator.pop();
      }
    } finally {
      _canCompleteWorkspacePop = null;
      _handlingBack = false;
    }
  }

  void _resumeOpenEditors(_PausedNativeEditors pausedEditors) {
    for (final editor in pausedEditors.keys) {
      editor.resumeInputAfterOpen(pausedEditors);
    }
    pausedEditors.clear();
  }

  void _releaseSupersededOpenPauses() {
    if (_activeOpenPauses case final pausedEditors?) {
      _activeOpenPauses = null;
      _resumeOpenEditors(pausedEditors);
    }
  }

  Future<void> _openDrawingList() async {
    if (_handlingBack) return;
    final request = _beginDrawingRequest();
    _releaseSupersededOpenPauses();
    final List<String> names;
    try {
      names = await widget.documentStorage.listNames();
    } catch (error) {
      await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
      if (_isCurrentDrawingRequest(request)) {
        _showStorageError('无法读取绘图列表。', error);
      }
      return;
    }
    await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
    if (!_isCurrentDrawingRequest(request)) return;
    final resolve = widget.options.presentation.labels.resolve;
    final selected = await _showWorkspaceDialog<String>(
      builder: (context) => SimpleDialog(
        title: Text(resolve('打开绘图')),
        children: names.isEmpty
            ? [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(resolve('没有已保存的绘图')),
                ),
              ]
            : [
                for (final name in names)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, name),
                    child: Text(name),
                  ),
              ],
      ),
    );
    if (!_isLiveDrawingRequest(request) || selected == null) return;
    await _replaceDrawing(request, selected);
  }

  /// Opens a saved file, or creates an untitled drawing when [name] is null.
  Future<void> openDrawing(String? name) async {
    if (_handlingBack || renaming || (name != null && name == documentName)) {
      return;
    }
    final request = _beginDrawingRequest();
    _releaseSupersededOpenPauses();
    await _replaceDrawing(request, name);
  }

  Future<void> _replaceDrawing(int request, String? selected) async {
    final pausedEditors = _PausedNativeEditors();
    _activeOpenPauses = pausedEditors;
    final approvedUnreadDrafts = <_FormulaState, _DiscardedFormulaDraft>{};
    late _DrawingOpenApproval approval;
    String? discardedFingerprint;
    void recordApproval(_DrawingOpenApproval current) {
      approval = current;
      // Only explicit discard approval survives a change of saved baseline.
      discardedFingerprint = current.fingerprint == _savedDrawingFingerprint
          ? null
          : current.fingerprint;
    }

    bool approvalMatches() {
      final current = _discardedDraftFingerprint(approvedUnreadDrafts);
      return current.fingerprint == approval.fingerprint &&
          (current.fingerprint != null ||
              _drawingRevision - current.coveredUpdates == approval.revision);
    }

    var targetChanged = false;
    void recordSave(MathDrawingDocument document) {
      if (document.name == selected) targetChanged = true;
    }

    Future<MathDrawingDocument?>? pendingLoad;
    Object? loadError;
    Future<MathDrawingDocument?> loadTarget() async {
      if (selected == null) {
        return MathDrawingDocument(
          name: '__untitled__',
          drawing: MathDrawingSnapshot(
            formulas: const [],
            parameters: const {},
            activeView: widget.options.initialView,
            activeTool: ConstructionTool.move,
            viewport2D: Viewport.defaultViewport(),
            camera3D: const Camera3D(),
            projection3D: ProjectionType.parallel,
            scene3D: const [],
          ),
        );
      }
      if (_writesByName[selected] case final previous?
          when !identical(previous, _pendingDrawingSave)) {
        await previous;
        if (!_isLiveDrawingRequest(request)) return null;
      }
      _recordSaveDuringOpen = recordSave;
      try {
        return await widget.documentStorage.load(selected);
      } catch (error) {
        loadError = error;
        return null;
      }
    }

    try {
      if (!await _confirmUnsavedChanges(
            request,
            pausedEditors: pausedEditors,
            approvedUnreadDrafts: approvedUnreadDrafts,
            onApproved: recordApproval,
            loadAfterUnreadDiscard: () async {
              return await (pendingLoad ??= loadTarget()) != null;
            },
          ) ||
          !_isCurrentDrawingRequest(request)) {
        return;
      }
      final loadedBeforeApproval = pendingLoad != null;
      if (!loadedBeforeApproval) _resumeOpenEditors(pausedEditors);
      final loaded = await (pendingLoad ??= loadTarget());
      final coveredAfterLoad = !_isWorkspaceRouteCurrent;
      await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
      if (!_isCurrentDrawingRequest(request)) return;
      if (loadError case final error?) throw error;
      if (loaded == null) {
        _showError('找不到此绘图文件。请选择其他绘图。');
        return;
      }
      MathDrawingDocument document = loaded;

      final needsFinalConfirmation =
          !loadedBeforeApproval ||
          (coveredAfterLoad &&
              approvedUnreadDrafts.keys.any(
                (formula) => !formula.hasConfirmedOpenPause,
              ));
      if (needsFinalConfirmation &&
          (!await _confirmUnsavedChanges(
                request,
                baselineFingerprint: discardedFingerprint,
                baselineRevision: approval.revision,
                pausedEditors: pausedEditors,
                approvedUnreadDrafts: approvedUnreadDrafts,
                onApproved: recordApproval,
              ) ||
              !_isCurrentDrawingRequest(request))) {
        return;
      }
      // Only a write to this target can make the loaded copy stale.
      while ((selected != null && _pendingSaveName == selected) ||
          targetChanged ||
          !_coversNativeEditors(pausedEditors) ||
          !approvalMatches()) {
        if (selected != null && _pendingSaveName == selected) {
          if (await _pendingDrawingSave == null) return;
          await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
          if (!_isCurrentDrawingRequest(request)) return;
          continue;
        }
        if (targetChanged) {
          // A concurrent load may have read either side of the write.
          // Read again to include any subsequent update by another writer.
          targetChanged = false;
          final refreshed = await loadTarget();
          await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
          if (!_isCurrentDrawingRequest(request)) return;
          if (loadError case final error?) throw error;
          if (refreshed == null) return;
          document = refreshed;
        }
        if (!await _confirmUnsavedChanges(
              request,
              baselineFingerprint: discardedFingerprint,
              baselineRevision: approval.revision,
              pausedEditors: pausedEditors,
              approvedUnreadDrafts: approvedUnreadDrafts,
              onApproved: recordApproval,
            ) ||
            !_isCurrentDrawingRequest(request)) {
          return;
        }
      }
      for (final formula in _formulas) {
        formula.editorKey.currentState?.invalidateNativeBridge();
      }
      pausedEditors.clear();
      _drawingDocumentGeneration++;
      _pendingDrawingSave = null;
      _pendingSaveName = null;
      _detachedExtensions = const {};
      setState(() => _currentDocument = selected == null ? null : document);
      _restoreSnapshot(document.drawing, markSaved: true);
    } catch (error) {
      await _waitForVisibleWorkspace(() => _isLiveDrawingRequest(request));
      if (!_isCurrentDrawingRequest(request)) return;
      if (error is FormatException) {
        final formatError = error.message.toString();
        final String message;
        if (formatError.startsWith('Unsupported .vm document version:')) {
          message = '此绘图文件版本暂不受支持。请使用兼容版本打开，或选择其他 .vm 文件。';
        } else if (formatError.startsWith(
          'This document requires unsupported features.',
        )) {
          message = '此绘图文件包含当前版本不支持的内容。请使用兼容版本打开，或选择其他 .vm 文件。';
        } else {
          message = '绘图文件格式无效或已损坏。请重新选择文件，或从备份恢复。';
        }
        _showError(message);
      } else {
        _showStorageError('无法打开绘图。', error);
      }
    } finally {
      if (identical(_recordSaveDuringOpen, recordSave)) {
        _recordSaveDuringOpen = null;
      }
      if (identical(_activeOpenPauses, pausedEditors)) _activeOpenPauses = null;
      _resumeOpenEditors(pausedEditors);
    }
  }

  _FormulaState _formulaStateFromEntry(FormulaEntry entry) {
    final hasLegacyDomainFields =
        entry.domainStartExpression != null ||
        entry.domainEndExpression != null;
    final formula = _FormulaState(
      controller: TextEditingController(text: entry.rawExpression),
      id: entry.id.isEmpty ? null : entry.id,
      color: entry.color,
      autoColor: entry.autoColor,
      visible: entry.visible,
      hiddenPlot3D: entry.hiddenPlot3D,
      identity: entry.identity,
    );
    formula.domainMinController.text = entry.domainMinExpression.isNotEmpty
        ? entry.domainMinExpression
        : (entry.domainStartExpression ?? entry.domainMin?.toString() ?? '');
    formula.domainMaxController.text = entry.domainMaxExpression.isNotEmpty
        ? entry.domainMaxExpression
        : (entry.domainEndExpression ?? entry.domainMax?.toString() ?? '');
    formula.includeDomainMin = hasLegacyDomainFields
        ? entry.includeDomainStart
        : entry.includeDomainMin;
    formula.includeDomainMax = hasLegacyDomainFields
        ? entry.includeDomainEnd
        : entry.includeDomainMax;
    return formula;
  }

  void _dismissKeyboard({bool invalidatePendingActivation = true}) {
    _keyboardDismissalRequested = invalidatePendingActivation;
    _activeFormula?.cancelPendingClipboardCommands();
    _focusRequest++;
    _focusAfterLoad = null;
    if (_activeEditor case final editor?) {
      unawaited(
        _dismissEditor(
          editor,
          invalidatePendingActivation: invalidatePendingActivation,
        ),
      );
    }
    setState(() => _keyboardVisible = false);
  }

  void _onWebEditorBlur(_FormulaState formula) {
    if (!formula.webEditorActive ||
        (_activeFormula == formula && _keyboardVisible)) {
      return;
    }
    formula.webEditorActive = false;
    unawaited(_flushEditors());
  }

  Future<void> _dismissEditor(
    MathFormulaFieldState editor, {
    bool invalidatePendingActivation = false,
  }) async {
    final formula = _activeFormula;
    final activation = formula?.webActivationAwaitingFlush;
    if (invalidatePendingActivation) editor.invalidatePendingActivation();
    if (formula == null || activation == null) {
      await editor.dismiss();
      return;
    }
    final blurred = await editor.blurAndFlush();
    if (!mounted ||
        !blurred ||
        formula.webActivationAwaitingFlush != activation) {
      return;
    }
    formula.webEditorActive = false;
    await _flushEditors();
  }

  Future<void> _setActiveView(ViewMode view) async {
    final isAvailable = switch (view) {
      ViewMode.mode2D => widget.options.show2D,
      ViewMode.mode3D => widget.options.show3D,
    };
    if (!isAvailable || view == _currentView) return;
    _dismissKeyboard();
    await _flushEditors();
    if (!mounted) return;
    _cancel2DTool(MathToolCancellationReason.viewChanged);
    setState(() {
      if (_currentView != view) _drawingRevision++;
      _currentView = view;
      _tabController.index = view == ViewMode.mode2D ? 0 : 1;
    });
    _syncController();
    if (view == ViewMode.mode2D) _restoreHiddenCurves();
    widget.controller?.onViewChanged?.call(view);
  }

  KeyEventResult _handle3DWorkspaceKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _currentView == ViewMode.mode2D &&
        (_active2DTool != null || _active2DAction != null)) {
      _cancel2DTool(MathToolCancellationReason.user);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _currentView == ViewMode.mode3D &&
        _current3DTool != ConstructionTool.move) {
      _setActiveTool(ConstructionTool.move);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _setFormulaExpression(int index, String expression) {
    if (index < 0 || index >= _formulas.length) return;
    final formula = _formulas[index];
    formula.loadingText = '';
    if (formula.controller.text == expression) return;
    if (_formulaPlotErrorVisible &&
        MathExpression.fromInput(expression).isValid) {
      _clearFormulaError();
    }
    setState(() {
      formula.replaceSource(
        keepActiveNativeEditor: _mathMode && formula.webEditorActive,
      );
      formula.controller.text = expression;
      _drawingRevision++;
    });
    _syncController();
    widget.controller?.onFormulaEdited?.call(index, expression);
  }

  void _activateFormulaByIndex(int index) {
    if (index < 0 || index >= _formulas.length) return;
    final formula = _formulas[index];
    if (_mathMode) {
      _activateFormula(formula);
    } else {
      _setMode(true, formula);
    }
  }

  void _select3DTool(ConstructionTool tool) {
    if (ToolInfo.all[tool]!.behavior == ToolBehavior.command) {
      _canvas3DKey.currentState?.performToolCommand(tool);
      if (tool == ConstructionTool.showHideLabels && mounted) setState(() {});
      return;
    }
    _setActiveTool(tool);
  }

  void _select3DToolFromPanel(ConstructionTool tool) {
    if (ToolInfo.all[tool]!.behavior == ToolBehavior.command) {
      _select3DTool(tool);
      return;
    }
    _setActiveTool(tool, collapseToolsPanel: true);
  }

  void _select2DTool(Math2DToolId tool) {
    switch (tool) {
      case Math2DToolId.fitView:
        _select2DAction(Math2DWorkspaceAction.fitView, legacyTool: tool);
        return;
      case Math2DToolId.zoomIn:
        _select2DAction(Math2DWorkspaceAction.zoomIn, legacyTool: tool);
        return;
      case Math2DToolId.zoomOut:
        _select2DAction(Math2DWorkspaceAction.zoomOut, legacyTool: tool);
        return;
      case Math2DToolId.plotFormula:
        _select2DAction(Math2DWorkspaceAction.plotFormula, legacyTool: tool);
        return;
      case Math2DToolId.slider:
        unawaited(_create2DSlider());
        return;
      default:
        break;
    }
    _cancel2DTool(MathToolCancellationReason.toolChanged);
    setState(() {
      _active2DTool = tool;
      _panelFor2D = null;
    });
  }

  Future<void> _create2DSlider() async {
    final nameController = TextEditingController(text: 'a');
    final valueController = TextEditingController(text: '1');
    final minController = TextEditingController(text: '-5');
    final maxController = TextEditingController(text: '5');
    final stepController = TextEditingController(text: '0.1');
    try {
      final result = await showDialog<(String, MathParameter)?>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('新建滑动条'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: '参数名'),
                ),
                TextField(
                  controller: valueController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(labelText: '初始值'),
                ),
                TextField(
                  controller: minController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(labelText: '最小值'),
                ),
                TextField(
                  controller: maxController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(labelText: '最大值'),
                ),
                TextField(
                  controller: stepController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: '步长'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final value = double.tryParse(valueController.text.trim());
                final min = double.tryParse(minController.text.trim());
                final max = double.tryParse(maxController.text.trim());
                final step = double.tryParse(stepController.text.trim());
                if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(name) ||
                    _activeParameterNames.contains(name) ||
                    value == null ||
                    min == null ||
                    max == null ||
                    step == null) {
                  ScaffoldMessenger.of(dialogContext)
                      .showSnackBar(const SnackBar(content: Text('参数名或数字无效')));
                  return;
                }
                try {
                  Navigator.pop(dialogContext, (
                    name,
                    MathParameter(value: value, min: min, max: max, step: step),
                  ));
                } on ArgumentError {
                  ScaffoldMessenger.of(dialogContext)
                      .showSnackBar(const SnackBar(content: Text('数值范围或步长无效')));
                }
              },
              child: const Text('创建'),
            ),
          ],
        ),
      );
      if (result == null || !mounted) return;
      final (name, parameter) = result;
      setState(() {
        _parameters[name] = parameter;
        _activeParameterNames = {..._activeParameterNames, name};
        _active2DTool = null;
      });
      _add2DConstructionRecords([
        Math2DConstruction.slider(
          'p06-slider-${DateTime.now().microsecondsSinceEpoch}',
          name: name,
          value: parameter.value,
          min: parameter.min,
          max: parameter.max,
          step: parameter.step,
        ),
      ]);
      _syncController();
    } finally {
      nameController.dispose();
      valueController.dispose();
      minController.dispose();
      maxController.dispose();
      stepController.dispose();
    }
  }

  void _select2DAction(Math2DWorkspaceAction tool, {Math2DToolId? legacyTool}) {
    _cancel2DTool(MathToolCancellationReason.toolChanged);
    setState(() {
      _active2DTool = legacyTool;
      _active2DAction = tool;
      _panelFor2D = null;
    });
    switch (tool) {
      case Math2DWorkspaceAction.fitView:
        _fit2DCanvas();
      case Math2DWorkspaceAction.zoomIn:
        _zoomIn2DCanvas();
      case Math2DWorkspaceAction.zoomOut:
        _zoomOut2DCanvas();
      case Math2DWorkspaceAction.plotFormula:
        _plotExplicitly();
    }
  }

  void _cancel2DTool(MathToolCancellationReason reason) {
    if (_active2DTool == null && _active2DAction == null) return;
    _canvasKey.currentState?.cancelConstruction();
    switch (reason) {
      case MathToolCancellationReason.user:
      case MathToolCancellationReason.toolChanged:
      case MathToolCancellationReason.viewChanged:
        setState(() {
          _active2DTool = null;
          _active2DAction = null;
        });
    }
  }

  void _setPolygonSides(int sides) {
    final clipped = sides.clamp(3, 12);
    if (clipped == _polygonSides) return;
    setState(() {
      _polygonSides = clipped;
      _drawingRevision++;
    });
    _syncController();
  }

  MathWorkspaceRegionActions get _regionActions {
    final parameterNames = _activeParameterNames.toList()..sort();
    final editor = _activeEditor;
    return MathWorkspaceRegionActions(
      activeView: _currentView,
      setActiveView: _setActiveView,
      active3DTool: _current3DTool,
      active2DTool: _active2DTool,
      active2DAction: _active2DAction,
      formulaCount: _formulas.length,
      polygonSides: _polygonSides,
      toolInstruction: _current3DTool == ConstructionTool.move
          ? null
          : _currentToolInstruction(),
      parameters: {for (final name in parameterNames) name: _parameters[name]!},
      editorReady: _isEditorInputReady(editor),
      supportsStructuralNavigation:
          editor?.supportsStructuralNavigation ?? false,
      supportsStructuredEditing: editor?.supportsStructuredEditing ?? false,
      activeFormulaLabel: _activeFormula == null
          ? null
          : widget.options.presentation.labels.withIndex(
              widget.options.presentation.labels.formulaLabel,
              _formulas.indexOf(_activeFormula!) + 1,
            ),
      editorLocation:
          editor?.location ?? (_fallbackEditorAvailable ? '公式' : null),
      select3DTool: _select3DTool,
      select2DTool: _select2DTool,
      select2DAction: _select2DAction,
      cancel2DTool: _cancel2DTool,
      setPolygonSides: _setPolygonSides,
      setFormulaExpression: _setFormulaExpression,
      formulaExpression: (index) => index >= 0 && index < _formulas.length
          ? _formulas[index].controller.text
          : null,
      addFormula: _addFormula,
      activateFormula: _activateFormulaByIndex,
      toggleFormulaVisibility: _toggleVisibility,
      removeFormula: (index) {
        if (index >= 0 && index < _formulas.length) {
          _confirmRemove(_formulas[index]);
        }
      },
      plot: _plotExplicitly,
      setParameter: _updateParameter,
      dismissKeyboard: _dismissKeyboard,
      sendEditorCommand: _sendEditorCommand,
      fit2DCanvas: () => _canvasKey.currentState?.fitToView(),
      zoomIn2DCanvas: () => _canvasKey.currentState?.zoomIn(),
      zoomOut2DCanvas: () => _canvasKey.currentState?.zoomOut(),
      fit3DCanvas: () => _canvas3DKey.currentState?.fitToView(),
      zoomIn3DCanvas: () => _canvas3DKey.currentState?.zoomIn(),
      zoomOut3DCanvas: () => _canvas3DKey.currentState?.zoomOut(),
    );
  }

  Future<void> _onTabChanged() async {
    if (!widget.options.show2D || !widget.options.show3D) return;
    final target = _tabController.index == 0
        ? ViewMode.mode2D
        : ViewMode.mode3D;
    if (_tabController.indexIsChanging || target == _currentView) return;
    _dismissKeyboard();
    await _flushEditors();
    if (!mounted || (_tabController.index == 0) != (target == ViewMode.mode2D))
      return;
    _cancel2DTool(MathToolCancellationReason.viewChanged);
    setState(() {
      _currentView = target;
    });
    _syncController();
    if (target == ViewMode.mode3D) {
      final canvas = _canvas3DKey.currentState;
      final currentFormulaObjects =
          canvas?.objects
              .where((object) => object.formulaRowId != null)
              .toList() ??
          const <Object3D>[];
      final currentFormulaIds = currentFormulaObjects
          .map((object) => object.formulaRowId)
          .toSet();
      final restored = [
        for (final formula in _formulas)
          if (formula.visible &&
              formula.controller.text.trim().isNotEmpty &&
              formula.hiddenPlot3D != null &&
              !currentFormulaIds.contains(formula.id))
            _refreshFormulaPlot3D(formula.hiddenPlot3D!),
      ];
      if (restored.isNotEmpty) {
        canvas?.replaceFormulaObjects([...currentFormulaObjects, ...restored]);
        for (final formula in _formulas) {
          if (restored.any((object) => object.formulaRowId == formula.id)) {
            formula.hiddenPlot3D = null;
          }
        }
        _publish3DChange();
        widget.controller?.onPlotted?.call(_makeSnapshot());
      }
      if (_needsRestore3DReplot) {
        _needsRestore3DReplot = false;
        _plotAll3D(skipInvalid: true, preserveInvalidSavedObjects: true);
        _publish3DChange();
      }
    } else {
      _restoreHiddenCurves();
    }
    widget.controller?.onViewChanged?.call(target);
  }

  void _restoreHiddenCurves() {
    // A row shown in 3D may still have a committed 2D curve. Reuse its
    // expression and domain without submitting any pending editor drafts.
    final curves = {for (final entry in _plottedFormulas) entry.id: entry};
    var restored = false;
    for (final formula in _formulas) {
      final hidden = formula.hiddenPlot2D;
      if (!formula.visible || hidden == null) continue;
      formula.hiddenPlot2D = null;
      formula.committedText2D = hidden.rawExpression;
      curves[formula.id] = hidden.copyWith(
        color: formula.color,
        autoColor: formula.autoColor,
      );
      restored = true;
    }
    if (restored) {
      _plottedFormulas = [
        for (final formula in _formulas)
          if (curves[formula.id] case final curve?) curve,
      ];
      _refreshActiveParameterNames();
      _refreshParameterCurves();
      _syncController();
      widget.controller?.onPlotted?.call(_makeSnapshot());
    }
  }

  // ==================================================================
  // Formula management
  // ==================================================================

  bool _hasBlank3DPlot(_FormulaState formula) {
    if (formula.controller.text.trim().isNotEmpty) {
      return false;
    }
    return _canvas3DKey.currentState?.objects.any(
          (object) => object.formulaRowId == formula.id,
        ) ??
        false;
  }

  bool _hasInvalidDomainOrder() {
    for (final entry in _plottedFormulas) {
      final lower = _resolveDomainEndpoint(entry.domainMinExpression);
      final upper = _resolveDomainEndpoint(entry.domainMaxExpression);
      if ((entry.domainMinExpression.isNotEmpty && lower == null) ||
          (entry.domainMaxExpression.isNotEmpty && upper == null) ||
          (lower != null && upper != null && lower >= upper)) {
        return true;
      }
    }
    return false;
  }

  /// Plot all visible formulas that have changes.
  Future<void> _plotAll({bool explicitPlot = false}) async {
    final document = _drawingDocumentGeneration;
    await _flushEditors();
    if (!mounted || document != _drawingDocumentGeneration) return;
    _plotCurrentView(explicitPlot: explicitPlot);
  }

  void _plotCurrentView({
    required bool explicitPlot,
    VoidCallback? beforePublish,
  }) {
    final view = _currentView;
    _clearFormulaError();
    _plotError = null;
    var removedBlank3DPlots = false;
    if (view == ViewMode.mode2D) {
      _plotAll2D(keepInvalidCurves: explicitPlot);
      if (explicitPlot) {
        removedBlank3DPlots = _removeBlankFormulaPlots3D();
      }
    } else {
      _plotAll3D(removeEmptyFormulaCache: explicitPlot);
    }
    beforePublish?.call();
    if (view == ViewMode.mode3D) {
      _publish3DChange();
    } else if (removedBlank3DPlots) {
      _publish3DChange();
    } else {
      _syncController();
    }
    if (_plotError == null) {
      widget.controller?.onPlotted?.call(_makeSnapshot());
    }
  }

  Future<void> _plotExplicitly() => _plotAll(explicitPlot: true);

  bool _removeBlankFormulaPlots3D() {
    final canvas = _canvas3DKey.currentState;
    if (canvas == null) return false;
    final current = canvas.objects;
    final blankFormulaIds = {
      for (final formula in _formulas)
        if (formula.controller.text.trim().isEmpty) formula.id,
    };
    if (blankFormulaIds.isEmpty) return false;

    for (final formula in _formulas) {
      if (!blankFormulaIds.contains(formula.id)) continue;
      final existing = current.where(
        (object) => object.formulaRowId == formula.id,
      );
      if (existing.isNotEmpty) {
        formula.removedPlotStyle3D = existing.first;
      } else if (formula.hiddenPlot3D != null) {
        formula.removedPlotStyle3D = formula.hiddenPlot3D;
      }
      formula.hiddenPlot3D = null;
      formula.hiddenPlot2D = null;
      formula.committedText3D = '';
    }

    final retainedFormulaObjects = [
      for (final object in current)
        if (object.formulaRowId != null &&
            !blankFormulaIds.contains(object.formulaRowId))
          object,
    ];
    if (retainedFormulaObjects.length ==
        current.where((object) => object.formulaRowId != null).length) {
      return false;
    }
    canvas.replaceFormulaObjects(retainedFormulaObjects);
    return true;
  }

  void _plotAll2D({bool skipInvalid = false, bool keepInvalidCurves = false}) {
    final entries = <FormulaEntry>[];
    final validFormulaIds = <String>{};
    final previous = {
      if (keepInvalidCurves)
        for (final entry in _plottedFormulas) entry.id: entry,
    };

    // A host error callback can replace the rows synchronously.
    VoidCallback? reportError;

    for (final f in _formulas) {
      final text = f.controller.text.trim();
      if (text.isEmpty) continue;
      if (!f.visible) continue;

      final sourceExpression = MathExpression.fromInput(text);
      final domainParameters = _domainParameterNames(
        f.domainStartExpression,
        f.domainEndExpression,
      );
      final names = {...sourceExpression.parameters, ...domainParameters};
      final parameterValues = {
        for (final name in names)
          if (name != 'x' && name != 'y')
            name: (_parameters[name] ?? MathParameter()).value,
      };
      final parsed = MathExpression.fromInput(
        text,
        parameterValues: parameterValues,
      );
      if (!parsed.isValid) {
        if (skipInvalid) continue;
        reportError ??= () => _showError(
          text.contains(r'\placeholder')
              ? '公式仍有空槽，请填写后再绘图。'
              : '此公式暂不能绘图，编辑内容已保留。{error}',
          detail: text.contains(r'\placeholder')
              ? null
              : _formulaErrorDetail(parsed.parseError),
          unresolvedDetailFallback: 'Check the formula syntax.',
          formulaPlotError: true,
        );
        if (!keepInvalidCurves) {
          reportError();
          return;
        }
        if (previous[f.id] case final entry?) entries.add(entry);
        continue;
      }
      final domainStart = _parseDomainBound(
        f.domainStartExpression,
        parameterValues,
      );
      final domainEnd = _parseDomainBound(
        f.domainEndExpression,
        parameterValues,
      );
      if ((f.domainStartExpression.trim().isNotEmpty && domainStart == null) ||
          (f.domainEndExpression.trim().isNotEmpty && domainEnd == null) ||
          (domainStart != null &&
              domainEnd != null &&
              domainStart >= domainEnd)) {
        if (skipInvalid) continue;
        reportError ??= () => _showError('定义域表达式无效或下界不小于上界，公式已保留。');
        if (!keepInvalidCurves) {
          reportError();
          return;
        }
        if (previous[f.id] case final entry?) entries.add(entry);
        continue;
      }
      entries.add(
        FormulaEntry(
          id: f.id,
          rawExpression: text,
          parsed: parsed,
          color: f.color,
          autoColor: f.autoColor,
          parameterValues: parameterValues,
          domainStartExpression: f.domainStartExpression,
          domainEndExpression: f.domainEndExpression,
          includeDomainStart: f.includeDomainStart,
          includeDomainEnd: f.includeDomainEnd,
          domainMin: domainStart,
          domainMax: domainEnd,
          domainMinExpression: f.domainMinController.text,
          domainMaxExpression: f.domainMaxController.text,
          includeDomainMin: f.includeDomainMin,
          includeDomainMax: f.includeDomainMax,
          identity: f.identity,
        ),
      );
      validFormulaIds.add(f.id);
    }
    // Keep invalid drafts separate from their last committed curves.
    setState(() {
      _activeParameterNames = {
        ..._sceneSliderParameterNames,
        ..._current3DParameterNames(),
        for (final entry in entries) ...{
          ...entry.parsed!.parameters.where(
            (name) => name != 'x' && name != 'y',
          ),
          ..._domainParameterNames(
            entry.domainStartExpression,
            entry.domainEndExpression,
          ),
        },
      };
      for (final name in _activeParameterNames) {
        _parameters.putIfAbsent(name, MathParameter.new);
      }
      _plottedFormulas = entries;
      for (final f in _formulas) {
        if (validFormulaIds.contains(f.id) ||
            !f.visible ||
            f.controller.text.trim().isEmpty) {
          if (f.visible || f.controller.text.trim().isEmpty) {
            f.hiddenPlot2D = null;
          }
          f.committedText2D = f.controller.text.trim();
        }
      }
    });

    _refreshParameterCurves();
    if (reportError != null) {
      reportError();
    } else if (_hasInvalidDomainOrder()) {
      _showError('参数当前值使定义域无效，请调整参数范围。');
    }
  }

  double? _resolveDomainEndpoint(String input) {
    if (input.trim().isEmpty) return null;
    final expression = MathExpression.fromInput(input);
    if (!expression.isValid) return null;
    final values = {
      for (final name in expression.parameters)
        if (_parameters.containsKey(name)) name: _parameters[name]!.value,
    };
    try {
      final value = expression.withParameters(values).evaluator(0);
      return value.isFinite ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Keep slider redraws tied to the last plotted formulas, not editor drafts.
  void _refreshParameterCurves({bool isParameterDragPreview = false}) {
    final entries = [
      for (final entry in _plottedFormulas)
        entry.copyWith(
          parameterValues: {
            for (final name in {
              ...entry.parsed!.parameters,
              ..._domainParameterNames(
                entry.domainStartExpression,
                entry.domainEndExpression,
              ),
            })
              if (_parameters.containsKey(name)) name: _parameters[name]!.value,
          },
          parsed: entry.parsed!.withParameters({
            for (final name in entry.parsed!.parameters)
              if (_parameters.containsKey(name)) name: _parameters[name]!.value,
          }),
          domainMin: _resolveDomainEndpoint(entry.domainMinExpression),
          domainMax: _resolveDomainEndpoint(entry.domainMaxExpression),
          clearDomainMin:
              entry.domainMinExpression.isNotEmpty &&
              _resolveDomainEndpoint(entry.domainMinExpression) == null,
          clearDomainMax:
              entry.domainMaxExpression.isNotEmpty &&
              _resolveDomainEndpoint(entry.domainMaxExpression) == null,
        ),
    ];
    if (mounted) {
      setState(() => _plottedFormulas = entries);
    }
    _canvasKey.currentState?.setFormulas(
      entries,
      isParameterDragPreview: isParameterDragPreview,
    );
  }

  /// Remove a row's committed plots even when another draft cannot be plotted.
  void _removeCommittedPlots(String rowId) {
    final retained = _plottedFormulas
        .where((entry) => entry.id != rowId)
        .toList();
    if (retained.length != _plottedFormulas.length) {
      setState(() {
        _plottedFormulas = retained;
      });
      _refreshParameterCurves();
    }
    final canvas = _canvas3DKey.currentState;
    if (canvas != null &&
        canvas.objects.any((object) => object.formulaRowId == rowId)) {
      canvas.replaceFormulaObjects([
        for (final object in canvas.objects)
          if (object.formulaRowId != null && object.formulaRowId != rowId)
            object,
      ]);
    }
    _refreshActiveParameterNames();
  }

  void _refreshActiveParameterNames() {
    setState(() {
      _activeParameterNames = {
        ..._sceneSliderParameterNames,
        ..._current3DParameterNames(),
        for (final entry in _plottedFormulas) ...{
          ...entry.parsed!.parameters.where(
            (name) => name != 'x' && name != 'y',
          ),
          ..._domainParameterNames(
            entry.domainStartExpression,
            entry.domainEndExpression,
          ),
        },
      };
      for (final name in _activeParameterNames) {
        _parameters.putIfAbsent(name, MathParameter.new);
      }
    });
    if (_draggingParameter != null &&
        !_activeParameterNames.contains(_draggingParameter)) {
      _draggingParameter = null;
    }
  }

  void _updateParameter(
    String name,
    MathParameter parameter, {
    bool fromSliderDrag = false,
  }) {
    if (!mounted || !_activeParameterNames.contains(name)) return;
    setState(() {
      _parameters[name] = parameter;
      _drawingRevision++;
    });
    _refreshParameterCurves(
      isParameterDragPreview: fromSliderDrag && _draggingParameter == name,
    );
    _refreshParameterPlots3D();
    _syncController();
    widget.controller?.onParameterChanged?.call(name, parameter);
    if (!fromSliderDrag) _persistSceneSliderValue(name, parameter);
  }

  void _updateParameterFromSlider(String name, MathParameter parameter) =>
      _updateParameter(name, parameter, fromSliderDrag: true);

  void _startParameterDrag(String name) {
    _draggingParameter = name;
  }

  void _endParameterDrag(String name) {
    if (_draggingParameter != name) return;
    _draggingParameter = null;
    _refreshParameterCurves();
    final parameter = _parameters[name];
    if (parameter != null) _persistSceneSliderValue(name, parameter);
  }

  void _persistSceneSliderValue(String name, MathParameter parameter) {
    final records =
        widget.controller?.sceneRecords ?? _localSceneHistory.records;
    final slider = records
        .where((record) => _sceneSliderParameterName(record) == name)
        .firstOrNull;
    if (slider == null) return;
    _update2DConstructionRecord(
      slider.copyWith(
        parameters: {
          ...slider.parameters,
          'value': parameter.value,
          'min': parameter.min,
          'max': parameter.max,
          'step': parameter.step,
        },
      ),
    );
  }

  double? _parseDomainBound(
    String source,
    Map<String, double> parameterValues,
  ) {
    return MathExpression.resolveDomainBound(source, parameterValues);
  }

  Object3D? _sampleFormula3D(
    String text,
    int color, {
    bool allowEmpty = false,
  }) {
    final values = {
      for (final entry in _parameters.entries) entry.key: entry.value.value,
    };
    final surface = Expression3D.surface(text, parameterValues: values);
    if (surface.isValid) {
      final mesh = surface.sampleSurfaceGrid(
        xMin: -5,
        xMax: 5,
        yMin: -5,
        yMax: 5,
        gridX: 30,
        gridY: 30,
      );
      if (mesh.vertices.isNotEmpty) {
        return Object3D.surface(
          vertices: mesh.vertices,
          indices: mesh.indices,
          normals: mesh.normals,
          color: color,
          opacity: 0.85,
          label: text,
        );
      }
    }
    final curve = Expression3D.parametricCurve(
      text,
      tMax: 2 * dart_math.pi,
      parameterValues: values,
    );
    if (curve.isValid) {
      final points = <Point3D>[];
      final starts = <int>[];
      for (final segment in curve.sampleCurveSegments(numSamples: 100)) {
        if (segment.isEmpty) continue;
        if (points.isNotEmpty) starts.add(points.length);
        points.addAll(segment);
      }
      if (points.isNotEmpty || allowEmpty) {
        return Object3D.curve(
          points: points,
          curveStarts: starts,
          color: color,
          label: text,
        );
      }
    }
    if (allowEmpty && surface.isValid) {
      return Object3D.surface(
        vertices: const [],
        indices: const [],
        normals: const [],
        color: color,
        opacity: 0.85,
        label: text,
      );
    }
    return null;
  }

  Set<String> _current3DParameterNames() => {
    for (final object in _canvas3DKey.currentState?.objects ?? <Object3D>[])
      if (object.formulaRowId != null && object.label != null)
        ..._parametersFor3D(object.label!),
  };

  Object3D _refreshFormulaPlot3D(Object3D old) {
    if (old.label == null) return old;
    return (_sampleFormula3D(old.label!, old.color, allowEmpty: true) ?? old)
        .copyWith(
          documentId: old.documentId,
          formulaRowId: old.formulaRowId,
          opacity: old.opacity,
          edgeWidth: old.edgeWidth,
          showEdges: old.showEdges,
          visible: old.visible,
          transformOrigin: old.transformOrigin,
        );
  }

  Set<String> _parametersFor3D(String text) {
    final curve = Expression3D.parametricCurve(text);
    return curve.isValid
        ? curve.parameters
        : Expression3D.surface(text).parameters;
  }

  // Use the committed object label, not the potentially unsubmitted editor text.
  void _refreshParameterPlots3D() {
    final canvas = _canvas3DKey.currentState;
    if (canvas == null) return;
    final plots = canvas.objects
        .where((object) => object.formulaRowId != null)
        .toList();
    if (plots.isEmpty) return;
    canvas.replaceFormulaObjects([
      for (final old in plots)
        if (old.label == null) old else _refreshFormulaPlot3D(old),
    ]);
  }

  void _plotAll3D({
    bool skipInvalid = false,
    bool preserveInvalidSavedObjects = false,
    bool removeEmptyFormulaCache = false,
  }) {
    final objects = <Object3D>[];
    final current = _canvas3DKey.currentState?.objects ?? const <Object3D>[];
    final usedIds = current.map((object) => object.documentId).toSet();
    for (final f in _formulas) {
      final text = f.controller.text.trim();
      if (!f.visible) continue;

      final previous = current.where((item) => item.formulaRowId == f.id);
      if (text.isEmpty) {
        if (skipInvalid && preserveInvalidSavedObjects && previous.isNotEmpty) {
          objects.add(previous.first);
        }
        continue;
      }

      final savedPlot = previous.isEmpty ? f.hiddenPlot3D : previous.first;
      final style = savedPlot ?? f.removedPlotStyle3D;
      final object = _sampleFormula3D(
        text,
        style?.color ?? f.color.toARGB32(),
        allowEmpty: true,
      );
      if (object != null) {
        var id = savedPlot?.documentId ?? 'formula-plot-3d:${f.id}';
        if (previous.isEmpty) {
          while (usedIds.contains(id)) {
            id = '$id:';
          }
        }
        usedIds.add(id);
        objects.add(
          object.copyWith(
            documentId: id,
            formulaRowId: f.id,
            opacity: style?.opacity,
            edgeWidth: style?.edgeWidth,
            showEdges: style?.showEdges,
            visible: style?.visible,
            transformOrigin: style?.transformOrigin,
          ),
        );
        continue;
      }

      // A formula that cannot be replotted as 3D may still have useful saved
      // geometry (including when it is valid only in 2D).
      if (skipInvalid && preserveInvalidSavedObjects && savedPlot != null) {
        objects.add(savedPlot);
      }
      if (!skipInvalid) {
        final localized = widget.options.presentation.labels
            .resolve('无法解析为3D表达式: {text}')
            .replaceAll('{text}', text);
        _showError(localized);
        if (removeEmptyFormulaCache) _removeBlankFormulaPlots3D();
        return;
      }
    }

    setState(() {
      _activeParameterNames = {
        ..._sceneSliderParameterNames,
        for (final entry in _plottedFormulas) ...{
          ...entry.parsed!.parameters.where(
            (name) => name != 'x' && name != 'y',
          ),
          ..._domainParameterNames(
            entry.domainStartExpression,
            entry.domainEndExpression,
          ),
        },
        for (final object in objects)
          if (object.label != null) ..._parametersFor3D(object.label!),
      };
      for (final name in _activeParameterNames) {
        _parameters.putIfAbsent(name, MathParameter.new);
      }
      for (final f in _formulas) {
        if (objects.any((object) => object.formulaRowId == f.id)) {
          f.hiddenPlot3D = null;
          f.removedPlotStyle3D = null;
        } else if (skipInvalid &&
            f.visible &&
            f.controller.text.trim().isNotEmpty) {
          f.hiddenPlot3D = null;
        } else if (removeEmptyFormulaCache &&
            f.controller.text.trim().isEmpty) {
          f.hiddenPlot2D = null;
          // Keep style for later re-entry, without retaining geometry that
          // could bring the explicitly removed surface back after reopening.
          final previous = current.where(
            (object) => object.formulaRowId == f.id,
          );
          f.removedPlotStyle3D = previous.isNotEmpty
              ? previous.first
              : (f.hiddenPlot3D ?? f.removedPlotStyle3D);
          f.hiddenPlot3D = null;
        } else {
          final previous = current.where(
            (object) => object.formulaRowId == f.id,
          );
          if (previous.isNotEmpty) f.hiddenPlot3D = previous.first;
        }
        f.committedText3D = f.controller.text.trim();
      }
    });

    _canvas3DKey.currentState?.replaceFormulaObjects(objects);
  }

  // The new iframe cannot receive physical keys until MathLive has mounted.
  // Only buffer keys delivered directly to this temporary focus target.
  KeyEventResult _handleLoadingKey(FocusNode node, KeyEvent event) {
    final row = _focusAfterLoad;
    final keyboard = HardwareKeyboard.instance;
    if (!node.hasPrimaryFocus ||
        row == null ||
        row != _activeFormula ||
        !_keyboardVisible ||
        !_mathMode ||
        !_isWorkspaceRouteCurrent ||
        row.editorKey.currentState?.inputPausedForOpen == true ||
        event is KeyUpEvent ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      // Plot flushes the buffered source before reading the drawing. Avoid a
      // deferred submit that could fire after the user changes rows or routes.
      if (event is KeyDownEvent) unawaited(_plotExplicitly());
      return KeyEventResult.handled;
    }
    // Once the initial buffer is queued, Flutter can still receive keys
    // while focusInput is waiting for the browser to activate the iframe.
    final editor = row.editorKey.currentState;
    final handingOff =
        editor != null && editor.ready && editor.supportsStructuredEditing;
    // A snapshot may have already transferred the prefix to the controller.
    final stored = row.controller.text.isNotEmpty;
    var text = stored ? row.controller.text : row.loadingText;
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      if (handingOff) {
        unawaited(editor.command('command', 'deleteBackward'));
        return KeyEventResult.handled;
      }
      if (text.isNotEmpty) {
        text = text.characters.skipLast(1).toString();
      }
    } else {
      final character = event.character;
      if (character == null ||
          character.isEmpty ||
          character.codeUnitAt(0) < 32) {
        return KeyEventResult.ignored;
      }
      if (handingOff) {
        unawaited(editor.command('type', character));
        return KeyEventResult.handled;
      }
      text += character;
    }
    if (stored) {
      _setFormulaExpression(_formulas.indexOf(row), text);
    } else {
      row.loadingText = text;
    }
    return KeyEventResult.handled;
  }

  /// Append a row, mounting it first when the list is scrolled away.
  void addAndFocusFormula() => _appendFormula(focus: true);

  void _appendFormula({required bool focus}) {
    _addFormula();
    final row = _formulas.last;
    // Release the previous iframe before a slow first layout can swallow
    // keys. The new editor is registered and focused after layout below.
    if (kIsWeb &&
        focus &&
        _mathMode &&
        widget.initialShowWebView &&
        _formulaScroll.hasClients &&
        _isWorkspaceRouteCurrent) {
      _activateFormula(row);
      _focusAfterLoad = row;
      if (_keyboardVisible) _loadingFocus.requestFocus();
    }
    final activation = _editorActivation;
    final request = ++_focusRequest;
    bool current() =>
        mounted &&
        request == _focusRequest &&
        (activation == _editorActivation || _activeFormula == row) &&
        _formulas.isNotEmpty &&
        _formulas.last == row &&
        _isWorkspaceRouteCurrent;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!current() || !_formulaScroll.hasClients) {
        return;
      }
      if (row.rowKey.currentContext == null) {
        // A long trailing parameter panel can put the last formula far
        // above maxScrollExtent. Estimate its position from a mounted row,
        // then align the actual widget once the lazy list has built it.
        final position = _formulaScroll.position;
        final extent = _formulas
            .map((item) => item.rowKey.currentContext?.size?.height)
            .whereType<double>()
            .firstOrNull;
        final target = extent == null
            ? position.maxScrollExtent
            : extent * (_formulas.length - 1);
        _formulaScroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!current()) return;
      final rowContext = row.rowKey.currentContext;
      if (rowContext != null) {
        await Scrollable.ensureVisible(rowContext);
      }
      if (focus && current()) {
        final editor = row.editorKey.currentState;
        if (_mathMode && editor != null && !editor.ready) {
          _activateFormula(row);
          _focusAfterLoad = row;
          if (kIsWeb && _keyboardVisible) {
            _loadingFocus.requestFocus();
          }
        } else {
          await editor?.focusInput(isCurrent: current);
        }
        await WidgetsBinding.instance.endOfFrame;
        if (current() && _keyboardOpen && row.rowKey.currentContext != null) {
          await Scrollable.ensureVisible(
            row.rowKey.currentContext!,
            alignment: 1,
            duration: const Duration(milliseconds: 120),
          );
        }
      }
    });
  }

  void _ensureActiveFormulaVisible() {
    final row = _activeFormula;
    if (row == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_keyboardOpen || !_formulaScroll.hasClients) return;
      var rowContext = row.rowKey.currentContext;
      if (rowContext == null) {
        final position = _formulaScroll.position;
        _formulaScroll.jumpTo(position.maxScrollExtent);
        await WidgetsBinding.instance.endOfFrame;
        rowContext = row.rowKey.currentContext;
      }
      if (mounted && _keyboardOpen && rowContext != null) {
        await Scrollable.ensureVisible(
          rowContext,
          alignment: 1,
          duration: const Duration(milliseconds: 120),
        );
      }
    });
  }

  void _addFormula() {
    final autoColored = _formulas.where((f) => f.autoColor).toList();
    final used = autoColored.map((f) => f.color).toSet();
    final cycleStarted =
        _autoColorCycleStarted || used.containsAll(formulaPalette);
    final color = nextFormulaColor(
      used,
      lastAutoColor: autoColored.isEmpty ? null : autoColored.last.color,
      cycleStarted: cycleStarted,
    );

    setState(() {
      _drawingRevision++;
      _formulas.add(
        _FormulaState(
          controller: TextEditingController(),
          color: color,
          autoColor: true,
          visible: true,
        ),
      );
      _autoColorCycleStarted =
          cycleStarted ||
          formulaPalette.every((paletteColor) {
            return used.contains(paletteColor) || color == paletteColor;
          });
    });
    _syncController();
  }

  Future<void> _editDomain(_FormulaState formula, int index) async {
    final labels = widget.options.presentation.labels;
    final result = await showDialog<(String, String, bool, bool)?>(
      context: context,
      builder: (_) => _DomainEditorDialog(
        title: labels
            .resolve('公式 {index} 定义域')
            .replaceAll('{index}', '${index + 1}'),
        lowerExpression: formula.domainMinController.text,
        upperExpression: formula.domainMaxController.text,
        includeLower: formula.includeDomainMin,
        includeUpper: formula.includeDomainMax,
        mathematical: _mathMode,
        showWebView: widget.initialShowWebView,
        onClipboard: (editor, action, isTargetActive) async {
          if (!mounted || !isTargetActive()) return;
          try {
            await editor.clipboard(
              action,
              isTargetActive: () => mounted && isTargetActive(),
              clipboardReader: widget.options.clipboardReader,
              clipboardWriter: widget.options.clipboardWriter,
            );
          } catch (error) {
            if (mounted && isTargetActive()) _showClipboardError(error);
          }
        },
        labelResolver: widget.options.presentation.labels.resolve,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        formula.domainMinController.text = result.$1;
        formula.domainMaxController.text = result.$2;
        formula.includeDomainMin = result.$3;
        formula.includeDomainMax = result.$4;
      });
      if (formula.committedText(_currentView).isNotEmpty) {
        _plotAll();
      } else {
        _syncController();
      }
    }
  }

  Future<void> _removeFormula(_FormulaState removing) async {
    await _flushEditors();
    if (!mounted || !_formulas.contains(removing)) return;
    final index = _formulas.indexOf(removing);
    setState(() {
      if (_activeFormula == removing) {
        _changeActiveFormula(null);
        _keyboardVisible = false;
      }
      removing.controller.dispose();
      removing.domainMinController.dispose();
      removing.domainMaxController.dispose();
      if (_formulas.length == 1) {
        _formulas[index] = _FormulaState(
          controller: TextEditingController(),
          color: formulaPalette[0],
          autoColor: true,
          visible: true,
        );
        _autoColorCycleStarted = false;
        _analysisFormulaIdentity = null;
      } else {
        _formulas.removeAt(index);
      }
      _invalidatePlots();
    });
    _removeCommittedPlots(removing.id);
    // Re-plot after deletion so the canvas reflects the remaining formulas
    _plotAll();
  }

  void _confirmRemove(_FormulaState removing) {
    final index = _formulas.indexOf(removing);
    if (index < 0) return;
    _showWorkspaceDialog(
      builder: (ctx) => widget.options.presentation.buildDialog(
        ctx,
        AlertDialog(
          title: Text(
            widget.options.presentation.labels.resolve(
              widget.options.presentation.labels.removeFormulaTitle,
            ),
          ),
          content: Text(
            widget.options.presentation.labels.withIndex(
              widget.options.presentation.labels.confirmRemoveFormula,
              index + 1,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                widget.options.presentation.labels.resolve(
                  widget.options.presentation.labels.cancel,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                _removeFormula(removing);
              },
              child: Text(
                widget.options.presentation.labels.resolve(
                  widget.options.presentation.labels.removeFormula,
                ),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleVisibility(int index) async {
    final formula = _formulas[index];
    await _flushEditors();
    if (!mounted || !_formulas.contains(formula)) return;
    setState(() {
      formula.visible = !formula.visible;
      _invalidatePlots();
    });
    if (!formula.visible) {
      final curve = _plottedFormulas.where((entry) => entry.id == formula.id);
      if (curve.isNotEmpty) formula.hiddenPlot2D = curve.first;
      final plots = _canvas3DKey.currentState?.objects.where(
        (object) => object.formulaRowId == formula.id,
      );
      if (plots != null && plots.isNotEmpty) formula.hiddenPlot3D = plots.first;
      _removeCommittedPlots(formula.id);
    }
    // Re-plot to update canvas
    _plotAll();
  }

  void _setFormulaColor(_FormulaState formula, Color color) {
    if (!_formulas.contains(formula)) return;
    final argb = color.toARGB32();
    final index = _plottedFormulas.indexWhere(
      (entry) => entry.id == formula.id,
    );
    setState(() {
      _invalidatePlots();
      formula.color = color;
      formula.autoColor = false;
      formula.hiddenPlot3D = formula.hiddenPlot3D?.copyWith(color: argb);
      formula.removedPlotStyle3D = formula.removedPlotStyle3D?.copyWith(
        color: argb,
      );
      // A style change must not submit pending expression or domain edits.
      if (index >= 0) {
        _plottedFormulas[index] = _plottedFormulas[index].copyWith(
          color: color,
          autoColor: false,
        );
      }
    });
    if (index >= 0) _canvasKey.currentState?.setFormulas(_plottedFormulas);
    _canvas3DKey.currentState?.setFormulaColor(formula.id, argb, notify: false);
    _publish3DChange();
  }

  void _showColorPicker(int formulaIndex) {
    final formula = _formulas[formulaIndex];
    final currentColor = formula.color;
    _showWorkspaceDialog(
      builder: (ctx) => widget.options.presentation.buildDialog(
        ctx,
        AlertDialog(
          title: Text(
            widget.options.presentation.labels.resolve(
              widget.options.presentation.labels.selectColorTitle,
            ),
          ),
          content: Wrap(
            spacing: MathUiTokens.canvasInset,
            runSpacing: MathUiTokens.canvasInset,
            children: [
              for (
                var swatchIndex = 0;
                swatchIndex < formulaPalette.length;
                swatchIndex++
              )
                Builder(
                  builder: (context) {
                    final color = formulaPalette[swatchIndex];
                    final selected = currentColor == color;
                    final primary = Theme.of(context).colorScheme.primary;
                    return Semantics(
                      button: true,
                      selected: selected,
                      label: widget.options.presentation.labels.withIndex(
                        widget.options.presentation.labels.formulaColorLabel,
                        swatchIndex + 1,
                      ),
                      child: SizedBox.square(
                        dimension: MathUiTokens.swatchTapTarget,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () {
                            Navigator.pop(ctx);
                            _setFormulaColor(formula, color);
                          },
                          child: Center(
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: selected
                                    ? Border.all(color: primary, width: 3)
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
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                widget.options.presentation.labels.resolve(
                  widget.options.presentation.labels.cancel,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formulaErrorDetail(String? parseError) {
    final reason = parseError?.replaceFirst(
      RegExp(r'^(?:FormatException:\s*)+'),
      '',
    );
    return reason != null && RegExp(r'^[\u4e00-\u9fff]').hasMatch(reason)
        ? reason
        : '请检查公式语法。';
  }

  void _clearFormulaError() {
    if (!_formulaPlotErrorVisible) return;
    _formulaPlotErrorVisible = false;
    if (_plotError == _formulaPlotErrorMessage) _plotError = null;
    _formulaPlotErrorMessage = null;
    if (_formulaPlotKeyboardNotice != null &&
        _keyboardNotice.value == _formulaPlotKeyboardNotice) {
      _keyboardNotice.value = null;
    }
    if (identical(_noticeTimer, _formulaPlotNoticeTimer)) {
      _noticeTimer?.cancel();
      _noticeTimer = null;
    }
    _formulaPlotNoticeTimer = null;
    final visibleToken = _visibleFormulaPlotSnackBarToken;
    final hideVisibleFormulaNotice =
        visibleToken != null &&
        _formulaPlotSnackBarTokens.contains(visibleToken);
    _formulaPlotSnackBarTokens.clear();
    _visibleFormulaPlotSnackBarToken = null;
    if (hideVisibleFormulaNotice && mounted) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    _formulaPlotKeyboardNotice = null;
  }

  void _showError(
    String template, {
    Object? detail,
    String? unresolvedDetailFallback,
    bool formulaPlotError = false,
  }) {
    final msg = detail == null
        ? template
        : template.replaceAll('{error}', '$detail');
    final presentation = widget.options.presentation;
    final localized = presentation.labels.resolve(template);
    final localizedDetail = detail == null
        ? null
        : presentation.labels.resolve('$detail');
    final detailText =
        localizedDetail != null &&
            unresolvedDetailFallback != null &&
            presentation.labels.fallbackToEnglish &&
            RegExp(r'[\u4e00-\u9fff]').hasMatch(localizedDetail)
        ? unresolvedDetailFallback
        : localizedDetail;
    final message = detail == null
        ? localized
        : localized == template
        ? presentation.labels.resolve(msg)
        : localized.replaceAll('{error}', detailText ?? '$detail');
    _plotError = message;
    if (formulaPlotError) {
      _formulaPlotErrorVisible = true;
      _formulaPlotErrorMessage = message;
    }
    _notifyHost(() => widget.controller?.onError?.call(message));
    if (!mounted) return;
    if (_keyboardOpen) {
      _noticeTimer?.cancel();
      _keyboardNotice.value = message;
      late final Timer timer;
      timer = Timer(const Duration(seconds: 2), () {
        _keyboardNotice.value = null;
        if (identical(_noticeTimer, timer)) _noticeTimer = null;
        if (identical(_formulaPlotNoticeTimer, timer)) {
          _formulaPlotNoticeTimer = null;
          _formulaPlotKeyboardNotice = null;
        }
      });
      _noticeTimer = timer;
      if (formulaPlotError) {
        _formulaPlotKeyboardNotice = message;
        _formulaPlotNoticeTimer = timer;
      }
      return;
    }
    final token = formulaPlotError ? Object() : null;
    if (token != null) _formulaPlotSnackBarTokens.add(token);
    final snackBar = SnackBar(
      content: presentation.buildError(context, message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
      onVisible: token == null
          ? null
          : () {
              if (!mounted) return;
              if (_formulaPlotSnackBarTokens.contains(token)) {
                _visibleFormulaPlotSnackBarToken = token;
              } else {
                _visibleFormulaPlotSnackBarToken = null;
                ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
              }
            },
    );
    final messenger = ScaffoldMessenger.of(context);
    final controller = messenger.showSnackBar(snackBar);
    if (token != null) {
      unawaited(
        controller.closed.then((_) {
          _formulaPlotSnackBarTokens.remove(token);
          if (identical(_visibleFormulaPlotSnackBarToken, token)) {
            _visibleFormulaPlotSnackBarToken = null;
          }
          if (_formulaPlotSnackBarTokens.isEmpty && _formulaPlotErrorVisible) {
            _formulaPlotErrorVisible = false;
            if (_plotError == _formulaPlotErrorMessage) _plotError = null;
            _formulaPlotErrorMessage = null;
          }
        }),
      );
    }
  }

  void _showStorageError(String message, Object error) {
    debugPrint('[MathDrawing] Storage operation failed: $error');
    _showError(message);
  }

  // ==================================================================
  // Build
  // ==================================================================

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final labels = widget.options.presentation.labels;

    _dirtyAtBuild = null;
    final defaultAppBar = AppBar(
      title: Text(labels.resolve(labels.pageTitle)),
      actions: [
        IconButton(
          icon: const Icon(Icons.folder_open),
          tooltip: labels.resolve('打开绘图'),
          onPressed: _openDrawingList,
        ),
        IconButton(
          icon: Icon(
            _pendingDrawingSave == null
                ? Icons.save_outlined
                : Icons.hourglass_top,
          ),
          tooltip: labels.resolve('保存绘图'),
          onPressed: _pendingDrawingSave != null
              ? null
              : () {
                  if (!_handlingBack) unawaited(_saveDrawing());
                },
        ),
        IconButton(
          icon: const Icon(Icons.save_as_outlined),
          tooltip: labels.resolve('另存为'),
          onPressed: _pendingDrawingSave != null
              ? null
              : () {
                  if (!_handlingBack) unawaited(_saveDrawing(saveAs: true));
                },
        ),
        IconButton(
          icon: Icon(Icons.add, size: 24, color: cs.primary),
          tooltip: labels.resolve(labels.addFormula),
          onPressed: () => _appendFormula(focus: _keyboardVisible),
        ),
      ],
    );
    final appBar =
        widget.options.appBarBuilder?.call(
          context,
          widget.options.showAppBar
              ? defaultAppBar
              : const PreferredSize(
                  preferredSize: Size.zero,
                  child: SizedBox.shrink(),
                ),
        ) ??
        defaultAppBar;

    final workspace = LayoutBuilder(
      builder: (context, constraints) {
        final keyboardOpen = _keyboardOpen;
        final hasModeSelector =
            widget.options.show2D &&
            widget.options.show3D &&
            (widget.options.viewSelectorBuilder != null ||
                widget.options.showViewSelector);
        final parameterPanelAvailable =
            (widget.options.showParameterControls ||
                widget.options.parameterControlsBuilder != null) &&
            _activeParameterNames.isNotEmpty;
        final hostCanvasOnlyComposition =
            !widget.options.showScaffold &&
            !widget.options.showAppBar &&
            widget.options.appBarBuilder == null &&
            widget.options.viewSelectorBuilder != null &&
            !widget.options.showFormulaEditor &&
            widget.options.formulaEditorBuilder == null &&
            !widget.options.show3DTools &&
            widget.options.threeDToolsBuilder == null &&
            !widget.options.show2DCanvasActions &&
            widget.options.canvas2DActionsBuilder == null &&
            !parameterPanelAvailable;
        final hasPanels =
            !hostCanvasOnlyComposition ||
            widget.options.showFormulaEditor ||
            widget.options.formulaEditorBuilder != null ||
            widget.options.show3DTools ||
            widget.options.threeDToolsBuilder != null ||
            widget.options.show2DCanvasActions ||
            widget.options.canvas2DActionsBuilder != null ||
            parameterPanelAvailable;
        final presentation = widget.options.presentation;
        final breakpoint = presentation.responsiveBreakpoint > 0
            ? presentation.responsiveBreakpoint
            : MathWorkspacePresentation.defaultResponsiveBreakpoint;
        final compact =
            presentation.density == MathWorkspaceDensity.compact ||
            constraints.maxWidth < breakpoint;
        final viewport = MediaQuery.sizeOf(context);
        final systemKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
        final keyboardCompactViewport = viewport.height < 500;
        final panel = _activePanel;
        final reserveFormulaRow =
            keyboardOpen &&
            widget.options.presentation.reserveFormulaRow &&
            panel == _WorkspacePanel.formula;
        final showModeSelector =
            hasModeSelector &&
            (!keyboardOpen || !keyboardCompactViewport) &&
            !systemKeyboardOpen &&
            !reserveFormulaRow &&
            constraints.maxHeight >= 76;
        final customSelectorAtShortHeight =
            hasModeSelector &&
            (!keyboardOpen || !keyboardCompactViewport) &&
            !systemKeyboardOpen &&
            !showModeSelector &&
            widget.options.viewSelectorBuilder != null;
        final showPanelTabs =
            hasPanels &&
            !keyboardOpen &&
            !systemKeyboardOpen &&
            !reserveFormulaRow &&
            constraints.maxHeight >= 240 &&
            constraints.maxHeight >=
                (customSelectorAtShortHeight ? 108.0 : 76.0);
        final canShowPanel =
            panel != null &&
            !(_currentView == ViewMode.mode3D &&
                viewport.height < 300 &&
                constraints.maxWidth < 360 &&
                panel == _WorkspacePanel.formula) &&
            (reserveFormulaRow ||
                (constraints.maxHeight >= 72 &&
                    (showPanelTabs ||
                        panel == _WorkspacePanel.formula ||
                        (panel == _WorkspacePanel.tools &&
                            _currentView == ViewMode.mode3D) ||
                        (keyboardOpen &&
                            constraints.maxHeight >= 300 &&
                            panel == _WorkspacePanel.formula))));
        final viewportLandscape =
            viewport.width / dart_math.max(1.0, viewport.height) >= 1.15;
        final hostOwnedFormulaComposition =
            presentation.responsiveBreakpoint <= 0 &&
            widget.options.formulaEditorBuilder != null &&
            !widget.options.showFormulaEditor;
        final sideBySideTools =
            _currentView == ViewMode.mode3D &&
            panel == _WorkspacePanel.tools &&
            constraints.maxWidth >= 620 &&
            !compact &&
            presentation.sideBySide3DTools;
        final wideRail =
            sideBySideTools ||
            (!compact &&
                viewportLandscape &&
                constraints.maxWidth >= 620 &&
                hasPanels &&
                (widget.options.showFormulaEditor ||
                    widget.options.formulaEditorBuilder != null) &&
                (!hostOwnedFormulaComposition || keyboardOpen));
        final selectorHeight = showModeSelector
            ? (constraints.maxHeight < 120 ? 36.0 : 44.0)
            : customSelectorAtShortHeight
            ? 32.0
            : 0.0;
        final panelTabsHeight = showPanelTabs ? 54.0 : 0.0;
        final resizeHandleHeight =
            canShowPanel &&
                !keyboardOpen &&
                !systemKeyboardOpen &&
                constraints.maxHeight >= 168
            ? 20.0
            : 0.0;
        // A short stacked workspace shares the remaining height between the
        // sheet and the plot. Keep the plot controls reachable at maximum drag.
        final sharedHeight =
            constraints.maxHeight -
            selectorHeight -
            panelTabsHeight -
            resizeHandleHeight;
        final minimumCanvasHeight = wideRail
            ? 0.0
            : showPanelTabs
            ? dart_math.min(
                sharedHeight * .55,
                dart_math.max(
                  _currentView == ViewMode.mode3D ? 206.0 : 142.0,
                  constraints.maxHeight * .18,
                ),
              )
            : constraints.maxHeight < 300 && viewport.width < 420
            ? 80.0
            : 24.0;
        final requestedKeyboardHeight = keyboardOpen
            ? mathKeyboardHeightForViewport(MediaQuery.sizeOf(context).height)
            : 0.0;
        final keyboardPreferredHeight = reserveFormulaRow
            ? viewportLandscape && constraints.maxHeight >= 300
                  ? dart_math.min(
                      dart_math.max(requestedKeyboardHeight, 240.0),
                      dart_math.max(
                        0.0,
                        constraints.maxHeight - (wideRail ? 56.0 : 80.0),
                      ),
                    )
                  : dart_math.min(
                      requestedKeyboardHeight,
                      dart_math.max(0.0, constraints.maxHeight - 80),
                    )
            : keyboardOpen && viewportLandscape && constraints.maxWidth >= 620
            ? dart_math.max(requestedKeyboardHeight, 240.0)
            : keyboardOpen &&
                  constraints.maxHeight >= 300 &&
                  (viewport.height >= 500 ||
                      viewport.width / dart_math.max(1.0, viewport.height) >=
                          1.15)
            ? dart_math.max(requestedKeyboardHeight, 240.0)
            : requestedKeyboardHeight;
        final maxPanelHeight = dart_math.max(
          0.0,
          sharedHeight - minimumCanvasHeight - keyboardPreferredHeight,
        );
        final requestedPanelHeight = compact && !_activePanelHeightWasResized
            ? panel == _WorkspacePanel.formula
                  ? dart_math.min(
                      _compactFormulaPanelHeight,
                      constraints.maxWidth < 360 ? 176.0 : 284.0,
                    )
                  : dart_math.min(
                      switch (panel) {
                        _WorkspacePanel.tools => 312.0,
                        _WorkspacePanel.table => 321.0,
                        _ => 281.0,
                      },
                      sharedHeight -
                          dart_math.min(300.0, constraints.maxHeight * .4),
                    )
            : _activePanelHeight;
        final panelHeight = canShowPanel
            ? _currentView == ViewMode.mode3D &&
                      compact &&
                      viewport.height < 300 &&
                      panel == _WorkspacePanel.formula
                  ? 48.0
                  : systemKeyboardOpen
                  ? 56.0
                  : keyboardOpen && panel == _WorkspacePanel.formula
                  ? _currentView == ViewMode.mode3D && compact
                        ? 56.0
                        : widget.options.formulaEditorBuilder != null ||
                              _formulas.length > 1 ||
                              _activeParameterNames.isNotEmpty
                        ? dart_math.min(requestedPanelHeight, maxPanelHeight)
                        : 56.0
                  : requestedPanelHeight
                        .clamp(
                          dart_math.min(compact ? 64.0 : 96.0, maxPanelHeight),
                          maxPanelHeight,
                        )
                        .toDouble()
            : 0.0;
        final visiblePanelHeight = constraints.maxHeight < 200
            ? dart_math.min(panelHeight, 80.0)
            : panelHeight;
        final keyboardHeight = keyboardOpen
            ? dart_math.min(
                keyboardPreferredHeight,
                dart_math.max(
                  0.0,
                  sharedHeight - minimumCanvasHeight - panelHeight,
                ),
              )
            : 0.0;
        final keyboard = keyboardOpen
            ? SizedBox(
                height: keyboardHeight,
                child: _workspaceRegion(
                  widget.options.keyboardBuilder,
                  widget.options.showKeyboard
                      ? _buildKeyboard()
                      : const SizedBox.shrink(),
                ),
              )
            : const SizedBox.shrink();
        final canvas = Padding(
          padding: presentation.canvasInset == null
              ? const EdgeInsets.symmetric(horizontal: 8)
              : EdgeInsets.zero,
          child: _buildAvailableCanvases(
            cs,
            panelOwns2DActions:
                canShowPanel &&
                panel == _WorkspacePanel.tools &&
                _currentView == ViewMode.mode2D,
          ),
        );
        if (wideRail) {
          return Column(
            children: [
              if (hasModeSelector &&
                  (showModeSelector ||
                      widget.options.viewSelectorBuilder != null))
                SizedBox(
                  height: selectorHeight,
                  child: _workspaceRegion(
                    widget.options.viewSelectorBuilder,
                    widget.options.showViewSelector && showModeSelector
                        ? _buildTabBar(cs)
                        : const SizedBox.shrink(),
                  ),
                ),
              Expanded(
                child: Row(
                  children: [
                    SizedBox(
                      width: sideBySideTools
                          ? (constraints.maxWidth * .30).clamp(80.0, 300.0)
                          : (constraints.maxWidth * .34).clamp(300.0, 390.0),
                      child: Column(
                        children: [
                          if (showPanelTabs) _buildWorkspacePanelTabs(cs),
                          if (canShowPanel)
                            SizedBox(
                              key: const Key('workspace-panel-content'),
                              height: visiblePanelHeight,
                              child: _buildWorkspacePanel(cs, panel),
                            ),
                          if (resizeHandleHeight > 0)
                            _buildPanelResizeHandle(
                              cs,
                              maxPanelHeight,
                              visiblePanelHeight,
                            ),
                          if (keyboardOpen)
                            Flexible(fit: FlexFit.loose, child: keyboard),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: canvas),
                  ],
                ),
              ),
              if (keyboardOpen) _buildFallbackEditor(),
            ],
          );
        }
        return Column(
          children: [
            if (hasModeSelector &&
                (showModeSelector ||
                    widget.options.viewSelectorBuilder != null))
              SizedBox(
                height: selectorHeight,
                child: _workspaceRegion(
                  widget.options.viewSelectorBuilder,
                  widget.options.showViewSelector && showModeSelector
                      ? _buildTabBar(cs)
                      : const SizedBox.shrink(),
                ),
              ),
            if (showPanelTabs) _buildWorkspacePanelTabs(cs),
            if (canShowPanel)
              SizedBox(
                key: const Key('workspace-panel-content'),
                height: visiblePanelHeight,
                child: _buildWorkspacePanel(cs, panel),
              ),
            if (resizeHandleHeight > 0)
              _buildPanelResizeHandle(cs, maxPanelHeight, visiblePanelHeight),
            Expanded(child: canvas),
            if (keyboardOpen) keyboard,
            if (keyboardOpen) _buildFallbackEditor(),
          ],
        );
      },
    );

    canPopNotifier.updateKeyboardVisibility(_keyboardVisible);
    if (_reportedKeyboardVisibility != _keyboardVisible) {
      final visibility = _keyboardVisible;
      _reportedKeyboardVisibility = visibility;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.options.onKeyboardVisibilityChanged?.call(visibility);
        }
      });
    }
    return widget.options.showScaffold
        ? Scaffold(
            resizeToAvoidBottomInset: widget.options.resizeToAvoidBottomInset,
            appBar:
                widget.options.showAppBar ||
                    widget.options.appBarBuilder != null
                ? appBar
                : null,
            body: workspace,
          )
        : workspace;
  }

  Widget _buildWorkspacePanelTabs(ColorScheme cs) {
    const panels = [
      (_WorkspacePanel.formula, '公式', Icons.functions_rounded),
      (_WorkspacePanel.tools, '工具', Icons.design_services_outlined),
      (_WorkspacePanel.table, '表格', Icons.table_chart_outlined),
      (_WorkspacePanel.data, '数据', Icons.insert_chart_outlined),
    ];
    return RepaintBoundary(
      key: const Key('workspace-panel-tabs'),
      child: Container(
        height: 54,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: cs.surface,
          border: Border(bottom: BorderSide(color: cs.outlineVariant)),
        ),
        child: Row(
          children: [
            for (final item in panels)
              Builder(
                builder: (context) {
                  final enabled = switch (item.$1) {
                    _WorkspacePanel.formula =>
                      widget.options.showFormulaEditor ||
                          widget.options.formulaEditorBuilder != null ||
                          ((widget.options.showParameterControls ||
                                  widget.options.parameterControlsBuilder !=
                                      null) &&
                              _activeParameterNames.isNotEmpty) ||
                          _algebraRecordsForCurrentMode.isNotEmpty ||
                          _algebraObjectsForCurrentMode.isNotEmpty,
                    _WorkspacePanel.tools =>
                      _currentView == ViewMode.mode3D
                          ? widget.options.show3DTools ||
                                widget.options.threeDToolsBuilder != null
                          : widget.options.show2DCanvasActions ||
                                widget.options.canvas2DActionsBuilder != null,
                    _WorkspacePanel.table || _WorkspacePanel.data => true,
                  };
                  final label = widget.options.presentation.labels.resolve(
                    item.$2,
                  );
                  final selected = enabled && _activePanel == item.$1;
                  final color = selected
                      ? cs.onSecondaryContainer
                      : cs.onSurfaceVariant;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Semantics(
                        button: true,
                        enabled: enabled,
                        selected: selected,
                        label: label,
                        excludeSemantics: true,
                        onTap: enabled
                            ? () => _selectWorkspacePanel(item.$1)
                            : null,
                        child: Tooltip(
                          message: label,
                          child: Opacity(
                            opacity: enabled ? 1 : .38,
                            child: Material(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(24),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(24),
                                onTap: enabled
                                    ? () => unawaited(
                                        _selectWorkspacePanel(item.$1),
                                      )
                                    : null,
                                child: Center(
                                  child: Ink(
                                    height: 38,
                                    width: double.infinity,
                                    decoration: ShapeDecoration(
                                      shape: const StadiumBorder(),
                                      color: selected
                                          ? cs.secondaryContainer
                                          : Colors.transparent,
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              item.$3,
                                              size: 20,
                                              color: color,
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              label,
                                              maxLines: 1,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelLarge
                                                  ?.copyWith(
                                                    color: color,
                                                    fontWeight: selected
                                                        ? FontWeight.w600
                                                        : FontWeight.w500,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _selectWorkspacePanel(_WorkspacePanel requested) async {
    final closingFormula =
        requested == _WorkspacePanel.formula &&
        _activePanel == _WorkspacePanel.formula;
    if (_keyboardOpen &&
        (requested != _WorkspacePanel.formula || closingFormula)) {
      _dismissKeyboard();
      await _flushEditors();
      if (!mounted) return;
    }
    setState(() {
      final next = _activePanel == requested ? null : requested;
      if (_currentView == ViewMode.mode2D) {
        _panelFor2D = next;
      } else {
        _panelFor3D = next;
      }
    });
  }

  double get _compactFormulaPanelHeight {
    final formulaCount = widget.options.showFormulaEditor
        ? _formulas.length
        : 0;
    final parameterCount = _activeParameterNames.isEmpty ? 0 : 1;
    final algebraCount =
        _algebraRecordsForCurrentMode.length +
        _algebraObjectsForCurrentMode.length;
    return (72.0 +
            dart_math.max(0, formulaCount - 1) * 56.0 +
            parameterCount * 72.0 +
            algebraCount * 57.0 +
            (_showSceneHistoryActions ? 50.0 : 0.0))
        .clamp(72.0, 284.0)
        .toDouble();
  }

  Widget _buildPanelResizeHandle(
    ColorScheme cs,
    double maximum,
    double visibleHeight,
  ) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onVerticalDragStart: (_) {
      if (_currentView == ViewMode.mode2D) {
        _panelHeight2D = visibleHeight;
      } else {
        _panelHeight3D = visibleHeight;
      }
    },
    onVerticalDragUpdate: (details) {
      final next = (_activePanelHeight + details.delta.dy)
          .clamp(dart_math.min(64.0, maximum), maximum)
          .toDouble();
      setState(() {
        if (_currentView == ViewMode.mode2D) {
          _panelHeight2D = next;
          _panelHeightResized2D = true;
        } else {
          _panelHeight3D = next;
          _panelHeightResized3D = true;
        }
      });
    },
    child: SizedBox(
      key: const Key('workspace-panel-resize'),
      height: 20,
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Color.lerp(cs.outlineVariant, cs.outline, .5),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    ),
  );

  Widget _buildWorkspacePanel(ColorScheme cs, _WorkspacePanel panel) =>
      switch (panel) {
        _WorkspacePanel.formula => _buildFormulaPanel(cs),
        _WorkspacePanel.tools => _buildToolsPanel(cs),
        _WorkspacePanel.table => _buildSampleTable(cs),
        _WorkspacePanel.data => _buildDataPanel(cs),
      };

  void _fit2DCanvas() {
    final controller = widget.controller;
    if (controller != null) {
      controller.fitToView();
    } else {
      _canvasKey.currentState?.fitToView();
    }
  }

  void _zoomIn2DCanvas() {
    final controller = widget.controller;
    if (controller != null) {
      controller.zoomIn();
    } else {
      _canvasKey.currentState?.zoomIn();
    }
  }

  void _zoomOut2DCanvas() {
    final controller = widget.controller;
    if (controller != null) {
      controller.zoomOut();
    } else {
      _canvasKey.currentState?.zoomOut();
    }
  }

  Widget _buildToolsPanel(ColorScheme cs) {
    if (_currentView == ViewMode.mode3D) {
      return _build3DToolsPanel(cs);
    }
    return _workspaceRegion(
      widget.options.canvas2DActionsBuilder,
      widget.options.show2DCanvasActions
          ? SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MathToolPickerGrid<Math2DWorkspaceAction>(
                    items: Math2DWorkspaceAction.values,
                    selected: _active2DAction,
                    nameOf: (action) => switch (action) {
                      Math2DWorkspaceAction.fitView => '适合视图',
                      Math2DWorkspaceAction.zoomIn => '放大',
                      Math2DWorkspaceAction.zoomOut => '缩小',
                      Math2DWorkspaceAction.plotFormula => '绘制公式',
                    },
                    tooltipOf: (action) => switch (action) {
                      Math2DWorkspaceAction.fitView => '适合视图',
                      Math2DWorkspaceAction.zoomIn => '放大',
                      Math2DWorkspaceAction.zoomOut => '缩小',
                      Math2DWorkspaceAction.plotFormula => '绘制公式',
                    },
                    iconOf: (action) => switch (action) {
                      Math2DWorkspaceAction.fitView =>
                        Icons.filter_center_focus,
                      Math2DWorkspaceAction.zoomIn => Icons.zoom_in,
                      Math2DWorkspaceAction.zoomOut => Icons.zoom_out,
                      Math2DWorkspaceAction.plotFormula => Icons.play_arrow,
                    },
                    labelResolver: widget.options.presentation.labels.resolve,
                    onSelected: _select2DAction,
                  ),
                  Math2DToolCatalogPicker(
                    selected: _canvas2DTool,
                    onSelected: _select2DTool,
                    labelResolver: widget.options.presentation.labels.resolve,
                  ),
                  if (_active2DTool == Math2DToolId.regularPolygon)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(widget.options.presentation.labels.resolve('边数')),
                        IconButton(
                          tooltip: widget.options.presentation.labels.resolve(
                            '减少边数',
                          ),
                          onPressed: _polygonSides > 3
                              ? () => _setPolygonSides(_polygonSides - 1)
                              : null,
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        Text('$_polygonSides'),
                        IconButton(
                          tooltip: widget.options.presentation.labels.resolve(
                            '增加边数',
                          ),
                          onPressed: _polygonSides < 12
                              ? () => _setPolygonSides(_polygonSides + 1)
                              : null,
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _build3DToolsPanel(ColorScheme cs) => _workspaceRegion(
    widget.options.threeDToolsBuilder,
    widget.options.show3DTools
        ? Math3DToolbar(
            key: _math3DToolbarKey,
            activeTool: _current3DTool,
            useCompactGroupedEntries: true,
            polygonSides: _polygonSides,
            labelResolver: widget.options.presentation.labels.resolve,
            onPolygonSidesChanged: _setPolygonSides,
            instruction: _current3DTool == ConstructionTool.move
                ? null
                : _currentToolInstruction(),
            instructionIsResolved: true,
            labelsVisible:
                _canvas3DKey.currentState?.showLabels ??
                _restoredSnapshot?.showLabels3D ??
                true,
            onToolSelected: _select3DToolFromPanel,
          )
        : const SizedBox.shrink(),
  );

  Widget _buildSampleTable(ColorScheme cs) {
    final mode = _currentView == ViewMode.mode3D ? '3d' : '2d';
    final data = _linkedWorksheetData(mode);
    return MathWorksheet(
      key: ValueKey('worksheet:$mode'),
      mode: mode,
      data: data,
      labelResolver: widget.options.presentation.labels.resolve,
      history: _worksheetHistory.putIfAbsent(mode, MathWorksheetHistory.new),
      parameterValues: {
        for (final name in _activeParameterNames)
          if (_parameters[name] != null) name: _parameters[name]!.value,
      },
      onChanged: (worksheet) {
        _previewBase.remove(mode);
        _previewSelection.remove(mode);
        final previous = _worksheets[mode];
        _worksheets[mode] = worksheet;
        if (previous?.analysisOptions['fitId'] != null) {
          _setAnalysis(worksheet, _output(previous!));
        }
        if (mode == '2d') {
          _worksheetPoints2D.value = _worksheetGraphPoints(
            worksheet,
            mode: mode,
          );
        } else {
          _refreshWorksheetPoints3D(worksheet);
        }
        _restoredSnapshot = _makeSnapshot();
        _syncController();
      },
    );
  }

  List<Offset> _worksheetGraphPoints(
    MathWorksheetData? worksheet, {
    required String mode,
  }) {
    if (worksheet == null) return const [];
    final evaluated = evaluateWorksheet(
      worksheet,
      parameterValues: {
        for (final name in _activeParameterNames)
          if (_parameters[name] != null) name: _parameters[name]!.value,
      },
    );
    final scatter = worksheet.analysisOptions['scatterAxes'];
    if (scatter is List &&
        scatter.length == 2 &&
        scatter.every((v) => v is String)) {
      return [
        for (final p in dataPoints(evaluated, scatter.cast<String>()))
          Offset(p[0], p[1]),
      ];
    }
    final graphColumn = _linkedFormulaColumn(worksheet, 0);
    return [
      for (final row in evaluated.rows)
        if (row.values['x'] case final x? when x.isFinite)
          if ((row.values[graphColumn] ?? row.values[mode == '2d' ? 'y' : 'z'])
              case final y? when y.isFinite)
            Offset(x, y),
    ];
  }

  String? _linkedFormulaColumn(MathWorksheetData worksheet, int index) {
    final managed = worksheet.analysisOptions['linkedFormulaColumns'];
    if (managed is List) {
      return index < managed.length && managed[index] is String
          ? managed[index] as String
          : null;
    }
    return 'f${index + 1}';
  }

  MathWorksheetData _linkedWorksheetData(String mode) {
    final saved = _worksheets[mode];
    final managedColumns =
        saved?.analysisOptions['linkedFormulaColumns'] is List
        ? (saved!.analysisOptions['linkedFormulaColumns'] as List)
              .whereType<String>()
              .toSet()
        : <String>{};
    final userColumns = <String, String>{
      if (saved != null)
        for (final entry in saved.calculatedColumns.entries)
          if (!managedColumns.contains(entry.key)) entry.key: entry.value,
    };
    // Keep a selected formula column bound to its row across deletion,
    // insertion and undo. Reserve missing sources so another row cannot
    // silently inherit a fit or scatter axis.
    final savedIds =
        (saved?.rawSources.isEmpty ?? true) &&
            _previewSelection.containsKey(mode)
        ? _previewSelection[mode]!['formulaColumnIds']
        : saved?.analysisOptions['formulaColumnIds'];
    final ids = <String, String>{
      if (savedIds is Map)
        for (final entry in savedIds.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
    };
    final columnById = {
      for (final entry in ids.entries) entry.value: entry.key,
    };
    final linked = <String, String>{};
    final usedColumns = <String>{
      ...userColumns.keys,
      ...?saved?.rawSources.keys,
      ...?_worksheetHistory[mode]?.reservedColumns,
    };
    // Do not let an auto-generated formula name take over a missing raw
    // axis, including one that can still be restored by data undo.
    for (final options in [
      if (saved != null) saved.analysisOptions,
      ...?_dataUndo[mode],
      ...?_dataRedo[mode],
    ]) {
      for (final key in ['dataAxes', 'fitAxes', 'scatterAxes']) {
        final axes = options[key];
        if (axes is List) {
          usedColumns.addAll(
            axes.whereType<String>().where((name) => !ids.containsKey(name)),
          );
        }
      }
    }
    for (var index = 0; index < _formulas.length; index++) {
      if (_worksheets.values.any(
        (sheet) => sheet.analysisOptions['fitId'] == _formulas[index].id,
      ))
        continue;
      final source = _formulas[index].controller.text.trim();
      if (source.isEmpty) continue;
      final rowId = _formulas[index].id;
      var key = columnById[rowId] ?? 'f${index + 1}';
      bool unavailable(String name) =>
          usedColumns.contains(name) ||
          (ids.containsKey(name) && ids[name] != rowId);
      if (unavailable(key)) {
        final base = 'formula_${index + 1}';
        key = base;
        var suffix = 2;
        while (unavailable(key)) {
          key = '${base}_$suffix';
          suffix++;
        }
      }
      usedColumns.add(key);
      ids[key] = rowId;
      linked[key] = source;
    }
    return MathWorksheetData(
      mode: mode,
      rawSources: saved?.rawSources ?? const {},
      calculatedColumns: {...userColumns, ...linked},
      sampling: saved?.sampling ?? const {},
      analysisOptions: {
        if (saved != null) ...saved.analysisOptions,
        if ((saved?.rawSources.isEmpty ?? true) &&
            _previewSelection[mode]?['dataAxes'] != null)
          'dataAxes': _previewSelection[mode]!['dataAxes'],
        'linkedFormulaColumns': linked.keys.toList(),
        'formulaColumnIds': ids,
      },
    );
  }

  void _refreshLinkedWorksheetPoints() {
    for (final mode in ['2d', '3d']) {
      if (_worksheets[mode]?.analysisOptions['fitId'] != null) {
        final sheet = _linkedWorksheetData(mode);
        _refreshDataFit(sheet, _evaluateData(sheet));
      }
    }
    final data2D = _worksheets['2d'];
    if (data2D != null) {
      final points = _worksheetGraphPoints(
        _linkedWorksheetData('2d'),
        mode: '2d',
      );
      if (!listEquals(_worksheetPoints2D.value, points)) {
        _worksheetPoints2D.value = points;
      }
    }
    if (_worksheets['3d'] != null) {
      _refreshWorksheetPoints3D(_linkedWorksheetData('3d'));
    }
  }

  void _restoreWorksheetRelationships(MathDrawingSnapshot snapshot) {
    final canvas = _canvas3DKey.currentState;
    if (canvas == null) return;
    // Older clouds numbered only valid points. Match those IDs to the same
    // ordered samples once at restore, before resolving any scene links.
    const prefix = 'worksheet-p09:';
    final saved = {
      for (final item in snapshot.scene3D)
        if (item.documentId.startsWith(prefix)) item.documentId: item,
    };
    final current = canvas.objects
        .where((item) => item.documentId.startsWith(prefix))
        .toList();
    final remap = <String, String>{};
    if (saved.length == current.length &&
        current.indexed.every(
          (pair) => saved['$prefix${pair.$1}']?.point == pair.$2.point,
        )) {
      for (final (index, item) in current.indexed) {
        remap['$prefix$index'] = item.documentId;
      }
    }
    String resolve(String id) => remap[id] ?? id;
    canvas.restoreDocumentRelationships(
      pointAttachments: [
        for (final link in snapshot.pointAttachments3D)
          PointAttachment(
            pointId: resolve(link.pointId),
            targetId: resolve(link.targetId),
          ),
      ],
      constructionDependencies: [
        for (final link in snapshot.constructionDependencies3D)
          ConstructionDependency(
            objectId: resolve(link.objectId),
            tool: link.tool,
            inputPoints: link.inputPoints,
            sourcePointIds: [
              for (final id in link.sourcePointIds)
                if (id == null) null else resolve(id),
            ],
            workingPlaneNormal: link.workingPlaneNormal,
            polygonSides: link.polygonSides,
          ),
      ],
    );
  }

  void _refreshWorksheetPoints3D([MathWorksheetData? worksheet]) {
    final canvas = _canvas3DKey.currentState;
    if (canvas == null) return;
    final data = worksheet ?? _worksheets['3d'];
    final evaluated = data == null
        ? const EvaluatedWorksheet(columns: [], rows: [])
        : evaluateWorksheet(
            data,
            parameterValues: {
              for (final name in _activeParameterNames)
                if (_parameters[name] != null) name: _parameters[name]!.value,
            },
          );
    final points = <Object3D>[];
    final rowIds = data == null
        ? const <int>[]
        : worksheetRowIds(data, evaluated.rows.length);
    for (final (index, row) in evaluated.rows.indexed) {
      final scatter = data!.analysisOptions['scatterAxes'];
      final custom = scatter is List && scatter.length == 3;
      final x = row.values[custom ? scatter[0] : 'x'];
      final y = row.values[custom ? scatter[1] : 'y'];
      final z = custom
          ? row.values[scatter[2]]
          : row.values[_linkedFormulaColumn(data, 0)] ?? row.values['z'];
      if (x == null ||
          y == null ||
          z == null ||
          !x.isFinite ||
          !y.isFinite ||
          !z.isFinite) {
        continue;
      }
      points.add(
        Object3D.point(
          Point3D(x, y, z),
          color: 0xFF6750A4,
          label: 'W${index + 1}',
        ).copyWith(documentId: 'worksheet-p09:${rowIds[index]}'),
      );
    }
    final current = canvas.objects
        .where((object) => object.documentId.startsWith('worksheet-p09:'))
        .toList();
    final unchanged =
        current.length == points.length &&
        List.generate(current.length, (index) {
          final previous = current[index];
          final next = points[index];
          return previous.documentId == next.documentId &&
              previous.label == next.label &&
              previous.point.x == next.point.x &&
              previous.point.y == next.point.y &&
              previous.point.z == next.point.z;
        }).every((same) => same);
    if (unchanged) return;
    // Both worksheet and analysis undo can bring the same source back.
    // Retain only links displaced by the temporary absence of that source.
    final absent = current.map((p) => p.documentId).toSet()
      ..removeAll(points.map((p) => p.documentId));
    for (final link in canvas.documentPointAttachments) {
      if (absent.contains(link.pointId) || absent.contains(link.targetId)) {
        _displacedAttachments[link.pointId] = link;
      }
    }
    for (final link in canvas.documentConstructionDependencies) {
      if (link.sourcePointIds.any(absent.contains)) {
        _displacedDependencies[link.objectId] = link;
      }
    }
    canvas.replaceWorksheetPoints(
      points,
      recoveredAttachments: _displacedAttachments.values.toList(),
      recoveredDependencies: _displacedDependencies.values.toList(),
    );
    final ids = canvas.objects.map((o) => o.documentId).toSet();
    _displacedAttachments.removeWhere(
      (key, link) => ids.contains(key) && ids.contains(link.targetId),
    );
    _displacedDependencies.removeWhere(
      (key, link) =>
          !ids.contains(key) ||
          link.sourcePointIds.every((id) => id == null || ids.contains(id)),
    );
  }

  MathWorksheetData _analysisSheet(String mode) {
    final data = _linkedWorksheetData(mode);
    if (data.rawSources.isNotEmpty) return data;
    // Match the initial worksheet grid without persisting a visit to the tab.
    return MathWorksheetData(
      mode: mode,
      rawSources: {
        'x': [for (var i = -5; i <= 5; i++) '$i'],
        'y': List.filled(11, '0'),
        if (mode == '3d') 'z': List.filled(11, '0'),
      },
      calculatedColumns: data.calculatedColumns,
      sampling: data.sampling,
      analysisOptions: data.analysisOptions,
    );
  }

  EvaluatedWorksheet _evaluateData(MathWorksheetData sheet) =>
      evaluateWorksheet(
        sheet,
        parameterValues: {
          for (final name in _activeParameterNames)
            if (_parameters[name] != null) name: _parameters[name]!.value,
        },
      );

  void _setAnalysis(MathWorksheetData data, Map<String, dynamic> changes) {
    _worksheets[data.mode] = MathWorksheetData(
      mode: data.mode,
      rawSources: data.rawSources,
      calculatedColumns: data.calculatedColumns,
      sampling: data.sampling,
      analysisOptions: {
        ...data.analysisOptions,
        ...changes,
      }..removeWhere((key, value) => changes.containsKey(key) && value == null),
    );
  }

  Map<String, dynamic> _output(MathWorksheetData data) => {
    for (final key in [
      'scatterAxes',
      'fitKind',
      'fitAxes',
      'fitId',
      'fitSource',
    ])
      key: data.analysisOptions[key],
  };

  void _applyData(
    String mode,
    Map<String, dynamic> changes, {
    bool undo = false,
    bool redo = false,
  }) {
    final data = _analysisSheet(mode);
    final previous = _output(data);
    if (_worksheets[mode]?.rawSources.isEmpty ?? true) {
      _previewBase[mode] = _worksheets[mode];
    }
    final history = (undo ? _dataRedo : _dataUndo).putIfAbsent(mode, () => []);
    history.add(previous);
    if (history.length > 50) {
      history.removeAt(0);
      if (!undo) _previewBase.remove(mode);
    }
    if (!undo && !redo) _dataRedo[mode]?.clear();
    final oldId = previous['fitId'];
    if (changes.containsKey('fitId') &&
        oldId != null &&
        oldId != changes['fitId']) {
      final row = _formulas
          .where(
            (f) => f.id == oldId && f.controller.text == previous['fitSource'],
          )
          .firstOrNull;
      if (row != null) {
        previous['removedFitRow'] = _formulaEntryForSnapshot(row);
        if (_activeFormula == row) _changeActiveFormula(null);
        _removeCommittedPlots(row.id);
        _formulas.remove(row);
        if (_formulas.isEmpty) {
          _formulas.add(
            _FormulaState(
              controller: TextEditingController(),
              color: formulaPalette.first,
            ),
          );
          _autoColorCycleStarted = false;
          _analysisFormulaIdentity = null;
        }
        row.controller.dispose();
        row.domainMinController.dispose();
        row.domainMaxController.dispose();
      }
    }
    if (changes['fitId'] != null && changes['fitId'] == oldId) {
      changes['fitSource'] = previous['fitSource'];
    }
    // Presentation belongs only to in-memory history, never worksheet JSON.
    final removed = changes.remove('removedFitRow');
    _setAnalysis(data, changes);
    final id = changes['fitId'];
    if (id is String && !_formulas.any((f) => f.id == id)) {
      _formulas.add(
        removed is FormulaEntry
            ? (_formulaStateFromEntry(removed)..controller.clear())
            : _FormulaState(
                id: id,
                controller: TextEditingController(),
                color: formulaPalette[_formulas.length % formulaPalette.length],
              ),
      );
      _setAnalysis(_worksheets[mode]!, {'fitSource': ''});
    }
    if (undo && _dataUndo[mode]!.isEmpty && _previewBase.containsKey(mode)) {
      _previewSelection[mode] = {
        'dataAxes': data.analysisOptions['dataAxes'],
        'formulaColumnIds': data.analysisOptions['formulaColumnIds'],
      };
      final original = _previewBase.remove(mode);
      if (original == null) {
        _worksheets.remove(mode);
        if (mode == '2d') {
          _worksheetPoints2D.value = const [];
        } else {
          _refreshWorksheetPoints3D();
        }
      } else {
        _worksheets[mode] = original;
      }
    }
    setState(() {});
    _syncController();
  }

  void _refreshDataFit(MathWorksheetData sheet, EvaluatedWorksheet evaluated) {
    final options = sheet.analysisOptions;
    final id = options['fitId'];
    if (id is! String) return;
    final row = _formulas.where((f) => f.id == id).firstOrNull;
    // A manual formula edit breaks the link and becomes user-owned.
    if (row == null || row.controller.text != options['fitSource']) {
      _setAnalysis(sheet, {
        'fitKind': null,
        'fitAxes': null,
        'fitId': null,
        'fitSource': null,
      });
      // Keep scatter transitions independently undoable. Never replay the
      // detached formula, even if it shared a history entry with scatter.
      for (final stack in [_dataUndo[sheet.mode], _dataRedo[sheet.mode]]) {
        if (stack == null) continue;
        Object? current = options['scatterAxes'];
        for (var i = stack.length - 1; i >= 0; i--) {
          final axes = stack[i]['scatterAxes'];
          if (axes == current ||
              (axes is List && current is List && listEquals(axes, current))) {
            stack.removeAt(i);
          } else {
            stack[i] = {'scatterAxes': axes};
            current = axes;
          }
        }
      }
      if (_dataUndo[sheet.mode]?.isEmpty ?? true)
        _previewBase.remove(sheet.mode);
      return;
    }
    final axes = options['fitAxes'];
    final kind = Fit.values
        .where(
          (k) =>
              k.name == options['fitKind'] && k.spatial == (sheet.mode == '3d'),
        )
        .firstOrNull;
    if (kind == null ||
        axes is! List ||
        axes.length != (kind.spatial ? 3 : 2) ||
        axes.any((key) => key is! String))
      return;
    var source =
        fitData(
          kind,
          dataPoints(evaluated, axes.whereType<String>().toList()),
        )?.expression ??
        '';
    if (row.controller.text == source) return;
    if (source.isNotEmpty && hasEmptyFitMesh(kind, source)) source = '';
    if (row.controller.text == source) return;
    row.replaceSource();
    row.controller.text = source;
    _setAnalysis(sheet, {'fitSource': source});
    row.hiddenPlot2D = null;
    row.hiddenPlot3D = null;
    if (source.isEmpty) {
      _removeCommittedPlots(id);
    } else if (!kind.spatial) {
      row.committedText2D = source;
      final entry = _formulaEntryForSnapshot(row).copyWith(visible: true);
      if (!row.visible) row.hiddenPlot2D = entry;
      _plottedFormulas = [
        for (final previous in _plottedFormulas)
          if (previous.id != id) previous,
        if (row.visible) entry,
      ];
      _refreshParameterCurves();
    } else {
      row.committedText3D = source;
      final canvas = _canvas3DKey.currentState;
      final object = _sampleFormula3D(
        source,
        row.color.toARGB32(),
      )?.copyWith(formulaRowId: id, documentId: 'formula-plot-3d:$id');
      if (!row.visible) row.hiddenPlot3D = object;
      if (canvas != null)
        canvas.replaceFormulaObjects([
          for (final item in canvas.objects)
            if (item.formulaRowId != null && item.formulaRowId != id) item,
          if (object != null && row.visible) object,
        ]);
    }
  }

  Widget _buildDataPanel(ColorScheme cs) {
    final spatial = _currentView == ViewMode.mode3D;
    final mode = spatial ? '3d' : '2d';
    final data = _analysisSheet(mode);
    final options = data.analysisOptions;
    final undo = _dataUndo[mode], redo = _dataRedo[mode];
    return MathDataPanel(
      key: ValueKey('data:$mode'),
      sheet: _evaluateData(data),
      spatial: spatial,
      capped:
          data.rawSources.values.any((v) => v.length > 2000) ||
          data.rawSources.length + data.calculatedColumns.length > 32,
      options: options,
      label: widget.options.presentation.labels.resolve,
      onSelect: (axes) {
        if (_worksheets[mode]?.rawSources.isEmpty ?? true) {
          setState(
            () => _previewSelection[mode] = {
              'dataAxes': axes,
              'formulaColumnIds': options['formulaColumnIds'],
            },
          );
          return;
        }
        setState(() => _setAnalysis(data, {'dataAxes': axes}));
        _syncController();
      },
      onApply: (axes, kind) => _applyData(
        mode,
        kind == null
            ? {'scatterAxes': axes}
            : {
                'fitKind': kind.name,
                'fitAxes': axes,
                'fitId': options['fitId'] ?? _FormulaState._newId(),
              },
      ),
      undo: undo == null || undo.isEmpty
          ? null
          : () => _applyData(mode, undo.removeLast(), undo: true),
      redo: redo == null || redo.isEmpty
          ? null
          : () => _applyData(mode, redo.removeLast(), redo: true),
    );
  }

  Widget _workspaceRegion(
    MathWorkspaceRegionBuilder? builder,
    Widget defaultContent,
  ) => builder?.call(context, defaultContent, _regionActions) ?? defaultContent;

  Widget _buildFormulaPanel(ColorScheme cs) {
    final panel = _buildFormulaPanelContent(cs);
    if (!kIsWeb) return panel;
    return Focus(
      focusNode: _loadingFocus,
      skipTraversal: true,
      onKeyEvent: _handleLoadingKey,
      child: panel,
    );
  }

  Widget _buildFormulaPanelContent(ColorScheme cs) {
    final formulaBuilder = widget.options.formulaEditorBuilder;
    if (formulaBuilder == null) return _buildFormulaList(cs);

    // A host can replace the editor without using the supplied list.
    // Keep the separate parameter slot reachable in either case.
    final editor = _workspaceRegion(
      formulaBuilder,
      widget.options.showFormulaEditor
          ? _buildFormulaList(cs, includeParameters: false)
          : const SizedBox.shrink(),
    );
    final parameters = _buildParameterControls(cs);
    if (parameters == null) return editor;
    return LayoutBuilder(
      builder: (context, bounds) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: editor),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: bounds.maxHeight * .45),
            child: SingleChildScrollView(primary: false, child: parameters),
          ),
        ],
      ),
    );
  }

  Widget _buildAvailableCanvases(
    ColorScheme cs, {
    bool panelOwns2DActions = false,
  }) => Stack(
    fit: StackFit.expand,
    children: [
      _buildCanvasContent(cs, panelOwns2DActions: panelOwns2DActions),
      Center(
        child: ValueListenableBuilder<String?>(
          valueListenable: _keyboardNotice,
          builder: (context, message, _) => message == null
              ? const SizedBox.shrink()
              : Semantics(
                  liveRegion: true,
                  child: Material(
                    color: cs.errorContainer,
                    borderRadius: BorderRadius.circular(
                      MathUiTokens.cornerRadius,
                    ),
                    textStyle: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: cs.onErrorContainer),
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.all(8),
                      child: widget.options.presentation.buildError(
                        context,
                        message,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ],
  );

  Widget _buildCanvasContent(
    ColorScheme cs, {
    bool panelOwns2DActions = false,
  }) {
    if (widget.options.show2D && widget.options.show3D) {
      return IndexedStack(
        index: _currentView == ViewMode.mode2D ? 0 : 1,
        children: [
          _buildCanvas(cs, panelOwns2DActions: panelOwns2DActions),
          _build3DCanvas(cs),
        ],
      );
    }
    return widget.options.show2D
        ? _buildCanvas(cs, panelOwns2DActions: panelOwns2DActions)
        : _build3DCanvas(cs);
  }

  Widget _buildKeyboard() {
    final editor = _activeEditor;
    return MathKeyboard(
      enabled: _isEditorInputReady(editor),
      supportsStructuralNavigation:
          editor?.supportsStructuralNavigation ?? false,
      supportsStructuredEditing: editor?.supportsStructuredEditing ?? false,
      activeLabel: widget.options.presentation.labels.withIndex(
        widget.options.presentation.labels.formulaLabel,
        _formulas.indexOf(_activeFormula!) + 1,
      ),
      location: widget.options.presentation.labels.resolve(
        editor?.location ?? '公式',
      ),
      onCommand: _sendEditorCommand,
      onDismiss: _dismissKeyboard,
      onCancel: _cancelCurrentFormulaEdit,
      onPlot: _plotExplicitly,
      plotLabel: widget.options.presentation.labels.resolve(
        widget.options.presentation.labels.plotFormula,
      ),
      labelResolver: widget.options.presentation.labels.resolve,
      dialogBuilder: widget.options.presentation.buildDialog,
      persistenceEnabled: widget.options.persistence.enabled,
      preferenceNamespace: widget.options.persistence.namespace,
    );
  }

  Widget _buildFallbackEditor() => Offstage(
    offstage: true,
    child: Material(
      type: MaterialType.transparency,
      child: MathFormulaField(
        key: _fallbackEditorKey,
        controller: _activeFormula!.controller,
        mathematical: true,
        allowModeSwitch: false,
        showWebView: false,
        label: widget.options.presentation.labels.withIndex(
          widget.options.presentation.labels.formulaLabel,
          _formulas.indexOf(_activeFormula!) + 1,
        ),
        labelResolver: widget.options.presentation.labels.resolve,
        errorBuilder: widget.options.presentation.errorBuilder,
        onModeChanged: (_) {},
        onActivate: () => _activateFormulaFromEditor(_activeFormula!),
        onActivationStarted: _markFormulaActivationStarted,
        onChanged: () {
          final activeFormula = _activeFormula;
          if (_formulaPlotErrorVisible &&
              activeFormula != null &&
              MathExpression.fromInput(activeFormula.controller.text).isValid) {
            _clearFormulaError();
          }
          if (mounted) setState(() {});
        },
        onSubmitted: _plotExplicitly,
        onReadyChanged: () {
          if (mounted) setState(() {});
        },
        onCaretChanged: () {
          if (mounted) setState(() {});
        },
      ),
    ),
  );

  MathFormulaFieldState? get _activeEditor => _editorFor(_activeFormula);

  void _markFormulaActivationStarted() {
    _keyboardDismissalRequested = false;
  }

  void _activateFormulaFromEditor(_FormulaState formula) {
    if (_keyboardDismissalRequested) return;
    _activateFormula(formula);
  }

  MathFormulaFieldState? _editorFor(_FormulaState? formula) {
    final editor = formula?.editorKey.currentState;
    if (editor != null && !editor.failed) return editor;
    return _fallbackEditorKey.currentState ?? editor;
  }

  bool get _fallbackEditorAvailable =>
      _keyboardVisible && _activeFormula != null;

  bool _isEditorInputReady(MathFormulaFieldState? editor) => editor == null
      ? _fallbackEditorAvailable
      : editor.ready && !editor.inputPausedForOpen;

  void _showClipboardError(Object error) {
    if (!mounted) return;
    final labels = widget.options.presentation.labels;
    final localizedDetail = labels.resolve('$error');
    final detail =
        labels.fallbackToEnglish &&
            RegExp(r'[\u4e00-\u9fff]').hasMatch(localizedDetail)
        ? 'Clipboard details unavailable.'
        : localizedDetail;
    final message = labels
        .resolve('剪贴板操作失败：{error}')
        .replaceAll('{error}', detail);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: widget.options.presentation.buildError(context, message),
      ),
    );
  }

  Future<void> _sendEditorCommand(String kind, String value) async {
    final formula = _activeFormula;
    final editor =
        formula?.editorKey.currentState ?? _fallbackEditorKey.currentState;
    if (editor?.inputPausedForOpen == true) return;
    final source =
        editor != null &&
            editor.supportsStructuredEditing &&
            (kind != 'clipboard' || value != 'copy')
        ? (editor, editor.nativeGeneration, editor.revision)
        : null;
    final clipboardCanceled = source != null && kind == 'clipboard'
        ? Completer<void>()
        : null;
    if (clipboardCanceled != null) {
      formula!.pendingClipboardCancellations.add(clipboardCanceled);
    }
    if (formula != null && source != null) {
      // A queued command can refocus MathLive and change its draft after
      // a snapshot already in flight.
      formula.recordNativeActivation(source.$1, ++_editorActivation);
      formula.pendingWebCommands.update(
        source,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    try {
      if (kind == 'clipboard') {
        try {
          final clipboard = editor?.clipboard(
            value,
            isTargetActive: () =>
                mounted &&
                _activeFormula == formula &&
                clipboardCanceled?.isCompleted != true,
            clipboardReader: widget.options.clipboardReader,
            clipboardWriter: widget.options.clipboardWriter,
          );
          if (clipboard != null) {
            if (clipboardCanceled == null) {
              await clipboard;
            } else {
              await Future.any([clipboard, clipboardCanceled.future]);
            }
          }
        } catch (error) {
          _showClipboardError(error);
        }
      } else {
        await editor?.command(kind, value);
      }
    } finally {
      if (clipboardCanceled != null) {
        formula!.pendingClipboardCancellations.remove(clipboardCanceled);
      }
      if (formula != null && source != null) {
        final remaining = formula.pendingWebCommands[source]! - 1;
        if (remaining == 0) {
          formula.pendingWebCommands.remove(source);
          _recheckOpenAfterInputSettles?.call();
        } else {
          formula.pendingWebCommands[source] = remaining;
        }
      }
    }
  }

  Widget _buildTabBar(ColorScheme cs) {
    return Focus(
      onKeyEvent: (_, event) => _handle3DWorkspaceKeyEvent(event),
      child: Container(
        color: cs.surface,
        child: TabBar(
          labelColor: cs.primary,
          unselectedLabelColor: cs.onSurfaceVariant,
          labelStyle: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
          controller: _tabController,
          tabs: [
            Tab(
              child: Semantics(
                label: widget.options.presentation.labels.resolve(
                  widget.options.presentation.labels.view2D,
                ),
                button: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.show_chart_rounded, size: 20),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        widget.options.presentation.labels.resolve(
                          widget.options.presentation.labels.view2D,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Tab(
              child: Semantics(
                label: widget.options.presentation.labels.resolve(
                  widget.options.presentation.labels.view3D,
                ),
                button: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.view_in_ar_outlined, size: 20),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        widget.options.presentation.labels.resolve(
                          widget.options.presentation.labels.view3D,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================================================================
  // Formula list
  // ==================================================================

  bool get _showSceneHistoryActions =>
      widget.options.presentation.showSceneHistoryActions &&
      (widget.controller != null
          ? widget.controller!.canUndoScene || widget.controller!.canRedoScene
          : _localSceneHistory.canUndo || _localSceneHistory.canRedo);

  Widget _buildFormulaList(ColorScheme cs, {bool includeParameters = true}) {
    final parameterNames = _activeParameterNames.toList()..sort();
    final showParameters =
        includeParameters &&
        (widget.options.showParameterControls ||
            widget.options.parameterControlsBuilder != null) &&
        parameterNames.isNotEmpty;
    final formulaCount = widget.options.showFormulaEditor
        ? _formulas.length
        : 0;
    final parameterCount = showParameters ? 1 : 0;
    final algebraRecords = _algebraRecordsForCurrentMode;
    final algebraObjects = _algebraObjectsForCurrentMode;
    final algebraCount = algebraRecords.length + algebraObjects.length;
    final showSceneHistoryActions = _showSceneHistoryActions;
    return ListView.builder(
      padding: _keyboardOpen || MediaQuery.viewInsetsOf(context).bottom > 0
          ? const EdgeInsets.symmetric(horizontal: 8)
          : const EdgeInsets.fromLTRB(14, 10, 14, 4),
      shrinkWrap: true,
      key: _formulaListKey,
      controller: _formulaScroll,
      physics: const ClampingScrollPhysics(),
      itemCount:
          formulaCount +
          parameterCount +
          algebraCount +
          (showSceneHistoryActions ? 1 : 0),
      findChildIndexCallback: (key) {
        if (!widget.options.showFormulaEditor) return null;
        final index = _formulas.indexWhere((formula) => formula.rowKey == key);
        return index < 0 ? null : index;
      },
      itemBuilder: (_, index) {
        if (index < formulaCount) return _buildFormulaRow(cs, index);
        final offset = index - formulaCount;
        if (parameterCount > 0 && offset == 0) {
          return _workspaceRegion(
            widget.options.parameterControlsBuilder,
            widget.options.showParameterControls
                ? MathParameterControls(
                    key: const ValueKey('math-parameter-controls'),
                    parameters: {
                      for (final name in parameterNames)
                        name: _parameters[name]!,
                    },
                    onChanged: _updateParameter,
                    onDragChanged: _updateParameterFromSlider,
                    onChangeStart: _startParameterDrag,
                    onChangeEnd: _endParameterDrag,
                    labelResolver: widget.options.presentation.labels.resolve,
                    dialogBuilder: widget.options.presentation.buildDialog,
                    errorBuilder: widget.options.presentation.errorBuilder,
                  )
                : const SizedBox.shrink(),
          );
        }
        final algebraIndex = offset - parameterCount;
        if (showSceneHistoryActions && algebraIndex == 0) {
          return _buildSceneHistoryActions(cs);
        }
        final rowIndex = algebraIndex - (showSceneHistoryActions ? 1 : 0);
        if (rowIndex < algebraRecords.length) {
          return _buildSceneAlgebraRow(cs, algebraRecords[rowIndex]);
        }
        return _build3DAlgebraRow(
          cs,
          algebraObjects[rowIndex - algebraRecords.length],
        );
      },
    );
  }

  void _undoSceneEdit() {
    final controller = widget.controller;
    if (controller != null) {
      controller.undoScene();
      _reconcileSceneSliderParameters(records: controller.sceneRecords);
      return;
    }
    if (!_localSceneHistory.undo()) return;
    _restoredSnapshot = _makeSnapshot().withSceneRecords(
      _localSceneHistory.records,
    );
    _refreshLocalSceneHistoryAfterStep();
    _syncController();
    if (mounted) setState(() {});
  }

  void _redoSceneEdit() {
    final controller = widget.controller;
    if (controller != null) {
      controller.redoScene();
      _reconcileSceneSliderParameters(records: controller.sceneRecords);
      return;
    }
    if (!_localSceneHistory.redo()) return;
    _restoredSnapshot = _makeSnapshot().withSceneRecords(
      _localSceneHistory.records,
    );
    _refreshLocalSceneHistoryAfterStep();
    _syncController();
    if (mounted) setState(() {});
  }

  void _refreshLocalSceneHistoryAfterStep() {
    final sliderNames = {
      ..._sceneSliderParameterNames,
      for (final record in _localSceneHistory.records)
        if (_sceneSliderParameterName(record) case final name?) name,
    };
    final previousSliderValues = {
      for (final name in sliderNames) name: _parameters[name]?.value,
    };
    _reconcileSceneSliderParameters(records: _localSceneHistory.records);
    final changed = previousSliderValues.entries.any(
      (entry) => entry.value != _parameters[entry.key]?.value,
    );
    if (!changed) return;
    _refreshParameterCurves();
    _refreshParameterPlots3D();
  }

  Widget _buildSceneHistoryActions(ColorScheme cs) => Padding(
    padding: const EdgeInsets.only(left: 8, right: 8, top: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        IconButton(
          tooltip: widget.options.presentation.labels.resolve(
            widget.options.presentation.labels.undoSceneEdit,
          ),
          onPressed:
              (widget.controller?.canUndoScene ?? _localSceneHistory.canUndo)
              ? _undoSceneEdit
              : null,
          icon: const Icon(Icons.undo),
        ),
        IconButton(
          tooltip: widget.options.presentation.labels.resolve(
            widget.options.presentation.labels.redoSceneEdit,
          ),
          onPressed:
              (widget.controller?.canRedoScene ?? _localSceneHistory.canRedo)
              ? _redoSceneEdit
              : null,
          icon: const Icon(Icons.redo),
        ),
      ],
    ),
  );

  List<MathSceneRecord> get _algebraRecordsForCurrentMode {
    final records =
        widget.controller?.sceneRecords ??
        _restoredSnapshot?.sceneRecords ??
        const <MathSceneRecord>[];
    final mode = _currentView == ViewMode.mode2D ? '2D' : '3D';
    return records
        .where((record) => _sceneRecordMode(record) == mode)
        .toList(growable: false);
  }

  String _sceneRecordMode(MathSceneRecord record) {
    final storedMode = record.payload['mode'];
    return storedMode == '2D' || storedMode == '3D' ? storedMode : '2D';
  }

  List<Object3D> get _algebraObjectsForCurrentMode {
    if (_currentView != ViewMode.mode3D) return const <Object3D>[];
    final objects = _restorePending
        ? (_restoredSnapshot?.scene3D ?? const <Object3D>[])
        : (widget.controller?.scene3D ??
              _canvas3DKey.currentState?.objects ??
              _restoredSnapshot?.scene3D ??
              const <Object3D>[]);
    return objects
        .where((object) => object.formulaRowId == null)
        .toList(growable: false);
  }

  String _sceneRecordValue(MathSceneRecord record) {
    final mode = _currentView == ViewMode.mode2D ? '2D' : '3D';
    final resolved = widget.options.sceneValueResolver?.call(record, mode);
    if (resolved != null) return resolved;
    if (mode == '2D' && record.kind == 'advanced') {
      final view = _canvasKey.currentState?.viewport;
      final shape = AdvancedScene(
        _algebraRecordsForCurrentMode,
        left: view?.$1 ?? -10,
        bottom: view?.$2 ?? -10,
        right: view?.$3 ?? 10,
        top: view?.$4 ?? 10,
        formulas: _plottedFormulas,
      ).resolve(record);
      if (shape == null)
        return widget.options.presentation.labels.resolve('未定义');
      return shape.summary.isEmpty
          ? widget.options.presentation.labels.resolve(
              record.label ?? record.kind,
            )
          : shape.summary;
    }
    final stored = record.payload['value'];
    if (stored != null) return '$stored';
    if (record.parameters.isEmpty)
      return widget.options.presentation.labels.resolve(record.kind);
    final names = record.parameters.keys.toList()..sort();
    return '(${names.map((name) => _formatSceneNumber(record.parameters[name]!)).join(', ')})';
  }

  String _formatSceneNumber(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsPrecision(5);

  Color _recordColor(MathSceneRecord record) {
    final raw = record.style['color'];
    return raw is int ? Color(raw) : Theme.of(context).colorScheme.tertiary;
  }

  Widget _buildSceneAlgebraRow(ColorScheme cs, MathSceneRecord record) {
    final name = record.label?.trim().isNotEmpty == true
        ? record.label!
        : widget.options.presentation.labels.resolve(record.kind);
    return MathAlgebraRow(
      key: ValueKey('scene-algebra-${record.id}'),
      color: _recordColor(record),
      name: name,
      value: _sceneRecordValue(record),
      visible: record.visible,
      menuTooltip: widget.options.presentation.labels
          .resolve(widget.options.presentation.labels.objectActionsTooltip)
          .replaceAll('{name}', name),
      onAction: (action) => _sceneRecordAction(record, action),
      labels: widget.options.presentation.labels,
      colorScheme: cs,
    );
  }

  String _objectTypeLabel(Object3DType type) {
    final labels = widget.options.presentation.labels;
    final translated = labels.resolve(type.name);
    if (translated != type.name) return translated;
    final source = switch (type) {
      Object3DType.point => '点',
      Object3DType.line => '直线',
      Object3DType.plane => '平面',
      Object3DType.surface => '曲面',
      Object3DType.sphere => '球面',
      Object3DType.polyhedron => '多面体',
      Object3DType.vector => '向量',
      Object3DType.curve => '曲线',
    };
    final resolved = labels.resolve(source);
    return labels.fallbackToEnglish && resolved == source
        ? type.name
        : resolved;
  }

  Widget _build3DAlgebraRow(ColorScheme cs, Object3D object) {
    final kind = _objectTypeLabel(object.type);
    final name = object.label?.trim().isNotEmpty == true ? object.label! : kind;
    final point = object.type == Object3DType.point ? object.point : null;
    final value = point == null
        ? kind
        : '(${_formatSceneNumber(point.x)}, ${_formatSceneNumber(point.y)}, ${_formatSceneNumber(point.z)})';
    return MathAlgebraRow(
      key: ValueKey(
        'scene-3d-${object.documentId}-${identityHashCode(object)}',
      ),
      color: Color(object.color),
      name: name,
      value: value,
      visible: object.visible,
      menuTooltip: widget.options.presentation.labels
          .resolve(widget.options.presentation.labels.objectActionsTooltip)
          .replaceAll('{name}', name),
      onAction: (action) => _object3DAction(object, action),
      labels: widget.options.presentation.labels,
      colorScheme: cs,
    );
  }

  Future<void> _sceneRecordAction(
    MathSceneRecord record,
    MathAlgebraAction action,
  ) async {
    switch (action) {
      case MathAlgebraAction.visibility:
        _putSceneRecord(record.copyWith(visible: !record.visible));
      case MathAlgebraAction.rename:
        final label = await _askObjectName(record.label ?? record.kind);
        if (label != null) {
          final payload = record.kind == 'slider'
              ? {
                  ...record.payload,
                  'parameter':
                      _sceneSliderParameterName(record) ??
                      record.label ??
                      label,
                }
              : record.payload;
          _putSceneRecord(record.copyWith(label: label, payload: payload));
        }
      case MathAlgebraAction.style:
        final color = await _askObjectColor(_recordColor(record));
        if (color != null)
          _putSceneRecord(
            record.copyWith(
              style: {...record.style, 'color': color.toARGB32()},
            ),
          );
      case MathAlgebraAction.delete:
        final allRecords =
            widget.controller?.sceneRecords ??
            _restoredSnapshot?.sceneRecords ??
            const <MathSceneRecord>[];
        final dependents = allRecords.isEmpty
            ? 0
            : MathSceneHistory(allRecords).invalidationOrder(record.id).length -
                  1;
        final confirmed = await _confirmObjectDelete(
          record.label ?? record.kind,
          dependents,
        );
        if (!confirmed) return;
        final controller = widget.controller;
        if (controller != null) {
          controller.deleteSceneRecord(record.id);
          _reconcileSceneSliderParameters(records: controller.sceneRecords);
        } else {
          _localSceneHistory.delete(record.id);
          _restoredSnapshot = _makeSnapshot().withSceneRecords(
            _localSceneHistory.records,
          );
          _reconcileSceneSliderParameters(records: _localSceneHistory.records);
          _syncController();
          if (mounted) setState(() {});
        }
    }
  }

  void _putSceneRecord(MathSceneRecord record) {
    final controller = widget.controller;
    if (controller != null) {
      controller.setSceneRecord(record);
      _reconcileSceneSliderParameters(records: controller.sceneRecords);
      return;
    }
    if (!_localSceneHistory.records.any(
      (candidate) => candidate.id == record.id,
    ))
      return;
    _localSceneHistory.put(record);
    _restoredSnapshot = _makeSnapshot().withSceneRecords(
      _localSceneHistory.records,
    );
    _reconcileSceneSliderParameters(records: _localSceneHistory.records);
    _syncController();
    if (mounted) setState(() {});
  }

  void _add2DConstructionRecords(List<MathSceneRecord> records) {
    final additions = records
        .where((record) => record.payload['mode'] == '2D')
        .toList();
    if (additions.isEmpty) return;
    final controller = widget.controller;
    if (controller != null) {
      controller.setSceneRecords(additions);
      _reconcileSceneSliderParameters(records: controller.sceneRecords);
      return;
    }
    _localSceneHistory.putAll(additions);
    _restoredSnapshot = _makeSnapshot().withSceneRecords(
      _localSceneHistory.records,
    );
    _reconcileSceneSliderParameters(records: _localSceneHistory.records);
    _syncController();
    if (mounted) setState(() {});
  }

  void _update2DConstructionRecord(MathSceneRecord record) {
    final controller = widget.controller;
    if (controller != null) {
      controller.setSceneRecord(record);
      _reconcileSceneSliderParameters(records: controller.sceneRecords);
      return;
    }
    if (!_localSceneHistory.records.any(
      (candidate) => candidate.id == record.id,
    ))
      return;
    _localSceneHistory.put(record);
    _restoredSnapshot = _makeSnapshot().withSceneRecords(
      _localSceneHistory.records,
    );
    _reconcileSceneSliderParameters(records: _localSceneHistory.records);
    if (record.kind == 'slider') {
      _refreshParameterCurves();
      _refreshParameterPlots3D();
    }
    _syncController();
    if (mounted) setState(() {});
  }

  void _delete2DConstructionRecord(String id) {
    final controller = widget.controller;
    if (controller != null) {
      controller.deleteSceneRecord(id);
      _reconcileSceneSliderParameters(records: controller.sceneRecords);
      return;
    }
    _localSceneHistory.delete(id);
    _restoredSnapshot = _makeSnapshot().withSceneRecords(
      _localSceneHistory.records,
    );
    _reconcileSceneSliderParameters(records: _localSceneHistory.records);
    _syncController();
    if (mounted) setState(() {});
  }

  MathParameter? _mathParameterForSceneSlider(MathSceneRecord record) {
    if (_sceneSliderParameterName(record) == null) return null;
    try {
      return MathParameter(
        value: record.parameters['value'] ?? 0,
        min: record.parameters['min'] ?? -10,
        max: record.parameters['max'] ?? 10,
        step: record.parameters['step'] ?? 0.1,
      );
    } on ArgumentError {
      return null;
    }
  }

  void _reconcileSceneSliderParameters({List<MathSceneRecord>? records}) {
    final currentRecords =
        records ??
        widget.controller?.sceneRecords ??
        _localSceneHistory.records;
    final sliders = <String, MathParameter>{};
    for (final record in currentRecords) {
      final name = _sceneSliderParameterName(record);
      if (name == null) continue;
      final parameter = _mathParameterForSceneSlider(record);
      if (parameter != null) sliders[name] = parameter;
    }
    final retained = <String>{
      ..._activeParameterNames.difference(_sceneSliderParameterNames),
      ..._current3DParameterNames(),
      for (final formula in _plottedFormulas) ...{
        ...formula.parsed!.parameters.where(
          (name) => name != 'x' && name != 'y',
        ),
        ..._domainParameterNames(
          formula.domainStartExpression,
          formula.domainEndExpression,
        ),
      },
    };
    final nextNames = {...retained, ...sliders.keys};
    void update() {
      for (final stale in _sceneSliderParameterNames.difference(nextNames)) {
        if (!retained.contains(stale)) _parameters.remove(stale);
      }
      _parameters.addAll(sliders);
      _sceneSliderParameterNames = sliders.keys.toSet();
      _activeParameterNames = nextNames;
    }

    if (mounted) {
      setState(update);
    } else {
      update();
    }
  }

  Future<void> _object3DAction(
    Object3D object,
    MathAlgebraAction action,
  ) async {
    final state = _canvas3DKey.currentState;
    if (state == null) return;
    switch (action) {
      case MathAlgebraAction.visibility:
        _replace3DObject(object, object.copyWith(visible: !object.visible));
      case MathAlgebraAction.rename:
        final label = await _askObjectName(
          object.label ?? _objectTypeLabel(object.type),
        );
        if (label != null)
          _replace3DObject(object, object.copyWith(label: label));
      case MathAlgebraAction.style:
        final color = await _askObjectColor(Color(object.color));
        if (color != null)
          _replace3DObject(object, object.copyWith(color: color.toARGB32()));
      case MathAlgebraAction.delete:
        final confirmed = await _confirmObjectDelete(
          object.label ?? _objectTypeLabel(object.type),
          0,
        );
        if (!confirmed) return;
        state.removeObject(object);
        _publish3DChange();
        if (mounted) setState(() {});
    }
  }

  void _replace3DObject(Object3D old, Object3D next) {
    final state = _canvas3DKey.currentState;
    if (state == null) return;
    state.replaceObject(old, next);
    _publish3DChange();
    if (mounted) setState(() {});
  }

  Future<String?> _askObjectName(String current) async {
    var nextName = current;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          widget.options.presentation.labels.resolve(
            widget.options.presentation.labels.renameObject,
          ),
        ),
        content: TextFormField(
          initialValue: current,
          autofocus: true,
          maxLength: 128,
          onChanged: (value) => nextName = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              widget.options.presentation.labels.resolve(
                widget.options.presentation.labels.cancel,
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, nextName.trim()),
            child: Text(
              widget.options.presentation.labels.resolve(
                widget.options.presentation.labels.save,
              ),
            ),
          ),
        ],
      ),
    );
    return result?.isEmpty == true ? null : result;
  }

  Future<Color?> _askObjectColor(Color current) => showDialog<Color>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        widget.options.presentation.labels.resolve(
          widget.options.presentation.labels.objectColor,
        ),
      ),
      content: Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          for (final color in formulaPalette)
            IconButton(
              tooltip: color.toString(),
              onPressed: () => Navigator.pop(dialogContext, color),
              icon: Icon(
                color == current ? Icons.check_circle : Icons.circle,
                color: color,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(
            widget.options.presentation.labels.resolve(
              widget.options.presentation.labels.cancel,
            ),
          ),
        ),
      ],
    ),
  );

  Future<bool> _confirmObjectDelete(String name, int dependentCount) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            widget.options.presentation.labels.resolve(
              widget.options.presentation.labels.deleteObjectTitle,
            ),
          ),
          content: Text(
            dependentCount == 0
                ? widget.options.presentation.labels
                      .resolve(
                        widget
                            .options
                            .presentation
                            .labels
                            .deleteObjectConfirmation,
                      )
                      .replaceAll('{name}', name)
                : widget.options.presentation.labels
                      .resolve(
                        widget
                            .options
                            .presentation
                            .labels
                            .deleteObjectWithDependentsConfirmation,
                      )
                      .replaceAll('{name}', name)
                      .replaceAll('{count}', '$dependentCount'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(
                widget.options.presentation.labels.resolve(
                  widget.options.presentation.labels.cancel,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(
                widget.options.presentation.labels.resolve(
                  widget.options.presentation.labels.deleteObjectAction,
                ),
              ),
            ),
          ],
        ),
      ) ??
      false;

  Widget? _buildParameterControls(ColorScheme cs) {
    final parameterNames = _activeParameterNames.toList()..sort();
    final showParameters =
        (widget.options.showParameterControls ||
            widget.options.parameterControlsBuilder != null) &&
        parameterNames.isNotEmpty;
    if (!showParameters) return null;

    return _workspaceRegion(
      widget.options.parameterControlsBuilder,
      widget.options.showParameterControls
          ? MathParameterControls(
              key: const ValueKey('math-parameter-controls'),
              parameters: {
                for (final name in parameterNames) name: _parameters[name]!,
              },
              onChanged: _updateParameter,
              onDragChanged: _updateParameterFromSlider,
              onChangeStart: _startParameterDrag,
              onChangeEnd: _endParameterDrag,
              labelResolver: widget.options.presentation.labels.resolve,
              dialogBuilder: widget.options.presentation.buildDialog,
              errorBuilder: widget.options.presentation.errorBuilder,
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildFormulaRow(ColorScheme cs, int index) {
    final f = _formulas[index];
    final hasChanged =
        f.controller.text.trim() != f.committedText(_currentView) ||
        _hasBlank3DPlot(f);

    return Container(
      key: f.rowKey,
      // A stable extent keeps distant editors visible when the keyboard closes.
      padding: const EdgeInsets.symmetric(vertical: 1),
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          SizedBox.square(
            dimension: MathUiTokens.swatchTapTarget,
            child: IconButton(
              tooltip: widget.options.presentation.labels.withIndex(
                widget.options.presentation.labels.formulaColorLabel,
                index + 1,
              ),
              onPressed: () => _showColorPicker(index),
              iconSize: 22,
              icon: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: f.color,
                  shape: BoxShape.circle,
                  border: hasChanged
                      ? Border.all(color: cs.primary, width: 2)
                      : null,
                ),
                child: f.visible
                    ? Icon(
                        Icons.check,
                        size: 16,
                        color: f.color.computeLuminance() > 0.18
                            ? Colors.black
                            : Colors.white,
                      )
                    : Semantics(
                        value: widget.options.presentation.labels.resolve(
                          '公式已隐藏',
                        ),
                        child: ExcludeSemantics(
                          child: Center(
                            child: Icon(
                              Icons.visibility_off,
                              size: 16,
                              color: f.color.computeLuminance() > 0.18
                                  ? Colors.black
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),

          // A retained editor per row keeps its structural cursor and undo.
          Expanded(
            child: MathFormulaField(
              key: f.editorKey,
              controller: f.controller,
              mathematical: _mathMode,
              allowModeSwitch: true,
              showModeSwitch: _keyboardVisible,
              showWebView: widget.initialShowWebView,
              label: widget.options.presentation.labels.withIndex(
                widget.options.presentation.labels.formulaLabel,
                index + 1,
              ),
              labelResolver: widget.options.presentation.labels.resolve,
              errorBuilder: widget.options.presentation.errorBuilder,
              fillColor: Colors.transparent,
              showOutline: _keyboardVisible,
              onModeChanged: (mode) => _setMode(mode, f),
              onActivate: () => _activateFormulaFromEditor(f),
              onActivationStarted: _markFormulaActivationStarted,
              onNativeBlur: () => _onWebEditorBlur(f),
              onNativeInputSettled: () => _recheckOpenAfterInputSettles?.call(),
              onSourceEdited: f.replaceSource,
              onChanged: () {
                if (_formulaPlotErrorVisible &&
                    MathExpression.fromInput(f.controller.text).isValid) {
                  _clearFormulaError();
                }
                setState(() {
                  _drawingRevision++;
                  f.draftUpdates++;
                });
                _syncController(draftRow: f);
                widget.controller?.onFormulaEdited?.call(
                  index,
                  f.controller.text,
                );
              },
              onSubmitted: _plotExplicitly,
              onReadyChanged: () {
                if (!mounted) return;
                setState(f.forgetRetiredNativeActivation);
                final editor = f.editorKey.currentState;
                // Keep accepted text with this row even if another row has
                // claimed focus. Replaying it must not activate this editor.
                if (f.loadingText.isNotEmpty &&
                    editor != null &&
                    editor.ready) {
                  final text = f.loadingText;
                  f.loadingText = '';
                  if (f.controller.text.isEmpty) {
                    if (editor.supportsStructuredEditing &&
                        !editor.inputPausedForOpen) {
                      unawaited(editor.command('type', text));
                    } else {
                      _setFormulaExpression(_formulas.indexOf(f), text);
                    }
                  }
                }
                if (_focusAfterLoad == f && editor != null && editor.ready) {
                  if (_keyboardVisible &&
                      _mathMode &&
                      _activeFormula == f &&
                      !editor.inputPausedForOpen &&
                      _isWorkspaceRouteCurrent) {
                    final request = _focusRequest;
                    unawaited(
                      editor
                          .focusInput(
                            isCurrent: () =>
                                mounted &&
                                request == _focusRequest &&
                                _keyboardVisible &&
                                _activeFormula == f &&
                                _isWorkspaceRouteCurrent,
                          )
                          .whenComplete(() {
                            if (mounted &&
                                request == _focusRequest &&
                                _focusAfterLoad == f) {
                              _focusAfterLoad = null;
                            }
                          }),
                    );
                  } else {
                    _focusAfterLoad = null;
                  }
                }
                _recheckOpenAfterInputSettles?.call();
              },
              onCaretChanged: () {
                if (mounted && _activeFormula == f) setState(() {});
              },
              onRevert: hasChanged ? () => _revertFormula(f) : null,
            ),
          ),

          PopupMenuButton<String>(
            tooltip: widget.options.presentation.labels.resolve('公式操作'),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            icon: const Icon(Icons.more_horiz),
            onSelected: (action) {
              switch (action) {
                case 'visibility':
                  _toggleVisibility(index);
                case 'domain':
                  _editDomain(f, index);
                case 'math_keyboard':
                  _openMathKeyboard(f);
                case 'source_mode':
                  unawaited(f.editorKey.currentState?.switchToSourceMode());
                case 'remove':
                  _confirmRemove(f);
              }
            },
            itemBuilder: (context) => [
              if (!_mathMode &&
                  (widget.options.showKeyboard ||
                      widget.options.keyboardBuilder != null))
                PopupMenuItem(
                  value: 'math_keyboard',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.keyboard),
                    title: Text(
                      widget.options.presentation.labels.resolve('打开数学键盘'),
                    ),
                  ),
                ),
              if (_mathMode && !_keyboardVisible)
                PopupMenuItem(
                  value: 'source_mode',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.code),
                    title: Text(
                      widget.options.presentation.labels.resolve(
                        '切换到 LaTeX 输入',
                      ),
                    ),
                  ),
                ),
              PopupMenuItem(
                value: 'visibility',
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    f.visible ? Icons.visibility_off : Icons.visibility,
                  ),
                  title: Text(
                    widget.options.presentation.labels.resolve(
                      f.visible
                          ? widget.options.presentation.labels.hideFormula
                          : widget.options.presentation.labels.showFormula,
                    ),
                  ),
                ),
              ),
              if (_currentView == ViewMode.mode2D)
                PopupMenuItem(
                  value: 'domain',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.tune),
                    title: Text(
                      widget.options.presentation.labels.resolve('设置定义域'),
                    ),
                  ),
                ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'remove',
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    widget.options.presentation.labels.resolve(
                      widget.options.presentation.labels.removeFormulaTooltip,
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==================================================================
  // Canvas (2D)
  // ==================================================================

  Widget _buildCanvas(ColorScheme cs, {bool panelOwns2DActions = false}) {
    final labels = widget.options.presentation.labels;
    final customActions = widget.options.canvas2DActionsBuilder;
    final defaultOverlay =
        widget.options.show2DCanvasActions ||
            widget.options.canvas2DActionsBuilder != null
        ? LayoutBuilder(
            builder: (context, bounds) {
              final inset = widget.options.presentation.controlInset;
              // Reserve the top-right settings target beside the zoom controls
              // when the canvas cannot fit two rows of touch targets.
              final avoidSettings =
                  widget.options.canvas2DActionsBuilder == null &&
                  bounds.maxHeight < inset.bottom + 104;
              return Stack(
                children: [
                  Positioned(
                    left:
                        widget.options.presentation.controlPlacement ==
                            MathWorkspaceControlPlacement.bottomStart
                        ? widget.options.presentation.controlInset.left
                        : null,
                    right:
                        widget.options.presentation.controlPlacement ==
                            MathWorkspaceControlPlacement.bottomEnd
                        ? (avoidSettings
                              ? dart_math.max(60.0, inset.right)
                              : inset.right)
                        : null,
                    bottom: widget.options.presentation.controlInset.bottom,
                    child: panelOwns2DActions && customActions != null
                        ? const SizedBox.shrink()
                        : _workspaceRegion(
                            customActions,
                            widget.options.show2DCanvasActions
                                ? MathCanvasControls(
                                    horizontal:
                                        bounds.maxHeight < inset.bottom + 192,
                                    compact:
                                        widget.options.presentation.density ==
                                        MathWorkspaceDensity.compact,
                                    fit: (
                                      labels.resolve(labels.fit2DCanvas),
                                      _fit2DCanvas,
                                    ),
                                    zoomIn: (
                                      labels.resolve(labels.zoomIn),
                                      _zoomIn2DCanvas,
                                    ),
                                    zoomOut: (
                                      labels.resolve(labels.zoomOut),
                                      _zoomOut2DCanvas,
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                  ),
                ],
              );
            },
          )
        : const SizedBox.shrink();
    return Padding(
      padding: widget.options.presentation.canvasInset2D,
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: cs.outlineVariant, width: 0.5),
                borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MathCanvas(
                      key: _canvasKey,
                      initialExpression: null,
                      showLocalAnalysis: _showLocalAnalysis,
                      onLocalAnalysisChanged: (visible) {
                        setState(() => _showLocalAnalysis = visible);
                        _syncController();
                      },
                      localAnalysis: _showLocalAnalysis
                          ? _selectedLocalDerivative
                          : null,
                      localAnalysisColor:
                          _selectedAnalysisFormula?.color ?? Colors.deepOrange,
                      constructionRecords: _algebraRecordsForCurrentMode
                          .where(
                            (record) =>
                                record.payload['geometry'] == 'point' ||
                                record.payload['geometry'] == 'path' ||
                                record.payload['geometry'] == 'media' ||
                                record.kind == 'slider' ||
                                record.payload['geometry'] == 'polygon' ||
                                record.payload['geometry'] == 'point-list' ||
                                record.payload['geometry'] == 'advanced',
                          )
                          .toList(growable: false),
                      constructionTool: _canvas2DTool,
                      polygonSides: _polygonSides,
                      onConstructionCommitted: _add2DConstructionRecords,
                      onConstructionUpdated: _update2DConstructionRecord,
                      onConstructionDeleted: _delete2DConstructionRecord,
                      onConstructionCancelled: () =>
                          _cancel2DTool(MathToolCancellationReason.user),
                      labelResolver: widget.options.presentation.labels.resolve,
                      allowTouchGestures: widget
                          .options
                          .presentation
                          .interactionPolicy
                          .allowTouchGestures,
                      allowMouseGestures: widget
                          .options
                          .presentation
                          .interactionPolicy
                          .allowMouseGestures,
                      onReady: () {
                        debugPrint('[MathDrawing] Canvas ready');
                        _syncController();
                      },
                      onViewportChange: (_, __, ___, ____) =>
                          _report2DViewportChange(),
                      onDisplaySettingsChanged: _syncController,
                      onDefiniteIntegralRequest: _showDefiniteIntegralDialog,
                      onError: (msg) {
                        debugPrint('[MathDrawing] Canvas error: $msg');
                        _notifyHost(
                          () => widget.controller?.onError?.call(msg),
                        );
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: widget.options.presentation.buildError(
                                context,
                                widget.options.presentation.labels.resolve(msg),
                              ),
                              behavior: SnackBarBehavior.floating,
                              duration: const Duration(seconds: 3),
                            ),
                          );
                        }
                      },
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ValueListenableBuilder<List<Offset>>(
                          valueListenable: _worksheetPoints2D,
                          builder: (context, points, _) => CustomPaint(
                            painter: _WorksheetPointPainter(
                              points: points,
                              bounds:
                                  _canvasKey.currentState?.visibleBounds ??
                                  const (-10.0, -10.0, 10.0, 10.0),
                              color: cs.tertiary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _workspaceRegion(
            widget.options.canvas2DOverlayBuilder,
            defaultOverlay,
          ),
          if (_showLocalAnalysis)
            Positioned(
              left: 8,
              top: 8,
              right: 60,
              bottom: 8,
              child: Align(
                alignment: Alignment.topLeft,
                child: SingleChildScrollView(
                  child: ListenableBuilder(
                    listenable: _analysisViewportRevision,
                    builder: (context, _) => _buildLocalAnalysisPanel(cs),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<FormulaEntry> get _analysisFormulas => _plottedFormulas
      .where(
        (formula) =>
            formula.visible &&
            formula.parsed?.type == MathExpressionType.explicit,
      )
      .toList(growable: false);

  FormulaEntry? get _selectedAnalysisFormula {
    final formulas = _analysisFormulas;
    for (final formula in formulas) {
      if (formula.identity == _analysisFormulaIdentity) return formula;
    }
    return formulas.firstOrNull;
  }

  LocalDerivativeResult? get _selectedLocalDerivative {
    final formula = _selectedAnalysisFormula;
    final x = double.tryParse(_analysisXController.text.trim());
    final expression = formula?.parsed;
    if (formula == null || expression == null || x == null || !x.isFinite) {
      return null;
    }
    final unresolvedDomain =
        (formula.domainMinExpression.isNotEmpty && formula.domainMin == null) ||
        (formula.domainMaxExpression.isNotEmpty && formula.domainMax == null);
    if (unresolvedDomain) {
      return LocalDerivativeResult(
        x: x,
        y: null,
        derivative: null,
        secondDerivative: null,
        status: LocalDerivativeStatus.undefined,
        step: 0,
      );
    }
    if ((formula.domainMin != null &&
            (x < formula.domainMin! ||
                (x == formula.domainMin && !formula.includeDomainMin))) ||
        (formula.domainMax != null &&
            (x > formula.domainMax! ||
                (x == formula.domainMax && !formula.includeDomainMax)))) {
      return LocalDerivativeResult(
        x: x,
        y: null,
        derivative: null,
        secondDerivative: null,
        status: LocalDerivativeStatus.undefined,
        step: 0,
      );
    }
    return MathLocalAnalysis.derivativeAt(
      expression,
      x,
      domainMin: formula.domainMin,
      domainMax: formula.domainMax,
    );
  }

  Widget _buildLocalAnalysisPanel(ColorScheme colorScheme) {
    final resolve = widget.options.presentation.labels.resolve;
    final formulas = _analysisFormulas;
    if (formulas.isEmpty) return const SizedBox.shrink();
    final selected = _selectedAnalysisFormula;
    final result = _selectedLocalDerivative;
    final panelWidth = dart_math
        .max(180, dart_math.min(300, MediaQuery.sizeOf(context).width - 32))
        .toDouble();
    final unresolvedDomain =
        selected != null &&
        ((selected.domainMinExpression.isNotEmpty &&
                selected.domainMin == null) ||
            (selected.domainMaxExpression.isNotEmpty &&
                selected.domainMax == null));
    final visibleBounds = _canvasKey.currentState?.visibleBounds;
    final criticalPoints = selected?.parsed == null || unresolvedDomain
        ? const <LocalCriticalPoint>[]
        : MathLocalAnalysis.criticalPoints(
                selected!.parsed!,
                xMin: dart_math
                    .max(
                      _canvasKey.currentState?.viewport.$1 ?? -10,
                      selected.domainMin ?? double.negativeInfinity,
                    )
                    .toDouble(),
                xMax: dart_math
                    .min(
                      _canvasKey.currentState?.viewport.$3 ?? 10,
                      selected.domainMax ?? double.infinity,
                    )
                    .toDouble(),
              )
              .where(
                (point) =>
                    visibleBounds == null ||
                    (point.y >= visibleBounds.$2 &&
                        point.y <= visibleBounds.$4),
              )
              .toList();
    String derivativeDescription() {
      if (result == null) return resolve('请输入有限的 x 值');
      return switch (result.status) {
        LocalDerivativeStatus.estimated =>
          resolve('f({x}) ≈ {value}，f′({x}) ≈ {derivative}')
              .replaceAll('{x}', '${result.x}')
              .replaceAll('{value}', result.y!.toStringAsPrecision(5))
              .replaceAll(
                '{derivative}',
                result.derivative!.toStringAsPrecision(5),
              ),
        LocalDerivativeStatus.undefined => resolve('该点附近函数值未定义或超出定义域'),
        LocalDerivativeStatus.possibleVerticalTangent => resolve(
          '数值样本提示可能存在竖直切线',
        ),
        LocalDerivativeStatus.unstable => resolve('附近采样不稳定，无法可靠估计导数'),
      };
    }

    String criticalLabel(LocalCriticalPoint point) => switch (point.kind) {
      LocalCriticalPointKind.localMinimum => resolve('局部极小值'),
      LocalCriticalPointKind.localMaximum => resolve('局部极大值'),
      LocalCriticalPointKind.possibleStationaryInflection => resolve('可能的驻点拐点'),
    };

    return SizedBox(
      width: panelWidth,
      child: Card(
        color: colorScheme.surface.withValues(alpha: 0.96),
        elevation: 3,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _openLocalAnalysisDialog,
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text(resolve('选择函数与分析位置')),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                derivativeDescription(),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                result?.hasFiniteTangent == true
                    ? resolve('切线与法线为步长 {step} 的数值估计。').replaceAll(
                        '{step}',
                        result!.step.toStringAsPrecision(2),
                      )
                    : result?.status ==
                          LocalDerivativeStatus.possibleVerticalTangent
                    ? resolve('步长 {step} 的样本提示可能存在竖直切线。').replaceAll(
                        '{step}',
                        result!.step.toStringAsPrecision(2),
                      )
                    : resolve('导数未能可靠估计，切线与法线不可用。'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (criticalPoints.isNotEmpty) ...[
                const Divider(height: 12),
                Text(
                  resolve('当前视窗内的采样分类'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 72),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final point in criticalPoints)
                        Text(
                          resolve('{kind}：x ≈ {x}, y ≈ {y}')
                              .replaceAll('{kind}', criticalLabel(point))
                              .replaceAll('{x}', point.x.toStringAsPrecision(4))
                              .replaceAll(
                                '{y}',
                                point.y.toStringAsPrecision(4),
                              ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openLocalAnalysisDialog() async {
    final resolve = widget.options.presentation.labels.resolve;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) {
          final formulas = _analysisFormulas;
          final selected = _selectedAnalysisFormula;
          final keyboard = MediaQuery.viewInsetsOf(dialogContext).bottom;
          final dialog = AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 40,
              vertical: 8,
            ),
            title: Text(resolve('导数与局部性质')),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButton<String>(
                    isExpanded: true,
                    value: selected?.identity,
                    items: [
                      for (final formula in formulas)
                        DropdownMenuItem(
                          value: formula.identity,
                          child: Text(
                            formula.rawExpression,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (identity) {
                      setState(() => _analysisFormulaIdentity = identity);
                      refreshDialog(() {});
                    },
                  ),
                  Row(
                    children: [
                      const Text('x = '),
                      SizedBox(
                        width: 120,
                        child: TextField(
                          controller: _analysisXController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: resolve('分析位置'),
                          ),
                          onChanged: (_) {
                            setState(() {});
                            refreshDialog(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    resolve('数值结果显示在画布左上角；切线与法线会同步绘制。'),
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(resolve('完成')),
              ),
            ],
          );
          // Resize in the same frame that EditableText reveals the caret.
          return Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: MediaQuery.removeViewInsets(
              context: dialogContext,
              removeBottom: true,
              child: dialog,
            ),
          );
        },
      ),
    );
  }

  Future<void> _showDefiniteIntegralDialog() async {
    final resolve = widget.options.presentation.labels.resolve;
    final functions = _plottedFormulas
        .where(
          (entry) =>
              entry.parsed?.isValid == true &&
              entry.parsed!.type == MathExpressionType.explicit,
        )
        .map((entry) {
          final values = {
            for (final name in entry.parsed!.parameters)
              if (_parameters.containsKey(name)) name: _parameters[name]!.value,
          };
          final lower = _resolveDomainEndpoint(entry.domainMinExpression);
          final upper = _resolveDomainEndpoint(entry.domainMaxExpression);
          return entry.copyWith(
            parsed: entry.parsed!.withParameters(values),
            parameterValues: values,
            domainMin: lower,
            domainMax: upper,
            clearDomainMin:
                entry.domainMinExpression.isNotEmpty && lower == null,
            clearDomainMax:
                entry.domainMaxExpression.isNotEmpty && upper == null,
          );
        })
        .toList();
    if (functions.isEmpty) {
      _showError('请先绘制至少一个显式函数，再计算定积分。');
      return;
    }

    var kind = DefiniteIntegralKind.signedIntegral;
    var firstIndex = 0;
    var secondIndex = functions.length > 1 ? 1 : 0;
    DefiniteIntegralResult? result;
    String? inputError;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _IntegralBoundsOwner(
        builder: (lowerController, upperController) => StatefulBuilder(
          builder: (context, setDialogState) {
            final labels = widget.options.presentation.labels;
            final expressions = {
              for (var i = 0; i < functions.length; i++)
                i: functions[i].rawExpression,
            };

            Widget picker<T>(
              String title,
              T selected,
              Map<T, String> choices,
              ValueChanged<T> onChanged,
            ) => DropdownButtonFormField<T>(
              initialValue: selected,
              isExpanded: true,
              itemHeight: null,
              decoration: InputDecoration(labelText: title),
              selectedItemBuilder: (_) => [
                for (final label in choices.values)
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
              items: [
                for (final choice in choices.entries)
                  DropdownMenuItem(
                    value: choice.key,
                    child: Text(choice.value),
                  ),
              ],
              onChanged: (value) {
                if (value != null) onChanged(value);
              },
            );

            void calculate() {
              final lower = double.tryParse(lowerController.text.trim());
              final upper = double.tryParse(upperController.text.trim());
              if (lower == null ||
                  upper == null ||
                  !lower.isFinite ||
                  !upper.isFinite ||
                  upper <= lower) {
                setDialogState(() {
                  inputError = labels.resolve('请输入有限数值，且下限必须小于上限。');
                  result = null;
                });
                return;
              }
              final first = functions[firstIndex];
              final second = kind == DefiniteIntegralKind.areaBetweenCurves
                  ? functions[secondIndex]
                  : null;
              final domainMessage =
                  _integralDomainError(first, lower, upper) ??
                  (second == null
                      ? null
                      : _integralDomainError(second, lower, upper));
              if (domainMessage != null) {
                setDialogState(() {
                  inputError = domainMessage;
                  result = null;
                });
                return;
              }
              setDialogState(() {
                inputError = null;
                result = calculateDefiniteIntegral(
                  function: first.parsed!,
                  secondFunction: second?.parsed,
                  parameterValues: first.parameterValues,
                  secondParameterValues: second?.parameterValues ?? const {},
                  kind: kind,
                  lowerBound: lower,
                  upperBound: upper,
                );
              });
            }

            return widget.options.presentation.buildDialog(
              dialogContext,
              AlertDialog(
                title: Text(resolve('定积分与面积')),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      picker(
                        resolve('计算类型'),
                        kind,
                        {
                          DefiniteIntegralKind.signedIntegral: resolve(
                            '定积分（带符号）',
                          ),
                          DefiniteIntegralKind.areaUnderCurve: resolve(
                            '曲线与 x 轴围成的面积',
                          ),
                          DefiniteIntegralKind.areaBetweenCurves: resolve(
                            '两曲线之间的面积',
                          ),
                        },
                        (value) {
                          setDialogState(() {
                            kind = value;
                            result = null;
                            inputError = null;
                          });
                        },
                      ),
                      const SizedBox(height: 8),
                      picker(resolve('函数'), firstIndex, expressions, (value) {
                        setDialogState(() {
                          firstIndex = value;
                          result = null;
                          inputError = null;
                        });
                      }),
                      if (kind == DefiniteIntegralKind.areaBetweenCurves) ...[
                        const SizedBox(height: 8),
                        picker(resolve('第二个函数'), secondIndex, expressions, (
                          value,
                        ) {
                          setDialogState(() {
                            secondIndex = value;
                            result = null;
                            inputError = null;
                          });
                        }),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: lowerController,
                              textInputAction: TextInputAction.next,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: resolve('下限'),
                              ),
                              onChanged: (_) => setDialogState(() {
                                result = null;
                                inputError = null;
                              }),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: upperController,
                              onSubmitted: (_) => calculate(),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: resolve('上限'),
                              ),
                              onChanged: (_) => setDialogState(() {
                                result = null;
                                inputError = null;
                              }),
                            ),
                          ),
                        ],
                      ),
                      if (inputError != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          inputError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (result != null) ...[
                        const SizedBox(height: 12),
                        _buildIntegralResult(result!),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(labels.resolve(labels.cancel)),
                  ),
                  FilledButton(
                    onPressed: calculate,
                    child: Text(resolve('计算')),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  String? _integralDomainError(
    FormulaEntry formula,
    double lower,
    double upper,
  ) {
    final resolve = widget.options.presentation.labels.resolve;
    if (formula.domainMin != null && lower < formula.domainMin!) {
      return resolve('积分区间超出函数 {formula} 的定义域。')
          .replaceAll('{formula}', formula.rawExpression);
    }
    if (formula.domainMax != null && upper > formula.domainMax!) {
      return resolve('积分区间超出函数 {formula} 的定义域。')
          .replaceAll('{formula}', formula.rawExpression);
    }
    if (formula.domainMin != null &&
        lower == formula.domainMin &&
        !formula.includeDomainMin) {
      return resolve('积分下限位于函数 {formula} 未包含的定义域端点。')
          .replaceAll('{formula}', formula.rawExpression);
    }
    if (formula.domainMax != null &&
        upper == formula.domainMax &&
        !formula.includeDomainMax) {
      return resolve('积分上限位于函数 {formula} 未包含的定义域端点。')
          .replaceAll('{formula}', formula.rawExpression);
    }
    return null;
  }

  Widget _buildIntegralResult(DefiniteIntegralResult result) {
    final resolve = widget.options.presentation.labels.resolve;
    final message = switch (result.status) {
      DefiniteIntegralStatus.converged =>
        resolve('结果：{value}\n估计绝对误差：{error}')
            .replaceAll('{value}', result.value!.toStringAsPrecision(10))
            .replaceAll(
              '{error}',
              result.estimatedAbsoluteError.toStringAsPrecision(3),
            ),
      DefiniteIntegralStatus.didNotConverge =>
        !result.estimatedAbsoluteError.isFinite
            ? resolve('表达式可能包含未采样的间断或未解析的快速振荡，无法确认区间有效性或误差。{estimate}')
                  .replaceAll(
                    '{estimate}',
                    result.value == null
                        ? resolve('未提供数值估计。')
                        : resolve('当前数值仅供参考：{value}').replaceAll(
                            '{value}',
                            result.value!.toStringAsPrecision(10),
                          ),
                  )
            : resolve('未达到误差要求。当前估计：{value}\n估计绝对误差：{error}')
                  .replaceAll('{value}', result.value!.toStringAsPrecision(10))
                  .replaceAll(
                    '{error}',
                    result.estimatedAbsoluteError.toStringAsPrecision(3),
                  ),
      DefiniteIntegralStatus.invalidFunction => resolve(
        '函数在区间内包含无效或非有限取值，无法给出可靠结果。',
      ),
      DefiniteIntegralStatus.numericalOverflow => resolve(
        '积分估计超出可表示的数值范围，无法给出有限结果。',
      ),
      DefiniteIntegralStatus.invalidBounds => resolve('积分上下限无效。'),
      DefiniteIntegralStatus.invalidOptions => resolve('数值积分设置无效。'),
      DefiniteIntegralStatus.invalidExpression => resolve('请选择有效的显式函数。'),
    };
    return Text(message, style: Theme.of(context).textTheme.bodyMedium);
  }

  // ==================================================================
  // 3D canvas
  // ==================================================================

  Widget _build3DCanvas(ColorScheme cs) {
    return LayoutBuilder(
      builder: (context, bounds) {
        return Focus(
          autofocus:
              _currentView == ViewMode.mode3D &&
              (!_mathMode || !widget.options.showFormulaEditor),
          onKeyEvent: (_, event) => _handle3DWorkspaceKeyEvent(event),
          child: Builder(
            builder: (regionContext) => Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => Focus.of(regionContext).requestFocus(),
              child: Flex(
                direction: Axis.vertical,
                children: [
                  // 3D canvas
                  Expanded(
                    child: Padding(
                      padding: widget.options.presentation.canvasInset3D,
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: cs.outlineVariant,
                            width: 0.5,
                          ),
                          borderRadius: BorderRadius.circular(
                            MathUiTokens.cornerRadius,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            MathUiTokens.cornerRadius,
                          ),
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: MathCanvas3D(
                                  key: _canvas3DKey,
                                  currentTool: _current3DTool,
                                  polygonSides: _polygonSides,
                                  allowTouchGestures: widget
                                      .options
                                      .presentation
                                      .interactionPolicy
                                      .allowTouchGestures,
                                  allowMouseGestures: widget
                                      .options
                                      .presentation
                                      .interactionPolicy
                                      .allowMouseGestures,
                                  labelResolver: widget
                                      .options
                                      .presentation
                                      .labels
                                      .resolve,
                                  constructionFallbackToEnglish: widget
                                      .options
                                      .presentation
                                      .labels
                                      .fallbackToEnglish,
                                  dialogBuilder:
                                      widget.options.presentation.buildDialog,
                                  errorBuilder:
                                      widget.options.presentation.errorBuilder,
                                  onViewportChange: _publish3DChange,
                                  onSceneChanged: _publish3DChange,
                                  onObjectVisibilityToggled:
                                      _handle3DObjectVisibilityToggled,
                                  onObjectCreated: (obj) {
                                    widget.controller?.onObjectCreated?.call(
                                      obj,
                                    );
                                    _canvas3DKey.currentState?.setObjects([
                                      ...?_canvas3DKey.currentState?.objects,
                                      obj,
                                    ]);
                                  },
                                  onToolInstruction: (instruction) {
                                    setState(
                                      () => _toolInstruction = instruction,
                                    );
                                  },
                                  onSelectionChanged: (object) => _notifyHost(
                                    () => widget.controller?.onSelectionChanged
                                        ?.call(object),
                                  ),
                                  onReady: _syncController,
                                ),
                              ),
                              Positioned.fill(
                                child: _workspaceRegion(
                                  widget.options.canvas3DOverlayBuilder,
                                  const SizedBox.shrink(),
                                ),
                              ),
                              if (_panelFor3D == null &&
                                  _current3DTool != ConstructionTool.move &&
                                  ToolInfo.all[_current3DTool]!.behavior !=
                                      ToolBehavior.command)
                                Positioned(
                                  top: 8,
                                  left: 8,
                                  right: 60,
                                  child: Material(
                                    color: cs.surfaceContainerLow,
                                    elevation: 2,
                                    borderRadius: BorderRadius.circular(18),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        8,
                                        4,
                                        8,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  '${widget.options.presentation.labels.resolve(ToolInfo.all[_current3DTool]!.group.label)} / ${widget.options.presentation.labels.resolve(ToolInfo.all[_current3DTool]!.name)}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .labelLarge,
                                                ),
                                                Text(
                                                  _currentToolInstruction() ??
                                                      widget
                                                          .options
                                                          .presentation
                                                          .labels
                                                          .resolve(
                                                            ToolInfo
                                                                .all[_current3DTool]!
                                                                .tooltip,
                                                          ),
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall,
                                                ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: widget
                                                .options
                                                .presentation
                                                .labels
                                                .resolve('取消当前工具'),
                                            onPressed: () => _setActiveTool(
                                              ConstructionTool.move,
                                            ),
                                            icon: const Icon(Icons.close),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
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

enum _WorkspacePanel { formula, tools, table, data }

// Read the live snapshot at pop time because canvas gestures can change it
// without rebuilding the workspace. On a root route, keyboard visibility
// changes whether the platform should dispatch Back to Flutter.
class _WorkspacePopNotifier extends ChangeNotifier
    implements ValueListenable<bool> {
  _WorkspacePopNotifier(this._canPop);

  final bool Function() _canPop;
  bool _keyboardVisible = false;

  @override
  bool get value => _canPop();

  void updateKeyboardVisibility(bool visible) {
    if (visible == _keyboardVisible) return;
    _keyboardVisible = visible;
    notifyListeners();
  }
}

typedef _DrawingOpenApproval = ({String? fingerprint, int revision});

enum _UnsavedDecision { discard, save, recheck, targetUnavailable }

typedef _PausedNativeEditors =
    Map<
      MathFormulaFieldState,
      (int generation, bool loaded, int sourceRevision)
    >;

typedef _FormulaDraftIdentity = (
  MathFormulaFieldState? editor,
  int? generation,
  int sourceRevision,
  int nativeActivation,
);
typedef _DiscardedFormulaDraft = ({
  _FormulaDraftIdentity identity,
  String source,
  int updates,
});

/// State for a single formula row.
// The dialog route can still build editable fields during its reverse
// transition after Navigator.pop has completed the showDialog future.
// Keep these controllers with the actual mounted dialog subtree.
class _IntegralBoundsOwner extends StatefulWidget {
  const _IntegralBoundsOwner({required this.builder});

  final Widget Function(
    TextEditingController lower,
    TextEditingController upper,
  )
  builder;

  @override
  State<_IntegralBoundsOwner> createState() => _IntegralBoundsOwnerState();
}

class _IntegralBoundsOwnerState extends State<_IntegralBoundsOwner> {
  final _lower = TextEditingController(text: '0');
  final _upper = TextEditingController(text: '1');

  @override
  Widget build(BuildContext context) => widget.builder(_lower, _upper);

  @override
  void dispose() {
    _lower.dispose();
    _upper.dispose();
    super.dispose();
  }
}

class _DomainEditorDialog extends StatefulWidget {
  final String title;
  final String lowerExpression;
  final String upperExpression;
  final bool includeLower;
  final bool includeUpper;
  final bool mathematical;
  final bool showWebView;
  final String Function(String sourceText) labelResolver;
  final Future<void> Function(
    MathFormulaFieldState editor,
    String action,
    bool Function() isTargetActive,
  )
  onClipboard;

  const _DomainEditorDialog({
    required this.title,
    required this.lowerExpression,
    required this.upperExpression,
    required this.includeLower,
    required this.includeUpper,
    required this.mathematical,
    required this.showWebView,
    required this.onClipboard,
    required this.labelResolver,
  });

  @override
  State<_DomainEditorDialog> createState() => _DomainEditorDialogState();
}

class _DomainEditorDialogState extends State<_DomainEditorDialog> {
  String _label(String source) => widget.labelResolver(source);
  final GlobalKey<MathFormulaFieldState> _lowerEditorKey =
      GlobalKey<MathFormulaFieldState>();
  final GlobalKey<MathFormulaFieldState> _upperEditorKey =
      GlobalKey<MathFormulaFieldState>();
  late final TextEditingController _lower;
  late final TextEditingController _upper;
  late final String _initialLower;
  late final String _initialUpper;
  late bool _mathematical;
  late bool _includeLower;
  late bool _includeUpper;
  bool _keyboardVisible = false;
  bool _editingLower = true;
  int _endpointActivation = 0;
  bool _endpointClosing = false;

  @override
  void initState() {
    super.initState();
    _lower = TextEditingController(text: widget.lowerExpression);
    _upper = TextEditingController(text: widget.upperExpression);
    _initialLower = widget.lowerExpression;
    _initialUpper = widget.upperExpression;
    _mathematical = widget.mathematical;
    _includeLower = widget.includeLower;
    _includeUpper = widget.includeUpper;
  }

  @override
  void dispose() {
    _endpointActivation++;
    _lower.dispose();
    _upper.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    if (_endpointClosing) return;
    final route = ModalRoute.of(context);
    _endpointClosing = true;
    _endpointActivation++;
    try {
      await _lowerEditorKey.currentState?.flush();
      await _upperEditorKey.currentState?.flush();
      if (!mounted || route?.isCurrent != true) return;
      Navigator.pop(context, (
        _lower.text,
        _upper.text,
        _includeLower,
        _includeUpper,
      ));
    } finally {
      if (mounted) _endpointClosing = false;
    }
  }

  void _close() {
    _endpointClosing = true;
    _endpointActivation++;
    Navigator.pop(context);
  }

  void _setKeyboardVisible(bool visible) {
    if (_keyboardVisible == visible) return;
    _endpointActivation++;
    _keyboardVisible = visible;
  }

  void _activateEndpoint(bool lower) => setState(() {
    if (_editingLower != lower) _endpointActivation++;
    _editingLower = lower;
    _setKeyboardVisible(_mathematical);
  });

  void _openEndpointKeyboard() => setState(() {
    _setKeyboardVisible(_mathematical);
  });

  void _cancelEndpointEdit() {
    _endpointActivation++;
    final controller = _editingLower ? _lower : _upper;
    controller.text = _editingLower ? _initialLower : _initialUpper;
  }

  Future<void> _sendEndpointCommand(String kind, String value) async {
    final lower = _editingLower;
    final key = lower ? _lowerEditorKey : _upperEditorKey;
    final editor = key.currentState;
    if (editor == null) return;
    if (kind != 'clipboard') {
      await editor.command(kind, value);
      return;
    }
    final activation = _endpointActivation;
    final controller = lower ? _lower : _upper;
    final route = ModalRoute.of(context);
    bool isTargetActive() =>
        mounted &&
        !_endpointClosing &&
        _mathematical &&
        _keyboardVisible &&
        _editingLower == lower &&
        _endpointActivation == activation &&
        route?.isCurrent == true &&
        identical(key.currentState, editor) &&
        editor.mounted &&
        identical(editor.widget.controller, controller);
    if (!isTargetActive()) return;
    await widget.onClipboard(editor, value, isTargetActive);
  }

  @override
  Widget build(BuildContext context) {
    final activeEndpoint = _label(_editingLower ? '左端点' : '右端点');
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final keyboardHeight = mathKeyboardHeightForViewport(viewportHeight);
    return Dialog(
      child: SizedBox(
        width: 560,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: viewportHeight * 0.9),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _label(widget.title),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text(_label('源码输入'))),
                      ButtonSegment(value: true, label: Text(_label('数学键盘输入'))),
                    ],
                    selected: {_mathematical},
                    onSelectionChanged: (selection) => setState(() {
                      if (_mathematical != selection.first)
                        _endpointActivation++;
                      _mathematical = selection.first;
                      if (!_mathematical) _setKeyboardVisible(false);
                    }),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Tooltip(
                        message: _includeLower
                            ? _label('包含左端点；点击改为开区间')
                            : _label('不包含左端点；点击改为闭区间'),
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _includeLower = !_includeLower),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(36, 48),
                            padding: EdgeInsets.zero,
                          ),
                          child: Text(
                            _includeLower ? '[' : '(',
                            style: const TextStyle(fontSize: 28),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            MathFormulaField(
                              key: _lowerEditorKey,
                              controller: _lower,
                              mathematical: _mathematical,
                              allowModeSwitch: false,
                              showWebView: widget.showWebView,
                              onReadyChanged: () {
                                if (mounted) setState(() {});
                              },
                              label: _lower.text.isEmpty ? '−∞' : _label('左端点'),
                              onModeChanged: (_) {},
                              onActivate: () => _activateEndpoint(true),
                              onChanged: () => setState(() {}),
                              onSubmitted: () {},
                            ),
                            if (_mathematical && _lower.text.isEmpty)
                              Positioned(
                                left: 8,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surfaceContainerLow,
                                    ),
                                    child: Text(
                                      '−∞',
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Text(',', style: TextStyle(fontSize: 22)),
                      ),
                      Expanded(
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            MathFormulaField(
                              key: _upperEditorKey,
                              controller: _upper,
                              mathematical: _mathematical,
                              allowModeSwitch: false,
                              showWebView: widget.showWebView,
                              onReadyChanged: () {
                                if (mounted) setState(() {});
                              },
                              label: _upper.text.isEmpty ? '+∞' : _label('右端点'),
                              onModeChanged: (_) {},
                              onActivate: () => _activateEndpoint(false),
                              onChanged: () => setState(() {}),
                              onSubmitted: () {},
                            ),
                            if (_mathematical && _upper.text.isEmpty)
                              Positioned(
                                left: 8,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surfaceContainerLow,
                                    ),
                                    child: Text(
                                      '+∞',
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Tooltip(
                        message: _includeUpper
                            ? _label('包含右端点；点击改为开区间')
                            : _label('不包含右端点；点击改为闭区间'),
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _includeUpper = !_includeUpper),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(36, 48),
                            padding: EdgeInsets.zero,
                          ),
                          child: Text(
                            _includeUpper ? ']' : ')',
                            style: const TextStyle(fontSize: 28),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(_label('空端点表示无界区间；端点支持公式参数。')),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(_label('点击括号切换开闭区间。')),
                  ),
                  if (_mathematical)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          TextButton.icon(
                            onPressed: _openEndpointKeyboard,
                            icon: const Icon(Icons.keyboard),
                            label: Text(_label('打开端点数学键盘')),
                          ),
                          Text(
                            activeEndpoint,
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ],
                      ),
                    ),
                  if (_mathematical && _keyboardVisible)
                    SizedBox(
                      height: keyboardHeight,
                      child: MathKeyboard(
                        enabled:
                            (_editingLower
                                    ? _lowerEditorKey.currentState
                                    : _upperEditorKey.currentState)
                                ?.ready ??
                            false,
                        supportsStructuredEditing:
                            (_editingLower
                                    ? _lowerEditorKey.currentState
                                    : _upperEditorKey.currentState)
                                ?.supportsStructuredEditing ??
                            false,
                        activeLabel: activeEndpoint,
                        location:
                            (_editingLower
                                    ? _lowerEditorKey.currentState
                                    : _upperEditorKey.currentState)
                                ?.location ??
                            _label('定义域端点'),
                        onCommand: _sendEndpointCommand,
                        onDismiss: () =>
                            setState(() => _setKeyboardVisible(false)),
                        onCancel: _cancelEndpointEdit,
                        onPlot: _apply,
                        plotLabel: _label('绘图'),
                        labelResolver: widget.labelResolver,
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(onPressed: _close, child: Text(_label('取消'))),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _apply,
                        child: Text(_label('应用')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorksheetPointPainter extends CustomPainter {
  const _WorksheetPointPainter({
    required this.points,
    required this.bounds,
    required this.color,
  });

  final List<Offset> points;
  final (double, double, double, double) bounds;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final (xMin, yMin, xMax, yMax) = bounds;
    if (points.isEmpty ||
        !xMin.isFinite ||
        !xMax.isFinite ||
        !yMin.isFinite ||
        !yMax.isFinite ||
        xMax <= xMin ||
        yMax <= yMin) {
      return;
    }
    final paint = Paint()..color = color;
    for (final point in points) {
      final screen = Offset(
        (point.dx - xMin) / (xMax - xMin) * size.width,
        (yMax - point.dy) / (yMax - yMin) * size.height,
      );
      if (screen.dx >= 0 &&
          screen.dx <= size.width &&
          screen.dy >= 0 &&
          screen.dy <= size.height) {
        canvas.drawCircle(screen, 4, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WorksheetPointPainter oldDelegate) =>
      !listEquals(points, oldDelegate.points) ||
      bounds != oldDelegate.bounds ||
      color != oldDelegate.color;
}

class _FormulaState {
  static int _nextId = 0;
  static final Set<String> _knownIds = {};
  final String id;
  late final String identity;
  final TextEditingController controller;
  final TextEditingController domainMinController = TextEditingController();
  final TextEditingController domainMaxController = TextEditingController();
  final GlobalKey rowKey = GlobalKey();
  final GlobalKey<MathFormulaFieldState> editorKey = GlobalKey();
  String loadingText = '';
  bool webEditorActive = false;
  int? webActivationAwaitingFlush;
  (MathFormulaFieldState, int)? _activatedNativeEditor;
  (MathFormulaFieldState, int, int)? unreadNativeOpenDraft;
  final pendingWebCommands =
      <(MathFormulaFieldState editor, int generation, int revision), int>{};
  final pendingClipboardCancellations = <Completer<void>>{};

  void cancelPendingClipboardCommands() {
    for (final canceled in pendingClipboardCancellations) {
      if (!canceled.isCompleted) canceled.complete();
    }
  }

  int sourceEditRevision = 0;
  int nativeActivation = 0;
  int draftUpdates = 0;
  Color color;
  bool autoColor;
  String committedText2D = '';
  String committedText3D = '';
  FormulaEntry? hiddenPlot2D;
  Object3D? hiddenPlot3D;
  Object3D? removedPlotStyle3D;

  _FormulaDraftIdentity get draftIdentity {
    final editor = editorKey.currentState;
    return (
      editor,
      editor?.nativeGeneration,
      sourceEditRevision,
      nativeActivation,
    );
  }

  _DiscardedFormulaDraft get draftForOpen =>
      (identity: draftIdentity, source: controller.text, updates: draftUpdates);

  void recordNativeActivation(MathFormulaFieldState editor, int activation) {
    _activatedNativeEditor = (editor, editor.nativeGeneration);
    webEditorActive = true;
    webActivationAwaitingFlush = activation;
    nativeActivation = activation;
  }

  void forgetRetiredNativeActivation() {
    final editor = editorKey.currentState;
    if (editor != null &&
        _activatedNativeEditor != null &&
        _activatedNativeEditor != (editor, editor.nativeGeneration)) {
      _activatedNativeEditor = null;
      webEditorActive = false;
      webActivationAwaitingFlush = null;
    }
  }

  void replaceSource({bool keepActiveNativeEditor = false}) {
    sourceEditRevision++;
    if (!keepActiveNativeEditor) {
      webEditorActive = false;
      webActivationAwaitingFlush = null;
    }
  }

  bool get hasPendingWebCommands {
    final editor = editorKey.currentState;
    return editor != null &&
        !editor.nativeSourceReadOnly &&
        pendingWebCommands.containsKey((
          editor,
          editor.nativeGeneration,
          editor.revision,
        ));
  }

  bool get hasPendingOpenInput =>
      hasPendingWebCommands ||
      editorKey.currentState?.hasPendingNativeInput == true;

  bool get hasConfirmedOpenPause =>
      editorKey.currentState?.hasConfirmedInputPause == true;

  bool get hasUnreadNativeOpenDraft {
    final editor = editorKey.currentState;
    return editor != null &&
        unreadNativeOpenDraft ==
            (editor, editor.nativeGeneration, editor.revision);
  }

  String committedText(ViewMode view) =>
      view == ViewMode.mode2D ? committedText2D : committedText3D;
  bool visible;
  bool includeDomainMin = true;
  bool includeDomainMax = true;
  String get domainStartExpression => domainMinController.text;
  set domainStartExpression(String value) => domainMinController.text = value;
  String get domainEndExpression => domainMaxController.text;
  set domainEndExpression(String value) => domainMaxController.text = value;
  bool get includeDomainStart => includeDomainMin;
  set includeDomainStart(bool value) => includeDomainMin = value;
  bool get includeDomainEnd => includeDomainMax;
  set includeDomainEnd(bool value) => includeDomainMax = value;

  _FormulaState({
    required this.controller,
    required this.color,
    String? id,
    this.autoColor = true,
    this.visible = true,
    this.hiddenPlot3D,
    String domainStartExpression = '',
    String domainEndExpression = '',
    bool includeDomainStart = true,
    bool includeDomainEnd = true,
    String? identity,
  }) : id = id ?? identity ?? _newId() {
    this.identity = identity ?? this.id;
    this.domainStartExpression = domainStartExpression;
    this.domainEndExpression = domainEndExpression;
    this.includeDomainStart = includeDomainStart;
    this.includeDomainEnd = includeDomainEnd;
    _knownIds.add(this.id);
  }

  static String _newId() {
    String candidate;
    do {
      candidate = 'row-${_nextId++}';
    } while (_knownIds.contains(candidate));
    return candidate;
  }
}
