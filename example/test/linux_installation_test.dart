import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math_example/linux_installation.dart';

void main() {
  group('Linux WebKit install guide', () {
    test('known distributions produce fixed commands when managers exist', () {
      final cases = {
        'debian': 'sudo apt install libwebkit2gtk-4.1-0',
        'ubuntu': 'sudo apt install libwebkit2gtk-4.1-0',
        'fedora': 'sudo dnf install webkit2gtk4.1',
        'arch': 'sudo pacman -S webkit2gtk-4.1',
      };
      for (final entry in cases.entries) {
        final guide = LinuxInstallGuide.fromOsRelease(
          'ID=${entry.key}\nNAME=User supplied value',
          hasApt: true,
          hasDnf: true,
          hasPacman: true,
        );
        expect(guide.command, entry.value);
      }
    });

    test('unknown or malformed distro ids never enter a shell command', () {
      final guide = LinuxInstallGuide.fromOsRelease(
        'ID=ubuntu;touch /tmp/not-run',
        hasApt: true,
        hasDnf: true,
        hasPacman: true,
      );
      expect(guide.distribution, LinuxDistribution.unknown);
      expect(guide.command, isNull);
    });

    test(
      'known distro with missing package manager has manual guidance only',
      () {
        final guide = LinuxInstallGuide.fromOsRelease(
          'ID=ubuntu',
          hasApt: false,
          hasDnf: true,
          hasPacman: true,
        );
        expect(guide.distribution, LinuxDistribution.ubuntu);
        expect(guide.command, isNull);
      },
    );

    test('packaged builds do not receive host package commands', () {
      final guide = LinuxInstallGuide.fromOsRelease(
        'ID=ubuntu',
        hasApt: true,
        hasDnf: false,
        hasPacman: false,
        isPackaged: true,
      );
      expect(guide.command, isNull);
    });
  });
}
