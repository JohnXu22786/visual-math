import 'package:flutter/material.dart';

import '../models/math_2d_tool.dart';
import 'math_tool_icon.dart';

/// Shared construction catalog. Group names are stable source strings so a
/// locale change never discards a collapsed section or aliases two sections.
class MathToolPickerGrid<T extends Enum> extends StatefulWidget {
  const MathToolPickerGrid({
    super.key,
    required this.groups,
    required this.selected,
    required this.nameOf,
    required this.tooltipOf,
    required this.iconOf,
    required this.onSelected,
    this.labelResolver,
    this.controls,
    this.keepQuery,
    this.searchAlias,
  });

  final Map<String, List<T>> groups;
  final T? selected;
  final String Function(T) nameOf;
  final String Function(T) tooltipOf;
  final IconData Function(T) iconOf;
  final ValueChanged<T> onSelected;
  final String Function(String)? labelResolver;
  final Widget? controls;
  final bool Function(T)? keepQuery;
  final String Function(T)? searchAlias;

  @override
  State<MathToolPickerGrid<T>> createState() => _PickerState<T>();
}

class _PickerState<T extends Enum> extends State<MathToolPickerGrid<T>> {
  final _search = TextEditingController();
  final _searchField = GlobalKey();
  final _scroll = ScrollController();
  final _collapsed = <String>{};
  final _headers = <String, GlobalKey>{};
  final _selected = GlobalKey();
  String? _source;
  String? _lastGroup;
  double? _width;

  String label(String source) => widget.labelResolver?.call(source) ?? source;

  @override
  void initState() {
    super.initState();
    _revealSelection();
  }

  @override
  void didUpdateWidget(MathToolPickerGrid<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) _revealSelection();
  }

  void _revealSelection() {
    if (widget.selected == null) return;
    if (widget.groups[_source]?.contains(widget.selected) != true) {
      _source = widget.groups.keys
          .where((g) => widget.groups[g]!.contains(widget.selected))
          .firstOrNull;
    }
    _collapsed.remove(_source);
    _lastGroup = null;
    _reveal(_selected, alignment: .5);
  }

  void _reveal(GlobalKey key, {double alignment = 0}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key.currentContext?.findRenderObject();
      if (mounted && target != null && _scroll.hasClients) {
        _scroll.position.ensureVisible(target, alignment: alignment);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _filter(String value) {
    setState(() {});
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _jump(String group) {
    FocusScope.of(context).unfocus();
    setState(() {
      _search.clear();
      _collapsed.remove(group);
    });
    _lastGroup = group;
    _reveal(_headers.putIfAbsent(group, GlobalKey.new));
  }

  Widget _searchBar(BuildContext context, double width) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 2),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: label('搜索工具'),
              child: TextField(
                key: _searchField,
                controller: _search,
                style: Theme.of(context).textTheme.bodyMedium,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: cs.surfaceContainer,
                  border: const OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.all(Radius.circular(32)),
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  prefixIcon: const Icon(Icons.search, size: 20),
                  hintText: label('搜索工具'),
                  hintMaxLines: 1,
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: label('清除'),
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _search.clear();
                            _filter('');
                          },
                        ),
                ),
                onChanged: _filter,
              ),
            ),
          ),
          const SizedBox(width: 16),
          PopupMenuButton<String>(
            tooltip: label('分组'),
            onSelected: _jump,
            itemBuilder: (_) => [
              for (final group in widget.groups.keys)
                PopupMenuItem(value: group, child: Text(label(group))),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.format_list_bulleted, color: cs.primary, size: 20),
                  if (MediaQuery.textScalerOf(context).scale(14) <= 19 &&
                      width >= 320) ...[
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 58),
                      child: Text(
                        label('分组'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(color: cs.primary),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(
    BuildContext context,
    String group,
    List<T> items,
    bool searching,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final expanded = searching || !_collapsed.contains(group);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!searching)
          Semantics(
            key: _headers.putIfAbsent(group, GlobalKey.new),
            button: true,
            expanded: expanded,
            child: InkWell(
              onTap: () => setState(() {
                _lastGroup = group;
                if (!_collapsed.add(group)) _collapsed.remove(group);
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label(group),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: cs.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      color: cs.onSurfaceVariant,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (expanded)
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
              final count = (constraints.maxWidth / (76 * scale.clamp(1, 2.5)))
                  .floor()
                  .clamp(1, 8);
              return Wrap(
                children: [
                  for (final item in items)
                    SizedBox(
                      width: constraints.maxWidth / count,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 2,
                        ),
                        child: _tile(context, item, group, searching),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _tile(BuildContext context, T item, String group, bool searching) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final selected = item == widget.selected;
    final name = label(widget.nameOf(item));
    return Tooltip(
      message: label(widget.tooltipOf(item)),
      child: Semantics(
        key: selected && (searching || group == _source) ? _selected : null,
        selected: selected,
        button: true,
        label: name,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 60),
            visualDensity: VisualDensity.standard,
            padding: const EdgeInsets.symmetric(vertical: 4),
            foregroundColor: selected ? cs.primary : cs.onSurface,
            backgroundColor: selected ? cs.secondaryContainer : null,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed: () {
            if (widget.keepQuery?.call(item) != true) _source = group;
            if (searching && widget.keepQuery?.call(item) != true) {
              FocusScope.of(context).unfocus();
              setState(() {
                _search.clear();
                _collapsed.remove(group);
              });
              _reveal(_selected, alignment: .5);
            }
            widget.onSelected(item);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MathToolIcon(id: item.name, fallback: widget.iconOf(item)),
              const SizedBox(height: 3),
              Text(
                name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: selected ? cs.primary : cs.onSurface,
                  fontSize: name.runes.length >= 6 ? 11.25 : 12,
                  letterSpacing: 0,
                  fontWeight: selected ? FontWeight.bold : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    bool matches(String text) =>
        text.toLowerCase().contains(query) ||
        label(text).toLowerCase().contains(query);
    final seen = <T>{};
    final groups = <String, List<T>>{};
    for (final entry in widget.groups.entries) {
      final items = query.isEmpty
          ? entry.value
          : [
              for (final item in entry.value)
                if ((matches(entry.key) ||
                        matches(widget.nameOf(item)) ||
                        (widget.searchAlias != null &&
                            matches(widget.searchAlias!(item)))) &&
                    seen.add(item))
                  item,
            ];
      if (items.isNotEmpty) groups[entry.key] = items;
    }
    return LayoutBuilder(
      builder: (context, box) {
        if (_width != null && _width != box.maxWidth && query.isEmpty) {
          _reveal(_headers[_lastGroup] ?? _selected, alignment: .5);
        }
        _width = box.maxWidth;
        final bar = _searchBar(context, box.maxWidth);
        final pin =
            box.maxHeight >= 100 + MediaQuery.textScalerOf(context).scale(14) &&
            box.hasBoundedHeight;
        final list = SingleChildScrollView(
          controller: _scroll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!pin) bar,
              if (!pin && widget.controls != null) widget.controls!,
              if (groups.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(label('未找到工具'), textAlign: TextAlign.center),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: Column(
                  children: [
                    for (final entry in groups.entries) ...[
                      if (query.isEmpty && entry.key != groups.keys.first)
                        const Divider(indent: 5, endIndent: 5, height: 1),
                      _section(
                        context,
                        entry.key,
                        entry.value,
                        query.isNotEmpty,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
        return pin
            ? Column(
                children: [
                  bar,
                  if (widget.controls != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: box.maxHeight * .32,
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        child: widget.controls,
                      ),
                    ),
                  Expanded(child: list),
                ],
              )
            : list;
      },
    );
  }
}

class Math2DToolCatalogPicker extends StatelessWidget {
  const Math2DToolCatalogPicker({
    super.key,
    required this.selected,
    required this.onSelected,
    this.labelResolver,
    this.controls,
    this.shortcuts = const {},
  });
  final Math2DToolId? selected;
  final ValueChanged<Math2DToolId> onSelected;
  final String Function(String)? labelResolver;
  final Widget? controls;
  final Map<Math2DToolId, (String, IconData)> shortcuts;

  @override
  Widget build(BuildContext context) {
    final all = Math2DToolCatalog.all;
    const leadingGroups = {
      Math2DToolGroup.basic,
      Math2DToolGroup.edit,
      Math2DToolGroup.points,
    };
    String name(Math2DToolId id) => shortcuts[id]?.$1 ?? all[id]!.name;
    return MathToolPickerGrid<Math2DToolId>(
      groups: {
        for (final group in {...leadingGroups, ...Math2DToolGroup.values})
          group.label: [
            for (final tool in Math2DToolCatalog.forGroup(group)) tool.id,
          ],
        if (shortcuts.isNotEmpty) '快捷操作': shortcuts.keys.toList(),
      },
      selected: selected,
      onSelected: onSelected,
      labelResolver: labelResolver,
      controls: controls,
      nameOf: name,
      tooltipOf: (id) => all[id]?.steps.firstOrNull?.prompt ?? name(id),
      iconOf: (id) => shortcuts[id]?.$2 ?? all[id]!.icon,
    );
  }
}
