import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('startup follows brightness changes while checks are visible', (
    tester,
  ) async {
    final platform = tester.platformDispatcher;
    platform.platformBrightnessTestValue = Brightness.light;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(
      MaterialApp(
        darkTheme: ThemeData.dark(),
        home: const VisualMathStartupPage(
          progress: .5,
          status: 'Checking',
          checks: [
            StartupCheckItem(
              label: 'Storage',
              status: StartupCheckStatus.failed,
            ),
          ],
          isEnglish: true,
        ),
      ),
    );

    Color surface() =>
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor!;
    expect(ThemeData.estimateBrightnessForColor(surface()), Brightness.light);
    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(ThemeData.estimateBrightnessForColor(surface()), Brightness.dark);
    for (final text in ['Checking', '50%', 'Storage', 'Failed']) {
      final foreground = tester.widget<Text>(find.text(text)).style!.color!;
      final contrast =
          (foreground.computeLuminance() + .05) /
          (surface().computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(4.5), reason: text);
    }
  });

  for (final size in const [
    Size(430, 932),
    Size(932, 430),
    Size(470, 400),
    Size(800, 1280),
    Size(1280, 800),
  ]) {
    testWidgets('startup layout fits and centers at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: VisualMathStartupPage(
            progress: null,
            status: 'Checking',
            checks: [],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      final artwork = tester.getRect(
        find.byKey(const ValueKey('startup-artwork')),
      );
      final panel = tester.getRect(
        find.byKey(const ValueKey('startup-status-panel')),
      );
      final compositionLeft = artwork.left < panel.left
          ? artwork.left
          : panel.left;
      final compositionRight = artwork.right > panel.right
          ? artwork.right
          : panel.right;
      expect(
        ((compositionLeft + compositionRight) / 2 - size.width / 2).abs(),
        lessThanOrEqualTo(24),
      );
      if (size.width > size.height) {
        expect(artwork.center.dx, lessThan(panel.center.dx));
        expect(
          tester.getBottomLeft(find.byType(LinearProgressIndicator)).dy,
          lessThanOrEqualTo(size.height),
        );
      } else {
        expect(artwork.bottom, lessThanOrEqualTo(panel.top));
      }

      if (size.height >= 700) {
        final header = tester.getRect(
          find.byKey(const ValueKey('startup-brand-header')),
        );
        final footer = tester.getRect(
          find.byKey(const ValueKey('startup-footer')),
        );
        final compositionCenter = (header.top + footer.bottom) / 2;
        expect(
          (compositionCenter - size.height / 2).abs(),
          lessThanOrEqualTo(24),
        );
      }

      if (size.height < 500) {
        final scrollable = find.descendant(
          of: find.byKey(const ValueKey('startup-content-scroll')),
          matching: find.byType(Scrollable),
        );
        expect(
          tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
          greaterThan(0),
        );
      }
    });
  }
}
