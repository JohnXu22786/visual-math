import 'dart:convert';

/// A stable, serializable workspace object used by non-canvas tools.
///
/// Existing formula and 3D objects remain the source of truth for their
/// domains. These records hold extensible scene items such as media and
/// controls without inventing another geometry representation.
class MathSceneRecord {
  final String id;
  final String kind;
  final List<String> dependencyIds;
  final Map<String, double> parameters;
  final Map<String, dynamic> style;
  final bool visible;
  final String? label;
  final Map<String, dynamic> payload;

  MathSceneRecord({
    required this.id,
    required this.kind,
    List<String> dependencyIds = const [],
    Map<String, double> parameters = const {},
    Map<String, dynamic> style = const {},
    this.visible = true,
    this.label,
    Map<String, dynamic> payload = const {},
  }) : dependencyIds = List.unmodifiable(dependencyIds),
       parameters = Map.unmodifiable({
         for (final key in parameters.keys.toList()..sort())
           key: parameters[key]!,
       }),
       style = _immutableJsonMap(style),
       payload = _immutableJsonMap(payload) {
    if (id.trim().isEmpty ||
        id.length > 256 ||
        kind.trim().isEmpty ||
        kind.length > 128) {
      throw const FormatException(
        'Scene record id and kind must be non-empty and bounded.',
      );
    }
    if (dependencyIds.length > 256 ||
        dependencyIds.any((value) => value.trim().isEmpty)) {
      throw const FormatException('Scene record dependencies are invalid.');
    }
    if (parameters.length > 256 ||
        parameters.values.any((value) => !value.isFinite)) {
      throw const FormatException('Scene record parameters must be finite.');
    }
    _checkJsonSize(toJson());
  }

  factory MathSceneRecord.fromJson(Map<String, dynamic> json) {
    final rawParameters = json['parameters'] ?? const <String, dynamic>{};
    if (rawParameters is! Map<String, dynamic> ||
        rawParameters.values.any((v) => v is! num)) {
      throw const FormatException('Scene record parameters are malformed.');
    }
    final rawDependencies = json['dependencies'] ?? const <dynamic>[];
    if (rawDependencies is! List || rawDependencies.any((v) => v is! String)) {
      throw const FormatException('Scene record dependencies are malformed.');
    }
    Map<String, dynamic> map(String key) {
      final value = json[key] ?? const <String, dynamic>{};
      if (value is! Map<String, dynamic>)
        throw FormatException('Scene record $key is malformed.');
      return value;
    }

    return MathSceneRecord(
      id: json['id'] as String? ?? '',
      kind: json['kind'] as String? ?? '',
      dependencyIds: rawDependencies.cast<String>(),
      parameters: {
        for (final entry in rawParameters.entries)
          entry.key: (entry.value as num).toDouble(),
      },
      style: map('style'),
      visible: json['visible'] as bool? ?? true,
      label: json['label'] as String?,
      payload: map('payload'),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'dependencies': dependencyIds,
    'parameters': parameters,
    'style': style,
    'visible': visible,
    if (label != null) 'label': label,
    'payload': payload,
  };

  MathSceneRecord copyWith({
    List<String>? dependencyIds,
    Map<String, double>? parameters,
    Map<String, dynamic>? style,
    bool? visible,
    String? label,
    Map<String, dynamic>? payload,
  }) => MathSceneRecord(
    id: id,
    kind: kind,
    dependencyIds: dependencyIds ?? this.dependencyIds,
    parameters: parameters ?? this.parameters,
    style: style ?? this.style,
    visible: visible ?? this.visible,
    label: label ?? this.label,
    payload: payload ?? this.payload,
  );
}

/// Independent table and analysis settings for one workspace mode.
class MathWorksheetData {
  final String mode;
  final Map<String, List<String>> rawSources;
  final Map<String, String> calculatedColumns;
  final Map<String, double> sampling;
  final Map<String, dynamic> analysisOptions;

  MathWorksheetData({
    required this.mode,
    Map<String, List<String>> rawSources = const {},
    Map<String, String> calculatedColumns = const {},
    Map<String, double> sampling = const {},
    Map<String, dynamic> analysisOptions = const {},
  }) : rawSources = Map.unmodifiable({
         for (final key in rawSources.keys.toList()..sort())
           key: List<String>.unmodifiable(rawSources[key]!),
       }),
       calculatedColumns = Map.unmodifiable({
         for (final key in calculatedColumns.keys.toList()..sort())
           key: calculatedColumns[key]!,
       }),
       sampling = Map.unmodifiable({
         for (final key in sampling.keys.toList()..sort()) key: sampling[key]!,
       }),
       analysisOptions = _immutableJsonMap(analysisOptions) {
    if (!const {'2d', '3d'}.contains(mode))
      throw const FormatException('Worksheet mode must be 2d or 3d.');
    if (rawSources.length > 256 ||
        rawSources.values.any(
          (rows) => rows.length > 100000 || rows.any((v) => v.length > 16384),
        )) {
      throw const FormatException('Worksheet source exceeds safe limits.');
    }
    if (sampling.length > 64 || sampling.values.any((v) => !v.isFinite))
      throw const FormatException('Worksheet sampling values must be finite.');
    _checkJsonSize(toJson());
  }

  factory MathWorksheetData.fromJson(Map<String, dynamic> json) {
    final sources = json['rawSources'] ?? const <String, dynamic>{};
    final columns = json['calculatedColumns'] ?? const <String, dynamic>{};
    final sampling = json['sampling'] ?? const <String, dynamic>{};
    final options = json['analysisOptions'] ?? const <String, dynamic>{};
    if (sources is! Map<String, dynamic> ||
        columns is! Map<String, dynamic> ||
        sampling is! Map<String, dynamic> ||
        options is! Map<String, dynamic>) {
      throw const FormatException('Worksheet data is malformed.');
    }
    if (sources.values.any(
          (v) => v is! List || v.any((cell) => cell is! String),
        ) ||
        columns.values.any((v) => v is! String) ||
        sampling.values.any((v) => v is! num)) {
      throw const FormatException('Worksheet columns are malformed.');
    }
    return MathWorksheetData(
      mode: json['mode'] as String? ?? '',
      rawSources: {
        for (final e in sources.entries)
          e.key: (e.value as List).cast<String>(),
      },
      calculatedColumns: columns.cast<String, String>(),
      sampling: {
        for (final e in sampling.entries) e.key: (e.value as num).toDouble(),
      },
      analysisOptions: options,
    );
  }

  Map<String, dynamic> toJson() => {
    'mode': mode,
    'rawSources': rawSources,
    'calculatedColumns': calculatedColumns,
    'sampling': sampling,
    'analysisOptions': analysisOptions,
  };
}

/// Ordered scene changes with dependency checks and branch-aware undo/redo.
class MathSceneHistory {
  static const int maximumEncodedBytes = 16 * 1024 * 1024;
  List<MathSceneRecord> _records;
  final List<List<MathSceneRecord>> _undo = [];
  final List<List<MathSceneRecord>> _redo = [];
  MathSceneHistory([Iterable<MathSceneRecord> records = const []])
    : _records = List.unmodifiable(records) {
    _validate(_records);
  }
  List<MathSceneRecord> get records => _records;
  bool containsSnapshot(List<MathSceneRecord> records) =>
      jsonEncode([for (final record in _records) record.toJson()]) ==
      jsonEncode([for (final record in records) record.toJson()]);
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  void put(MathSceneRecord record) {
    final index = _records.indexWhere((current) => current.id == record.id);
    if (index < 0) {
      _commit([..._records, record]);
      return;
    }
    _commit([..._records.take(index), record, ..._records.skip(index + 1)]);
  }

  /// Upsert several records as one branch-aware undoable transaction.
  void putAll(Iterable<MathSceneRecord> records) {
    var next = [..._records];
    for (final record in records) {
      final index = next.indexWhere((current) => current.id == record.id);
      if (index < 0) {
        next.add(record);
      } else {
        next[index] = record;
      }
    }
    if (next.length == _records.length &&
        next.asMap().entries.every(
          (entry) => identical(entry.value, _records[entry.key]),
        )) {
      return;
    }
    _commit(next);
  }

  List<String> delete(String id, {bool cascade = true}) {
    final byId = {for (final r in _records) r.id: r};
    if (!byId.containsKey(id)) return const [];
    final removed = <String>{id};
    final dependents = <String, List<String>>{};
    for (final record in _records) {
      for (final dependency in record.dependencyIds) {
        dependents.putIfAbsent(dependency, () => []).add(record.id);
      }
    }
    final pending = <String>[id];
    for (var index = 0; index < pending.length; index++) {
      for (final dependent in dependents[pending[index]] ?? const <String>[]) {
        if (!removed.add(dependent)) continue;
        if (!cascade) {
          throw const FormatException('Object has dependent scene records.');
        }
        pending.add(dependent);
      }
    }
    _commit(_records.where((r) => !removed.contains(r.id)).toList());
    return List.unmodifiable(removed);
  }

  void restore(Iterable<MathSceneRecord> records) =>
      _commit([..._records, ...records]);
  bool undo() {
    if (_undo.isEmpty) return false;
    _redo.add(_records);
    _records = _undo.removeLast();
    return true;
  }

  bool redo() {
    if (_redo.isEmpty) return false;
    _undo.add(_records);
    _records = _redo.removeLast();
    return true;
  }

  List<String> get dependencyOrder =>
      _topological(_records).map((r) => r.id).toList(growable: false);
  List<String> invalidationOrder(String id) {
    final dependents = <String, List<String>>{};
    for (final record in _records) {
      for (final dependency in record.dependencyIds) {
        dependents.putIfAbsent(dependency, () => []).add(record.id);
      }
    }
    final affected = <String>{};
    final pending = <String>[id];
    for (var index = 0; index < pending.length; index++) {
      final current = pending[index];
      if (!affected.add(current)) continue;
      pending.addAll(dependents[current] ?? const []);
    }
    return dependencyOrder
        .where(affected.contains)
        .toList(growable: false)
        .reversed
        .toList(growable: false);
  }

  void _commit(List<MathSceneRecord> next) {
    _validate(next);
    _undo.add(_records);
    _records = List.unmodifiable(next);
    _redo.clear();
  }

  static void _validate(List<MathSceneRecord> records) {
    _topological(records);
  }

  static List<MathSceneRecord> _topological(List<MathSceneRecord> records) {
    if (records.length > 10000)
      throw const FormatException('Too many scene records.');
    final byId = <String, MathSceneRecord>{};
    var encodedBytes = 0;
    for (final r in records) {
      encodedBytes += utf8.encode(jsonEncode(r.toJson())).length;
      if (encodedBytes > maximumEncodedBytes) {
        throw const FormatException('Scene records exceed safe size limits.');
      }
      if (byId.containsKey(r.id))
        throw const FormatException('Scene record IDs must be unique.');
      byId[r.id] = r;
    }
    final remaining = <String, int>{};
    final dependents = <String, List<String>>{};
    for (final record in records) {
      remaining[record.id] = record.dependencyIds.length;
      for (final dependency in record.dependencyIds) {
        if (!byId.containsKey(dependency)) {
          throw const FormatException('Scene dependency is missing.');
        }
        dependents.putIfAbsent(dependency, () => []).add(record.id);
      }
    }
    final ready = <String>[
      for (final record in records)
        if (remaining[record.id] == 0) record.id,
    ];
    final result = <MathSceneRecord>[];
    for (var index = 0; index < ready.length; index++) {
      final id = ready[index];
      result.add(byId[id]!);
      for (final dependent in dependents[id] ?? const <String>[]) {
        remaining[dependent] = remaining[dependent]! - 1;
        if (remaining[dependent] == 0) ready.add(dependent);
      }
    }
    if (result.length != records.length) {
      throw const FormatException('Scene dependencies contain a cycle.');
    }
    return result;
  }
}

Map<String, dynamic> _immutableJsonMap(Map<String, dynamic> value) =>
    _freezeMap((jsonDecode(jsonEncode(value)) as Map).cast<String, dynamic>());
Map<String, dynamic> _freezeMap(Map<String, dynamic> value) => Map.unmodifiable(
  {for (final key in value.keys.toList()..sort()) key: _freeze(value[key])},
);
dynamic _freeze(dynamic value) => switch (value) {
  Map<String, dynamic> map => _freezeMap(map),
  List<dynamic> list => List.unmodifiable(list.map(_freeze)),
  _ => value,
};
void _checkJsonSize(Object value) {
  final encoded = jsonEncode(value);
  if (utf8.encode(encoded).length > 2 * 1024 * 1024)
    throw const FormatException('Document content exceeds safe limits.');
}
