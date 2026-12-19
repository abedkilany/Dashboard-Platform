import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_append_operator.dart';
import 'advanced_basic_operators.dart';
import 'advanced_budget_support.dart';
import 'advanced_error_page_support.dart';
import 'advanced_group_join_operators.dart';
import 'advanced_nested_join_operator.dart';
import 'advanced_operator_specs.dart';
import 'advanced_operator_support.dart';
import 'advanced_pivot_operators.dart';
import 'advanced_split_operator.dart';
import 'advanced_unpivot_operator.dart';

typedef AdvancedStructuredOperatorHandler =
    EngineResult<AdvancedErrorPage> Function(
      TransformStep step,
      List<AdvancedErrorPage> inputs,
      OperationContext context,
    );

/// Error-aware adapter for the advanced D04 structured operators.
///
/// W3 injects [handle] into its evaluator; the record aliases are structural
/// matches for its stage-local TransformErrorPage bridge.
abstract final class AdvancedStructuredOperatorAdapter {
  static EngineResult<AdvancedErrorPage> handle(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    try {
      if (!step.isStructured) {
        return AdvancedErrorPageSupport.failure(
          'transform.operator_invalid_args',
        );
      }
      for (final page in inputs) {
        final invalid = AdvancedErrorPageSupport.invalidReason(page, context);
        if (invalid != null) return AdvancedErrorPageSupport.failure(invalid);
      }
      return switch (step.operator) {
        'splitColumn' => _split(step, inputs, context),
        'combineColumns' => _combine(step, inputs, context),
        'replaceValue' => _replace(step, inputs, context),
        'group' => _group(step, inputs, context),
        'nestedJoin' => _join(step, inputs, context),
        'append' => _append(step, inputs, context),
        'pivot' => _pivot(step, inputs, context),
        'unpivot' => _unpivot(step, inputs, context),
        _ => AdvancedErrorPageSupport.failure('transform.operator_unsupported'),
      };
    } on _AdvancedArgumentProblem catch (problem) {
      return AdvancedErrorPageSupport.failure(problem.code);
    } on AdvancedErrorPageProblem catch (problem) {
      return AdvancedErrorPageSupport.failure(problem.code);
    } on ArgumentError {
      return AdvancedErrorPageSupport.failure(
        'transform.operator_invalid_args',
      );
    }
  }

  static EngineResult<AdvancedErrorPage> _split(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    _requireInputCount(inputs, 1);
    final args = _OperatorArguments(step.structuredArgs);
    args.exactKeys(const <String>{
      'sourceColumnId',
      'delimiter',
      'outputs',
      'missingPart',
      'trimWhitespace',
      'removeSource',
      'remainderOutputIndex',
    });
    final sourceColumnId = args.text('sourceColumnId');
    if (_hasIssue(inputs.single, <String>{sourceColumnId})) {
      return AdvancedErrorPageSupport.failure(
        'transform.error_side_channel_required',
      );
    }
    final spec = SplitColumnSpec(
      sourceColumnId: sourceColumnId,
      delimiter: args.text('delimiter'),
      outputs: args.outputColumns('outputs'),
      missingPart: _enumValue(
        args.text('missingPart'),
        const <String, MissingSplitPart>{
          'nullValue': MissingSplitPart.nullValue,
          'emptyText': MissingSplitPart.emptyText,
          'error': MissingSplitPart.error,
        },
      ),
      trimWhitespace: args.boolean('trimWhitespace'),
      removeSource: args.boolean('removeSource'),
      remainderOutputIndex: args.nullableInteger('remainderOutputIndex'),
    );
    return _applyUnary(
      inputs.single,
      context,
      (batch) => SplitAdvancedOperator.splitColumn(batch, spec, context),
    );
  }

  static EngineResult<AdvancedErrorPage> _combine(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    _requireInputCount(inputs, 1);
    final args = _OperatorArguments(step.structuredArgs);
    args.exactKeys(const <String>{
      'sourceColumnIds',
      'output',
      'delimiter',
      'nullPolicy',
      'removeSources',
    });
    final sourceColumnIds = args.textList('sourceColumnIds');
    if (_hasIssue(inputs.single, sourceColumnIds.toSet())) {
      return AdvancedErrorPageSupport.failure(
        'transform.error_side_channel_required',
      );
    }
    final spec = CombineColumnsSpec(
      sourceColumnIds: sourceColumnIds,
      output: args.outputColumn('output'),
      delimiter: args.text('delimiter'),
      nullPolicy: _enumValue(
        args.text('nullPolicy'),
        const <String, CombineNullPolicy>{
          'propagate': CombineNullPolicy.propagate,
          'empty': CombineNullPolicy.empty,
          'skip': CombineNullPolicy.skip,
        },
      ),
      removeSources: args.boolean('removeSources'),
    );
    return _applyUnary(
      inputs.single,
      context,
      (batch) => BasicAdvancedOperators.combineColumns(batch, spec, context),
    );
  }

  static EngineResult<AdvancedErrorPage> _replace(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    _requireInputCount(inputs, 1);
    final args = _OperatorArguments(step.structuredArgs);
    args.exactKeys(const <String>{
      'columnId',
      'match',
      'replacement',
      'textComparison',
    });
    final columnId = args.text('columnId');
    if (_hasIssue(inputs.single, <String>{columnId})) {
      return AdvancedErrorPageSupport.failure(
        'transform.error_side_channel_required',
      );
    }
    final spec = ReplaceValueSpec(
      columnId: columnId,
      match: args.scalar('match'),
      replacement: args.scalar('replacement'),
      textComparison: _enumValue(
        args.text('textComparison'),
        const <String, TextComparison>{
          'ordinal': TextComparison.ordinal,
          'caseInsensitive': TextComparison.caseInsensitive,
        },
      ),
    );
    return _applyUnary(
      inputs.single,
      context,
      (batch) => BasicAdvancedOperators.replaceValue(batch, spec, context),
    );
  }

  static EngineResult<AdvancedErrorPage> _group(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    _requireInputCount(inputs, 1);
    final args = _OperatorArguments(step.structuredArgs);
    args.exactKeys(const <String>{'keyColumnIds', 'aggregates', 'maxGroups'});
    final spec = GroupSpec(
      keyColumnIds: args.textList('keyColumnIds'),
      aggregates: args.groupAggregates('aggregates'),
      maxGroups: args.nullableInteger('maxGroups'),
    );
    if (inputs.single.issues.isNotEmpty) {
      return AdvancedErrorPageSupport.failure(
        'transform.error_side_channel_required',
      );
    }
    // Group changes row identity; W2 cannot safely map an issue to its result.
    return _applyUnary(
      inputs.single,
      context,
      (batch) => GroupJoinAdvancedOperators.group(batch, spec, context),
    );
  }

  static EngineResult<AdvancedErrorPage> _join(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    _requireInputCount(inputs, 2);
    final args = _OperatorArguments(step.structuredArgs);
    args.exactKeys(const <String>{
      'leftKeyIds',
      'rightKeyIds',
      'kind',
      'maxOutputRows',
      'maxFanoutPerLeftRow',
      'nullsEqual',
      'rightNamePrefix',
    });
    final leftKeys = args.textList('leftKeyIds');
    final rightKeys = args.textList('rightKeyIds');
    final kindName = args.text('kind');
    if (kindName == 'full') {
      return AdvancedErrorPageSupport.failure('transform.operator_unsupported');
    }
    final kind = _enumValue(kindName, const <String, JoinKind>{
      'inner': JoinKind.inner,
      'left': JoinKind.left,
    });
    final keyIds = <String>{...leftKeys, ...rightKeys};
    if (_hasIssue(inputs[0], keyIds) || _hasIssue(inputs[1], keyIds)) {
      return AdvancedErrorPageSupport.failure(
        'transform.error_side_channel_required',
      );
    }
    final inputBytes = inputs.fold<int>(
      0,
      (sum, page) => sum + AdvancedBudgetSupport.estimateBytes(page.batch),
    );
    if (inputBytes > AdvancedBudgetSupport.effectiveMaxBytes(context) ~/ 2) {
      return AdvancedErrorPageSupport.failure('transform.error_page_budget');
    }
    final left = inputs[0].issues.isEmpty
        ? inputs[0].batch
        : AdvancedErrorPageSupport.widenIssueColumns(inputs[0]);
    final right = inputs[1].issues.isEmpty
        ? inputs[1].batch
        : AdvancedErrorPageSupport.widenIssueColumns(inputs[1]);
    final spec = NestedJoinSpec(
      leftKeyIds: leftKeys,
      rightKeyIds: rightKeys,
      kind: kind,
      maxOutputRows: args.integer('maxOutputRows'),
      maxFanoutPerLeftRow: args.integer('maxFanoutPerLeftRow'),
      nullsEqual: args.boolean('nullsEqual'),
      rightNamePrefix: args.text('rightNamePrefix'),
    );
    final result = NestedJoinAdvancedOperator.nestedJoin(
      left,
      right,
      spec,
      context,
    );
    if (result case EngineFailed<QueryBatch>()) {
      return AdvancedErrorPageSupport.fromResult(result);
    }
    final output = (result as EngineSuccess<QueryBatch>).value;
    if (inputs[0].issues.isEmpty && inputs[1].issues.isEmpty) {
      return _checkedOutput(output, const <AdvancedCellIssue>[], context);
    }
    if (output.rows.length >
        AdvancedBudgetSupport.effectiveMaxBytes(context) ~/ 40) {
      return AdvancedErrorPageSupport.failure('transform.error_page_budget');
    }
    final rowPairs = _joinRowPairs(left, right, spec);
    if (rowPairs.length != output.rows.length) {
      return AdvancedErrorPageSupport.failure('transform.error_issue_mapping');
    }
    final rightIssueColumns = <String, String>{};
    for (var index = 0; index < right.columns.length; index++) {
      rightIssueColumns[right.columns[index].id] =
          output.columns[left.columns.length + index].id;
    }
    final issues = <AdvancedCellIssue>[];
    final leftIssuesByRow = _issuesByRow(inputs[0].issues);
    final rightIssuesByRow = _issuesByRow(inputs[1].issues);
    for (var outputRow = 0; outputRow < rowPairs.length; outputRow++) {
      final (leftRow, rightRow) = rowPairs[outputRow];
      for (final issue
          in leftIssuesByRow[leftRow] ?? const <AdvancedCellIssue>[]) {
        issues.add((
          rowIndex: outputRow,
          columnId: issue.columnId,
          code: issue.code,
        ));
        if (issues.length > AdvancedErrorPageSupport.maxIssuesPerPage) {
          return AdvancedErrorPageSupport.failure(
            'transform.error_issue_limit',
          );
        }
      }
      if (rightRow != null) {
        for (final issue
            in rightIssuesByRow[rightRow] ?? const <AdvancedCellIssue>[]) {
          final mappedColumn = rightIssueColumns[issue.columnId];
          if (mappedColumn == null) {
            return AdvancedErrorPageSupport.failure(
              'transform.error_issue_mapping',
            );
          }
          issues.add((
            rowIndex: outputRow,
            columnId: mappedColumn,
            code: issue.code,
          ));
          if (issues.length > AdvancedErrorPageSupport.maxIssuesPerPage) {
            return AdvancedErrorPageSupport.failure(
              'transform.error_issue_limit',
            );
          }
        }
      }
    }
    return _checkedOutput(output, issues, context);
  }

  static EngineResult<AdvancedErrorPage> _append(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    if (step.structuredArgs.isNotEmpty || inputs.length < 2) {
      return AdvancedErrorPageSupport.failure(
        'transform.operator_invalid_args',
      );
    }
    for (final page in inputs.skip(1)) {
      if (!_sameSchema(inputs.first.batch.columns, page.batch.columns)) {
        return AdvancedErrorPageSupport.failure('D04_SCHEMA_MISMATCH');
      }
    }
    final issueCount = inputs.fold<int>(
      0,
      (count, page) => count + page.issues.length,
    );
    if (issueCount > AdvancedErrorPageSupport.maxIssuesPerPage) {
      return AdvancedErrorPageSupport.failure('transform.error_issue_limit');
    }
    final inputBytes = inputs.fold<int>(
      0,
      (sum, page) => sum + AdvancedBudgetSupport.estimateBytes(page.batch),
    );
    if (inputBytes > AdvancedBudgetSupport.effectiveMaxBytes(context) ~/ 2) {
      return AdvancedErrorPageSupport.failure('transform.error_page_budget');
    }
    final issueColumns = <String>{
      for (final page in inputs)
        for (final issue in page.issues) issue.columnId,
    };
    final widened = <QueryBatch>[
      for (final page in inputs)
        if (issueColumns.isEmpty)
          page.batch
        else
          AdvancedErrorPageSupport.widenIssueColumns(
            page,
            issueColumns: issueColumns,
          ),
    ];
    final result = AppendAdvancedOperator.append(
      AppendSpec(inputs: widened),
      context,
    );
    if (result case EngineFailed<QueryBatch>()) {
      return AdvancedErrorPageSupport.fromResult(result);
    }
    final output = (result as EngineSuccess<QueryBatch>).value;
    final issues = <AdvancedCellIssue>[];
    var rowOffset = 0;
    for (final page in inputs) {
      for (final issue in page.issues) {
        issues.add((
          rowIndex: issue.rowIndex + rowOffset,
          columnId: issue.columnId,
          code: issue.code,
        ));
      }
      rowOffset += page.batch.rows.length;
    }
    return _checkedOutput(output, issues, context);
  }

  static EngineResult<AdvancedErrorPage> _pivot(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    _requireInputCount(inputs, 1);
    final args = _OperatorArguments(step.structuredArgs);
    const requiredKeys = <String>{
      'keyColumnIds',
      'pivotColumnId',
      'valueColumnId',
      'maxPivotColumns',
      'aggregate',
    };
    if (args.fields.keys.toSet().difference(<String>{
          ...requiredKeys,
          'pivotValues',
        }).isNotEmpty ||
        requiredKeys.difference(args.fields.keys.toSet()).isNotEmpty) {
      throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
    }
    final spec = PivotSpec(
      keyColumnIds: args.textList('keyColumnIds'),
      pivotColumnId: args.text('pivotColumnId'),
      valueColumnId: args.text('valueColumnId'),
      maxPivotColumns: args.integer('maxPivotColumns'),
      aggregate: args.nullableText('aggregate'),
      pivotValues: args.optionalScalarList('pivotValues'),
    );
    if (inputs.single.issues.isNotEmpty) {
      return AdvancedErrorPageSupport.failure(
        'transform.error_side_channel_required',
      );
    }
    return _applyUnary(
      inputs.single,
      context,
      (batch) => PivotAdvancedOperators.pivot(batch, spec, context),
    );
  }

  static EngineResult<AdvancedErrorPage> _unpivot(
    TransformStep step,
    List<AdvancedErrorPage> inputs,
    OperationContext context,
  ) {
    _requireInputCount(inputs, 1);
    final args = _OperatorArguments(step.structuredArgs);
    args.exactKeys(const <String>{
      'keyColumnIds',
      'valueColumnIds',
      'attributeOutput',
      'valueOutput',
      'includeNulls',
    });
    final spec = UnpivotSpec(
      keyColumnIds: args.textList('keyColumnIds'),
      valueColumnIds: args.textList('valueColumnIds'),
      attributeOutput: args.outputColumn('attributeOutput'),
      valueOutput: args.outputColumn('valueOutput'),
      includeNulls: args.boolean('includeNulls'),
    );
    if (inputs.single.issues.isNotEmpty) {
      return AdvancedErrorPageSupport.failure(
        'transform.error_side_channel_required',
      );
    }
    return _applyUnary(
      inputs.single,
      context,
      (batch) => UnpivotAdvancedOperator.unpivot(batch, spec, context),
    );
  }

  static EngineResult<AdvancedErrorPage> _applyUnary(
    AdvancedErrorPage input,
    OperationContext context,
    EngineResult<QueryBatch> Function(QueryBatch) run,
  ) {
    final bytes = AdvancedBudgetSupport.estimateBytes(input.batch);
    if (input.issues.isNotEmpty &&
        bytes > AdvancedBudgetSupport.effectiveMaxBytes(context) ~/ 2) {
      return AdvancedErrorPageSupport.failure('transform.error_page_budget');
    }
    final batch = input.issues.isEmpty
        ? input.batch
        : AdvancedErrorPageSupport.widenIssueColumns(input);
    final result = run(batch);
    if (result case EngineFailed<QueryBatch>()) {
      return AdvancedErrorPageSupport.fromResult(result);
    }
    final output = (result as EngineSuccess<QueryBatch>).value;
    final retained = AdvancedErrorPageSupport.retainIssuesInOutput(
      input.issues,
      output,
    );
    if (retained == null) {
      return AdvancedErrorPageSupport.failure('transform.error_issue_limit');
    }
    return _checkedOutput(output, retained, context);
  }

  static EngineResult<AdvancedErrorPage> _checkedOutput(
    QueryBatch batch,
    List<AdvancedCellIssue> issues,
    OperationContext context,
  ) {
    try {
      final output = AdvancedErrorPageSupport.normalize(batch, issues);
      final invalid = AdvancedErrorPageSupport.invalidReason(output, context);
      if (invalid != null) return AdvancedErrorPageSupport.failure(invalid);
      return EngineResult<AdvancedErrorPage>.success(output);
    } on AdvancedErrorPageProblem catch (problem) {
      return AdvancedErrorPageSupport.failure(problem.code);
    }
  }

  static bool _hasIssue(AdvancedErrorPage page, Set<String> columnIds) =>
      page.issues.any((issue) => columnIds.contains(issue.columnId));

  static Map<int, List<AdvancedCellIssue>> _issuesByRow(
    List<AdvancedCellIssue> issues,
  ) {
    final result = <int, List<AdvancedCellIssue>>{};
    for (final issue in issues) {
      result
          .putIfAbsent(issue.rowIndex, () => <AdvancedCellIssue>[])
          .add(issue);
    }
    return result;
  }

  static void _requireInputCount(List<AdvancedErrorPage> inputs, int count) {
    if (inputs.length != count) {
      throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
    }
  }

  static bool _sameSchema(List<QueryColumn> left, List<QueryColumn> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      final a = left[index];
      final b = right[index];
      if (a.id != b.id ||
          a.name != b.name ||
          a.logicalType != b.logicalType ||
          a.nullable != b.nullable) {
        return false;
      }
    }
    return true;
  }

  static List<(int, int?)> _joinRowPairs(
    QueryBatch left,
    QueryBatch right,
    NestedJoinSpec spec,
  ) {
    final leftIndexes = spec.leftKeyIds
        .map((id) => left.columns.indexWhere((column) => column.id == id))
        .toList();
    final rightIndexes = spec.rightKeyIds
        .map((id) => right.columns.indexWhere((column) => column.id == id))
        .toList();
    final rightIndex = <String, List<int>>{};
    for (var index = 0; index < right.rows.length; index++) {
      final key = AdvancedOperatorSupport.joinKey(
        right.rows[index],
        rightIndexes,
        spec.nullsEqual,
      );
      if (key != null) rightIndex.putIfAbsent(key, () => <int>[]).add(index);
    }
    final pairs = <(int, int?)>[];
    for (var leftIndex = 0; leftIndex < left.rows.length; leftIndex++) {
      final key = AdvancedOperatorSupport.joinKey(
        left.rows[leftIndex],
        leftIndexes,
        spec.nullsEqual,
      );
      final matches = key == null
          ? const <int>[]
          : (rightIndex[key] ?? const <int>[]);
      if (matches.isEmpty) {
        if (spec.kind == JoinKind.left) pairs.add((leftIndex, null));
      } else {
        for (final rightIndexValue in matches) {
          pairs.add((leftIndex, rightIndexValue));
        }
      }
    }
    return pairs;
  }

  static T _enumValue<T>(String value, Map<String, T> allowed) {
    final result = allowed[value];
    if (result == null) {
      throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
    }
    return result;
  }
}

final class _OperatorArguments {
  const _OperatorArguments(this.fields);
  final Map<String, TransformArgument> fields;

  void exactKeys(Set<String> expected) {
    if (fields.length != expected.length ||
        fields.keys.toSet().difference(expected).isNotEmpty ||
        expected.difference(fields.keys.toSet()).isNotEmpty) {
      throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
    }
  }

  TransformArgument _field(String name) {
    final value = fields[name];
    if (value == null) {
      throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
    }
    return value;
  }

  TypedValue scalar(String name) {
    final argument = _field(name);
    if (argument case ScalarTransformArgument(:final value)) return value;
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  String text(String name) {
    final value = scalar(name);
    if (value case TextValue(:final value)) return value;
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  String? nullableText(String name) {
    final value = scalar(name);
    if (value is NullValue) return null;
    if (value case TextValue(:final value)) return value;
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  bool boolean(String name) {
    final value = scalar(name);
    if (value case BooleanValue(:final value)) return value;
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  int integer(String name) {
    final value = scalar(name);
    if (value case IntegerValue(:final value)) return value;
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  int? nullableInteger(String name) {
    final value = scalar(name);
    if (value is NullValue) return null;
    if (value case IntegerValue(:final value)) return value;
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  List<String> textList(String name) {
    final argument = _field(name);
    if (argument case ListTransformArgument(:final values)) {
      return List<String>.unmodifiable(<String>[
        for (final value in values)
          switch (value) {
            ScalarTransformArgument(value: TextValue(:final value)) => value,
            _ => throw const _AdvancedArgumentProblem(
              'transform.operator_invalid_args',
            ),
          },
      ]);
    }
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  List<TypedValue>? optionalScalarList(String name) {
    if (!fields.containsKey(name)) return null;
    final argument = _field(name);
    if (argument case ListTransformArgument(:final values)) {
      return List<TypedValue>.unmodifiable(<TypedValue>[
        for (final value in values)
          switch (value) {
            ScalarTransformArgument(:final value) => value,
            _ => throw const _AdvancedArgumentProblem(
              'transform.operator_invalid_args',
            ),
          },
      ]);
    }
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  List<OutputColumnSpec> outputColumns(String name) {
    final argument = _field(name);
    if (argument case ListTransformArgument(:final values)) {
      return List<OutputColumnSpec>.unmodifiable(<OutputColumnSpec>[
        for (final value in values) outputColumnArgument(value),
      ]);
    }
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  OutputColumnSpec outputColumn(String name) =>
      outputColumnArgument(_field(name));

  OutputColumnSpec outputColumnArgument(TransformArgument argument) {
    if (argument case RecordTransformArgument(:final fields)) {
      const expected = <String>{'id', 'name', 'logicalType', 'nullable'};
      if (fields.length != expected.length ||
          fields.keys.toSet().difference(expected).isNotEmpty ||
          expected.difference(fields.keys.toSet()).isNotEmpty) {
        throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
      }
      final nested = _OperatorArguments(fields);
      return OutputColumnSpec(
        id: nested.text('id'),
        name: nested.text('name'),
        logicalType: nested.text('logicalType'),
        nullable: nested.boolean('nullable'),
      );
    }
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  List<GroupAggregateSpec> groupAggregates(String name) {
    final argument = _field(name);
    if (argument case ListTransformArgument(:final values)) {
      return List<GroupAggregateSpec>.unmodifiable(<GroupAggregateSpec>[
        for (final value in values) _groupAggregate(value),
      ]);
    }
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }

  GroupAggregateSpec _groupAggregate(TransformArgument argument) {
    if (argument case RecordTransformArgument(:final fields)) {
      const expected = <String>{'output', 'operation', 'sourceColumnId'};
      if (fields.length != expected.length ||
          fields.keys.toSet().difference(expected).isNotEmpty ||
          expected.difference(fields.keys.toSet()).isNotEmpty) {
        throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
      }
      final nested = _OperatorArguments(fields);
      return GroupAggregateSpec(
        output: nested.outputColumn('output'),
        operation: nested.text('operation'),
        sourceColumnId: nested.nullableText('sourceColumnId'),
      );
    }
    throw const _AdvancedArgumentProblem('transform.operator_invalid_args');
  }
}

final class _AdvancedArgumentProblem implements Exception {
  const _AdvancedArgumentProblem(this.code);
  final String code;
}
