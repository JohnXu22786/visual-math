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

bool isPackagedBuild() =>
    Platform.environment.containsKey('FLATPAK_ID') ||
    Platform.environment.containsKey('APPIMAGE') ||
    Platform.environment.containsKey('SNAP');
