import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' show IsolateNameServer;

const _registryName = 'visual-math-storage-reservation-registry-v1';

void _runReservationRegistry(SendPort ready) {
  final messages = ReceivePort();
  final owners = <String, String>{};
  final watchers = <String, ReceivePort>{};
  final activePaths = <String>{};
  Future<void> ownerExited(
    String owner,
    String path,
    ReceivePort watcher,
  ) async {
    try {
      await _deleteReservation(path, owner);
    } on Object {
      // A later lock holder can safely reclaim a marker left by cleanup errors.
    } finally {
      owners.remove(owner);
      watchers.remove(owner);
      activePaths.remove(path);
      watcher.close();
    }
  }

  ready.send(messages.sendPort);
  messages.listen((message) {
    if (message is! List || message.isEmpty) return;
    switch (message[0]) {
      case 'claim':
        final owner = message[1]! as String;
        final path = message[2]! as String;
        final response = message[3]! as SendPort;
        if (activePaths.contains(path)) {
          response.send(null);
          break;
        }
        final watcher = ReceivePort();
        owners[owner] = path;
        watchers[owner] = watcher;
        activePaths.add(path);
        watcher.listen((_) => unawaited(ownerExited(owner, path, watcher)));
        response.send(watcher.sendPort);
        break;
      case 'release':
        final owner = message[1]! as String;
        final path = owners.remove(owner);
        watchers.remove(owner)?.close();
        if (path != null) activePaths.remove(path);
        break;
    }
  });
}

Future<SendPort> _reservationRegistry() async {
  final existing = IsolateNameServer.lookupPortByName(_registryName);
  if (existing != null) return existing;

  final ready = ReceivePort();
  final registry = await Isolate.spawn(_runReservationRegistry, ready.sendPort);
  final sendPort = await ready.first as SendPort;
  ready.close();
  if (IsolateNameServer.registerPortWithName(sendPort, _registryName)) {
    return sendPort;
  }
  registry.kill(priority: Isolate.immediate);
  return IsolateNameServer.lookupPortByName(_registryName)!;
}

Future<SendPort?> _claimInProcessRegistry(
  SendPort registry,
  String owner,
  String path,
) async {
  final response = ReceivePort();
  registry.send(['claim', owner, path, response.sendPort]);
  try {
    return await response.first as SendPort?;
  } finally {
    response.close();
  }
}

Future<void> _deleteReservation(String path, String owner) async {
  final lockHandle = await File('$path.lock').open(mode: FileMode.append);
  var hasLock = false;
  try {
    await lockHandle.lock(FileLock.exclusive);
    hasLock = true;
    final file = File(path);
    if (!await file.exists()) return;
    try {
      final contents = await file.readAsString();
      if (contents.endsWith('|$owner')) await file.delete();
    } on FileSystemException {
      // Another save may already have reclaimed this marker under the OS lock.
    }
  } finally {
    try {
      if (hasLock) await lockHandle.unlock();
    } finally {
      await lockHandle.close();
    }
  }
}

/// Holds an exclusive cross-isolate/process reservation for a new drawing.
class MathDrawingFileReservation {
  MathDrawingFileReservation._(
    this._file,
    this._owner,
    this._registry,
    this._watcher,
    this._lockHandle,
  );

  final File _file;
  final String _owner;
  final SendPort _registry;
  final SendPort _watcher;
  final RandomAccessFile _lockHandle;
  bool _released = false;

  /// Returns null if another isolate in this process owns the reservation.
  /// Other processes serialize on a stable OS-locked sidecar file.
  static Future<MathDrawingFileReservation?> acquire(String path) async {
    final registry = await _reservationRegistry();
    final owner = '$pid-${Random.secure().nextInt(1 << 32)}';
    final watcher = await _claimInProcessRegistry(registry, owner, path);
    if (watcher == null) return null;
    final exitMessage = ['owner-exited', owner, path];
    Isolate.current.addOnExitListener(watcher, response: exitMessage);

    RandomAccessFile? lockHandle;
    var hasLock = false;
    final file = File(path);
    try {
      lockHandle = await File('$path.lock').open(mode: FileMode.append);
      await lockHandle.lock(FileLock.exclusive);
      hasLock = true;
      // Any old marker is abandoned: the stable OS lock proves no other
      // process currently owns it, while the in-process registry excludes
      // every other isolate in this process.
      if (await file.exists()) await file.delete();
      await file.create(exclusive: true);
      await file.writeAsString('$pid|$owner', flush: true);
      return MathDrawingFileReservation._(
        file,
        owner,
        registry,
        watcher,
        lockHandle,
      );
    } on Object {
      if (hasLock && await file.exists()) {
        final contents = await file.readAsString();
        if (contents.isEmpty || contents == '$pid|$owner') {
          await file.delete();
        }
      }
      Isolate.current.removeOnExitListener(watcher);
      registry.send(['release', owner]);
      if (lockHandle != null) {
        try {
          await lockHandle.unlock();
        } finally {
          await lockHandle.close();
        }
      }
      rethrow;
    }
  }

  /// The caller verifies ownership immediately before publishing its file.
  bool get isOwner =>
      _file.existsSync() && _file.readAsStringSync() == '$pid|$_owner';

  Future<void> release() async {
    if (_released) return;
    _released = true;
    try {
      if (await _file.exists() &&
          await _file.readAsString() == '$pid|$_owner') {
        await _file.delete();
      }
    } finally {
      Isolate.current.removeOnExitListener(_watcher);
      try {
        await _lockHandle.unlock();
      } finally {
        await _lockHandle.close();
        _registry.send(['release', _owner]);
      }
    }
  }
}
