import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';
import 'm_syntax.dart';
part 'm_evaluator_runtime.dart';
part 'm_evaluator_values.dart';
part 'm_profile_evaluator.dart';

abstract base class _MEvaluatorRuntimeHost {
  TransformErrorPage _resolve(
    MTableOperatorCall call,
    OperationContext context,
  );
  Never _fail(String code, String message, MSourceSpan span);
}

final class MQueryEvaluator extends _MEvaluatorRuntimeHost
    with _MEvaluatorRuntime, _MEvaluatorProfile {
  MQueryEvaluator({
    required this.validateInput,
    required this.resolveTableCall,
  });

  final MInputBatchValidator validateInput;
  final MTableOperatorResolver resolveTableCall;

  MExecutionResult evaluate({
    required MQuery query,
    required QueryBatch boundedInput,
    required OperationContext context,
  }) {
    try {
      context.checkActive();
      final approvedInput = _validateInput(boundedInput, context);
      _checkInputBudget(approvedInput, context);
      _preflight(query);
      final environment = <String, MRuntimeValue>{
        'Source': MRuntimeTable(
          TransformErrorPage(batch: approvedInput, issues: const []),
        ),
      };
      for (final binding in query.bindings) {
        context.checkActive();
        environment[binding.name] = _evaluate(
          binding.value,
          environment,
          context,
        );
      }
      final result = _evaluate(query.result, environment, context);
      if (result is! MRuntimeTable) {
        return MExecutionResult.failure(
          MParseDiagnostic(
            code: 'runtime.resultNotTable',
            message: 'M query did not produce a table result.',
            span: query.result.span,
          ),
        );
      }
      _checkInputBudget(result.batch, context);
      return MExecutionResult.success(result.page);
    } on _MEvaluationFailure catch (error) {
      return MExecutionResult.failure(error.diagnostic);
    } on OperationCancelled {
      return _failure(
        'runtime.cancelled',
        'M evaluation was cancelled.',
        query.result.span,
      );
    } on OperationDeadlineExceeded {
      return _failure(
        'runtime.deadlineExceeded',
        'M evaluation exceeded its deadline.',
        query.result.span,
      );
    }
  }

  void _preflight(MQuery query) {
    var calls = 0;
    for (final binding in query.bindings) {
      _validateExecutableShape(
        binding.value,
        allowEach: false,
        onCall: () {
          calls++;
          if (calls > 256) {
            _fail(
              'runtime.operatorLimit',
              'M query exceeds the operator-call limit.',
              binding.span,
            );
          }
        },
      );
    }
    _validateExecutableShape(
      query.result,
      allowEach: false,
      onCall: () {
        calls++;
        if (calls > 256) {
          _fail(
            'runtime.operatorLimit',
            'M query exceeds the operator-call limit.',
            query.result.span,
          );
        }
      },
    );
  }

  TransformErrorPage _resolve(
    MTableOperatorCall call,
    OperationContext context,
  ) {
    try {
      final result = resolveTableCall(call, context);
      return switch (result) {
        EngineSuccess<TransformErrorPageRecord>(:final value) =>
          TransformErrorPage.fromRecord(value),
        EngineFailed<TransformErrorPageRecord>(:final failure) =>
          throw _MEvaluationFailure(
            MParseDiagnostic(
              code: failure.code,
              message: failure.message,
              span: call.span,
            ),
          ),
      };
    } on _MEvaluationFailure {
      rethrow;
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      _fail('runtime.operatorFailure', 'M operator failed safely.', call.span);
    }
  }

  QueryBatch _validateInput(QueryBatch input, OperationContext context) {
    try {
      return switch (validateInput(input, context)) {
        EngineSuccess<QueryBatch>(:final value) => value,
        EngineFailed<QueryBatch>(:final failure) => throw _MEvaluationFailure(
          MParseDiagnostic(
            code: failure.code,
            message: failure.message,
            span: _emptySpan,
          ),
        ),
      };
    } on _MEvaluationFailure {
      rethrow;
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      _fail(
        'runtime.inputValidationFailure',
        'M input could not be validated safely.',
        _emptySpan,
      );
    }
  }

  MExecutionResult _failure(String code, String message, MSourceSpan span) =>
      MExecutionResult.failure(
        MParseDiagnostic(code: code, message: message, span: span),
      );

  Never _fail(String code, String message, MSourceSpan span) =>
      throw _MEvaluationFailure(
        MParseDiagnostic(code: code, message: message, span: span),
      );

  static const _emptySpan = MSourceSpan(
    startOffset: 0,
    endOffset: 0,
    line: 1,
    column: 1,
  );
}

final class _MEvaluationFailure implements Exception {
  const _MEvaluationFailure(this.diagnostic);
  final MParseDiagnostic diagnostic;
}
