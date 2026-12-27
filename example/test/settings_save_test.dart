import 'dart:async';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/settings_backup.dart';

import 'startup_test_utils.dart';

const _language = 'flutter.$visualMathLanguagePreference';
const _theme = 'flutter.$visualMathThemePreference';
const _math = 'flutter.$visualMathInputPreference';
const _control = 'flutter.settings_save_control';
const _initial = <String, Object>{
  _language: 'en',
  _theme: 'system',
  _math: true,
  _control: 'unchanged',
};

class _ControlledStore extends InMemorySharedPreferencesStore {
  _ControlledStore() : super.withData(_initial);

  final controlled = <String>{_language, _theme, _math};
  final fail = <String>{};
  final calls = <(String, String, Object)>[];
  final gates = <String, Completer<void>>{};
  bool failReads = false;

  @override
  Future<Map<String, Object>> getAll() async {
    if (failReads) throw StateError('Read failed');
    return super.getAll();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (controlled.contains(key)) {
      calls.add((valueType, key, value));
      await gates[key]?.future;
      if (fail.contains(key)) {
        if (key == _math) throw StateError('Write failed');
        return false;
      }
    }
    return super.setValue(valueType, key, value);
  }

  Future<Map<String, Object?>> settings() async {
    final persisted = await super.getAll();
    return {
      for (final key in [_language, _theme, _math, _control])
        key: persisted[key],
    };
  }
}

void _bindStore(WidgetTester tester, _ControlledStore store) {
  final original = SharedPreferencesStorePlatform.instance;
  SharedPreferences.resetStatic();
  SharedPreferencesStorePlatform.instance = store;
  addTearDown(() {
    SharedPreferencesStorePlatform.instance = original;
    SharedPreferences.resetStatic();
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Finder _navigation(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

Future<void> _enterSettings(
  WidgetTester tester, {
  required bool english,
  MathDrawingStorage storage = const MathDrawingStorage(),
}) async {
  await tester.pumpWidget(await buildTestExampleApp(storage));
  await pumpStartupToWorkspace(tester);
  await tester.tap(_navigation(english ? 'Settings' : '设置'));
  await tester.pumpAndSettle();
}

Future<void> _reopen(WidgetTester tester, {required bool english}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  SharedPreferences.resetStatic();
  await _enterSettings(tester, english: english);
}

Finder _selector<T>(String label) =>
    find.widgetWithText(SegmentedButton<T>, label);

Finder _selectorLabel<T>(String label) =>
    find.descendant(of: _selector<T>(label), matching: find.text(label));

Future<void> _revealSetting(WidgetTester tester, Finder target) async {
  final list = find.byType(ListView).hitTestable();
  expect(list, findsOneWidget);
  final scroll = find.byType(Scrollable);
  final scrollable = find.descendant(of: list, matching: scroll);
  expect(scrollable, findsOneWidget);

  // The Settings cards are lazy list children. Start from the top so every
  // lookup has a bounded search regardless of the previous selector.
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: scrollable,
    maxScrolls: 40,
  );
  expect(target, findsOneWidget);
  expect(target.hitTestable(), findsOneWidget);
}

Future<Set<T>> _selection<T>(WidgetTester tester, String label) async {
  await _revealSetting(tester, _selectorLabel<T>(label));
  final selector = _selector<T>(label);
  expect(selector, findsOneWidget);
  return tester.widget<SegmentedButton<T>>(selector).selected;
}

Future<void> _choose<T>(WidgetTester tester, String label) async {
  final target = _selectorLabel<T>(label);
  await _revealSetting(tester, target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _expectSettings(
  WidgetTester tester, {
  required bool english,
  required ThemeMode theme,
  required bool math,
}) async {
  expect(await _selection<bool>(tester, 'English'), {english});
  final themeLabel = english ? 'Dark' : '深色';
  final mathLabel = english ? 'Text input' : '文本输入';
  expect(await _selection<ThemeMode>(tester, themeLabel), {theme});
  expect(await _selection<bool>(tester, mathLabel), {math});
}

Future<void> _expectMessage(WidgetTester tester, String message) async {
  expect(find.text(message), findsOneWidget);
  ScaffoldMessenger.of(tester.element(find.byType(NavigationBar)))
      .removeCurrentSnackBar();
  await tester.pumpAndSettle();
  expect(find.text(message), findsNothing);
}

class _BackupStorage extends MathDrawingStorage {
  final document = MathDrawingDocument(
    name: 'Control',
    drawing: MathDrawingSnapshot(
      formulas: [FormulaEntry(rawExpression: 'x^2')],
      parameters: const {},
      activeView: ViewMode.mode2D,
      activeTool: ConstructionTool.move,
      viewport2D: Viewport.defaultViewport(),
      camera3D: const Camera3D(),
      projection3D: ProjectionType.parallel,
      scene3D: const [],
    ),
  );

  @override
  Future<List<String>> listNames() async => [document.name];

  @override
  Future<MathDrawingDocument?> load(String name) async =>
      name == document.name ? document : null;
}

class _ExportPicker extends FileSelectorPlatform {
  _ExportPicker(this.file);

  final File file;
  int calls = 0;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    calls++;
    expect(options.suggestedName, 'visual-math-backup.zip');
    return FileSaveLocation(file.path);
  }
}

Future<VisualMathSettingsBackup> _export(WidgetTester tester, File file) async {
  final button = find.text('Export backup');
  await _revealSetting(tester, button);
  await tester.tap(button);
  final exported = find.text('Backup exported.');
  for (var i = 0; i < 250 && exported.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
  }
  expect(exported, findsOneWidget);
  expect(file.existsSync(), isTrue);
  final actual = VisualMathSettingsBackup.decode(file.readAsBytesSync());
  await _expectMessage(tester, 'Backup exported.');
  return actual;
}

void main() {
  const linux = TargetPlatformVariant({TargetPlatform.linux});
  const englishError = 'Could not save this setting. Please try again.';

  testWidgets('Chinese settings labels fit on first visit at phone widths', (
    tester,
  ) async {
    final store = _ControlledStore();
    await store.setValue('String', _language, 'zh');
    _bindStore(tester, store);
    tester.view.physicalSize = const Size(390, 740);
    await _enterSettings(tester, english: false);

    for (final width in [390.0, 320.0]) {
      tester.view.physicalSize = Size(width, 740);
      await tester.pumpAndSettle();
      for (final label in ['中文', '跟随系统', '数学编辑器']) {
        final target = find.text(label);
        await _revealSetting(tester, target);
        final box = tester.renderObject<RenderBox>(target);
        expect(
          box.size.width,
          greaterThanOrEqualTo(box.getMaxIntrinsicWidth(double.infinity)),
          reason: '$label must fit on one line at width $width',
        );
      }
    }
  }, variant: linux);

  testWidgets(
    'failed selector writes show feedback and keep current settings',
    (tester) async {
      final store = _ControlledStore()..fail.addAll([_language, _theme, _math]);
      _bindStore(tester, store);
      await _enterSettings(tester, english: true);

      final attempts = <(String, String, Object)>[];
      Future<void> checkFailure((String, String, Object) call) async {
        attempts.add(call);
        await _expectMessage(tester, englishError);
        expect(store.calls, attempts);
        expect(await store.settings(), _initial);
        await _expectSettings(
          tester,
          english: true,
          theme: ThemeMode.system,
          math: true,
        );
        final cached = await SharedPreferences.getInstance();
        expect(cached.getString(visualMathLanguagePreference), 'en');
        expect(cached.getString(visualMathThemePreference), 'system');
        expect(cached.getBool(visualMathInputPreference), isTrue);
      }

      await _choose<bool>(tester, '中文');
      await checkFailure(('String', _language, 'zh'));
      await _choose<ThemeMode>(tester, 'Dark');
      await checkFailure(('String', _theme, 'dark'));
      await _choose<bool>(tester, 'Text input');
      await checkFailure(('Bool', _math, false));

      // Returning to Settings must not replay the failed math preference.
      await tester.tap(_navigation('Draw'));
      await tester.pumpAndSettle();
      await tester.tap(_navigation('Settings'));
      await tester.pumpAndSettle();
      expect(store.calls, attempts);
      expect(await store.settings(), _initial);
      await _expectSettings(
        tester,
        english: true,
        theme: ThemeMode.system,
        math: true,
      );

      await _reopen(tester, english: true);
      await _expectSettings(
        tester,
        english: true,
        theme: ThemeMode.system,
        math: true,
      );
      expect(store.calls, attempts);
      expect(await store.settings(), _initial);

      store.fail.clear();
      await _choose<bool>(tester, '中文');
      attempts.add(('String', _language, 'zh'));
      expect(store.calls, attempts);
      expect(await store.settings(), {..._initial, _language: 'zh'});
      await _expectSettings(
        tester,
        english: false,
        theme: ThemeMode.system,
        math: true,
      );

      await _choose<ThemeMode>(tester, '深色');
      attempts.add(('String', _theme, 'dark'));
      expect(store.calls, attempts);
      expect(await store.settings(), {
        ..._initial,
        _language: 'zh',
        _theme: 'dark',
      });

      await _choose<bool>(tester, '文本输入');
      attempts.add(('Bool', _math, false));
      final saved = {
        ..._initial,
        _language: 'zh',
        _theme: 'dark',
        _math: false,
      };
      expect(store.calls, attempts);
      expect(await store.settings(), saved);
      await _expectSettings(
        tester,
        english: false,
        theme: ThemeMode.dark,
        math: false,
      );

      store.fail.add(_language);
      await _choose<bool>(tester, 'English');
      attempts.add(('String', _language, 'en'));
      await _expectMessage(tester, '无法保存此设置，请重试。');
      expect(store.calls, attempts);
      expect(await store.settings(), saved);
      await _expectSettings(
        tester,
        english: false,
        theme: ThemeMode.dark,
        math: false,
      );
      await _reopen(tester, english: false);
      await _expectSettings(
        tester,
        english: false,
        theme: ThemeMode.dark,
        math: false,
      );
      expect(store.calls, attempts);
      expect(await store.settings(), saved);
      expect(tester.takeException(), isNull);
    },
    variant: linux,
  );

  testWidgets(
    'pending failure is safe after leaving Settings and preserves queued write',
    (tester) async {
      final gate = Completer<void>();
      final store = _ControlledStore()
        ..fail.add(_language)
        ..gates[_language] = gate;
      _bindStore(tester, store);
      await _enterSettings(tester, english: true);

      await _choose<bool>(tester, '中文');
      expect(store.calls, [('String', _language, 'zh')]);
      await _choose<ThemeMode>(tester, 'Dark');
      expect(store.calls, [('String', _language, 'zh')]);
      expect(await store.settings(), _initial);

      await tester.tap(_navigation('Draw'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      gate.complete();
      await tester.pumpAndSettle();
      expect(store.calls, [
        ('String', _language, 'zh'),
        ('String', _theme, 'dark'),
      ]);
      expect(await store.settings(), {..._initial, _theme: 'dark'});
      expect(find.text(englishError), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: linux,
  );

  testWidgets(
    'backup reads backend after a failed input write and editor mode change',
    (tester) async {
      final store = _ControlledStore()..fail.add(_math);
      _bindStore(tester, store);
      tester.view.physicalSize = const Size(390, 2000);
      final storage = _BackupStorage();
      final directory = Directory.systemTemp.createTempSync('vm-save-pref-');
      final file = File('${directory.path}/backup.zip');
      final picker = _ExportPicker(file);
      final originalPicker = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = picker;
      addTearDown(() {
        FileSelectorPlatform.instance = originalPicker;
        directory.deleteSync(recursive: true);
      });

      await _enterSettings(tester, english: true, storage: storage);
      store.failReads = true;
      await _choose<bool>(tester, 'Text input');
      await _expectMessage(tester, englishError);
      expect(store.calls, [('Bool', _math, false)]);
      expect(await store.settings(), _initial);
      await _expectSettings(
        tester,
        english: true,
        theme: ThemeMode.system,
        math: true,
      );

      // A failed recovery read must not rewrite the optimistic cache value.
      await tester.tap(_navigation('Draw'));
      await tester.pumpAndSettle();
      await tester.tap(_navigation('Settings'));
      await tester.pumpAndSettle();
      expect(store.calls, [('Bool', _math, false)]);
      final exportButton = find.text('Export backup');
      await _revealSetting(tester, exportButton);
      await tester.tap(exportButton);
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not export backup:'), findsOneWidget);
      expect(picker.calls, 0);
      expect(file.existsSync(), isFalse);
      ScaffoldMessenger.of(tester.element(find.byType(NavigationBar)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();

      expect(await store.settings(), _initial);
      store.failReads = false;
      final before = await _export(tester, file);
      expect(before.settings.toJson(), {
        'language': 'en',
        'theme': 'system',
        'mathematicalInput': true,
      });
      expect(before.drawings.single.encode(), storage.document.encode());
      expect(store.calls, [('Bool', _math, false)]);

      store.fail.clear();
      await tester.tap(_navigation('Draw'));
      await tester.pumpAndSettle();
      final menu = find.byTooltip('Formula actions');
      await tester.tap(menu.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch to LaTeX input'));
      await tester.pumpAndSettle();
      expect(store.calls, [('Bool', _math, false), ('Bool', _math, false)]);
      expect(await store.settings(), {..._initial, _math: false});

      await tester.tap(_navigation('Settings'));
      await tester.pumpAndSettle();
      expect(await _selection<bool>(tester, 'Text input'), {false});
      final after = await _export(tester, file);
      expect(after.settings.toJson(), {
        'language': 'en',
        'theme': 'system',
        'mathematicalInput': false,
      });
      expect(after.drawings.single.encode(), storage.document.encode());
      expect(picker.calls, 2);
      expect(tester.takeException(), isNull);
    },
    variant: linux,
  );
}
