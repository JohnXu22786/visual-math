import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';
import 'package:visual_math_example/main.dart' show englishWorkspaceLabel;

void main() {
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
