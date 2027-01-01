part of 'main.dart';

class _DrawingBar extends StatelessWidget implements PreferredSizeWidget {
  const _DrawingBar({
    required this.editor,
    required this.english,
    required this.viewController,
    required this.opening,
    required this.onOpen,
    required this.onNew,
    required this.onRename,
  });

  final MathDrawingPageState editor;
  final bool english;
  final MathDrawingController? viewController;
  final bool opening;
  final VoidCallback onOpen;
  final VoidCallback onNew;
  final VoidCallback? onRename;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final title = editor.documentName ?? (english ? 'Untitled' : '未命名');
    final colors = Theme.of(context).colorScheme;
    final saving = editor.saving && ModalRoute.isCurrentOf(context) == true;
    final busy = opening || editor.saving || editor.renaming;
    return LayoutBuilder(
      builder: (context, constraints) {
        final switchInMenu = constraints.maxWidth < 320;
        final undoInMenu = constraints.maxWidth < 280;
        final labels = editor.widget.options.presentation.labels;
        final controller = editor.widget.controller!;
        final addLabel = english ? 'Add formula' : '添加公式';
        final showAddLabel =
            constraints.maxWidth >= (viewController == null ? 340 : 400) &&
            MediaQuery.textScalerOf(context).scale(14) <= 17;
        final to3D = viewController?.activeView == ViewMode.mode2D;
        final switchLabel = to3D ? '3D' : '2D';
        void switchView() => viewController?.setActiveView(
          to3D ? ViewMode.mode3D : ViewMode.mode2D,
        );
        final wide =
            constraints.maxWidth >=
            600 * MediaQuery.textScalerOf(context).scale(14) / 14;
        Widget action(String label, Widget icon, VoidCallback? onPressed) =>
            wide
            ? Tooltip(
                message: label,
                child: TextButton.icon(
                  onPressed: onPressed,
                  icon: icon,
                  label: Text(label),
                ),
              )
            : SizedBox.square(
                dimension: 48,
                child: IconButton(
                  tooltip: label,
                  onPressed: onPressed,
                  icon: icon,
                ),
              );
        return Material(
          color: Theme.of(context).colorScheme.surface,
          child: Row(
            children: [
              const SizedBox(width: 16, height: kToolbarHeight),
              Expanded(
                child: Tooltip(
                  message: title,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontSize: 19, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              if (editor.hasChanges)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(
                    Icons.circle,
                    size: 8,
                    color: colors.primary,
                    semanticLabel: english ? 'Unsaved changes' : '有未保存的更改',
                  ),
                ),
              if (viewController != null && !switchInMenu)
                SizedBox.square(
                  dimension: 48,
                  child: TextButton(
                    onPressed: switchView,
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    child: FittedBox(child: Text(switchLabel)),
                  ),
                ),
              if (showAddLabel)
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Tooltip(
                    message: addLabel,
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(108, 36),
                        visualDensity: VisualDensity.standard,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: editor.addAndFocusFormula,
                      icon: const Icon(Icons.add, size: 19),
                      label: Text(
                        addLabel,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                )
              else
                action(addLabel, const _AddIcon(), editor.addAndFocusFormula),
              action(
                english ? 'Save drawing' : '保存绘图',
                saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(opening ? Icons.hourglass_top : Icons.save_outlined),
                busy ? null : editor.saveDrawing,
              ),
              if (!undoInMenu)
                SizedBox.square(
                  dimension: 48,
                  child: IconButton(
                    tooltip: labels.undoSceneEdit,
                    icon: const Icon(Icons.undo_rounded, size: 22),
                    onPressed: !busy && controller.canUndoScene
                        ? controller.undoScene
                        : null,
                  ),
                ),
              SizedBox.square(
                dimension: 48,
                child: PopupMenuButton<VoidCallback>(
                  tooltip: english ? 'More' : '更多',
                  icon: const Icon(Icons.more_vert),
                  enabled: !busy,
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    if (undoInMenu)
                      PopupMenuItem(
                        value: controller.undoScene,
                        enabled: controller.canUndoScene,
                        child: Text(labels.undoSceneEdit),
                      ),
                    PopupMenuItem(
                      value: controller.redoScene,
                      enabled: controller.canRedoScene,
                      child: Text(labels.redoSceneEdit),
                    ),
                    if (viewController != null && switchInMenu)
                      PopupMenuItem(
                        value: switchView,
                        child: Text(switchLabel),
                      ),
                    PopupMenuItem(
                      value: onNew,
                      child: Text(english ? 'New drawing' : '新建绘图'),
                    ),
                    PopupMenuItem(
                      value: onOpen,
                      child: Text(english ? 'Open drawing' : '打开绘图'),
                    ),
                    PopupMenuItem(
                      value: () => editor.saveDrawing(saveAs: true),
                      child: Text(english ? 'Save as' : '另存为'),
                    ),
                    PopupMenuItem(
                      value: onRename,
                      enabled: onRename != null,
                      child: Text(english ? 'Rename' : '重命名'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Paired glyphs share a 24 dp grid, rounded strokes and a raised plus.
class _AddIcon extends StatelessWidget {
  const _AddIcon({this.file = false});
  final bool file;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(24),
    painter: _AddPainter(
      IconTheme.of(context).color ?? Theme.of(context).colorScheme.primary,
      file,
    ),
  );
}

class _AddPainter extends CustomPainter {
  const _AddPainter(this.color, this.file);
  final Color color;
  final bool file;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final shape = file
        ? (Path()
            ..moveTo(12, 3)
            ..lineTo(8, 3)
            ..lineTo(3, 8)
            ..lineTo(3, 19)
            ..quadraticBezierTo(3, 21, 5, 21)
            ..lineTo(16, 21)
            ..quadraticBezierTo(18, 21, 18, 19)
            ..lineTo(18, 12)
            ..moveTo(8, 3)
            ..lineTo(8, 8)
            ..lineTo(3, 8))
        : (Path()
            ..moveTo(13, 4)
            ..cubicTo(10, 2, 8.5, 5, 8, 9)
            ..lineTo(6.5, 17)
            ..quadraticBezierTo(6, 22, 2.5, 20)
            ..moveTo(4, 11)
            ..lineTo(12, 11));
    canvas.drawPath(
      shape
        ..moveTo(15, 6)
        ..lineTo(22, 6)
        ..moveTo(18.5, 2.5)
        ..lineTo(18.5, 9.5),
      paint,
    );
  }

  @override
  bool shouldRepaint(_AddPainter oldDelegate) =>
      color != oldDelegate.color || file != oldDelegate.file;
}
