import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('catalog keeps 68 stable IDs and 72 grouped entry points', () {
    expect(Math2DToolCatalog.constructionIds, hasLength(68));
    expect(Math2DToolCatalog.all, hasLength(68));
    expect(
      Math2DToolCatalog.all.values.map((tool) => tool.icon).toSet(),
      hasLength(68),
    );
    expect(
      Math2DToolCatalog.all.keys.toSet(),
      Math2DToolCatalog.constructionIds,
    );
    expect(Math2DToolCatalog.groupedEntryCount, 72);
    expect(
      Math2DToolCatalog.groupEntries.values.expand((ids) => ids).toSet(),
      Math2DToolCatalog.constructionIds,
    );
  });

  test('search and group views filter to registered wired IDs', () {
    expect(
      Math2DToolCatalog.wiredIds,
      containsAll({
        Math2DToolId.point,
        Math2DToolId.segment,
        Math2DToolId.line,
        Math2DToolId.ray,
        Math2DToolId.vector,
        Math2DToolId.polyline,
        Math2DToolId.polygon,
        Math2DToolId.regularPolygon,
        Math2DToolId.vectorPolygon,
        Math2DToolId.rigidPolygon,
      }),
    );
    expect(Math2DToolCatalog.visibleIds, Math2DToolCatalog.wiredIds);
    expect(Math2DToolCatalog.search('圆', wiredOnly: true), isNotEmpty);
    expect(
      Math2DToolCatalog.search('椭圆', wiredOnly: false).single.id,
      Math2DToolId.ellipse,
    );
    expect(
      Math2DToolCatalog.forGroup(Math2DToolGroup.circles, wiredOnly: false),
      hasLength(9),
    );
  });

  test('construction steps retain typed inputs', () {
    final angle = Math2DToolCatalog.all[Math2DToolId.fixedAngle]!;
    expect(angle.steps, hasLength(3));
    expect(angle.steps.last.inputType, MathToolStepInputType.angle);
    final text = Math2DToolCatalog.all[Math2DToolId.text]!;
    expect(text.steps.last.inputType, MathToolStepInputType.text);
  });
}
