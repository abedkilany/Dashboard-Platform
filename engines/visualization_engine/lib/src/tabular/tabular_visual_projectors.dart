import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'matrix_aggregation.dart';
import 'matrix_projection.dart';
import 'matrix_projection_exception.dart';
import 'table_projection.dart';

typedef TabularVisualProjector = EngineResult<VisualData> Function(
  VisualSpec spec,
  QueryBatch batch,
);

/// Converts authorized renderer specs and their shaped batches into tabular
/// renderer DTOs. Query authorization and lease freshness remain the adapter's
/// responsibility.
abstract final class TabularVisualProjectors {
  /// Default map for injection into the trusted registered-visual adapter.
  /// The adapter still owns result resolution and pre-publication revalidation.
  static Map<String, TabularVisualProjector> get defaultProjectors =>
      Map<String, TabularVisualProjector>.unmodifiable(
        <String, TabularVisualProjector>{'table': table, 'matrix': matrix},
      );

  static EngineResult<VisualData> table(VisualSpec spec, QueryBatch batch) {
    if (spec.type != 'table') {
      return _failure('invalid_visual_type', 'Expected a table visual.');
    }
    final columnIds = spec.bindings.map((binding) => binding.columnId).toSet();
    if (columnIds.length != spec.bindings.length || columnIds.isEmpty) {
      return _failure(
        'invalid_table_bindings',
        'Table bindings must be nonempty and unique.',
      );
    }
    try {
      return EngineResult<VisualData>.success(
        TableProjection.fromBatch(
          batch: batch,
          authorizedBindingColumnIds: columnIds,
        ).toVisualData(),
      );
    } on TableProjectionException catch (error) {
      return _failure('invalid_table_projection', error.message);
    }
  }

  static EngineResult<VisualData> matrix(VisualSpec spec, QueryBatch batch) {
    if (spec.type != 'matrix') {
      return _failure('invalid_visual_type', 'Expected a matrix visual.');
    }
    final roles = <String, ColumnId>{};
    for (final binding in spec.bindings) {
      if (!const <String>{
        'row',
        'column',
        'value',
        'currency_code',
      }.contains(binding.role)) {
        return _failure(
          'invalid_matrix_bindings',
          'Matrix binding role is not declared.',
        );
      }
      if (roles.containsKey(binding.role)) {
        return _failure(
          'invalid_matrix_bindings',
          'Matrix binding roles must be unique.',
        );
      }
      roles[binding.role] = binding.columnId;
    }
    final row = roles['row'];
    final column = roles['column'];
    final value = roles['value'];
    final aggregationName = spec.style.fields['aggregation'];
    final aggregation = aggregationName is String
        ? _aggregation(aggregationName)
        : null;
    if (row == null || column == null || value == null) {
      return _failure(
        'invalid_matrix_bindings',
        'Matrix requires row, column and value bindings.',
      );
    }
    if (aggregation == null) {
      return _failure(
        'invalid_matrix_aggregation',
        'Matrix aggregation must be sum, count, minimum or maximum.',
      );
    }
    try {
      return EngineResult<VisualData>.success(
        MatrixProjection.fromBatch(
          batch: batch,
          rowColumnId: row,
          columnColumnId: column,
          valueColumnId: value,
          currencyCodeColumnId: roles['currency_code'],
          authorizedBindingColumnIds: roles.values.toSet(),
          aggregation: aggregation,
          valueFormat: spec.format,
        ).toVisualData(),
      );
    } on MatrixProjectionException catch (error) {
      return _failure('invalid_matrix_projection', error.message);
    }
  }

  static MatrixAggregation? _aggregation(String value) {
    for (final aggregation in MatrixAggregation.values) {
      if (aggregation.name == value) return aggregation;
    }
    return null;
  }

  static EngineResult<VisualData> _failure(String code, String message) =>
      EngineResult<VisualData>.failure(
        EngineFailure(code: code, message: message),
      );
}
