import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/math_input_catalog.dart';
import 'math_ui_tokens.dart';

/// All editing is structural: templates use MathLive's selection/placeholder
/// arguments, and navigation operates on the rendered document, not text.
class MathKeyboard extends StatefulWidget {
  final Future<void> Function(String kind, String value) onCommand;
  final VoidCallback onDismiss;
  final VoidCallback? onCancel;
  final VoidCallback onPlot;
  final String activeLabel;
  final bool enabled;
  final bool supportsStructuralNavigation;
  final bool supportsStructuredEditing;
  final String location;
  final bool persistenceEnabled;
  final String preferenceNamespace;

  /// Scales key height from the default 44 logical pixels, within the space
  /// provided by the parent. The default matches a typical phone keyboard.
  final double keyScale;
  final String Function(String sourceText)? labelResolver;
  final String? plotLabel;
  final Widget Function(BuildContext context, Widget dialog)? dialogBuilder;
  const MathKeyboard({
    super.key,
    required this.onCommand,
    required this.onDismiss,
    this.onCancel,
    required this.onPlot,
    required this.activeLabel,
    this.enabled = true,
    this.supportsStructuralNavigation = true,
    this.supportsStructuredEditing = true,
    this.location = '公式',
    this.persistenceEnabled = true,
    this.preferenceNamespace = '',
    this.keyScale = 1,
    this.labelResolver,
    this.plotLabel,
    this.dialogBuilder,
  });

  @override
  State<MathKeyboard> createState() => _MathKeyboardState();
}

/// Gives built-in math keyboards one viewport-based host height across pages.
double mathKeyboardHeightForViewport(double viewportHeight) {
  // Two compact control rows and two key rows, including their padding.
  final minimum = viewportHeight.clamp(0.0, 132.0);
  return (viewportHeight * 0.32).clamp(minimum, 340.0).toDouble();
}

class _MathKeyboardState extends State<MathKeyboard>
    with SingleTickerProviderStateMixin {
  double _keyHeight = 44;
  String _category = '常用';
  List<String> _categoryOrder = _defaultCategoryOrder;
  late Future<void> _categoryOrderLoad;
  int _categoryOrderLoadGeneration = 0;
  bool _categoryOrderReloading = false;
  StateSetter? _setCategoryOrderDialogState;
  int _page = 0;
  // Signed displacement of the selected grid in viewport widths.
  late final _offset = AnimationController(
    vsync: this,
    lowerBound: -1,
    value: 0,
  );
  ({String category, int page})? _neighbor;
  bool _shifted = false;
  final _categoryScrollController = ScrollController();
  final _keyScrollController = ScrollController();
  double _keyGridDragDistance = 0;
  bool _dragCanceled = false;
  final _categoryKeys = {
    for (final category in _groups.keys) category: GlobalKey(),
  };

  String get _categoryOrderPreferenceKey => widget.preferenceNamespace.isEmpty
      ? 'math_keyboard_category_order_v1'
      : 'visual_math.${widget.preferenceNamespace}.math_keyboard_category_order_v1';

  String _label(String source) => widget.labelResolver?.call(source) ?? source;

  Widget _dialog(BuildContext context, Widget child) =>
      widget.dialogBuilder?.call(context, child) ?? child;

  @override
  void initState() {
    super.initState();
    _categoryOrderLoad = _loadCategoryOrder();
  }

  @override
  void didUpdateWidget(covariant MathKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferenceNamespace != widget.preferenceNamespace ||
        oldWidget.persistenceEnabled != widget.persistenceEnabled) {
      _categoryOrderLoadGeneration++;
      _categoryOrder = _defaultCategoryOrder;
      _categoryOrderReloading = widget.persistenceEnabled;
      _refreshCategoryOrderDialog();
      _categoryOrderLoad = _loadCategoryOrder();
    }
  }

  @override
  void dispose() {
    _offset.dispose();
    _categoryScrollController.dispose();
    _keyScrollController.dispose();
    super.dispose();
  }

  void _selectCategory(String category) {
    final currentIndex = _navigationIndex;
    final firstPageIndex = _navigationPositions.indexOf((
      category: category,
      page: 0,
    ));
    if (category == _category) _ensureCategoryVisible(category);
    if (firstPageIndex != currentIndex) {
      _changePosition(firstPageIndex - currentIndex);
    } else if (_keyScrollController.hasClients) {
      _keyScrollController.jumpTo(0);
    }
  }

  Future<void> _loadCategoryOrder() async {
    if (!widget.persistenceEnabled) return;
    final generation = _categoryOrderLoadGeneration;
    final preferenceKey = _categoryOrderPreferenceKey;
    final preferences = await SharedPreferences.getInstance();
    final storedOrder = preferences.getStringList(preferenceKey);
    if (!mounted || generation != _categoryOrderLoadGeneration) return;
    setState(() {
      _categoryOrder = _mergeCategoryOrder(storedOrder);
      _categoryOrderReloading = false;
    });
    _refreshCategoryOrderDialog();
    _ensureCategoryVisible(_category);
  }

  void _refreshCategoryOrderDialog() {
    final setDialogState = _setCategoryOrderDialogState;
    if (setDialogState == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(_setCategoryOrderDialogState, setDialogState)) {
        return;
      }
      setDialogState(() {});
    });
  }

  List<String> _mergeCategoryOrder(List<String>? storedOrder) {
    final order = <String>[];
    for (final category in storedOrder ?? const <String>[]) {
      if (_groups.containsKey(category) && !order.contains(category)) {
        order.add(category);
      }
    }
    for (final category in _defaultCategoryOrder) {
      if (!order.contains(category)) order.add(category);
    }
    for (final category in _groups.keys) {
      if (!order.contains(category)) order.add(category);
    }
    return order;
  }

  Future<void> _saveCategoryOrder() async {
    if (!widget.persistenceEnabled) return;
    final preferenceKey = _categoryOrderPreferenceKey;
    final categoryOrder = List<String>.of(_categoryOrder);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(preferenceKey, categoryOrder);
  }

  void _ensureCategoryVisible(String category) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final chipContext = _categoryKeys[category]?.currentContext;
      final renderObject = chipContext?.findRenderObject();
      if (chipContext != null && renderObject != null) {
        Scrollable.of(chipContext).position.ensureVisible(
          renderObject,
          alignment: 0.5,
          duration: const Duration(milliseconds: 180),
        );
      }
    });
  }

  void _reorderCategories(
    int oldIndex,
    int newIndex,
    StateSetter setDialogState,
  ) {
    if (_categoryOrderReloading || oldIndex == newIndex) return;
    final nextOrder = List<String>.of(_categoryOrder);
    final category = nextOrder.removeAt(oldIndex);
    nextOrder.insert(newIndex, category);
    setState(() => _categoryOrder = nextOrder);
    setDialogState(() {});
    _ensureCategoryVisible(_category);
    unawaited(_saveCategoryOrder());
  }

  Future<void> _showCategoryOrderDialog() async {
    await _categoryOrderLoad;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _dialog(
        dialogContext,
        StatefulBuilder(
          builder: (context, setDialogState) {
            _setCategoryOrderDialogState = setDialogState;
            final cs = Theme.of(context).colorScheme;
            return AlertDialog(
              title: Text(_label('选择符号分类')),
              content: SizedBox(
                width: 320,
                height: 420,
                child: ReorderableListView.builder(
                  itemCount: _categoryOrder.length,
                  buildDefaultDragHandles: false,
                  onReorderItem: (oldIndex, newIndex) =>
                      _reorderCategories(oldIndex, newIndex, setDialogState),
                  itemBuilder: (context, index) {
                    final category = _categoryOrder[index];
                    return ListTile(
                      key: ValueKey('category-row-$category'),
                      selected: category == _category,
                      selectedTileColor: cs.secondaryContainer,
                      title: Text(_label(category)),
                      subtitle: Text(
                        _label(_categoryDescriptions[category]!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        _selectCategory(category);
                        Navigator.of(dialogContext).pop();
                      },
                      trailing: ReorderableDragStartListener(
                        key: ValueKey('category-order-handle-$category'),
                        index: index,
                        child: const Icon(Icons.drag_handle),
                      ),
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: _categoryOrderReloading
                      ? null
                      : () {
                          if (_categoryOrderReloading) return;
                          final defaults = List<String>.of(
                            _defaultCategoryOrder,
                          );
                          setState(() => _categoryOrder = defaults);
                          setDialogState(() {});
                          _ensureCategoryVisible(_category);
                          unawaited(_saveCategoryOrder());
                        },
                  child: Text(_label('恢复默认')),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(_label('完成')),
                ),
              ],
            );
          },
        ),
      ),
    );
    _setCategoryOrderDialogState = null;
  }

  int _pageCountFor(String category) =>
      category == '字母' ? 1 : (_groups[category]!.length / 12).ceil();

  List<({String category, int page})> get _navigationPositions => [
    for (final category in _categoryOrder)
      for (var page = 0; page < _pageCountFor(category); page++)
        (category: category, page: page),
  ];

  int get _navigationIndex =>
      _navigationPositions.indexOf((category: _category, page: _page));

  bool _canNavigate(int direction) {
    final index = _navigationIndex;
    return index + direction >= 0 &&
        index + direction < _navigationPositions.length;
  }

  String _nextPositionLabel(int direction) {
    final next = _navigationPositions[_navigationIndex + direction];
    return '${_label(next.category)} ${next.page + 1}/${_pageCountFor(next.category)}';
  }

  void _changePosition(int direction, {bool fromDrag = false}) {
    final index = _navigationIndex;
    final positions = _navigationPositions;
    final nextIndex = index + direction;
    if (nextIndex < 0 || nextIndex >= positions.length) return;
    // An interrupted category jump can still show a non-adjacent grid.
    final next = fromDrag ? _neighbor! : positions[nextIndex];
    // Rebase the two pages at release so neither moves on the first frame.
    _neighbor = positions[index];
    _offset.value = direction.sign + (fromDrag ? _offset.value : 0.0);
    setState(() {
      _category = next.category;
      _page = next.page;
    });
    if (_keyScrollController.hasClients) {
      _keyScrollController.jumpTo(0);
    }
    if (next.category != _neighbor!.category) {
      _ensureCategoryVisible(next.category);
    }
    _settle();
  }

  void _settle() {
    _offset
        .animateTo(
          0,
          duration: Duration(
            milliseconds: 140 + (120 * _offset.value.abs()).round(),
          ),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (mounted && _neighbor != null) setState(() => _neighbor = null);
        });
  }

  void _updateKeyGridDrag(DragUpdateDetails details, double width) {
    if (width <= 0) return;
    _keyGridDragDistance += details.primaryDelta ?? 0;
    final fraction = (_keyGridDragDistance / width).clamp(-1.0, 1.0);
    if (fraction.sign != _offset.value.sign) {
      final direction = -fraction.sign.toInt();
      final positions = _navigationPositions;
      final index = _navigationIndex + direction;
      final neighbor = direction != 0 && index >= 0 && index < positions.length
          ? positions[index]
          : null;
      if (neighbor != _neighbor) setState(() => _neighbor = neighbor);
    }
    _offset.value = _neighbor == null ? fraction * 0.16 : fraction;
  }

  void _endKeyGridDrag(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final offset = _offset.value;
    final advance = velocity.abs() >= 500
        ? velocity * offset > 0
        : offset.abs() >= 0.22;
    if (!_dragCanceled && advance && _neighbor != null) {
      _changePosition(-offset.sign.toInt(), fromDrag: true);
    } else {
      _settle();
    }
  }

  KeyEventResult _handleKeyGridKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.pageUp) {
      _changePosition(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.pageDown) {
      _changePosition(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static const _numbers = [
    '7',
    '8',
    '9',
    '4',
    '5',
    '6',
    '1',
    '2',
    '3',
    '0',
    '.',
    '⌫',
  ];

  static const _latinRows = ['qwertyuiop', 'asdfghjkl', 'zxcvbnm'];

  static const _greekUpperLatin = {
    'Alpha': 'A',
    'Beta': 'B',
    'Epsilon': 'E',
    'Zeta': 'Z',
    'Eta': 'H',
    'Iota': 'I',
    'Kappa': 'K',
    'Mu': 'M',
    'Nu': 'N',
    'Omicron': 'O',
    'Rho': 'P',
    'Tau': 'T',
    'Chi': 'X',
  };

  static final _greekUpperKeys = [
    for (final name in mathGreekUpperNames)
      _MathKey(
        _greekUpperLatin[name] ?? '\\$name',
        _greekUpperLatin[name] ?? '\\$name',
        description: name,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainer,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compactKeyboard =
                constraints.hasBoundedHeight && constraints.maxHeight < 280;
            final toolbarHeight = compactKeyboard ? 36.0 : 40.0;
            final headingHeight = compactKeyboard ? 32.0 : 40.0;
            final pagerHeight = compactKeyboard ? 36.0 : 44.0;
            _keyHeight = _resolveKeyHeight(constraints, widget.keyScale);
            final toolbar = SizedBox(
              height: toolbarHeight,
              child: LayoutBuilder(
                builder: (context, toolbarConstraints) {
                  final navigation = <Widget>[
                    _navigate(Icons.chevron_left, '光标左移', 'left'),
                    _navigate(Icons.chevron_right, '光标右移', 'right'),
                    _navigate(Icons.arrow_upward, '光标上移 / 切换上层', 'up'),
                    _navigate(Icons.arrow_downward, '光标下移 / 切换下层', 'down'),
                    _navigate(Icons.north_east, '退出当前结构', 'out'),
                  ];
                  final actions = <Widget>[
                    _action(Icons.undo, '撤销', 'undo'),
                    _action(Icons.redo, '重做', 'redo'),
                    if (widget.onCancel != null)
                      IconButton(
                        onPressed: widget.onCancel,
                        tooltip: _label('丢弃未提交更改'),
                        icon: const Icon(Icons.close, size: 20),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.standard,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    IconButton(
                      onPressed: widget.onPlot,
                      tooltip: widget.plotLabel ?? _label('绘图'),
                      icon: const Icon(Icons.check, size: 21),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.standard,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        foregroundColor: cs.primary,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                    IconButton(
                      onPressed: widget.onDismiss,
                      tooltip: _label('收起数学键盘'),
                      icon: const Icon(Icons.keyboard_hide, size: 20),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.standard,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ];
                  final count = navigation.length + actions.length;
                  // Use the full slot for taps on narrow screens. Scroll only below 28 dp per action.
                  final slotWidth = (toolbarConstraints.maxWidth / count).clamp(
                    28.0,
                    38.0,
                  );
                  final gap = (slotWidth - 36).clamp(0.0, 2.0);
                  Widget slot(Widget button) => SizedBox(
                    width: slotWidth,
                    height: toolbarHeight,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: gap / 2),
                      child: button,
                    ),
                  );
                  return Semantics(
                    label: '${widget.activeLabel} · ${_label(widget.location)}',
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.trackpad,
                        },
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: toolbarConstraints.maxWidth < slotWidth * count
                              ? slotWidth * count
                              : toolbarConstraints.maxWidth,
                          child: Row(
                            children: [
                              ...navigation.map(slot),
                              const Spacer(),
                              ...actions.map(slot),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
            final categoryHeading = SizedBox(
              height: headingHeight,
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _categoryScrollController,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          for (final category in _categoryOrder)
                            Padding(
                              key: _categoryKeys[category],
                              padding: const EdgeInsets.only(right: 4),
                              child: ChoiceChip(
                                label: Text(_label(category)),
                                selected: category == _category,
                                selectedColor: cs.primaryContainer,
                                labelStyle: TextStyle(
                                  color: category == _category
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                                showCheckmark: false,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                onSelected: (_) => _selectCategory(category),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: _label('全选、复制、剪切与粘贴'),
                    enabled: widget.enabled,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    onSelected: (action) => widget.onCommand(
                      action == 'selectAll' ? 'command' : 'clipboard',
                      action,
                    ),
                    itemBuilder: (_) => [
                      for (final entry in {
                        'selectAll': _label('全选'),
                        'copy': _label('复制 LaTeX'),
                        'cut': _label('剪切'),
                        'paste': _label('粘贴公式'),
                      }.entries)
                        PopupMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    icon: const Icon(Icons.more_horiz, size: 20),
                  ),
                  IconButton(
                    tooltip: _label('全部符号分类'),
                    icon: const Icon(Icons.apps, size: 20),
                    onPressed: _showCategoryOrderDialog,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                  ),
                ],
              ),
            );
            final keyRows = _category == '希腊字母' ? 5 : 4;
            const keyAreaPadding = 20.0;
            final keyAreaHeight = _keyHeight * keyRows + keyAreaPadding;
            final availableSlack = constraints.hasBoundedHeight
                ? constraints.maxHeight -
                      toolbarHeight -
                      headingHeight -
                      pagerHeight -
                      keyAreaHeight
                : 0.0;
            final mediaQuery = MediaQuery.of(context);
            final bottomSafeInset =
                (mediaQuery.viewPadding.bottom - mediaQuery.viewInsets.bottom)
                    .clamp(0.0, mediaQuery.viewPadding.bottom)
                    .toDouble();
            final balancedNavigationGap =
                ((availableSlack - bottomSafeInset) / 2)
                    .clamp(0.0, double.infinity)
                    .toDouble();
            final inlinePager =
                constraints.maxWidth >= 360 &&
                constraints.maxHeight >= toolbarHeight + headingHeight + 30 &&
                constraints.maxHeight < 180;
            if (constraints.maxHeight < 180 && !inlinePager) {
              // Below one toolbar plus pager, let both scroll together.
              final pinPager =
                  constraints.maxHeight >= pagerHeight + toolbarHeight;
              return Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _keyScrollController,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          toolbar,
                          categoryHeading,
                          _keyArea(),
                          if (!pinPager) _pageNavigation(height: pagerHeight),
                        ],
                      ),
                    ),
                  ),
                  if (pinPager) _pageNavigation(height: pagerHeight),
                ],
              );
            }
            return Column(
              mainAxisSize: constraints.hasBoundedHeight
                  ? MainAxisSize.max
                  : MainAxisSize.min,
              children: [
                toolbar,
                if (inlinePager)
                  Row(
                    children: [
                      Expanded(child: categoryHeading),
                      _pageNavigation(height: headingHeight),
                    ],
                  )
                else
                  categoryHeading,
                if (constraints.hasBoundedHeight)
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _keyScrollController,
                      child: _keyArea(),
                    ),
                  )
                else
                  _keyArea(),
                if (!inlinePager) _pageNavigation(height: pagerHeight),
                if (balancedNavigationGap > 0)
                  SizedBox(height: balancedNavigationGap),
              ],
            );
          },
        ),
      ),
    );
  }

  double _resolveKeyHeight(BoxConstraints constraints, double scale) {
    final preferredHeight = (44 * (scale.isFinite && scale > 0 ? scale : 1))
        .clamp(24.0, 72.0)
        .toDouble();
    var height = preferredHeight;
    if (constraints.hasBoundedHeight) {
      // Reserve room for the compact toolbars and page controls.
      final fixedHeight = constraints.maxHeight < 280 ? 124.0 : 144.0;
      final rowCount = _category == '希腊字母' ? 5 : 4;
      final rowHeight = (constraints.maxHeight - fixedHeight) / rowCount;
      height = height < rowHeight
          ? height
          : rowHeight.clamp(24.0, 72.0).toDouble();
    }
    if (constraints.hasBoundedWidth) {
      // Limit enlarged keys to their cell width without shrinking the default.
      final columnCount = _category == '字母' ? 10 : 6;
      final columnWidth = (constraints.maxWidth - 12) / columnCount - 4;
      final widthLimit = columnWidth < 44 && preferredHeight >= 44
          ? 44.0
          : columnWidth;
      height = height < widthLimit
          ? height
          : widthLimit.clamp(24.0, 72.0).toDouble();
    }
    return height;
  }

  Widget _grid(String category, int page) {
    final keys = category == '希腊字母' && _shifted
        ? _greekUpperKeys
        : _groups[category]!;
    final pageCount = _pageCountFor(category);
    final keysPerPage = (keys.length / pageCount).ceil();
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
      child: category == '字母'
          ? _latinKeys()
          : Column(
              children: [
                for (var row = 0; row < 4; row++)
                  Row(
                    children: [
                      for (var col = 0; col < 6; col++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: _key(
                              col < 3
                                  ? (row * 3 + col < keysPerPage &&
                                            page * keysPerPage + row * 3 + col <
                                                keys.length
                                        ? keys[page * keysPerPage +
                                              row * 3 +
                                              col]
                                        : null)
                                  : _MathKey(
                                      _numbers[row * 3 + col - 3],
                                      _numbers[row * 3 + col - 3],
                                      command:
                                          _numbers[row * 3 + col - 3] == '⌫'
                                          ? 'deleteBackward'
                                          : null,
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
    );
  }

  Widget _slide(String category, int page, {bool neighbor = false}) =>
      AnimatedBuilder(
        key: ValueKey((category, page)),
        animation: _offset,
        child: KeyedSubtree(
          key: ValueKey('$category-$page'),
          child: _grid(category, page),
        ),
        builder: (context, child) {
          final dx = _offset.value;
          if (neighbor && dx == 0) return const SizedBox.shrink();
          return ExcludeFocus(
            excluding: neighbor,
            child: ExcludeSemantics(
              excluding: neighbor,
              child: IgnorePointer(
                ignoring: neighbor,
                child: FractionalTranslation(
                  translation: Offset(neighbor ? dx - dx.sign : dx, 0),
                  child: child,
                ),
              ),
            ),
          );
        },
      );

  Widget _keyArea() {
    final pageCount = _pageCountFor(_category);
    final currentPage = _category == '字母' ? 1 : _page + 1;
    final canPrevious = _canNavigate(-1);
    final canNext = _canNavigate(1);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: _label('符号键盘'),
          value: '$currentPage/$pageCount',
          increasedValue: canNext ? _nextPositionLabel(1) : null,
          decreasedValue: canPrevious ? _nextPositionLabel(-1) : null,
          hint: _label('使用增减操作切换符号页'),
          onIncrease: canNext ? () => _changePosition(1) : null,
          onDecrease: canPrevious ? () => _changePosition(-1) : null,
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) => _handleKeyGridKeyEvent(event),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                // Flutter also reports an accepted drag as ended on pointer cancel.
                return Listener(
                  onPointerCancel: (_) => _dragCanceled = true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragStart: (_) {
                      _dragCanceled = false;
                      _offset.stop();
                      _keyGridDragDistance = _offset.value * width;
                    },
                    onHorizontalDragUpdate: (details) =>
                        _updateKeyGridDrag(details, width),
                    onHorizontalDragEnd: _endKeyGridDrag,
                    child: ClipRect(
                      child: Stack(
                        children: [
                          _slide(_category, _page),
                          if (_neighbor case final other?)
                            _slide(other.category, other.page, neighbor: true),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (_category == '希腊字母')
          LayoutBuilder(
            builder: (context, constraints) => SizedBox(
              width: constraints.maxWidth,
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: OverflowBar(
                  alignment: MainAxisAlignment.start,
                  spacing: 4,
                  overflowAlignment: OverflowBarAlignment.start,
                  overflowDirection: VerticalDirection.down,
                  children: [
                    SizedBox(width: 44, child: _shiftKey()),
                    Text(_label('大小写')),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _pageNavigation({double height = 44}) {
    final pageCount = _pageCountFor(_category);
    final currentPage = _category == '字母' ? 1 : _page + 1;
    return SizedBox(
      height: height,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: _label('上一页'),
            onPressed: _canNavigate(-1) ? () => _changePosition(-1) : null,
            icon: const Icon(Icons.chevron_left),
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints(minWidth: 36, minHeight: height),
            padding: EdgeInsets.zero,
          ),
          IgnorePointer(
            child: Semantics(
              label: _label('第 $currentPage 页，共 $pageCount 页'),
              child: Text('$currentPage/$pageCount'),
            ),
          ),
          IconButton(
            tooltip: _label('下一页'),
            onPressed: _canNavigate(1) ? () => _changePosition(1) : null,
            icon: const Icon(Icons.chevron_right),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 44),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }

  Widget _latinKeys() => Column(
    children: [
      Row(
        children: [
          for (final number in '1234567890'.split(''))
            _latinCell(_key(_MathKey(number, number))),
        ],
      ),
      for (var row = 0; row < _latinRows.length; row++)
        Row(
          children: [
            if (row == 1) const Spacer(),
            if (row == 2) _latinCell(_shiftKey(), flex: 3),
            for (final letter in _latinRows[row].split(''))
              _latinCell(
                _key(
                  _MathKey(
                    _shifted ? letter.toUpperCase() : letter,
                    _shifted ? letter.toUpperCase() : letter,
                  ),
                ),
                flex: row == 0 ? 1 : 2,
              ),
            if (row == 1) const Spacer(),
            if (row == 2)
              _latinCell(
                _key(const _MathKey('.', '.', description: '小数点')),
                flex: 2,
              ),
            if (row == 2)
              _latinCell(
                _key(const _MathKey('⌫', '', command: 'deleteBackward')),
                flex: 3,
              ),
          ],
        ),
    ],
  );

  Widget _latinCell(Widget child, {int flex = 1}) => Expanded(
    flex: flex,
    child: Padding(padding: const EdgeInsets.all(2), child: child),
  );

  void _toggleShift() => setState(() => _shifted = !_shifted);

  Widget _shiftKey() => Semantics(
    key: const ValueKey('math-keyboard-shift'),
    label: _label('Shift'),
    button: true,
    enabled: widget.enabled,
    toggled: _shifted,
    excludeSemantics: true,
    onTap: widget.enabled ? _toggleShift : null,
    child: Tooltip(
      excludeFromSemantics: true,
      message: _label(_shifted ? 'Shift：大写已开启，切换小写' : 'Shift：小写，切换大写'),
      child: SizedBox(
        height: _keyHeight,
        child: FilledButton.tonal(
          style: FilledButton.styleFrom(
            backgroundColor: _shifted
                ? Theme.of(context).colorScheme.primary
                : null,
            foregroundColor: _shifted
                ? Theme.of(context).colorScheme.onPrimary
                : null,
            padding: const EdgeInsets.all(2),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MathUiTokens.cornerRadius),
            ),
          ),
          onPressed: widget.enabled ? _toggleShift : null,
          child: Icon(_shifted ? Icons.keyboard_capslock : Icons.arrow_upward),
        ),
      ),
    ),
  );

  Widget _navigate(IconData icon, String label, String direction) => IconButton(
    icon: Icon(icon, size: 20),
    tooltip: _label(label),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.standard,
    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: widget.enabled && widget.supportsStructuralNavigation
        ? () => widget.onCommand('navigate', direction)
        : null,
  );

  Widget _action(IconData icon, String label, String command) => IconButton(
    icon: Icon(icon, size: 20),
    tooltip: _label(label),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.standard,
    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: widget.enabled
        ? () => widget.onCommand('command', command)
        : null,
  );

  Widget _key(_MathKey? key) => SizedBox(
    height: _keyHeight,
    child: key == null
        ? const SizedBox.shrink()
        : Tooltip(
            message: _label(key.description ?? key.label),
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.all(2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    MathUiTokens.cornerRadius,
                  ),
                ),
              ),
              onPressed:
                  !widget.enabled ||
                      (!widget.supportsStructuredEditing &&
                          key.requiresStructuredEditing)
                  ? null
                  : () => widget.onCommand(
                      key.command == null ? 'insert' : 'command',
                      key.command ?? key.value,
                    ),
              child: key.label == '⌫'
                  ? const Icon(Icons.backspace_outlined, size: 20)
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Math.tex(
                        key.label,
                        textStyle: const TextStyle(fontSize: 18),
                        onErrorFallback: (_) => Text(
                          _label(key.label),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
            ),
          ),
  );
}

class _MathKey {
  final String label, value;
  final String? command, description;
  const _MathKey(this.label, this.value, {this.command, this.description});

  bool get requiresStructuredEditing =>
      value.contains('#') ||
      const {
        'addRowAfter',
        'addColumnAfter',
        'removeRow',
        'removeColumn',
      }.contains(command);
}

typedef NumericMathInsert = void Function(String text, {int? cursorFromEnd});

/// Numeric-only text input for parameter expressions. The keys expose no
/// variables or named constants; function names are inserted only by the
/// square-root and absolute-value templates.
class MathNumericKeyboard extends StatelessWidget {
  final String activeLabel;

  /// When supplied, keeps the active expression editable above the keys.
  final TextEditingController? controller;
  final String Function(String sourceText)? labelResolver;
  final NumericMathInsert onInsert;
  final VoidCallback onBackspace;
  final ValueChanged<int> onMoveCaret;
  final VoidCallback onDismiss;

  const MathNumericKeyboard({
    super.key,
    required this.activeLabel,
    this.controller,
    this.labelResolver,
    required this.onInsert,
    required this.onBackspace,
    required this.onMoveCaret,
    required this.onDismiss,
  });

  static const _rows = <List<_NumericMathKey>>[
    [
      _NumericMathKey('7', '7'),
      _NumericMathKey('8', '8'),
      _NumericMathKey('9', '9'),
      _NumericMathKey('+', '+'),
      _NumericMathKey('−', '-'),
      _NumericMathKey('×', '*'),
    ],
    [
      _NumericMathKey('4', '4'),
      _NumericMathKey('5', '5'),
      _NumericMathKey('6', '6'),
      _NumericMathKey('÷', '/'),
      _NumericMathKey('(', '('),
      _NumericMathKey(')', ')'),
    ],
    [
      _NumericMathKey('1', '1'),
      _NumericMathKey('2', '2'),
      _NumericMathKey('3', '3'),
      _NumericMathKey('√', 'sqrt()', cursorFromEnd: 1, description: '平方根'),
      _NumericMathKey('|□|', 'abs()', cursorFromEnd: 1, description: '绝对值'),
      _NumericMathKey('^', '^()', cursorFromEnd: 1, description: '乘方'),
    ],
    [
      _NumericMathKey('0', '0'),
      _NumericMathKey('.', '.'),
      _NumericMathKey.action('⌫', _NumericMathAction.backspace),
      _NumericMathKey('□/□', '()/()', cursorFromEnd: 4, description: '分数'),
      _NumericMathKey.action('←', _NumericMathAction.moveLeft),
      _NumericMathKey.action('→', _NumericMathAction.moveRight),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    String label(String source) => labelResolver?.call(source) ?? source;
    final title = '$activeLabel · ${label('数学键盘（仅数值）')}';
    return Material(
      color: colors.surfaceContainer,
      child: SafeArea(
        top: false,
        child: TextFieldTapRegion(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      if (controller == null) const SizedBox(width: 8),
                      Expanded(
                        child: controller != null
                            ? TextField(
                                controller: controller,
                                autofocus: true,
                                selectAllOnFocus: false,
                                keyboardType: TextInputType.none,
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: colors.surface,
                                  labelText: title,
                                  isDense: true,
                                  border: const OutlineInputBorder(),
                                ),
                              )
                            : Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                      ),
                      IconButton(
                        onPressed: onDismiss,
                        tooltip: label('收起数学键盘'),
                        icon: const Icon(Icons.keyboard_hide),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final row in _rows)
                          Row(
                            children: [
                              for (final key in row)
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: SizedBox(
                                      height: 44,
                                      child: Tooltip(
                                        message: label(
                                          key.description ?? key.label,
                                        ),
                                        child: FilledButton.tonal(
                                          style: FilledButton.styleFrom(
                                            padding: const EdgeInsets.all(2),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    MathUiTokens.cornerRadius,
                                                  ),
                                            ),
                                          ),
                                          onPressed: () => _press(key),
                                          child:
                                              key.action ==
                                                  _NumericMathAction.backspace
                                              ? const Icon(
                                                  Icons.backspace_outlined,
                                                  size: 20,
                                                )
                                              : Text(
                                                  key.label,
                                                  maxLines: 1,
                                                  style: const TextStyle(
                                                    fontSize: 18,
                                                  ),
                                                ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _press(_NumericMathKey key) {
    switch (key.action) {
      case _NumericMathAction.backspace:
        onBackspace();
        return;
      case _NumericMathAction.moveLeft:
        onMoveCaret(-1);
        return;
      case _NumericMathAction.moveRight:
        onMoveCaret(1);
        return;
      case null:
        onInsert(key.value!, cursorFromEnd: key.cursorFromEnd);
        return;
    }
  }
}

enum _NumericMathAction { backspace, moveLeft, moveRight }

class _NumericMathKey {
  final String label;
  final String? value;
  final int? cursorFromEnd;
  final _NumericMathAction? action;
  final String? description;

  const _NumericMathKey(
    this.label,
    this.value, {
    this.cursorFromEnd,
    this.description,
  }) : action = null;

  const _NumericMathKey.action(this.label, this.action)
    : value = null,
      cursorFromEnd = null,
      description = null;
}

const _defaultCategoryOrder = <String>[
  '常用',
  '字母',
  '指数/对数',
  '函数',
  '常量',
  '括号/区间',
  '关系',
  '希腊字母',
  '希腊变体',
  '微积分',
  '集合/逻辑',
  '矩阵',
  '箭头',
  '样式',
];

const _categoryDescriptions = {
  '常用': '四则运算、分数、根式与下标',
  '指数/对数': '指数、自然常数 e 与不同底数的对数',
  '函数': '三角、双曲与其他常用函数',
  '常量': '圆周率、自然常数与常用数值',
  '括号/区间': '成对括号、绝对值与区间',
  '关系': '等式、不等式与常用关系符号',
  '微积分': '求和、积分、极限与导数',
  '集合/逻辑': '数集、集合运算与逻辑符号',
  '矩阵': '矩阵、行列式、分段式与行列编辑',
  '箭头': '方向、映射与带注释的箭头',
  '样式': '重音、上下标注与数学字体',
  '字母': 'QWERTY 全部 26 个拉丁字母，Shift 切换大小写',
  '希腊字母': '全部 24 个希腊字母，Shift 切换大小写',
  '希腊变体': '常用希腊字母变体',
};

const _exponentialDescriptions = {
  'e': '自然常数 e',
  'exp': '指数函数 exp（底数 e）',
  'ln': '自然对数 ln',
  'log10': '常用对数（底数 10）',
  'log2': '二进制对数（底数 2）',
  'logbase': '指定底数的对数：先填底数',
  'power': '幂：选区或左侧完整项作为底数',
  'power2': '2 的幂',
  'power10': '10 的幂',
};

const _inverseFunctionLabels = {
  'arccot': 'acot',
  'arcsec': 'asec',
  'arccsc': 'acsc',
  'arsinh': 'asinh',
  'arcosh': 'acosh',
  'artanh': 'atanh',
};

// Only standalone keyboard commands need separators in the source editor.
final mathKeyboardControlWords = Set<String>.unmodifiable({
  for (final group in [..._groups.values, _MathKeyboardState._greekUpperKeys])
    for (final key in group)
      if (RegExp(r'^\\[a-zA-Z]+$').hasMatch(key.value)) key.value,
});

final Map<String, List<_MathKey>> _groups = {
  '常用': const [
    _MathKey(r'\frac{a}{b}', r'\frac{#0}{#?}', description: '分数：选区放入分子'),
    _MathKey('x', 'x'),
    _MathKey('+', '+', description: '加法'),
    _MathKey(r'x^n', r'#@^{#?}', description: '幂：进入指数'),
    _MathKey('y', 'y'),
    _MathKey('−', '-', description: '减法'),
    _MathKey(r'\sqrt{x}', r'\sqrt{#0}'),
    _MathKey('e', 'e'),
    _MathKey('×', r'\times', description: '乘法'),
    _MathKey(r'\left(x\right)', r'\left(#0\right)'),
    _MathKey('=', '=', description: '等于'),
    _MathKey('÷', r'\div', description: '除法'),
    _MathKey(r'\cdot', r'\cdot', description: '乘法（点号）'),
    _MathKey(r'\pi', r'\pi'),
    _MathKey(r'x^2', r'#@^{2}', description: '平方：选区或左侧完整项'),
    _MathKey(r'\sqrt[n]{x}', r'\sqrt[#?]{#0}'),
    _MathKey(r'x_n', r'#@_{#?}'),
    _MathKey(r'\left|x\right|', r'\left|#0\right|'),
    _MathKey(r'\pm', r'\pm'),
    _MathKey(r'\%', r'\%', description: '百分比：左侧表达式除以 100'),
    _MathKey(r'\operatorname{mod}', r'\bmod', description: '余数 / 取模'),
    _MathKey(r'\infty', r'\infty'),
    _MathKey(', ', ','),
    _MathKey(r'\mp', r'\mp'),
  ],
  '指数/对数': [
    for (final input in mathExponentialInputs)
      _MathKey(
        input.label,
        input.latex,
        description: _exponentialDescriptions[input.name] ?? input.name,
      ),
    // Legacy bare log keeps its natural-log meaning in the numeric evaluator.
    _MathKey(r'\log', r'\log\left(#0\right)', description: '对数 log（默认自然底数 e）'),
  ],
  '函数': [
    for (final input in mathUnaryInputs)
      if (!['ln', 'log', 'exp'].contains(input.name))
        _MathKey(
          input.label,
          input.latex,
          description:
              [
                'sin',
                'cos',
                'tan',
                'cot',
                'sec',
                'csc',
                'asin',
                'acos',
                'atan',
              ].contains(input.name)
              ? '${input.name}（角度用弧度）'
              : input.name,
        ),
    for (final input in mathBinaryInputs)
      if (!['log', 'pow'].contains(input.name))
        _MathKey(input.label, input.latex, description: input.name),
    for (final name in ['min', 'max', 'gcd'])
      _MathKey('\\$name', '\\$name\\left(#0,#?\\right)'),
    for (final name in ['arg', 'Re', 'Im'])
      _MathKey('\\$name', '\\$name\\left(#0\\right)'),
    for (final name in [
      'arccot',
      'arcsec',
      'arccsc',
      'arsinh',
      'arcosh',
      'artanh',
    ])
      _MathKey(
        '\\operatorname{${_inverseFunctionLabels[name]!}}',
        '\\operatorname{$name}\\left(#0\\right)',
        description: '${_inverseFunctionLabels[name]}（公式排版）',
      ),
  ],
  '常量': [
    for (final input in mathConstantInputs)
      _MathKey(input.label, input.latex, description: input.name),
    const _MathKey(r'\infty', r'\infty'),
  ],
  '希腊字母': [
    for (final name in mathGreekLowerNames)
      _MathKey('\\$name', '\\$name', description: name),
  ],
  '希腊变体': [
    for (final name in mathGreekVariantNames)
      _MathKey('\\$name', '\\$name', description: name),
  ],
  '微积分': const [
    _MathKey(r'\sum', r'\sum_{#?}^{#?}#0'),
    _MathKey(r'\prod', r'\prod_{#?}^{#?}#0'),
    _MathKey(r'\int', r'\int_{#?}^{#?}#0\,\mathrm{d}x'),
    _MathKey(r'\iint', r'\iint_{#?}#0'),
    _MathKey(r'\oint', r'\oint_{#?}#0'),
    _MathKey(r'\lim', r'\lim_{x\to#?}#0'),
    _MathKey(
      r'\frac{\mathrm{d}}{\mathrm{d}x}',
      r'\frac{\mathrm{d}}{\mathrm{d}x}\left(#0\right)',
    ),
    _MathKey(r'\frac{\partial}{\partial x}', r'\frac{\partial #0}{\partial x}'),
    _MathKey(r'\partial', r'\partial'),
    _MathKey(r'\nabla', r'\nabla'),
    _MathKey(r'x^{\prime}', r'#@^{\prime}', description: '导数撇号：选区或左侧完整项'),
    _MathKey(r'\limsup', r'\limsup_{x\to#?}#0'),
    _MathKey(r'\liminf', r'\liminf_{x\to#?}#0'),
    _MathKey(r'\iiint', r'\iiint_{#?}#0'),
  ],
  '矩阵': const [
    _MathKey(
      r'\begin{pmatrix}a&b\\c&d\end{pmatrix}',
      r'\begin{pmatrix}#?&#?\\#?&#?\end{pmatrix}',
      description: '圆括号矩阵（2×2）',
    ),
    _MathKey(
      r'\begin{bmatrix}a&b\\c&d\end{bmatrix}',
      r'\begin{bmatrix}#?&#?\\#?&#?\end{bmatrix}',
      description: '方括号矩阵（2×2）',
    ),
    _MathKey(
      r'\begin{matrix}a&b\\c&d\end{matrix}',
      r'\begin{matrix}#?&#?\\#?&#?\end{matrix}',
      description: '无括号矩阵（2×2）',
    ),
    _MathKey(
      r'\begin{vmatrix}a&b\\c&d\end{vmatrix}',
      r'\begin{vmatrix}#?&#?\\#?&#?\end{vmatrix}',
      description: '行列式（2×2）',
    ),
    _MathKey(
      r'\begin{Vmatrix}a&b\\c&d\end{Vmatrix}',
      r'\begin{Vmatrix}#?&#?\\#?&#?\end{Vmatrix}',
      description: '双竖线矩阵（2×2）',
    ),
    _MathKey(
      r'\begin{cases}a&x>0\\b&x\le0\end{cases}',
      r'\begin{cases}#?&#?\\#?&#?\end{cases}',
      description: '分段式：每行填表达式和条件',
    ),
    _MathKey(r'\binom{n}{k}', r'\binom{#0}{#?}'),
    _MathKey('加行', '', command: 'addRowAfter', description: '在矩阵当前行后加行'),
    _MathKey('加列', '', command: 'addColumnAfter', description: '在矩阵当前列后加列'),
    _MathKey('删行', '', command: 'removeRow', description: '删除矩阵当前行'),
    _MathKey('删列', '', command: 'removeColumn', description: '删除矩阵当前列'),
  ],
  '集合/逻辑': [
    for (final letter in ['N', 'Z', 'Q', 'R', 'C'])
      _MathKey('\\mathbb{$letter}', '\\mathbb{$letter}'),
    for (final symbol in [
      r'\in',
      r'\notin',
      r'\subset',
      r'\subseteq',
      r'\supset',
      r'\supseteq',
      r'\cup',
      r'\cap',
      r'\setminus',
      r'\emptyset',
      r'\forall',
      r'\exists',
      r'\neg',
      r'\land',
      r'\lor',
      r'\mid',
    ])
      _MathKey(symbol, symbol),
    _MathKey(r'\bigcup', r'\bigcup_{#?}^{#?}#0'),
    _MathKey(r'\bigcap', r'\bigcap_{#?}^{#?}#0'),
    _MathKey(r'\coprod', r'\coprod_{#?}^{#?}#0'),
  ],
  '关系': [
    for (final symbol in [
      r'\ne',
      r'\le',
      r'\ge',
      '<',
      '>',
      r'\approx',
      r'\equiv',
      r'\propto',
      r'\sim',
      r'\simeq',
      r'\cong',
      r'\ll',
      r'\gg',
      r'\perp',
      r'\parallel',
      r'\angle',
      r'\circ',
      r'\cdots',
      r'\vdots',
      r'\ddots',
      r'\colon',
    ])
      _MathKey(symbol, symbol),
  ],
  '箭头': [
    for (final symbol in [
      r'\to',
      r'\leftarrow',
      r'\leftrightarrow',
      r'\Rightarrow',
      r'\Leftarrow',
      r'\Leftrightarrow',
      r'\mapsto',
      r'\uparrow',
      r'\downarrow',
      r'\updownarrow',
    ])
      _MathKey(symbol, symbol),
    const _MathKey(
      r'\xrightarrow[b]{a}',
      r'\xrightarrow[#?]{#0}',
      description: '右箭头：选区作为上方标注，再填下方标注',
    ),
    const _MathKey(
      r'\xleftarrow[b]{a}',
      r'\xleftarrow[#?]{#0}',
      description: '左箭头：选区作为上方标注，再填下方标注',
    ),
  ],
  '括号/区间': const [
    _MathKey(r'\left(x\right)', r'\left(#0\right)'),
    _MathKey('(', '(', description: '左圆括号'),
    _MathKey(')', ')', description: '右圆括号'),
    _MathKey(r'\left[x\right]', r'\left[#0\right]'),
    _MathKey(r'\left\{x\right\}', r'\left\{#0\right\}'),
    _MathKey(r'\langle x\rangle', r'\left\langle#0\right\rangle'),
    _MathKey(r'\left|x\right|', r'\left|#0\right|'),
    _MathKey(r'\left\|x\right\|', r'\left\|#0\right\|'),
    _MathKey(r'[a,b]', r'\left[#0,#?\right]', description: '闭区间 [a,b]'),
    _MathKey(r'(a,b)', r'\left(#0,#?\right)', description: '开区间 (a,b)'),
    _MathKey(r'[a,b)', r'\left[#0,#?\right)', description: '左闭右开区间 [a,b)'),
    _MathKey(r'(a,b]', r'\left(#0,#?\right]', description: '左开右闭区间 (a,b]'),
    _MathKey(r'\lfloor x\rfloor', r'\left\lfloor#0\right\rfloor'),
    _MathKey(r'\lceil x\rceil', r'\left\lceil#0\right\rceil'),
  ],
  '样式': [
    for (final name in [
      'vec',
      'hat',
      'bar',
      'dot',
      'ddot',
      'overline',
      'underline',
      'overbrace',
      'underbrace',
      'overrightarrow',
      'overleftarrow',
      'widetilde',
      'widehat',
    ])
      _MathKey('\\$name{x}', '\\$name{#0}'),
    const _MathKey(
      r'\overset{a}{x}',
      r'\overset{#?}{#0}',
      description: '上方标注：选区作为主体',
    ),
    const _MathKey(
      r'\underset{a}{x}',
      r'\underset{#?}{#0}',
      description: '下方标注：选区作为主体',
    ),
    for (final name in [
      'mathrm',
      'mathbf',
      'mathit',
      'mathbb',
      'mathcal',
      'mathfrak',
      'mathsf',
      'mathtt',
    ])
      _MathKey('\\$name{A}', '\\$name{#0}'),
  ],
  '字母': [
    for (final letter in 'abcdefghijklmnopqrstuvwxyz'.split(''))
      _MathKey(letter, letter),
  ],
};
