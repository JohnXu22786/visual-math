part of 'main.dart';

class FilesPage extends StatelessWidget {
  const FilesPage({
    super.key,
    required this.documentStorage,
    this.isEnglish = false,
  });

  final MathDrawingStorage documentStorage;
  final bool isEnglish;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      top: true,
      bottom: false,
      child: _DrawingFileManager(
        showBackButton: ModalRoute.canPopOf(context) ?? false,
        documentStorage: documentStorage,
        isEnglish: isEnglish,
      ),
    ),
  );
}

class _DrawingFileManager extends StatefulWidget {
  const _DrawingFileManager({
    super.key,
    this.showBackButton = false,
    this.openDrawing,
    this.fileChanged,
    this.editingName,
    required this.documentStorage,
    this.isActive = true,
    this.isEnglish = false,
    this.mathematicalMode,
    this.onMathematicalModeChanged,
  });

  final MathDrawingStorage documentStorage;
  final bool showBackButton;
  final Future<void> Function(String?)? openDrawing;
  final void Function(String, String?)? fileChanged;
  final String? Function()? editingName;
  final bool isActive;
  final bool isEnglish;
  final bool? mathematicalMode;
  final ValueChanged<bool>? onMathematicalModeChanged;

  @override
  State<_DrawingFileManager> createState() => _DrawingFileManagerState();
}

class _DrawingFileManagerState extends State<_DrawingFileManager> {
  Future<List<String>>? _names;
  bool _busy = false;
  bool _grid = false;
  bool _descending = false;
  bool _selecting = false;
  final _search = TextEditingController();
  String? _revealedName;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _result;
  String get _query => _search.text.toLowerCase();
  final _searchFocus = FocusNode();
  final Set<String> _selectedNames = {};

  @override
  void initState() {
    super.initState();
    var previousText = _search.text;
    _search.addListener(() {
      if (_search.text == previousText) return;
      previousText = _search.text;
      _revealedName = null;
      _dismissResult();
    });
    if (widget.isActive) _refresh();
  }

  @override
  void didUpdateWidget(_DrawingFileManager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isActive) _searchFocus.unfocus();
    if (!widget.isActive ||
        oldWidget.documentStorage != widget.documentStorage) {
      _dismissResult();
    }
    if (oldWidget.documentStorage != widget.documentStorage) {
      _names = null;
      _clearSelection();
    }
    if (widget.isActive && (!oldWidget.isActive || _names == null)) {
      _refresh();
    }
  }

  void _dismissResult() {
    final result = _result;
    if (result == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_result == result) result.close();
    });
  }

  @override
  void dispose() {
    _dismissResult();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _refresh() {
    late final Future<List<String>> request;
    request = Future.sync(widget.documentStorage.listNames).then((items) {
      if (identical(_names, request) && _selecting) {
        if (items.isEmpty) {
          _clearSelection();
        } else {
          _selectedNames.retainAll(items.toSet());
        }
      }
      return items;
    });
    _names = request;
    // Retry can fail before FutureBuilder subscribes on the next frame.
    request.ignore();
  }

  String _text(String chinese, String english) =>
      widget.isEnglish ? english : chinese;

  void _showError(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open([String? name]) async {
    if (_busy) return;
    setState(() => _busy = true);
    FocusScope.of(context).unfocus();
    try {
      if (widget.openDrawing case final open?) {
        await open(name);
        return;
      }
      final storage = widget.documentStorage;
      final document = name == null ? null : await storage.load(name);
      if (!mounted || !widget.isActive || storage != widget.documentStorage) {
        return;
      }
      if (name != null && document == null) {
        _showError(
          _text(
            '找不到此绘图文件。请选择其他绘图。',
            'This drawing could not be found. Select another drawing.',
          ),
        );
        return;
      }
      final controller = MathDrawingController();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MathDrawingPage(
            controller: controller,
            initialDocument: document,
            documentStorage: storage,
            initialMathematicalMode: widget.mathematicalMode,
            onMathematicalModeChanged: widget.onMathematicalModeChanged,
            options: MathWorkspaceOptions(
              presentation: MathWorkspacePresentation(
                labels: widget.isEnglish
                    ? _englishAppWorkspaceLabels(
                        pageTitle: 'Drawing',
                        translate: _englishFileWorkspaceLabel,
                      )
                    : const MathWorkspaceLabels(),
              ),
            ),
          ),
        ),
      );
      if (mounted) setState(_refresh);
    } catch (error) {
      if (!mounted || !widget.isActive) return;
      // The decoder also uses these compatibility errors for invalid metadata.
      final message = switch (error) {
        FormatException(:final message)
            when message.startsWith('Unsupported .vm document version:') =>
          _text(_invalidVersion, _invalidVersionEn),
        FormatException(:final message)
            when message.startsWith(
              'This document requires unsupported features.',
            ) =>
          _text(_invalidFeatures, _invalidFeaturesEn),
        FormatException() => _text(
          '绘图文件格式无效或已损坏。请重新选择文件，或从备份恢复。',
          'The drawing format is invalid or damaged. Select another file or restore a backup.',
        ),
        _ => _text(
          '无法打开绘图。请重试，或选择其他绘图。',
          'Could not open the drawing. Try again or select another drawing.',
        ),
      };
      _showError(message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _fileDialog(
    BuildContext context, {
    required Widget title,
    required Widget content,
    required List<Widget> actions,
  }) {
    final view = MediaQuery.of(context);
    final height = view.size.height - view.viewInsets.vertical;
    return AlertDialog(
      scrollable: true,
      insetPadding: EdgeInsets.symmetric(
        horizontal: 40,
        vertical: height < 320 ? 8 : 24,
      ),
      title: title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          content,
          OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            children: actions,
          ),
        ],
      ),
    );
  }

  Future<void> _copyOrRename(String name, {required bool rename}) async {
    if (_busy) return;
    final storage = widget.documentStorage;
    final manager = storage.fileManagement;
    if (manager == null) return;
    setState(() => _busy = true);
    final form = GlobalKey<FormState>();
    var value = rename ? name : _text('$name 副本', '$name copy');
    final nameFocus = FocusNode();
    var saving = false;
    String? duplicateError;
    Future<void> submit(BuildContext dialog, StateSetter update) async {
      if (saving || !form.currentState!.validate()) return;
      final next = value.trim();
      if (!mounted ||
          storage != widget.documentStorage ||
          (rename && next == name)) {
        Navigator.pop(dialog);
        return;
      }
      update(() => saving = true);
      bool found;
      try {
        found = rename
            ? await manager.rename(name, next)
            : await manager.copy(name, next);
      } on DuplicateDrawingException {
        if (!dialog.mounted) return;
        if (!mounted || storage != widget.documentStorage) {
          Navigator.pop(dialog);
          return;
        }
        update(() {
          saving = false;
          duplicateError = _text(
            '同名绘图已存在。',
            'A drawing with that name already exists.',
          );
        });
        nameFocus.requestFocus();
        return;
      } catch (_) {
        if (dialog.mounted) Navigator.pop(dialog);
        if (mounted && storage == widget.documentStorage) {
          setState(_refresh);
          _showError(
            _text('操作未完成。', 'The file operation could not be completed.'),
          );
        }
        return;
      }
      if (dialog.mounted) Navigator.pop(dialog);
      if (!mounted || storage != widget.documentStorage) return;
      if (found && rename) widget.fileChanged?.call(name, next);
      setState(_refresh);
      if (!found) {
        _showError(_text('找不到此绘图文件。', 'This drawing could not be found.'));
      } else if (widget.isActive && !_matchesSearch(next)) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.removeCurrentSnackBar();
        final filter = _search.text;
        final result = messenger.showSnackBar(
          SnackBar(
            content: Text(
              rename
                  ? _text('已重命名为“$next”', 'Renamed to $next')
                  : _text('已复制为“$next”', 'Copied as $next'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            action: SnackBarAction(
              label: _text('显示', 'Show'),
              onPressed: () {
                if (!mounted ||
                    !widget.isActive ||
                    filter != _search.text ||
                    storage != widget.documentStorage) {
                  return;
                }
                _result = null;
                _search.text = next;
                _revealedName = next;
                setState(_clearSelection);
              },
            ),
          ),
        );
        _result = result;
        result.closed.then((_) {
          if (_result == result) _result = null;
        });
      }
    }

    final route = DialogRoute<void>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogContext, update) => PopScope(
          canPop: !saving,
          child: _fileDialog(
            dialogContext,
            title: Text(
              rename
                  ? _text('重命名绘图', 'Rename drawing')
                  : _text('复制绘图', 'Copy drawing'),
            ),
            content: Form(
              key: form,
              child: TextFormField(
                initialValue: value,
                focusNode: nameFocus,
                readOnly: saving,
                onFieldSubmitted: (_) => submit(dialogContext, update),
                onChanged: (text) {
                  value = text;
                  if (duplicateError != null) {
                    update(() => duplicateError = null);
                  }
                },
                validator: (text) => text == null || text.trim().isEmpty
                    ? _text('请输入绘图名称。', 'Enter a drawing name.')
                    : null,
                forceErrorText: duplicateError,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: _text('名称', 'Name'),
                  errorMaxLines: 4,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: Text(_text('取消', 'Cancel')),
              ),
              TextButton(
                onPressed: saving ? null : () => submit(dialogContext, update),
                child: Text(_text('确定', 'OK')),
              ),
            ],
          ),
        ),
      ),
    );
    try {
      await Navigator.of(context, rootNavigator: true).push(route);
      // The field still uses its focus node during the closing animation.
      await route.completed;
    } finally {
      nameFocus.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(List<String> names) async {
    if (_busy) return;
    final storage = widget.documentStorage;
    final manager = storage.fileManagement;
    if (manager == null) return;
    setState(() => _busy = true);
    final multiple = _selecting;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => _fileDialog(
          context,
          title: Text(
            multiple
                ? names.length == 1
                      ? _text('删除 1 个绘图？', 'Delete 1 drawing?')
                      : _text(
                          '删除 ${names.length} 个绘图？',
                          'Delete ${names.length} drawings?',
                        )
                : _text('删除绘图？', 'Delete drawing?'),
          ),
          content: multiple
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_text('删除后无法撤销。', 'This cannot be undone.')),
                    const SizedBox(height: 12),
                    for (final name in names) Text(name),
                  ],
                )
              : Text(
                  _text(
                    '确定删除“${names.single}”吗？此操作无法撤销。',
                    'Delete “${names.single}”? This cannot be undone.',
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_text('取消', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                _text('删除', 'Delete'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || storage != widget.documentStorage) {
        return;
      }
      final deletedNames = <String>[];
      for (final name in names) {
        try {
          await manager.delete(name);
          deletedNames.add(name);
          if (mounted) widget.fileChanged?.call(name, null);
        } catch (_) {
          // Keep failed drawings selected and finish the confirmed batch.
        }
      }
      if (!mounted || storage != widget.documentStorage) return;
      final failed = names.length - deletedNames.length;
      setState(() {
        if (failed > 0) {
          _selectedNames.removeAll(deletedNames);
        } else {
          _clearSelection();
        }
        _refresh();
      });
      if (failed > 0) {
        _showError(
          multiple
              ? _text(
                  '共 ${names.length} 个绘图，$failed 个删除失败。',
                  'Could not delete $failed of ${names.length} drawings.',
                )
              : _text('无法删除绘图。', 'Could not delete the drawing.'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearSelection() {
    _selecting = false;
    _selectedNames.clear();
  }

  void _cancelSelection() => setState(_clearSelection);

  void _startSelecting(String name) => setState(() {
    _searchFocus.unfocus();
    _selecting = true;
    _selectedNames.add(name);
  });

  void _toggleFile(String name) => setState(() {
    if (!_selectedNames.add(name)) _selectedNames.remove(name);
  });

  @override
  Widget build(BuildContext context) {
    if (_names == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return FutureBuilder<List<String>>(
      future: _names,
      builder: (context, snapshot) {
        final ready =
            snapshot.connectionState == ConnectionState.done &&
            !snapshot.hasError;
        final visible =
            (snapshot.data ?? const <String>[]).where(_matchesSearch).toList()
              ..sort((a, b) => _descending ? b.compareTo(a) : a.compareTo(b));
        final controls = _controls(ready ? visible : const []);
        return CustomScrollView(
          primary: false,
          slivers: [
            if (_selecting)
              PinnedHeaderSliver(
                child: Material(
                  color: theme.colorScheme.surface,
                  child: controls,
                ),
              )
            else
              SliverToBoxAdapter(child: controls),
            SliverToBoxAdapter(child: _searchBar()),
            _fileList(snapshot, visible),
          ],
        );
      },
    );
  }

  bool _matchesSearch(String name) => _revealedName != null
      ? name == _revealedName
      : name.toLowerCase().contains(_query);

  void _clearSearch() {
    _search.clear();
    setState(_clearSelection);
  }

  Widget _newDrawing(bool wide) {
    final label = _text('新建绘图', 'New drawing');
    final create = _busy ? null : _open;
    return Tooltip(
      message: label,
      child: wide
          ? FilledButton.icon(
              onPressed: create,
              icon: const _AddIcon(file: true),
              label: Text(label),
            )
          : SizedBox.square(
              dimension: 48,
              child: IconButton.filled(
                onPressed: create,
                icon: const _AddIcon(file: true),
              ),
            ),
    );
  }

  Widget _more(bool hasFiles) => PopupMenuButton<_FilesCommand>(
    tooltip: _text('更多', 'More'),
    enabled: !_busy,
    icon: const Icon(Icons.more_vert),
    onSelected: (command) => setState(() {
      switch (command) {
        case _FilesCommand.ascending:
          _descending = false;
        case _FilesCommand.descending:
          _descending = true;
        case _FilesCommand.view:
          _grid = !_grid;
        case _FilesCommand.refresh:
          _refresh();
        case _FilesCommand.select:
          _selecting = true;
      }
    }),
    itemBuilder: (_) => [
      CheckedPopupMenuItem(
        value: _FilesCommand.ascending,
        checked: !_descending,
        child: Text(_text('名称升序', 'Name ascending')),
      ),
      CheckedPopupMenuItem(
        value: _FilesCommand.descending,
        checked: _descending,
        child: Text(_text('名称降序', 'Name descending')),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: _FilesCommand.view,
        child: Text(
          _grid ? _text('列表视图', 'List view') : _text('网格视图', 'Grid view'),
        ),
      ),
      PopupMenuItem(
        value: _FilesCommand.refresh,
        child: Text(_text('刷新', 'Refresh')),
      ),
      if (widget.documentStorage.fileManagement != null)
        PopupMenuItem(
          enabled: hasFiles,
          value: _FilesCommand.select,
          child: Text(_text('选择', 'Select')),
        ),
    ],
  );

  Widget _controls(List<String> visible) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Row(
          children: [
            if (_selecting) ...[
              IconButton(
                tooltip: _text('取消选择', 'Cancel selection'),
                onPressed: _busy ? null : _cancelSelection,
                icon: const Icon(Icons.close),
              ),
              Expanded(
                child: Text(
                  _text(
                    '已选择 ${_selectedNames.length} 项',
                    '${_selectedNames.length} selected',
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: _text('全选', 'Select all'),
                onPressed: _busy || visible.isEmpty
                    ? null
                    : () => setState(() {
                        if (visible.every(_selectedNames.contains)) {
                          _selectedNames.removeAll(visible);
                        } else {
                          _selectedNames.addAll(visible);
                        }
                      }),
                icon: const Icon(Icons.select_all),
              ),
            ] else ...[
              if (widget.showBackButton)
                IconButton(
                  onPressed: _busy ? null : () => Navigator.maybePop(context),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const BackButtonIcon(),
                ),
              Expanded(
                child: Text(
                  _text('文件', 'Files'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              _newDrawing(
                MediaQuery.sizeOf(context).width -
                        (widget.showBackButton
                            ? kMinInteractiveDimension
                            : 0) >=
                    360 * MediaQuery.textScalerOf(context).scale(14) / 14,
              ),
              _more(visible.isNotEmpty),
            ],
          ],
        ),
      ),
      if (_selecting)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Center(
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: _selectedNames.isEmpty || _busy || visible.isEmpty
                  ? null
                  : () => _delete(_selectedNames.toList()),
              icon: const Icon(Icons.delete_outline),
              label: Text(_text('删除所选', 'Delete selected')),
            ),
          ),
        ),
    ],
  );

  Widget _searchBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
    child: SearchBar(
      controller: _search,
      focusNode: _searchFocus,
      trailing: [
        if (_query.isNotEmpty)
          IconButton(
            tooltip: _text('清除搜索', 'Clear search'),
            onPressed: _clearSearch,
            icon: const Icon(Icons.clear),
          ),
      ],
      leading: const Icon(Icons.search),
      hintText: _text('搜索绘图', 'Search drawings'),
      elevation: const WidgetStatePropertyAll(0),
      onChanged: (_) => setState(_clearSelection),
    ),
  );

  Widget _fileList(AsyncSnapshot<List<String>> snapshot, List<String> visible) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (snapshot.hasError) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _text(
                  '无法读取绘图列表。请返回后重试。',
                  'Could not load drawings. Please try again.',
                ),
              ),
              TextButton(
                onPressed: _busy ? null : () => setState(_refresh),
                child: Text(_text('重试', 'Retry')),
              ),
            ],
          ),
        ),
      );
    }
    if (visible.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _query.isEmpty ? Icons.folder_open_outlined : Icons.search_off,
                size: 48,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                _query.isEmpty
                    ? _text('还没有保存的绘图', 'No saved drawings yet')
                    : _text('没有匹配的绘图', 'No matching drawings'),
              ),
              if (_query.isEmpty)
                Text(
                  _text(
                    '点击上方的新建按钮开始绘图。',
                    'Use the New drawing button above to get started.',
                  ),
                  textAlign: TextAlign.center,
                )
              else
                TextButton(
                  onPressed: _clearSearch,
                  child: Text(_text('清除搜索', 'Clear search')),
                ),
            ],
          ),
        ),
      );
    }
    final textScale = MediaQuery.textScalerOf(context);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      sliver: _grid
          ? SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 240,
                mainAxisExtent:
                    160 +
                    4 * (textScale.scale(16) - 16).clamp(0.0, double.infinity),
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemCount: visible.length,
              itemBuilder: (context, index) => _fileItem(visible[index]),
            )
          : SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (context, index) => _fileItem(visible[index]),
            ),
    );
  }

  Widget _fileItem(String name) {
    final colors = Theme.of(context).colorScheme;
    final icon = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.functions, color: colors.onPrimaryContainer),
    );
    final canManage = widget.documentStorage.fileManagement != null;
    final actions = !canManage
        ? null
        : _selecting
        ? Checkbox(
            value: _selectedNames.contains(name),
            onChanged: _busy ? null : (_) => _toggleFile(name),
          )
        : PopupMenuButton<_FileAction>(
            enabled: !_busy,
            tooltip: _text('文件操作', 'File actions'),
            onSelected: (action) {
              switch (action) {
                case _FileAction.copy:
                  _copyOrRename(name, rename: false);
                case _FileAction.rename:
                  _copyOrRename(name, rename: true);
                case _FileAction.delete:
                  _delete([name]);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _FileAction.rename,
                child: Text(_text('重命名', 'Rename')),
              ),
              PopupMenuItem(
                value: _FileAction.copy,
                child: Text(_text('复制', 'Copy')),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _FileAction.delete,
                child: Text(
                  _text('删除', 'Delete'),
                  style: TextStyle(color: colors.error),
                ),
              ),
            ],
          );
    final subtitle = widget.editingName?.call() == name
        ? _text('正在编辑', 'Editing')
        : _text('数学绘图', 'Drawing');
    return Card(
      margin: _grid ? EdgeInsets.zero : const EdgeInsets.symmetric(vertical: 3),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        onTap: _busy
            ? null
            : () => _selecting ? _toggleFile(name) : _open(name),
        onLongPress: _busy || !canManage ? null : () => _startSelecting(name),
        child: _grid
            ? Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        icon,
                        const Spacer(),
                        if (actions != null) actions,
                      ],
                    ),
                    const Spacer(),
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              )
            : ListTile(
                leading: _selecting ? actions : icon,
                title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(subtitle),
                trailing: _selecting ? null : actions,
              ),
      ),
    );
  }
}

enum _FilesCommand { ascending, descending, view, refresh, select }

enum _FileAction { copy, rename, delete }

const _invalidVersion = '绘图文件的版本无效或不受支持。请使用兼容版本打开，或从备份恢复。';

const _invalidFeatures = '绘图文件的功能信息无效，或包含当前版本不支持的内容。请使用兼容版本打开，或从备份恢复。';

const _invalidVersionEn =
    'The drawing version is invalid or unsupported. Open it with a compatible version or restore a backup.';

const _invalidFeaturesEn =
    'The drawing has invalid or unsupported feature information. Open it with a compatible version or restore a backup.';

String _chineseFileWorkspaceLabel(String source) =>
    const {
      '此绘图文件版本暂不受支持。请使用兼容版本打开，或选择其他 .vm 文件。': _invalidVersion,
      '此绘图文件包含当前版本不支持的内容。请使用兼容版本打开，或选择其他 .vm 文件。': _invalidFeatures,
    }[source] ??
    source;

String _englishFileWorkspaceLabel(String source) =>
    const {
      '名称': 'Name',
      '继续': 'Continue',
      '保存': 'Save',
      '保存绘图': 'Save drawing',
      '请输入绘图名称后继续。': 'Enter a drawing name to continue.',
      '同名绘图已存在': 'Drawing already exists',
      '要覆盖“{name}”吗？': 'Replace “{name}”?',
      '覆盖': 'Replace',
      '有未保存的更改': 'Unsaved changes',
      '无法读取公式编辑器中的更改。要放弃更改，还是取消后重试？': 'Could not read the formula editor changes. Discard them or cancel and try again.',
      '绘图数据无法保存。要放弃更改，还是取消后继续编辑？': 'The drawing could not be saved. Discard the changes or cancel to keep editing.',
      '离开绘图前，如何处理当前更改？':
          'What would you like to do with your changes before leaving?',
      '打开其他绘图前，如何处理当前更改？': 'What would you like to do with your changes before opening another drawing?',
      '放弃': 'Discard',
      '打开绘图': 'Open drawing',
      '没有已保存的绘图': 'No saved drawings yet',
      '无法读取公式编辑器中的更改，请重试。':
          'Could not read the formula editor changes. Try again.',
      '绘图数据无效，无法保存。': 'The drawing data is invalid and could not be saved.',
      '无法保存绘图：{error}': 'Could not save the drawing: {error}',
      '无法读取绘图列表：{error}': 'Could not load drawings: {error}',
      '无法打开绘图：{error}': 'Could not open the drawing: {error}',
      '此绘图文件版本暂不受支持。请使用兼容版本打开，或选择其他 .vm 文件。': _invalidVersionEn,
      '此绘图文件包含当前版本不支持的内容。请使用兼容版本打开，或选择其他 .vm 文件。': _invalidFeaturesEn,
      '绘图文件格式无效或已损坏。请重新选择文件，或从备份恢复。': 'The drawing format is invalid or damaged. Select another file or restore a backup.',
    }[source] ??
    englishWorkspaceLabel(source);
