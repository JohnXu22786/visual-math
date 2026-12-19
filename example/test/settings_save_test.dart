import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:visual_math/visual_math.dart';

import 'startup_test_utils.dart';

class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (value is bool) throw StateError('Write failed');
    return false;
  }
}

void main() {
  testWidgets(
    'failed selector writes show feedback and keep current settings',
    (tester) async {
      final original = SharedPreferencesStorePlatform.instance;
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = original;
        SharedPreferences.resetStatic();
      });
      SharedPreferences.setMockInitialValues({
        'visual_math_app_language': 'en',
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        await buildTestExampleApp(const MathDrawingStorage()),
      );
      await pumpStartupToWorkspace(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      SharedPreferencesStorePlatform.instance = _FailingStore();
      for (final label in ['中文', 'Dark', 'Text input']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        final message = find.text(
          'Could not save this setting. Please try again.',
        );
        expect(message, findsOneWidget);
        expect(
          tester
              .widget<SegmentedButton<ThemeMode>>(
                find.byType(SegmentedButton<ThemeMode>),
              )
              .selected,
          {ThemeMode.system},
        );
        for (final button in tester.widgetList<SegmentedButton<bool>>(
          find.byType(SegmentedButton<bool>),
        )) {
          expect(button.selected, {true});
        }
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(message, findsNothing);
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );
}
