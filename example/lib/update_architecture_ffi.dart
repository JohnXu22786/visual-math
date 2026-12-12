import 'dart:ffi';

String get currentArchitecture => switch (Abi.current()) {
  Abi.androidArm64 || Abi.linuxArm64 || Abi.macosArm64 => 'arm64',
  Abi.androidX64 || Abi.linuxX64 || Abi.macosX64 || Abi.windowsX64 => 'x64',
  _ => 'unknown',
};
