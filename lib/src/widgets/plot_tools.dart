import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Keeps the open route in sync with the canvas, including host-owned toggles.
class PlotToolsButton extends StatefulWidget {
  const PlotToolsButton({
    super.key,
    required this.canvasWidth,
    required this.title,
    required this.sections,
  });

  final double canvasWidth;
  final String title;
  final List<Widget> sections;

  @override
  State<PlotToolsButton> createState() => _PlotToolsButtonState();
}

class _PlotToolsButtonState extends State<PlotToolsButton> {
  final _updates = ValueNotifier(0);
  ModalRoute<void>? _route;
  Offset _anchor = Offset.zero;

  void _measureAnchor() {
    final box = context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(
      box.size.topRight(Offset.zero),
      ancestor: Navigator.of(context).overlay!.context.findRenderObject(),
    );
    // A collapsed FittedBox can yield NaN until the canvas is visible again.
    if (anchor.isFinite) _anchor = anchor;
  }

  void _syncPresentation() {
    final route = _route;
    if (!mounted || route == null || !route.isActive) return;
    if (route.navigator != Navigator.of(context)) {
      final wasCurrent = route.isCurrent;
      route.navigator!.removeRoute(route);
      _route = null;
      if (wasCurrent) _open();
    } else if (route.isCurrent &&
        _compact != (route is ModalBottomSheetRoute<void>)) {
      _open();
    }
  }

  @override
  void didUpdateWidget(PlotToolsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleUpdate();
  }

  @override
  void activate() {
    super.activate();
    _scheduleUpdate();
  }

  void _scheduleUpdate() {
    if (_route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final route = _route;
        if (!mounted || route == null || !route.isActive) return;
        _syncPresentation();
        if (_route is DialogRoute<void>) _measureAnchor();
        _updates.value++;
      });
    }
  }

  @override
  void dispose() {
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    _updates.dispose();
    super.dispose();
  }

  Widget _panel(BuildContext context) {
    if (!mounted) return const SizedBox.shrink();
    // A host dialog may have covered this route during a resize.
    if (ModalRoute.isCurrentOf(context) == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncPresentation());
    }
    return ValueListenableBuilder(
      valueListenable: _updates,
      builder: (context, value, _) {
        if (!mounted) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox(width: 10),
                  Icon(
                    Icons.auto_awesome,
                    size: 21,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const CloseButton(),
                ],
              ),
              ...widget.sections,
            ],
          ),
        );
      },
    );
  }

  bool get _compact =>
      widget.canvasWidth < 600 ||
      Navigator.of(context).overlay!.context.size!.width < 600;

  void _open() {
    final navigator = Navigator.of(context);
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    final labels = MaterialLocalizations.of(context);
    late final ModalRoute<void> route;
    if (_compact) {
      route = _ToolsSheetRoute(
        onLayout: _syncPresentation,
        capturedThemes: themes,
        barrierLabel: labels.scrimLabel,
        barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
        modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
        builder: (context) => SafeArea(top: false, child: _panel(context)),
      );
    } else {
      _measureAnchor();
      route = DialogRoute<void>(
        context: context,
        themes: themes,
        useSafeArea: false,
        barrierColor: Colors.black12,
        builder: (context) => !mounted
            ? const SizedBox.shrink()
            : ValueListenableBuilder(
                valueListenable: _updates,
                builder: (_, _, _) => LayoutBuilder(
                  builder: (context, bounds) {
                    if (!mounted) return const SizedBox.shrink();
                    final safe = MediaQuery.paddingOf(context);
                    final right = (bounds.maxWidth - _anchor.dx).clamp(
                      12.0,
                      max(12.0, bounds.maxWidth - 344),
                    );
                    final top = _anchor.dy.clamp(
                      12.0,
                      max(12.0, bounds.maxHeight - 540),
                    );
                    return _AnchorObserver(
                      onComposite: () {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted || _route != route) return;
                          final previous = _anchor;
                          _measureAnchor();
                          if (_anchor != previous) _updates.value++;
                        });
                      },
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          top.toDouble(),
                          right.toDouble(),
                          12,
                        ).add(safe),
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Material(
                            elevation: 8,
                            borderRadius: BorderRadius.circular(22),
                            clipBehavior: Clip.antiAlias,
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLow,
                            child: SizedBox(width: 320, child: _panel(context)),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
      );
    }
    final replacing = _route?.isCurrent ?? false;
    _route = route;
    if (replacing) {
      navigator.pushReplacement<void, void>(route);
    } else {
      navigator.push(route);
    }
    route.popped.then((_) {
      if (_route == route) _route = null;
    });
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: widget.title,
    onPressed: _open,
    icon: const Icon(Icons.auto_awesome, size: 21),
    style: IconButton.styleFrom(
      fixedSize: const Size(40, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );
}

// Observe the navigator bounds before a host theme limits the sheet width.
class _ToolsSheetRoute extends ModalBottomSheetRoute<void> {
  _ToolsSheetRoute({
    required this.onLayout,
    required super.builder,
    required super.capturedThemes,
    required super.barrierLabel,
    required super.barrierOnTapHint,
    required super.modalBarrierColor,
  }) : super(
         useSafeArea: true,
         isScrollControlled: false,
         scrollControlDisabledMaxHeightRatio: .85,
       );

  final VoidCallback onLayout;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final page = super.buildPage(context, animation, secondaryAnimation);
    return LayoutBuilder(
      builder: (_, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) => onLayout());
        return page;
      },
    );
  }
}

class PlotToolSection extends StatelessWidget {
  const PlotToolSection(this.title, this.tools, {super.key});
  final String title;
  final List<Widget> tools;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Material(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: Column(children: tools),
        ),
      ],
    );
  }
}

class PlotTool extends StatelessWidget {
  const PlotTool(
    this.icon,
    this.label,
    this.onTap, {
    super.key,
    this.enabled,
    this.selected,
    this.opensDialog = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool? enabled;
  final bool? selected;
  final bool opensDialog;

  @override
  Widget build(BuildContext context) {
    final active = enabled;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      minTileHeight: 48,
      leading: Icon(icon, size: 20),
      title: Text(label, style: Theme.of(context).textTheme.bodyMedium),
      selected: selected ?? false,
      trailing: active != null
          ? Switch(value: active, onChanged: (_) => onTap())
          : selected == true
          ? const Icon(Icons.check, size: 20)
          : opensDialog
          ? const Icon(Icons.chevron_right, size: 20)
          : null,
      onTap: () {
        if (active == null) Navigator.pop(context);
        onTap();
      },
    );
  }
}

// An ancestor can reposition the canvas without rebuilding or laying out
// either the button or dialog. Observe composed frames only while it's open.
class _AnchorObserver extends SingleChildRenderObjectWidget {
  const _AnchorObserver({required this.onComposite, required super.child});
  final VoidCallback onComposite;

  @override
  _RenderAnchorObserver createRenderObject(BuildContext context) =>
      _RenderAnchorObserver(onComposite);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAnchorObserver renderObject,
  ) {
    renderObject.onComposite = onComposite;
  }
}

class _RenderAnchorObserver extends RenderProxyBox {
  _RenderAnchorObserver(this.onComposite);
  VoidCallback onComposite;
  VoidCallback? _cancel;

  @override
  void paint(PaintingContext context, Offset offset) {
    _cancel?.call();
    _cancel = context.addCompositionCallback((layer) {
      if (layer.attached) onComposite();
    });
    super.paint(context, offset);
  }

  @override
  void detach() {
    _cancel?.call();
    _cancel = null;
    super.detach();
  }
}
