import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visual_math/visual_math.dart';

import 'startup_test_utils.dart';

void main() {
  for (final isEnglish in [false, true]) {
    testWidgets(
      'settings groups and controls appear in order (${isEnglish ? 'English' : 'Chinese'})',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          if (isEnglish) 'visual_math_app_language': 'en',
        });
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 2000);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          await buildTestExampleApp(const MathDrawingStorage()),
        );
        await pumpStartupToWorkspace(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text(isEnglish ? 'Settings' : '设置'),
          ),
        );
        await tester.pumpAndSettle();

        final orderedLabels = isEnglish
            ? [
                'General',
                'Language',
                'Appearance',
                'Input',
                'Math input',
                if (!kIsWeb) ...[
                  'Linux runtime',
                  'Math editor runtime',
                  'WebKitGTK 4.1 status',
                ],
                'Developer',
                'Developer examples',
                'Host-owned controls demo',
                'Data',
                'Backup and restore',
                'Export backup',
                'Restore backup',
                'Clear drawings and settings',
                'About',
                'Check for updates',
                'Project homepage',
                'Feedback',
                'Open-source license',
                'Third-party licenses',
              ]
            : [
                '通用',
                '语言',
                '外观',
                '输入',
                '数学输入',
                if (!kIsWeb) ...['Linux 运行环境', '公式编辑运行环境', 'WebKitGTK 4.1 状态'],
                '开发者',
                '开发者示例',
                '宿主控件组合示例',
                '数据',
                '备份与恢复',
                '导出备份',
                '恢复备份',
                '清除绘图和设置',
                '关于',
                '检查更新',
                '项目主页',
                '问题反馈',
                '开源协议',
                '第三方许可',
              ];

        final yPositions = <double>[];
        for (final label in orderedLabels) {
          final finder = find.text(label);
          expect(
            finder,
            findsOneWidget,
            reason: 'Missing settings item: $label',
          );
          yPositions.add(tester.getTopLeft(finder).dy);
        }
        expect(yPositions, orderedEquals([...yPositions]..sort()));

        expect(find.text(isEnglish ? 'System' : '跟随系统'), findsOneWidget);
        expect(find.text(isEnglish ? 'Math editor' : '数学编辑器'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('host-owned-composition')),
          findsOneWidget,
        );
        expect(
          find.text('GNU Affero General Public License v3.0'),
          findsOneWidget,
        );
      },
      variant: const TargetPlatformVariant({TargetPlatform.linux}),
    );
  }
}
