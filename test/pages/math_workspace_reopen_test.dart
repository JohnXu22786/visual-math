import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    'phone tool selections survive switching views and reopening the drawing',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = MathDrawingController();
      Future<void> open([MathDrawingDocument? document]) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MathDrawingPage(
              key: UniqueKey(),
              controller: controller,
              initialShowWebView: false,
              initialDocument: document,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(String label) async {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
      }

      await open();
      await tap('工具');
      final move = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == '移动' &&
            widget.properties.selected == true,
      );
      expect(move, findsOneWidget);
      expect(
        tester.widget<MathCanvas>(find.byType(MathCanvas)).constructionTool,
        Math2DToolId.move,
      );
      await tap('滑动条');
      await tap('创建');
      expect(controller.sceneRecords.single.kind, 'slider');
      await tap('描点');
      await tester.tapAt(
        tester.getCenter(find.byType(MathCanvas)) + const Offset(40, -40),
      );
      await tester.pumpAndSettle();
      final point = controller.sceneRecords.last;
      expect(point.kind, 'point');
      await tap('3D');
      await tap('工具');
      await tap('描点');
      await tester.tapAt(
        tester.getCenter(find.byType(MathCanvas3D)) + const Offset(40, -40),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final spatial = controller.scene3D.single;
      expect(spatial.type, Object3DType.point);
      final encoded = MathDrawingDocument(
        name: 'two views',
        drawing: controller.snapshot!,
      ).encode();
      await tester.pumpWidget(const SizedBox.shrink());
      await open(MathDrawingDocument.decode(encoded));
      expect(controller.activeView, ViewMode.mode3D);
      expect(controller.scene3D.single.point, spatial.point);
      await tap('2D');
      expect(controller.sceneRecords.first.parameters['value'], 1);
      expect(controller.parameters['a']?.value, 1);
      expect(controller.sceneRecords.last.parameters, point.parameters);
      expect(controller.sceneRecords.last.id, point.id);
    },
  );
}
