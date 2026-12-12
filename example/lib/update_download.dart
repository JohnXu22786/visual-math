import 'update_download_stub.dart'
    if (dart.library.io) 'update_download_io.dart'
    as implementation;

export 'update_download_stub.dart'
    if (dart.library.io) 'update_download_io.dart';

typedef UpdateDownloadController = implementation.UpdateDownloadController;
