import 'package:flutter/foundation.dart';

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

class LinuxWebKitRuntime extends ChangeNotifier {
  static final LinuxWebKitRuntime instance = LinuxWebKitRuntime._();
  LinuxWebKitRuntime._();

  LinuxWebKitPreference get preference => LinuxWebKitPreference.automatic;
  LinuxWebKitStatus get status => LinuxWebKitStatus.unsupportedPlatform;
  bool get preferenceLoaded => true;
  bool get capabilityAvailable => false;
  bool get canUseEmbedded => false;
  Future<void> setPreference(LinuxWebKitPreference _) async {}
  void refresh() {}
  void reportRuntimeFailure() {}
}

bool? debugLinuxWebKit;
