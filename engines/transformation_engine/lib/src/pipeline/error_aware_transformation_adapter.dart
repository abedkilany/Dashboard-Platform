import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';
import 'structured_transformation_engine.dart';

/// Bridges the shared R2 error-aware result contract to D04's local execution
/// envelope while preserving masked values and their issue side channel.
final class ErrorAwareTransformationAdapter
    implements ErrorAwareTransformationPort {
  const ErrorAwareTransformationAdapter({required this.engine});

  final StructuredTransformationEngine engine;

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
    await for (final result in engine.evaluateStructuredWithErrors(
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
            yield EngineResult<ErrorAwareResultPage>.failure(
              EngineFailure(
                code: 'transform.errorPageInvalid',
                message: 'Transformation could not preserve its error page.',
              ),
            );
          }
      }
    }
  }
}
