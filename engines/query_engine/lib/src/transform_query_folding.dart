import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Folds the deliberately small, semantics-preserving structured subset into
/// a single-source query plan. Unsupported steps remain eligible for the
/// bounded local transformation path; this delegate never approximates them.
EngineResult<QueryPlan> foldTransformPlan(
  TransformPlan plan,
  Map<String, SchemaSnapshot> declaredInputSchemas,
  OperationContext context,
) => const _TransformQueryFolding().call(plan, declaredInputSchemas, context);

final class _TransformQueryFolding {
  const _TransformQueryFolding();

  EngineResult<QueryPlan> call(
    TransformPlan plan,
    Map<String, SchemaSnapshot> declaredInputSchemas,
    OperationContext context,
  ) {
    try {
      context.checkActive();
      if (plan.schemaVersion != 2 ||
          plan.steps.length > 64 ||
          plan.declaredInputs.length != 1 ||
          declaredInputSchemas.length != 1) {
        return _failure('folding.unsupportedPlan');
      }
      final sourceId = plan.declaredInputs.single;
      final schema = declaredInputSchemas[sourceId];
      if (schema == null ||
          schema.sourceId != sourceId ||
          context.sourceScope.length != 1 ||
          context.sourceScope.single != sourceId ||
          schema.schemaVersion != 2 ||
          schema.fingerprint.isEmpty ||
          schema.tables.length != 1 ||
          schema.nextCursor != null) {
        return _failure('folding.schemaUnavailable');
      }
      final table = schema.tables.single;
      final columns = table.columns;
      if (columns.isEmpty ||
          columns.length > 256 ||
          columns.map((column) => column.id).toSet().length != columns.length) {
        return _failure('folding.schemaUnavailable');
      }
      final columnsById = <String, SchemaColumn>{
        for (final column in columns) column.id: column,
      };

      var projection = columns.map((column) => column.id).toList();
      Map<String, Object?> relation = <String, Object?>{
        'op': 'scan',
        'tableId': table.id,
      };
      final parameters = <QueryParameter>[];
      final knownSteps = <String>{};
      var currentInputId = sourceId;
      var cumulativeProjectionWork = 0;
      for (final step in plan.steps) {
        context.checkActive();
        if (!step.isStructured || step.inputRefs.length != 1) {
          return _failure('folding.unsupportedSemantics');
        }
        final input = step.inputRefs.single;
        final inputIsCurrent =
            input.id == currentInputId &&
            (input.kind == TransformInputKind.source
                ? knownSteps.isEmpty
                : knownSteps.contains(input.id));
        if (!inputIsCurrent || knownSteps.contains(step.id)) {
          return _failure('folding.unsupportedSemantics');
        }

        if (step.operator == 'selectColumns') {
          if (step.structuredArgs.length != 1 ||
              step.structuredArgs['columnIds'] is! ListTransformArgument) {
            return _failure('folding.invalidArguments');
          }
          final rawColumns =
              (step.structuredArgs['columnIds']! as ListTransformArgument)
                  .values;
          if (rawColumns.isEmpty ||
              rawColumns.length > 256 ||
              rawColumns.any(
                (value) =>
                    value is! ScalarTransformArgument ||
                    value.value is! TextValue,
              )) {
            return _failure('folding.invalidArguments');
          }
          final selected = rawColumns
              .cast<ScalarTransformArgument>()
              .map((value) => (value.value as TextValue).value)
              .toList();
          final currentProjection = projection;
          cumulativeProjectionWork += selected.length;
          if (selected.toSet().length != selected.length ||
              selected.any((id) => !projection.contains(id)) ||
              cumulativeProjectionWork > 1000) {
            return _failure('folding.invalidProjection');
          }
          projection = selected;
          if (selected.length != currentProjection.length ||
              !selected.indexed.every(
                (entry) => entry.$2 == currentProjection[entry.$1],
              )) {
            relation = <String, Object?>{
              'op': 'project',
              'input': relation,
              'columns': List<String>.unmodifiable(selected),
            };
          }
        } else if (step.operator == 'filterRows') {
          if (step.structuredArgs.length != 1 ||
              step.structuredArgs['predicate'] is! RecordTransformArgument) {
            return _failure('folding.invalidArguments');
          }
          final predicate =
              step.structuredArgs['predicate']! as RecordTransformArgument;
          final folded = _integerPredicate(
            predicate,
            availableColumnTypes: <String, String>{
              for (final id in projection) id: columnsById[id]!.logicalType,
            },
            parameters: parameters,
          );
          if (folded == null) return _failure('folding.unsupportedSemantics');
          relation = <String, Object?>{
            'op': 'filter',
            'input': relation,
            'predicate': folded,
          };
        } else {
          return _failure('folding.unsupportedSemantics');
        }
        knownSteps.add(step.id);
        currentInputId = step.id;
      }

      final principalId = context.principalId;
      if (principalId == null ||
          principalId.isEmpty ||
          context.modelRevision == null ||
          context.modelRevision! < 0) {
        return _failure('folding.securityContextRequired');
      }
      final requestedRows = context.budget?.maxRows ?? 1000;
      if (requestedRows < 1 || requestedRows > 1000) {
        return _failure('folding.invalidBudget');
      }
      context.checkActive();
      return EngineResult<QueryPlan>.success(
        QueryPlan(
          sourceScopes: <String>[sourceId],
          ast: RelationalQueryAst(schemaVersion: 2, fields: relation),
          parameterValues: parameters,
          projection: projection,
          filters: const <QueryPredicate>[],
          aggregates: const <QueryAggregate>[],
          order: const <QuerySort>[],
          limit: requestedRows,
          securityScope: SecurityScope(
            principalId: principalId,
            roleId: context.roleId,
          ),
          revision: context.modelRevision!,
        ),
      );
    } on OperationDeadlineExceeded {
      return _failure('folding.deadlineExceeded');
    } on OperationCancelled {
      return _failure('folding.cancelled');
    } on ArgumentError {
      return _failure('folding.invalidPlan');
    }
  }

  Map<String, Object?>? _integerPredicate(
    RecordTransformArgument predicate, {
    required Map<String, String> availableColumnTypes,
    required List<QueryParameter> parameters,
  }) {
    final fields = predicate.fields;
    final opValue = fields['op'];
    final columnValue = fields['columnId'];
    if (opValue is! ScalarTransformArgument ||
        opValue.value is! TextValue ||
        columnValue is! ScalarTransformArgument ||
        columnValue.value is! TextValue) {
      return null;
    }
    final op = (opValue.value as TextValue).value;
    final columnId = (columnValue.value as TextValue).value;
    final logicalType = availableColumnTypes[columnId];
    if (logicalType == null) return null;
    if ((op == 'isNull' || op == 'isNotNull') && fields.length == 2) {
      return <String, Object?>{'op': op, 'columnId': columnId};
    }
    if (!const {'eq', 'ne', 'lt', 'lte', 'gt', 'gte'}.contains(op) ||
        fields.length != 3 ||
        logicalType != 'integer') {
      return null;
    }
    final rawValue = fields['value'];
    if (rawValue is! ScalarTransformArgument ||
        rawValue.value is! IntegerValue) {
      return null;
    }
    final name = 'fold.${parameters.length}';
    parameters.add(QueryParameter(name: name, value: rawValue.value));
    return <String, Object?>{'op': op, 'columnId': columnId, 'parameter': name};
  }

  EngineResult<QueryPlan> _failure(String code) =>
      EngineResult<QueryPlan>.failure(
        EngineFailure(
          code: code,
          message: 'Transformation cannot be folded safely.',
        ),
      );
}
