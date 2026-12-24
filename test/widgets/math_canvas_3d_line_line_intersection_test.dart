import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    'infinite lines distinguish an origin crossing from a skew pair',
    (tester) async {
      final key = GlobalKey<MathCanvas3DState>();
      String? instruction;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathCanvas3D(
              key: key,
              currentTool: ConstructionTool.intersectionPoint,
              onToolInstruction: (value) => instruction = value,
            ),
          ),
        ),
      );
      final state = key.currentState!;
      Offset screen(Point3D point) {
        final p = worldToScreen(
          point,
          state.camera,
          Projection3D.parallel(
            width: 800,
            height: 600,
            scale: state.camera.distance * 0.6,
          ),
        );
        return Offset(p.x, p.y);
      }

      const xAxis = Object3D.line(
        Point3D(-1, 0, 0),
        Point3D(48, 0, 0),
        lineKind: Line3DKind.line,
      );
      const n = 1125899906842624.0; // 2^50
      const tilted = Object3D.line(
        Point3D(-n, 0, -n),
        Point3D(n, 0, n),
        lineKind: Line3DKind.line,
      );
      Future<List<Object3D>> intersect(
        double z, {
        Object3D line = xAxis,
        double tapZ = 0,
      }) async {
        final vertical = Object3D.line(
          Point3D(0, -1, z),
          Point3D(0, 1, z),
          lineKind: Line3DKind.line,
        );
        state.setObjects([line, vertical]);
        await tester.pump();
        await tester.tapAt(screen(Point3D(2, 0, tapZ)));
        await tester.pump();
        expect(instruction, '再点击第二个相交对象');
        await tester.tapAt(screen(Point3D(0, 1, z)));
        await tester.pump();
        expect(instruction, isNot('再点击第二个相交对象'));
        return state.objects
            .where((o) => o.type == Object3DType.point)
            .toList();
      }

      // Reconstructing the crossing gives -1 + 49 * (1 / 49), just below zero.
      final points = await intersect(0);
      expect(points, hasLength(1));
      expect(points.single.point.distanceTo(Point3D.origin), lessThan(1e-15));
      const reversed = Object3D.line(
        Point3D(48, 0, 0),
        Point3D(-1, 0, 0),
        lineKind: Line3DKind.line,
      );
      final reversedPoints = await intersect(0, line: reversed);
      expect(reversedPoints.single.point, Point3D.origin);
      expect(await intersect(1e-16), isEmpty);
      expect(await intersect(1, line: tilted, tapZ: 2), isEmpty);
      // The endpoint cross product rounds to zero even though z = x - 1.
      const m = 134217728.0;
      const offset = Object3D.line(
        Point3D(m, 0, m - 1),
        Point3D(m + 1, 0, m),
        lineKind: Line3DKind.line,
      );
      expect(await intersect(0, line: offset, tapZ: 1), isEmpty);

      const parallel = Object3D.line(
        Point3D(2, -1, 0),
        Point3D(2, 1, 0),
        lineKind: Line3DKind.line,
      );
      expect(await intersect(0, line: parallel), isEmpty);

      for (final kind in [Line3DKind.segment, Line3DKind.ray]) {
        final outside = Object3D.line(
          const Point3D(2, 0, 0),
          const Point3D(3, 0, 0),
          lineKind: kind,
        );
        expect(await intersect(0, line: outside), isEmpty, reason: '$kind');

        final includesOrigin = Object3D.line(
          const Point3D(-1, 0, 0),
          const Point3D(3, 0, 0),
          lineKind: kind,
        );
        final inside = await intersect(0, line: includesOrigin);
        expect(inside.single.point, Point3D.origin, reason: '$kind');
      }
    },
  );
}
