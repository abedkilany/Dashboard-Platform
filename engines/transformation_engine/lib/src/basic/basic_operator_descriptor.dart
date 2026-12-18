import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_types.dart';

/// Structural type expected for a top-level W1 V2 operator argument.
enum BasicArgumentShape {
  textList,
  textRecord,
  predicate,
  sortKeys,
  conversions,
  scalar,
  integer,
}

/// Exact W1 operator schema descriptor consumed by the S02 pipeline runner.
final class BasicOperatorDescriptor {
  const BasicOperatorDescriptor({
    required this.operatorId,
    required this.requiredFields,
    required this.optionalFields,
  });

  final String operatorId;
  final Map<String, BasicArgumentShape> requiredFields;
  final Map<String, BasicArgumentShape> optionalFields;

  void validateArguments(Map<String, TransformArgument> arguments) {
    for (final field in requiredFields.keys) {
      if (!arguments.containsKey(field)) {
        throw const BasicOperatorFailure('missing_argument');
      }
    }
    for (final field in arguments.keys) {
      if (!requiredFields.containsKey(field) &&
          !optionalFields.containsKey(field)) {
        throw const BasicOperatorFailure('unknown_argument');
      }
    }
    for (final entry in requiredFields.entries) {
      _validateShape(entry.value, arguments[entry.key]!);
    }
    for (final entry in optionalFields.entries) {
      final value = arguments[entry.key];
      if (value != null) _validateShape(entry.value, value);
    }
    if (operatorId == 'replaceNulls' &&
        (arguments['replacement']! as ScalarTransformArgument).value
            is NullValue) {
      throw const BasicOperatorFailure('invalid_argument');
    }
  }

  static BasicOperatorDescriptor? forId(String operatorId) {
    for (final descriptor in all) {
      if (descriptor.operatorId == operatorId) return descriptor;
    }
    return null;
  }

  static const List<BasicOperatorDescriptor> all = <BasicOperatorDescriptor>[
    BasicOperatorDescriptor(
      operatorId: 'selectColumns',
      requiredFields: <String, BasicArgumentShape>{
        'columnIds': BasicArgumentShape.textList,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'renameColumns',
      requiredFields: <String, BasicArgumentShape>{
        'renames': BasicArgumentShape.textRecord,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'filterRows',
      requiredFields: <String, BasicArgumentShape>{
        'predicate': BasicArgumentShape.predicate,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'sortRows',
      requiredFields: <String, BasicArgumentShape>{
        'keys': BasicArgumentShape.sortKeys,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'replaceNulls',
      requiredFields: <String, BasicArgumentShape>{
        'columnIds': BasicArgumentShape.textList,
        'replacement': BasicArgumentShape.scalar,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'removeRowsWithNulls',
      requiredFields: <String, BasicArgumentShape>{
        'columnIds': BasicArgumentShape.textList,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'convertTypes',
      requiredFields: <String, BasicArgumentShape>{
        'conversions': BasicArgumentShape.conversions,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'distinctRows',
      requiredFields: <String, BasicArgumentShape>{
        'keyColumnIds': BasicArgumentShape.textList,
      },
      optionalFields: <String, BasicArgumentShape>{},
    ),
    BasicOperatorDescriptor(
      operatorId: 'selectRowsWithErrors',
      requiredFields: <String, BasicArgumentShape>{},
      optionalFields: <String, BasicArgumentShape>{
        'columnIds': BasicArgumentShape.textList,
      },
    ),
    BasicOperatorDescriptor(
      operatorId: 'profile',
      requiredFields: <String, BasicArgumentShape>{
        'columnIds': BasicArgumentShape.textList,
      },
      optionalFields: <String, BasicArgumentShape>{
        'maxDistinctValues': BasicArgumentShape.integer,
        'maxIssueRecords': BasicArgumentShape.integer,
      },
    ),
  ];

  static void _validateShape(
    BasicArgumentShape shape,
    TransformArgument argument,
  ) {
    switch (shape) {
      case BasicArgumentShape.textList:
        if (argument is! ListTransformArgument ||
            argument.values.isEmpty ||
            argument.values.any(
              (value) =>
                  value is! ScalarTransformArgument ||
                  value.value is! TextValue,
            )) {
          throw const BasicOperatorFailure('invalid_argument');
        }
      case BasicArgumentShape.textRecord:
        if (argument is! RecordTransformArgument ||
            argument.fields.isEmpty ||
            argument.fields.values.any(
              (value) =>
                  value is! ScalarTransformArgument ||
                  value.value is! TextValue,
            )) {
          throw const BasicOperatorFailure('invalid_argument');
        }
      case BasicArgumentShape.predicate:
        BasicStructuredPredicate.parse(argument);
      case BasicArgumentShape.sortKeys:
        _validateSortKeys(argument);
      case BasicArgumentShape.conversions:
        _validateConversions(argument);
      case BasicArgumentShape.scalar:
        if (argument is! ScalarTransformArgument ||
            argument.value is BinaryValue) {
          throw const BasicOperatorFailure('invalid_argument');
        }
      case BasicArgumentShape.integer:
        if (argument is! ScalarTransformArgument ||
            argument.value is! IntegerValue) {
          throw const BasicOperatorFailure('invalid_argument');
        }
    }
  }

  static void _validateSortKeys(TransformArgument argument) {
    if (argument is! ListTransformArgument || argument.values.isEmpty) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    for (final value in argument.values) {
      if (value is! RecordTransformArgument ||
          !_hasExactKeys(value.fields, const <String>{
            'columnId',
            'ascending',
            'nullsFirst',
          })) {
        throw const BasicOperatorFailure('invalid_argument');
      }
      _requireText(value.fields['columnId']!);
      _requireBoolean(value.fields['ascending']!);
      _requireBoolean(value.fields['nullsFirst']!);
    }
  }

  static void _validateConversions(TransformArgument argument) {
    if (argument is! ListTransformArgument || argument.values.isEmpty) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    for (final value in argument.values) {
      if (value is! RecordTransformArgument ||
          !_hasRequiredAllowedKeys(
            value.fields,
            const <String>{'columnId', 'targetType'},
            const <String>{'precision', 'scale'},
          )) {
        throw const BasicOperatorFailure('invalid_argument');
      }
      _requireText(value.fields['columnId']!);
      _requireText(value.fields['targetType']!);
      for (final field in const <String>['precision', 'scale']) {
        final item = value.fields[field];
        if (item != null) _requireInteger(item);
      }
      if (value.fields.containsKey('precision') !=
          value.fields.containsKey('scale')) {
        throw const BasicOperatorFailure('invalid_argument');
      }
    }
  }

  static bool _hasExactKeys(
    Map<String, TransformArgument> fields,
    Set<String> expected,
  ) =>
      fields.length == expected.length &&
      fields.keys.toSet().containsAll(expected);

  static bool _hasRequiredAllowedKeys(
    Map<String, TransformArgument> fields,
    Set<String> required,
    Set<String> optional,
  ) =>
      fields.keys.toSet().containsAll(required) &&
      fields.keys.every(
        (key) => required.contains(key) || optional.contains(key),
      );

  static String _requireText(TransformArgument argument) {
    if (argument is ScalarTransformArgument && argument.value is TextValue) {
      return (argument.value as TextValue).value;
    }
    throw const BasicOperatorFailure('invalid_argument');
  }

  static bool _requireBoolean(TransformArgument argument) {
    if (argument is ScalarTransformArgument && argument.value is BooleanValue) {
      return (argument.value as BooleanValue).value;
    }
    throw const BasicOperatorFailure('invalid_argument');
  }

  static int _requireInteger(TransformArgument argument) {
    if (argument is ScalarTransformArgument && argument.value is IntegerValue) {
      return (argument.value as IntegerValue).value;
    }
    throw const BasicOperatorFailure('invalid_argument');
  }
}

/// Strict parser for the recursive filter argument in W02-C0.3.0.
abstract final class BasicStructuredPredicate {
  static BasicPredicate parse(TransformArgument argument) =>
      _parse(argument, depth: 0, budget: _PredicateBudget());

  static BasicPredicate _parse(
    TransformArgument argument, {
    required int depth,
    required _PredicateBudget budget,
  }) {
    if (++budget.nodes > 4096 ||
        depth > 8 ||
        argument is! RecordTransformArgument) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final fields = argument.fields;
    final opArgument = fields['op'];
    if (opArgument is! ScalarTransformArgument ||
        opArgument.value is! TextValue) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final operatorId = (opArgument.value as TextValue).value;
    if (operatorId == 'and' || operatorId == 'or') {
      if (!_keys(fields, const <String>{'op', 'args'})) {
        throw const BasicOperatorFailure('invalid_argument');
      }
      final children = fields['args'];
      if (children is! ListTransformArgument || children.values.isEmpty) {
        throw const BasicOperatorFailure('invalid_argument');
      }
      final parsed = <BasicPredicate>[
        for (final child in children.values)
          _parse(child, depth: depth + 1, budget: budget),
      ];
      return operatorId == 'and'
          ? BasicPredicateAnd(parsed)
          : BasicPredicateOr(parsed);
    }
    if (operatorId == 'not') {
      if (!_keys(fields, const <String>{'op', 'arg'})) {
        throw const BasicOperatorFailure('invalid_argument');
      }
      return BasicPredicateNot(
        _parse(fields['arg']!, depth: depth + 1, budget: budget),
      );
    }
    const nullOperators = <String>{'isNull', 'isNotNull'};
    const scalarOperators = <String>{
      'eq',
      'ne',
      'lt',
      'lte',
      'gt',
      'gte',
      'contains',
      'startsWith',
      'endsWith',
    };
    if (!nullOperators.contains(operatorId) &&
        !scalarOperators.contains(operatorId)) {
      throw const BasicOperatorFailure('unsupported_comparison');
    }
    final hasValue = fields.containsKey('value');
    if (!fields.containsKey('columnId') ||
        !_keys(fields, <String>{'op', 'columnId', if (hasValue) 'value'}) ||
        (nullOperators.contains(operatorId) == hasValue)) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final columnId = BasicOperatorDescriptor._requireText(fields['columnId']!);
    TypedValue? value;
    if (hasValue) {
      final item = fields['value'];
      if (item is! ScalarTransformArgument ||
          item.value is NullValue ||
          item.value is BinaryValue) {
        throw const BasicOperatorFailure('invalid_argument');
      }
      value = item.value;
      if (operatorId == 'contains' ||
          operatorId == 'startsWith' ||
          operatorId == 'endsWith') {
        if (value is! TextValue) {
          throw const BasicOperatorFailure('type_mismatch');
        }
      }
    }
    return BasicPredicateLeaf(
      columnId: columnId,
      operatorId: operatorId,
      value: value,
    );
  }

  static bool _keys(Map<String, TransformArgument> fields, Set<String> keys) =>
      fields.length == keys.length && fields.keys.toSet().containsAll(keys);
}

final class _PredicateBudget {
  int nodes = 0;
}
