import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/math_3d_tool.dart';
import 'math_ui_tokens.dart';

/// The 3D toolbox keeps categories in a horizontal strip and scrolls long tool
/// rows horizontally on touch, trackpad, and mouse wheel input.
class Math3DToolbar extends StatefulWidget {
  final ConstructionTool activeTool;
  final String? instruction;
  final bool instructionIsResolved;
  final ValueChanged<ConstructionTool> onToolSelected;
  final int polygonSides;
  final ValueChanged<int>? onPolygonSidesChanged;
  final String Function(String sourceText)? labelResolver;

  const Math3DToolbar({
    super.key,
    required this.activeTool,
    this.instruction,
    this.instructionIsResolved = false,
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
  final Map<ToolGroup, GlobalKey> _groupKeys = {
    for (final group in ToolGroup.values) group: GlobalKey(),
  };
  final GlobalKey _activeToolKey = GlobalKey();
  final ScrollController _groupScrollController = ScrollController();
  final ScrollController _toolScrollController = ScrollController();
  bool? _compactToolbar;

  @override
  void initState() {
    super.initState();
    _scrollGroupIntoView(_group);
    _scrollActiveToolIntoView();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.sizeOf(context);
    final compact = media.width < 700 || media.height < 500;
    if (_compactToolbar == true && !compact) {
      _scrollGroupIntoView(_group);
      _scrollActiveToolIntoView();
    }
    _compactToolbar = compact;
  }

  @override
  void didUpdateWidget(Math3DToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTool != widget.activeTool) {
      _commandFeedbackTimer?.cancel();
      _commandFeedbackTimer = null;
      _commandFeedback = null;
      if (!_group.tools.contains(widget.activeTool)) {
        final newGroup = ToolInfo.all[widget.activeTool]!.group;
        _group = newGroup;
        _scrollGroupIntoView(newGroup);
      }
      _scrollActiveToolIntoView();
    }
  }

  void _scrollGroupIntoView(ToolGroup group) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_groupScrollController.hasClients) return;
      final chipContext = _groupKeys[group]?.currentContext;
      if (chipContext == null) return;
      final renderObject = chipContext.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) return;
      unawaited(
        Scrollable.ensureVisible(
          chipContext,
          alignment: 0.5,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  void _scrollActiveToolIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _activeToolKey.currentContext;
      if (!mounted || context == null || !_toolScrollController.hasClients) {
        return;
      }
      final renderObject = context.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) return;
      unawaited(
        _toolScrollController.position.ensureVisible(
          renderObject,
          alignment: 0.5,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  @override
  void dispose() {
    _commandFeedbackTimer?.cancel();
    _groupScrollController.dispose();
    _toolScrollController.dispose();
    super.dispose();
  }

  void _onGroupSelected(ToolGroup group) {
    if (group == _group) return;
    setState(() => _group = group);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _toolScrollController.hasClients) {
        _toolScrollController.jumpTo(0);
        if (group.tools.contains(widget.activeTool)) {
          _scrollActiveToolIntoView();
        }
      }
    });
  }

  ToolGroup get _activeToolGroup => _group.tools.contains(widget.activeTool)
      ? _group
      : ToolInfo.all[widget.activeTool]!.group;

  Future<void> _openToolPicker() async {
    final picker = _ToolPickerDialog(
      activeTool: widget.activeTool,
      initialGroup: _activeToolGroup,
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
        _scrollGroupIntoView(selected.$1);
      }
      _onToolSelected(selected.$2);
      if (!isCommand) _scrollActiveToolIntoView();
    }
  }

  void _onToolSelected(ConstructionTool tool) {
    final info = ToolInfo.all[tool]!;
    if (info.behavior == ToolBehavior.command) {
      _commandFeedbackTimer?.cancel();
      setState(() => _commandFeedback = info.tooltip);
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
    if (_commandFeedback == null || !mounted) return;
    setState(() => _commandFeedback = null);
  }

  Widget _horizontalStrip({
    required ScrollController controller,
    required EdgeInsets padding,
    required Widget child,
  }) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: (event) =>
          _scrollHorizontalController(controller, event),
      child: SingleChildScrollView(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = ToolInfo.all[widget.activeTool]!;
    final instruction = widget.instruction?.isNotEmpty == true
        ? widget.instruction!
        : active.tooltip;
    final tools = _group.tools;
    final activeToolGroup = _activeToolGroup;
    String label(String source) => widget.labelResolver?.call(source) ?? source;

    final media = MediaQuery.sizeOf(context);
    final compactToolbar = media.width < 700 || media.height < 500;
    if (compactToolbar) {
      const quickTools = [
        ConstructionTool.move,
        ConstructionTool.point,
        ConstructionTool.deleteObject,
      ];
      return Material(
        color: cs.surfaceContainerLow,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: media.height * 0.45),
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LayoutBuilder(
                  builder: (context, bounds) {
                    const minimumTriggerWidth = 112.0;
                    final slots =
                        ((bounds.maxWidth - minimumTriggerWidth - 12) / 48)
                            .floor()
                            .clamp(0, quickTools.length);
                    final triggerWidth = bounds.maxWidth - 12 - slots * 48;
                    final textWidth = (triggerWidth - 44).clamp(
                      0.0,
                      double.infinity,
                    );
                    final groupText =
                        '${label(active.name)} · ${label(activeToolGroup.label)}';
                    final groupTextPainter = TextPainter(
                      text: TextSpan(
                        text: groupText,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                      maxLines: 1,
                    )..layout();
                    final groupFits = groupTextPainter.width <= textWidth;
                    groupTextPainter.dispose();
                    final showGroup = bounds.maxWidth >= 350 && groupFits;
                    return Row(
                      children: [
                        const SizedBox(width: 8),
                        Expanded(
                          child: Tooltip(
                            message: label('选择工具'),
                            child: Semantics(
                              button: true,
                              label:
                                  '${label(active.name)}, ${label(activeToolGroup.label)}',
                              child: OutlinedButton(
                                onPressed: _openToolPicker,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        showGroup
                                            ? groupText
                                            : label(active.name),
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const Icon(Icons.expand_more),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        for (final tool in quickTools.take(slots))
                          Tooltip(
                            message: label(ToolInfo.all[tool]!.tooltip),
                            child: Semantics(
                              container: true,
                              selected: widget.activeTool == tool,
                              button: true,
                              label: label(ToolInfo.all[tool]!.name),
                              onTap: () => _onToolSelected(tool),
                              child: ExcludeSemantics(
                                child: IconButton(
                                  onPressed: () => _onToolSelected(tool),
                                  style: IconButton.styleFrom(
                                    backgroundColor: widget.activeTool == tool
                                        ? cs.primaryContainer
                                        : null,
                                    minimumSize: const Size(44, 44),
                                  ),
                                  icon: Icon(
                                    ToolInfo.all[tool]!.iconData,
                                    color: widget.activeTool == tool
                                        ? cs.onPrimaryContainer
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(width: 4),
                      ],
                    );
                  },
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
                if (widget.activeTool != ConstructionTool.move ||
                    widget.instruction?.isNotEmpty == true)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      '${label(active.name)} · ${widget.instructionIsResolved && widget.instruction?.isNotEmpty == true ? instruction : label(instruction)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (_commandFeedback case final feedback?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      '${label('命令：')}${label(feedback)}',
                      style: TextStyle(fontSize: 11, color: cs.primary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: cs.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _horizontalStrip(
            controller: _groupScrollController,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                for (final group in ToolGroup.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: _groupKeys[group],
                      label: Text(label(group.label)),
                      selected: _group == group,
                      selectedColor: cs.primaryContainer,
                      labelStyle: TextStyle(
                        color: _group == group
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                      onSelected: (_) => _onGroupSelected(group),
                    ),
                  ),
              ],
            ),
          ),
          _horizontalStrip(
            controller: _toolScrollController,
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Row(
              children: [
                for (final tool in tools)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _ToolButton(
                      key: tool == widget.activeTool ? _activeToolKey : null,
                      info: ToolInfo.all[tool]!,
                      selected: tool == widget.activeTool,
                      colorScheme: cs,
                      labelResolver: widget.labelResolver,
                      onPressed: () => _onToolSelected(tool),
                    ),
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
          if (widget.activeTool != ConstructionTool.move ||
              _commandFeedback != null ||
              (widget.instruction?.isNotEmpty == true))
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${label(active.name)} · ${widget.instructionIsResolved && widget.instruction?.isNotEmpty == true ? instruction : label(instruction)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        if (_commandFeedback case final feedback?)
                          Text(
                            '${label('命令：')}${label(feedback)}',
                            style: TextStyle(fontSize: 11, color: cs.primary),
                          ),
                      ],
                    ),
                  ),
                  if (widget.activeTool != ConstructionTool.move)
                    IconButton(
                      tooltip: label('结束工具，返回移动'),
                      onPressed: () => _onToolSelected(ConstructionTool.move),
                      icon: const Icon(Icons.close, size: 20),
                    )
                  else
                    const SizedBox(width: 12, height: 40),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

void _scrollHorizontalController(
  ScrollController controller,
  PointerSignalEvent event,
) {
  if (event is! PointerScrollEvent || !controller.hasClients) return;
  final position = controller.position;
  // Horizontal scrollables handle trackpad dx natively; map mouse-wheel dy.
  if (event.scrollDelta.dx != 0) return;
  final delta = event.scrollDelta.dy;
  if (delta == 0 || position.maxScrollExtent <= position.minScrollExtent) {
    return;
  }
  controller.jumpTo(
    (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble(),
  );
}

class _ToolPickerDialog extends StatefulWidget {
  final ConstructionTool activeTool;
  final ToolGroup initialGroup;
  final String Function(String sourceText)? labelResolver;

  const _ToolPickerDialog({
    required this.activeTool,
    required this.initialGroup,
    this.labelResolver,
  });

  @override
  State<_ToolPickerDialog> createState() => _ToolPickerDialogState();
}

class _ToolPickerDialogState extends State<_ToolPickerDialog> {
  late ToolGroup _group = widget.initialGroup;
  final ScrollController _categoryController = ScrollController();
  final ScrollController _contentController = ScrollController();
  final GlobalKey _selectedGroupKey = GlobalKey();
  final GlobalKey _selectedToolKey = GlobalKey();
  bool? _isPortrait;

  String label(String source) => widget.labelResolver?.call(source) ?? source;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealActiveChoices();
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
    _categoryController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final media = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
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
                    tooltip: label('关闭'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Listener(
                behavior: HitTestBehavior.translucent,
                onPointerSignal: _handleCategoryPointerSignal,
                child: SingleChildScrollView(
                  controller: _categoryController,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final group in ToolGroup.values)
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
                              WidgetsBinding.instance.addPostFrameCallback((_) {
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
                  final minCellWidth = 112 * scale.clamp(1, 1.8);
                  final columns = (constraints.maxWidth / minCellWidth)
                      .floor()
                      .clamp(3, 6);
                  final tools = _group.tools;
                  final cellWidth = (constraints.maxWidth / columns).toDouble();
                  final minCellHeight = (96 * scale.clamp(1, 1.8)).toDouble();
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
  final VoidCallback onPressed;
  final String Function(String sourceText)? labelResolver;
  final bool compact;

  const _ToolButton({
    super.key,
    required this.info,
    required this.selected,
    required this.colorScheme,
    required this.onPressed,
    this.labelResolver,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return Tooltip(
      message: labelResolver?.call(info.tooltip) ?? info.tooltip,
      child: Semantics(
        selected: selected,
        button: true,
        label: labelResolver?.call(info.name) ?? info.name,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: Size(compact ? 0 : 112, compact ? 80 : 72),
            maximumSize: Size(compact ? double.infinity : 112, double.infinity),
            padding: EdgeInsets.zero,
            foregroundColor: selected
                ? colorScheme.onPrimaryContainer
                : colorScheme.onSurface,
            backgroundColor: selected
                ? colorScheme.primaryContainer
                : colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
            ),
          ),
          onPressed: onPressed,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(info.iconData, size: 24),
              const SizedBox(height: 4),
              Text(
                labelResolver?.call(info.name) ?? info.name,
                textAlign: TextAlign.center,
                maxLines: compact ? (textScale >= 2.3 ? 2 : 3) : null,
                overflow: compact ? TextOverflow.ellipsis : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
