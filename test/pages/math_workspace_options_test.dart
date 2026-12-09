import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('numbered workspace labels translate their patterns first', () {
    final labels = MathWorkspaceLabels(
      translate: (source) => switch (source) {
        '公式 {index}' => 'Formula {index}',
        '公式颜色 {index}' => 'Formula color {index}',
        '确定要删除"公式 {index}"吗？' => 'Remove formula {index}?',
        _ => source,
      },
    );

    expect(labels.withIndex(labels.formulaLabel, 2), 'Formula 2');
    expect(labels.withIndex(labels.formulaColorLabel, 3), 'Formula color 3');
    expect(
      labels.withIndex(labels.confirmRemoveFormula, 4),
      'Remove formula 4?',
    );
  });
}
