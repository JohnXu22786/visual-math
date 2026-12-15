import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  for (final three in [false, true]) {
    testWidgets('${three ? '3D' : '2D'} tools follow alignment alone', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 360));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final align = ValueNotifier(Alignment.centerLeft);
      addTearDown(align.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<Alignment>(
              valueListenable: align,
              child: SizedBox(
                width: 640,
                height: 320,
                child: three ? const MathCanvas3D() : const MathCanvas(),
              ),
              builder: (_, a, c) => Align(alignment: a, child: c),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byTooltip(three ? '3D 绘图工具' : '绘图工具');
      await tester.tap(button);
      await tester.pumpAndSettle();

      final panel = find.byType(SingleChildScrollView);
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      scroll.jumpTo(24);
      await tester.pumpAndSettle();
      for (final alignment in [
        Alignment.center,
        Alignment.centerRight,
        Alignment.centerLeft,
      ]) {
        align.value = alignment;
        await tester.pumpAndSettle();
        expect(
          tester.getRect(panel).right,
          tester.getRect(button).right.clamp(0, 1188),
        );
        expect(
          tester.state<ScrollableState>(find.byType(Scrollable)).position,
          same(scroll),
        );
        expect(scroll.pixels, 24);
      }
      await tester.ensureVisible(find.text('坐标轴'));
      await tester.tap(find.text('坐标轴'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Switch>(
              find.descendant(
                of: find.widgetWithText(ListTile, '坐标轴'),
                matching: find.byType(Switch),
              ),
            )
            .value,
        isFalse,
      );
      align.value = Alignment.centerRight;
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(CloseButton));
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
    });
  }

  testWidgets(
    'tools settle while the canvas is collapsed and follow its return',
    (tester) async {
      final width = ValueNotifier(640.0);
      addTearDown(width.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: width,
              child: const SizedBox(
                width: 640,
                height: 480,
                child: MathCanvas(),
              ),
              builder: (_, w, child) => SizedBox(
                width: w,
                child: FittedBox(child: child),
              ),
            ),
          ),
        ),
      );
      final button = find.byTooltip('绘图工具');
      await tester.tap(button);
      await tester.pumpAndSettle();
      final panel = find.byType(SingleChildScrollView);
      final before = tester.getRect(panel);
      width.value = 0;
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 2),
      );
      expect(tester.getRect(panel), before);
      width.value = 720;
      await tester.pumpAndSettle();
      expect(tester.getRect(panel).right, tester.getRect(button).right);
    },
  );

  testWidgets(
    '2D tools stay open for consecutive changes and close with Escape',
    (tester) async {
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MathCanvas(key: key)),
        ),
      );
      await tester.tap(find.byIcon(Icons.auto_awesome));
      await tester.pumpAndSettle();
      expect(find.text('分析与测量'), findsOneWidget);
      expect(find.text('视图与显示'), findsOneWidget);
      expect(find.text('定积分与面积'), findsNothing);
      for (final label in ['坐标轴', '网格']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Switch>(
                find.descendant(
                  of: find.widgetWithText(ListTile, label),
                  matching: find.byType(Switch),
                ),
              )
              .value,
          isFalse,
        );
      }
      expect(key.currentState!.showAxes, isFalse);
      expect(key.currentState!.showGrid, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('视图与显示'), findsNothing);
    },
  );
  testWidgets('3D phone sheet scrolls to the last view and dismisses', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: MathCanvas3D()),
      ),
    );
    await tester.tap(find.byTooltip('3D 绘图工具'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('显示与投影'), findsOneWidget);
    await tester.ensureVisible(find.text('侧视 yOz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('侧视 yOz'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('open tools follow window bounds and leave with the canvas', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: visible,
            builder: (_, show, _) => show
                ? const Center(child: SizedBox(width: 640, child: MathCanvas()))
                : const SizedBox(),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('绘图工具'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(1000, 600));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(SingleChildScrollView)).right, 812);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    showDialog<void>(
      context: tester.element(find.byType(MathCanvas)),
      builder: (_) => const AlertDialog(title: Text("Host")),
    );
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(400, 600));
    await tester.pumpAndSettle();
    expect(find.text("Host"), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(400, 320));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(BottomSheet)).height,
      lessThanOrEqualTo(272),
    );
    await tester.binding.setSurfaceSize(const Size(800, 600));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('分析与测量'), findsOneWidget);
    visible.value = false;
    await tester.binding.setSurfaceSize(const Size(900, 600));
    await tester.pumpAndSettle();
    expect(find.text('分析与测量'), findsNothing);
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      isFalse,
    );
  });

  testWidgets(
    'embedded 3D sheet uses local navigator and tracks host projection',
    (tester) async {
      final controller = MathCanvas3DController();
      addTearDown(controller.dispose);
      final nested = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: nested,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: SizedBox(
                  width: 360,
                  child: MathCanvas3D(controller: controller),
                ),
              ),
            ),
          ),
        ),
      );
      await controller.setObjects([Object3D.point(Point3D.origin)]);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(MathCanvas3D)));
      await tester.pumpAndSettle();
      expect(controller.selectedPoint?.point, Point3D.origin);
      await tester.tap(find.byTooltip('3D 绘图工具'));
      await tester.pumpAndSettle();
      expect(nested.currentState!.canPop(), isTrue);
      expect(find.byType(BottomSheet), findsOneWidget);
      await controller.setObjects(const []);
      await tester.pumpAndSettle();
      expect(controller.selectedPoint, isNull);
      expect(find.byType(BottomSheet), findsOneWidget);
      for (final type in [
        ProjectionType.perspective,
        ProjectionType.parallel,
      ]) {
        await controller.setProjectionType(type);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ListTile>(find.widgetWithText(ListTile, '平行投影'))
              .selected,
          type == ProjectionType.parallel,
        );
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('moving a canvas between navigators preserves both host pages', (
    tester,
  ) async {
    final moved = ValueNotifier(false);
    addTearDown(moved.dispose);
    final canvas = MathCanvas(key: GlobalKey());
    final keys = [GlobalKey<NavigatorState>(), GlobalKey<NavigatorState>()];
    await tester.binding.setSurfaceSize(const Size(1100, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            for (final i in [0, 1])
              SizedBox(
                width: i == 0 ? 400 : 700,
                child: Navigator(
                  key: keys[i],
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: ValueListenableBuilder(
                        valueListenable: moved,
                        builder: (_, value, _) =>
                            value == (i == 1) ? canvas : Text('Page $i'),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    await tester.tap(find.byTooltip('绘图工具'));
    await tester.pumpAndSettle();
    moved.value = true;
    await tester.pumpAndSettle();
    expect(keys.first.currentState!.canPop(), isFalse);
    expect(keys.last.currentState!.canPop(), isTrue);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byTooltip('绘图工具'), findsOneWidget);
    expect(find.text('Page 0'), findsOneWidget);
  });
  testWidgets('nested navigator resize switches tools for a fixed child', (
    tester,
  ) async {
    final width = ValueNotifier(400.0);
    addTearDown(width.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          bottomSheetTheme: const BottomSheetThemeData(
            constraints: BoxConstraints(maxWidth: 360),
          ),
        ),
        home: Center(
          child: ValueListenableBuilder(
            valueListenable: width,
            builder: (_, w, child) => SizedBox(width: w, child: child),
            child: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const Scaffold(
                  body: FittedBox(
                    child: SizedBox(
                      width: 640,
                      height: 480,
                      child: MathCanvas(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('绘图工具'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    width.value = 800;
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('分析与测量'), findsOneWidget);
    width.value = 400;
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
