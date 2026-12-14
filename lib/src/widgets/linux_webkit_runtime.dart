import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum LinuxWebKitPreference { automatic, basic }

enum LinuxWebKitStatus {
  ready,
  hostUnavailable,
  missingLibrary,
  incompatibleAbi,
  libsoupConflict,
  dependencyFailure,
  runtimeFailure,
  unsupportedPlatform,
}

/// Shared probe, preference and runtime-failure state for Linux WebKit users.
/// UI can listen to this notifier to show current status and offer a mode
/// switch without duplicating the native availability checks.
class LinuxWebKitRuntime extends ChangeNotifier {
  LinuxWebKitRuntime._() {
    _status = _probe();
    _loadPreference();
  }

  static const _preferenceKey = 'linux.webview.preference';
  static final LinuxWebKitRuntime instance = LinuxWebKitRuntime._();

  LinuxWebKitPreference _preference = LinuxWebKitPreference.automatic;
  late LinuxWebKitStatus _status;
  LinuxWebKitStatus? _failure;
  bool _preferenceWasSet = false;
  bool _preferenceLoaded = false;

  LinuxWebKitPreference get preference => _preference;
  LinuxWebKitStatus get status => _failure ?? _status;
  bool get preferenceLoaded => _preferenceLoaded;
  bool get capabilityAvailable =>
      status == LinuxWebKitStatus.ready &&
      (!_preferenceLoaded || _preference == LinuxWebKitPreference.automatic);
  bool get canUseEmbedded =>
      _preferenceLoaded &&
      _preference == LinuxWebKitPreference.automatic &&
      status == LinuxWebKitStatus.ready;

  Future<void> _loadPreference() async {
    try {
      final value = (await SharedPreferences.getInstance()).getString(
        _preferenceKey,
      );
      final next = value == LinuxWebKitPreference.basic.name
          ? LinuxWebKitPreference.basic
          : LinuxWebKitPreference.automatic;
      if (!_preferenceWasSet && _preference != next) {
        _preference = next;
      }
    } catch (_) {
      // A preference backend failure should leave automatic detection usable.
    } finally {
      _preferenceLoaded = true;
      notifyListeners();
    }
  }

  Future<void> setPreference(LinuxWebKitPreference value) async {
    _preferenceWasSet = true;
    final changed = _preference != value || !_preferenceLoaded;
    _preference = value;
    _preferenceLoaded = true;
    if (changed) notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString(
        _preferenceKey,
        value.name,
      );
    } catch (_) {
      // Keep the in-memory selection for this run even if persistence fails.
    }
  }

  /// Recheck after an install, environment change or user-requested refresh.
  void refresh() {
    _status = _probe(refresh: true);
    _failure = null;
    notifyListeners();
  }

  /// A native web process can fail after the library probe succeeded. Stop
  /// trying to create WebKit views until an explicit refresh/restart.
  void reportRuntimeFailure() {
    if (_failure == LinuxWebKitStatus.runtimeFailure) return;
    _failure = LinuxWebKitStatus.runtimeFailure;
    notifyListeners();
  }

  LinuxWebKitStatus _probe({bool refresh = false}) {
    final debug = debugLinuxWebKit;
    if (debug != null) {
      return debug ? LinuxWebKitStatus.ready : LinuxWebKitStatus.missingLibrary;
    }
    if (!Platform.isLinux) return LinuxWebKitStatus.unsupportedPlatform;
    try {
      final code = DynamicLibrary.process()
          .lookupFunction<Int32 Function(), int Function()>(
            refresh
                ? 'visual_math_webkit_refresh'
                : 'visual_math_webkit_status',
          )();
      return switch (code) {
        0 => LinuxWebKitStatus.ready,
        1 => LinuxWebKitStatus.hostUnavailable,
        2 => LinuxWebKitStatus.missingLibrary,
        3 => LinuxWebKitStatus.incompatibleAbi,
        4 => LinuxWebKitStatus.libsoupConflict,
        _ => LinuxWebKitStatus.dependencyFailure,
      };
    } on ArgumentError {
      // The optional plugin is absent or did not register against this host.
      return LinuxWebKitStatus.hostUnavailable;
    }
  }
}

/// Test override retained for callers that exercise Linux widget behavior.
bool? debugLinuxWebKit;
