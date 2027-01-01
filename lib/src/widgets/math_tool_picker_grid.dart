import 'package:flutter/material.dart';

import '../models/math_2d_tool.dart';

/// Shared compact grid for typed tool IDs and wired canvas actions.
class MathToolPickerGrid<T> extends StatelessWidget {
  const MathToolPickerGrid({
    super.key,
    required this.items,
    required this.selected,
    required this.nameOf,
    required this.tooltipOf,
    required this.iconOf,
    required this.onSelected,
    this.labelResolver,
    this.columns,
    this.selectedKey,
  });

  final List<T> items;
  final T? selected;
  final String Function(T item) nameOf;
  final String Function(T item) tooltipOf;
  final IconData Function(T item) iconOf;
  final ValueChanged<T> onSelected;
  final String Function(String sourceText)? labelResolver;
  final int? columns;
  final GlobalKey? selectedKey;

  String _label(String source) => labelResolver?.call(source) ?? source;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.8);
      final count =
          columns ?? (constraints.maxWidth / (84 * scale)).floor().clamp(2, 6);
      final width = constraints.maxWidth / count;
      return Wrap(
        children: [
          for (final item in items)
            SizedBox(
              width: width,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Tooltip(
                  message: _label(tooltipOf(item)),
                  child: Semantics(
                    key: item == selected ? selectedKey : null,
                    button: true,
                    selected: item == selected,
                    label: _label(nameOf(item)),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 80),
                        maximumSize: const Size(
                          double.infinity,
                          double.infinity,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 4,
                        ),
                        foregroundColor: item == selected
                            ? Theme.of(context).colorScheme.onSecondaryContainer
                            : Theme.of(context).colorScheme.onSurface,
                        backgroundColor: item == selected
                            ? Theme.of(context).colorScheme.secondaryContainer
                            : Theme.of(context).colorScheme.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      onPressed: () => onSelected(item),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(iconOf(item), size: 24),
                          const SizedBox(height: 4),
                          Text(
                            _label(nameOf(item)),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Searchable, wire-filtered 2D construction catalog for construction units.
class Math2DToolCatalogPicker extends StatefulWidget {
  const Math2DToolCatalogPicker({
    super.key,
    required this.selected,
    required this.onSelected,
    this.labelResolver,
  });

  final Math2DToolId? selected;
  final ValueChanged<Math2DToolId> onSelected;
  final String Function(String sourceText)? labelResolver;

  @override
  State<Math2DToolCatalogPicker> createState() =>
      _Math2DToolCatalogPickerState();
}

class _Math2DToolCatalogPickerState extends State<Math2DToolCatalogPicker> {
  final TextEditingController _searchController = TextEditingController();
  Math2DToolGroup _group = Math2DToolGroup.basic;
  bool _searchOpen = false;

  String _label(String source) => widget.labelResolver?.call(source) ?? source;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Math2DToolCatalog.wiredIds.isEmpty) return const SizedBox.shrink();
    final query = _searchController.text;
    final tools = _searchOpen && query.trim().isNotEmpty
        ? Math2DToolCatalog.search(query, labelResolver: widget.labelResolver)
        : Math2DToolCatalog.forGroup(
            _group,
            labelResolver: widget.labelResolver,
            query: _searchOpen ? query : '',
          );
    final selected = widget.selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _label(_searchOpen ? '选择工具' : _group.label),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: 15,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            IconButton(
              tooltip: _label(_searchOpen ? '关闭搜索' : '搜索工具'),
              onPressed: () => setState(() {
                _searchOpen = !_searchOpen;
                _searchController.clear();
              }),
              icon: Icon(_searchOpen ? Icons.arrow_back : Icons.search),
            ),
          ],
        ),
        if (_searchOpen)
          TextField(
            controller: _searchController,
            decoration: InputDecoration(
              isDense: true,
              hintText: _label('搜索工具'),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: _label('清除'),
                      onPressed: () => setState(_searchController.clear),
                      icon: const Icon(Icons.clear),
                    ),
            ),
            onChanged: (_) => setState(() {}),
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final group in Math2DToolGroup.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(_label(group.label)),
                      selected: _group == group,
                      onSelected: (_) => setState(() => _group = group),
                    ),
                  ),
              ],
            ),
          ),
        if (tools.isNotEmpty)
          MathToolPickerGrid<Math2DToolId>(
            items: [for (final tool in tools) tool.id],
            selected: selected,
            nameOf: (tool) => Math2DToolCatalog.all[tool]!.name,
            tooltipOf: (tool) => Math2DToolCatalog.all[tool]!.steps.isEmpty
                ? Math2DToolCatalog.all[tool]!.name
                : Math2DToolCatalog.all[tool]!.steps.first.prompt,
            iconOf: (tool) => Math2DToolCatalog.all[tool]!.icon,
            labelResolver: widget.labelResolver,
            onSelected: widget.onSelected,
          ),
      ],
    );
  }
}
