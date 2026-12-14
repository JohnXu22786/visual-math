@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math_example/linux_installation_host_io.dart';

void main() {
  test('system WebKit install help is available to AppImage and ZIP', () {
    expect(isPackagedBuild({}), isFalse);
    expect(isPackagedBuild({'APPIMAGE': '/tmp/App.AppImage'}), isFalse);
    for (final key in ['FLATPAK_ID', 'SNAP']) {
      expect(isPackagedBuild({key: 'app', 'APPIMAGE': 'app'}), isTrue);
    }
  });
}
