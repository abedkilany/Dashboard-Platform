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
      if (plan.schemaVersion != 2 || plan.steps.length > 64 ||
          plan.declaredInputs.length != 1 || declaredInputSchemas.length != 1) {
        return _failure('folding.unsupportedPlan');
      }
      final sourceId = plan.declaredInputs.single;
      final schema = declaredInputSchemas[sourceId];
      if (schema == null || schema.sourceId != sourceId ||
          context.sourceScope.length != 1 || context.sourceScope.single != sourceId ||
          schema.schemaVersion != 2 || schema.fingerprint.isEmpty ||
          schema.tables.length != 1 || schema.nextCursor != null) {
        return _failure('folding.schemaUnavailable');
      }
      final table = schema.tables.single;
      final columns = table.columns;
      if (columns.isEmpty || columns.length > 256 ||
          columns.map((column) => column.id).toSet().length != columns.length) {
        return _failure('folding.schemaUnavailable');
      }

      var projection = columns.map((column) => column.id).toList();
      Map<String, Object?> ast = <String, Object?>{
        'op': 'scan',
        'tableId': table.id,
      };
      final knownSteps = <String>{};
      var currentInputId = sourceId;
      var cumulativeProjectionWork = 0;
      for (final step in plan.steps) {
        context.checkActive();
        if (!step.isStructured || step.inputRefs.length != 1) {
          return _failure('folding.unsupportedSemantics');
        }
        final input = step.inputRefs.single;
        final inputIsCurrent = input.id == currentInputId &&
            (input.kind == TransformInputKind.source
                ? knownSteps.isEmpty
                : knownSteps.contains(input.id));
        if (!inputIsCurrent || knownSteps.contains(step.id)) {
          return _failure('folding.unsupportedSemantics');
        }

        if (step.operator != 'selectColumns' ||
            step.structuredArgs.length != 1 ||
            step.structuredArgs['columnIds'] is! ListTransformArgument) {
          return _failure('folding.unsupportedSemantics');
        }
        final rawColumns = (step.structuredArgs['columnIds']!
                as ListTransformArgument).values;
        if (rawColumns.isEmpty || rawColumns.length > 256 ||
            rawColumns.any((value) => value is! ScalarTransformArgument ||
                value.value is! TextValue)) {
          return _failure('folding.invalidArguments');
        }
        final selected = rawColumns.cast<ScalarTransformArgument>()
            .map((value) => (value.value as TextValue).value).toList();
        cumulativeProjectionWork += selected.length;
        if (selected.toSet().length != selected.length ||
            selected.any((id) => !projection.contains(id)) ||
            cumulativeProjectionWork > 1000) {
          return _failure('folding.invalidProjection');
        }
        projection = selected;
        ast = <String, Object?>{
          'op': 'project',
          'input': ast,
          'columns': selected,
        };
        knownSteps.add(step.id);
        currentInputId = step.id;
      }

      final principalId = context.principalId;
      if (principalId == null || principalId.isEmpty ||
          context.modelRevision == null || context.modelRevision! < 0) {
        return _failure('folding.securityContextRequired');
      }
      final requestedRows = context.budget?.maxRows ?? 1000;
      if (requestedRows < 1 || requestedRows > 1000) {
        return _failure('folding.invalidBudget');
      }
      final querySchema = QuerySchemaSnapshot(
        sourceId: sourceId,
        revision: schema.revision,
        modelRevision: context.modelRevision!,
        fingerprint: schema.fingerprint,
        tables: <String, String>{table.id: table.physicalName},
        columnTypes: <String, String>{
          for (final column in columns) column.id: column.logicalType,
        },
        columnTables: <String, String>{
          for (final column in columns) column.id: table.id,
        },
        physicalTables: <String, String>{table.id: table.physicalName},
        physicalColumns: <String, String>{
          for (final column in columns) column.id: column.physicalName,
        },
      );
      context.checkActive();
      return EngineResult<QueryPlan>.success(QueryPlan(
        sourceScopes: <String>[sourceId],
        ast: RelationalQueryAst(schemaVersion: 2, fields: ast),
        parameterValues: const <QueryParameter>[],
        projection: projection,
        filters: const <QueryPredicate>[],
        aggregates: const <QueryAggregate>[],
        order: const <QuerySort>[],
        limit: requestedRows,
        securityScope: SecurityScope(
          principalId: principalId,
          roleId: context.roleId,
        ),
        revision: querySchema.modelRevision,
      ));
    } on OperationDeadlineExceeded {
      return _failure('folding.deadlineExceeded');
    } on OperationCancelled {
      return _failure('folding.cancelled');
    } on ArgumentError {
      return _failure('folding.invalidPlan');
    }
  }

  EngineResult<QueryPlan> _failure(String code) => EngineResult<QueryPlan>.failure(
    EngineFailure(code: code, message: 'Transformation cannot be folded safely.'),
  );
}
