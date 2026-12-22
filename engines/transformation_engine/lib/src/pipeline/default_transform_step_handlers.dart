import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../advanced/advanced_error_page_support.dart';
import '../advanced/advanced_structured_operator_adapter.dart';
import '../basic/basic_operator_handler_factory.dart';
import '../operator_protocol.dart';
import 'transform_step_handler.dart';

/// Composes the registered page-producing operators without taking ownership
/// of the worker-local operator implementations.
abstract final class DefaultTransformStepHandlers {
  static Map<String, TransformStepHandler> create() {
    final handlers = <String, TransformStepHandler>{
      ...BasicOperatorHandlerFactory.create(),
    };
    for (final operator in _advancedOperators) {
      handlers[operator] = _handleAdvanced;
    }
    return Map.unmodifiable(handlers);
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
}
