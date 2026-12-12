import 'update_architecture_stub.dart'
    if (dart.library.ffi) 'update_architecture_ffi.dart'
    as implementation;

String get currentArchitecture => implementation.currentArchitecture;
