import 'package:flutter/material.dart';

/// View controls shared by the planar and spatial canvases.
class MathCanvasControls extends StatelessWidget {
  const MathCanvasControls({
    super.key,
    required this.horizontal,
    required this.fit,
    required this.zoomIn,
    required this.zoomOut,
    this.compact = false,
  });

  final bool horizontal;
  final bool compact;
  final (String, VoidCallback) fit;
  final (String, VoidCallback) zoomIn;
  final (String, VoidCallback) zoomOut;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Flex(
      mainAxisSize: MainAxisSize.min,
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      spacing: 6,
      children: [
        for (final (icon, action) in [
          (Icons.center_focus_strong_outlined, fit),
          (Icons.add_rounded, zoomIn),
          (Icons.remove_rounded, zoomOut),
        ])
          IconButton.filledTonal(
            tooltip: action.$1,
            onPressed: action.$2,
            icon: Icon(icon, size: compact ? 19 : 21),
            style: IconButton.styleFrom(
              backgroundColor: colors.surfaceContainerHigh,
              foregroundColor: colors.onSurface,
              fixedSize: Size.square(compact ? 36 : 40),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
      ],
    );
  }
}
