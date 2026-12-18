import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';
import '../advanced/advanced_structured_operator_adapter.dart';
import '../basic/basic_operator_handler_factory.dart';

typedef TransformStepHandler = EngineResult<TransformErrorPageRecord> Function(
  TransformStep step,
  List<TransformErrorPageRecord> inputs,
  OperationContext context,
);

/// Injection seam for a future D03 query-plan folding adapter. This D04-owned
/// engine does not import D03 internals or invent a provider query grammar.
typedef TransformPlanFoldDelegate = EngineResult<QueryPlan> Function(
  TransformPlan plan,
  Map<String, SchemaSnapshot> declaredInputSchemas,
  OperationContext context,
);

/// Bounded local TransformPlan V2 executor. Implementations for every source
/// operator are injected from their exclusive W1/W2 ownership lanes; a
/// missing handler is an explicit blocker, never an identity/fake success.
final class StructuredTransformationEngine
    implements StructuredTransformationPort, ErrorAwareTransformationPort {
  factory StructuredTransformationEngine.withDefaultHandlers() {
    final handlers = <String, TransformStepHandler>{
      ...BasicOperatorHandlerFactory.create(),
    };
    for (final operator in _advancedOperators) {
      handlers[operator] = _handleAdvanced;
    }
    return StructuredTransformationEngine(handlers: handlers);
  }

  StructuredTransformationEngine({
    required Map<String, TransformStepHandler> handlers,
    this.foldPlan,
  }) : handlers = Map.unmodifiable(handlers);

  final Map<String, TransformStepHandler> handlers;
  final TransformPlanFoldDelegate? foldPlan;

  /// Attempts to lower a validated structured plan through an injected
  /// contract adapter. Without a D03 adapter, callers receive an explicit
  /// unavailable result and may choose the bounded local executor.
  EngineResult<QueryPlan> foldStructured(
    TransformPlan plan,
    Map<String, SchemaSnapshot> declaredInputSchemas,
    OperationContext context,
  ) {
    try {
      context.checkActive();
      final invalid = _validatePlan(plan, context);
      if (invalid != null) return _failed<QueryPlan>(invalid);
      final schemaFailure = _validateSchemaBindings(
        plan,
        declaredInputSchemas,
        context,
      );
      if (schemaFailure != null) return _failed<QueryPlan>(schemaFailure);
      final fold = foldPlan;
      if (fold == null) {
        return _failed<QueryPlan>('transform.foldingUnavailable');
      }
      return fold(plan, Map.unmodifiable(declaredInputSchemas), context);
    } on OperationCancelled {
      return _failed<QueryPlan>('transform.cancelled');
    } on OperationDeadlineExceeded {
      return _failed<QueryPlan>('transform.deadlineExceeded');
    } on Object {
      return _failed<QueryPlan>('transform.foldingFailed');
    }
  }

  static const Set<String> _advancedOperators = <String>{
    'splitColumn',
    'combineColumns',
    'replaceValue',
    'group',
    'nestedJoin',
    'append',
    'pivot',
    'unpivot',
  };

  static EngineResult<TransformErrorPageRecord> _handleAdvanced(
    TransformStep step,
    List<TransformErrorPageRecord> inputs,
    OperationContext context,
  ) {
    final result = AdvancedStructuredOperatorAdapter.handle(
      step,
      <AdvancedErrorPage>[
        for (final input in inputs)
          (
            batch: input.batch,
            issues: <AdvancedCellIssue>[
              for (final issue in input.issues)
                (
                  rowIndex: issue.rowIndex,
                  columnId: issue.columnId,
                  code: issue.code,
                ),
            ],
          ),
      ],
      context,
    );
    return switch (result) {
      EngineFailed<AdvancedErrorPage>(:final failure) =>
        EngineResult<TransformErrorPageRecord>.failure(failure),
      EngineSuccess<AdvancedErrorPage>(:final value) =>
        EngineResult<TransformErrorPageRecord>.success((
          batch: value.batch,
          issues: <TransformCellIssueRecord>[
            for (final issue in value.issues)
              (
                rowIndex: issue.rowIndex,
                columnId: issue.columnId,
                code: issue.code,
              ),
          ],
        )),
    };
  }

  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(
    TransformPlan plan,
    Map<String, ErrorAwareResultPage> declaredInputs,
    OperationContext context,
  ) async* {
    final pages = <String, TransformErrorPage>{};
    for (final entry in declaredInputs.entries) {
      final input = entry.value;
      pages[entry.key] = TransformErrorPage(
        batch: input.maskedBatchForErrorAwareProcessing,
        issues: <TransformCellIssue>[
          for (final issue in input.issues)
            TransformCellIssue(
              rowIndex: issue.rowIndex,
              columnId: issue.columnId,
              code: issue.code,
            ),
        ],
      );
    }
    await for (final result in evaluateStructuredWithErrors(
      plan,
      pages,
      context,
    )) {
      switch (result) {
        case EngineFailed<TransformErrorPage>(:final failure):
          yield EngineResult<ErrorAwareResultPage>.failure(failure);
        case EngineSuccess<TransformErrorPage>(:final value):
          try {
            yield EngineResult<ErrorAwareResultPage>.success(
              ErrorAwareResultPage(
                maskedBatch: value.batch,
                issues: <ResultCellIssue>[
                  for (final issue in value.issues)
                    ResultCellIssue(
                      rowIndex: issue.rowIndex,
                      columnId: issue.columnId,
                      code: issue.code,
                    ),
                ],
              ),
            );
          } on ArgumentError {
            yield _failed<ErrorAwareResultPage>(
              'transform.errorPageInvalid',
            );
          }
      }
    }
  }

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
      final schemaFailure = _validateSchemaBindings(
        plan,
        declaredInputSchemas,
        context,
      );
      if (schemaFailure != null) {
        return _failed<TransformValidation>(schemaFailure);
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

      final remainingUses = _referenceUseCounts(plan);
      final sourcePages = <String, TransformErrorPage>{
        for (final entry in declaredInputs.entries)
          if ((remainingUses['source:${entry.key}'] ?? 0) > 0)
            entry.key: entry.value,
      };
      final outputs = <String, TransformErrorPage>{};
      var retainedBytes = 0;
      for (final page in sourcePages.values) {
        retainedBytes += _estimateRetainedBytes(page);
        if (retainedBytes > context.budget!.maxBytes) {
          yield _failed<TransformErrorPage>(
            'transform.retainedBudgetExceeded',
          );
          return;
        }
      }
      TransformErrorPage? last;
      for (var stepIndex = 0; stepIndex < plan.steps.length; stepIndex++) {
        final step = plan.steps[stepIndex];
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
            TransformInputKind.source => sourcePages[ref.id],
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
            final pageBytes = _estimateRetainedBytes(bounded);
            if (retainedBytes + pageBytes > context.budget!.maxBytes) {
              yield _failed<TransformErrorPage>(
                'transform.retainedBudgetExceeded',
              );
              return;
            }
            retainedBytes += pageBytes;
            if ((remainingUses['step:${step.id}'] ?? 0) > 0) {
              outputs[step.id] = bounded;
            }
            last = bounded;
        }
        for (final ref in step.inputRefs) {
          final key = '${ref.kind.name}:${ref.id}';
          final uses = remainingUses[key];
          if (uses == null || uses <= 0) {
            yield _failed<TransformErrorPage>('transform.inputUseInvalid');
            return;
          }
          remainingUses[key] = uses - 1;
          if (uses == 1) {
            final released = switch (ref.kind) {
              TransformInputKind.source => sourcePages.remove(ref.id),
              TransformInputKind.step => outputs.remove(ref.id),
            };
            if (released != null) {
              retainedBytes -= _estimateRetainedBytes(released);
            }
          }
        }
        if (stepIndex < plan.steps.length - 1) {
          // The current result is retained only when a later step references it.
          // Otherwise drop the local final-result reference before the next
          // operator allocates its output.
          if ((remainingUses['step:${step.id}'] ?? 0) == 0) last = null;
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
    final knownSources = plan.declaredInputs.toSet();
    for (final step in plan.steps) {
      context.checkActive();
      if (usedIds.contains(step.id)) return 'transform.duplicateStep';
      if (step.inputRefs.isEmpty) return 'transform.inputRequired';
      for (final ref in step.inputRefs) {
        switch (ref.kind) {
          case TransformInputKind.source:
            if (!knownSources.contains(ref.id)) {
              return 'transform.inputSourceUnknown';
            }
          case TransformInputKind.step:
            if (!usedIds.contains(ref.id)) {
              return 'transform.inputForwardReference';
            }
        }
      }
      usedIds.add(step.id);
      final descriptor = TransformOperatorCatalog.forId(step.operator);
      if (descriptor == null) return 'transform.operatorUnknown';
      final failure = descriptor.validate(step);
      if (failure != null) return failure;
    }
    return null;
  }

  static String? _validateSchemaBindings(
    TransformPlan plan,
    Map<String, SchemaSnapshot> declaredInputSchemas,
    OperationContext context,
  ) {
    if (!_sameKeys(plan.declaredInputs, declaredInputSchemas.keys)) {
      return 'transform.inputSchemaMismatch';
    }
    for (final entry in declaredInputSchemas.entries) {
      context.checkActive();
      if (entry.value.columns.length > 10000 ||
          entry.value.tables.length > 10000 ||
          entry.value.nextCursor != null) {
        return 'transform.schemaIncomplete';
      }
      final seen = <String>{};
      for (final column in entry.value.columns) {
        if (column.id.isEmpty || !seen.add(column.id)) {
          return 'transform.schemaInvalid';
        }
      }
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

  static int _estimateRetainedBytes(TransformErrorPage page) {
    var bytes = _estimateBytes(page.batch);
    for (final issue in page.issues) {
      bytes += 24 + utf8.encode(issue.columnId).length;
      bytes += utf8.encode(issue.code).length;
    }
    return bytes;
  }

  static Map<String, int> _referenceUseCounts(TransformPlan plan) {
    final counts = <String, int>{};
    for (final step in plan.steps) {
      for (final ref in step.inputRefs) {
        final key = '${ref.kind.name}:${ref.id}';
        counts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return counts;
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
