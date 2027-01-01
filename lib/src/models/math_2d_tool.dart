import 'package:flutter/material.dart';

/// Stable identifiers for the 2D construction tools planned by the workspace.
enum Math2DToolId {
  move,
  point,
  slider,
  intersectionPoint,
  extremum,
  zero,
  bestFitLine,
  selectObject,
  panView,
  deleteObject,
  toggleLabels,
  toggleObject,
  copyStyle,
  image,
  text,
  angle,
  distance,
  area,
  fixedAngle,
  slope,
  pointOnObject,
  attachDetachPoint,
  complexPoint,
  list,
  midpoint,
  perpendicularLine,
  perpendicularBisector,
  parallelLine,
  angleBisector,
  tangent,
  locus,
  segment,
  line,
  ray,
  vector,
  fixedLengthSegment,
  equalVector,
  polarDiameter,
  polyline,
  polygon,
  regularPolygon,
  vectorPolygon,
  rigidPolygon,
  circleCenterPoint,
  circleByRadius,
  semicircle,
  circleCenterRadius,
  circleThreePoints,
  arc,
  circumcircleArc,
  circularSector,
  circumcircleSector,
  ellipse,
  conic,
  parabola,
  hyperbola,
  axialSymmetry,
  centralSymmetry,
  translation,
  rotation,
  dilation,
  inversion,
  pen,
  freehandShape,
  relation,
  button,
  checkbox,
  inputField,
  // Legacy action IDs retained for source compatibility with the pre-catalog
  // workspace API. Construction metadata intentionally excludes these values.
  fitView,
  zoomIn,
  zoomOut,
  plotFormula,
}

enum Math2DToolGroup {
  basic('基本工具'),
  edit('编辑'),
  media('媒体'),
  measurement('度量'),
  points('点'),
  construction('作图'),
  lines('直线'),
  polygons('多边形'),
  circles('圆'),
  conics('圆锥曲线'),
  transforms('变换'),
  other('其他');

  const Math2DToolGroup(this.label);
  final String label;
}

enum MathToolStepInputType { point, object, number, angle, text }

class MathToolStepDefinition {
  const MathToolStepDefinition(this.prompt, this.inputType);
  const MathToolStepDefinition.point(this.prompt)
    : inputType = MathToolStepInputType.point;
  const MathToolStepDefinition.object(this.prompt)
    : inputType = MathToolStepInputType.object;
  const MathToolStepDefinition.number(this.prompt)
    : inputType = MathToolStepInputType.number;
  const MathToolStepDefinition.angle(this.prompt)
    : inputType = MathToolStepInputType.angle;
  const MathToolStepDefinition.text(this.prompt)
    : inputType = MathToolStepInputType.text;
  final String prompt;
  final MathToolStepInputType inputType;
}

class Math2DToolInfo {
  const Math2DToolInfo(
    this.id,
    this.name,
    this.group,
    this.icon, {
    this.steps = const [],
    this.wired = false,
  });

  final Math2DToolId id;
  final String name;
  final Math2DToolGroup group;
  final IconData icon;
  final List<MathToolStepDefinition> steps;

  /// True only after a 2D construction dispatcher handles this tool end to end.
  final bool wired;
}

/// Canonical 2D catalog. Group lists preserve deliberate shortcuts and aliases;
/// [all] keeps one stable metadata entry per ID.
abstract final class Math2DToolCatalog {
  static const Map<Math2DToolGroup, List<Math2DToolId>> groupEntries = {
    Math2DToolGroup.basic: [
      Math2DToolId.move,
      Math2DToolId.point,
      Math2DToolId.slider,
      Math2DToolId.intersectionPoint,
      Math2DToolId.extremum,
      Math2DToolId.zero,
      Math2DToolId.bestFitLine,
    ],
    Math2DToolGroup.edit: [
      Math2DToolId.selectObject,
      Math2DToolId.panView,
      Math2DToolId.deleteObject,
      Math2DToolId.toggleLabels,
      Math2DToolId.toggleObject,
      Math2DToolId.copyStyle,
    ],
    Math2DToolGroup.media: [Math2DToolId.image, Math2DToolId.text],
    Math2DToolGroup.measurement: [
      Math2DToolId.angle,
      Math2DToolId.distance,
      Math2DToolId.area,
      Math2DToolId.fixedAngle,
      Math2DToolId.slope,
    ],
    Math2DToolGroup.points: [
      Math2DToolId.point,
      Math2DToolId.intersectionPoint,
      Math2DToolId.pointOnObject,
      Math2DToolId.attachDetachPoint,
      Math2DToolId.extremum,
      Math2DToolId.zero,
      Math2DToolId.complexPoint,
      Math2DToolId.list,
    ],
    Math2DToolGroup.construction: [
      Math2DToolId.midpoint,
      Math2DToolId.perpendicularLine,
      Math2DToolId.perpendicularBisector,
      Math2DToolId.parallelLine,
      Math2DToolId.angleBisector,
      Math2DToolId.tangent,
      Math2DToolId.locus,
    ],
    Math2DToolGroup.lines: [
      Math2DToolId.segment,
      Math2DToolId.line,
      Math2DToolId.ray,
      Math2DToolId.vector,
      Math2DToolId.fixedLengthSegment,
      Math2DToolId.equalVector,
      Math2DToolId.polarDiameter,
      Math2DToolId.polyline,
    ],
    Math2DToolGroup.polygons: [
      Math2DToolId.polygon,
      Math2DToolId.regularPolygon,
      Math2DToolId.vectorPolygon,
      Math2DToolId.rigidPolygon,
    ],
    Math2DToolGroup.circles: [
      Math2DToolId.circleCenterPoint,
      Math2DToolId.circleByRadius,
      Math2DToolId.semicircle,
      Math2DToolId.circleCenterRadius,
      Math2DToolId.circleThreePoints,
      Math2DToolId.arc,
      Math2DToolId.circumcircleArc,
      Math2DToolId.circularSector,
      Math2DToolId.circumcircleSector,
    ],
    Math2DToolGroup.conics: [
      Math2DToolId.ellipse,
      Math2DToolId.conic,
      Math2DToolId.parabola,
      Math2DToolId.hyperbola,
    ],
    Math2DToolGroup.transforms: [
      Math2DToolId.axialSymmetry,
      Math2DToolId.centralSymmetry,
      Math2DToolId.translation,
      Math2DToolId.rotation,
      Math2DToolId.dilation,
      Math2DToolId.inversion,
    ],
    Math2DToolGroup.other: [
      Math2DToolId.pen,
      Math2DToolId.freehandShape,
      Math2DToolId.relation,
      Math2DToolId.button,
      Math2DToolId.checkbox,
      Math2DToolId.inputField,
    ],
  };

  static const Map<Math2DToolId, Math2DToolInfo> all = {
    Math2DToolId.move: Math2DToolInfo(
      Math2DToolId.move,
      '移动',
      Math2DToolGroup.basic,
      Icons.near_me_outlined,
      wired: true,
    ),
    Math2DToolId.point: Math2DToolInfo(
      Math2DToolId.point,
      '描点',
      Math2DToolGroup.points,
      Icons.add_location_alt_outlined,
      steps: [MathToolStepDefinition.point('选择点的位置')],
      wired: true,
    ),
    Math2DToolId.slider: Math2DToolInfo(
      Math2DToolId.slider,
      '滑动条',
      Math2DToolGroup.basic,
      Icons.tune,
      steps: [MathToolStepDefinition.number('设置参数范围和初始值')],
      wired: true,
    ),
    Math2DToolId.intersectionPoint: Math2DToolInfo(
      Math2DToolId.intersectionPoint,
      '交点',
      Math2DToolGroup.points,
      Icons.join_inner,
      steps: [
        MathToolStepDefinition.object('选择第一个相交对象'),
        MathToolStepDefinition.object('选择第二个相交对象'),
      ],
      wired: true,
    ),
    Math2DToolId.extremum: Math2DToolInfo(
      Math2DToolId.extremum,
      '极值点',
      Math2DToolGroup.points,
      Icons.insights,
      steps: [MathToolStepDefinition.object('选择要分析的函数')],
      wired: true,
    ),
    Math2DToolId.zero: Math2DToolInfo(
      Math2DToolId.zero,
      '零值点',
      Math2DToolGroup.points,
      Icons.radio_button_checked,
      steps: [MathToolStepDefinition.object('选择要分析的函数')],
      wired: true,
    ),
    Math2DToolId.bestFitLine: Math2DToolInfo(
      Math2DToolId.bestFitLine,
      '最佳拟合直线',
      Math2DToolGroup.basic,
      Icons.data_object,
      steps: [MathToolStepDefinition.object('选择点列表中的点')],
      wired: true,
    ),
    Math2DToolId.selectObject: Math2DToolInfo(
      Math2DToolId.selectObject,
      '选择对象',
      Math2DToolGroup.edit,
      Icons.select_all,
      steps: [MathToolStepDefinition.object('选择对象')],
      wired: true,
    ),
    Math2DToolId.panView: Math2DToolInfo(
      Math2DToolId.panView,
      '移动视图',
      Math2DToolGroup.edit,
      Icons.pan_tool_outlined,
      wired: true,
    ),
    Math2DToolId.deleteObject: Math2DToolInfo(
      Math2DToolId.deleteObject,
      '删除',
      Math2DToolGroup.edit,
      Icons.delete_outline,
      steps: [MathToolStepDefinition.object('选择要删除的对象')],
      wired: true,
    ),
    Math2DToolId.toggleLabels: Math2DToolInfo(
      Math2DToolId.toggleLabels,
      '显示/隐藏标签',
      Math2DToolGroup.edit,
      Icons.label_outline,
      steps: [MathToolStepDefinition.object('选择要显示或隐藏标签的对象')],
      wired: true,
    ),
    Math2DToolId.toggleObject: Math2DToolInfo(
      Math2DToolId.toggleObject,
      '显示/隐藏对象',
      Math2DToolGroup.edit,
      Icons.visibility_outlined,
      steps: [MathToolStepDefinition.object('选择要显示或隐藏的对象')],
      wired: true,
    ),
    Math2DToolId.copyStyle: Math2DToolInfo(
      Math2DToolId.copyStyle,
      '复制样式',
      Math2DToolGroup.edit,
      Icons.format_paint_outlined,
      steps: [
        MathToolStepDefinition.object('选择样式来源对象'),
        MathToolStepDefinition.object('选择目标对象'),
      ],
      wired: true,
    ),
    Math2DToolId.image: Math2DToolInfo(
      Math2DToolId.image,
      '图片',
      Math2DToolGroup.media,
      Icons.image_outlined,
      wired: true,
      steps: [MathToolStepDefinition.point('选择图片位置')],
    ),
    Math2DToolId.text: Math2DToolInfo(
      Math2DToolId.text,
      '文本',
      Math2DToolGroup.media,
      Icons.title,
      wired: true,
      steps: [
        MathToolStepDefinition.point('选择文本位置'),
        MathToolStepDefinition.text('输入文本内容'),
      ],
    ),
    Math2DToolId.angle: Math2DToolInfo(
      Math2DToolId.angle,
      '角度',
      Math2DToolGroup.measurement,
      Icons.architecture,
      steps: [
        MathToolStepDefinition.point('选择第一点'),
        MathToolStepDefinition.point('选择顶点'),
        MathToolStepDefinition.point('选择第三点'),
      ],
      wired: true,
    ),
    Math2DToolId.distance: Math2DToolInfo(
      Math2DToolId.distance,
      '距离/长度',
      Math2DToolGroup.measurement,
      Icons.compress,
      steps: [
        MathToolStepDefinition.point('选择第一个点或线段、曲线'),
        MathToolStepDefinition.point('选择第二个点'),
      ],
      wired: true,
    ),
    Math2DToolId.area: Math2DToolInfo(
      Math2DToolId.area,
      '面积',
      Math2DToolGroup.measurement,
      Icons.square_foot,
      steps: [MathToolStepDefinition.object('选择封闭对象')],
      wired: true,
    ),
    Math2DToolId.fixedAngle: Math2DToolInfo(
      Math2DToolId.fixedAngle,
      '定角',
      Math2DToolGroup.measurement,
      Icons.rotate_90_degrees_ccw,
      steps: [
        MathToolStepDefinition.point('选择起始边上的点'),
        MathToolStepDefinition.point('选择顶点'),
        MathToolStepDefinition.angle('输入角度（°）'),
      ],
      wired: true,
    ),
    Math2DToolId.slope: Math2DToolInfo(
      Math2DToolId.slope,
      '斜率',
      Math2DToolGroup.measurement,
      Icons.trending_up,
      steps: [MathToolStepDefinition.object('选择直线')],
      wired: true,
    ),
    Math2DToolId.pointOnObject: Math2DToolInfo(
      Math2DToolId.pointOnObject,
      '对象上的点',
      Math2DToolGroup.points,
      Icons.place_outlined,
      steps: [MathToolStepDefinition.object('选择对象上的位置')],
      wired: true,
    ),
    Math2DToolId.attachDetachPoint: Math2DToolInfo(
      Math2DToolId.attachDetachPoint,
      '附着/脱离点',
      Math2DToolGroup.points,
      Icons.link,
      steps: [MathToolStepDefinition.point('选择要切换附着状态的点')],
      wired: true,
    ),
    Math2DToolId.complexPoint: Math2DToolInfo(
      Math2DToolId.complexPoint,
      '复数点',
      Math2DToolGroup.points,
      Icons.scatter_plot,
      steps: [
        MathToolStepDefinition.number('输入实部'),
        MathToolStepDefinition.number('输入虚部'),
      ],
      wired: true,
    ),
    Math2DToolId.list: Math2DToolInfo(
      Math2DToolId.list,
      '列表',
      Math2DToolGroup.points,
      Icons.list_alt,
      steps: [MathToolStepDefinition.text('输入点或数值列表')],
      wired: true,
    ),
    Math2DToolId.midpoint: Math2DToolInfo(
      Math2DToolId.midpoint,
      '中点/中心',
      Math2DToolGroup.construction,
      Icons.linear_scale,
      steps: [
        MathToolStepDefinition.point('选择第一个点'),
        MathToolStepDefinition.point('选择第二个点'),
      ],
      wired: true,
    ),
    Math2DToolId.perpendicularLine: Math2DToolInfo(
      Math2DToolId.perpendicularLine,
      '垂线',
      Math2DToolGroup.construction,
      Icons.vertical_align_center,
      steps: [
        MathToolStepDefinition.point('选择垂线经过点'),
        MathToolStepDefinition.object('选择目标直线'),
      ],
      wired: true,
    ),
    Math2DToolId.perpendicularBisector: Math2DToolInfo(
      Math2DToolId.perpendicularBisector,
      '中垂线',
      Math2DToolGroup.construction,
      Icons.vertical_split,
      steps: [
        MathToolStepDefinition.point('选择第一个端点'),
        MathToolStepDefinition.point('选择第二个端点'),
      ],
      wired: true,
    ),
    Math2DToolId.parallelLine: Math2DToolInfo(
      Math2DToolId.parallelLine,
      '平行线',
      Math2DToolGroup.construction,
      Icons.vertical_align_top,
      steps: [
        MathToolStepDefinition.point('选择经过点'),
        MathToolStepDefinition.object('选择方向直线'),
      ],
      wired: true,
    ),
    Math2DToolId.angleBisector: Math2DToolInfo(
      Math2DToolId.angleBisector,
      '角平分线',
      Math2DToolGroup.construction,
      Icons.call_split,
      steps: [
        MathToolStepDefinition.point('选择一边上的点'),
        MathToolStepDefinition.point('选择角顶点'),
        MathToolStepDefinition.point('选择另一边上的点'),
      ],
      wired: true,
    ),
    Math2DToolId.tangent: Math2DToolInfo(
      Math2DToolId.tangent,
      '切线',
      Math2DToolGroup.construction,
      Icons.touch_app_outlined,
      steps: [
        MathToolStepDefinition.point('选择圆锥曲线上的点、外部点或函数横坐标'),
        MathToolStepDefinition.object('选择曲线'),
      ],
      wired: true,
    ),
    Math2DToolId.locus: Math2DToolInfo(
      Math2DToolId.locus,
      '轨迹',
      Math2DToolGroup.construction,
      Icons.route,
      steps: [
        MathToolStepDefinition.point('选择依赖驱动点的轨迹点'),
        MathToolStepDefinition.point('选择路径上的驱动点'),
      ],
      wired: true,
    ),
    Math2DToolId.segment: Math2DToolInfo(
      Math2DToolId.segment,
      '线段',
      Math2DToolGroup.lines,
      Icons.horizontal_rule,
      steps: [
        MathToolStepDefinition.point('选择起点'),
        MathToolStepDefinition.point('选择终点'),
      ],
      wired: true,
    ),
    Math2DToolId.line: Math2DToolInfo(
      Math2DToolId.line,
      '直线',
      Math2DToolGroup.lines,
      Icons.timeline,
      steps: [
        MathToolStepDefinition.point('选择第一个点'),
        MathToolStepDefinition.point('选择第二个点'),
      ],
      wired: true,
    ),
    Math2DToolId.ray: Math2DToolInfo(
      Math2DToolId.ray,
      '射线',
      Math2DToolGroup.lines,
      Icons.trending_flat,
      steps: [
        MathToolStepDefinition.point('选择射线起点'),
        MathToolStepDefinition.point('选择方向点'),
      ],
      wired: true,
    ),
    Math2DToolId.vector: Math2DToolInfo(
      Math2DToolId.vector,
      '向量',
      Math2DToolGroup.lines,
      Icons.north_east,
      steps: [
        MathToolStepDefinition.point('选择向量起点'),
        MathToolStepDefinition.point('选择向量终点'),
      ],
      wired: true,
    ),
    Math2DToolId.fixedLengthSegment: Math2DToolInfo(
      Math2DToolId.fixedLengthSegment,
      '定长线段',
      Math2DToolGroup.lines,
      Icons.straighten,
      steps: [
        MathToolStepDefinition.point('选择起点'),
        MathToolStepDefinition.point('选择方向点'),
      ],
      wired: true,
    ),
    Math2DToolId.equalVector: Math2DToolInfo(
      Math2DToolId.equalVector,
      '相等向量',
      Math2DToolGroup.lines,
      Icons.compare_arrows,
      steps: [
        MathToolStepDefinition.point('选择原向量起点'),
        MathToolStepDefinition.point('选择原向量终点'),
        MathToolStepDefinition.point('选择复制向量起点'),
      ],
      wired: true,
    ),
    Math2DToolId.polarDiameter: Math2DToolInfo(
      Math2DToolId.polarDiameter,
      '极线/径线',
      Math2DToolGroup.lines,
      Icons.swap_horiz,
      steps: [
        MathToolStepDefinition.point('选择点或方向直线'),
        MathToolStepDefinition.object('选择圆锥曲线'),
      ],
      wired: true,
    ),
    Math2DToolId.polyline: Math2DToolInfo(
      Math2DToolId.polyline,
      '折线',
      Math2DToolGroup.lines,
      Icons.polyline,
      steps: [
        MathToolStepDefinition.point('选择第一个顶点'),
        MathToolStepDefinition.point('继续选择顶点'),
      ],
      wired: true,
    ),
    Math2DToolId.polygon: Math2DToolInfo(
      Math2DToolId.polygon,
      '多边形',
      Math2DToolGroup.polygons,
      Icons.pentagon_outlined,
      steps: [
        MathToolStepDefinition.point('依次选择顶点'),
        MathToolStepDefinition.point('点击首点闭合'),
      ],
      wired: true,
    ),
    Math2DToolId.regularPolygon: Math2DToolInfo(
      Math2DToolId.regularPolygon,
      '正多边形',
      Math2DToolGroup.polygons,
      Icons.hexagon_outlined,
      steps: [
        MathToolStepDefinition.point('选择边的第一个端点'),
        MathToolStepDefinition.point('选择边的第二个端点'),
      ],
      wired: true,
    ),
    Math2DToolId.vectorPolygon: Math2DToolInfo(
      Math2DToolId.vectorPolygon,
      '向量多边形',
      Math2DToolGroup.polygons,
      Icons.change_history_outlined,
      steps: [
        MathToolStepDefinition.point('选择起始点'),
        MathToolStepDefinition.point('选择各边向量'),
      ],
      wired: true,
    ),
    Math2DToolId.rigidPolygon: Math2DToolInfo(
      Math2DToolId.rigidPolygon,
      '刚体多边形',
      Math2DToolGroup.polygons,
      Icons.crop_square,
      steps: [MathToolStepDefinition.point('依次选择顶点')],
      wired: true,
    ),
    Math2DToolId.circleCenterPoint: Math2DToolInfo(
      Math2DToolId.circleCenterPoint,
      '圆·圆心与一点',
      Math2DToolGroup.circles,
      Icons.circle_outlined,
      steps: [
        MathToolStepDefinition.point('选择圆心'),
        MathToolStepDefinition.point('选择圆周点'),
      ],
      wired: true,
    ),
    Math2DToolId.circleByRadius: Math2DToolInfo(
      Math2DToolId.circleByRadius,
      '圆·半径与圆心',
      Math2DToolGroup.circles,
      Icons.radio_button_unchecked,
      steps: [
        MathToolStepDefinition.point('选择半径起点'),
        MathToolStepDefinition.point('选择半径终点'),
        MathToolStepDefinition.point('选择圆心'),
      ],
      wired: true,
    ),
    Math2DToolId.semicircle: Math2DToolInfo(
      Math2DToolId.semicircle,
      '半圆',
      Math2DToolGroup.circles,
      Icons.circle,
      steps: [
        MathToolStepDefinition.point('选择第一个端点'),
        MathToolStepDefinition.point('选择第二个端点'),
      ],
      wired: true,
    ),
    Math2DToolId.circleCenterRadius: Math2DToolInfo(
      Math2DToolId.circleCenterRadius,
      '圆·圆心与半径',
      Math2DToolGroup.circles,
      Icons.adjust,
      steps: [
        MathToolStepDefinition.point('选择圆心'),
        MathToolStepDefinition.number('输入半径'),
      ],
      wired: true,
    ),
    Math2DToolId.circleThreePoints: Math2DToolInfo(
      Math2DToolId.circleThreePoints,
      '圆·过三点',
      Math2DToolGroup.circles,
      Icons.motion_photos_on_outlined,
      steps: [
        MathToolStepDefinition.point('选择第一个点'),
        MathToolStepDefinition.point('选择第二个点'),
        MathToolStepDefinition.point('选择第三个点'),
      ],
      wired: true,
    ),
    Math2DToolId.arc: Math2DToolInfo(
      Math2DToolId.arc,
      '圆弧',
      Math2DToolGroup.circles,
      Icons.turn_right,
      steps: [
        MathToolStepDefinition.point('选择圆心'),
        MathToolStepDefinition.point('选择起点'),
        MathToolStepDefinition.point('选择终点'),
      ],
      wired: true,
    ),
    Math2DToolId.circumcircleArc: Math2DToolInfo(
      Math2DToolId.circumcircleArc,
      '外接圆弧',
      Math2DToolGroup.circles,
      Icons.draw,
      steps: [
        MathToolStepDefinition.point('选择弧起点'),
        MathToolStepDefinition.point('选择弧上经过点'),
        MathToolStepDefinition.point('选择弧终点'),
      ],
      wired: true,
    ),
    Math2DToolId.circularSector: Math2DToolInfo(
      Math2DToolId.circularSector,
      '圆扇形',
      Math2DToolGroup.circles,
      Icons.pie_chart_outline,
      steps: [
        MathToolStepDefinition.point('选择圆心'),
        MathToolStepDefinition.point('选择起点'),
        MathToolStepDefinition.point('选择终点'),
      ],
      wired: true,
    ),
    Math2DToolId.circumcircleSector: Math2DToolInfo(
      Math2DToolId.circumcircleSector,
      '外接扇形',
      Math2DToolGroup.circles,
      Icons.pie_chart,
      steps: [
        MathToolStepDefinition.point('选择弧起点'),
        MathToolStepDefinition.point('选择弧上经过点'),
        MathToolStepDefinition.point('选择弧终点'),
      ],
      wired: true,
    ),
    Math2DToolId.ellipse: Math2DToolInfo(
      Math2DToolId.ellipse,
      '椭圆',
      Math2DToolGroup.conics,
      Icons.panorama_fish_eye,
      steps: [
        MathToolStepDefinition.point('选择第一个焦点'),
        MathToolStepDefinition.point('选择第二个焦点'),
        MathToolStepDefinition.point('选择椭圆上的点'),
      ],
      wired: true,
    ),
    Math2DToolId.conic: Math2DToolInfo(
      Math2DToolId.conic,
      '圆锥曲线',
      Math2DToolGroup.conics,
      Icons.functions,
      steps: [
        MathToolStepDefinition.point('选择第一个点'),
        MathToolStepDefinition.point('选择第二个点'),
        MathToolStepDefinition.point('选择第三个点'),
        MathToolStepDefinition.point('选择第四个点'),
        MathToolStepDefinition.point('选择第五个点'),
      ],
      wired: true,
    ),
    Math2DToolId.parabola: Math2DToolInfo(
      Math2DToolId.parabola,
      '抛物线',
      Math2DToolGroup.conics,
      Icons.show_chart,
      steps: [
        MathToolStepDefinition.point('选择焦点'),
        MathToolStepDefinition.object('选择准线'),
      ],
      wired: true,
    ),
    Math2DToolId.hyperbola: Math2DToolInfo(
      Math2DToolId.hyperbola,
      '双曲线',
      Math2DToolGroup.conics,
      Icons.multiline_chart,
      steps: [
        MathToolStepDefinition.point('选择第一个焦点'),
        MathToolStepDefinition.point('选择第二个焦点'),
        MathToolStepDefinition.number('输入焦距差'),
      ],
      wired: true,
    ),
    Math2DToolId.axialSymmetry: Math2DToolInfo(
      Math2DToolId.axialSymmetry,
      '轴对称',
      Math2DToolGroup.transforms,
      Icons.flip,
      steps: [
        MathToolStepDefinition.object('选择对象'),
        MathToolStepDefinition.object('选择对称轴'),
      ],
      wired: true,
    ),
    Math2DToolId.centralSymmetry: Math2DToolInfo(
      Math2DToolId.centralSymmetry,
      '中心对称',
      Math2DToolGroup.transforms,
      Icons.center_focus_strong,
      steps: [
        MathToolStepDefinition.object('选择对象'),
        MathToolStepDefinition.point('选择对称中心'),
      ],
      wired: true,
    ),
    Math2DToolId.translation: Math2DToolInfo(
      Math2DToolId.translation,
      '平移',
      Math2DToolGroup.transforms,
      Icons.open_with,
      steps: [
        MathToolStepDefinition.object('选择对象'),
        MathToolStepDefinition.object('选择平移向量'),
      ],
      wired: true,
    ),
    Math2DToolId.rotation: Math2DToolInfo(
      Math2DToolId.rotation,
      '旋转',
      Math2DToolGroup.transforms,
      Icons.rotate_right,
      steps: [
        MathToolStepDefinition.object('选择对象'),
        MathToolStepDefinition.point('选择旋转中心'),
        MathToolStepDefinition.angle('输入旋转角度'),
      ],
      wired: true,
    ),
    Math2DToolId.dilation: Math2DToolInfo(
      Math2DToolId.dilation,
      '位似',
      Math2DToolGroup.transforms,
      Icons.aspect_ratio,
      steps: [
        MathToolStepDefinition.object('选择对象'),
        MathToolStepDefinition.point('选择位似中心'),
        MathToolStepDefinition.number('输入位似比'),
      ],
      wired: true,
    ),
    Math2DToolId.inversion: Math2DToolInfo(
      Math2DToolId.inversion,
      '反演',
      Math2DToolGroup.transforms,
      Icons.sync_alt,
      steps: [
        MathToolStepDefinition.object('选择对象'),
        MathToolStepDefinition.point('选择反演中心'),
        MathToolStepDefinition.number('输入反演半径'),
      ],
      wired: true,
    ),
    Math2DToolId.pen: Math2DToolInfo(
      Math2DToolId.pen,
      '画笔',
      Math2DToolGroup.other,
      Icons.draw_outlined,
      wired: true,
      steps: [MathToolStepDefinition.point('拖动绘制')],
    ),
    Math2DToolId.freehandShape: Math2DToolInfo(
      Math2DToolId.freehandShape,
      '手绘图形',
      Math2DToolGroup.other,
      Icons.gesture,
      wired: true,
      steps: [MathToolStepDefinition.point('拖动绘制图形')],
    ),
    Math2DToolId.relation: Math2DToolInfo(
      Math2DToolId.relation,
      '关系判断',
      Math2DToolGroup.other,
      Icons.rule,
      wired: true,
      steps: [
        MathToolStepDefinition.object('选择第一个对象'),
        MathToolStepDefinition.object('选择第二个对象'),
      ],
    ),
    Math2DToolId.button: Math2DToolInfo(
      Math2DToolId.button,
      '按钮',
      Math2DToolGroup.other,
      Icons.smart_button,
      wired: true,
      steps: [MathToolStepDefinition.point('选择按钮位置')],
    ),
    Math2DToolId.checkbox: Math2DToolInfo(
      Math2DToolId.checkbox,
      '复选框',
      Math2DToolGroup.other,
      Icons.check_box_outlined,
      wired: true,
      steps: [MathToolStepDefinition.point('选择复选框位置')],
    ),
    Math2DToolId.inputField: Math2DToolInfo(
      Math2DToolId.inputField,
      '输入框',
      Math2DToolGroup.other,
      Icons.input,
      wired: true,
      steps: [MathToolStepDefinition.text('输入框标题')],
    ),
  };

  static final Set<Math2DToolId> constructionIds = all.keys.toSet();
  static const Set<Math2DToolId> wiredIds = {
    Math2DToolId.image,
    Math2DToolId.text,
    Math2DToolId.pen,
    Math2DToolId.freehandShape,
    Math2DToolId.relation,
    Math2DToolId.button,
    Math2DToolId.checkbox,
    Math2DToolId.inputField,
    Math2DToolId.move,
    Math2DToolId.point,
    Math2DToolId.selectObject,
    Math2DToolId.panView,
    Math2DToolId.deleteObject,
    Math2DToolId.toggleLabels,
    Math2DToolId.toggleObject,
    Math2DToolId.copyStyle,
    Math2DToolId.segment,
    Math2DToolId.line,
    Math2DToolId.ray,
    Math2DToolId.vector,
    Math2DToolId.polyline,
    Math2DToolId.polygon,
    Math2DToolId.regularPolygon,
    Math2DToolId.vectorPolygon,
    Math2DToolId.rigidPolygon,
    Math2DToolId.pointOnObject,
    Math2DToolId.attachDetachPoint,
    Math2DToolId.slider,
    Math2DToolId.complexPoint,
    Math2DToolId.list,
    Math2DToolId.midpoint,
    Math2DToolId.perpendicularLine,
    Math2DToolId.perpendicularBisector,
    Math2DToolId.parallelLine,
    Math2DToolId.angleBisector,
    Math2DToolId.fixedLengthSegment,
    Math2DToolId.equalVector,
    Math2DToolId.intersectionPoint,
    Math2DToolId.extremum,
    Math2DToolId.zero,
    Math2DToolId.bestFitLine,
    Math2DToolId.angle,
    Math2DToolId.distance,
    Math2DToolId.area,
    Math2DToolId.fixedAngle,
    Math2DToolId.slope,
    Math2DToolId.tangent,
    Math2DToolId.locus,
    Math2DToolId.polarDiameter,
    Math2DToolId.circleCenterPoint,
    Math2DToolId.circleByRadius,
    Math2DToolId.semicircle,
    Math2DToolId.circleCenterRadius,
    Math2DToolId.circleThreePoints,
    Math2DToolId.arc,
    Math2DToolId.circumcircleArc,
    Math2DToolId.circularSector,
    Math2DToolId.circumcircleSector,
    Math2DToolId.ellipse,
    Math2DToolId.conic,
    Math2DToolId.parabola,
    Math2DToolId.hyperbola,
    Math2DToolId.axialSymmetry,
    Math2DToolId.centralSymmetry,
    Math2DToolId.translation,
    Math2DToolId.rotation,
    Math2DToolId.dilation,
    Math2DToolId.inversion,
  };
  static List<Math2DToolInfo> forGroup(
    Math2DToolGroup group, {
    bool wiredOnly = true,
    String Function(String sourceText)? labelResolver,
    String query = '',
  }) {
    final normalizedQuery = query.trim().toLowerCase();
    return [
      for (final id in groupEntries[group] ?? const <Math2DToolId>[])
        if ((!wiredOnly || wiredIds.contains(id)) &&
            (normalizedQuery.isEmpty ||
                (labelResolver?.call(all[id]!.name) ?? all[id]!.name)
                    .toLowerCase()
                    .contains(normalizedQuery) ||
                (labelResolver?.call(group.label) ?? group.label)
                    .toLowerCase()
                    .contains(normalizedQuery)))
          all[id]!,
    ];
  }

  static List<Math2DToolInfo> search(
    String query, {
    bool wiredOnly = true,
    String Function(String sourceText)? labelResolver,
  }) {
    final normalizedQuery = query.trim().toLowerCase();
    if (normalizedQuery.isEmpty) return [];
    return [
      for (final info in all.values)
        if ((!wiredOnly || wiredIds.contains(info.id)) &&
            ((labelResolver?.call(info.name) ?? info.name)
                    .toLowerCase()
                    .contains(normalizedQuery) ||
                (labelResolver?.call(info.group.label) ?? info.group.label)
                    .toLowerCase()
                    .contains(normalizedQuery)))
          info,
    ];
  }

  static List<Math2DToolId> get visibleIds => [
    for (final id in constructionIds)
      if (wiredIds.contains(id)) id,
  ];
  static int get groupedEntryCount =>
      groupEntries.values.fold(0, (count, ids) => count + ids.length);
}
