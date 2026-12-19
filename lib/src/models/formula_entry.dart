import 'package:flutter/material.dart';

import 'math_expression.dart';
import 'math_3d_object.dart';

/// A palette of distinct colors for auto-assigning to formulas.
const List<Color> formulaPalette = [
  Color(0xFF2196F3), // Blue
  Color(0xFFF44336), // Red
  Color(0xFF4CAF50), // Green
  Color(0xFFFF9800), // Orange
  Color(0xFF9C27B0), // Purple
  Color(0xFF009688), // Teal
  Color(0xFFE91E63), // Pink
  Color(0xFF3F51B5), // Indigo
  Color(0xFF00BCD4), // Cyan
  Color(0xFFFF5722), // Deep Orange
];

/// A single formula entry with its parsed expression, color, and parameters.
class FormulaEntry {
  /// Stable identity for this row in saved documents.
  final String id;

  /// Raw user input (e.g. "x^2", "sin(x)").
  final String rawExpression;

  /// Parsed expression (null if invalid or empty).
  final MathExpression? parsed;

  /// Rendering color.
  final Color color;

  /// Whether this color was auto-assigned (vs. user-set).
  final bool autoColor;

  /// Whether this formula row is currently included when plotting.
  final bool visible;

  /// The previous 3D plot retained while this row is hidden.
  final Object3D? hiddenPlot3D;

  /// Optional lower/upper x-domain (or parametric t-domain) expressions, stored exactly as entered.
  final String? domainStartExpression;
  final String? domainEndExpression;
  final bool includeDomainStart;
  final bool includeDomainEnd;

  /// Current parameter values (only relevant if [parsed] has parameters).
  final Map<String, double> parameterValues;

  /// Optional numeric x or t interval resolved from the formula's endpoint inputs.
  final double? domainMin;
  final double? domainMax;
  final bool includeDomainMin;
  final bool includeDomainMax;
  final String domainMinExpression;
  final String domainMaxExpression;
  final String? identity;

  // Choose each t boundary independently. A blank legacy field owns the
  // default only when no numeric or newer expression bound replaces it.
  bool get usesLegacyTStart =>
      domainStartExpression?.trim().isNotEmpty == true ||
      (domainStartExpression != null &&
          domainMinExpression.trim().isEmpty &&
          domainMin == null);

  bool get usesLegacyTEnd =>
      domainEndExpression?.trim().isNotEmpty == true ||
      (domainEndExpression != null &&
          domainMaxExpression.trim().isEmpty &&
          domainMax == null);

  /// True for unresolved endpoints or an empty or reversed plotting interval.
  bool get hasInvalidDomain =>
      (parsed?.type == MathExpressionType.parametric &&
          (domainMin ?? 0) >= (domainMax ?? parsed!.defaultParameterEnd)) ||
      (domainMin != null && domainMax != null && domainMax! <= domainMin!) ||
      domainMin?.isFinite == false ||
      domainMax?.isFinite == false ||
      (domainMin == null &&
          (domainStartExpression?.trim().isNotEmpty == true ||
              domainMinExpression.trim().isNotEmpty)) ||
      (domainMax == null &&
          (domainEndExpression?.trim().isNotEmpty == true ||
              domainMaxExpression.trim().isNotEmpty));

  /// Refresh numeric endpoints after changing the expression's bindings.
  FormulaEntry resolveDomainBounds() {
    final lower = domainStartExpression?.trim().isNotEmpty == true
        ? domainStartExpression!
        : domainMinExpression;
    final upper = domainEndExpression?.trim().isNotEmpty == true
        ? domainEndExpression!
        : domainMaxExpression;
    if (lower.isEmpty && upper.isEmpty) return this;
    final bindings = {...?parsed?.parameterValues, ...parameterValues};
    final parametric = parsed?.type == MathExpressionType.parametric;
    final min = lower.isEmpty
        ? domainMin
        : MathExpression.resolveDomainBound(
            lower,
            bindings,
            parametric: parametric,
            polar: parsed?.polarRelation != null,
          );
    final max = upper.isEmpty
        ? domainMax
        : MathExpression.resolveDomainBound(
            upper,
            bindings,
            parametric: parametric,
            polar: parsed?.polarRelation != null,
          );
    return copyWith(
      domainMin: min,
      domainMax: max,
      clearDomainMin: min == null,
      clearDomainMax: max == null,
    );
  }

  const FormulaEntry({
    this.id = '',
    required this.rawExpression,
    this.parsed,
    this.color = Colors.blue,
    this.autoColor = true,
    this.visible = true,
    this.hiddenPlot3D,
    this.domainStartExpression,
    this.domainEndExpression,
    this.includeDomainStart = true,
    this.includeDomainEnd = true,
    this.parameterValues = const {},
    this.domainMin,
    this.domainMax,
    this.includeDomainMin = true,
    this.includeDomainMax = true,
    this.domainMinExpression = '',
    this.domainMaxExpression = '',
    this.identity,
  });

  /// Create a copy with optionally overridden fields.
  ///
  /// Replacing [rawExpression] without supplying a new [parsed] expression
  /// clears the old parse so the two values cannot silently get out of sync.
  /// Set [clearParsed] to clear the parse without changing the raw expression.
  FormulaEntry copyWith({
    String? id,
    String? rawExpression,
    MathExpression? parsed,
    bool clearParsed = false,
    Color? color,
    bool? autoColor,
    bool? visible,
    Object3D? hiddenPlot3D,
    bool clearHiddenPlot3D = false,
    String? domainStartExpression,
    bool clearDomainStartExpression = false,
    String? domainEndExpression,
    bool clearDomainEndExpression = false,
    bool? includeDomainStart,
    bool? includeDomainEnd,
    Map<String, double>? parameterValues,
    double? domainMin,
    double? domainMax,
    bool clearDomainMin = false,
    bool clearDomainMax = false,
    bool? includeDomainMin,
    bool? includeDomainMax,
    String? domainMinExpression,
    String? domainMaxExpression,
    String? identity,
  }) {
    return FormulaEntry(
      id: id ?? this.id,
      rawExpression: rawExpression ?? this.rawExpression,
      parsed: clearParsed
          ? null
          : parsed ??
                (rawExpression != null && rawExpression != this.rawExpression
                    ? null
                    : this.parsed),
      color: color ?? this.color,
      autoColor: autoColor ?? this.autoColor,
      visible: visible ?? this.visible,
      hiddenPlot3D: clearHiddenPlot3D
          ? null
          : hiddenPlot3D ?? this.hiddenPlot3D,
      domainStartExpression: clearDomainStartExpression
          ? null
          : domainStartExpression ?? this.domainStartExpression,
      domainEndExpression: clearDomainEndExpression
          ? null
          : domainEndExpression ?? this.domainEndExpression,
      includeDomainStart: includeDomainStart ?? this.includeDomainStart,
      includeDomainEnd: includeDomainEnd ?? this.includeDomainEnd,
      parameterValues: parameterValues ?? this.parameterValues,
      domainMin: clearDomainMin
          ? null
          : domainMin ??
                (((clearDomainStartExpression ||
                                domainStartExpression?.trim().isEmpty ==
                                    true) &&
                            this.domainStartExpression?.trim().isNotEmpty ==
                                true) ||
                        (domainMinExpression?.trim().isEmpty == true &&
                            this.domainMinExpression.trim().isNotEmpty)
                    ? null
                    : this.domainMin),
      domainMax: clearDomainMax
          ? null
          : domainMax ??
                (((clearDomainEndExpression ||
                                domainEndExpression?.trim().isEmpty == true) &&
                            this.domainEndExpression?.trim().isNotEmpty ==
                                true) ||
                        (domainMaxExpression?.trim().isEmpty == true &&
                            this.domainMaxExpression.trim().isNotEmpty)
                    ? null
                    : this.domainMax),
      includeDomainMin: includeDomainMin ?? this.includeDomainMin,
      includeDomainMax: includeDomainMax ?? this.includeDomainMax,
      domainMinExpression: domainMinExpression ?? this.domainMinExpression,
      domainMaxExpression: domainMaxExpression ?? this.domainMaxExpression,
      identity: identity ?? this.identity,
    );
  }

  bool get isValid =>
      rawExpression.isNotEmpty && parsed != null && parsed!.isValid;
}

/// Assign the first unused palette color until [cycleStarted], then advance
/// after [lastAutoColor].
Color nextFormulaColor(
  Set<Color> usedColors, {
  Color? lastAutoColor,
  bool cycleStarted = false,
}) {
  final lastIndex = lastAutoColor == null
      ? -1
      : formulaPalette.indexOf(lastAutoColor);
  if (cycleStarted && lastIndex >= 0) {
    return formulaPalette[(lastIndex + 1) % formulaPalette.length];
  }

  for (final c in formulaPalette) {
    if (!usedColors.contains(c)) return c;
  }
  return formulaPalette.first;
}
