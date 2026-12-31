import 'dart:convert';

import 'package:flutter/material.dart' hide Viewport;

import 'formula_entry.dart';
import 'math_3d_object.dart';
import 'math_3d_relationship.dart';
import 'math_3d_scene.dart';
import 'math_3d_tool.dart';
import 'math_drawing_controller.dart';
import 'math_drawing_state.dart';
import 'math_parameter.dart';
import 'math_document_content.dart';

/// Portable, versioned `.vm` drawing file. Unknown optional keys are retained.
class MathDrawingDocument {
  static const int formatVersion = 1;
  final String name;
  final MathDrawingSnapshot drawing;
  final Map<String, dynamic> extensions;

  const MathDrawingDocument({
    required this.name,
    required this.drawing,
    this.extensions = const {},
  });

  void validate() {
    if (name.trim().isEmpty) {
      throw const FormatException('Document name is missing.');
    }
    final viewport = drawing.viewport2D;
    if (!viewport.xMin.isFinite ||
        !viewport.yMin.isFinite ||
        !viewport.xMax.isFinite ||
        !viewport.yMax.isFinite ||
        viewport.xMin >= viewport.xMax ||
        viewport.yMin >= viewport.yMax) {
      throw const FormatException('2D viewport bounds are invalid.');
    }
    // Validate the IDs and references that will actually be written. The
    // serializer assigns stable fallback IDs for older in-memory snapshots
    // whose objects have missing or colliding IDs.
    final view3D = _snapshotToJson(drawing)['view3D'] as Map<String, dynamic>;
    final serializedObjects = view3D['objects'] as List<Map<String, dynamic>>;
    final objects = drawing.scene3D;
    final ids = serializedObjects
        .map((object) => object['id'] as String)
        .toSet();
    final objectsById = {
      for (var i = 0; i < objects.length; i++)
        serializedObjects[i]['id'] as String: objects[i],
    };
    if (ids.length != objects.length ||
        serializedObjects.any((object) => (object['id'] as String).isEmpty)) {
      throw const FormatException(
        '3D object IDs must be non-empty and unique.',
      );
    }
    final serializedAttachments =
        view3D['pointAttachments'] as List<Map<String, dynamic>>;
    for (final attachment in serializedAttachments) {
      final pointId = attachment['pointId'] as String;
      final targetId = attachment['targetId'] as String;
      if (!ids.contains(pointId) ||
          !ids.contains(targetId) ||
          objectsById[pointId]?.type != Object3DType.point) {
        throw const FormatException(
          'Point attachment references an unknown object ID.',
        );
      }
    }
    final serializedDependencies =
        view3D['constructionDependencies'] as List<Map<String, dynamic>>;
    for (final (index, dependency)
        in drawing.constructionDependencies3D.indexed) {
      final serializedDependency = serializedDependencies[index];
      final objectId = serializedDependency['objectId'] as String;
      final inputPoints =
          serializedDependency['inputPoints'] as List<Map<String, dynamic>>;
      final sourcePointIds =
          serializedDependency['sourcePointIds'] as List<String?>;
      if (!ids.contains(objectId) ||
          !_dependencyMatchesObjectType(dependency, objectsById[objectId]) ||
          dependency.polygonSides < 3 ||
          dependency.polygonSides > 12 ||
          inputPoints.length != sourcePointIds.length ||
          sourcePointIds.any(
            (id) =>
                id != null &&
                (!ids.contains(id) ||
                    objectsById[id]?.type != Object3DType.point),
          )) {
        throw const FormatException(
          'Construction dependency references an invalid object.',
        );
      }
    }
  }

  Map<String, dynamic> toJson() {
    validate();
    return {
      'format': 'visual-math-drawing',
      'version': formatVersion,
      'name': name,
      'drawing': _snapshotToJson(drawing),
      'requiredFeatures': const <String>[],
      if (extensions.isNotEmpty) 'extensions': extensions,
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory MathDrawingDocument.decode(String source) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (e) {
      throw FormatException('Invalid .vm JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>)
      throw const FormatException('A .vm document must be a JSON object.');
    if (decoded['format'] != 'visual-math-drawing')
      throw const FormatException(
        'This is not a Visual Math drawing document.',
      );
    final version = decoded['version'];
    if (version != formatVersion)
      throw FormatException('Unsupported .vm document version: $version.');
    final requiredFeatures = decoded['requiredFeatures'] ?? const <dynamic>[];
    if (requiredFeatures is! List || requiredFeatures.isNotEmpty) {
      throw const FormatException(
        'This document requires unsupported features.',
      );
    }
    final rawName = decoded['name'];
    if (rawName is! String || rawName.trim().isEmpty)
      throw const FormatException('Document name is missing.');
    final drawing = decoded['drawing'];
    if (drawing is! Map<String, dynamic>)
      throw const FormatException('Drawing data is missing or malformed.');
    final rawExtensions = decoded['extensions'];
    if (rawExtensions != null && rawExtensions is! Map<String, dynamic>)
      throw const FormatException('Document extensions must be an object.');
    final MathDrawingSnapshot drawingSnapshot;
    try {
      drawingSnapshot = _snapshotFromJson(drawing);
    } on FormatException {
      rethrow;
    } on TypeError catch (error) {
      throw FormatException('Drawing data is malformed: $error');
    } on ArgumentError catch (error) {
      throw FormatException('Drawing data is malformed: $error');
    }
    return MathDrawingDocument(
      name: rawName,
      drawing: drawingSnapshot,
      extensions: Map.unmodifiable(
        (rawExtensions as Map<String, dynamic>?) ?? const {},
      ),
    );
  }
}

List<String> _uniqueIds(List<String> ids, String prefix) {
  final used = ids.where((id) => id.isNotEmpty).toSet();
  final seen = <String>{};
  return [
    for (var i = 0; i < ids.length; i++)
      if (ids[i].isNotEmpty && seen.add(ids[i]))
        ids[i]
      else
        _addUniqueFallback(ids[i].isEmpty ? '$prefix-$i' : ids[i], used),
  ];
}

String _addUniqueFallback(String base, Set<String> used) {
  var candidate = base;
  for (var suffix = 1; used.contains(candidate); suffix++) {
    candidate = '$base-$suffix';
  }
  used.add(candidate);
  return candidate;
}

String _remapObjectReference(
  List<Object3D> objects,
  List<String> uniqueIds,
  String id, {
  bool Function(Object3D)? matches,
}) {
  final index = objects.indexWhere(
    (object) => object.documentId == id && (matches == null || matches(object)),
  );
  return index < 0 ? id : uniqueIds[index];
}

String? _remapFormulaReference(
  List<FormulaEntry> formulas,
  List<String> uniqueIds,
  String? id,
) {
  if (id == null) return null;
  final index = formulas.indexWhere((formula) => formula.id == id);
  return index < 0 ? id : uniqueIds[index];
}

String? _remapSceneFormulaReference(
  List<FormulaEntry> formulas,
  List<String> uniqueIds,
  List<Object3D> objects,
  int objectIndex,
) {
  final id = objects[objectIndex].formulaRowId;
  if (id == null) return null;
  final formulaIndexes = [
    for (var i = 0; i < formulas.length; i++)
      if (formulas[i].id == id) i,
  ];
  if (formulaIndexes.length < 2) {
    return formulaIndexes.isEmpty ? null : uniqueIds[formulaIndexes.single];
  }

  final label = objects[objectIndex].label?.trim();
  if (label != null && label.isNotEmpty) {
    final labelMatches = formulaIndexes
        .where(
          (i) =>
              formulas[i].rawExpression.trim().isNotEmpty &&
              formulas[i].rawExpression.trim() == label,
        )
        .toList();
    if (labelMatches.length == 1) return uniqueIds[labelMatches.single];
  }

  final visibleFormulaIndexes = [
    for (final i in formulaIndexes)
      if (formulas[i].visible && formulas[i].rawExpression.trim().isNotEmpty) i,
  ];
  final matchingObjects = objects
      .where((object) => object.formulaRowId == id)
      .length;
  if (matchingObjects != visibleFormulaIndexes.length) {
    return uniqueIds[formulaIndexes.first];
  }

  // Formula plot objects are stored in formula-row order. With a complete set
  // of visible plots, that order disambiguates duplicate source row IDs.
  final objectOccurrence = objects
      .take(objectIndex)
      .where((object) => object.formulaRowId == id)
      .length;
  return uniqueIds[visibleFormulaIndexes[objectOccurrence]];
}

Map<String, dynamic> _snapshotToJson(MathDrawingSnapshot s) {
  final formulaIds = _uniqueIds(
    s.formulas.map((formula) => formula.id).toList(),
    'formula',
  );
  final sceneObjectIds = s.scene3D.map((object) => object.documentId).toList();
  final hiddenPlotFormulaIndexes = [
    for (var i = 0; i < s.formulas.length; i++)
      if (s.formulas[i].hiddenPlot3D != null) i,
  ];
  final allObjectIds = _uniqueIds([
    ...sceneObjectIds,
    for (final i in hiddenPlotFormulaIndexes)
      s.formulas[i].hiddenPlot3D!.documentId,
  ], 'object');
  final objectIds = allObjectIds.take(sceneObjectIds.length).toList();
  final hiddenPlotIdsByFormula = {
    for (var i = 0; i < hiddenPlotFormulaIndexes.length; i++)
      hiddenPlotFormulaIndexes[i]: allObjectIds[sceneObjectIds.length + i],
  };
  return _snapshotToJsonWithIds(
    s,
    formulaIds,
    objectIds,
    hiddenPlotIdsByFormula,
  );
}

Map<String, dynamic> _snapshotToJsonWithIds(
  MathDrawingSnapshot s,
  List<String> formulaIds,
  List<String> objectIds,
  Map<int, String> hiddenPlotIdsByFormula,
) => {
  'formulas': [
    for (var i = 0; i < s.formulas.length; i++)
      {
        'id': formulaIds[i],
        'source': s.formulas[i].rawExpression,
        'color': s.formulas[i].color.toARGB32(),
        'colorMode': s.formulas[i].autoColor ? 'auto' : 'custom',
        'visible': s.formulas[i].visible,
        if (s.formulas[i].hiddenPlot3D case final plot?)
          'hiddenPlot3D': _objectToJson(
            plot,
            hiddenPlotIdsByFormula[i]!,
            boundFormulaRowId: plot.formulaRowId == s.formulas[i].id
                ? formulaIds[i]
                : _remapFormulaReference(
                    s.formulas,
                    formulaIds,
                    plot.formulaRowId,
                  ),
          ),
        'domainStart': s.formulas[i].domainStartExpression ?? '',
        'domainEnd': s.formulas[i].domainEndExpression ?? '',
        'includeDomainStart': s.formulas[i].includeDomainStart,
        'includeDomainEnd': s.formulas[i].includeDomainEnd,
        'parameterValues': s.formulas[i].parameterValues,
      },
  ],
  'parameters': {
    for (final e in s.parameters.entries)
      e.key: {
        'value': e.value.value,
        'min': e.value.min,
        'max': e.value.max,
        'step': e.value.step,
      },
  },
  'view': s.activeView.name,
  'activeTool': s.activeTool.name,
  'polygonSides3D': s.polygonSides3D,
  'view2D': {
    'showAxes': s.showAxes2D,
    'showGrid': s.showGrid2D,
    'showZeros': s.showZeros2D,
    'showExtrema': s.showExtrema2D,
    'showLocalAnalysis': s.showLocalAnalysis2D,
  },
  'viewport2D': s.viewport2D.toJson(),
  if (s.sceneRecords.isNotEmpty)
    'sceneRecords': [for (final record in s.sceneRecords) record.toJson()],
  if (s.worksheets.isNotEmpty)
    'worksheets': {
      for (final entry in s.worksheets.entries) entry.key: entry.value.toJson(),
    },
  'view3D': {
    'camera': {
      'target': _point(s.camera3D.target),
      'distance': s.camera3D.distance,
      'theta': s.camera3D.theta,
      'phi': s.camera3D.phi,
    },
    'projection': s.projection3D.name,
    'showAxes': s.showAxes3D,
    'showPlane': s.showPlane3D,
    'showGrid': s.showGrid3D,
    'showLabels': s.showLabels3D,
    'objects': [
      for (var i = 0; i < s.scene3D.length; i++)
        _objectToJson(
          s.scene3D[i],
          objectIds[i],
          boundFormulaRowId: _remapSceneFormulaReference(
            s.formulas,
            formulaIds,
            s.scene3D,
            i,
          ),
        ),
    ],
    'pointAttachments': [
      for (final relationship in s.pointAttachments3D)
        {
          'pointId': _remapObjectReference(
            s.scene3D,
            objectIds,
            relationship.pointId,
            matches: (object) => object.type == Object3DType.point,
          ),
          'targetId': _remapObjectReference(
            s.scene3D,
            objectIds,
            relationship.targetId,
          ),
        },
    ],
    'constructionDependencies': [
      for (final dependency in s.constructionDependencies3D)
        {
          'objectId': _remapObjectReference(
            s.scene3D,
            objectIds,
            dependency.objectId,
            matches: (object) =>
                _dependencyMatchesObjectType(dependency, object),
          ),
          'tool': dependency.tool.name,
          'inputPoints': [for (final p in dependency.inputPoints) _point(p)],
          'sourcePointIds': [
            for (final id in dependency.sourcePointIds)
              id == null
                  ? null
                  : _remapObjectReference(
                      s.scene3D,
                      objectIds,
                      id,
                      matches: (object) => object.type == Object3DType.point,
                    ),
          ],
          'workingPlaneNormal': _vector(dependency.workingPlaneNormal),
          'polygonSides': dependency.polygonSides,
        },
    ],
  },
};

MathDrawingSnapshot _snapshotFromJson(Map<String, dynamic> j) {
  List<Map<String, dynamic>> list(Object? v, String field) {
    if (v is! List || v.any((e) => e is! Map<String, dynamic>))
      throw FormatException(
        'Required field "$field" must be an array of objects.',
      );
    return v.cast<Map<String, dynamic>>();
  }

  Map<String, dynamic> obj(Object? v, String field) {
    if (v is! Map<String, dynamic>)
      throw FormatException('Required field "$field" must be an object.');
    return v;
  }

  final rawFormulas = list(j['formulas'], 'formulas');
  final rawView3D = obj(j['view3D'], 'view3D');
  final rawSceneObjects = list(rawView3D['objects'], 'view3D.objects');
  final usedObjectIds = <String>{
    for (final object in rawSceneObjects)
      if (object['id'] != null) _required<String>(object, 'id'),
    for (final formula in rawFormulas)
      if (formula['hiddenPlot3D'] != null)
        _optional<String>(
          obj(formula['hiddenPlot3D'], 'hiddenPlot3D'),
          'id',
          '',
        ),
  }..remove('');
  final sceneObjectJson = [
    for (final (index, object) in rawSceneObjects.indexed)
      if (object['id'] == null)
        {...object, 'id': _addUniqueFallback('object-$index', usedObjectIds)}
      else
        object,
  ];
  final hiddenPlotFallbackIds = <int, String>{};
  for (final (index, formula) in rawFormulas.indexed) {
    final rawPlot = formula['hiddenPlot3D'];
    if (rawPlot != null && !obj(rawPlot, 'hiddenPlot3D').containsKey('id')) {
      hiddenPlotFallbackIds[index] = _addUniqueFallback(
        'hidden-plot-$index',
        usedObjectIds,
      );
    }
  }
  final formulas = [
    for (final (index, f) in rawFormulas.indexed)
      FormulaEntry(
        id: _required<String>(f, 'id'),
        rawExpression: _required<String>(f, 'source'),
        parsed: null,
        color: Color(_required<int>(f, 'color')),
        autoColor: switch (_required<String>(f, 'colorMode')) {
          'auto' => true,
          'custom' => false,
          _ => throw const FormatException('Unknown formula color mode.'),
        },
        visible: _required<bool>(f, 'visible'),
        hiddenPlot3D: f['hiddenPlot3D'] == null
            ? null
            : _objectFromJson(
                obj(f['hiddenPlot3D'], 'hiddenPlot3D'),
                hiddenPlotFallbackIds[index] ?? '',
              ),
        domainStartExpression: _optional<String>(f, 'domainStart', ''),
        domainEndExpression: _optional<String>(f, 'domainEnd', ''),
        includeDomainStart: _optional<bool>(f, 'includeDomainStart', true),
        includeDomainEnd: _optional<bool>(f, 'includeDomainEnd', true),
        parameterValues: _doubleMap(f['parameterValues']),
      ),
  ];
  final formulaIds = formulas.map((formula) => formula.id).toSet();
  if (formulaIds.length != formulas.length ||
      formulas.any((formula) => formula.id.isEmpty)) {
    throw const FormatException(
      'Formula row IDs must be non-empty and unique.',
    );
  }
  final parameterJson = obj(j['parameters'], 'parameters');
  final parameters = <String, MathParameter>{};
  parameterJson.forEach((key, value) {
    final p = obj(value, 'parameters.$key');
    final parameterValue = _num(p, 'value');
    final min = _num(p, 'min');
    final max = _num(p, 'max');
    if (parameterValue < min || parameterValue > max) {
      throw FormatException(
        'Parameter "$key" value must be within its saved slider range.',
      );
    }
    parameters[key] = MathParameter(
      value: parameterValue,
      min: min,
      max: max,
      step: _num(p, 'step'),
    );
  });
  final view = ViewMode.values.where((e) => e.name == j['view']).firstOrNull;
  if (view == null) throw const FormatException('Unknown active view.');
  final tool = ConstructionTool.values
      .where((e) => e.name == j['activeTool'])
      .firstOrNull;
  if (tool == null)
    throw const FormatException('Unknown active construction tool.');
  final polygonSides3D = _optional<int>(j, 'polygonSides3D', 6);
  if (polygonSides3D < 3 || polygonSides3D > 12) {
    throw const FormatException(
      '3D polygon side count must be between 3 and 12.',
    );
  }
  final viewportJson = obj(j['viewport2D'], 'viewport2D');
  final viewport = Viewport(
    xMin: _num(viewportJson, 'xMin'),
    yMin: _num(viewportJson, 'yMin'),
    xMax: _num(viewportJson, 'xMax'),
    yMax: _num(viewportJson, 'yMax'),
  );
  if (viewport.xMin >= viewport.xMax || viewport.yMin >= viewport.yMax) {
    throw const FormatException('2D viewport bounds are invalid.');
  }
  final v3 = rawView3D;
  final v2 = j['view2D'] == null
      ? const <String, dynamic>{}
      : obj(j['view2D'], 'view2D');
  final camera = obj(v3['camera'], 'view3D.camera');
  final target = _pointFrom(camera['target'], 'view3D.camera.target');
  final cameraDistance = _num(camera, 'distance');
  if (cameraDistance <= 0) {
    throw const FormatException('3D camera distance must be positive.');
  }
  final projection = ProjectionType.values
      .where((e) => e.name == v3['projection'])
      .firstOrNull;
  if (projection == null) throw const FormatException('Unknown 3D projection.');
  final objects = [
    for (final (index, object) in sceneObjectJson.indexed)
      _objectFromJson(object, 'object-$index', validFormulaRowIds: formulaIds),
  ];
  final sceneIds = objects.map((object) => object.documentId).toSet();
  final allObjectIds = [
    ...objects.map((object) => object.documentId),
    for (final formula in formulas)
      if (formula.hiddenPlot3D case final plot?) plot.documentId,
  ];
  final ids = allObjectIds.toSet();
  final objectsById = {for (final object in objects) object.documentId: object};
  if (ids.length != allObjectIds.length ||
      allObjectIds.any((id) => id.isEmpty)) {
    throw const FormatException('3D object IDs must be non-empty and unique.');
  }
  final attachments = [
    for (final relation in list(
      v3['pointAttachments'] ?? const <dynamic>[],
      'view3D.pointAttachments',
    ))
      PointAttachment(
        pointId: _required<String>(relation, 'pointId'),
        targetId: _required<String>(relation, 'targetId'),
      ),
  ];
  final dependencies = [
    for (final dependency in list(
      v3['constructionDependencies'] ?? const <dynamic>[],
      'view3D.constructionDependencies',
    ))
      _dependencyFromJson(dependency),
  ];
  for (final attachment in attachments) {
    if (!sceneIds.contains(attachment.pointId) ||
        !sceneIds.contains(attachment.targetId) ||
        objectsById[attachment.pointId]?.type != Object3DType.point) {
      throw const FormatException(
        'Point attachment references an unknown object ID.',
      );
    }
  }
  for (final dependency in dependencies) {
    if (!sceneIds.contains(dependency.objectId) ||
        !_dependencyMatchesObjectType(
          dependency,
          objectsById[dependency.objectId],
        ) ||
        dependency.polygonSides < 3 ||
        dependency.polygonSides > 12 ||
        dependency.sourcePointIds.any(
          (id) =>
              id != null &&
              (!sceneIds.contains(id) ||
                  objectsById[id]?.type != Object3DType.point),
        )) {
      throw const FormatException(
        'Construction dependency references an invalid object.',
      );
    }
  }
  final rawRecords = j['sceneRecords'] ?? const <dynamic>[];
  if (rawRecords is! List ||
      rawRecords.any((record) => record is! Map<String, dynamic>)) {
    throw const FormatException('sceneRecords must be an array of objects.');
  }
  final rawWorksheets = j['worksheets'] ?? const <String, dynamic>{};
  if (rawWorksheets is! Map<String, dynamic> ||
      rawWorksheets.values.any((value) => value is! Map<String, dynamic>)) {
    throw const FormatException('worksheets must be an object.');
  }
  final records = [
    for (final record in rawRecords)
      MathSceneRecord.fromJson(record as Map<String, dynamic>),
  ];
  MathSceneHistory(records); // Validate unique IDs, references and cycles.
  final worksheets = <String, MathWorksheetData>{};
  for (final entry in rawWorksheets.entries) {
    final worksheet = MathWorksheetData.fromJson(
      entry.value as Map<String, dynamic>,
    );
    if (entry.key != worksheet.mode)
      throw const FormatException('Worksheet key does not match its mode.');
    worksheets[entry.key] = worksheet;
  }
  return MathDrawingSnapshot(
    formulas: formulas,
    parameters: parameters,
    activeView: view,
    activeTool: tool,
    polygonSides3D: polygonSides3D,
    viewport2D: viewport,
    camera3D: Camera3D(
      target: target,
      distance: cameraDistance,
      theta: _num(camera, 'theta'),
      phi: _num(camera, 'phi'),
    ),
    projection3D: projection,
    showAxes3D: _required<bool>(v3, 'showAxes'),
    showPlane3D: _required<bool>(v3, 'showPlane'),
    showGrid3D: _required<bool>(v3, 'showGrid'),
    showLabels3D: _required<bool>(v3, 'showLabels'),
    scene3D: objects,
    showAxes2D: _optional<bool>(v2, 'showAxes', true),
    showGrid2D: _optional<bool>(v2, 'showGrid', true),
    showZeros2D: _optional<bool>(v2, 'showZeros', false),
    showExtrema2D: _optional<bool>(v2, 'showExtrema', false),
    showLocalAnalysis2D: _optional<bool>(v2, 'showLocalAnalysis', false),
    pointAttachments3D: attachments,
    constructionDependencies3D: dependencies,
    sceneRecords: records,
    worksheets: worksheets,
  );
}

bool _dependencyMatchesObjectType(
  ConstructionDependency dependency,
  Object3D? object,
) {
  if (object == null) return false;
  final allowedTypes = switch (dependency.tool) {
    ConstructionTool.point ||
    ConstructionTool.midpoint ||
    ConstructionTool.pointOnObject ||
    ConstructionTool.reflectionInPlane ||
    ConstructionTool.centralSymmetry ||
    ConstructionTool.rotation ||
    ConstructionTool.translation ||
    ConstructionTool.dilation ||
    ConstructionTool.axialSymmetry ||
    ConstructionTool.angle ||
    ConstructionTool.distance ||
    ConstructionTool.area ||
    ConstructionTool.text => const {Object3DType.point},
    ConstructionTool.vector ||
    ConstructionTool.equalVector => const {Object3DType.vector},
    ConstructionTool.line ||
    ConstructionTool.segment ||
    ConstructionTool.ray ||
    ConstructionTool.fixedLengthSegment ||
    ConstructionTool.perpendicularLine ||
    ConstructionTool.parallelLine ||
    ConstructionTool.angleBisector => const {Object3DType.line},
    ConstructionTool.plane => const {Object3DType.plane},
    ConstructionTool.generalPlane ||
    ConstructionTool.parallelPlane ||
    ConstructionTool.perpendicularPlane => const {
      Object3DType.plane,
      Object3DType.point,
    },
    ConstructionTool.sphere ||
    ConstructionTool.sphereByRadius => const {Object3DType.sphere},
    ConstructionTool.cube ||
    ConstructionTool.pyramid ||
    ConstructionTool.prism ||
    ConstructionTool.tetrahedron ||
    ConstructionTool.cone ||
    ConstructionTool.cylinder ||
    ConstructionTool.extrudeCone ||
    ConstructionTool.extrudePrism ||
    ConstructionTool.polygon ||
    ConstructionTool.regularPolygon ||
    ConstructionTool.circularSector ||
    ConstructionTool.circumcircleSector => const {Object3DType.polyhedron},
    ConstructionTool.surfaceOfRevolution => const {
      Object3DType.surface,
      Object3DType.curve,
    },
    ConstructionTool.circle ||
    ConstructionTool.circleAxisPoint ||
    ConstructionTool.circleCenterNormalRadius ||
    ConstructionTool.circleThreePoints ||
    ConstructionTool.arc ||
    ConstructionTool.circumcircleArc ||
    ConstructionTool.ellipse ||
    ConstructionTool.conic ||
    ConstructionTool.parabola ||
    ConstructionTool.hyperbola ||
    ConstructionTool.locus ||
    ConstructionTool.polyline => const {Object3DType.curve},
    _ => null,
  };
  return allowedTypes != null && allowedTypes.contains(object.type);
}

T _required<T>(Map<String, dynamic> m, String k) {
  final v = m[k];
  if (v is! T)
    throw FormatException('Required field "$k" is missing or invalid.');
  return v;
}

T _optional<T>(Map<String, dynamic> m, String k, T fallback) {
  if (!m.containsKey(k)) return fallback;
  final value = m[k];
  if (value is! T) {
    throw FormatException('Optional field "$k" is invalid.');
  }
  return value;
}

double _num(Map<String, dynamic> m, String k) {
  final v = m[k];
  if (v is! num || !v.toDouble().isFinite)
    throw FormatException('Required number "$k" is invalid.');
  return v.toDouble();
}

Map<String, double> _doubleMap(Object? v) {
  if (v == null) return const {};
  if (v is! Map<String, dynamic>)
    throw const FormatException('Formula parameter values must be an object.');
  return {
    for (final e in v.entries)
      e.key: (e.value is num && (e.value as num).toDouble().isFinite)
          ? (e.value as num).toDouble()
          : (throw FormatException('Invalid parameter value "${e.key}".')),
  };
}

Map<String, double> _point(Point3D p) => {'x': p.x, 'y': p.y, 'z': p.z};
Point3D _pointFrom(Object? v, String field) {
  if (v is! Map<String, dynamic>)
    throw FormatException('Required point "$field" is invalid.');
  return Point3D(_num(v, 'x'), _num(v, 'y'), _num(v, 'z'));
}

Map<String, double> _vector(Vector3D v) => {'x': v.x, 'y': v.y, 'z': v.z};
Vector3D _vectorFrom(Object? v, String field) {
  if (v is! Map<String, dynamic>)
    throw FormatException('Required vector "$field" is invalid.');
  return Vector3D(_num(v, 'x'), _num(v, 'y'), _num(v, 'z'));
}

ConstructionDependency _dependencyFromJson(Map<String, dynamic> json) {
  final tool = ConstructionTool.values
      .where((value) => value.name == json['tool'])
      .firstOrNull;
  if (tool == null)
    throw const FormatException('Unknown construction dependency tool.');
  final inputPoints = json['inputPoints'];
  final sourceIds = json['sourcePointIds'];
  if (inputPoints is! List ||
      sourceIds is! List ||
      inputPoints.length != sourceIds.length) {
    throw const FormatException(
      'Construction dependency inputs are malformed.',
    );
  }
  if (sourceIds.any((id) => id != null && id is! String)) {
    throw const FormatException(
      'Construction dependency source IDs are malformed.',
    );
  }
  return ConstructionDependency(
    objectId: _required<String>(json, 'objectId'),
    tool: tool,
    inputPoints: [
      for (final point in inputPoints)
        _pointFrom(point, 'dependency.inputPoints'),
    ],
    sourcePointIds: sourceIds.cast<String?>(),
    workingPlaneNormal: _vectorFrom(
      json['workingPlaneNormal'],
      'dependency.workingPlaneNormal',
    ),
    polygonSides: _required<int>(json, 'polygonSides'),
  );
}

Map<String, dynamic> _objectToJson(
  Object3D o,
  String id, {
  String? boundFormulaRowId,
}) => {
  'id': id,
  'type': o.type.name,
  if (boundFormulaRowId ?? o.formulaRowId ?? o.detachedFormulaRowId
      case final rowId?)
    'formulaRowId': rowId,
  if (boundFormulaRowId == null &&
      (o.formulaRowId != null || o.detachedFormulaRowId != null))
    'formulaRowDetached': true,
  'color': o.color,
  'opacity': _validatedOpacity(o.opacity),
  'edgeWidth': o.edgeWidth,
  'showEdges': o.showEdges,
  'visible': o.visible,
  'label': o.label,
  if (o.generatedLabelSource != null)
    'generatedLabelSource': o.generatedLabelSource,
  'transformOrigin': o.transformOrigin,
  'text': o.isTextAnnotation ? o.label : null,
  'point': _point(o.point),
  'pointA': _point(o.pointA),
  'pointB': _point(o.pointB),
  'lineKind': o.lineKind.name,
  'plane': [o.planeA, o.planeB, o.planeC, o.planeD],
  'vertices': [for (final p in o.vertices) _point(p)],
  'indices': o.indices,
  'normals': [for (final n in o.normals) _vector(n)],
  'curveStarts': o.curveStarts,
  'sphereCenter': _point(o.sphereCenter),
  'sphereRadius': o.sphereRadius,
  'vector': _vector(o.vector),
  if (o.conic != null)
    'conic': {
      'origin': _point(o.conic!.origin),
      'axisU': _vector(o.conic!.axisU),
      'axisV': _vector(o.conic!.axisV),
      'quadraticX': o.conic!.quadraticX,
      'quadraticXY': o.conic!.quadraticXY,
      'quadraticY': o.conic!.quadraticY,
      'linearX': o.conic!.linearX,
      'linearY': o.conic!.linearY,
      'constant': o.conic!.constant,
    },
};

double _validatedOpacity(double opacity) {
  if (!opacity.isFinite || opacity < 0 || opacity > 1) {
    throw const FormatException('3D object opacity must be between 0 and 1.');
  }
  return opacity;
}

Object3D _objectFromJson(
  Map<String, dynamic> j,
  String fallbackId, {
  Set<String>? validFormulaRowIds,
}) {
  final type = Object3DType.values
      .where((e) => e.name == j['type'])
      .firstOrNull;
  if (type == null) throw const FormatException('Unsupported 3D object type.');
  final color = _required<int>(j, 'color'),
      opacity = _validatedOpacity(_num(j, 'opacity')),
      label = j['label'] as String?,
      edgeWidth = _num(j, 'edgeWidth');
  final generatedLabelSource = j.containsKey('generatedLabelSource')
      ? _optional<String>(j, 'generatedLabelSource', '')
      : null;
  if (generatedLabelSource != null && label == null) {
    throw const FormatException(
      'Generated object labels require a display label.',
    );
  }
  final showEdges = _required<bool>(j, 'showEdges');
  final savedFormulaRowId = j['formulaRowId'] as String?;
  final rawVertices = j['vertices'];
  final rawIndices = j['indices'];
  // A saved source ID still identifies sampled geometry when the row is gone.
  // The marker prevents a later formula with the same ID from claiming it.
  final detachedFormulaRow =
      _optional<bool>(j, 'formulaRowDetached', false) ||
      (validFormulaRowIds != null &&
          !validFormulaRowIds.contains(savedFormulaRowId));
  final formulaRowId = detachedFormulaRow ? null : savedFormulaRowId;
  final detachedFormulaRowId = detachedFormulaRow ? savedFormulaRowId : null;
  final incompleteFormulaGeometry =
      savedFormulaRowId != null &&
      label != null &&
      rawIndices is List &&
      rawIndices.isEmpty;
  if (type == Object3DType.curve &&
      (rawVertices is! List ||
          (rawVertices.isEmpty && !incompleteFormulaGeometry))) {
    throw const FormatException(
      'Curve geometry must contain at least one point.',
    );
  }
  if ((type == Object3DType.surface || type == Object3DType.polyhedron) &&
      (rawVertices is! List ||
          rawIndices is! List ||
          ((rawVertices.length < 3 || rawIndices.length < 3) &&
              !(type == Object3DType.surface && incompleteFormulaGeometry)))) {
    throw const FormatException('Mesh geometry is missing required triangles.');
  }
  final vertices = (j['vertices'] as List? ?? const [])
      .map((p) => _pointFrom(p, 'object.vertices'))
      .toList();
  final indices = (j['indices'] as List? ?? const [])
      .map((v) => v as int)
      .toList();
  final normals = (j['normals'] as List? ?? const [])
      .map((v) => _vectorFrom(v, 'object.normals'))
      .toList();
  final curveStarts = (j['curveStarts'] as List? ?? const [])
      .map((value) => value as int)
      .toList();
  if (type == Object3DType.curve &&
      (curveStarts.any((start) => start <= 0 || start >= vertices.length) ||
          curveStarts.toSet().length != curveStarts.length ||
          curveStarts.asMap().entries.any(
            (entry) =>
                entry.key > 0 && curveStarts[entry.key - 1] >= entry.value,
          ))) {
    throw const FormatException('Curve branch indices are invalid.');
  }
  if ((type == Object3DType.surface || type == Object3DType.polyhedron) &&
      (indices.length % 3 != 0 ||
          indices.any((index) => index < 0 || index >= vertices.length))) {
    throw const FormatException('Mesh triangle indices are invalid.');
  }
  switch (type) {
    case Object3DType.point:
      final point = _pointFrom(j['point'], 'object.point');
      final result = j['text'] is String
          ? Object3D.text(
              point,
              text: j['text'] as String,
              color: color,
              opacity: opacity,
            )
          : Object3D.point(point, color: color, opacity: opacity, label: label);
      return result.copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
    case Object3DType.line:
      final kind = Line3DKind.values
          .where((e) => e.name == j['lineKind'])
          .firstOrNull;
      if (kind == null) throw const FormatException('Unknown line kind.');
      return Object3D.line(
        _pointFrom(j['pointA'], 'object.pointA'),
        _pointFrom(j['pointB'], 'object.pointB'),
        lineKind: kind,
        color: color,
        opacity: opacity,
        label: label,
      ).copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
    case Object3DType.plane:
      final p = j['plane'];
      if (p is! List ||
          p.length != 4 ||
          p.any((v) => v is! num || !v.toDouble().isFinite))
        throw const FormatException('Plane geometry is invalid.');
      return Object3D.plane(
        a: (p[0] as num).toDouble(),
        b: (p[1] as num).toDouble(),
        c: (p[2] as num).toDouble(),
        d: (p[3] as num).toDouble(),
        color: color,
        opacity: opacity,
        label: label,
      ).copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
    case Object3DType.surface:
      return Object3D.surface(
        vertices: vertices,
        indices: indices,
        normals: normals,
        color: color,
        opacity: opacity,
        edgeWidth: edgeWidth,
        showEdges: showEdges,
        label: label,
      ).copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
    case Object3DType.sphere:
      return Object3D.sphere(
        center: _pointFrom(j['sphereCenter'], 'object.sphereCenter'),
        radius: _num(j, 'sphereRadius'),
        color: color,
        opacity: opacity,
        label: label,
      ).copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
    case Object3DType.polyhedron:
      return Object3D.polyhedron(
        vertices: vertices,
        indices: indices,
        color: color,
        opacity: opacity,
        edgeWidth: edgeWidth,
        showEdges: showEdges,
        label: label,
      ).copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
    case Object3DType.vector:
      return Object3D.vectorObj(
        vector: _vectorFrom(j['vector'], 'object.vector'),
        origin: _pointFrom(j['point'], 'object.point'),
        color: color,
        opacity: opacity,
        label: label,
      ).copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
    case Object3DType.curve:
      final cj = j['conic'];
      Conic3D? conic;
      if (cj != null) {
        if (cj is! Map<String, dynamic>)
          throw const FormatException('Conic data is malformed.');
        conic = Conic3D(
          origin: _pointFrom(cj['origin'], 'conic.origin'),
          axisU: _vectorFrom(cj['axisU'], 'conic.axisU'),
          axisV: _vectorFrom(cj['axisV'], 'conic.axisV'),
          quadraticX: _num(cj, 'quadraticX'),
          quadraticXY: _num(cj, 'quadraticXY'),
          quadraticY: _num(cj, 'quadraticY'),
          linearX: _num(cj, 'linearX'),
          linearY: _num(cj, 'linearY'),
          constant: _num(cj, 'constant'),
        );
      }
      return Object3D.curve(
        points: vertices,
        curveStarts: curveStarts,
        conic: conic,
        color: color,
        opacity: opacity,
        label: label,
      ).copyWith(
        documentId: _optional<String>(j, 'id', fallbackId),
        generatedLabelSource: generatedLabelSource,
        formulaRowId: formulaRowId,
        detachedFormulaRowId: detachedFormulaRowId,
        visible: _required<bool>(j, 'visible'),
        transformOrigin: _required<bool>(j, 'transformOrigin'),
        edgeWidth: edgeWidth,
        showEdges: showEdges,
      );
  }
}
