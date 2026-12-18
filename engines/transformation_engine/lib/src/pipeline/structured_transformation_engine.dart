import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';

typedef TransformStepHandler = EngineResult<TransformErrorPageRecord> Function(
  TransformStep step,
  List<TransformErrorPageRecord> inputs,
  OperationContext context,
);

/// Bounded local TransformPlan V2 executor. Implementations for every source
/// operator are injected from their exclusive W1/W2 ownership lanes; a
/// missing handler is an explicit blocker, never an identity/fake success.
final class StructuredTransformationEngine
    implements StructuredTransformationPort {
  StructuredTransformationEngine({
    required Map<String, TransformStepHandler> handlers,
  }) : handlers = Map.unmodifiable(handlers);

  final Map<String, TransformStepHandler> handlers;

  @override
  Future<EngineResult<TransformValidation>> validateStructured(
    TransformPlan plan,
    Map<String, SchemaSnapshot> declaredInputSchemas,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final validation = _validatePlan(plan, context);
      if (validation != null) return _failed<TransformValidation>(validation);
      if (!_sameKeys(plan.declaredInputs, declaredInputSchemas.keys)) {
        return _failed<TransformValidation>('transform.inputSchemaMismatch');
      }
      for (final entry in declaredInputSchemas.entries) {
        context.checkActive();
        if (entry.value.columns.length > 10000 ||
            entry.value.tables.length > 10000 ||
            entry.value.nextCursor != null) {
          return _failed<TransformValidation>('transform.schemaIncomplete');
        }
        final seen = <String>{};
        for (final column in entry.value.columns) {
          if (column.id.isEmpty || !seen.add(column.id)) {
            return _failed<TransformValidation>('transform.schemaInvalid');
          }
        }
      }
      return EngineResult<TransformValidation>.success(
        TransformValidation(
          schemaVersion: 2,
          fields: <String, Object?>{
            'valid': true,
            'stepCount': plan.steps.length,
            'schemaFingerprints': <String, String>{
              for (final entry in declaredInputSchemas.entries)
                entry.key: entry.value.fingerprint,
            },
          },
        ),
      );
    } on OperationCancelled {
      return _failed<TransformValidation>('transform.cancelled');
    } on OperationDeadlineExceeded {
      return _failed<TransformValidation>('transform.deadlineExceeded');
    } on Object {
      return _failed<TransformValidation>('transform.validationFailed');
    }
  }

  @override
  Stream<EngineResult<QueryBatch>> evaluateStructured(
    TransformPlan plan,
    Map<String, QueryBatch> declaredInputs,
    OperationContext context,
  ) async* {
    final pages = <String, TransformErrorPage>{
      for (final entry in declaredInputs.entries)
        entry.key: TransformErrorPage(batch: entry.value, issues: const []),
    };
    await for (final result in evaluateStructuredWithErrors(
      plan,
      pages,
      context,
    )) {
      switch (result) {
        case EngineFailed<TransformErrorPage>(:final failure):
          yield EngineResult<QueryBatch>.failure(failure);
        case EngineSuccess<TransformErrorPage>(:final value):
          if (value.issues.isNotEmpty) {
            yield _failed<QueryBatch>('transform.error_side_channel_required');
          } else {
            yield EngineResult<QueryBatch>.success(value.batch);
          }
      }
    }
  }

  /// B05 stage-local result path. The public `StructuredTransformationPort`
  /// remains QueryBatch-only until the architect serial error-handoff change.
  Stream<EngineResult<TransformErrorPage>> evaluateStructuredWithErrors(
    TransformPlan plan,
    Map<String, TransformErrorPage> declaredInputs,
    OperationContext context,
  ) async* {
    try {
      context.checkActive();
      final validation = _validatePlan(plan, context);
      if (validation != null) {
        yield _failed<TransformErrorPage>(validation);
        return;
      }
      if (!_sameKeys(plan.declaredInputs, declaredInputs.keys)) {
        yield _failed<TransformErrorPage>('transform.inputBindingMismatch');
        return;
      }
      for (final input in declaredInputs.values) {
        final failure = _validateBatchBudget(input.batch, context);
        if (failure != null) {
          yield _failed<TransformErrorPage>(failure);
          return;
        }
      }

      final outputs = <String, TransformErrorPage>{};
      TransformErrorPage? last;
      for (final step in plan.steps) {
        context.checkActive();
        final descriptor = TransformOperatorCatalog.forId(step.operator);
        if (descriptor == null) {
          yield _failed<TransformErrorPage>('transform.operatorUnknown');
          return;
        }
        final descriptorFailure = descriptor.validate(step);
        if (descriptorFailure != null) {
          yield _failed<TransformErrorPage>(descriptorFailure);
          return;
        }
        final handler = handlers[step.operator];
        if (handler == null) {
          yield _failed<TransformErrorPage>('transform.operatorNotBound');
          return;
        }
        final inputs = <TransformErrorPage>[];
        for (final ref in step.inputRefs) {
          final batch = switch (ref.kind) {
            TransformInputKind.source => declaredInputs[ref.id],
            TransformInputKind.step => outputs[ref.id],
          };
          if (batch == null) {
            yield _failed<TransformErrorPage>('transform.inputUnavailable');
            return;
          }
          inputs.add(batch);
        }
        final result = handler(
          step,
          List<TransformErrorPageRecord>.unmodifiable(
            inputs.map((input) => input.toRecord()),
          ),
          context,
        );
        switch (result) {
          case EngineFailed<TransformErrorPageRecord>(:final failure):
            yield EngineResult<TransformErrorPage>.failure(failure);
            return;
          case EngineSuccess<TransformErrorPageRecord>(:final value):
            final page = TransformErrorPage.fromRecord(value);
            final budgetFailure = _validateBatchBudget(page.batch, context);
            if (budgetFailure != null) {
              yield _failed<TransformErrorPage>(budgetFailure);
              return;
            }
            final bounded = _retainIncomplete(inputs, page);
            outputs[step.id] = bounded;
            last = bounded;
        }
      }
      if (last == null) {
        yield _failed<TransformErrorPage>('transform.emptyPlan');
        return;
      }
      context.checkActive();
      yield EngineResult<TransformErrorPage>.success(last);
    } on OperationCancelled {
      yield _failed<TransformErrorPage>('transform.cancelled');
    } on OperationDeadlineExceeded {
      yield _failed<TransformErrorPage>('transform.deadlineExceeded');
    } on Object {
      // Do not surface provider exceptions, rows, or other sensitive details.
      yield _failed<TransformErrorPage>('transform.executionFailed');
    }
  }

  String? _validatePlan(TransformPlan plan, OperationContext context) {
    if (plan.schemaVersion != 2 ||
        plan.steps.isEmpty ||
        plan.steps.length > maxTransformSteps) {
      return 'transform.planInvalid';
    }
    final usedIds = <String>{};
    for (final step in plan.steps) {
      context.checkActive();
      if (!usedIds.add(step.id)) return 'transform.duplicateStep';
      final descriptor = TransformOperatorCatalog.forId(step.operator);
      if (descriptor == null) return 'transform.operatorUnknown';
      final failure = descriptor.validate(step);
      if (failure != null) return failure;
    }
    return null;
  }

  static bool _sameKeys(Iterable<String> expected, Iterable<String> actual) {
    final expectedSet = expected.toSet();
    final actualSet = actual.toSet();
    return expectedSet.length == expected.length &&
        actualSet.length == actual.length &&
        expectedSet.length == actualSet.length &&
        expectedSet.containsAll(actualSet);
  }

  static String? _validateBatchBudget(
    QueryBatch batch,
    OperationContext context,
  ) {
    final budget = context.budget;
    if (budget == null || budget.maxRows <= 0 || budget.maxBytes <= 0) {
      return 'transform.budgetRequired';
    }
    if (batch.rows.length > budget.maxRows ||
        _estimateBytes(batch) > budget.maxBytes) {
      return 'transform.budgetExceeded';
    }
    if (batch.rows.any((row) => row.length != batch.columns.length)) {
      return 'transform.rowShapeInvalid';
    }
    return null;
  }

  static int _estimateBytes(QueryBatch batch) {
    var bytes = 0;
    for (final column in batch.columns) {
      bytes += utf8.encode(column.id).length;
      bytes += utf8.encode(column.name).length;
      bytes += utf8.encode(column.logicalType).length;
    }
    for (final row in batch.rows) {
      for (final value in row) {
        bytes += switch (value) {
          NullValue() => 1,
          BooleanValue() => 1,
          IntegerValue(:final value) => value.toString().length,
          DecimalValue(:final value) => utf8.encode(value).length,
          TextValue(:final value) => utf8.encode(value).length,
          DateTimeValue(:final value) =>
            utf8.encode(value.toUtc().toIso8601String()).length,
          BinaryValue(:final value) => value.length,
        };
      }
    }
    return bytes;
  }

  static TransformErrorPage _retainIncomplete(
    List<TransformErrorPage> inputs,
    TransformErrorPage output,
  ) {
    final incomplete = inputs.any(
      (input) => input.batch.partial || input.batch.continuation != null,
    );
    if (!incomplete || output.batch.partial) return output;
    return TransformErrorPage(
      batch: QueryBatch(
        columns: output.batch.columns,
        rows: output.batch.rows,
        continuation: output.batch.continuation,
        partial: true,
        warnings: <String>{
          ...output.batch.warnings,
          'input_incomplete',
        }.toList(),
      ),
      issues: output.issues,
    );
  }

  static EngineFailed<T> _failed<T>(String code) => EngineFailed<T>(
    EngineFailure(
      code: code,
      message: 'Structured transformation could not be completed.',
    ),
  );
}
