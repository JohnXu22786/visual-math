import 'dart:math' show max;

import 'package:flutter/material.dart';

/// Keeps the open route in sync with the canvas, including host-owned toggles.
class PlotToolsButton extends StatefulWidget {
  const PlotToolsButton({
    super.key,
    required this.title,
    required this.sections,
  });

  final String title;
  final List<Widget> sections;

  @override
  State<PlotToolsButton> createState() => _PlotToolsButtonState();
}

class _PlotToolsButtonState extends State<PlotToolsButton> {
  final _updates = ValueNotifier(0);
  ModalRoute<void>? _route;

  @override
  void didUpdateWidget(PlotToolsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updates.value++;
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
    _route = ModalRoute.of<void>(context);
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

  Future<void> _open() async {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    if (overlay.size.width < 600) {
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        constraints: BoxConstraints(maxHeight: overlay.size.height * .85),
        builder: (context) => SafeArea(top: false, child: _panel(context)),
      );
    } else {
      final box = context.findRenderObject()! as RenderBox;
      final anchor = box.localToGlobal(
        box.size.topRight(Offset.zero),
        ancestor: overlay,
      );
      await showDialog<void>(
        context: context,
        useRootNavigator: false,
        useSafeArea: false,
        barrierColor: Colors.black12,
        builder: (context) => LayoutBuilder(
          builder: (context, bounds) {
            final safe = MediaQuery.paddingOf(context);
            final right = (bounds.maxWidth - anchor.dx).clamp(
              12.0,
              max(12.0, bounds.maxWidth - 344),
            );
            final top = anchor.dy.clamp(
              12.0,
              max(12.0, bounds.maxHeight - 540),
            );
            return Padding(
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
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  child: SizedBox(width: 320, child: _panel(context)),
                ),
              ),
            );
          },
        ),
      );
    }
    _route = null;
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
