import 'dart:io';

String? readOsRelease() {
  try {
    return File('/etc/os-release').readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

bool hasPackageManager(String name) {
  if (!const {'apt', 'dnf', 'pacman'}.contains(name)) return false;
  return [
    '/usr/bin/$name',
    '/bin/$name',
    '/usr/local/bin/$name',
  ].any((path) => File(path).existsSync());
}

// Our AppImage deliberately reuses the host WebKitGTK installation.
bool isPackagedBuild([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  return env.containsKey('FLATPAK_ID') ||
      env.containsKey('SNAP') ||
      (environment == null && File('/.flatpak-info').existsSync());
}
