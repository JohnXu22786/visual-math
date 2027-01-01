import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/math_3d_tool.dart';
import 'math_tool_picker_grid.dart';

/// Inline 3D tool groups, instruction and command feedback.
///
/// The group chips and their tools remain visible together so construction and
/// editing commands take a direct selection without opening a second surface.
class Math3DToolbar extends StatefulWidget {
  final ConstructionTool activeTool;
  final String? instruction;
  final bool instructionIsResolved;
  final bool? labelsVisible;
  final ValueChanged<ConstructionTool> onToolSelected;
  final int polygonSides;
  final ValueChanged<int>? onPolygonSidesChanged;
  final String Function(String sourceText)? labelResolver;
  final bool useCompactGroupedEntries;

  const Math3DToolbar({
    super.key,
    required this.activeTool,
    this.instruction,
    this.instructionIsResolved = false,
    this.labelsVisible,
    required this.onToolSelected,
    this.polygonSides = 6,
    this.onPolygonSidesChanged,
    this.labelResolver,
    this.useCompactGroupedEntries = false,
  });

  @override
  State<Math3DToolbar> createState() => _Math3DToolbarState();
}

class _Math3DToolbarState extends State<Math3DToolbar> {
  late ToolGroup _group = ToolInfo.all[widget.activeTool]!.group;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _categoryController = ScrollController();
  String? _commandFeedback;
  Timer? _commandFeedbackTimer;
  bool? _feedbackExpectedLabelsVisible;
  bool _searchOpen = false;
  late final ValueNotifier<bool?> _labelsVisible = ValueNotifier(
    widget.labelsVisible,
  );

  @override
  void initState() {
    super.initState();
    _labelsVisible.addListener(_onLabelsVisibleChanged);
  }

  String label(String source) => widget.labelResolver?.call(source) ?? source;

  @override
  void didUpdateWidget(Math3DToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.labelsVisible != widget.labelsVisible) {
      final nextLabelsVisible = widget.labelsVisible;
      if (_feedbackExpectedLabelsVisible != null &&
          nextLabelsVisible != _feedbackExpectedLabelsVisible) {
        _commandFeedbackTimer?.cancel();
        _commandFeedbackTimer = null;
        _commandFeedback = null;
        _feedbackExpectedLabelsVisible = null;
      } else if (_feedbackExpectedLabelsVisible != null) {
        _commandFeedback = nextLabelsVisible == true ? '标签已显示' : '标签已隐藏';
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _labelsVisible.value = nextLabelsVisible;
      });
    }
    if (oldWidget.activeTool != widget.activeTool) {
      _clearCommandFeedback();
      if (!_groupTools(_group).contains(widget.activeTool)) {
        _group = ToolInfo.all[widget.activeTool]!.group;
      }
    }
  }

  @override
  void dispose() {
    _commandFeedbackTimer?.cancel();
    _labelsVisible.removeListener(_onLabelsVisibleChanged);
    _labelsVisible.dispose();
    _searchController.dispose();
    _categoryController.dispose();
    super.dispose();
  }

  void _onLabelsVisibleChanged() {
    if (mounted) setState(() {});
  }

  String _toolName(ConstructionTool tool) {
    if (tool == ConstructionTool.showHideLabels &&
        _labelsVisible.value != null) {
      return _labelsVisible.value! ? '隐藏标签' : '显示标签';
    }
    return ToolInfo.all[tool]!.name;
  }

  void _onToolSelected(ConstructionTool tool) {
    final info = ToolInfo.all[tool]!;
    if (info.behavior == ToolBehavior.command) {
      _commandFeedbackTimer?.cancel();
      final feedback = tool == ConstructionTool.showHideLabels
          ? '已请求切换标签显示'
          : info.tooltip;
      _feedbackExpectedLabelsVisible = tool == ConstructionTool.showHideLabels
          ? (_labelsVisible.value == null ? null : !_labelsVisible.value!)
          : null;
      setState(() {
        _commandFeedback = feedback;
        _group = ToolInfo.all[widget.activeTool]!.group;
      });
      _commandFeedbackTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) _clearCommandFeedback();
      });
    } else {
      _clearCommandFeedback();
      if (_searchOpen) {
        setState(() {
          _group = ToolInfo.all[tool]!.group;
          _searchOpen = false;
          _searchController.clear();
        });
      }
    }
    widget.onToolSelected(tool);
  }

  void _clearCommandFeedback() {
    _commandFeedbackTimer?.cancel();
    _commandFeedbackTimer = null;
    _feedbackExpectedLabelsVisible = null;
    if (_commandFeedback == null || !mounted) return;
    setState(() => _commandFeedback = null);
  }

  void _handleCategoryPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dx != 0 ||
        !_categoryController.hasClients) {
      return;
    }
    final position = _categoryController.position;
    final nextOffset = (position.pixels + event.scrollDelta.dy)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (nextOffset != position.pixels) _categoryController.jumpTo(nextOffset);
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (nextOffset != position.pixels) _categoryController.jumpTo(nextOffset);
    });
  }

  List<ConstructionTool> _visibleTools() {
    final query = _searchController.text.trim().toLowerCase();
    if (_searchOpen && query.isNotEmpty) {
      return [
        for (final info in ToolInfo.all.values)
          if (label(info.name).toLowerCase().contains(query) ||
              label(info.group.label).toLowerCase().contains(query) ||
              info.name.toLowerCase().contains(query) ||
              info.group.label.toLowerCase().contains(query))
            info.tool,
      ];
    }
    final entries = _groupTools(_group);
    return [
      ...entries,
      if (!entries.contains(widget.activeTool)) widget.activeTool,
    ];
  }

  List<ConstructionTool> _groupTools(ToolGroup group) =>
      widget.useCompactGroupedEntries
      ? ToolInfo.groupedEntries[group] ?? const []
      : group.tools;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = ToolInfo.all[widget.activeTool]!;
    final instruction = widget.instruction?.isNotEmpty == true
        ? widget.instruction!
        : active.tooltip;
    final items = _visibleTools();
    final content = Material(
      color: cs.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              onLongPress: () => _onToolSelected(ConstructionTool.move),
              child: Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                        children: [
                          TextSpan(
                            text: '${label(_group.label)} / ',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontWeight: FontWeight.normal,
                                ),
                          ),
                          TextSpan(text: label(active.name)),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: label(_searchOpen ? '关闭搜索' : '搜索工具'),
                    onPressed: () => setState(() {
                      _searchOpen = !_searchOpen;
                      _searchController.clear();
                    }),
                    icon: Icon(_searchOpen ? Icons.arrow_back : Icons.search),
                  ),
                ],
              ),
            ),
            if (widget.activeTool == ConstructionTool.regularPolygon)
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(label('边数：')),
                  DropdownButton<int>(
                    isDense: true,
                    value: widget.polygonSides,
                    items: [
                      for (var n = 3; n <= 12; n++)
                        DropdownMenuItem(value: n, child: Text('$n')),
                    ],
                    onChanged: widget.onPolygonSidesChanged == null
                        ? null
                        : (value) {
                            if (value != null) {
                              widget.onPolygonSidesChanged!(value);
                            }
                          },
                  ),
                ],
              ),
            if (_searchOpen)
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: label('搜索工具'),
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: label('清除'),
                          onPressed: () => setState(_searchController.clear),
                          icon: const Icon(Icons.clear),
                        ),
                ),
                onChanged: (_) => setState(() {}),
              )
            else
              Listener(
                onPointerSignal: _handleCategoryPointerSignal,
                child: SingleChildScrollView(
                  controller: _categoryController,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final group in ToolGroup.visible)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(label(group.label)),
                            selected: _group == group,
                            onSelected: (_) => setState(() => _group = group),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            MathToolPickerGrid<ConstructionTool>(
              items: items,
              selected: widget.activeTool,
              nameOf: _toolName,
              tooltipOf: (tool) => ToolInfo.all[tool]!.tooltip,
              iconOf: (tool) => ToolInfo.all[tool]!.iconData,
              labelResolver: widget.labelResolver,
              onSelected: _onToolSelected,
            ),
            if (widget.activeTool != ConstructionTool.move ||
                widget.instruction?.isNotEmpty == true)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                child: Text(
                  widget.instructionIsResolved &&
                          widget.instruction?.isNotEmpty == true
                      ? instruction
                      : label(instruction),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            if (_commandFeedback case final feedback?)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
                child: Text(
                  '${label('命令：')}${label(feedback)}',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: cs.primary),
                ),
              ),
          ],
        ),
      ),
    );
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxToolbarHeight = screenHeight < 420
        ? (screenHeight * .72).clamp(0.0, 104.0).toDouble()
        : screenHeight * .72;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxToolbarHeight),
      child: SingleChildScrollView(primary: false, child: content),
    );
  }
}
