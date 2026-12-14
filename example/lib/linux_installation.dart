import 'linux_installation_host_stub.dart'
    if (dart.library.io) 'linux_installation_host_io.dart'
    as host;

enum LinuxDistribution { debian, ubuntu, fedora, arch, unknown }

class LinuxInstallGuide {
  const LinuxInstallGuide({required this.distribution, this.command});

  final LinuxDistribution distribution;
  final String? command;

  String get name => switch (distribution) {
    LinuxDistribution.debian => 'Debian',
    LinuxDistribution.ubuntu => 'Ubuntu',
    LinuxDistribution.fedora => 'Fedora',
    LinuxDistribution.arch => 'Arch Linux',
    LinuxDistribution.unknown => 'Unknown Linux distribution',
  };

  String nameFor(bool isEnglish) => distribution == LinuxDistribution.unknown
      ? (isEnglish ? 'Unknown Linux distribution' : '未知的 Linux 发行版')
      : name;

  static LinuxInstallGuide fromOsRelease(
    String? contents, {
    required bool hasApt,
    required bool hasDnf,
    required bool hasPacman,
    bool isPackaged = false,
  }) {
    final id = _readId(contents);
    final distribution = switch (id) {
      'debian' => LinuxDistribution.debian,
      'ubuntu' => LinuxDistribution.ubuntu,
      'fedora' => LinuxDistribution.fedora,
      'arch' => LinuxDistribution.arch,
      _ => LinuxDistribution.unknown,
    };
    final command = isPackaged
        ? null
        : switch (distribution) {
            LinuxDistribution.debian when hasApt =>
              'sudo apt install libwebkit2gtk-4.1-0',
            LinuxDistribution.ubuntu when hasApt =>
              'sudo apt install libwebkit2gtk-4.1-0',
            LinuxDistribution.fedora when hasDnf =>
              'sudo dnf install webkit2gtk4.1',
            LinuxDistribution.arch when hasPacman =>
              'sudo pacman -S webkit2gtk-4.1',
            _ => null,
          };
    return LinuxInstallGuide(distribution: distribution, command: command);
  }

  static String _readId(String? contents) {
    if (contents == null) return '';
    for (final line in contents.split(RegExp(r'\r?\n'))) {
      if (!line.startsWith('ID=')) continue;
      var value = line.substring(3).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      return RegExp(r'^[a-z0-9._-]+$').hasMatch(value) ? value : '';
    }
    return '';
  }
}

LinuxInstallGuide detectLinuxInstallGuide() => LinuxInstallGuide.fromOsRelease(
  host.readOsRelease(),
  hasApt: host.hasPackageManager('apt'),
  hasDnf: host.hasPackageManager('dnf'),
  hasPacman: host.hasPackageManager('pacman'),
  isPackaged: host.isPackagedBuild(),
);
