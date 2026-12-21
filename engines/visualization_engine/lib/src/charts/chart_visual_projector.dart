import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'chart_data_preparer.dart';
import 'chart_spec.dart';
import 'prepared_chart.dart';

/// Exact decoder and pure projection for the W02 R2 persisted chart grammar.
/// It does not establish result authority; callers must resolve a current,
/// clean result through the injected D03 authority before calling [prepare].
abstract final class ChartVisualProjector {
  static const _styleKeys = <String>{
    'chartSpecVersion',
    'series',
    'primaryRange',
    'secondaryRange',
    'gaugeMinimum',
    'gaugeMaximum',
    'gaugeTarget',
    'pointBudget',
  };

  /// Decode the exact frozen persisted grammar. Unknown keys, types, roles,
  /// versions, or kind-specific fields fail closed with a typed exception.
  static DecodedChartVisualSpec decode(VisualSpec visual) {
    if (visual.revision < 1) {
      throw const ChartVisualSpecException(
        'invalidVisualRevision',
        'A chart visual revision must be positive.',
      );
    }
    if (visual.format.schemaVersion != 1 ||
        visual.style.schemaVersion != 1 ||
        visual.interaction.schemaVersion != 1) {
      throw const ChartVisualSpecException(
        'unsupportedVisualSchema',
        'Chart format, style, and interaction payloads require version 1.',
      );
    }
    final kind = _parseEnum<ChartKind>(visual.type, ChartKind.values);
    if (!_sameKeys(visual.style.fields, _styleKeys)) {
      throw const ChartVisualSpecException(
        'invalidChartStyleKeys',
        'Chart style fields do not match the exact version 1 grammar.',
      );
    }
    if (visual.style.fields['chartSpecVersion'] != 1) {
      throw const ChartVisualSpecException(
        'unsupportedChartSpecVersion',
        'Only chartSpecVersion 1 is supported.',
      );
    }

    final seriesRaw = visual.style.fields['series'];
    if (seriesRaw is! List<Object?> ||
        seriesRaw.isEmpty ||
        seriesRaw.length > 8) {
      throw const ChartVisualSpecException(
        'invalidChartSeries',
        'Chart series must contain one to eight ordered entries.',
      );
    }
    final series = <_DecodedSeries>[];
    final seriesIds = <String>{};
    for (final raw in seriesRaw) {
      if (raw is! Map<String, Object?> ||
          !_sameKeys(raw, const <String>{
            'id',
            'label',
            'renderKind',
            'axis',
          })) {
        throw const ChartVisualSpecException(
          'invalidChartSeries',
          'A chart series does not match the exact version 1 shape.',
        );
      }
      final id = raw['id'];
      final label = raw['label'];
      final renderKind = raw['renderKind'];
      final axis = raw['axis'];
      if (id is! String ||
          !_seriesId.hasMatch(id) ||
          !seriesIds.add(id) ||
          label is! String ||
          label.isEmpty ||
          label.length > 256) {
        throw const ChartVisualSpecException(
          'invalidChartSeries',
          'Chart series identifiers and labels must be unique and bounded.',
        );
      }
      final decodedAxis = _parseEnum<ChartAxis>(axis, ChartAxis.values);
      final decodedKind = renderKind == null
          ? null
          : _parseEnum<ChartSeriesKind>(renderKind, ChartSeriesKind.values);
      if (kind == ChartKind.combo) {
        if (decodedKind == null || decodedKind == ChartSeriesKind.bar) {
          throw const ChartVisualSpecException(
            'invalidComboSeriesKind',
            'Combo series must be column, line, or area.',
          );
        }
        if (decodedAxis == ChartAxis.secondary &&
            decodedKind == ChartSeriesKind.area) {
          throw const ChartVisualSpecException(
            'invalidComboAxis',
            'Secondary combo areas are unsupported.',
          );
        }
      } else if (decodedKind != null || decodedAxis != ChartAxis.primary) {
        throw const ChartVisualSpecException(
          'invalidChartSeriesKind',
          'Per-series kinds and secondary axes are valid only for combo.',
        );
      }
      series.add(
        _DecodedSeries(
          id: id,
          label: label,
          renderKind: decodedKind,
          axis: decodedAxis,
        ),
      );
    }
    if ((kind == ChartKind.pie ||
            kind == ChartKind.donut ||
            kind == ChartKind.gauge) &&
        series.length != 1) {
      throw const ChartVisualSpecException(
        'invalidChartSeriesCount',
        'Pie, donut, and gauge charts require exactly one series.',
      );
    }
    if (kind == ChartKind.combo && series.length < 2) {
      throw const ChartVisualSpecException(
        'invalidChartSeriesCount',
        'Combo charts require two to eight series.',
      );
    }

    final bindingByRole = <String, String>{};
    for (final binding in visual.bindings) {
      if (binding.role.isEmpty ||
          binding.role.length > 136 ||
          binding.columnId.isEmpty ||
          binding.columnId.length > 256 ||
          bindingByRole.containsKey(binding.role)) {
        throw const ChartVisualSpecException(
          'invalidChartBindings',
          'Chart binding roles must be unique and bounded.',
        );
      }
      bindingByRole[binding.role] = binding.columnId;
    }
    final expectedRoles = <String>{
      for (final entry in series) 'value:${entry.id}',
      if (kind != ChartKind.gauge) 'category',
    };
    if (bindingByRole.length != expectedRoles.length ||
        !bindingByRole.keys.toSet().containsAll(expectedRoles) ||
        !expectedRoles.containsAll(bindingByRole.keys)) {
      throw const ChartVisualSpecException(
        'invalidChartBindings',
        'Chart bindings must exactly match the declared series and category.',
      );
    }

    final primaryRange = _parseRange(visual.style.fields['primaryRange']);
    final secondaryRange = _parseRange(visual.style.fields['secondaryRange']);
    final gaugeMinimum = _parseOptionalFiniteNumber(
      visual.style.fields['gaugeMinimum'],
      'gaugeMinimum',
    );
    final gaugeMaximum = _parseOptionalFiniteNumber(
      visual.style.fields['gaugeMaximum'],
      'gaugeMaximum',
    );
    final gaugeTarget = _parseOptionalFiniteNumber(
      visual.style.fields['gaugeTarget'],
      'gaugeTarget',
    );
    final pointBudget = visual.style.fields['pointBudget'];
    if (pointBudget is! int || pointBudget < 2 || pointBudget > 2000) {
      throw const ChartVisualSpecException(
        'invalidChartPointBudget',
        'Chart pointBudget must be an integer from 2 to 2000.',
      );
    }

    final cartesian =
        kind == ChartKind.column ||
        kind == ChartKind.bar ||
        kind == ChartKind.line ||
        kind == ChartKind.area ||
        kind == ChartKind.combo;
    final hasSecondary = series.any(
      (entry) => entry.axis == ChartAxis.secondary,
    );
    if (!cartesian && (primaryRange != null || secondaryRange != null)) {
      throw const ChartVisualSpecException(
        'invalidChartRange',
        'Axis ranges are valid only for Cartesian charts.',
      );
    }
    if ((kind != ChartKind.combo && secondaryRange != null) ||
        (kind == ChartKind.combo && hasSecondary != (secondaryRange != null))) {
      throw const ChartVisualSpecException(
        'invalidChartRange',
        'A secondary range is valid exactly when a combo has secondary series.',
      );
    }
    if (kind == ChartKind.gauge) {
      if (gaugeMinimum == null ||
          gaugeMaximum == null ||
          gaugeMinimum >= gaugeMaximum ||
          gaugeTarget != null &&
              (gaugeTarget < gaugeMinimum || gaugeTarget > gaugeMaximum)) {
        throw const ChartVisualSpecException(
          'invalidGaugeRange',
          'Gauge bounds must be finite and increasing with an in-range target.',
        );
      }
    } else if (gaugeMinimum != null ||
        gaugeMaximum != null ||
        gaugeTarget != null) {
      throw const ChartVisualSpecException(
        'invalidGaugeRange',
        'Gauge bounds are valid only for gauge charts.',
      );
    }

    if (!_sameKeys(visual.interaction.fields, const <String>{
      'selectionEnabled',
    })) {
      throw const ChartVisualSpecException(
        'invalidChartInteraction',
        'Chart interaction fields do not match the exact version 1 grammar.',
      );
    }
    final selectionEnabled = visual.interaction.fields['selectionEnabled'];
    if (selectionEnabled is! bool ||
        kind == ChartKind.gauge && selectionEnabled) {
      throw const ChartVisualSpecException(
        'invalidChartInteraction',
        'Chart selection must be boolean and gauges cannot select categories.',
      );
    }

    final chartSpec = ChartSpec(
      kind: kind,
      categoryColumnId: kind == ChartKind.gauge
          ? null
          : bindingByRole['category'],
      series: <ChartSeriesSpec>[
        for (final entry in series)
          ChartSeriesSpec(
            id: entry.id,
            label: entry.label,
            valueColumnId: bindingByRole['value:${entry.id}']!,
            kind: entry.renderKind,
            axis: entry.axis,
          ),
      ],
      primaryRange: primaryRange,
      secondaryRange: secondaryRange,
      gaugeMinimum: gaugeMinimum,
      gaugeMaximum: gaugeMaximum,
      gaugeTarget: gaugeTarget,
      pointBudget: pointBudget,
    );
    return DecodedChartVisualSpec(
      chartSpec: chartSpec,
      selectionEnabled: selectionEnabled,
    );
  }

  /// Prepare the renderer DTO and retain the exact typed category binding for
  /// trusted W3 selection registration. No FilterIntent or authority is minted.
  static ChartVisualProjection prepare(VisualSpec visual, QueryBatch batch) {
    final decoded = decode(visual);
    final prepared = const ChartDataPreparer().prepare(
      batch,
      decoded.chartSpec,
    );
    final selections = <ChartPointSelection>[];
    final categoryColumnId = decoded.chartSpec.categoryColumnId;
    if (decoded.selectionEnabled && categoryColumnId != null) {
      for (final entry in prepared.series) {
        for (var index = 0; index < entry.points.length; index++) {
          final point = entry.points[index];
          if (point.categoryValue is NullValue) continue;
          selections.add(
            ChartPointSelection(
              elementKey: jsonEncode(<Object?>['chart', entry.spec.id, index]),
              seriesId: entry.spec.id,
              pointIndex: index,
              categoryColumnId: categoryColumnId,
              value: point.categoryValue,
            ),
          );
        }
      }
    }
    return ChartVisualProjection(
      chart: prepared,
      selectionEnabled: decoded.selectionEnabled,
      selections: selections,
    );
  }

  /// Adapter signature for AuthorizedVisualizationAdapter's W2 registration.
  static EngineResult<VisualData> project(VisualSpec visual, QueryBatch batch) {
    try {
      return EngineResult<VisualData>.success(
        prepare(visual, batch).toVisualData(),
      );
    } on ChartVisualSpecException catch (error) {
      return EngineResult<VisualData>.failure(
        EngineFailure(code: error.code, message: error.message),
      );
    } on ChartDataException catch (error) {
      return EngineResult<VisualData>.failure(
        EngineFailure(code: error.code.name, message: error.message),
      );
    } on ArgumentError {
      return const EngineResult<VisualData>.failure(
        EngineFailure(
          code: 'invalidChartSpec',
          message: 'The chart specification is invalid.',
        ),
      );
    }
  }
}

final class DecodedChartVisualSpec {
  const DecodedChartVisualSpec({
    required this.chartSpec,
    required this.selectionEnabled,
  });

  final ChartSpec chartSpec;
  final bool selectionEnabled;
}

final class ChartVisualProjection {
  ChartVisualProjection({
    required this.chart,
    required this.selectionEnabled,
    required List<ChartPointSelection> selections,
  }) : selections = List<ChartPointSelection>.unmodifiable(selections);

  final PreparedChart chart;
  final bool selectionEnabled;
  final List<ChartPointSelection> selections;

  VisualData toVisualData() => chart.toVisualData();
}

final class ChartPointSelection {
  const ChartPointSelection({
    required this.elementKey,
    required this.seriesId,
    required this.pointIndex,
    required this.categoryColumnId,
    required this.value,
  });

  /// Canonical JSON locator: ["chart", seriesId, zeroBasedPointIndex].
  final String elementKey;
  final String seriesId;
  final int pointIndex;
  final String categoryColumnId;
  final TypedValue value;
}

final class ChartVisualSpecException implements Exception {
  const ChartVisualSpecException(this.code, this.message);

  final String code;
  final String message;
}

final class _DecodedSeries {
  const _DecodedSeries({
    required this.id,
    required this.label,
    required this.renderKind,
    required this.axis,
  });

  final String id;
  final String label;
  final ChartSeriesKind? renderKind;
  final ChartAxis axis;
}

final _seriesId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

bool _sameKeys(Map<String, Object?> value, Set<String> expected) =>
    value.length == expected.length && value.keys.toSet().containsAll(expected);

T _parseEnum<T extends Enum>(Object? value, List<T> values) {
  if (value is! String) {
    throw const ChartVisualSpecException(
      'invalidChartEnum',
      'A chart type, kind, or axis is not a valid string.',
    );
  }
  for (final candidate in values) {
    if (candidate.name == value) return candidate;
  }
  throw ChartVisualSpecException(
    'invalidChartEnum',
    'Unsupported chart enum value.',
  );
}

ChartAxisRange? _parseRange(Object? value) {
  if (value == null) return null;
  if (value is! Map<String, Object?> ||
      !_sameKeys(value, const <String>{'minimum', 'maximum'})) {
    throw const ChartVisualSpecException(
      'invalidChartRange',
      'A chart range must contain exactly minimum and maximum.',
    );
  }
  return ChartAxisRange(
    minimum: _parseOptionalFiniteNumber(value['minimum'], 'minimum'),
    maximum: _parseOptionalFiniteNumber(value['maximum'], 'maximum'),
  );
}

double? _parseOptionalFiniteNumber(Object? value, String name) {
  if (value == null) return null;
  if (value is! num || !value.isFinite) {
    throw ChartVisualSpecException(
      'invalidChartNumber',
      '$name must be a finite number or null.',
    );
  }
  return value.toDouble();
}
