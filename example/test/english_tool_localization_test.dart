import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart' show englishWorkspaceLabel;

void main() {
  test(
    'English translations cover every math keyboard category and description',
    () {
      const categoryLabels = [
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
      const descriptions = [
        '四则运算、分数、根式与下标',
        '指数、自然常数 e 与不同底数的对数',
        '三角、双曲与其他常用函数',
        '圆周率、自然常数与常用数值',
        '成对括号、绝对值与区间',
        '等式、不等式与常用关系符号',
        '求和、积分、极限与导数',
        '数集、集合运算与逻辑符号',
        '矩阵、行列式、分段式与行列编辑',
        '方向、映射与带注释的箭头',
        '重音、上下标注与数学字体',
        'QWERTY 全部 26 个拉丁字母，Shift 切换大小写',
        '全部 24 个希腊字母，Shift 切换大小写',
        '常用希腊字母变体',
      ];
      for (final label in [...categoryLabels, ...descriptions]) {
        expect(
          englishWorkspaceLabel(label),
          isNot(label),
          reason: 'Missing English math keyboard translation for $label.',
        );
      }
    },
  );

  testWidgets('English math keyboard shows translated categories', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 420,
            child: MathKeyboard(
              activeLabel: 'Formula',
              enabled: true,
              persistenceEnabled: false,
              onDismiss: () {},
              onCancel: () {},
              onPlot: () {},
              onCommand: (_, _) async {},
              plotLabel: 'Plot',
              labelResolver: englishWorkspaceLabel,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Common'), findsOneWidget);
    expect(find.text('指数/对数'), findsNothing);
    await tester.tap(find.byTooltip('All symbol categories'));
    await tester.pumpAndSettle();
    expect(find.text('Common'), findsNWidgets(2));
    expect(
      find.text('Arithmetic, fractions, roots, and subscripts'),
      findsOneWidget,
    );
  });

  test('English formula editor labels are translated', () {
    expect(
      englishWorkspaceLabel('暂不支持此语法，请切换源码'),
      'This syntax is not supported yet. Switch to source mode.',
    );
    expect(englishWorkspaceLabel('撤销修改'), 'Undo changes');
  });

  test('English translations cover every 3D tool name and tooltip', () {
    for (final info in ToolInfo.all.values) {
      expect(
        englishWorkspaceLabel(info.name),
        isNot(info.name),
        reason: 'The English 3D toolbar must translate ${info.tool} name.',
      );
      expect(
        englishWorkspaceLabel(info.tooltip),
        isNot(info.tooltip),
        reason: 'The English 3D toolbar must translate ${info.tool} tooltip.',
      );
    }
  });
}
