import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

typedef T = ConstructionTool;
typedef K = Object3DType;

void main() {
  test(
    'spatial constructions retain geometry through a document round trip',
    () {
      const o = Point3D.origin,
          x = Point3D(2, 0, 0),
          y = Point3D(0, 2, 0),
          z = Point3D(0, 0, 2),
          w = Point3D(-2, 0, 0),
          s = Point3D(0, -2, 0);
      final scene = <Object3D>[];
      void build(K kind, List<Point3D> points, List<T> tools) {
        for (final tool in tools) {
          final state = ConstructionState(tool: tool);
          for (final point in points) {
            state.addPoint(point);
          }
          expect(
            state.result?.type,
            kind,
            reason: '$tool: ${state.validationMessage}',
          );
          final result = state.result!;
          if ([K.polyhedron, K.curve, K.surface].contains(kind)) {
            expect(
              result.vertices.toSet().length,
              greaterThanOrEqualTo(3),
              reason: tool.name,
            );
          }
          scene.add(result.copyWith(documentId: tool.name));
        }
      }

      build(K.point, [x], [T.point, T.pointOnObject]);
      build(K.point, [o, x], [T.midpoint, T.distance, T.centralSymmetry]);
      build(
        K.point,
        [x, o, y],
        [T.angle, T.translation, T.dilation, T.axialSymmetry],
      );
      build(K.point, [x, o, z, y], [T.rotation]);
      build(K.point, [z, o, x, y], [T.reflectionInPlane]);
      build(K.point, [o, x, y, o], [T.area]);
      build(K.line, [o, x], [T.segment, T.line, T.ray]);
      build(
        K.line,
        [y, o, x],
        [
          T.fixedLengthSegment,
          T.parallelLine,
          T.perpendicularLine,
          T.angleBisector,
        ],
      );
      build(K.vector, [o, x], [T.vector]);
      build(K.vector, [o, x, y], [T.equalVector]);
      build(K.plane, [o, z], [T.generalPlane]);
      build(K.plane, [o, x, y], [T.plane]);
      build(K.plane, [o, x, y, z], [T.parallelPlane]);
      build(K.plane, [o, x, y, z, x], [T.perpendicularPlane]);
      build(K.sphere, [o, x], [T.sphere, T.sphereByRadius]);
      build(K.polyhedron, [o, x], [T.cube, T.tetrahedron, T.regularPolygon]);
      build(K.polyhedron, [o, x, y, o], [T.polygon]);
      build(K.polyhedron, [o, x, y, z], [T.prism, T.extrudePrism, T.pyramid]);
      build(K.polyhedron, [o, x, z], [T.cone, T.cylinder, T.extrudeCone]);
      build(
        K.surface,
        [o, z, x, const Point3D(1, 0, 2)],
        [T.surfaceOfRevolution],
      );
      build(K.curve, [o, x], [T.circle]);
      build(
        K.curve,
        [o, x, y],
        [
          T.circleAxisPoint,
          T.circleCenterNormalRadius,
          T.circleThreePoints,
          T.arc,
          T.circumcircleArc,
          T.parabola,
          T.hyperbola,
        ],
      );
      build(K.polyhedron, [o, x, y], [T.circularSector, T.circumcircleSector]);
      build(K.curve, [w, x, y], [T.ellipse]);
      build(K.curve, [x, y, w, s, const Point3D(1.2, 1.6, 0)], [T.conic]);
      build(K.curve, [o, x, y, o], [T.polyline, T.locus]);

      final document = MathDrawingDocument(
        name: 'space',
        drawing: MathDrawingSnapshot(
          formulas: const [],
          parameters: const {},
          activeView: ViewMode.mode3D,
          activeTool: T.move,
          viewport2D: Viewport.defaultViewport(),
          camera3D: const Camera3D(),
          projection3D: ProjectionType.parallel,
          scene3D: scene,
        ),
      );
      final reopened = MathDrawingDocument.decode(document.encode())
          .drawing
          .scene3D;
      expect(reopened, hasLength(scene.length));
      for (final (index, original) in scene.indexed) {
        final actual = reopened[index];
        expect(actual.documentId, original.documentId);
        expect(actual.type, original.type, reason: original.documentId);
        expect(actual.label, original.label);
        expect(actual.vertices, original.vertices, reason: original.documentId);
        expect(actual.indices, original.indices);
        expect(actual.point, original.point);
        expect(actual.vector, original.vector);
        expect(
          [actual.pointA, actual.pointB, actual.lineKind],
          [original.pointA, original.pointB, original.lineKind],
        );
        expect(
          [actual.sphereCenter, actual.sphereRadius],
          [original.sphereCenter, original.sphereRadius],
        );
        expect(
          [actual.planeA, actual.planeB, actual.planeC, actual.planeD],
          [original.planeA, original.planeB, original.planeC, original.planeD],
        );
      }
    },
  );
}
