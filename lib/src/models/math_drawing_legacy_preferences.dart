import 'package:shared_preferences/shared_preferences.dart';

class LegacyPreferenceSnapshot {
  const LegacyPreferenceSnapshot(
    this.value, {
    this.desktopKey,
    this.retry = false,
  });

  final Object? value;
  final String? desktopKey;
  final bool retry;
}

class LegacyPreferenceMigrationUnavailable implements Exception {
  const LegacyPreferenceMigrationUnavailable(this.cause);

  final Object cause;

  @override
  String toString() => 'Legacy drawing migration could not finish ($cause).';
}

typedef LegacyDrawingImport = Future<Map<String, String>> Function(
  Map<String, String>, [
  String?,
]);

typedef LegacyDrawingSource = Future<Object?> Function(
  String,
  MapEntry<String, String>,
);

typedef LegacyPreferenceMigration = Future<Map<String, String>> Function(
  Map<String, String>,
  LegacyDrawingImport,
  LegacyDrawingSource,
);

Future<LegacyPreferenceSnapshot> readCachedLegacyPreference(String key) async {
  final preferences = await SharedPreferences.getInstance();
  await preferences.reload();
  return LegacyPreferenceSnapshot(preferences.get(key));
}
