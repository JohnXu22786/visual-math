import 'dart:ffi';
import 'dart:io';

// The optional Linux plugin exports this probe after checking the WebKit ABI
// and that the current Flutter view can be embedded.
bool? debugLinuxWebKit;
final bool _available = _probe();
bool get hasLinuxWebKit => debugLinuxWebKit ?? _available;

bool _probe() {
  if (!Platform.isLinux) return false;
  try {
    return DynamicLibrary.process()
        .lookupFunction<Bool Function(), bool Function()>(
          'visual_math_webkit_available',
        )();
  } on ArgumentError {
    return false;
  }
}
