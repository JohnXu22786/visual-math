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

  @override
  void initState() {
    super.initState();
    _scrollGroupIntoView(_group);
    _scrollActiveToolIntoView();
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

  void _scrollHorizontally(
    ScrollController controller,
    PointerSignalEvent event,
  ) {
    if (event is! PointerScrollEvent || !controller.hasClients) return;
    final position = controller.position;
    // The horizontal Scrollable handles trackpad dx natively. Convert a
    // conventional vertical mouse-wheel event to horizontal movement here.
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

  Widget _horizontalStrip({
    required ScrollController controller,
    required EdgeInsets padding,
    required Widget child,
  }) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: (event) => _scrollHorizontally(controller, event),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, bounds) {
                final slots = ((bounds.maxWidth - 136) / 48).floor().clamp(
                  0,
                  quickTools.length,
                );
                return Row(
                  children: [
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButton<ToolGroup>(
                        value: _group,
                        isExpanded: true,
                        items: [
                          for (final group in ToolGroup.values)
                            DropdownMenuItem(
                              value: group,
                              child: Text(
                                label(group.label),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (group) {
                          if (group != null) _onGroupSelected(group);
                        },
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
                    PopupMenuButton<ConstructionTool>(
                      tooltip: label('更多工具'),
                      icon: const Icon(Icons.more_horiz),
                      onSelected: _onToolSelected,
                      itemBuilder: (_) => [
                        for (final tool in {
                          ..._group.tools,
                          ...quickTools.skip(slots),
                        })
                          PopupMenuItem(
                            value: tool,
                            child: Text(label(ToolInfo.all[tool]!.name)),
                          ),
                      ],
                    ),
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
                            if (value != null)
                              widget.onPolygonSidesChanged!(value);
                          },
                  ),
                ],
              ),
            if (widget.activeTool != ConstructionTool.move)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  '${label(active.name)} · ${widget.instructionIsResolved && widget.instruction?.isNotEmpty == true ? instruction : label(instruction)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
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

class _ToolButton extends StatelessWidget {
  final ToolInfo info;
  final bool selected;
  final ColorScheme colorScheme;
  final VoidCallback onPressed;
  final String Function(String sourceText)? labelResolver;

  const _ToolButton({
    super.key,
    required this.info,
    required this.selected,
    required this.colorScheme,
    required this.onPressed,
    this.labelResolver,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: labelResolver?.call(info.tooltip) ?? info.tooltip,
      child: Semantics(
        selected: selected,
        button: true,
        label: labelResolver?.call(info.name) ?? info.name,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(112, 72),
            maximumSize: const Size(112, double.infinity),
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
              ),
            ],
          ),
        ),
      ),
    );
  }
}
