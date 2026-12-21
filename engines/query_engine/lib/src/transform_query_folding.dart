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
          declaredInputSchemas.length != 1 ||
          context.sourceScope.length != 1) {
        return _failure('folding.unsupportedPlan');
      }
      final declaredInputId = plan.declaredInputs.single;
      final sourceId = context.sourceScope.single;
      final schema =
          declaredInputSchemas[declaredInputId] ??
          declaredInputSchemas[sourceId];
      if (schema == null ||
          schema.sourceId != sourceId ||
          schema.schemaVersion != 2 ||
          schema.fingerprint.isEmpty ||
          schema.tables.length != 1 ||
          schema.nextCursor != null) {
        return _failure('folding.schemaUnavailable');
      }
      final table = schema.tables.single;
      if (declaredInputId != sourceId && declaredInputId != table.id) {
        return _failure('folding.schemaUnavailable');
      }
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
      var currentInputId = declaredInputId;
      var cumulativeProjectionWork = 0;
      _FoldedGlobalAggregate? foldedAggregate;
      for (final step in plan.steps) {
        context.checkActive();
        if (!step.isStructured || step.inputRefs.length != 1) {
          return _failure('folding.unsupportedSemantics');
        }
        final input = step.inputRefs.single;
        final inputIsCurrent =
            input.id == currentInputId &&
            (input.kind == TransformInputKind.source
                ? knownSteps.isEmpty && input.id == declaredInputId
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
          if (foldedAggregate != null) {
            return _failure('folding.unsupportedSemantics');
          }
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
        } else if (step.operator == 'group') {
          if (foldedAggregate != null) {
            return _failure('folding.unsupportedSemantics');
          }
          final folded = _globalAggregate(
            step,
            availableColumnTypes: <String, String>{
              for (final id in projection) id: columnsById[id]!.logicalType,
            },
            maxRows: context.budget?.maxRows ?? 1000,
          );
          if (folded == null) {
            return _failure(_aggregateFallbackCode(step, context));
          }
          relation = <String, Object?>{
            'op': 'aggregate',
            'input': relation,
            'groups': folded.groupIds,
            'measures': folded.measures,
            if (folded.maxGroups != null) 'maxGroups': folded.maxGroups,
          };
          projection = <String>[...folded.groupIds, ...folded.outputIds];
          foldedAggregate = folded;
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
      final rowBudget = context.budget?.maxRows ?? 1000;
      if (rowBudget < 1 || rowBudget > 1000) {
        return _failure('folding.invalidBudget');
      }
      final requestedRows = foldedAggregate?.sentinelLimit ?? rowBudget;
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

  _FoldedGlobalAggregate? _globalAggregate(
    TransformStep step, {
    required Map<String, String> availableColumnTypes,
    required int maxRows,
  }) {
    final args = step.structuredArgs;
    if (args.length != 3 ||
        args['keyColumnIds'] is! ListTransformArgument ||
        args['aggregates'] is! ListTransformArgument ||
        args['maxGroups'] is! ScalarTransformArgument) {
      return null;
    }
    final keys = (args['keyColumnIds']! as ListTransformArgument).values;
    final aggregates = (args['aggregates']! as ListTransformArgument).values;
    final maxGroupsArg = args['maxGroups']! as ScalarTransformArgument;
    final groupIds = <String>[];
    for (final raw in keys) {
      if (raw is! ScalarTransformArgument || raw.value is! TextValue) {
        return null;
      }
      final id = (raw.value as TextValue).value;
      if (!availableColumnTypes.containsKey(id) || groupIds.contains(id)) {
        return null;
      }
      groupIds.add(id);
    }
    final maxGroups = maxGroupsArg.value is IntegerValue
        ? (maxGroupsArg.value as IntegerValue).value
        : null;
    if (aggregates.isEmpty ||
        (maxGroupsArg.value is! NullValue && maxGroups == null) ||
        (maxGroups != null && maxGroups <= 0) ||
        (groupIds.isNotEmpty &&
            (maxGroups == null ||
                maxGroups + 1 > maxRows ||
                maxGroups + 1 > 1000))) {
      return null;
    }

    final measures = <Map<String, Object?>>[];
    final outputIds = <String>{};
    final outputNames = <String>{};
    for (final raw in aggregates) {
      if (raw is! RecordTransformArgument ||
          raw.fields.length != 3 ||
          !raw.fields.keys.toSet().containsAll(const <String>{
            'output',
            'operation',
            'sourceColumnId',
          })) {
        return null;
      }
      final outputArg = raw.fields['output'];
      final operationArg = raw.fields['operation'];
      final sourceArg = raw.fields['sourceColumnId'];
      if (outputArg is! RecordTransformArgument ||
          outputArg.fields.length != 4 ||
          !outputArg.fields.keys.toSet().containsAll(const <String>{
            'id',
            'name',
            'logicalType',
            'nullable',
          }) ||
          operationArg is! ScalarTransformArgument ||
          operationArg.value is! TextValue ||
          sourceArg is! ScalarTransformArgument) {
        return null;
      }
      final outputId = _textField(outputArg.fields['id']);
      final outputName = _textField(outputArg.fields['name']);
      final outputType = _textField(outputArg.fields['logicalType']);
      final nullableArg = outputArg.fields['nullable'];
      if (outputId == null ||
          outputName == null ||
          outputType == null ||
          outputId.isEmpty ||
          outputId.length > 128 ||
          outputId.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
          outputName.isEmpty ||
          nullableArg is! ScalarTransformArgument ||
          nullableArg.value is! BooleanValue ||
          availableColumnTypes.containsKey(outputId) ||
          !outputIds.add(outputId) ||
          !outputNames.add(outputName)) {
        return null;
      }
      final operation = (operationArg.value as TextValue).value;
      final sourceColumnId = sourceArg.value is NullValue
          ? null
          : (sourceArg.value is TextValue
                ? (sourceArg.value as TextValue).value
                : null);
      if (sourceArg.value is! NullValue && sourceColumnId == null) return null;

      if (operation == 'countRows') {
        if (sourceColumnId != null || outputType != 'integer') return null;
        measures.add(<String, Object?>{'fn': 'countRows', 'alias': outputId});
        continue;
      }
      final sourceType = sourceColumnId == null
          ? null
          : availableColumnTypes[sourceColumnId];
      if (sourceType == null) return null;
      if (operation == 'countValues') {
        if (outputType != 'integer' ||
            !const <String>{
              'boolean',
              'integer',
              'decimal',
              'binary',
              'date',
              'time',
              'datetime',
            }.contains(sourceType)) {
          return null;
        }
        measures.add(<String, Object?>{
          'fn': 'count',
          'columnId': sourceColumnId,
          'alias': outputId,
        });
        continue;
      }
      if ((operation == 'min' || operation == 'max') &&
          sourceType == 'integer' &&
          outputType == sourceType) {
        measures.add(<String, Object?>{
          'fn': operation,
          'columnId': sourceColumnId,
          'alias': outputId,
        });
        continue;
      }
      if (operation == 'sum' &&
          sourceType == 'integer' &&
          outputType == 'integer') {
        // SQL Server's integer SUM width follows the underlying provider type.
        // SchemaSnapshot currently exposes only logicalType, so integer
        // overflow parity with AdvancedValueSemantics is not established.
        return null;
      }
      // SQL numeric SUM can overflow or change decimal precision differently
      // from the exact typed local accumulator. Keep those operations local.
      return null;
    }
    return _FoldedGlobalAggregate(
      measures: List<Map<String, Object?>>.unmodifiable(measures),
      outputIds: List<String>.unmodifiable(outputIds),
      groupIds: List<String>.unmodifiable(groupIds),
      maxGroups: groupIds.isEmpty ? null : maxGroups,
    );
  }

  String _aggregateFallbackCode(TransformStep step, OperationContext context) {
    final args = step.structuredArgs;
    final keys = args['keyColumnIds'];
    if (keys is ListTransformArgument && keys.values.isNotEmpty) {
      final maxGroups = args['maxGroups'];
      final groupLimit =
          maxGroups is ScalarTransformArgument &&
              maxGroups.value is IntegerValue
          ? (maxGroups.value as IntegerValue).value
          : null;
      final pageBudget = context.budget?.maxRows ?? 1000;
      if (groupLimit != null &&
          (groupLimit + 1 > pageBudget || groupLimit + 1 > 1000)) {
        return 'folding.groupLimitExceedsPageBudget';
      }
      // The typed sentinel path exists. Remaining failures here mean key or
      // aggregate semantics did not fit its provider-independent subset.
      return 'folding.groupAggregateSemanticsUnavailable';
    }
    final aggregates = args['aggregates'];
    if (aggregates is ListTransformArgument &&
        aggregates.values.any((raw) {
          if (raw is! RecordTransformArgument) return false;
          final operation = raw.fields['operation'];
          final output = raw.fields['output'];
          final type = output is RecordTransformArgument
              ? _textField(output.fields['logicalType'])
              : null;
          return operation is ScalarTransformArgument &&
              operation.value is TextValue &&
              (operation.value as TextValue).value == 'sum' &&
              (type == 'decimal' || type == 'integer');
        })) {
      final integerOutput = aggregates.values.any((raw) {
        if (raw is! RecordTransformArgument) return false;
        final operation = raw.fields['operation'];
        final output = raw.fields['output'];
        return operation is ScalarTransformArgument &&
            operation.value is TextValue &&
            (operation.value as TextValue).value == 'sum' &&
            output is RecordTransformArgument &&
            _textField(output.fields['logicalType']) == 'integer';
      });
      return integerOutput
          ? 'folding.integerSumProviderWidthUnavailable'
          : 'folding.decimalSumPrecisionScaleUnavailable';
    }
    return 'folding.unsupportedSemantics';
  }

  String? _textField(Object? value) =>
      value is ScalarTransformArgument && value.value is TextValue
      ? (value.value as TextValue).value
      : null;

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

final class _FoldedGlobalAggregate {
  const _FoldedGlobalAggregate({
    required this.measures,
    required this.outputIds,
    required this.groupIds,
    required this.maxGroups,
  });
  final List<Map<String, Object?>> measures;
  final List<String> outputIds;
  final List<String> groupIds;
  final int? maxGroups;
  int? get sentinelLimit => maxGroups == null ? 1 : maxGroups! + 1;
}
