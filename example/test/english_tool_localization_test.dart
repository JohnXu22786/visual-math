import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart' show englishWorkspaceLabel;

void main() {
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
