import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';

import '../models/math_document_content.dart';
import '../models/math_expression.dart';
import '../models/math_expression_3d.dart';

const _worksheetMaxRows = 2000;
const _worksheetMaxColumns = 32;

List<String> _boundedSourceColumns(Iterable<String> columns) {
  final sourceColumns = columns.toList();
  return [
    for (final column in ['x', 'y', 'z'])
      if (sourceColumns.contains(column)) column,
    for (final column in sourceColumns)
      if (!const {'x', 'y', 'z'}.contains(column)) column,
  ].take(_worksheetMaxColumns).toList();
}

List<List<String>> _parseDelimitedText(String text, String delimiter) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  for (var index = 0; index < text.length; index++) {
    final character = text[index];
    if (character == '"') {
      if (quoted && index + 1 < text.length && text[index + 1] == '"') {
        field.write('"');
        index++;
      } else {
        quoted = !quoted;
      }
    } else if (!quoted && character == delimiter) {
      row.add(field.toString().trim());
      field.clear();
    } else if (!quoted && (character == '\n' || character == '\r')) {
      if (character == '\r' &&
          index + 1 < text.length &&
          text[index + 1] == '\n') {
        index++;
      }
      row.add(field.toString().trim());
      field.clear();
      rows.add(row);
      row = <String>[];
    } else {
      field.write(character);
    }
  }
  if (field.length > 0 || row.isNotEmpty) {
    row.add(field.toString().trim());
    rows.add(row);
  }
  return rows;
}

/// Row IDs preserve point references when preceding rows are deleted.
/// Existing worksheets use the original row position until their first edit.
List<int> worksheetRowIds(MathWorksheetData data, int count) {
  final saved = data.analysisOptions['rowIds3D'];
  final highWater = data.analysisOptions['nextRowId3D'];
  final ids = <int>[];
  for (var index = 0; index < count; index++) {
    final id = saved is List && index < saved.length ? saved[index] : null;
    final next = ids.isEmpty ? 0 : ids.last + 1;
    // Deleting a visible row can promote an unnumbered overflow sample.
    if (id is int && id >= next && id < 9007199254740991) {
      ids.add(id);
    } else if (highWater is int &&
        highWater > next &&
        highWater < 9007199254740991) {
      ids.add(highWater);
    } else {
      ids.add(next);
    }
  }
  return ids;
}

/// A normalized, evaluated worksheet row exposed to downstream analysis tools.
@immutable
class EvaluatedWorksheetRow {
  const EvaluatedWorksheetRow({required this.values, this.error});

  final Map<String, double?> values;
  final String? error;
}

/// Shared worksheet result contract for tables and data analysis.
@immutable
class EvaluatedWorksheet {
  const EvaluatedWorksheet({required this.columns, required this.rows});

  final List<String> columns;
  final List<EvaluatedWorksheetRow> rows;
}

/// Evaluates persisted source columns and calculated expressions for consumers.
EvaluatedWorksheet evaluateWorksheet(
  MathWorksheetData data, {
  Map<String, double> parameterValues = const {},
}) {
  final sourceColumns = _boundedSourceColumns(data.rawSources.keys);
  final calculatedColumns = data.calculatedColumns.entries
      .take(math.max(0, _worksheetMaxColumns - sourceColumns.length))
      .toList();
  final columns = [
    ...sourceColumns,
    ...calculatedColumns.map((entry) => entry.key),
  ];
  final rowCount = sourceColumns
      .map((column) => data.rawSources[column]!)
      .fold<int>(
        0,
        (count, values) =>
            math.max(count, math.min(values.length, _worksheetMaxRows)),
      );
  final rows = <EvaluatedWorksheetRow>[];
  for (var row = 0; row < rowCount; row++) {
    final values = <String, double?>{};
    for (final column in sourceColumns) {
      final source = data.rawSources[column]!;
      values[column] = row < source.length
          ? double.tryParse(source[row])
          : null;
    }
    String? error;
    for (final entry in calculatedColumns) {
      final x = values['x'] ?? double.nan;
      final y = values['y'] ?? 0;
      try {
        final value = data.mode == '3d'
            ? _evaluate3D(entry.value, x, y, parameters: parameterValues)
            : _evaluate2D(entry.value, x, parameters: parameterValues);
        values[entry.key] = value.isFinite ? value : null;
        if (!value.isFinite) error ??= 'Value is undefined for this row.';
      } catch (_) {
        values[entry.key] = null;
        error ??= 'Formula could not be evaluated.';
      }
    }
    rows.add(
      EvaluatedWorksheetRow(values: Map.unmodifiable(values), error: error),
    );
  }
  return EvaluatedWorksheet(
    columns: List.unmodifiable(columns),
    rows: List.unmodifiable(rows),
  );
}

double _evaluate2D(
  String source,
  double x, {
  Map<String, double> parameters = const {},
}) {
  final expression = MathExpression.fromInput(
    source,
    parameterValues: parameters,
  );
  if (!expression.isValid || expression.type != MathExpressionType.explicit) {
    return double.nan;
  }
  return expression.evaluator(x);
}

double _evaluate3D(
  String source,
  double x,
  double y, {
  Map<String, double> parameters = const {},
}) {
  final expression = Expression3D.surface(source, parameterValues: parameters);
  if (!expression.isValid || expression.type != Expression3DType.surface) {
    return double.nan;
  }
  return expression.evaluateSurface(x, y);
}

/// Editable, document-backed sample table for one workspace mode.
class MathWorksheet extends StatefulWidget {
  const MathWorksheet({
    super.key,
    required this.mode,
    required this.data,
    required this.onChanged,
    this.parameterValues = const {},
    this.labelResolver,
    this.history,
  });

  final String mode;
  final MathWorksheetData data;
  final ValueChanged<MathWorksheetData> onChanged;
  final Map<String, double> parameterValues;
  final String Function(String)? labelResolver;
  final MathWorksheetHistory? history;

  @override
  State<MathWorksheet> createState() => _MathWorksheetState();
}

class _MathWorksheetState extends State<MathWorksheet> {
  static const _maxRows = 2000;
  static const _maxColumns = 32;
  late List<String> _columns;
  late List<List<String>> _rows;
  late List<int> _rowIds;
  late Map<String, String> _formulas;
  late Map<String, List<String>> _overflowRawSources;
  late Map<String, String> _overflowFormulas;
  late double _start;
  late double _end;
  late double _step;
  Map<String, dynamic> _analysisOptions = const {};
  bool _showSampling = false;
  String? _cellError;
  int _selectedRow = 0;
  int _selectedColumn = 0;
  int _editorRevision = 0;
  late final MathWorksheetHistory _history;
  List<_WorksheetEdit> get _undo => _history._undo;
  List<_WorksheetEdit> get _redo => _history._redo;

  @override
  void initState() {
    super.initState();
    _history = widget.history ?? MathWorksheetHistory();
    _load(widget.data);
  }

  @override
  void didUpdateWidget(covariant MathWorksheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode || oldWidget.data != widget.data) {
      _load(widget.data);
    }
  }

  void _load(MathWorksheetData data) {
    final is3D = widget.mode == '3d';
    _columns = _boundedSourceColumns(data.rawSources.keys);
    if (_columns.isEmpty) _columns = is3D ? ['x', 'y', 'z'] : ['x', 'y'];
    final formulaCapacity = math.max(0, _maxColumns - _columns.length);
    _formulas = Map.fromEntries(
      data.calculatedColumns.entries.take(formulaCapacity),
    );
    _overflowRawSources = {
      for (final entry in data.rawSources.entries)
        if (!_columns.contains(entry.key)) entry.key: entry.value,
      for (final column in _columns)
        if ((data.rawSources[column]?.length ?? 0) > _maxRows)
          column: data.rawSources[column]!.skip(_maxRows).toList(),
    };
    _overflowFormulas = {
      for (final entry in data.calculatedColumns.entries)
        if (!_formulas.containsKey(entry.key)) entry.key: entry.value,
    };
    _analysisOptions = Map<String, dynamic>.of(data.analysisOptions);
    final rowCount = _columns.fold<int>(
      0,
      (n, c) =>
          math.max(n, math.min(data.rawSources[c]?.length ?? 0, _maxRows)),
    );
    final count = rowCount == 0 ? 11 : rowCount;
    _rowIds = worksheetRowIds(data, count);
    _rows = List.generate(
      count,
      (r) => [
        for (final column in _columns)
          data.rawSources[column] != null && r < data.rawSources[column]!.length
              ? data.rawSources[column]![r]
              : (column == 'x'
                    ? (r - count ~/ 2).toString()
                    : column == 'y' || column == 'z'
                    ? '0'
                    : ''),
      ],
    );
    _clampSelection();
    _start = data.sampling['start'] ?? -5;
    _end = data.sampling['end'] ?? 5;
    _step = data.sampling['step'] ?? 1;
  }

  List<String> get _computedColumns => _formulas.keys.toList();
  Set<String> get _linkedFormulaColumns =>
      (_analysisOptions['linkedFormulaColumns'] as List?)
          ?.whereType<String>()
          .toSet() ??
      const {};

  String _label(String text) => widget.labelResolver?.call(text) ?? text;

  String _nextSourceColumnName() {
    final used = <String>{
      ..._columns,
      ..._overflowRawSources.keys,
      ..._formulas.keys,
      ..._overflowFormulas.keys,
    };
    var suffix = 1;
    while (used.contains('c$suffix')) {
      suffix++;
    }
    return 'c$suffix';
  }

  EvaluatedWorksheet get evaluated {
    final columns = [..._columns, ..._computedColumns];
    final rows = <EvaluatedWorksheetRow>[];
    for (var r = 0; r < _rows.length; r++) {
      final values = <String, double?>{};
      String? error;
      for (var c = 0; c < _columns.length; c++) {
        values[_columns[c]] = double.tryParse(_rows[r][c].trim());
      }
      for (final entry in _formulas.entries) {
        final source = entry.value.trim();
        final x = values['x'] ?? double.nan;
        final y = values['y'] ?? 0;
        try {
          final value = widget.mode == '3d'
              ? _evaluate3D(source, x, y, parameters: widget.parameterValues)
              : _evaluate2D(source, x, parameters: widget.parameterValues);
          values[entry.key] = value.isFinite ? value : null;
          if (!value.isFinite) error ??= 'Value is undefined for this row.';
        } catch (_) {
          values[entry.key] = null;
          error ??= 'Formula could not be evaluated.';
        }
      }
      rows.add(
        EvaluatedWorksheetRow(values: Map.unmodifiable(values), error: error),
      );
    }
    return EvaluatedWorksheet(
      columns: List.unmodifiable(columns),
      rows: List.unmodifiable(rows),
    );
  }

  void _clampSelection() {
    _selectedRow = math.min(_selectedRow, _rows.length - 1);
    _selectedColumn = math.min(_selectedColumn, _columns.length - 1);
  }

  void _publish() {
    _clampSelection();
    if (widget.mode == '3d') {
      final savedNext = _analysisOptions['nextRowId3D'];
      var next = _rowIds.isEmpty ? 0 : _rowIds.last + 1;
      if (savedNext is int && savedNext > next && savedNext < 9007199254740991)
        next = savedNext;
      while (_rowIds.length < _rows.length) {
        _rowIds.add(next++);
      }
      _analysisOptions['nextRowId3D'] = next;
      if (_rowIds.length > _rows.length) _rowIds.length = _rows.length;
      _analysisOptions['rowIds3D'] = List.of(_rowIds);
    }
    final sources = <String, List<String>>{};
    for (var c = 0; c < _columns.length; c++) {
      sources[_columns[c]] = [for (final row in _rows) row[c]];
    }
    final preservedSources = <String, List<String>>{..._overflowRawSources};
    for (final entry in sources.entries) {
      preservedSources[entry.key] = [
        ...entry.value,
        ...?_overflowRawSources[entry.key],
      ];
    }
    widget.onChanged(
      MathWorksheetData(
        mode: widget.mode,
        rawSources: preservedSources,
        calculatedColumns: {..._overflowFormulas, ..._formulas},
        sampling: {'start': _start, 'end': _end, 'step': _step},
        analysisOptions: _analysisOptions,
      ),
    );
  }

  _WorksheetEdit _copyState() => _WorksheetEdit(
    rowIds: List.of(_rowIds),
    columns: List.of(_columns),
    rows: [for (final row in _rows) List.of(row)],
    // Formula rows have their own history. Worksheet undo only restores
    // expressions authored in the worksheet.
    formulas: Map.of(_formulas)
      ..removeWhere((key, _) => _linkedFormulaColumns.contains(key)),
    overflowRawSources: {
      for (final entry in _overflowRawSources.entries)
        entry.key: List.of(entry.value),
    },
    overflowFormulas: Map.of(_overflowFormulas)
      ..removeWhere((key, _) => _linkedFormulaColumns.contains(key)),
    start: _start,
    end: _end,
    step: _step,
  );

  void _recordUndo() {
    _undo.add(_copyState());
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
  }

  void _undoChange() {
    if (_undo.isEmpty) return;
    setState(() {
      _redo.add(_copyState());
      _restoreEdit(_undo.removeLast());
      _editorRevision++;
    });
    _publish();
  }

  void _redoChange() {
    if (_redo.isEmpty) return;
    setState(() {
      _undo.add(_copyState());
      _restoreEdit(_redo.removeLast());
      _editorRevision++;
    });
    _publish();
  }

  void _restoreEdit(_WorksheetEdit edit) {
    _rowIds = List.of(edit.rowIds);
    _columns = List.of(edit.columns);
    _rows = [for (final row in edit.rows) List.of(row)];
    final managed = _linkedFormulaColumns;
    final expressions = {
      ...edit.formulas,
      ...edit.overflowFormulas,
      for (final entry in widget.data.calculatedColumns.entries)
        if (managed.contains(entry.key) && !_columns.contains(entry.key))
          entry.key: entry.value,
    };
    final capacity = math.max(0, _maxColumns - _columns.length);
    _formulas = Map.fromEntries(expressions.entries.take(capacity));
    _overflowRawSources = {
      for (final entry in edit.overflowRawSources.entries)
        entry.key: List.of(entry.value),
    };
    _overflowFormulas = Map.fromEntries(expressions.entries.skip(capacity));
    _start = edit.start;
    _end = edit.end;
    _step = edit.step;
  }

  void _addRow() {
    if (_rows.length >= _maxRows) {
      setState(() => _cellError = _label('表格最多 $_maxRows 行。'));
      return;
    }
    _recordUndo();
    setState(() {
      _rows.add(List.filled(_columns.length, ''));
      _editorRevision++;
    });
    _publish();
  }

  void _deleteRow(int index) {
    if (_rows.length <= 1) return;
    _recordUndo();
    setState(() {
      _rows.removeAt(index);
      if (widget.mode == '3d') {
        _analysisOptions.putIfAbsent('nextRowId3D', () => _rowIds.last + 1);
        _rowIds.removeAt(index);
      }
      _editorRevision++;
    });
    _publish();
  }

  Future<void> _addColumn() async {
    if (_columns.length + _formulas.length + _overflowFormulas.length >=
        _maxColumns) {
      setState(() => _cellError = _label('表格最多 $_maxColumns 列。'));
      return;
    }
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_label('添加列')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: _label('列名称')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_label('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(_label('添加')),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || _columns.contains(name)) return;
    final reserved = _analysisOptions['formulaColumnIds'];
    if ((reserved is Map && reserved.containsKey(name)) ||
        _formulas.containsKey(name) ||
        _overflowFormulas.containsKey(name) ||
        _overflowRawSources.containsKey(name)) {
      setState(() => _cellError = _label('列名称已存在。'));
      return;
    }
    setState(() {
      _recordUndo();
      _columns.add(name);
      for (final row in _rows) {
        row.add('');
      }
      _editorRevision++;
    });
    _publish();
  }

  void _deleteColumn(String name) {
    if (_columns.length <= 1) return;
    final index = _columns.indexOf(name);
    _recordUndo();
    setState(() {
      _columns.removeAt(index);
      _overflowRawSources.remove(name);
      for (final row in _rows) {
        row.removeAt(index);
      }
      _editorRevision++;
    });
    _publish();
  }

  Future<void> _importText() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'CSV and TSV data',
          extensions: ['csv', 'tsv', 'txt'],
        ),
      ],
    );
    final text = await file?.readAsString();
    if (text == null || text.trim().isEmpty) return;
    final delimiter = text.split(RegExp(r'\r?\n')).first.contains('\t')
        ? '\t'
        : ',';
    final parsed = _parseDelimitedText(text, delimiter);
    final width = parsed.fold<int>(0, (n, row) => math.max(n, row.length));
    if (width == 0 || width > 32 || parsed.length > _maxRows) {
      setState(() => _cellError = _label('导入最多支持 $_maxRows 行和 32 列。'));
      return;
    }
    setState(() {
      _recordUndo();
      _overflowRawSources.clear();
      _overflowFormulas.clear();
      _columns = [
        for (var i = 0; i < width; i++)
          i == 0
              ? 'x'
              : i == 1
              ? 'y'
              : 'c${i + 1}',
      ];
      _rows = [
        for (final row in parsed)
          [for (var i = 0; i < width; i++) i < row.length ? row[i] : ''],
      ];
      _formulas.clear();
      _cellError = null;
      _editorRevision++;
    });
    _publish();
  }

  Future<void> _pasteGrid() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || !text.contains(RegExp(r'[\t\n]'))) return;
    final parsed = text
        .trimRight()
        .split(RegExp(r'\r?\n'))
        .map((line) => line.split('\t'))
        .toList();
    final width = parsed.fold<int>(0, (n, row) => math.max(n, row.length));
    final targetRows = _selectedRow + parsed.length;
    final targetColumns = _selectedColumn + width;
    final resultingColumns = math.max(_columns.length, targetColumns);
    if (targetRows > _maxRows ||
        resultingColumns + _formulas.length + _overflowFormulas.length >
            _maxColumns) {
      setState(
        () => _cellError = _label('粘贴最多支持 $_maxRows 行和 $_maxColumns 列。'),
      );
      return;
    }
    setState(() {
      _recordUndo();
      while (_columns.length < targetColumns) {
        _columns.add(_nextSourceColumnName());
      }
      for (final row in _rows) {
        while (row.length < _columns.length) {
          row.add('');
        }
      }
      while (_rows.length < targetRows) {
        _rows.add(List.filled(_columns.length, ''));
      }
      for (var r = 0; r < parsed.length; r++) {
        for (var c = 0; c < parsed[r].length; c++) {
          final target = _selectedColumn + c;
          _rows[_selectedRow + r][target] = parsed[r][c];
        }
      }
      _editorRevision++;
    });
    _publish();
  }

  Future<void> _editFormula(String column) async {
    final controller = TextEditingController(text: _formulas[column]);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_label('列 $column 的公式')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: _label('例如：x^2 或 x^2+y^2')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_label('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(_label('应用')),
          ),
        ],
      ),
    );
    if (value == null) return;
    setState(() {
      _recordUndo();
      if (value.trim().isEmpty) {
        _formulas.remove(column);
      } else {
        _formulas[column] = value.trim();
      }
    });
    _publish();
  }

  void _updateSampling(String key, String text) {
    final value = double.tryParse(text);
    if (value == null || !value.isFinite) return;
    _recordUndo();
    setState(() {
      if (key == 'start') _start = value;
      if (key == 'end') _end = value;
      if (key == 'step') _step = value.abs().clamp(0.000001, 1e6);
    });
    _publish();
  }

  void _generateSamples() {
    if (!_start.isFinite ||
        !_end.isFinite ||
        !_step.isFinite ||
        _step <= 0 ||
        _end < _start) {
      setState(() => _cellError = _label('请输入有限范围和正数步长。'));
      return;
    }
    final intervals = (_end - _start) / _step;
    final maxIntervals = widget.mode == '3d'
        ? math.sqrt(_maxRows).floor() - 1
        : _maxRows - 1;
    if (!intervals.isFinite || intervals > maxIntervals) {
      setState(() => _cellError = _label('采样最多 $_maxRows 行，请增大步长。'));
      return;
    }
    final resultingColumns = <String>{..._columns, 'x', 'y'};
    if (widget.mode == '3d') resultingColumns.add('z');
    if (resultingColumns.length + _formulas.length + _overflowFormulas.length >
        _maxColumns) {
      setState(() => _cellError = _label('表格最多 $_maxColumns 列。'));
      return;
    }
    final count = intervals.floor() + 1;
    _recordUndo();
    setState(() {
      _overflowRawSources.clear();
      _overflowFormulas.clear();
      _cellError = null;
      if (!_columns.contains('x')) _columns.insert(0, 'x');
      if (!_columns.contains('y')) _columns.add('y');
      if (widget.mode == '3d' && !_columns.contains('z')) _columns.add('z');
      _rows = [
        for (var yi = 0; yi < (widget.mode == '3d' ? count : 1); yi++)
          for (var xi = 0; xi < count; xi++)
            [
              for (final column in _columns)
                column == 'x'
                    ? (_start + xi * _step).toString()
                    : column == 'y'
                    ? (widget.mode == '3d'
                          ? (_start + yi * _step).toString()
                          : '0')
                    : column == 'z'
                    ? '0'
                    : '',
            ],
      ];
      _editorRevision++;
    });
    _publish();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, bounds) => _buildTable(theme, bounds),
    );
  }

  Widget _buildTable(ThemeData theme, BoxConstraints bounds) {
    final height = bounds.maxHeight;
    final cs = theme.colorScheme;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final rowHeight = 33 * scale;
    final indexWidth = 42 * scale;
    final columnWidth = math.max(
      (bounds.maxWidth - 24 - indexWidth - 36) /
          (_columns.length + _formulas.length),
      (bounds.maxWidth < 320 ? 104 : 77) * scale,
    );
    final linked = _linkedFormulaColumns;
    Widget action(String name, IconData icon, VoidCallback? onPressed) =>
        IconButton(
          tooltip: _label(name),
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: cs.onSurfaceVariant,
          ),
        );
    DataColumn heading(String column, {bool computed = false}) => DataColumn(
      columnWidth: FixedColumnWidth(columnWidth),
      label: Expanded(
        child: Row(
          children: [
            const SizedBox(width: 28),
            Expanded(
              child: Tooltip(
                message: column,
                child: Text(
                  column,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: computed ? cs.primary : cs.onSurface),
                ),
              ),
            ),
            if (computed && linked.contains(column))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.link, size: 16, color: cs.primary),
              )
            else
              IconButton(
                tooltip: computed ? _label('编辑公式') : _label('删除 $column 列'),
                onPressed: computed
                    ? () => _editFormula(column)
                    : () => _deleteColumn(column),
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(32),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  computed ? Icons.edit : Icons.close,
                  size: 14,
                  color: computed ? cs.primary : cs.outline,
                ),
              ),
          ],
        ),
      ),
    );
    final result = evaluated;
    return Column(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: math.max(0.0, height - 16)),
          child: ListView(
            primary: false,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: math.max(0, bounds.maxWidth - 16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      action('添加行', Icons.add_box_outlined, _addRow),
                      action('添加列', Icons.view_column_outlined, _addColumn),
                      action('粘贴表格', Icons.content_paste, _pasteGrid),
                      action(
                        '导入 CSV 或 TSV',
                        Icons.file_open_outlined,
                        _importText,
                      ),
                      action('生成采样', Icons.auto_graph, _generateSamples),
                      action(
                        '撤销',
                        Icons.undo,
                        _undo.isEmpty ? null : _undoChange,
                      ),
                      action(
                        '重做',
                        Icons.redo,
                        _redo.isEmpty ? null : _redoChange,
                      ),
                      Tooltip(
                        message: _label('采样范围'),
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _showSampling = !_showSampling),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Row(
                            children: [
                              Text(_label('采样范围')),
                              Icon(
                                _showSampling
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_showSampling)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      for (final field in [
                        ('start', '开始', _start),
                        ('end', '结束', _end),
                        ('step', '步长', _step),
                      ])
                        Expanded(
                          child: _samplingField(field.$1, field.$2, field.$3),
                        ),
                    ],
                  ),
                ),
              if (_cellError != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      _cellError!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Scrollbar(
                child: SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowHeight: rowHeight + 1,
                      headingRowColor: WidgetStatePropertyAll(
                        cs.surfaceContainer,
                      ),
                      dataRowMinHeight: rowHeight,
                      dataRowMaxHeight: rowHeight,
                      horizontalMargin: 0,
                      columnSpacing: 0,
                      dividerThickness: 0,
                      border: TableBorder.all(
                        color: cs.outlineVariant,
                        width: 0.6,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      headingTextStyle: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      columns: [
                        DataColumn(
                          columnWidth: FixedColumnWidth(indexWidth),
                          headingRowAlignment: MainAxisAlignment.center,
                          label: const Text('#'),
                        ),
                        for (final column in _columns) heading(column),
                        for (final column in _computedColumns)
                          heading(column, computed: true),
                        const DataColumn(
                          columnWidth: FixedColumnWidth(36),
                          label: Text(''),
                        ),
                      ],
                      rows: [
                        for (var r = 0; r < _rows.length; r++)
                          DataRow(
                            cells: [
                              DataCell(
                                Center(
                                  child: Text(
                                    '${r + 1}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              for (var c = 0; c < _columns.length; c++)
                                DataCell(_sourceCell(theme, r, c)),
                              for (final column in _computedColumns)
                                DataCell(
                                  Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        result.rows[r].values[column]
                                                ?.toStringAsPrecision(6) ??
                                            '—',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: theme.colorScheme.primary,
                                              fontSize: 14,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                              DataCell(
                                IconButton(
                                  padding: EdgeInsets.zero,
                                  color: cs.outline,
                                  tooltip: _label('删除第 ${r + 1} 行'),
                                  onPressed: () => _deleteRow(r),
                                  icon: const Icon(
                                    Icons.remove_circle_outline,
                                    size: 18,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sourceCell(ThemeData theme, int r, int c) {
    final cs = theme.colorScheme;
    final text = _rows[r][c].trim();
    final invalid = text.isNotEmpty && double.tryParse(text) == null;
    final selected = r == _selectedRow && c == _selectedColumn;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(5),
      borderSide: invalid || selected
          ? BorderSide(color: invalid ? cs.error : cs.primary, width: 1.5)
          : BorderSide.none,
    );
    return Tooltip(
      message: invalid ? _label('请输入有效数字。') : '',
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (focused) {
          if (focused && !selected) {
            setState(() {
              _selectedRow = r;
              _selectedColumn = c;
            });
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: TextFormField(
            key: ValueKey('${widget.mode}:$_editorRevision:$r:$c'),
            initialValue: _rows[r][c],
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            textAlign: TextAlign.center,
            textAlignVertical: TextAlignVertical.center,
            textInputAction: TextInputAction.done,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 3,
                vertical: 5,
              ),
              filled: selected,
              fillColor: cs.primaryContainer,
              border: border,
              enabledBorder: border,
              focusedBorder: border,
            ),
            onFieldSubmitted: (value) {
              _rows[r][c] = value;
              _publish();
              if (r + 1 < _rows.length) FocusScope.of(context).nextFocus();
            },
            onChanged: (value) {
              if (_rows[r][c] != value) _recordUndo();
              setState(() => _rows[r][c] = value);
              _publish();
            },
          ),
        ),
      ),
    );
  }

  Widget _samplingField(String key, String label, double value) => SizedBox(
    width: 76,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: TextFormField(
        key: ValueKey(key),
        initialValue: value.toString(),
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        scrollPadding: const EdgeInsets.only(bottom: 140),
        style: const TextStyle(fontSize: 12),
        decoration: InputDecoration(labelText: _label(label), isDense: true),
        onChanged: (text) => _updateSampling(key, text),
        onFieldSubmitted: (text) => _updateSampling(key, text),
      ),
    ),
  );
}

class _WorksheetEdit {
  const _WorksheetEdit({
    required this.rowIds,
    required this.columns,
    required this.rows,
    required this.formulas,
    required this.overflowRawSources,
    required this.overflowFormulas,
    required this.start,
    required this.end,
    required this.step,
  });

  final List<int> rowIds;
  final List<String> columns;
  final List<List<String>> rows;
  final Map<String, String> formulas;
  final Map<String, List<String>> overflowRawSources;
  final Map<String, String> overflowFormulas;
  final double start;
  final double end;
  final double step;
}

/// Undo and redo stacks retained while a worksheet view is temporarily hidden.
class MathWorksheetHistory {
  final List<_WorksheetEdit> _undo = [];
  final List<_WorksheetEdit> _redo = [];

  /// Reserve user columns which can return through undo or redo.
  Iterable<String> get reservedColumns sync* {
    for (final edit in _undo.followedBy(_redo)) {
      yield* edit.columns;
      yield* edit.overflowRawSources.keys;
      yield* edit.formulas.keys;
      yield* edit.overflowFormulas.keys;
    }
  }

  /// Whether at least one worksheet edit can be undone.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether an undone worksheet edit can be restored.
  bool get canRedo => _redo.isNotEmpty;

  /// Clears history when a different document is restored.
  void clear() {
    _undo.clear();
    _redo.clear();
  }
}
