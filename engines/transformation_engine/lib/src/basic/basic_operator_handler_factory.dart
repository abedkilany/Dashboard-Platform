import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';
import '../pipeline/structured_transformation_engine.dart';
import 'basic_error_aware_operators.dart';
import 'basic_error_side_channel.dart';
import 'basic_operator_descriptor.dart';
import 'basic_types.dart';

/// Composable default bindings for the basic structured operators.
///
/// The factory deliberately omits `profile`: that operator returns a quality
/// report, while the current pipeline handler contract can return only an
/// error-aware row page. Treating a report as a row page would lose its type
/// and sampling metadata. The engine must keep profile unbound until a typed
/// report output contract is available.
abstract final class BasicOperatorHandlerFactory {
  static Map<String, TransformStepHandler> create() =>
      Map<String, TransformStepHandler>.unmodifiable(
        <String, TransformStepHandler>{
          'selectColumns': _handler((args, input, context) =>
              BasicErrorAwareOperators.selectColumns(
                input: input,
                columnIds: _textList(args['columnIds']),
                context: context,
              )),
          'renameColumns': _handler((args, input, context) =>
              BasicErrorAwareOperators.renameColumns(
                input: input,
                newNames: _textRecord(args['renames']),
                context: context,
              )),
          'filterRows': _handler((args, input, context) =>
              BasicErrorAwareOperators.filterRows(
                input: input,
                predicate: BasicStructuredPredicate.parse(args['predicate']!),
                context: context,
              )),
          'sortRows': _handler((args, input, context) =>
              BasicErrorAwareOperators.sortRows(
                input: input,
                keys: _sortKeys(args['keys']),
                context: context,
              )),
          'replaceNulls': _handler((args, input, context) =>
              BasicErrorAwareOperators.replaceNulls(
                input: input,
                columnIds: _textList(args['columnIds']),
                replacement: _scalar(args['replacement']),
                context: context,
              )),
          'removeRowsWithNulls': _handler((args, input, context) =>
              BasicErrorAwareOperators.removeRowsWithNulls(
                input: input,
                columnIds: _textList(args['columnIds']),
                context: context,
              )),
          'convertTypes': _handler((args, input, context) =>
              BasicErrorAwareOperators.convertTypes(
                input: input,
                conversions: _conversions(args['conversions']),
                context: context,
              )),
          'distinctRows': _handler((args, input, context) =>
              BasicErrorAwareOperators.distinctRows(
                input: input,
                keyColumnIds: _textList(args['keyColumnIds']),
                context: context,
              )),
          'selectRowsWithErrors': _handler((args, input, context) {
            final columnIds = args.containsKey('columnIds')
                ? _textList(args['columnIds'])
                : null;
            return BasicErrorAwareOperators.selectRowsWithErrors(
              input: input,
              columnIds: columnIds,
              context: context,
            );
          }),
        },
      );

  static TransformStepHandler _handler(
    BasicErrorPage Function(
      Map<String, TransformArgument> arguments,
      BasicErrorPage input,
      OperationContext context,
    )
    operation,
  ) =>
      (step, inputs, context) {
        try {
          context.checkActive();
          if (inputs.length != 1) {
            return _failed('transform.inputCountInvalid');
          }
          final descriptor = BasicOperatorDescriptor.forId(step.operator);
          if (descriptor == null) return _failed('transform.operatorUnknown');
          descriptor.validateArguments(step.structuredArgs);
          final input = _fromRecord(inputs.single, context);
          final output = operation(step.structuredArgs, input, context);
          return EngineResult<TransformErrorPageRecord>.success(
            _toRecord(output),
          );
        } on BasicOperatorFailure catch (failure) {
          return _failed('transform.${failure.code}');
        } on OperationCancelled {
          return _failed('transform.cancelled');
        } on OperationDeadlineExceeded {
          return _failed('transform.deadlineExceeded');
        } on Object {
          // Do not expose row data, invalid arguments, or exception text.
          return _failed('transform.operatorFailed');
        }
      };

  static BasicErrorPage _fromRecord(
    TransformErrorPageRecord record,
    OperationContext context,
  ) {
    context.checkActive();
    return BasicErrorSideChannel.validate((
        batch: record.batch,
        issues: <BasicErrorIssue>[
          for (final issue in record.issues)
            (
              rowIndex: issue.rowIndex,
              columnId: issue.columnId,
              code: issue.code,
            ),
        ],
      ));
  }

  static TransformErrorPageRecord _toRecord(BasicErrorPage page) => (
    batch: page.batch,
    issues: <TransformCellIssueRecord>[
      for (final issue in page.issues)
        (
          rowIndex: issue.rowIndex,
          columnId: issue.columnId,
          code: issue.code,
        ),
    ],
  );

  static EngineFailed<TransformErrorPageRecord> _failed(String code) =>
      EngineFailed<TransformErrorPageRecord>(
        EngineFailure(code: code, message: 'Transformation operator failed.'),
      );

  static List<String> _textList(TransformArgument? argument) {
    if (argument is! ListTransformArgument) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    return <String>[
      for (final item in argument.values)
        if (item is ScalarTransformArgument && item.value is TextValue)
          (item.value as TextValue).value
        else
          throw const BasicOperatorFailure('invalid_argument'),
    ];
  }

  static Map<String, String> _textRecord(TransformArgument? argument) {
    if (argument is! RecordTransformArgument) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    return <String, String>{
      for (final entry in argument.fields.entries)
        entry.key: switch (entry.value) {
          ScalarTransformArgument(value: TextValue(:final value)) => value,
          _ => throw const BasicOperatorFailure('invalid_argument'),
        },
    };
  }

  static TypedValue _scalar(TransformArgument? argument) {
    if (argument is ScalarTransformArgument &&
        argument.value is! BinaryValue) {
      return argument.value;
    }
    throw const BasicOperatorFailure('invalid_argument');
  }

  static List<BasicSortKey> _sortKeys(TransformArgument? argument) {
    if (argument is! ListTransformArgument) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    return <BasicSortKey>[
      for (final item in argument.values)
        if (item is RecordTransformArgument)
          BasicSortKey(
            columnId: _text(item.fields['columnId']),
            ascending: _boolean(item.fields['ascending']),
            nullsFirst: _boolean(item.fields['nullsFirst']),
          )
        else
          throw const BasicOperatorFailure('invalid_argument'),
    ];
  }

  static List<BasicColumnConversion> _conversions(
    TransformArgument? argument,
  ) {
    if (argument is! ListTransformArgument) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    return <BasicColumnConversion>[
      for (final item in argument.values)
        if (item is RecordTransformArgument)
          BasicColumnConversion(
            columnId: _text(item.fields['columnId']),
            targetType: _text(item.fields['targetType']),
            precision: _optionalInteger(item.fields['precision']),
            scale: _optionalInteger(item.fields['scale']),
          )
        else
          throw const BasicOperatorFailure('invalid_argument'),
    ];
  }

  static String _text(TransformArgument? argument) {
    if (argument is ScalarTransformArgument && argument.value is TextValue) {
      return (argument.value as TextValue).value;
    }
    throw const BasicOperatorFailure('invalid_argument');
  }

  static bool _boolean(TransformArgument? argument) {
    if (argument is ScalarTransformArgument &&
        argument.value is BooleanValue) {
      return (argument.value as BooleanValue).value;
    }
    throw const BasicOperatorFailure('invalid_argument');
  }

  static int? _optionalInteger(TransformArgument? argument) {
    if (argument == null) return null;
    if (argument is ScalarTransformArgument &&
        argument.value is IntegerValue) {
      return (argument.value as IntegerValue).value;
    }
    throw const BasicOperatorFailure('invalid_argument');
  }
}
