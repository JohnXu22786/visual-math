import 'dart:convert';

import 'package:flutter/material.dart' hide Viewport;
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

MathDrawingSnapshot snapshot({
  List<FormulaEntry>? formulas,
  List<Object3D>? scene,
  List<ConstructionDependency>? dependencies,
  List<PointAttachment>? attachments,
  Viewport? viewport2D,
}) => MathDrawingSnapshot(
  formulas:
      formulas ??
      [
        FormulaEntry(
          id: 'f-17',
          rawExpression: r' x^2 + a ',
          color: const Color(0xFF123456),
          autoColor: false,
          visible: false,
          domainStartExpression: r'-2\pi',
          domainEndExpression: 'a + 1',
          includeDomainStart: false,
          includeDomainEnd: true,
          parameterValues: const {'a': 2.5},
        ),
        FormulaEntry(
          id: 'f-auto',
          rawExpression: r'\sin(x)',
          color: const Color(0xFF0088CC),
          autoColor: true,
        ),
      ],
  parameters: {'a': MathParameter(value: 2.5, min: -4, max: 8, step: 0.5)},
  activeView: ViewMode.mode3D,
  activeTool: ConstructionTool.point,
  viewport2D:
      viewport2D ?? const Viewport(xMin: -3, yMin: -4, xMax: 5, yMax: 6),
  camera3D: const Camera3D(
    target: Point3D(1, 2, 3),
    distance: 17,
    theta: 0.4,
    phi: 0.8,
  ),
  projection3D: ProjectionType.perspective,
  showAxes3D: false,
  showPlane3D: true,
  showGrid3D: true,
  showLabels3D: false,
  showAxes2D: false,
  showGrid2D: true,
  showZeros2D: false,
  showExtrema2D: true,
  showLocalAnalysis2D: true,
  polygonSides3D: 8,
  scene3D:
      scene ??
      [
        Object3D.sphere(
          center: const Point3D(2, 3, 4),
          radius: 6,
          color: 0xFFABCDEF,
          opacity: 0.4,
          label: 'sphere',
        ).copyWith(
          documentId: 'sphere-id',
          visible: false,
          edgeWidth: 4.5,
          showEdges: false,
        ),
        Object3D.point(
          const Point3D(1, 2, 3),
        ).copyWith(documentId: 'point-id', edgeWidth: 3.25, showEdges: false),
        Object3D.surface(
          vertices: const [
            Point3D(0, 0, 0),
            Point3D(1, 0, 0),
            Point3D(0, 1, 0),
          ],
          indices: const [0, 1, 2],
        ).copyWith(documentId: 'surface-id'),
      ],
  constructionDependencies3D:
      dependencies ??
      [
        ConstructionDependency(
          objectId: 'sphere-id',
          tool: ConstructionTool.sphere,
          inputPoints: const [Point3D(1, 2, 3)],
          sourcePointIds: const ['point-id'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 5,
        ),
      ],
  pointAttachments3D:
      attachments ??
      const [PointAttachment(pointId: 'point-id', targetId: 'sphere-id')],
);

void main() {
  test('persists generated label source without changing user labels', () {
    final generated = Object3D.line(
      const Point3D(0, 0, 0),
      const Point3D(1, 0, 0),
      label: 'Line1',
    ).copyWith(documentId: 'generated-line', generatedLabelSource: '直线1');
    final authored = Object3D.line(
      const Point3D(0, 1, 0),
      const Point3D(1, 1, 0),
      label: 'My custom label',
    ).copyWith(documentId: 'authored-line');
    final document = MathDrawingDocument(
      name: 'Labels',
      drawing: snapshot(
        scene: [generated, authored],
        attachments: const [],
        dependencies: const [],
      ),
    );

    final decoded = MathDrawingDocument.decode(document.encode());
    final restored = decoded.drawing.scene3D;

    expect(restored[0].label, 'Line1');
    expect(restored[0].generatedLabelSource, '直线1');
    expect(restored[1].label, 'My custom label');
    expect(restored[1].generatedLabelSource, isNull);
    final renamed = restored[0].copyWith(label: 'My renamed line');
    expect(renamed.label, 'My renamed line');
    expect(renamed.generatedLabelSource, isNull);
  });

  test('preserves scene objects with missing formula row references', () {
    final document = MathDrawingDocument(
      name: 'orphan scene object',
      drawing: snapshot(),
    );
    final json = document.toJson();
    final drawingJson = json['drawing'] as Map<String, dynamic>;
    final view3D = drawingJson['view3D'] as Map<String, dynamic>;
    final objects = view3D['objects'] as List<dynamic>;
    final sphere = objects.cast<Map<String, dynamic>>().singleWhere(
      (object) => object['id'] == 'sphere-id',
    );
    sphere['formulaRowId'] = 'deleted-row';

    final decoded = MathDrawingDocument.decode(jsonEncode(json)).drawing;
    final preserved = decoded.scene3D.singleWhere(
      (object) => object.documentId == 'sphere-id',
    );

    expect(preserved.type, Object3DType.sphere);
    expect(preserved.sphereRadius, 6);
    expect(preserved.formulaRowId, isNull);
    expect(preserved.detachedFormulaRowId, 'deleted-row');

    final reopened = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'round trip', drawing: decoded).encode(),
    ).drawing.scene3D.singleWhere((object) => object.documentId == 'sphere-id');
    expect(reopened.formulaRowId, isNull);
    expect(reopened.detachedFormulaRowId, 'deleted-row');
  });
  test('remaps duplicate nonempty IDs and their document references', () {
    final drawing = snapshot(
      formulas: [
        FormulaEntry(id: 'row', rawExpression: ''),
        FormulaEntry(
          id: 'row',
          rawExpression: 'x',
          hiddenPlot3D: Object3D.point(Point3D(0, 0, 0))
              .copyWith(documentId: 'shared', formulaRowId: 'row'),
        ),
        FormulaEntry(
          id: 'row',
          rawExpression: 'y',
          hiddenPlot3D: Object3D.point(Point3D(0, 1, 0))
              .copyWith(documentId: 'shared', formulaRowId: 'row'),
        ),
      ],
      scene: [
        Object3D.point(const Point3D(0, 0, 0)).copyWith(documentId: 'point'),
        Object3D.point(const Point3D(0, 1, 0)).copyWith(documentId: 'point'),
        Object3D.sphere(
          center: const Point3D(1, 1, 1),
          radius: 2,
          label: ' ',
        ).copyWith(documentId: 'shared', formulaRowId: 'row'),
        Object3D.sphere(
          center: const Point3D(2, 2, 2),
          radius: 3,
        ).copyWith(documentId: 'shared', formulaRowId: 'row'),
        Object3D.sphere(
          center: const Point3D(3, 3, 3),
          radius: 4,
        ).copyWith(documentId: 'source'),
        Object3D.point(const Point3D(0, 2, 0)).copyWith(documentId: 'source'),
      ],
      attachments: const [
        PointAttachment(pointId: 'source', targetId: 'shared'),
      ],
      dependencies: [
        ConstructionDependency(
          objectId: 'shared',
          tool: ConstructionTool.sphere,
          inputPoints: const [Point3D(1, 1, 1)],
          sourcePointIds: const ['source'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 5,
        ),
      ],
    );

    final decoded = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'duplicate IDs', drawing: drawing).encode(),
    ).drawing;

    expect(decoded.formulas.map((formula) => formula.id), [
      'row',
      'row-1',
      'row-2',
    ]);
    expect(
      decoded.formulas
          .where((formula) => formula.hiddenPlot3D != null)
          .map((formula) => formula.hiddenPlot3D!.formulaRowId),
      ['row-1', 'row-2'],
    );
    expect(
      decoded.formulas
          .where((formula) => formula.hiddenPlot3D != null)
          .map((formula) => formula.hiddenPlot3D!.documentId),
      ['shared-2', 'shared-3'],
    );
    expect(decoded.scene3D.map((object) => object.documentId), [
      'point',
      'point-1',
      'shared',
      'shared-1',
      'source',
      'source-1',
    ]);
    expect(
      decoded.scene3D.skip(2).take(2).map((object) => object.formulaRowId),
      ['row-1', 'row-2'],
    );
    expect(decoded.pointAttachments3D.single.pointId, 'source-1');
    expect(decoded.pointAttachments3D.single.targetId, 'shared');
    expect(decoded.constructionDependencies3D.single.objectId, 'shared');
    expect(decoded.constructionDependencies3D.single.sourcePointIds, [
      'source-1',
    ]);
  });

  test('rejects hidden plot IDs that collide with document object IDs', () {
    final document = MathDrawingDocument(
      name: 'hidden plot IDs',
      drawing: snapshot(
        formulas: [
          FormulaEntry(
            id: 'hidden-1',
            rawExpression: 'x',
            hiddenPlot3D: Object3D.point(const Point3D(0, 0, 0)),
          ),
          FormulaEntry(
            id: 'hidden-2',
            rawExpression: 'y',
            hiddenPlot3D: Object3D.point(const Point3D(1, 0, 0)),
          ),
        ],
      ),
    );
    final validJson = document.toJson();
    final formulas =
        ((validJson['drawing'] as Map<String, dynamic>)['formulas']
            as List<dynamic>);
    final sceneObjects =
        ((((validJson['drawing'] as Map<String, dynamic>)['view3D']
                as Map<String, dynamic>)['objects'])
            as List<dynamic>);
    final sceneId = (sceneObjects.first as Map<String, dynamic>)['id'];
    final firstHiddenPlot =
        (formulas.first as Map<String, dynamic>)['hiddenPlot3D']
            as Map<String, dynamic>;
    firstHiddenPlot['id'] = sceneId;
    expect(
      () => MathDrawingDocument.decode(jsonEncode(validJson)),
      throwsFormatException,
      reason: 'a hidden plot ID must not collide with a scene object ID',
    );

    final duplicateHiddenJson = document.toJson();
    final duplicateFormulas =
        ((duplicateHiddenJson['drawing'] as Map<String, dynamic>)['formulas']
            as List<dynamic>);
    final duplicateFirst =
        (duplicateFormulas.first as Map<String, dynamic>)['hiddenPlot3D']
            as Map<String, dynamic>;
    final duplicateSecond =
        (duplicateFormulas.last as Map<String, dynamic>)['hiddenPlot3D']
            as Map<String, dynamic>;
    duplicateSecond['id'] = duplicateFirst['id'];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(duplicateHiddenJson)),
      throwsFormatException,
      reason: 'hidden plot IDs must be unique across the document',
    );

    final hiddenAttachmentJson = document.toJson();
    final hiddenAttachmentDrawing =
        hiddenAttachmentJson['drawing'] as Map<String, dynamic>;
    final hiddenAttachmentFormulas =
        hiddenAttachmentDrawing['formulas'] as List<dynamic>;
    final hiddenAttachmentView3D =
        hiddenAttachmentDrawing['view3D'] as Map<String, dynamic>;
    final hiddenAttachmentScene =
        hiddenAttachmentView3D['objects'] as List<dynamic>;
    final hiddenAttachmentPlot =
        ((hiddenAttachmentFormulas.first
                as Map<String, dynamic>)['hiddenPlot3D']
            as Map<String, dynamic>);
    hiddenAttachmentView3D['pointAttachments'] = [
      {
        'pointId': (hiddenAttachmentScene[1] as Map<String, dynamic>)['id'],
        'targetId': hiddenAttachmentPlot['id'],
      },
    ];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(hiddenAttachmentJson)),
      throwsFormatException,
      reason: 'attachments must not target a hidden plot outside the scene',
    );
  });

  test('assigns stable unique IDs to hidden plots missing saved IDs', () {
    final document = MathDrawingDocument(
      name: 'legacy hidden plot IDs',
      drawing: snapshot(
        formulas: [
          FormulaEntry(
            id: 'first',
            rawExpression: 'x',
            hiddenPlot3D: Object3D.point(const Point3D(0, 0, 0)),
          ),
          FormulaEntry(
            id: 'second',
            rawExpression: 'y',
            hiddenPlot3D: Object3D.point(const Point3D(1, 0, 0)),
          ),
        ],
        scene: [
          Object3D.point(const Point3D(2, 0, 0))
              .copyWith(documentId: 'hidden-plot-0'),
        ],
        attachments: const [],
        dependencies: const [],
      ),
    );
    final legacyJson = document.toJson();
    final formulas =
        ((legacyJson['drawing'] as Map<String, dynamic>)['formulas']
            as List<dynamic>);
    for (final formula in formulas) {
      ((formula as Map<String, dynamic>)['hiddenPlot3D']
              as Map<String, dynamic>)
          .remove('id');
    }
    final source = jsonEncode(legacyJson);

    List<String> hiddenPlotIds() =>
        MathDrawingDocument.decode(source).drawing.formulas
            .map((formula) => formula.hiddenPlot3D!.documentId)
            .toList();

    final ids = hiddenPlotIds();
    expect(ids, ['hidden-plot-0-1', 'hidden-plot-1']);
    expect(ids.every((id) => id.isNotEmpty), isTrue);
    expect(ids.toSet().length, ids.length);
    expect(ids, hiddenPlotIds());
    expect(ids, isNot(contains('hidden-plot-0')));
  });

  test(
    'assigns collision-free stable IDs to scene objects missing saved IDs',
    () {
      final json = MathDrawingDocument(
        name: 'legacy scene object IDs',
        drawing: snapshot(
          formulas: [
            FormulaEntry(
              id: 'row',
              rawExpression: 'x',
              hiddenPlot3D: Object3D.point(const Point3D(0, 0, 0))
                  .copyWith(documentId: 'object-2'),
            ),
          ],
          scene: [
            Object3D.point(const Point3D(0, 0, 0)),
            Object3D.point(const Point3D(1, 0, 0)),
            Object3D.point(const Point3D(2, 0, 0)),
          ],
          attachments: const [],
          dependencies: const [],
        ),
      ).toJson();
      final drawing = json['drawing'] as Map<String, dynamic>;
      final view3D = drawing['view3D'] as Map<String, dynamic>;
      final objects = view3D['objects'] as List<dynamic>;
      (objects[0] as Map<String, dynamic>).remove('id');
      (objects[1] as Map<String, dynamic>)['id'] = 'object-0';
      (objects[2] as Map<String, dynamic>)['id'] = null;

      final source = jsonEncode(json);
      final decoded = MathDrawingDocument.decode(source);
      final ids = decoded.drawing.scene3D
          .map((object) => object.documentId)
          .toList();
      expect(ids, ['object-0-1', 'object-0', 'object-2-1']);
      expect(ids.toSet().length, ids.length);
      expect(
        decoded.drawing.formulas.single.hiddenPlot3D!.documentId,
        'object-2',
      );

      final roundTripped = MathDrawingDocument.decode(
        MathDrawingDocument(
          name: decoded.name,
          drawing: decoded.drawing,
        ).encode(),
      );
      expect(
        roundTripped.drawing.scene3D.map((object) => object.documentId),
        ids,
      );
    },
  );

  test('assigns unique fallback IDs when saved IDs collide', () {
    final drawing = snapshot(
      formulas: const [
        FormulaEntry(rawExpression: 'x'),
        FormulaEntry(id: 'formula-0', rawExpression: 'y'),
        FormulaEntry(id: 'formula-0-1', rawExpression: 'z'),
      ],
      scene: [
        Object3D.point(const Point3D(0, 0, 0)),
        Object3D.point(const Point3D(1, 0, 0)).copyWith(documentId: 'object-0'),
        Object3D.point(const Point3D(2, 0, 0))
            .copyWith(documentId: 'object-0-1'),
      ],
      attachments: const [],
      dependencies: const [],
    );

    final decoded = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'colliding IDs', drawing: drawing).encode(),
    );

    expect(decoded.drawing.formulas.map((formula) => formula.id).toSet(), {
      'formula-0',
      'formula-0-1',
      'formula-0-2',
    });
    expect(decoded.drawing.scene3D.map((object) => object.documentId).toSet(), {
      'object-0',
      'object-0-1',
      'object-0-2',
    });
  });

  test('remaps point attachment references to fallback object IDs', () {
    final drawing = snapshot(
      scene: [
        Object3D.point(const Point3D(0, 0, 0)),
        Object3D.sphere(
          center: const Point3D(1, 1, 1),
          radius: 2,
        ).copyWith(documentId: 'sphere-id'),
      ],
      attachments: const [PointAttachment(pointId: '', targetId: 'sphere-id')],
      dependencies: const [],
    );

    final encoded = MathDrawingDocument(
      name: 'attachment',
      drawing: drawing,
    ).toJson();
    final view3D =
        ((encoded['drawing'] as Map<String, dynamic>)['view3D']
            as Map<String, dynamic>);
    expect((view3D['pointAttachments'] as List<dynamic>).single, {
      'pointId': 'object-0',
      'targetId': 'sphere-id',
    });

    final decoded = MathDrawingDocument.decode(jsonEncode(encoded)).drawing;
    expect(decoded.scene3D.first.documentId, 'object-0');
    expect(decoded.pointAttachments3D.single.pointId, 'object-0');
    expect(decoded.pointAttachments3D.single.targetId, 'sphere-id');
  });

  test('remaps construction dependency references to fallback object IDs', () {
    final drawing = snapshot(
      scene: [
        Object3D.polyhedron(
          vertices: const [
            Point3D(0, 0, 0),
            Point3D(1, 0, 0),
            Point3D(0, 1, 0),
          ],
          indices: const [0, 1, 2],
        ),
      ],
      attachments: const [],
      dependencies: [
        ConstructionDependency(
          objectId: '',
          tool: ConstructionTool.polygon,
          inputPoints: const [
            Point3D(0, 0, 0),
            Point3D(1, 0, 0),
            Point3D(0, 1, 0),
          ],
          sourcePointIds: const [null, null, null],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 3,
        ),
      ],
    );

    final encoded = MathDrawingDocument(
      name: 'construction',
      drawing: drawing,
    ).toJson();
    final view3D =
        ((encoded['drawing'] as Map<String, dynamic>)['view3D']
            as Map<String, dynamic>);
    expect(
      (view3D['constructionDependencies'] as List<dynamic>).single['objectId'],
      'object-0',
    );

    final decoded = MathDrawingDocument.decode(jsonEncode(encoded)).drawing;
    expect(decoded.scene3D.single.documentId, 'object-0');
    expect(decoded.constructionDependencies3D.single.objectId, 'object-0');
  });

  test('round trips editable 2D and 3D drawing state', () {
    final doc = MathDrawingDocument(
      name: 'study',
      drawing: snapshot(),
      extensions: const {
        'vendor': {'flag': true},
      },
    );
    final decoded = MathDrawingDocument.decode(doc.encode());
    final s = decoded.drawing;
    expect(decoded.extensions['vendor'], {'flag': true});
    final formula = s.formulas.first;
    expect(formula.id, 'f-17');
    expect(formula.rawExpression, r' x^2 + a ');
    expect(formula.autoColor, isFalse);
    expect(formula.color, const Color(0xFF123456));
    expect(formula.domainStartExpression, r'-2\pi');
    expect(formula.domainEndExpression, 'a + 1');
    expect(
      [formula.includeDomainStart, formula.includeDomainEnd],
      [false, true],
    );
    expect(formula.parameterValues['a'], 2.5);
    expect(s.formulas.last.autoColor, isTrue);
    expect(s.formulas.last.color, const Color(0xFF0088CC));
    expect(s.parameters['a']!.min, -4);
    expect(s.viewport2D.xMax, 5);
    expect(s.showLocalAnalysis2D, isTrue);
    expect(
      [s.showAxes2D, s.showGrid2D, s.showZeros2D, s.showExtrema2D],
      [false, true, false, true],
    );
    expect(s.camera3D.target, const Point3D(1, 2, 3));
    expect(s.camera3D.distance, 17);
    expect(s.projection3D, ProjectionType.perspective);
    expect(
      [s.showAxes3D, s.showPlane3D, s.showGrid3D, s.showLabels3D],
      [false, true, true, false],
    );
    final sphere = s.scene3D.first;
    expect(sphere.documentId, 'sphere-id');
    expect(sphere.type, Object3DType.sphere);
    expect(sphere.sphereCenter, const Point3D(2, 3, 4));
    expect(sphere.sphereRadius, 6);
    expect(sphere.color, 0xFFABCDEF);
    expect(sphere.opacity, 0.4);
    expect(sphere.visible, isFalse);
    expect(sphere.edgeWidth, 4.5);
    expect(sphere.showEdges, isFalse);
    expect(s.scene3D[1].edgeWidth, 3.25);
    expect(s.scene3D[1].showEdges, isFalse);
    expect(s.pointAttachments3D.single.pointId, 'point-id');
    expect(s.polygonSides3D, 8);
    final dependency = s.constructionDependencies3D.single;
    expect(dependency.objectId, 'sphere-id');
    expect(dependency.sourcePointIds, ['point-id']);
    expect(dependency.inputPoints, [const Point3D(1, 2, 3)]);
  });

  test('validates 3D object opacity while decoding documents', () {
    for (final opacity in [-0.01, 1.01]) {
      final json = MathDrawingDocument(
        name: 'opacity',
        drawing: snapshot(),
      ).toJson();
      final drawingJson = json['drawing'] as Map<String, dynamic>;
      final view3DJson = drawingJson['view3D'] as Map<String, dynamic>;
      final objectsJson = view3DJson['objects'] as List<dynamic>;
      (objectsJson.first as Map<String, dynamic>)['opacity'] = opacity;

      expect(
        () => MathDrawingDocument.decode(jsonEncode(json)),
        throwsFormatException,
        reason: 'opacity $opacity must be rejected',
      );
    }

    final boundaryObjects = [
      Object3D.point(const Point3D(0, 0, 0)).copyWith(opacity: 0),
      Object3D.point(const Point3D(1, 1, 1)).copyWith(opacity: 1),
    ];
    final document = MathDrawingDocument(
      name: 'opacity boundaries',
      drawing: snapshot(
        scene: boundaryObjects,
        dependencies: const [],
        attachments: const [],
      ),
    );
    final restored = MathDrawingDocument.decode(document.encode());

    expect(restored.drawing.scene3D.map((object) => object.opacity), [0, 1]);
  });

  test('validates opacity when encoding scene objects and hidden plots', () {
    MathDrawingDocument document(double opacity, {required bool hidden}) {
      final object = Object3D.point(const Point3D(1, 2, 3), opacity: opacity);
      return MathDrawingDocument(
        name: 'opacity',
        drawing: snapshot(
          scene: hidden ? [] : [object],
          formulas: hidden
              ? [
                  FormulaEntry(
                    id: 'hidden',
                    rawExpression: 'x',
                    visible: false,
                    hiddenPlot3D: object,
                  ),
                ]
              : [],
          dependencies: const [],
          attachments: const [],
        ),
      );
    }

    for (final hidden in [false, true]) {
      for (final opacity in [
        -0.01,
        1.01,
        double.nan,
        double.negativeInfinity,
        double.infinity,
      ]) {
        expect(
          document(opacity, hidden: hidden).encode,
          throwsFormatException,
          reason: 'opacity $opacity must be rejected (hidden: $hidden)',
        );
      }
      for (final opacity in [0.0, 1.0]) {
        final drawing = MathDrawingDocument.decode(
          document(opacity, hidden: hidden).encode(),
        ).drawing;
        final restored = hidden
            ? drawing.formulas.single.hiddenPlot3D!
            : drawing.scene3D.single;
        expect(restored.opacity, opacity);
      }
    }
  });

  test('rejects unsupported versions and malformed required state', () {
    final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
    json['version'] = 99;
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    json['version'] = 1;
    (json['drawing'] as Map<String, dynamic>)['polygonSides3D'] = 99;
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
    (json['drawing'] as Map<String, dynamic>)['view'] = 'futureView';
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
  });

  test('cannot serialize a document with a blank name', () {
    for (final name in ['', ' \t\n ']) {
      final document = MathDrawingDocument(name: name, drawing: snapshot());

      expect(() => document.toJson(), throwsFormatException);
      expect(() => document.encode(), throwsFormatException);
    }
  });

  test('cannot serialize a document with invalid 2D viewport bounds', () {
    for (final viewport in [
      const Viewport(xMin: 5, yMin: -4, xMax: 5, yMax: 6),
      const Viewport(xMin: -3, yMin: 6, xMax: 5, yMax: -4),
    ]) {
      final document = MathDrawingDocument(
        name: 'invalid viewport',
        drawing: snapshot(viewport2D: viewport),
      );

      expect(() => document.toJson(), throwsFormatException);
      expect(() => document.encode(), throwsFormatException);
    }
  });

  test('cannot encode a document with a dangling point attachment', () {
    final document = MathDrawingDocument(
      name: 'dangling attachment',
      drawing: snapshot(
        attachments: const [
          PointAttachment(pointId: 'missing-point', targetId: 'sphere-id'),
        ],
      ),
    );

    expect(() => document.encode(), throwsFormatException);
  });

  test('cannot encode a document with dangling construction references', () {
    final document = MathDrawingDocument(
      name: 'dangling dependency',
      drawing: snapshot(
        dependencies: [
          ConstructionDependency(
            objectId: 'missing-object',
            tool: ConstructionTool.sphere,
            inputPoints: const [Point3D(1, 2, 3)],
            sourcePointIds: const ['missing-point'],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 6,
          ),
        ],
      ),
    );

    expect(() => document.encode(), throwsFormatException);
  });

  test('cannot encode a dependency with mismatched source point counts', () {
    final document = MathDrawingDocument(
      name: 'mismatched dependency',
      drawing: snapshot(
        dependencies: [
          ConstructionDependency(
            objectId: 'sphere-id',
            tool: ConstructionTool.sphere,
            inputPoints: const [Point3D(1, 2, 3)],
            sourcePointIds: const [],
            workingPlaneNormal: Vector3D.unitZ,
            polygonSides: 6,
          ),
        ],
      ),
    );

    expect(() => document.encode(), throwsFormatException);
  });

  test('round trips valid point attachments and construction dependencies', () {
    final document = MathDrawingDocument(
      name: 'valid relationships',
      drawing: snapshot(),
    );

    final restored = MathDrawingDocument.decode(document.encode());

    expect(restored.drawing.pointAttachments3D.single.pointId, 'point-id');
    expect(restored.drawing.pointAttachments3D.single.targetId, 'sphere-id');
    expect(
      restored.drawing.constructionDependencies3D.single.objectId,
      'sphere-id',
    );
    expect(restored.drawing.constructionDependencies3D.single.sourcePointIds, [
      'point-id',
    ]);
  });

  test('rejects dangling construction references', () {
    final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
    final drawing = json['drawing'] as Map<String, dynamic>;
    final view3D = drawing['view3D'] as Map<String, dynamic>;
    final deps = view3D['constructionDependencies'] as List<dynamic>;
    (deps.single as Map<String, dynamic>)['sourcePointIds'] = ['missing'];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
  });

  test(
    'rejects a construction dependency attached to the wrong object type',
    () {
      final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
      final drawing = json['drawing'] as Map<String, dynamic>;
      final view3D = drawing['view3D'] as Map<String, dynamic>;
      final dependency =
          (view3D['constructionDependencies'] as List<dynamic>).single
              as Map<String, dynamic>;
      dependency['objectId'] = 'point-id';
      dependency['tool'] = ConstructionTool.polygon.name;

      expect(
        () => MathDrawingDocument.decode(jsonEncode(json)),
        throwsFormatException,
      );

      dependency['tool'] = ConstructionTool.move.name;
      expect(
        () => MathDrawingDocument.decode(jsonEncode(json)),
        throwsFormatException,
      );
    },
  );

  test('round trips a valid polygon construction dependency', () {
    final scene = [
      Object3D.point(const Point3D(0, 0, 0)).copyWith(documentId: 'p1'),
      Object3D.point(const Point3D(1, 0, 0)).copyWith(documentId: 'p2'),
      Object3D.point(const Point3D(0, 1, 0)).copyWith(documentId: 'p3'),
      Object3D.polyhedron(
        vertices: const [Point3D(0, 0, 0), Point3D(1, 0, 0), Point3D(0, 1, 0)],
        indices: const [0, 1, 2],
      ).copyWith(documentId: 'polygon-id'),
    ];
    final drawing = snapshot(
      scene: scene,
      attachments: const [],
      dependencies: [
        ConstructionDependency(
          objectId: 'polygon-id',
          tool: ConstructionTool.polygon,
          inputPoints: const [
            Point3D(0, 0, 0),
            Point3D(1, 0, 0),
            Point3D(0, 1, 0),
          ],
          sourcePointIds: const ['p1', 'p2', 'p3'],
          workingPlaneNormal: Vector3D.unitZ,
          polygonSides: 6,
        ),
      ],
    );

    final decoded = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'polygon', drawing: drawing).encode(),
    );
    expect(decoded.drawing.scene3D.last.type, Object3DType.polyhedron);
    expect(
      decoded.drawing.constructionDependencies3D.single.tool,
      ConstructionTool.polygon,
    );
  });

  test('rejects relationships that point to non-point objects', () {
    final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
    final drawing = json['drawing'] as Map<String, dynamic>;
    final view3D = drawing['view3D'] as Map<String, dynamic>;
    final attachments = view3D['pointAttachments'] as List<dynamic>;
    (attachments.single as Map<String, dynamic>)['pointId'] = 'sphere-id';
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    (attachments.single as Map<String, dynamic>)['pointId'] = 'point-id';
    final dependencies = view3D['constructionDependencies'] as List<dynamic>;
    (dependencies.single as Map<String, dynamic>)['sourcePointIds'] = [
      'sphere-id',
    ];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    (dependencies.single as Map<String, dynamic>)['sourcePointIds'] = [
      'point-id',
    ];
    (dependencies.single as Map<String, dynamic>)['polygonSides'] = 99;
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
  });

  test('rejects malformed object values and invalid camera distance', () {
    final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
    final drawing = json['drawing'] as Map<String, dynamic>;
    final view3D = drawing['view3D'] as Map<String, dynamic>;
    final objects = view3D['objects'] as List<dynamic>;
    (objects.first as Map<String, dynamic>)['indices'] = ['bad-index'];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    (objects.first as Map<String, dynamic>)['indices'] = [];
    final camera = view3D['camera'] as Map<String, dynamic>;
    camera['distance'] = 0;
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    camera['distance'] = 6;
    final parameters = drawing['parameters'] as Map<String, dynamic>;
    final parameter = parameters['a'] as Map<String, dynamic>;
    parameter['min'] = 12.0;
    parameter['max'] = 8.0;
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
  });

  test('rejects parameter values outside their saved slider ranges', () {
    final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
    final drawing = json['drawing'] as Map<String, dynamic>;
    final parameters = drawing['parameters'] as Map<String, dynamic>;
    (parameters['a'] as Map<String, dynamic>)['value'] = 10.0;
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
  });

  test(
    'opens version 1 drawings written before persistence fields were added',
    () {
      final json = MathDrawingDocument(
        name: 'legacy',
        drawing: snapshot(),
      ).toJson();
      final drawing = json['drawing'] as Map<String, dynamic>;
      for (final formula in drawing['formulas'] as List<dynamic>) {
        final fields = formula as Map<String, dynamic>;
        fields.remove('domainStart');
        fields.remove('domainEnd');
        fields.remove('includeDomainStart');
        fields.remove('includeDomainEnd');
      }
      drawing.remove('view2D');
      drawing.remove('polygonSides3D');
      final view3D = drawing['view3D'] as Map<String, dynamic>;
      view3D.remove('pointAttachments');
      view3D.remove('constructionDependencies');
      for (final object in view3D['objects'] as List<dynamic>) {
        (object as Map<String, dynamic>).remove('id');
      }

      final decoded = MathDrawingDocument.decode(jsonEncode(json)).drawing;
      expect(decoded.formulas.first.domainStartExpression, '');
      expect(decoded.formulas.first.includeDomainStart, isTrue);
      expect(decoded.polygonSides3D, 6);
      expect(decoded.showAxes2D, isTrue);
      expect(decoded.showGrid2D, isTrue);
      expect(decoded.showZeros2D, isFalse);
      expect(decoded.showExtrema2D, isFalse);
      expect(decoded.showLocalAnalysis2D, isFalse);
      expect(decoded.scene3D.map((object) => object.documentId), [
        'object-0',
        'object-1',
        'object-2',
      ]);
      expect(decoded.pointAttachments3D, isEmpty);
      expect(decoded.constructionDependencies3D, isEmpty);
    },
  );

  test('rejects mesh indices that cannot describe stored vertices', () {
    final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
    final drawing = json['drawing'] as Map<String, dynamic>;
    final view3D = drawing['view3D'] as Map<String, dynamic>;
    final objects = view3D['objects'] as List<dynamic>;
    final surface = objects.last as Map<String, dynamic>;
    surface['indices'] = [0, 1, 3];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
    surface['indices'] = [0, 1];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );
  });

  test('round trips a curve with a single sampled point', () {
    final points = Expression3D.parametricCurve(
      '(t, sqrt(-t), 0)',
      tMin: 0,
      tMax: 1,
    ).sampleCurve();
    expect(points, [Point3D.origin]);
    final drawing = snapshot(
      scene: [
        ...snapshot().scene3D,
        Object3D.curve(points: points),
      ],
    );

    final decoded = MathDrawingDocument.decode(
      MathDrawingDocument(name: 'curve', drawing: drawing).encode(),
    );
    expect(decoded.drawing.scene3D.last.type, Object3DType.curve);
    expect(decoded.drawing.scene3D.last.vertices, points);
  });

  test('round trips detached incomplete legacy plots with a reused row ID', () {
    final surface = Object3D.surface(
      vertices: const [Point3D(0, 0, 0)],
      indices: const [],
      label: 'deleted surface formula',
    ).copyWith(documentId: 'orphaned-surface', formulaRowId: 'row-1');
    final curve = Object3D.curve(
      points: const [],
      label: 'deleted curve formula',
    ).copyWith(documentId: 'orphaned-curve', formulaRowId: 'row-1');
    final legacy = MathDrawingDocument(
      name: 'legacy plots',
      drawing: snapshot(
        formulas: const [
          FormulaEntry(id: 'row', rawExpression: 'x'),
          FormulaEntry(id: 'row', rawExpression: 'y'),
        ],
        scene: [...snapshot().scene3D, surface, curve],
      ),
    );

    final opened = MathDrawingDocument.decode(legacy.encode());
    expect(opened.drawing.formulas.last.id, 'row-1');
    final reopened = MathDrawingDocument.decode(
      MathDrawingDocument(
        name: 'detached plots',
        drawing: snapshot(
          formulas: [FormulaEntry(id: 'row-1', rawExpression: 'y')],
          scene: opened.drawing.scene3D,
        ),
      ).encode(),
    );
    for (final document in [opened, reopened]) {
      final scene = {
        for (final object in document.drawing.scene3D)
          object.documentId: object,
      };
      expect(scene['orphaned-surface']?.formulaRowId, isNull);
      expect(scene['orphaned-surface']?.detachedFormulaRowId, 'row-1');
      expect(scene['orphaned-surface']?.vertices, surface.vertices);
      expect(scene['orphaned-surface']?.indices, isEmpty);
      expect(scene['orphaned-curve']?.formulaRowId, isNull);
      expect(scene['orphaned-curve']?.detachedFormulaRowId, 'row-1');
      expect(scene['orphaned-curve']?.type, Object3DType.curve);
      expect(scene['orphaned-curve']?.vertices, isEmpty);
    }

    for (final object in [
      Object3D.surface(
        vertices: const [],
        indices: const [],
        label: 'generic surface',
      ),
      Object3D.curve(points: const [], label: 'generic curve'),
    ]) {
      final malformed = MathDrawingDocument(
        name: 'malformed object',
        drawing: snapshot(scene: [...snapshot().scene3D, object]),
      );
      expect(
        () => MathDrawingDocument.decode(malformed.encode()),
        throwsFormatException,
      );
    }
  });

  test('round trips a sampled formula surface with no triangles', () {
    final surface = Object3D.surface(
      vertices: const [Point3D(0, 0, 0)],
      indices: const [],
      label: 'sqrt(A-x*x-y*y)',
    ).copyWith(documentId: 'plot', formulaRowId: 'f-17');
    final document = MathDrawingDocument(
      name: 'partial',
      drawing: snapshot(scene: [...snapshot().scene3D, surface]),
    );
    final restored = MathDrawingDocument.decode(document.encode())
        .drawing
        .scene3D
        .singleWhere((o) => o.documentId == 'plot');
    expect(restored.vertices, hasLength(1));
    expect(restored.indices, isEmpty);
    expect(restored.formulaRowId, 'f-17');
  });

  test('serializes a very large flat sampled surface with finite normals', () {
    final mesh = SurfaceMesh.fromFunction(
      xMin: 0,
      xMax: 1e155,
      yMin: 0,
      yMax: 1e155,
      gridX: 1,
      gridY: 1,
      f: (_, _) => 0,
    );
    expect(mesh.vertices, hasLength(4));
    expect(mesh.indices, hasLength(6));
    for (final normal in mesh.normals) {
      expect(
        normal.x.isFinite && normal.y.isFinite && normal.z.isFinite,
        isTrue,
      );
      expect(normal.z, greaterThan(0));
    }

    final document = MathDrawingDocument(
      name: 'large flat mesh',
      drawing: snapshot(
        scene: [
          ...snapshot().scene3D,
          Object3D.surface(
            vertices: mesh.vertices,
            indices: mesh.indices,
            normals: mesh.normals,
          ),
        ],
      ),
    );
    final encoded = document.encode();
    final restored = MathDrawingDocument.decode(encoded);
    expect(restored.drawing.scene3D.last.normals, mesh.normals);
  });

  test('serializes finite mesh vertices whose edge differences overflow', () {
    final mesh = SurfaceMesh.fromFunction(
      xMin: 0,
      xMax: 1e-200,
      yMin: 0,
      yMax: 1e-200,
      gridX: 1,
      gridY: 1,
      f: (x, y) => x == 0 && y == 0 ? -1e308 : 1e308,
    );
    expect(mesh.vertices, hasLength(4));
    expect(mesh.indices, hasLength(6));
    for (final normal in mesh.normals) {
      expect(
        normal.x.isFinite && normal.y.isFinite && normal.z.isFinite,
        isTrue,
      );
      expect(normal.magnitude, closeTo(1, 1e-10));
    }

    final document = MathDrawingDocument(
      name: 'large elevation mesh',
      drawing: snapshot(
        scene: [
          ...snapshot().scene3D,
          Object3D.surface(
            vertices: mesh.vertices,
            indices: mesh.indices,
            normals: mesh.normals,
          ),
        ],
      ),
    );
    final restored = MathDrawingDocument.decode(document.encode());
    expect(restored.drawing.scene3D.last.normals, mesh.normals);
  });

  test('rejects mesh and curve objects with missing geometry', () {
    final json = MathDrawingDocument(name: 'x', drawing: snapshot()).toJson();
    final drawing = json['drawing'] as Map<String, dynamic>;
    final view3D = drawing['view3D'] as Map<String, dynamic>;
    final objects = view3D['objects'] as List<dynamic>;
    final mesh = objects.last as Map<String, dynamic>;
    mesh['vertices'] = [];
    mesh['indices'] = [0, 0, 0];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    mesh.remove('vertices');
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    mesh['type'] = Object3DType.curve.name;
    mesh['indices'] = [];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(json)),
      throwsFormatException,
    );

    final curveJson = MathDrawingDocument(
      name: 'curve',
      drawing: snapshot(),
    ).toJson();
    final curveDrawing = curveJson['drawing'] as Map<String, dynamic>;
    final curveView = curveDrawing['view3D'] as Map<String, dynamic>;
    final curve =
        (curveView['objects'] as List<dynamic>).first as Map<String, dynamic>;
    curve['type'] = Object3DType.curve.name;
    curve['vertices'] = [
      {'x': 0.0, 'y': 0.0, 'z': 0.0},
      {'x': 1.0, 'y': 1.0, 'z': 0.0},
    ];
    curve['curveStarts'] = [999];
    expect(
      () => MathDrawingDocument.decode(jsonEncode(curveJson)),
      throwsFormatException,
    );
  });
}
