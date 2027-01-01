import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../pages/math_workspace_capabilities.dart';
import '../pages/math_editor_config.dart';
import 'math_editor_host.dart'
    if (dart.library.js_interop) 'math_editor_host_web.dart';
import 'linux_webkit_runtime_stub.dart'
    if (dart.library.io) 'linux_webkit_runtime.dart';
import 'math_keyboard.dart' show mathKeyboardControlWords;
import 'math_ui_tokens.dart';

class _RetiredNativeReply implements Exception {
  const _RetiredNativeReply();
}

typedef _NativeCutCapture = ({
  int generation,
  int revision,
  String selection,
  String latex,
});

/// A formula editor with source and mathematical input modes.
///
/// Native platforms with an embedded WebView use the bundled MathLive editor.
/// Web embeds the same assets in an iframe. Other platforms use source editing.
class MathFormulaField extends StatefulWidget {
  final TextEditingController controller;
  final bool mathematical;
  final bool showWebView;
  final MathEditorConfig editorConfig;
  final String label;
  final String Function(String sourceText)? labelResolver;
  final Widget Function(BuildContext context, String message)? errorBuilder;
  final bool allowModeSwitch;

  /// Whether to show the math-mode switch while mathematical input is active.
  final bool showModeSwitch;
  final VoidCallback? onRevert;
  final VoidCallback? onReadyChanged;
  final VoidCallback? onCaretChanged;
  final Color? fillColor;
  final ValueChanged<bool> onModeChanged;
  final VoidCallback onActivate;
  final VoidCallback? onActivationStarted;

  /// Called after the embedded editor reports losing focus.
  final VoidCallback? onNativeBlur;

  /// Called when a pending native edit settles.
  final VoidCallback? onNativeInputSettled;

  /// Called when the source text field is edited directly.
  final VoidCallback? onSourceEdited;

  final VoidCallback onChanged;
  final VoidCallback onSubmitted;

  const MathFormulaField({
    super.key,
    required this.controller,
    required this.mathematical,
    required this.onModeChanged,
    required this.onActivate,
    this.onActivationStarted,
    this.onNativeBlur,
    this.onNativeInputSettled,
    this.onSourceEdited,
    required this.onChanged,
    required this.onSubmitted,
    required this.label,
    this.labelResolver,
    this.errorBuilder,
    this.showWebView = true,
    this.editorConfig = const MathEditorConfig(),
    this.allowModeSwitch = true,
    this.showModeSwitch = true,
    this.onRevert,
    this.onReadyChanged,
    this.onCaretChanged,
    this.fillColor,
  });

  /// Whether this platform can run the bundled MathLive editor.
  static bool get supported => MathWorkspaceCapabilities.current.mathLiveEditor;

  @override
  State<MathFormulaField> createState() => MathFormulaFieldState();
}

class MathFormulaFieldState extends State<MathFormulaField>
    with AutomaticKeepAliveClientMixin {
  // The math container adds a one-pixel border on both sides; keep the full
  // row at the same 48dp height as the source TextField.
  static const double _formulaInputHeight = 46;
  static const double _formulaRowHeight = 48;
  static const _openBridgeTimeout = Duration(seconds: 1);
  static const _openSnapshotTimeout = Duration(seconds: 3);

  @override
  bool get wantKeepAlive => true;
  Future<dynamic> Function(String, List<Object>)? _web;
  final FocusNode _sourceFocus = FocusNode();
  Future<void> _pending = Future.value();
  int _lastQueuedOperation = 0;
  int _runningQueuedOperation = 0;
  ({int operation, Completer<dynamic> reply})? _queuedNativeReply;
  final _openInputPauses = <Object>{};
  Completer<void>? _openInputResumed;
  Timer? _openResumeRetry;
  int _openPauseToken = 0;
  bool _openPauseConfirmed = false;
  int? _resumingOpenToken;
  bool _ready = false;
  bool _initializing = false;
  int _activationGeneration = 0;
  VoidCallback? _focusOnReady;
  bool _editorDismissed = false;
  bool _sourceReady = false;
  bool _networkPolicyReady = true;
  bool _blockNetworkLoads = false;
  int _networkPolicyRequest = 0;
  late bool _runtimeAvailable;
  (int, int)? _unconfirmedSourceImport;
  bool _receiving = false;
  bool _applyingFallbackEdit = false;
  bool _applyingFallbackNavigation = false;
  bool _hasUnsupportedSyntax = false;
  int _webGeneration = 0;
  int _loadAttempts = 0;
  MathEditorStatus? _reportedEditorStatus;
  Widget? _cachedPlatformEditor;
  int? _cachedPlatformEditorGeneration;
  int _revision = 0;
  int _sequence = -1;
  final _nativePasteCaptures =
      <Completer<void>, ({int generation, int revision, int sequence})>{};
  final _nativeCutCaptures = <Completer<void>, _NativeCutCapture>{};
  ({int token, _NativeCutCapture capture})? _pausedCutSelection;
  ({(int, int, int) identity, bool settled})? _pausedPendingDraft;
  int _nativeSnapshotRequest = 0;
  int _acceptedNativeSnapshotRequest = 0;
  (int, int)? _pendingNativeInputDraft;
  (int, int)? _readOnlyNativeDraft;
  ({(int, int) draft, int version})? _nativeInputVersion;
  String _lastSource = '';
  late TextSelection _lastSelection;
  int? _preferredVerticalColumn;
  Timer? _loadTimer;
  String? _failure;
  String _label(String source) => widget.labelResolver?.call(source) ?? source;
  ColorScheme? _colorScheme;
  String _location = '公式';
  final List<TextEditingValue> _fallbackUndo = [];
  final List<TextEditingValue> _fallbackRedo = [];
  String get location => _location;
  int get revision => _revision;
  int get nativeGeneration => _webGeneration;
  bool get _usesFallback =>
      !widget.showWebView ||
      !_nativeEditorAvailable ||
      !_networkPolicyReady ||
      _failure != null;
  bool get _nativeEditorAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux
      ? LinuxWebKitRuntime.instance.canUseEmbedded
      : MathFormulaField.supported;
  bool get _sourceImportUnconfirmed =>
      _unconfirmedSourceImport == (_webGeneration, _revision);
  bool get ready =>
      (_sourceReady &&
          !_sourceImportUnconfirmed &&
          !_initializing &&
          _failure == null) ||
      _usesFallback;
  bool get failed => _failure != null;
  bool get supportsStructuralNavigation => !_usesFallback;
  bool get supportsStructuredEditing => !_usesFallback;
  bool get hasLoadedNativeEditor => _ready && !_usesFallback;
  bool get inputPausedForOpen => _openInputResumed != null;
  bool get hasConfirmedInputPause => _openPauseConfirmed;
  bool get _hasCurrentPausedPendingDraft =>
      _openPauseConfirmed &&
      _pausedPendingDraft?.identity ==
          (_webGeneration, _revision, _openPauseToken);
  bool get hasSettledOpenDraft =>
      _hasCurrentPausedPendingDraft && _pausedPendingDraft!.settled;
  bool get hasPendingNativeInput =>
      _pendingNativeInputDraft == (_webGeneration, _revision);
  bool _snapshotHasPendingInput(Map<dynamic, dynamic> snapshot) {
    final delay = snapshot['formattingDelay'];
    return snapshot['pendingInput'] == true || (delay is int && delay > 0);
  }

  bool get nativeSourceReadOnly =>
      _readOnlyNativeDraft == (_webGeneration, _revision);

  @override
  void initState() {
    super.initState();
    _runtimeAvailable = _nativeEditorAvailable;
    LinuxWebKitRuntime.instance.addListener(_onLinuxRuntimeChanged);
    _lastSource = widget.controller.text;
    _lastSelection = widget.controller.selection;
    _blockNetworkLoads = widget.editorConfig.blockNetworkLoads;
    if (widget.showWebView &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      _networkPolicyReady = _blockNetworkLoads;
      if (!_networkPolicyReady) _resolveAndroidNetworkPolicy();
    }
    widget.controller.addListener(_sourceChanged);
    if (!kIsWeb) _startLoadTimer();
  }

  Future<void> _resolveAndroidNetworkPolicy() async {
    final request = ++_networkPolicyRequest;
    var canUseNetwork = false;
    try {
      canUseNetwork =
          await const MethodChannel('visual_math/android')
              .invokeMethod<bool>('hasInternetPermission') ??
          false;
    } catch (_) {
      // Without a confirmed INTERNET permission, keep WebView requests local.
    }
    if (!mounted || request != _networkPolicyRequest) return;
    setState(() {
      _blockNetworkLoads = !canUseNetwork;
      _networkPolicyReady = true;
    });
    _startLoadTimer();
  }

  void _onLinuxRuntimeChanged() {
    if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.linux)
      return;
    final available = _nativeEditorAvailable;
    if (available == _runtimeAvailable) return;
    _runtimeAvailable = available;
    setState(_resetEditor);
  }

  void _startLoadTimer() {
    _loadTimer?.cancel();
    if (!widget.showWebView || !_nativeEditorAvailable || !_networkPolicyReady)
      return;
    _reportEditorStatus(MathEditorStatus.loading);
    final generation = _webGeneration;
    _loadTimer = Timer(widget.editorConfig.loadTimeout, () {
      if (generation == _webGeneration && (!_sourceReady || _initializing)) {
        _recoverFromLoadFailure(generation);
      }
    });
  }

  void _reportEditorStatus(MathEditorStatus status) {
    if (_reportedEditorStatus == status) return;
    _reportedEditorStatus = status;
    final generation = _webGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _webGeneration ||
          _reportedEditorStatus != status) {
        return;
      }
      widget.editorConfig.onStatusChanged?.call(status);
    });
  }

  void _recoverFromLoadFailure(int generation) {
    if (!mounted || generation != _webGeneration || _failure != null) return;
    if (_loadAttempts < widget.editorConfig.autoRetryCount) {
      _loadAttempts++;
      setState(_resetEditor);
      return;
    }
    _markFailed(generation);
  }

  /// Retries MathLive after a load or WebView renderer failure.
  ///
  /// Formula source remains in [controller] while the native editor reloads.
  void retryNativeEditor() {
    if (!mounted || !widget.showWebView || !_nativeEditorAvailable) return;
    _loadAttempts = 0;
    setState(_resetEditor);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final colors = Theme.of(context).colorScheme;
    if (colors != _colorScheme) {
      _colorScheme = colors;
      unawaited(_syncTheme());
    }
  }

  Future<void> _syncTheme({bool duringInitialization = false}) {
    if (_failure != null || (!_ready && !duringInitialization)) {
      return Future.value();
    }
    final colors = _colorScheme!;
    String css(Color color) =>
        '#${color.toARGB32().toRadixString(16).substring(2)}';
    return _enqueue(() async {
      await _evaluateQueued(
        method: 'theme',
        args: [css(colors.onSurface), css(colors.primary)],
      );
    });
  }

  @override
  void didUpdateWidget(MathFormulaField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.mathematical) _focusOnReady = null;
    if (!oldWidget.mathematical && widget.mathematical) _sourceFocus.unfocus();
    final editorPolicyChanged = oldWidget.editorConfig
        .requiresEditorReloadComparedTo(widget.editorConfig);
    if (oldWidget.showWebView != widget.showWebView || editorPolicyChanged) {
      _loadAttempts = 0;
      _blockNetworkLoads = widget.editorConfig.blockNetworkLoads;
      _networkPolicyReady =
          widget.editorConfig.blockNetworkLoads ||
          !widget.showWebView ||
          kIsWeb ||
          defaultTargetPlatform != TargetPlatform.android;
      if (!_networkPolicyReady) {
        _resolveAndroidNetworkPolicy();
      } else {
        _networkPolicyRequest++;
      }
      _resetEditor();
    } else if (oldWidget.editorConfig.loadTimeout !=
        widget.editorConfig.loadTimeout) {
      _startLoadTimer();
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_sourceChanged);
      widget.controller.addListener(_sourceChanged);
      _fallbackUndo.clear();
      _fallbackRedo.clear();
      _lastSource = widget.controller.text;
      _lastSelection = widget.controller.selection;
      _preferredVerticalColumn = null;
      _revision++;
      _invalidateStaleNativeClipboardCaptures();
      unawaited(_syncSource());
    }
  }

  void _resetEditor() {
    _loadTimer?.cancel();
    _focusOnReady = null;
    _reportedEditorStatus = null;
    _webGeneration++;
    _initializing = false;
    _invalidateStaleNativeClipboardCaptures();
    _retireQueuedNativeReply();
    _openPauseConfirmed = false;
    if (_openInputPauses.isEmpty) _notifyOpenInputResumed();
    _pending = Future.value();
    _web = null;
    _ready = false;
    _sourceReady = false;
    _unconfirmedSourceImport = null;
    _failure = null;
    _hasUnsupportedSyntax = false;
    _sequence = -1;
    if (!kIsWeb) _startLoadTimer();
    final generation = _webGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _webGeneration) {
        widget.onReadyChanged?.call();
      }
    });
  }

  void _sourceChanged() {
    final controller = widget.controller;
    final textChanged = controller.text != _lastSource;
    final selectionChanged = controller.selection != _lastSelection;
    if (_receiving || (!textChanged && !selectionChanged)) return;
    _lastSelection = controller.selection;
    if (textChanged) {
      _lastSource = controller.text;
      final retryNativeImport =
          _failure != null &&
          widget.showWebView &&
          _ready &&
          _queuedNativeReply == null;
      if (_usesFallback || retryNativeImport) {
        setState(() {
          if (retryNativeImport) {
            _unconfirmedSourceImport = (_webGeneration, _revision + 1);
          }
        });
      }
      _revision++;
      _sequence = -1;
      _invalidateStaleNativeClipboardCaptures();
      _preferredVerticalColumn = null;
      if (!_applyingFallbackEdit) {
        _fallbackUndo.clear();
        _fallbackRedo.clear();
      }
      unawaited(_syncSource(recovering: retryNativeImport));
    }
    if (selectionChanged && !_applyingFallbackNavigation) {
      _preferredVerticalColumn = null;
    }
  }

  Future<void> _enqueue(
    Future<void> Function() action, {
    bool reportFailure = true,
  }) {
    final generation = _webGeneration;
    final operation = ++_lastQueuedOperation;
    _pending = _pending.then((_) async {
      if (!mounted || generation != _webGeneration) return;
      _runningQueuedOperation = operation;
      try {
        await action();
      } on _RetiredNativeReply {
        // Open treats the interrupted operation as unread and can retry it.
      } catch (_) {
        if (reportFailure) _reportNativeBridgeFailure(generation);
      }
    });
    return _pending;
  }

  void _reportNativeBridgeFailure(int generation) {
    if (!mounted || generation != _webGeneration || _usesFallback) return;
    setState(() => _failure = '公式编辑器加载失败，可切换到源码继续编辑。');
    widget.onReadyChanged?.call();
  }

  void _markFailed(int generation) {
    if (!mounted || generation != _webGeneration || _failure != null) return;
    _loadTimer?.cancel();
    _focusOnReady = null;
    // Retire an empty session before queuing the failed status callback, so
    // its generation guard sees the newly current fallback generation.
    if (!_ready) _webGeneration++;
    widget.editorConfig.onError?.call(
      StateError('MathLive editor failed to load'),
    );
    _reportEditorStatus(MathEditorStatus.failed);
    // Activation can precede the initial load. Retire that empty session
    // so Save does not wait for a draft the editor could never accept.
    _ready = false;
    _sourceReady = false;
    _initializing = false;
    _retireQueuedNativeReply();
    _reportNativeBridgeFailure(_webGeneration);
  }

  Future<void> _markReady(int generation) async {
    if (!mounted ||
        generation != _webGeneration ||
        _failure != null ||
        _ready ||
        _initializing) {
      return;
    }
    _initializing = true;
    _ready = true;
    var notifyReady = false;
    try {
      final controller = _web;
      if (controller != null && _openInputPauses.isNotEmpty) {
        unawaited(
          _enqueue(() async {
            if (_openInputPauses.isNotEmpty) {
              await controller('pauseInput', [
                _openPauseToken,
                false,
              ]).timeout(_openBridgeTimeout);
            }
          }, reportFailure: false),
        );
      }
      await _syncSource();
      if (!mounted || generation != _webGeneration || _failure != null) return;
      await _syncTheme();
      if (mounted && generation == _webGeneration && _failure == null) {
        _loadTimer?.cancel();
        _loadAttempts = 0;
        _reportEditorStatus(MathEditorStatus.ready);
        setState(() {});
        notifyReady = true;
      }
    } catch (_) {
      _markFailed(generation);
    } finally {
      if (generation == _webGeneration) {
        _initializing = false;
        if (notifyReady) {
          widget.onReadyChanged?.call();
          final focus = _focusOnReady;
          _focusOnReady = null;
          focus?.call();
        }
      }
    }
  }

  Future<dynamic> _evaluateQueued({
    required String method,
    List<Object> args = const [],
    Duration? timeout,
    ValueChanged<dynamic>? onLateReply,
  }) async {
    final retired = Completer<dynamic>();
    _queuedNativeReply = (operation: _runningQueuedOperation, reply: retired);
    var stoppedWaiting = false;
    try {
      final nativeReply = _web!(method, args);
      if (onLateReply != null) {
        unawaited(
          nativeReply.then<void>((value) {
            if (stoppedWaiting || retired.isCompleted) onLateReply(value);
          }, onError: (Object _, StackTrace _) {}),
        );
      }
      final reply = Future.any([nativeReply, retired.future]);
      return await (timeout == null ? reply : reply.timeout(timeout));
    } finally {
      stoppedWaiting = true;
      if (identical(_queuedNativeReply?.reply, retired))
        _queuedNativeReply = null;
    }
  }

  void _retireQueuedNativeReply() {
    if (_queuedNativeReply?.reply case final reply? when !reply.isCompleted) {
      reply.completeError(const _RetiredNativeReply());
    }
  }

  Future<bool> _waitForQueuedOperationsForOpen(int generation) async {
    // The captured queue tail excludes work added after validation started.
    final throughOperation = _lastQueuedOperation;
    final completed = _pending.then((_) => true);
    var interrupted = false;
    while (mounted && generation == _webGeneration) {
      if (await completed.timeout(
        _openSnapshotTimeout,
        onTimeout: () => false,
      )) {
        return !interrupted;
      }
      final blocked = _queuedNativeReply;
      if (!mounted ||
          generation != _webGeneration ||
          blocked == null ||
          blocked.operation > throughOperation) {
        return false;
      }
      _retireQueuedNativeReply();
      interrupted = true;
    }
    return false;
  }

  Future<void> _syncSource({bool recovering = false}) {
    final source = widget.controller.text;
    final version = _revision;
    final generation = _webGeneration;
    return _enqueue(() async {
      if ((!recovering && _usesFallback) || !_ready || version != _revision)
        return;
      final dynamic result;
      try {
        result = await _evaluateQueued(
          method: 'setSource',
          args: [source, version, if (recovering) true],
          timeout: recovering ? _openSnapshotTimeout : null,
          onLateReply: (reply) =>
              _markNativeSourceReadyFromReply(reply, generation, version),
        );
      } on _RetiredNativeReply {
        _checkRetiredSourceImport(generation, version, mayRetry: !recovering);
        rethrow;
      } on TimeoutException {
        if (!recovering) rethrow;
        _checkRetiredSourceImport(generation, version, mayRetry: false);
        return;
      }
      _acceptResult(result, generation);
      if (_sourceImportUnconfirmed) {
        _markNativeSourceReadyFromReply(result, generation, version);
        if (_sourceImportUnconfirmed) {
          _checkRetiredSourceImport(generation, version, mayRetry: false);
        }
      } else {
        _markNativeSourceReady(generation, version);
      }
    });
  }

  void _checkRetiredSourceImport(
    int generation,
    int revision, {
    required bool mayRetry,
  }) {
    if (!mounted || generation != _webGeneration || revision != _revision)
      return;
    setState(() => _unconfirmedSourceImport = (generation, revision));
    widget.onReadyChanged?.call();
    bool stillUnconfirmed() =>
        mounted &&
        generation == _webGeneration &&
        revision == _revision &&
        _sourceImportUnconfirmed;
    Future<void> reconcile() async {
      if (!mayRetry) _reportNativeBridgeFailure(generation);
      try {
        await _readSnapshot(
          'snapshot',
          reportFailure: false,
          canReadForOpen: stillUnconfirmed,
        ).timeout(_openSnapshotTimeout);
      } on TimeoutException {
        // A native command ahead of this snapshot may still be stalled. The
        // source editor remains usable while the late reply is reconciled.
      }
      if (!stillUnconfirmed()) return;
      if (mayRetry) {
        await _syncSource(recovering: true);
      }
    }

    unawaited(reconcile());
  }

  void _markNativeSourceReady(int generation, int revision) {
    if (!mounted ||
        generation != _webGeneration ||
        revision != _revision ||
        (!_ready && _failure != null)) {
      return;
    }
    if (_sourceReady && _unconfirmedSourceImport == null) {
      _resumeOpenInput();
      return;
    }
    setState(() {
      if (_unconfirmedSourceImport != null) _failure = null;
      _sourceReady = true;
      _unconfirmedSourceImport = null;
    });
    widget.onReadyChanged?.call();
    _resumeOpenInput();
  }

  void _markNativeSourceReadyFromReply(
    dynamic value,
    int generation,
    int revision,
  ) {
    try {
      final snapshot = value is String ? jsonDecode(value) : value;
      if (snapshot is Map && snapshot['revision'] == revision) {
        _markNativeSourceReady(generation, revision);
      }
    } on FormatException {
      // A malformed late reply cannot establish readiness.
    }
  }

  @visibleForTesting
  void acceptSnapshot(Map<String, dynamic> snapshot) {
    if (!mounted || snapshot['revision'] != _revision) return;
    if (snapshot['inputVersion'] case final int version) {
      final draft = (_webGeneration, _revision);
      final previous = _nativeInputVersion;
      if (previous == null ||
          previous.draft != draft ||
          version >= previous.version) {
        _nativeInputVersion = (draft: draft, version: version);
        _pendingNativeInputDraft = _snapshotHasPendingInput(snapshot)
            ? draft
            : null;
      }
    }
    final sequence = snapshot['sequence'];
    if (sequence is int) {
      if (sequence < _sequence) return;
      _sequence = sequence;
    }
    if (snapshot['sourceReadOnly'] case final bool readOnly) {
      _readOnlyNativeDraft = readOnly ? (_webGeneration, _revision) : null;
    }
    _invalidateStaleNativeClipboardCaptures();
    final errors = snapshot['errors'];
    if (errors is List) {
      final hasErrors = errors.isNotEmpty;
      if (hasErrors != _hasUnsupportedSyntax) {
        setState(() => _hasUnsupportedSyntax = hasErrors);
      }
    }
    if (snapshot['location'] is String && snapshot['location'] != _location) {
      _location = snapshot['location'];
      widget.onCaretChanged?.call();
    }
    final latex = snapshot['latex'];
    if (snapshot['edited'] == true && latex is String && latex != _lastSource) {
      _receiving = true;
      _lastSource = latex;
      widget.controller.value = TextEditingValue(
        text: latex,
        selection: TextSelection.collapsed(offset: latex.length),
      );
      _receiving = false;
      widget.onChanged();
    }
  }

  void _acceptResult(dynamic value, int generation) {
    if (!mounted || generation != _webGeneration) return;
    if (value is String) value = jsonDecode(value);
    if (value is Map) acceptSnapshot(Map<String, dynamic>.from(value));
  }

  /// Inserts host-provided LaTeX even while the native editor is starting.
  ///
  /// During startup the source controller is authoritative, so editing it
  /// directly lets the native editor import the latest revision when ready.
  Future<void> insertLatex(String latex) async {
    if (widget.mathematical && _ready && !_usesFallback) {
      await command('insert', latex);
      return;
    }
    _fallbackCommand('insert', latex);
  }

  /// Queue commands and consume their returned snapshot before page actions.
  Future<void> command(String kind, String value) {
    if (_usesFallback) {
      _fallbackCommand(kind, value);
      return Future.value();
    }
    final generation = _webGeneration;
    return _enqueue(() async {
      if (!_ready || _failure != null) return;
      final result = await _evaluateQueued(
        method: 'command',
        args: [kind, value],
      );
      _acceptResult(result, generation);
    });
  }

  void _fallbackCommand(String kind, String value) {
    final controller = widget.controller;
    final text = controller.text;
    final selection = controller.selection;
    final start = selection.isValid
        ? selection.start.clamp(0, text.length).toInt()
        : text.length;
    final end = selection.isValid
        ? selection.end.clamp(0, text.length).toInt()
        : text.length;
    final characterBoundary = CharacterBoundary(text);

    if (kind == 'navigate') {
      final caret = selection.isValid ? selection.extentOffset : text.length;
      final isVertical = value == 'up' || value == 'down';
      if (isVertical) {
        _preferredVerticalColumn ??= _graphemeColumn(
          text,
          _lineStart(text, caret),
          caret,
        );
      } else {
        _preferredVerticalColumn = null;
      }
      final offset = switch (value) {
        'left' =>
          start == end
              ? characterBoundary.getLeadingTextBoundaryAt(start - 1) ?? 0
              : start,
        'right' =>
          start == end
              ? characterBoundary.getTrailingTextBoundaryAt(end) ?? text.length
              : end,
        'up' => _verticalOffset(
          text,
          caret,
          _preferredVerticalColumn!,
          down: false,
        ),
        'down' => _verticalOffset(
          text,
          caret,
          _preferredVerticalColumn!,
          down: true,
        ),
        'out' => text.length,
        _ => null,
      };
      if (offset != null) {
        _applyingFallbackNavigation = isVertical;
        try {
          controller.selection = TextSelection.collapsed(
            offset: offset.clamp(0, text.length).toInt(),
          );
        } finally {
          _applyingFallbackNavigation = false;
        }
      }
      return;
    }

    if (kind == 'insert') {
      if (value.contains(RegExp(r'#[@?0]'))) {
        _insertFallbackTemplate(text, start, end, value);
        return;
      }
      // A letter touching a TeX control word becomes part of its name.
      final letters = RegExp(r'[a-zA-Z]+');
      final slash = start > 0 ? text.lastIndexOf(r'\', start - 1) : -1;
      final prefix = slash < 0 ? '' : text.substring(slash, start);
      var insertion = value;
      if (value.startsWith(letters) &&
          mathKeyboardControlWords.contains(prefix)) {
        // Allow repairing a longer command such as \in[f]ty after backspace.
        final previous = _fallbackUndo.lastOrNull;
        final restoresDeletion =
            previous != null &&
            previous.text.length > text.length &&
            (previous.selection.isCollapsed ||
                previous.selection.start == start) &&
            previous.text.startsWith('${text.substring(0, start)}$value') &&
            previous.text.endsWith(text.substring(start));
        final retypesSelection = start != end && text.startsWith(value, start);
        if (!restoresDeletion && !retypesSelection) insertion = ' $value';
      } else if (text.startsWith(letters, end) &&
          mathKeyboardControlWords.contains(value)) {
        insertion = '$value ';
      }
      _replaceFallbackText(text, start, end, insertion);
      return;
    }
    if (kind != 'command') return;

    switch (value) {
      case 'deleteBackward':
        final replaceStart = start == end && start > 0
            ? characterBoundary.getLeadingTextBoundaryAt(start - 1) ?? start
            : start;
        _replaceFallbackText(text, replaceStart, end, '');
      case 'deleteForward':
        final replaceEnd = start == end && end < text.length
            ? characterBoundary.getTrailingTextBoundaryAt(end) ?? end
            : end;
        _replaceFallbackText(text, start, replaceEnd, '');
      case 'selectAll':
        controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: text.length,
        );
      case 'undo':
        _restoreFallbackValue(_fallbackUndo, _fallbackRedo);
      case 'redo':
        _restoreFallbackValue(_fallbackRedo, _fallbackUndo);
    }
  }

  void _insertFallbackTemplate(String text, int start, int end, String value) {
    var replaceStart = start;
    var selected = start < end ? text.substring(start, end) : '';
    if (value.contains('#@') && selected.isEmpty) {
      final atomStart = _fallbackAtomStart(text, start);
      selected = text.substring(atomStart, start);
      replaceStart = atomStart;
    }

    final output = StringBuffer();
    int? caret;
    var selectedFirstSlot = false;
    final tokens = RegExp(r'#[@?0]');
    var sourceOffset = 0;
    for (final match in tokens.allMatches(value)) {
      output.write(value.substring(sourceOffset, match.start));
      final token = match.group(0)!;
      final insertionOffset = output.length;
      if (token == '#@') {
        output.write(selected);
      } else if (token == '#0') {
        output.write(selected);
        if (selected.isNotEmpty) {
          selectedFirstSlot = true;
        } else {
          caret ??= insertionOffset;
        }
      } else if (selectedFirstSlot) {
        caret ??= insertionOffset;
      } else {
        caret ??= insertionOffset;
      }
      sourceOffset = match.end;
    }
    output.write(value.substring(sourceOffset));
    final replacement = output.toString();
    if (selectedFirstSlot && caret == null) caret = replacement.length;
    _replaceFallbackText(
      text,
      replaceStart,
      end,
      replacement,
      caretOffset: caret ?? replacement.length,
    );
  }

  int _fallbackAtomStart(String text, int caret) {
    if (caret <= 0) return caret;
    final prefix = text.substring(0, caret);
    if (prefix.endsWith(r'\right)')) {
      final open = prefix.lastIndexOf(r'\left(');
      if (open >= 0) return open;
    }

    // Include complete trailing brace groups and the command that owns them,
    // so #@ wraps atoms such as \frac{1}{2} and \sqrt{x} as one expression.
    var start = caret;
    var groups = 0;
    while (start > 0 && text[start - 1] == '}') {
      var depth = 0;
      var cursor = start - 1;
      for (; cursor >= 0; cursor--) {
        if (text[cursor] == '}') depth++;
        if (text[cursor] == '{' && --depth == 0) break;
      }
      if (cursor < 0) break;
      start = cursor;
      groups++;
      if (start > 0 && text[start - 1] == '}') continue;
      break;
    }
    if (groups > 0) {
      var commandEnd = start;
      while (start > 0 && RegExp(r'[A-Za-z]').hasMatch(text[start - 1])) {
        start--;
      }
      if (start > 0 && text[start - 1] == r'\') {
        start--;
      } else {
        start = commandEnd;
      }
      return start;
    }

    while (start > 0 && RegExp(r'[A-Za-z0-9_.]').hasMatch(text[start - 1])) {
      start--;
    }
    if (start > 0 && text[start - 1] == r'\') {
      start--;
    }
    return start;
  }

  int _lineStart(String text, int offset) {
    final newline = offset == 0 ? -1 : text.lastIndexOf('\n', offset - 1);
    return newline < 0 ? 0 : newline + 1;
  }

  int _verticalOffset(
    String text,
    int offset,
    int column, {
    required bool down,
  }) {
    final currentLineStart = _lineStart(text, offset);
    if (down) {
      final currentLineEnd = text.indexOf('\n', currentLineStart);
      if (currentLineEnd < 0) return offset;
      final nextLineStart = currentLineEnd + 1;
      final nextLineEnd = text.indexOf('\n', nextLineStart);
      final maxOffset = nextLineEnd < 0 ? text.length : nextLineEnd;
      return _offsetForColumn(text, nextLineStart, maxOffset, column);
    }

    if (currentLineStart == 0) return offset;
    final previousLineEnd = currentLineStart - 1;
    final previousLineStart = _lineStart(text, previousLineEnd);
    return _offsetForColumn(text, previousLineStart, previousLineEnd, column);
  }

  int _graphemeColumn(String text, int lineStart, int offset) {
    final boundary = CharacterBoundary(text);
    var position = lineStart;
    var column = 0;
    while (position < offset) {
      final next = boundary.getTrailingTextBoundaryAt(position);
      if (next == null || next <= position || next > offset) break;
      position = next;
      column++;
    }
    return column;
  }

  int _offsetForColumn(String text, int lineStart, int lineEnd, int column) {
    final boundary = CharacterBoundary(text);
    var position = lineStart;
    for (var i = 0; i < column && position < lineEnd; i++) {
      final next = boundary.getTrailingTextBoundaryAt(position);
      if (next == null || next <= position || next > lineEnd) break;
      position = next;
    }
    return position;
  }

  void _replaceFallbackText(
    String text,
    int start,
    int end,
    String replacement, {
    int? caretOffset,
  }) {
    final selectionOffset = start + (caretOffset ?? replacement.length);
    final updated = text.replaceRange(start, end, replacement);
    if (updated == text) {
      widget.controller.selection = TextSelection.collapsed(
        offset: selectionOffset,
      );
      return;
    }
    _fallbackUndo.add(widget.controller.value);
    _fallbackRedo.clear();
    _applyFallbackValue(
      TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: selectionOffset),
      ),
    );
  }

  void _restoreFallbackValue(
    List<TextEditingValue> source,
    List<TextEditingValue> destination,
  ) {
    if (source.isEmpty) return;
    destination.add(widget.controller.value);
    _applyFallbackValue(source.removeLast());
  }

  void _applyFallbackValue(TextEditingValue value) {
    _applyingFallbackEdit = true;
    try {
      widget.controller.value = value;
    } finally {
      _applyingFallbackEdit = false;
    }
    widget.onChanged();
  }

  Future<void> clipboard(
    String action, {
    bool Function()? isTargetActive,
    Future<String?> Function()? clipboardReader,
    Future<void> Function(String text)? clipboardWriter,
  }) async {
    if (_usesFallback) {
      final controller = widget.controller;
      final value = controller.value;
      final text = value.text;
      final selection = value.selection;
      final start = selection.isValid
          ? selection.start.clamp(0, text.length).toInt()
          : 0;
      final end = selection.isValid
          ? selection.end.clamp(0, text.length).toInt()
          : text.length;
      if (action == 'paste') {
        final clipboardText = clipboardReader != null
            ? await clipboardReader()
            : (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        if (mounted &&
            (isTargetActive?.call() ?? true) &&
            clipboardText != null &&
            identical(widget.controller, controller) &&
            controller.value == value) {
          _replaceFallbackText(
            text,
            selection.isValid ? start : end,
            end,
            clipboardText,
          );
        }
      } else if (action == 'copy' && selection.isValid && start != end) {
        final selectedText = text.substring(start, end);
        if (clipboardWriter != null) {
          await clipboardWriter(selectedText);
        } else {
          await Clipboard.setData(ClipboardData(text: selectedText));
        }
      } else if (action == 'cut' && selection.isValid && start != end) {
        final selectedValue = controller.value;
        final selectedText = text.substring(start, end);
        if (clipboardWriter != null) {
          await clipboardWriter(selectedText);
        } else {
          await Clipboard.setData(ClipboardData(text: selectedText));
        }
        if (mounted &&
            (isTargetActive?.call() ?? true) &&
            identical(widget.controller, controller) &&
            controller.value == selectedValue) {
          _replaceFallbackText(text, start, end, '');
        }
      }
      return;
    }
    final sourceController = widget.controller;
    final sourceRevision = _revision;
    final generation = _webGeneration;
    if (action == 'paste') {
      if (nativeSourceReadOnly) return;
      final capturedValue = await _captureNativeClipboard(
        'capturePaste',
        canRead: () => _failure == null,
      );
      if (!mounted ||
          generation != _webGeneration ||
          !(isTargetActive?.call() ?? true) ||
          capturedValue == null)
        return;
      final state = Map<String, dynamic>.from(jsonDecode(capturedValue) as Map);
      final revision = state['revision'];
      final sequence = state['sequence'];
      final latex = state['latex'];
      final selection = state['selection'];
      if (revision is! int ||
          revision != sourceRevision ||
          sequence is! int ||
          latex is! String ||
          selection is! String) {
        return;
      }
      final capture = (
        generation: generation,
        revision: revision,
        sequence: sequence,
      );
      final canceled = Completer<void>();
      bool canPaste() =>
          mounted &&
          !canceled.isCompleted &&
          _matchesNativePaste(capture) &&
          (isTargetActive?.call() ?? true);
      if (!canPaste()) return;
      _nativePasteCaptures[canceled] = capture;
      Future<void> readAndPaste() async {
        final clipboardText = clipboardReader != null
            ? await clipboardReader()
            : (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        if (!canPaste() || clipboardText == null) return;
        await _enqueueClipboardMutation(generation, () async {
          if (!_ready || _failure != null || !canPaste()) return;
          _nativePasteCaptures.remove(canceled);
          _acceptResult(
            await _evaluateQueued(
              method: 'pasteIfUnchanged',
              args: [revision, sequence, latex, selection, clipboardText],
            ),
            generation,
          );
        });
      }

      try {
        await Future.any([readAndPaste(), canceled.future]);
      } finally {
        _nativePasteCaptures.remove(canceled);
      }
      return;
    }
    final capturedSelection = await _captureNativeClipboard('cutSelection');
    if (!mounted || generation != _webGeneration || capturedSelection == null)
      return;
    final selection = Map<String, dynamic>.from(
      jsonDecode(capturedSelection) as Map,
    );
    final latex = selection['latex'];
    final selectionToken = selection['selection'];
    if (latex is! String || latex.isEmpty) return;
    Future<void> writeSelection() async {
      if (clipboardWriter != null) {
        await clipboardWriter(latex);
      } else {
        await Clipboard.setData(ClipboardData(text: latex));
      }
    }

    if (action != 'cut' || selectionToken is! String || nativeSourceReadOnly) {
      await writeSelection();
      return;
    }

    final canceled = Completer<void>();
    bool canCut() =>
        mounted &&
        !canceled.isCompleted &&
        !nativeSourceReadOnly &&
        generation == _webGeneration &&
        _revision == sourceRevision &&
        identical(widget.controller, sourceController) &&
        (isTargetActive?.call() ?? true);
    if (!canCut()) {
      await writeSelection();
      return;
    }
    _nativeCutCaptures[canceled] = (
      generation: generation,
      revision: sourceRevision,
      selection: selectionToken,
      latex: latex,
    );
    if (_pausedCutSelection case (token: final token, capture: final paused)
        when inputPausedForOpen &&
            _openPauseToken == token &&
            paused.generation == generation &&
            paused.revision == sourceRevision) {
      _invalidateStaleNativeCuts(paused);
    }
    Future<void> writeAndCut() async {
      await writeSelection();
      if (!canCut()) return;
      await _enqueueClipboardMutation(generation, () async {
        if (!_ready || !canCut()) return;
        _nativeCutCaptures.remove(canceled);
        _acceptResult(
          await _evaluateQueued(
            method: 'deleteSelection',
            args: [selectionToken, latex],
          ),
          generation,
        );
      });
    }

    try {
      await Future.any([writeAndCut(), canceled.future]);
    } finally {
      _nativeCutCaptures.remove(canceled);
    }
  }

  Future<String?> _captureNativeClipboard(
    String method, {
    bool Function()? canRead,
  }) async {
    final generation = _webGeneration;
    Future<String?>? response;
    await _enqueue(() async {
      if (!_ready || canRead?.call() == false) return;
      // Dispatch after earlier mutations, but let Open inspect the draft while
      // the read-only capture reply and its pending command are still live.
      response = _web!(method, const []).then<String?>(
        (value) => value is String ? value : null,
        onError: (Object _, StackTrace _) {
          _reportNativeBridgeFailure(generation);
          return null;
        },
      );
    });
    final reply = response;
    return reply == null ? null : await reply;
  }

  bool _matchesNativePaste(
    ({int generation, int revision, int sequence}) capture,
  ) =>
      !nativeSourceReadOnly &&
      capture.generation == _webGeneration &&
      capture.revision == _revision &&
      capture.sequence >= _sequence;

  void _invalidateStaleNativeClipboardCaptures() {
    for (final MapEntry(key: canceled, value: capture)
        in _nativePasteCaptures.entries) {
      if (!canceled.isCompleted && !_matchesNativePaste(capture))
        canceled.complete();
    }
    _invalidateStaleNativeCuts();
  }

  void _invalidateStaleNativeCuts([_NativeCutCapture? selection]) {
    for (final MapEntry(key: canceled, value: capture)
        in _nativeCutCaptures.entries) {
      final staleSource =
          capture.generation != _webGeneration || capture.revision != _revision;
      final staleSelection = selection != null && capture != selection;
      if (!canceled.isCompleted &&
          (nativeSourceReadOnly || staleSource || staleSelection))
        canceled.complete();
    }
  }

  Future<void> _enqueueClipboardMutation(
    int generation,
    Future<void> Function() mutation,
  ) async {
    while (mounted && generation == _webGeneration) {
      if (_openInputResumed case final resumed?) {
        await resumed.future;
        continue;
      }
      var pausedBeforeDispatch = false;
      await _enqueue(() async {
        if (inputPausedForOpen) {
          pausedBeforeDispatch = true;
          return;
        }
        await mutation();
      });
      if (!pausedBeforeDispatch) return;
    }
  }

  Future<void> flush() async {
    await flushSnapshot();
  }

  /// Whether the current source includes the latest editor snapshot.
  Future<bool> flushSnapshot({
    bool reportFailure = true,
    bool Function()? canReadForOpen,
  }) async =>
      (await _readSnapshot(
        'snapshot',
        reportFailure: reportFailure,
        canReadForOpen: canReadForOpen,
      )) ==
      true;

  /// Blurs the native editor and reads its final snapshot.
  Future<bool> blurAndFlush() async =>
      (await _readSnapshot('blur', reportFailure: true)) == true;

  /// Open handles this blur and its read result in the same validation.
  Future<bool> blurAndFlushForOpen(bool Function() isLive) async =>
      (await _readSnapshot(
        'blur',
        args: [true],
        reportFailure: false,
        canReadForOpen: isLive,
      )) ==
      true;

  /// Suspends native input before taking a snapshot for a drawing switch.
  /// Returns null for an unread snapshot and false if native input is pending.
  Future<bool?> pauseInputForOpen(Object owner) async {
    if (_openInputPauses.add(owner) && _openInputPauses.length == 1) {
      _cancelOpenResumeRetry();
      _openPauseToken++;
      _openPauseConfirmed = false;
      _openInputResumed ??= Completer<void>();
      widget.onReadyChanged?.call();
    }
    final generation = _webGeneration;
    final token = _openPauseToken;
    bool isCurrent() =>
        mounted &&
        generation == _webGeneration &&
        token == _openPauseToken &&
        _openInputPauses.contains(owner);
    var retriedDeferredPause = false;
    while (isCurrent()) {
      final sourceRevision = _revision;
      var delay = 0;
      var supersededDeferredPause = false;
      final flushed = await _readSnapshot(
        'pauseInput',
        args: [_openPauseToken, true],
        reportFailure: false,
        onFormattingDelay: (milliseconds) => delay = milliseconds,
        canReadForOpen: isCurrent,
        onPausedSnapshot: () {
          if (isCurrent()) _openPauseConfirmed = true;
        },
        onSupersededDeferredPause: () => supersededDeferredPause = true,
      );
      if (!isCurrent()) return null;
      if (flushed == null && _ready && !_openPauseConfirmed) {
        try {
          // The lock can succeed even when reading the snapshot fails.
          final paused = await _web!('hasOpenPause', [
            token,
          ]).timeout(_openBridgeTimeout);
          if (paused == true && isCurrent()) _openPauseConfirmed = true;
        } catch (_) {
          // Preserve the uncertain pause if the bridge cannot confirm it.
        }
      }
      if (!isCurrent()) return null;
      if (supersededDeferredPause &&
          _openPauseConfirmed &&
          !retriedDeferredPause) {
        retriedDeferredPause = true;
        continue;
      }
      if (delay <= 0) {
        if (flushed != null) {
          _pausedPendingDraft =
              !flushed && _openPauseConfirmed && sourceRevision == _revision
              ? (identity: (generation, sourceRevision, token), settled: false)
              : null;
          return flushed;
        }
        if (_hasCurrentPausedPendingDraft) {
          // A failed retry does not erase a draft read under this same lock.
          if (_pausedPendingDraft!.settled) return true;
          if (hasPendingNativeInput) return false;
        }
        return null;
      }
      _pausedPendingDraft = null;
      final settled = Completer<void>();
      final timer = Timer(Duration(milliseconds: delay), settled.complete);
      await Future.any([settled.future, _openInputResumed!.future]);
      timer.cancel();
    }
    return null;
  }

  void resumeInputAfterOpen(Object owner) {
    if (_openInputPauses.remove(owner) && _openInputPauses.isEmpty) {
      _resumeOpenInput();
    }
  }

  void _resumeOpenInput() {
    _cancelOpenResumeRetry();
    if (!mounted ||
        _sourceImportUnconfirmed ||
        !inputPausedForOpen ||
        _openInputPauses.isNotEmpty)
      return;
    final token = _openPauseToken;
    if (_resumingOpenToken == token) return;
    _resumingOpenToken = token;
    unawaited(_resumeNativeInput(_webGeneration, token));
  }

  Future<void> _resumeNativeInput(int generation, int token) async {
    bool isCurrent() =>
        mounted &&
        generation == _webGeneration &&
        token == _openPauseToken &&
        _openInputPauses.isEmpty &&
        !_sourceImportUnconfirmed &&
        inputPausedForOpen;

    try {
      for (var attempt = 0; attempt < 2 && isCurrent(); attempt++) {
        try {
          if (_ready && !_usesFallback) {
            // Do not put resume behind a snapshot whose response has stalled.
            // The native token prevents releasing a more recent pause.
            final resumed = await _web!('resumeInput', [
              token,
            ]).timeout(_openBridgeTimeout);
            if (resumed != true) continue;
          }
        } catch (_) {
          // Keep waiting clipboard work suspended if the resume call failed.
          continue;
        }
        if (isCurrent()) {
          _notifyOpenInputResumed();
          widget.onReadyChanged?.call();
        }
        return;
      }
      if (isCurrent()) {
        _openResumeRetry ??= Timer(
          const Duration(milliseconds: 200),
          _resumeOpenInput,
        );
      }
    } finally {
      if (_resumingOpenToken == token) _resumingOpenToken = null;
    }
  }

  void _cancelOpenResumeRetry() {
    _openResumeRetry?.cancel();
    _openResumeRetry = null;
  }

  void _notifyOpenInputResumed() {
    _cancelOpenResumeRetry();
    _openPauseConfirmed = false;
    _pausedCutSelection = null;
    _pausedPendingDraft = null;
    _openInputResumed?.complete();
    _openInputResumed = null;
  }

  Future<bool?> _readSnapshot(
    String method, {
    List<Object> args = const [],
    required bool reportFailure,
    ValueChanged<int>? onFormattingDelay,
    bool Function()? canReadForOpen,
    VoidCallback? onPausedSnapshot,
    VoidCallback? onSupersededDeferredPause,
  }) async {
    if (_usesFallback) return true;
    final generation = _webGeneration;
    bool? synced;
    Future<void> read() async {
      if (!_ready) return;
      final request = ++_nativeSnapshotRequest;
      final value = await (canReadForOpen == null
          ? _evaluateQueued(method: method, args: args)
          : _web!(method, args).timeout(_openSnapshotTimeout));
      final snapshot = value is String ? jsonDecode(value) : value;
      if (!mounted ||
          generation != _webGeneration ||
          snapshot is! Map ||
          canReadForOpen?.call() == false) {
        return;
      }
      final pauseDeferred =
          onPausedSnapshot != null && snapshot['openPaused'] == false;
      if (snapshot['revision'] != _revision) {
        // MathLive remains inert until its first source import. A valid
        // snapshot of that state proves there is no native draft to recover.
        if (!_sourceReady &&
            snapshot['revision'] == -1 &&
            snapshot['edited'] == false &&
            snapshot['pendingInput'] == false) {
          if (!pauseDeferred) onPausedSnapshot?.call();
          synced = true;
        }
        return;
      }
      if (!pauseDeferred) onPausedSnapshot?.call();
      if (snapshot['cutSelection'] case final Map cut
          when onPausedSnapshot != null && !pauseDeferred) {
        final selection = cut['selection'];
        final latex = cut['latex'];
        if (selection is String && latex is String) {
          final capture = (
            generation: generation,
            revision: _revision,
            selection: selection,
            latex: latex,
          );
          _pausedCutSelection = (token: _openPauseToken, capture: capture);
          _invalidateStaleNativeCuts(capture);
        }
      }
      _markNativeSourceReady(generation, _revision);
      final pendingInput = _snapshotHasPendingInput(snapshot);
      // A failed read says nothing about a previously reported native edit.
      // Also keep a superseded read from clearing a newer pending snapshot.
      if (snapshot['inputVersion'] is! int &&
          request > _acceptedNativeSnapshotRequest &&
          canReadForOpen?.call() != false) {
        _acceptedNativeSnapshotRequest = request;
        _pendingNativeInputDraft = pendingInput
            ? (generation, _revision)
            : null;
      }
      acceptSnapshot(Map<String, dynamic>.from(snapshot));
      if (snapshot['formattingDelay'] case final int delay) {
        onFormattingDelay?.call(delay);
      }
      if (pauseDeferred && !hasPendingNativeInput) {
        final latest = _nativeInputVersion;
        final version = snapshot['inputVersion'];
        if (latest != null &&
            latest.draft == (generation, _revision) &&
            version is int &&
            version < latest.version) {
          onSupersededDeferredPause?.call();
        }
      } else {
        synced = !hasPendingNativeInput;
      }
    }

    if (canReadForOpen == null) {
      await _enqueue(read, reportFailure: reportFailure);
    } else {
      // Take the snapshot after already queued writes, but don't hold that
      // queue while waiting for a read that may outlive this Open request.
      try {
        if (!await _waitForQueuedOperationsForOpen(generation)) return null;
        if (canReadForOpen()) await read();
      } catch (_) {
        return null;
      }
    }
    return synced;
  }

  /// Focus the input without changing the user's selected input mode.
  Future<void> focusInput({required bool Function() isCurrent}) async {
    if (widget.mathematical) {
      await _activateInput(isCurrent: isCurrent);
    } else {
      _sourceFocus.requestFocus();
    }
  }

  bool get _deferFocusUntilReady =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.linux;

  bool _reparenting = false;

  @override
  void deactivate() {
    _reparenting = true;
    super.deactivate();
  }

  // Keep the existing editor API without treating a GlobalKey reparent
  // during rotation as a user request to open this editor.
  @override
  Future<void> activate() async {
    super.activate();
    if (_reparenting) {
      _reparenting = false;
      return;
    }
    await activateInput();
  }

  Future<void> activateInput() async {
    await _activateInput();
  }

  Future<void> _activateInput({bool Function()? isCurrent}) async {
    final generation = _webGeneration;
    final activation = ++_activationGeneration;
    _editorDismissed = false;
    widget.onActivationStarted?.call();
    _resumeOpenInput();
    _focusOnReady = null;
    _sourceFocus.unfocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (!mounted ||
        generation != _webGeneration ||
        activation != _activationGeneration ||
        isCurrent?.call() == false)
      return;
    widget.onActivate();
    Future<void> focus() => _enqueue(() async {
      if (_ready &&
          activation == _activationGeneration &&
          isCurrent?.call() != false) {
        await _evaluateQueued(method: 'activate');
      }
    });
    // An embedded document may finish attaching after this request.
    if (_deferFocusUntilReady && !_ready && !_usesFallback) {
      _focusOnReady = () {
        if (mounted &&
            generation == _webGeneration &&
            activation == _activationGeneration &&
            widget.mathematical &&
            !inputPausedForOpen &&
            ModalRoute.isCurrentOf(context) != false) {
          unawaited(focus());
        }
      };
      return;
    }
    await focus();
  }

  void invalidatePendingActivation() {
    // A native activation can still be queued when the custom keyboard closes.
    _activationGeneration++;
    _editorDismissed = true;
  }

  Future<void> dismiss({bool Function()? isCurrent}) {
    final activation = _activationGeneration;
    return _enqueue(() async {
      if (isCurrent?.call() == false) return;
      if (_deferFocusUntilReady && activation == _activationGeneration) {
        _activationGeneration++;
        _focusOnReady = null;
      }
      if (_ready) {
        await _evaluateQueued(method: 'blur');
      }
    });
  }

  Future<void> _toggle() async {
    // Open can retire a row's bridge reply before the row is unmounted.
    final generation = _webGeneration;
    bool isCurrentEditor() => mounted && generation == _webGeneration;
    final next = !widget.mathematical;
    if (next) {
      await flush();
      if (!isCurrentEditor()) return;
      widget.onModeChanged(true);
      await activateInput();
      return;
    }
    final blur = blurAndFlush();
    final throughBlur = _lastQueuedOperation;
    final blurred = await blur;
    if (!isCurrentEditor()) return;
    // A keypad command queued while waiting for the snapshot can refocus
    // MathLive. Put a final blur behind it before hiding this editor.
    if (_lastQueuedOperation != throughBlur) unawaited(dismiss());
    widget.onModeChanged(false);
    if (blurred) widget.onNativeBlur?.call();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isCurrentEditor() && !widget.mathematical)
        _sourceFocus.requestFocus();
    });
  }

  /// Rejects pending native messages before the workspace replaces this row.
  void invalidateNativeBridge() {
    _webGeneration++;
    _loadTimer?.cancel();
    _initializing = false;
    _invalidateStaleNativeClipboardCaptures();
    _retireQueuedNativeReply();
    _openInputPauses.clear();
    _notifyOpenInputResumed();
  }

  Future<void> switchToSourceMode() async {
    if (!widget.mathematical) return;
    await _toggle();
  }

  @override
  void dispose() {
    _webGeneration++;
    _loadTimer?.cancel();
    _initializing = false;
    _invalidateStaleNativeClipboardCaptures();
    _retireQueuedNativeReply();
    _notifyOpenInputResumed();
    widget.controller.removeListener(_sourceChanged);
    LinuxWebKitRuntime.instance.removeListener(_onLinuxRuntimeChanged);
    _sourceFocus.dispose();
    super.dispose();
  }

  void _receiveMessage(Map<String, dynamic> message, int generation) {
    if (!mounted || generation != _webGeneration) return;
    acceptSnapshot(message);
    if (message['type'] == 'ready') {
      unawaited(_markReady(generation));
    }
    if (message['revision'] == _revision &&
        message['type'] == 'native-input-settled' &&
        !hasPendingNativeInput) {
      if (_openInputPauses.isNotEmpty &&
          message['openPaused'] == true &&
          message['openPauseToken'] == _openPauseToken) {
        _openPauseConfirmed = true;
        final known = _nativeInputVersion;
        if (known != null &&
            known.draft == (generation, _revision) &&
            known.version == message['inputVersion']) {
          _pausedPendingDraft = (
            identity: (generation, _revision, _openPauseToken),
            settled: true,
          );
        }
      }
      if (_hasCurrentPausedPendingDraft) {
        _pausedPendingDraft = (
          identity: _pausedPendingDraft!.identity,
          settled: true,
        );
      }
      widget.onNativeInputSettled?.call();
    }
    if (message['revision'] == _revision &&
        (message['type'] == 'focus' || message['type'] == 'tap') &&
        widget.mathematical &&
        !_editorDismissed &&
        !inputPausedForOpen) {
      widget.onActivate();
    }
    final sequence = message['sequence'];
    if (message['revision'] == _revision &&
        message['type'] == 'blur' &&
        !inputPausedForOpen &&
        (sequence is! int || sequence >= _sequence)) {
      widget.onNativeBlur?.call();
    }
    if (message['revision'] == _revision && message['type'] == 'submit')
      widget.onSubmitted();
  }

  ScrollBehavior _previewScrollBehavior(BuildContext context) =>
      ScrollConfiguration.of(context).copyWith(
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
        },
      );

  Widget _failedPreview(BuildContext context, ColorScheme cs) {
    final source = widget.controller.text;
    final message = _label(_failure!);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: ScrollConfiguration(
              behavior: _previewScrollBehavior(context),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Text(
                  source.isEmpty
                      ? widget.label
                      : source.replaceAll(
                          RegExp(r'\r\n|[\r\n\u2028\u2029]'),
                          ' ↵ ',
                        ),
                  maxLines: 1,
                  style: TextStyle(fontSize: 16, color: cs.onSurface),
                ),
              ),
            ),
          ),
          Flexible(
            child:
                widget.errorBuilder?.call(context, message) ??
                Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.error),
                ),
          ),
          TextButton(
            onPressed: retryNativeEditor,
            style: TextButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              _label('重试公式编辑器'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _editorHost(int generation) {
    final cachePlatformHost =
        !kIsWeb && defaultTargetPlatform != TargetPlatform.linux;
    if (cachePlatformHost &&
        _cachedPlatformEditorGeneration == generation &&
        _cachedPlatformEditor != null) {
      return _cachedPlatformEditor!;
    }
    final host = buildMathEditor(
      obscured: !ready || _hasUnsupportedSyntax,
      blockNetworkLoads: _blockNetworkLoads,
      editorAssetPath: widget.editorConfig.resolvedEditorAssetPath,
      onAttached: () {
        if (mounted &&
            generation == _webGeneration &&
            _failure == null &&
            !_sourceReady) {
          _startLoadTimer();
        }
      },
      onCreated: (run) {
        if (!mounted || generation != _webGeneration || _failure != null)
          return false;
        // Reloading just the iframe retires its JS document, including its
        // undo and selection. Give it a new generation after this one ends.
        if (kIsWeb && _web != null) {
          setState(_resetEditor);
          return false;
        }
        _web = run;
        return true;
      },
      onError: () => _recoverFromLoadFailure(generation),
      onPointerDown: () {
        if (!mounted || generation != _webGeneration) return;
        _editorDismissed = false;
        widget.onActivationStarted?.call();
      },
      onMessage: (message) => _receiveMessage(message, generation),
    );
    if (cachePlatformHost) {
      _cachedPlatformEditor = host;
      _cachedPlatformEditorGeneration = generation;
    }
    return host;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final mathematicalMode = widget.mathematical;
    final usesFallback = _usesFallback;
    final generation = _webGeneration;
    final toggle = !widget.allowModeSwitch || !widget.showModeSwitch
        ? const SizedBox.shrink()
        : IconButton(
            icon: Icon(
              mathematicalMode ? Icons.keyboard : Icons.calculate_outlined,
              size: 20,
            ),
            tooltip: _label(
              usesFallback
                  ? mathematicalMode
                        ? '切换到 LaTeX 源码输入'
                        : '切换到数学键盘（内置公式预览）'
                  : mathematicalMode
                  ? '切换到系统键盘 / LaTeX 源码'
                  : '切换到数学键盘',
            ),
            onPressed: _toggle,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Offstage preserves structured selection and undo history in MathLive.
        Offstage(
          offstage: !mathematicalMode,
          child: Container(
            height: _formulaRowHeight,
            decoration: BoxDecoration(
              color: widget.fillColor ?? cs.surfaceContainerLow,
              border: Border.all(color: cs.outline),
              borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: _formulaInputHeight,
                    child:
                        !widget.showWebView ||
                            !_nativeEditorAvailable ||
                            !_networkPolicyReady ||
                            _failure != null
                        ? GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: activateInput,
                            child: _failure == null
                                ? LayoutBuilder(
                                    builder: (context, constraints) =>
                                        ScrollConfiguration(
                                          behavior: _previewScrollBehavior(
                                            context,
                                          ),
                                          child: SingleChildScrollView(
                                            scrollDirection: Axis.horizontal,
                                            child: ConstrainedBox(
                                              constraints: BoxConstraints(
                                                minWidth: constraints.maxWidth,
                                              ),
                                              child: Align(
                                                alignment: Alignment.centerLeft,
                                                child: Padding(
                                                  padding: const EdgeInsets.all(
                                                    8,
                                                  ),
                                                  child: Math.tex(
                                                    widget
                                                            .controller
                                                            .text
                                                            .isEmpty
                                                        ? r'\square'
                                                        : widget
                                                              .controller
                                                              .text,
                                                    textStyle: TextStyle(
                                                      fontSize: 18,
                                                      color: cs.onSurface,
                                                    ),
                                                    onErrorFallback: (_) =>
                                                        Text(widget.label),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                  )
                                : _failedPreview(context, cs),
                          )
                        : Stack(
                            children: [
                              KeyedSubtree(
                                key: ValueKey(generation),
                                child: _editorHost(generation),
                              ),
                              if (_sourceImportUnconfirmed)
                                const Positioned.fill(child: AbsorbPointer()),
                              if (!ready)
                                Center(
                                  child: _failure == null
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : Padding(
                                          padding: const EdgeInsets.all(4),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              widget.errorBuilder?.call(
                                                    context,
                                                    _label(_failure!),
                                                  ) ??
                                                  Text(
                                                    _label(_failure!),
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: cs.error,
                                                    ),
                                                  ),
                                              TextButton(
                                                onPressed: retryNativeEditor,
                                                style: TextButton.styleFrom(
                                                  minimumSize: Size.zero,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                      ),
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
                                                ),
                                                child: Text(
                                                  _label('重试公式编辑器'),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                ),
                              if (_hasUnsupportedSyntax)
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: Container(
                                      alignment: Alignment.centerLeft,
                                      color: cs.surfaceContainerLow,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 4,
                                      ),
                                      child:
                                          widget.errorBuilder?.call(
                                            context,
                                            _label('暂不支持此语法，请切换源码'),
                                          ) ??
                                          Text(
                                            _label('暂不支持此语法，请切换源码'),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: cs.error,
                                            ),
                                          ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                  ),
                ),
                toggle,
              ],
            ),
          ),
        ),
        Offstage(
          offstage: mathematicalMode,
          child: TextField(
            controller: widget.controller,
            focusNode: _sourceFocus,
            decoration: InputDecoration(
              hintText: widget.label,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 6,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
              ),
              filled: true,
              fillColor: widget.fillColor,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.onRevert != null)
                    IconButton(
                      tooltip: _label('撤销修改'),
                      icon: const Icon(Icons.undo, size: 16),
                      onPressed: widget.onRevert,
                    ),
                  toggle,
                ],
              ),
            ),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
              color: cs.onSurface,
            ),
            onChanged: (_) {
              widget.onSourceEdited?.call();
              widget.onChanged();
            },
            onSubmitted: (_) => widget.onSubmitted(),
          ),
        ),
      ],
    );
  }
}
