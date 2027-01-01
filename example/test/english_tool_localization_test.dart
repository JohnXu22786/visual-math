import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart' show englishWorkspaceLabel;

void main() {
  test(
    'English workspace translates tool search, sampling and data actions',
    () {
      for (final source in [
        '分组',
        '搜索工具',
        '关闭搜索',
        '未找到工具',
        '清除',
        '快捷操作',
        '适合视图',
        '绘制公式',
        '添加行',
        '添加列',
        '粘贴表格',
        '导入 CSV 或 TSV',
        '生成采样',
        '采样范围',
        '开始',
        '结束',
        '步长',
        '编辑公式',
        '撤销',
        '重做',
        '统计',
        '散点',
        '回归拟合',
        '频数分布',
        '函数值分布',
        '高度分布',
        '散点图',
        '回归与拟合',
        '个样本',
        '个点',
        '个值',
        '频数',
        '有效样本',
        '已跳过空值或无效行',
        '均值',
        '中位数',
        '最小值',
        '最大值',
        '最佳拟合直线',
        '二次回归',
        '空间最佳拟合直线',
        '平面拟合',
        '二次曲面拟合',
        '显示到画布',
        '应用到公式和画布',
      ]) {
        expect(
          englishWorkspaceLabel(source),
          isNot(matches(RegExp(r'[\u4e00-\u9fff]'))),
          reason: source,
        );
      }
      expect(englishWorkspaceLabel('个样本'), 'in sample');
      expect(englishWorkspaceLabel('删除第 10 行'), 'Delete row 10');
      expect(englishWorkspaceLabel('删除 speed 列'), 'Delete column speed');
      expect(englishWorkspaceLabel('列 speed 的公式'), 'Formula for column speed');
    },
  );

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

  test('English customized workspace translates the editor load error', () {
    expect(
      englishWorkspaceLabel('公式编辑器加载失败，可切换到源码继续编辑。'),
      'The formula editor failed to load. Switch to source mode to continue editing.',
    );
  });

  test('English translations cover formula and keyboard tooltip sources', () {
    const tooltipSources = [
      '切换到 LaTeX 源码输入',
      '切换到数学键盘（内置公式预览）',
      '切换到系统键盘 / LaTeX 源码',
      '切换到数学键盘',
      '光标左移',
      '光标右移',
      '行首',
      '行尾',
      '退出当前结构',
      'Shift：小写，切换大写',
      'Shift：大写已开启，切换小写',
      '小数点',
      '平方根',
      '绝对值',
      '乘方',
      '分数',
      '加法',
      '幂：进入指数',
      '减法',
      '乘法',
      '等于',
      '除法',
      '乘法（点号）',
      '平方：选区或左侧完整项',
      '百分比：左侧表达式除以 100',
      '余数 / 取模',
      '自然常数 e',
      '指数函数 exp（底数 e）',
      '自然对数 ln',
      '常用对数（底数 10）',
      '二进制对数（底数 2）',
      '指定底数的对数：先填底数',
      '幂：选区或左侧完整项作为底数',
      '2 的幂',
      '10 的幂',
      '对数 log（默认自然底数 e）',
      'sin（角度用弧度）',
      'cos（角度用弧度）',
      'tan（角度用弧度）',
      'cot（角度用弧度）',
      'sec（角度用弧度）',
      'csc（角度用弧度）',
      'asin（角度用弧度）',
      'acos（角度用弧度）',
      'atan（角度用弧度）',
      'acot（公式排版）',
      'asec（公式排版）',
      'acsc（公式排版）',
      'asinh（公式排版）',
      'acosh（公式排版）',
      'atanh（公式排版）',
      '分数：选区放入分子',
      '导数撇号：选区或左侧完整项',
      '圆括号矩阵（2×2）',
      '方括号矩阵（2×2）',
      '无括号矩阵（2×2）',
      '行列式（2×2）',
      '双竖线矩阵（2×2）',
      '分段式：每行填表达式和条件',
      '在矩阵当前行后加行',
      '在矩阵当前列后加列',
      '删除矩阵当前行',
      '删除矩阵当前列',
      '右箭头：选区作为上方标注，再填下方标注',
      '左箭头：选区作为上方标注，再填下方标注',
      '闭区间 [a,b]',
      '开区间 (a,b)',
      '左闭右开区间 [a,b)',
      '左开右闭区间 (a,b]',
      '上方标注：选区作为主体',
      '下方标注：选区作为主体',
    ];
    for (final source in tooltipSources) {
      final resolved = englishWorkspaceLabel(source);
      expect(
        resolved,
        isNot(source),
        reason: 'Missing English tooltip translation for $source.',
      );
      expect(resolved, isNot(matches(RegExp(r'[\u4e00-\u9fff]'))));
    }
  });

  testWidgets('formula editor mode-switch tooltips render in English', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'x');
    addTearDown(controller.dispose);
    Widget editor(bool mathematical) => MaterialApp(
      home: Scaffold(
        body: MathFormulaField(
          controller: controller,
          mathematical: mathematical,
          showWebView: false,
          label: 'Formula',
          labelResolver: englishWorkspaceLabel,
          onModeChanged: (_) {},
          onActivate: () {},
          onChanged: () {},
          onSubmitted: () {},
        ),
      ),
    );

    await tester.pumpWidget(editor(true));
    expect(find.byTooltip('Switch to LaTeX source input'), findsOneWidget);
    await tester.pumpWidget(editor(false));
    expect(
      find.byTooltip(
        'Switch to the math keyboard with built-in formula preview',
      ),
      findsOneWidget,
    );
  });

  testWidgets('English keyboard key tooltips resolve their descriptions', (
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
              labelResolver: englishWorkspaceLabel,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Addition'), findsOneWidget);
    expect(find.byTooltip('Power: edit the exponent'), findsOneWidget);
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
    expect(
      englishWorkspaceLabel('已请求切换标签显示'),
      'Label visibility change requested',
    );
  });

  test('English workspace labels cover package-exposed UI sources', () {
    const sources = [
      '3D 绘图工具',
      '体积',
      '侧视 yOz',
      '俯视 xOy',
      '共轭径线',
      '删除对象',
      '取消',
      '填充色',
      '对象',
      '展开图',
      '平行投影',
      '放大',
      '显示棱',
      '标准视图',
      '棱宽 (0–6)',
      '正视 xOz',
      '添加',
      '添加文本',
      '点',
      '点击切换',
      '物体颜色 1',
      '立体图形',
      '缩小',
      '缩放至适合',
      '视图方向',
      '输入要显示的内容',
      '选择填充颜色',
      '选择颜色',
      '透视投影',
      '全部显示',
      '显示标签',
      '隐藏标签',
      '标签已显示',
      '标签已隐藏',
      '关闭',
      '坐标轴',
      '完成',
      '定积分与面积',
      '极值点',
      '局部分析',
      '特征点显示',
      '网格',
      '绘图工具',
      '零点',
      '使用数学键盘',
      '滑块从最小值按步长递增；最大值不在步长刻度上时，最大值仍可作为最后一个较短步长到达。数值可直接输入。',
      '设置参数',
      '上一页',
      '下一页',
      '丢弃未提交更改',
      '使用增减操作切换符号页',
      '全选',
      '全选、复制、剪切与粘贴',
      '全部符号分类',
      '剪切',
      '复制 LaTeX',
      '大小写',
      '恢复默认',
      '收起数学键盘',
      '数学键盘（仅数值）',
      '符号键盘',
      '第 1 页，共 3 页',
      '粘贴公式',
      '绘图',
      '选择符号分类',
      '不包含右端点；点击改为闭区间',
      '不包含左端点；点击改为闭区间',
      '保存绘图',
      '公式 1 定义域',
      '公式操作',
      '切换到 LaTeX 输入',
      '剪贴板操作失败：{error}',
      '包含右端点；点击改为开区间',
      '包含左端点；点击改为开区间',
      '右端点',
      '定义域端点',
      '左端点',
      '打开数学键盘',
      '打开端点数学键盘',
      '打开绘图',
      '数学键盘输入',
      '源码输入',
      '点击括号切换开闭区间。',
      '空端点表示无界区间；端点支持公式参数。',
      '设置定义域',
      '请输入有限数值，且下限必须小于上限。',
      '命令：',
      '命令：绘图',
      '角度 1',
      '长度 2',
      '面积 3',
      '无法解析为3D表达式: sin(x)',
      '设置参数 alpha',
      '参数 alpha',
      '请输入有限数值 1',
      '最大值必须大于最小值',
      '范围过大',
      '步长必须大于 0',
      '步长不能大于参数范围',
      '步长过小',
    ];
    for (final source in sources) {
      final resolved = englishWorkspaceLabel(source);
      expect(
        resolved,
        isNot(matches(RegExp(r'[\u4e00-\u9fff]'))),
        reason:
            'English workspace label left untranslated: $source → $resolved',
      );
    }
  });
}
