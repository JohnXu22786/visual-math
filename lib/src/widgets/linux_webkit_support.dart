import 'linux_webkit_runtime.dart';

export 'linux_webkit_runtime.dart' show debugLinuxWebKit;

bool get hasLinuxWebKit => LinuxWebKitRuntime.instance.canUseEmbedded;
bool get linuxWebKitCapabilityAvailable =>
    LinuxWebKitRuntime.instance.capabilityAvailable;
