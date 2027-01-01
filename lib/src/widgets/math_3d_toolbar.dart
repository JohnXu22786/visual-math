import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/math_3d_tool.dart';

/// A single active-tool row opens the responsive 3D tool picker.
class Math3DToolbar extends StatefulWidget {
  final ConstructionTool activeTool;
  final String? instruction;
  final bool instructionIsResolved;
  final bool? labelsVisible;
  final ValueChanged<ConstructionTool> onToolSelected;
  final int polygonSides;
  final ValueChanged<int>? onPolygonSidesChanged;
  final String Function(String sourceText)? labelResolver;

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
  });

  @override
  State<Math3DToolbar> createState() => _Math3DToolbarState();
}

class _Math3DToolbarState extends State<Math3DToolbar> {
  late ToolGroup _group = ToolInfo.all[widget.activeTool]!.group;
  String? _commandFeedback;
  Timer? _commandFeedbackTimer;
  bool? _feedbackExpectedLabelsVisible;
  late final ValueNotifier<bool?> _labelsVisible = ValueNotifier(
    widget.labelsVisible,
  );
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
      _commandFeedbackTimer?.cancel();
      _commandFeedbackTimer = null;
      _commandFeedback = null;
      _feedbackExpectedLabelsVisible = null;
      if (!_group.tools.contains(widget.activeTool)) {
        final newGroup = ToolInfo.all[widget.activeTool]!.group;
        _group = newGroup;
      }
    }
  }

  @override
  void dispose() {
    _commandFeedbackTimer?.cancel();
    _labelsVisible.dispose();
    super.dispose();
  }

  ToolGroup get _activeToolGroup => _group.tools.contains(widget.activeTool)
      ? _group
      : ToolInfo.all[widget.activeTool]!.group;

  Future<void> _openToolPicker() async {
    final picker = _ToolPickerDialog(
      activeTool: widget.activeTool,
      initialGroup: _activeToolGroup,
      labelsVisible: _labelsVisible,
      labelResolver: widget.labelResolver,
    );
    final selected = await showDialog<(ToolGroup, ConstructionTool)>(
      context: context,
      useSafeArea: true,
      builder: (_) => picker,
    );
    if (selected != null && mounted) {
      final isCommand =
          ToolInfo.all[selected.$2]!.behavior == ToolBehavior.command;
      if (!isCommand) {
        setState(() => _group = selected.$1);
      }
      _onToolSelected(selected.$2);
    }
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
      setState(() => _commandFeedback = feedback);
      _commandFeedbackTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) _clearCommandFeedback();
      });
    } else {
      _clearCommandFeedback();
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = ToolInfo.all[widget.activeTool]!;
    final group = _activeToolGroup;
    final instruction = widget.instruction?.isNotEmpty == true
        ? widget.instruction!
        : active.tooltip;
    String label(String source) => widget.labelResolver?.call(source) ?? source;
    final content = LayoutBuilder(
      builder: (context, toolbarBounds) {
        final tightToolbar = toolbarBounds.maxWidth < 420;
        return Material(
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: tightToolbar
                ? const EdgeInsets.fromLTRB(4, 4, 4, 2)
                : const EdgeInsets.fromLTRB(8, 6, 8, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  button: true,
                  label:
                      '${label(active.name)}, ${label(group.label)}, ${label('选择工具')}',
                  child: Tooltip(
                    message: label('选择工具'),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPress: () => _onToolSelected(ConstructionTool.move),
                      child: OutlinedButton(
                        onPressed: _openToolPicker,
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size(0, tightToolbar ? 44 : 48),
                          padding: EdgeInsets.symmetric(
                            horizontal: tightToolbar ? 4 : 10,
                            vertical: tightToolbar ? 0 : 4,
                          ),
                          alignment: Alignment.centerLeft,
                          side: BorderSide(color: cs.outlineVariant),
                        ),
                        child: LayoutBuilder(
                          builder: (context, bounds) {
                            final compact =
                                tightToolbar || bounds.maxWidth < 80;
                            final textReservation = compact ? 34.0 : 88.0;
                            final textStyle = Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(
                                  color: cs.primary,
                                  fontWeight: FontWeight.w600,
                                );
                            final combined =
                                '${label(group.label)} / ${label(active.name)}';
                            final painter =
                                TextPainter(
                                  text: TextSpan(
                                    text: combined,
                                    style: textStyle,
                                  ),
                                  textDirection: Directionality.of(context),
                                  textScaler: MediaQuery.textScalerOf(context),
                                  maxLines: 1,
                                )..layout(
                                  maxWidth: (bounds.maxWidth - textReservation)
                                      .clamp(0.0, double.infinity),
                                );
                            final showCategory =
                                painter.didExceedMaxLines == false &&
                                painter.width <=
                                    bounds.maxWidth - textReservation;
                            painter.dispose();
                            return Row(
                              children: [
                                Icon(
                                  active.iconData,
                                  color: cs.primary,
                                  size: compact ? 14 : 24,
                                ),
                                SizedBox(width: compact ? 2 : 12),
                                Expanded(
                                  child: showCategory
                                      ? Text.rich(
                                          TextSpan(
                                            style: textStyle,
                                            children: [
                                              TextSpan(
                                                text:
                                                    '${label(group.label)} / ',
                                                style: textStyle?.copyWith(
                                                  color: cs.onSurfaceVariant,
                                                  fontWeight: FontWeight.normal,
                                                ),
                                              ),
                                              TextSpan(
                                                text: label(active.name),
                                              ),
                                            ],
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        )
                                      : Text(
                                          label(active.name),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: textStyle,
                                        ),
                                ),
                                SizedBox(width: compact ? 2 : 8),
                                Icon(
                                  Icons.expand_more,
                                  size: compact ? 14 : 24,
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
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
                        iconSize: tightToolbar ? 16 : 24,
                        padding: EdgeInsets.zero,
                        value: widget.polygonSides,
                        items: [
                          for (var n = 3; n <= 12; n++)
                            DropdownMenuItem(value: n, child: Text('$n')),
                        ],
                        onChanged: widget.onPolygonSidesChanged == null
                            ? null
                            : (value) {
                                if (value != null)
                                  widget.onPolygonSidesChanged!(value);
                              },
                      ),
                    ],
                  ),
                if (widget.activeTool != ConstructionTool.move ||
                    widget.instruction?.isNotEmpty == true)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      tightToolbar ? 2 : 6,
                      tightToolbar ? 0 : 4,
                      tightToolbar ? 2 : 6,
                      0,
                    ),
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
      },
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportMaxHeight = MediaQuery.sizeOf(context).height * .45;
        final textScaler = MediaQuery.textScalerOf(context)
            .clamp(maxScaleFactor: 2.8);
        final availableHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight.clamp(0.0, viewportMaxHeight).toDouble()
            : viewportMaxHeight;
        final maxHeight = availableHeight < 120
            ? availableHeight.clamp(0.0, 80.0).toDouble()
            : availableHeight;
        return Transform.scale(
          scale: maxHeight < 100 ? .95 : 1,
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              primary: false,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: content,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ToolPickerDialog extends StatefulWidget {
  final ConstructionTool activeTool;
  final ToolGroup initialGroup;
  final ValueListenable<bool?> labelsVisible;
  final String Function(String sourceText)? labelResolver;

  const _ToolPickerDialog({
    required this.activeTool,
    required this.initialGroup,
    required this.labelsVisible,
    this.labelResolver,
  });

  @override
  State<_ToolPickerDialog> createState() => _ToolPickerDialogState();
}

class _ToolPickerDialogState extends State<_ToolPickerDialog> {
  late ToolGroup _group = widget.initialGroup;
  final ScrollController _categoryController = ScrollController();
  final ScrollController _contentController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  bool _searchOpen = false;
  final GlobalKey _selectedGroupKey = GlobalKey();
  final GlobalKey _selectedToolKey = GlobalKey();
  bool? _isPortrait;

  String label(String source) => widget.labelResolver?.call(source) ?? source;

  @override
  void initState() {
    super.initState();
    widget.labelsVisible.addListener(_onLabelsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealActiveChoices();
    });
  }

  void _onLabelsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(_ToolPickerDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.labelsVisible != widget.labelsVisible) {
      oldWidget.labelsVisible.removeListener(_onLabelsChanged);
      widget.labelsVisible.addListener(_onLabelsChanged);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isPortrait =
        MediaQuery.sizeOf(context).height >= MediaQuery.sizeOf(context).width;
    if (_isPortrait != null && _isPortrait != isPortrait) {
      // The sheet/dialog subtree is replaced at the orientation breakpoint.
      // Reveal the active choices after the replacement scroll views attach.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealActiveChoices();
      });
    }
    _isPortrait = isPortrait;
  }

  void _handleCategoryPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dx != 0 ||
        !_categoryController.hasClients) {
      return;
    }
    final position = _categoryController.position;
    final nextOffset = event.scrollDelta.dy == 0
        ? position.pixels
        : (position.pixels + event.scrollDelta.dy)
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble();
    // Claim vertical wheel events over the categories even at either extent,
    // so they do not bubble into the picker's vertical tool list.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (nextOffset != position.pixels) {
        _categoryController.jumpTo(nextOffset);
      }
    });
  }

  void _revealActiveChoices() {
    if (!mounted) return;
    final groupContext = _selectedGroupKey.currentContext;
    if (groupContext != null && _categoryController.hasClients) {
      final renderObject = groupContext.findRenderObject();
      if (renderObject != null) {
        unawaited(
          _categoryController.position.ensureVisible(
            renderObject,
            alignment: 0.5,
            duration: const Duration(milliseconds: 180),
          ),
        );
      }
    }
    final toolContext = _selectedToolKey.currentContext;
    if (toolContext != null) {
      unawaited(
        Scrollable.ensureVisible(
          toolContext,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          duration: const Duration(milliseconds: 180),
        ),
      );
    }
  }

  @override
  void dispose() {
    widget.labelsVisible.removeListener(_onLabelsChanged);
    _categoryController.dispose();
    _contentController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final media = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final query = _searchController.text.trim().toLowerCase();
    final searching = _searchOpen && query.isNotEmpty;
    final visibleTools = searching
        ? ToolInfo.all.values
              .where((info) {
                final translatedName = label(info.name).toLowerCase();
                final translatedGroup = label(info.group.label).toLowerCase();
                return translatedName.contains(query) ||
                    translatedGroup.contains(query) ||
                    info.name.toLowerCase().contains(query) ||
                    info.group.label.toLowerCase().contains(query);
              })
              .map((info) => info.tool)
              .toList()
        : _group.tools;
    final labelsVisible = widget.labelsVisible.value;
    final isPortrait = media.height >= media.width;
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: isPortrait ? double.infinity : 760,
        maxHeight: media.height * (isPortrait ? 0.78 : 0.9),
      ),
      child: SingleChildScrollView(
        controller: _contentController,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label('选择工具'),
                      style: Theme.of(context).textTheme.titleMedium,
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
                  IconButton(
                    tooltip: label('关闭'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if (_searchOpen)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    controller: _searchController,
                    autofocus: true,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: label('搜索工具'),
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: label('清除'),
                              onPressed: () =>
                                  setState(_searchController.clear),
                              icon: const Icon(Icons.clear),
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              if (!_searchOpen)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label(_group.label),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontSize: 15,
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              if (!_searchOpen)
                Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerSignal: _handleCategoryPointerSignal,
                  child: SingleChildScrollView(
                    controller: _categoryController,
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final group in ToolGroup.visible)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              key: group == _group ? _selectedGroupKey : null,
                              label: Text(label(group.label)),
                              selected: _group == group,
                              selectedColor: cs.primaryContainer,
                              labelStyle: TextStyle(
                                color: _group == group
                                    ? cs.onPrimaryContainer
                                    : cs.onSurfaceVariant,
                              ),
                              onSelected: (_) => setState(() {
                                _group = group;
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (_contentController.hasClients) {
                                    _contentController.jumpTo(0);
                                  }
                                });
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final minCellWidth = 84 * scale.clamp(1, 1.8);
                  final columns = (constraints.maxWidth / minCellWidth)
                      .floor()
                      .clamp(2, 6);
                  final tools = visibleTools;
                  final cellWidth = (constraints.maxWidth / columns).toDouble();
                  final minCellHeight = (80 * scale.clamp(1, 1.4)).toDouble();
                  if (tools.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(child: Text(label('没有匹配的工具'))),
                    );
                  }
                  return Wrap(
                    children: [
                      for (final tool in tools)
                        SizedBox(
                          width: cellWidth,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: minCellHeight,
                              ),
                              child: SizedBox(
                                width: double.infinity,
                                child: _ToolButton(
                                  key: tool == widget.activeTool
                                      ? _selectedToolKey
                                      : null,
                                  info: ToolInfo.all[tool]!,
                                  selected: tool == widget.activeTool,
                                  iconData:
                                      tool == ConstructionTool.showHideLabels
                                      ? (labelsVisible == null
                                            ? null
                                            : (labelsVisible
                                                  ? Icons.label_outline
                                                  : Icons.label_off_outlined))
                                      : null,
                                  nameOverride:
                                      tool == ConstructionTool.showHideLabels
                                      ? (labelsVisible == null
                                            ? null
                                            : (labelsVisible ? '隐藏标签' : '显示标签'))
                                      : null,
                                  colorScheme: cs,
                                  labelResolver: widget.labelResolver,
                                  compact: true,
                                  onPressed: () =>
                                      Navigator.pop(context, (_group, tool)),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (isPortrait) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: media.width,
          child: Material(
            color: cs.surfaceContainerHigh,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: content,
          ),
        ),
      );
    }
    return Dialog(insetPadding: const EdgeInsets.all(12), child: content);
  }
}

class _ToolButton extends StatelessWidget {
  final ToolInfo info;
  final bool selected;
  final ColorScheme colorScheme;
  final IconData? iconData;
  final String? nameOverride;
  final VoidCallback onPressed;
  final String Function(String sourceText)? labelResolver;
  final bool compact;

  const _ToolButton({
    super.key,
    required this.info,
    required this.selected,
    required this.colorScheme,
    required this.onPressed,
    this.iconData,
    this.nameOverride,
    this.labelResolver,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: labelResolver?.call(info.tooltip) ?? info.tooltip,
      child: Semantics(
        selected: selected,
        button: true,
        label:
            labelResolver?.call(nameOverride ?? info.name) ??
            nameOverride ??
            info.name,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: Size(compact ? 0 : 112, compact ? 80 : 72),
            maximumSize: Size(compact ? double.infinity : 112, double.infinity),
            padding: EdgeInsets.zero,
            foregroundColor: selected
                ? colorScheme.onPrimaryContainer
                : colorScheme.onSurface,
            backgroundColor: selected
                ? colorScheme.secondaryContainer
                : colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          onPressed: onPressed,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(iconData ?? info.iconData, size: 24),
              const SizedBox(height: 4),
              Text(
                labelResolver?.call(nameOverride ?? info.name) ??
                    nameOverride ??
                    info.name,
                textAlign: TextAlign.center,
                maxLines: compact ? 2 : null,
                overflow: compact ? TextOverflow.ellipsis : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
