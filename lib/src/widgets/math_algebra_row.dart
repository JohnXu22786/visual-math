import 'package:flutter/material.dart';

import '../pages/math_workspace_options.dart';

/// Actions offered by a row in the formula panel's object list.
enum MathAlgebraAction { visibility, style, rename, delete }

/// Compact, accessible algebra row shared by saved scene and native 3D items.
class MathAlgebraRow extends StatelessWidget {
  const MathAlgebraRow({
    super.key,
    required this.color,
    required this.name,
    required this.value,
    required this.visible,
    required this.menuTooltip,
    required this.onAction,
    required this.labels,
    required this.colorScheme,
  });

  final Color color;
  final String name;
  final String value;
  final bool visible;
  final String menuTooltip;
  final ValueChanged<MathAlgebraAction> onAction;
  final MathWorkspaceLabels labels;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 12, right: 2),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 48,
            child: Center(
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(
                    value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          SizedBox.square(
            dimension: 48,
            child: PopupMenuButton<MathAlgebraAction>(
              tooltip: menuTooltip,
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.more_horiz),
              onSelected: onAction,
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: MathAlgebraAction.visibility,
                  child: Text(
                    labels.resolve(
                      visible ? labels.hideObject : labels.showObject,
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: MathAlgebraAction.style,
                  child: Text(labels.resolve(labels.objectColor)),
                ),
                PopupMenuItem(
                  value: MathAlgebraAction.rename,
                  child: Text(labels.resolve(labels.renameObject)),
                ),
                PopupMenuItem(
                  value: MathAlgebraAction.delete,
                  child: Text(labels.resolve(labels.deleteObjectAction)),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
