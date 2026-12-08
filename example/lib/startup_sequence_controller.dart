import 'package:flutter/foundation.dart';
import 'package:visual_math/visual_math.dart';

enum StartupSequencePhase { idle, preferences, audit, ready, blocked }

@immutable
class StartupSequenceState {
  const StartupSequenceState({
    required this.phase,
    this.audit,
    this.error,
    this.completedDocuments = 0,
    this.totalDocuments = 0,
  });

  final StartupSequencePhase phase;
  final MathDrawingStoreAudit? audit;
  final Object? error;
  final int completedDocuments;
  final int totalDocuments;

  bool get canEnterShell => phase == StartupSequencePhase.ready;
  bool get isRunning =>
      phase == StartupSequencePhase.preferences ||
      phase == StartupSequencePhase.audit;
}

class StartupSequenceController extends ChangeNotifier {
  StartupSequenceController({
    required Future<void> Function() loadPreferences,
    required Future<MathDrawingStoreAudit> Function(
      void Function(MathDrawingStoreAuditProgress progress) onProgress,
    )
    audit,
  }) : _loadPreferences = loadPreferences,
       _audit = audit;

  final Future<void> Function() _loadPreferences;
  final Future<MathDrawingStoreAudit> Function(
    void Function(MathDrawingStoreAuditProgress progress) onProgress,
  )
  _audit;
  StartupSequenceState _state = const StartupSequenceState(
    phase: StartupSequencePhase.idle,
  );
  StartupSequenceState get state => _state;
  bool _running = false;
  bool _disposed = false;

  Future<void> run() async {
    if (_running || _disposed) return;
    _running = true;
    _state = const StartupSequenceState(
      phase: StartupSequencePhase.preferences,
    );
    notifyListeners();
    try {
      await _loadPreferences();
      if (_disposed) return;
      _state = const StartupSequenceState(phase: StartupSequencePhase.audit);
      notifyListeners();
      final result = await _audit((progress) {
        if (_disposed ||
            !_running ||
            _state.phase != StartupSequencePhase.audit)
          return;
        _state = StartupSequenceState(
          phase: StartupSequencePhase.audit,
          completedDocuments: progress.completedDocuments,
          totalDocuments: progress.totalDocuments,
        );
        notifyListeners();
      });
      if (_disposed) return;
      _state = StartupSequenceState(
        phase: result.canContinue
            ? StartupSequencePhase.ready
            : StartupSequencePhase.blocked,
        audit: result,
      );
    } on Object catch (error) {
      if (!_disposed) {
        _state = StartupSequenceState(
          phase: StartupSequencePhase.blocked,
          error: error,
        );
      }
    } finally {
      _running = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _running = false;
    super.dispose();
  }
}
