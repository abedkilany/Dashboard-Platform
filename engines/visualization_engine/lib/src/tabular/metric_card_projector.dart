import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../format/format_configuration.dart';
import '../format/format_exception.dart';

/// Projects a scalar result into a numeric or KPI card. Aggregation remains
/// owned by the query and KPI engines.
abstract final class MetricCardProjector {
  static EngineResult<VisualData> project(VisualSpec spec, QueryBatch batch) {
    const invalid = EngineResult<VisualData>.failure(
      EngineFailure(
        code: 'invalidMetricCard',
        message: 'A metric card requires one authorized numeric result.',
      ),
    );
    final kpi = spec.type == 'kpi';
    if ((!kpi && spec.type != 'card') ||
        batch.rows.length > 1 ||
        batch.rows.any((row) => row.length != batch.columns.length)) {
      return invalid;
    }
    final columns = {
      for (final (index, column) in batch.columns.indexed) column.id: index,
    };
    final bindings = <String, int>{};
    for (final binding in spec.bindings) {
      final column = columns[binding.columnId];
      if (column == null ||
          bindings.containsKey(binding.role) ||
          (binding.role != 'value' &&
              (!kpi ||
                  !const {'comparison', 'status'}.contains(binding.role)))) {
        return invalid;
      }
      bindings[binding.role] = column;
    }
    if (!bindings.containsKey('value')) return invalid;

    final row = batch.rows.firstOrNull;
    TypedValue? mapped(String role) {
      final index = bindings[role];
      return index == null || row == null ? null : row[index];
    }

    final value = mapped('value');
    final comparison = mapped('comparison');
    final status = mapped('status');
    if (!_numeric(value) ||
        !_numeric(comparison) ||
        (status != null &&
            status is! NullValue &&
            (status is! TextValue || status.value.length > 128))) {
      return invalid;
    }
    try {
      FormatConfiguration.fromSpec(spec.format);
    } on FormatSpecException {
      return invalid;
    }
    final partial = batch.partial || batch.continuation != null;
    final missing = value == null || value is NullValue;
    return EngineResult.success(
      VisualData(
        schemaVersion: 1,
        fields: {
          'chartSchema': 1,
          'kind': spec.type,
          'state': partial ? 'partial' : (missing ? 'empty' : 'ready'),
          'title':
              _label(spec.style.fields['title']) ?? (kpi ? 'KPI' : 'Value'),
          if (value != null) 'value': value,
          if (comparison != null) 'comparison': comparison,
          if (status is TextValue) 'status': status.value,
          if (!kpi) 'unit': _label(spec.style.fields['unit']),
          'format': spec.format.fields,
        },
      ),
    );
  }

  static bool _numeric(TypedValue? input) =>
      input == null ||
      input is NullValue ||
      input is IntegerValue ||
      input is DecimalValue;

  static String? _label(Object? input) =>
      input is String && input.isNotEmpty && input.length <= 128 ? input : null;
}
