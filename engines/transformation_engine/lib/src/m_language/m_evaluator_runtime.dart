part of 'm_evaluator.dart';

base mixin _MEvaluatorRuntime on _MEvaluatorRuntimeHost {
  void _validateExecutableShape(
    MExpression expression, {
    required bool allowEach,
    bool allowAggregateEach = false,
    bool allowSplitter = false,
    bool allowCombiner = false,
    required void Function() onCall,
  }) {
    switch (expression) {
      case MTableCall(:final function, :final args, :final span):
        onCall();
        if (function == 'Profile') {
          _fail(
            'runtime.qualityReportPortRequired',
            'Profile requires the typed quality-report port.',
            span,
          );
        }
        for (var index = 0; index < args.length; index++) {
          _validateExecutableShape(
            args[index],
            allowEach: function == 'SelectRows' && index == 1,
            allowAggregateEach: function == 'Group' && index == 2,
            allowSplitter: function == 'SplitColumn' && index == 2,
            allowCombiner: function == 'CombineColumns' && index == 2,
            onCall: onCall,
          );
        }
        break;
      case MEach(:final body, :final span):
        final predicate = allowEach && _isExecutablePredicate(body);
        final aggregate = allowAggregateEach && _isExecutableAggregate(body);
        if (!predicate && !aggregate) {
          _fail(
            'runtime.predicateUnsupported',
            'M each expression is outside the executable subset.',
            span,
          );
        }
        break;
      case MList(:final values):
        for (final value in values) {
          _validateExecutableShape(
            value,
            allowEach: false,
            allowAggregateEach: allowAggregateEach,
            allowSplitter: allowSplitter,
            allowCombiner: allowCombiner,
            onCall: onCall,
          );
        }
        break;
      case MRecord(:final fields):
        for (final field in fields) {
          _validateExecutableShape(
            field.value,
            allowEach: false,
            onCall: onCall,
          );
        }
        break;
      case MBinary(:final span):
        _fail(
          'runtime.expressionUnsupported',
          'Expression is not executable here.',
          span,
        );
      case MUnary(:final span):
        _fail(
          'runtime.expressionUnsupported',
          'Expression is not executable here.',
          span,
        );
      case MFieldReference(:final span):
        _fail(
          'runtime.fieldOutsidePredicate',
          'Field reference is outside a supported predicate.',
          span,
        );
      case MFunctionCall(:final function, :final args, :final span):
        final helper =
            (function == 'Splitter.SplitTextByDelimiter' && allowSplitter) ||
            (function == 'Combiner.CombineTextByDelimiter' && allowCombiner);
        if (!helper) {
          _fail(
            'runtime.expressionUnsupported',
            'Function call is outside the reviewed bounded helper subset.',
            span,
          );
        }
        if ((args.length != 1 && args.length != 2) ||
            args[0] is! MLiteral ||
            (args[0] as MLiteral).kind != MLiteralKind.text ||
            (args.length == 2 &&
                (args[1] is! MIdentifier ||
                    (args[1] as MIdentifier).name != 'QuoteStyle.None'))) {
          _fail(
            'runtime.expressionUnsupported',
            'Text helper arguments are outside the approved subset.',
            span,
          );
        }
        for (final argument in args) {
          _validateExecutableShape(
            argument,
            allowEach: false,
            onCall: onCall,
          );
        }
      case MLiteral() || MIdentifier():
        break;
    }
  }

  MRuntimeValue _evaluate(
    MExpression expression,
    Map<String, MRuntimeValue> environment,
    OperationContext context,
  ) {
    switch (expression) {
      case MLiteral(:final kind, :final value):
        return MRuntimeScalar(kind, value);
      case MIdentifier(:final name, :final span):
        final value = environment[name];
        if (value == null) {
          if (_isBuiltInIdentifier(name)) {
            return MRuntimeScalar(MLiteralKind.text, name);
          }
          _fail('runtime.unknownBinding', 'M binding is unavailable.', span);
        }
        return value;
      case MList(:final values, :final span):
        if (values.length > 256) {
          _fail(
            'runtime.collectionLimit',
            'M list exceeds the evaluation limit.',
            span,
          );
        }
        return MRuntimeList([
          for (final item in values) _evaluate(item, environment, context),
        ]);
      case MRecord(:final fields, :final span):
        if (fields.length > 256) {
          _fail(
            'runtime.collectionLimit',
            'M record exceeds the evaluation limit.',
            span,
          );
        }
        return MRuntimeRecord({
          for (final field in fields)
            field.name: _evaluate(field.value, environment, context),
        });
      case MTableCall(:final function, :final args, :final span):
        context.checkActive();
        final evaluated = [
          for (final arg in args) _evaluate(arg, environment, context),
        ];
        final call = MTableOperatorCall(
          function: function,
          arguments: evaluated,
          span: span,
        );
        final response = _resolve(call, context);
        context.checkActive();
        _checkInputBudget(response.batch, context);
        return MRuntimeTable(response);
      case MEach(:final body, :final span):
        if (_isExecutablePredicate(body)) {
          return _evaluatePredicate(body);
        }
        if (_isExecutableAggregate(body)) {
          final call = body as MFunctionCall;
          return MRuntimeAggregate(
            function: call.function,
            columnName: call.args.single is MFieldReference
                ? (call.args.single as MFieldReference).name
                : null,
          );
        }
        _fail(
          'runtime.predicateUnsupported',
          'M each expression is outside the supported subset.',
          span,
        );
      case MFieldReference(:final span):
        _fail(
          'runtime.fieldOutsidePredicate',
          'M field reference is outside a supported predicate.',
          span,
        );
      case MFunctionCall(:final function, :final args, :final span):
        if (function == 'Splitter.SplitTextByDelimiter' ||
            function == 'Combiner.CombineTextByDelimiter') {
          if ((args.length != 1 && args.length != 2) ||
              args[0] is! MLiteral ||
              (args[0] as MLiteral).kind != MLiteralKind.text ||
              (args.length == 2 &&
                  (args[1] is! MIdentifier ||
                      (args[1] as MIdentifier).name != 'QuoteStyle.None'))) {
            _fail(
              'runtime.expressionUnsupported',
              'Text helper requires a literal delimiter.',
              span,
            );
          }
          return MRuntimeTextHelper(
            function: function,
            delimiter: (args.first as MLiteral).value as String,
          );
        }
        _fail(
          'runtime.expressionUnsupported',
          'Function call is outside the reviewed bounded helper subset.',
          span,
        );
      case MBinary(:final span):
        _fail(
          'runtime.expressionUnsupported',
          'Only reviewed filter predicates are executable.',
          span,
        );
      case MUnary(:final span):
        _fail(
          'runtime.expressionUnsupported',
          'Unary expression is not executable in this subset.',
          span,
        );
    }
  }

  void _checkInputBudget(QueryBatch batch, OperationContext context) {
    final budget = context.budget;
    if (budget == null || budget.maxRows <= 0 || budget.maxBytes <= 0) {
      _fail(
        'runtime.budgetRequired',
        'M evaluation requires a positive row and byte budget.',
        MQueryEvaluator._emptySpan,
      );
    }
    if (batch.rows.length > budget.maxRows ||
        _estimateBytes(batch) > budget.maxBytes) {
      _fail(
        'runtime.budgetExceeded',
        'M input or output exceeds the operation budget.',
        MQueryEvaluator._emptySpan,
      );
    }
  }

  int _estimateBytes(QueryBatch batch) {
    var bytes = 0;
    for (final column in batch.columns) {
      bytes +=
          utf8.encode(column.name).length +
          utf8.encode(column.logicalType).length;
    }
    for (final row in batch.rows) {
      for (final value in row) {
        bytes += switch (value) {
          NullValue() => 1,
          BooleanValue() => 1,
          IntegerValue(:final value) => value.toString().length,
          DecimalValue(:final value) => utf8.encode(value).length,
          TextValue(:final value) => utf8.encode(value).length,
          DateTimeValue(:final value) => value.toUtc().toIso8601String().length,
          DateOnlyValue(:final value) => value.length,
          TimeOnlyValue(:final value) => value.length,
          BinaryValue(:final value) => value.length,
        };
      }
    }
    return bytes;
  }

  String _comparisonOperator(String operator, MSourceSpan span) =>
      switch (operator) {
        '=' => 'eq',
        '<>' => 'neq',
        '<' => 'lt',
        '<=' => 'lte',
        '>' => 'gt',
        '>=' => 'gte',
        _ => _fail(
          'runtime.predicateUnsupported',
          'Comparison operator is not supported.',
          span,
        ),
      };

  bool _isExecutablePredicate(MExpression expression) => switch (expression) {
    MBinary(:final operator, :final left, :final right) =>
      operator == 'and' || operator == 'or'
          ? _isExecutablePredicate(left) && _isExecutablePredicate(right)
          : const {'=', '<>', '<', '<=', '>', '>='}.contains(operator) &&
                left is MFieldReference &&
                right is MLiteral,
    MUnary(operator: 'not', operand: final operand) => _isExecutablePredicate(
      operand,
    ),
    _ => false,
  };

  bool _isExecutableAggregate(MExpression expression) => switch (expression) {
    MFunctionCall(:final function, :final args) =>
      switch ((function, args)) {
        ('List.Sum' || 'List.Min' || 'List.Max' || 'List.Count', [MFieldReference()]) => true,
        ('Table.RowCount', [MIdentifier(name: '_')]) => true,
        _ => false,
      },
    _ => false,
  };

  bool _isBuiltInIdentifier(String name) => const {
    'Order.Ascending',
    'Order.Descending',
    'Int64.Type',
    'Decimal.Type',
    'Text.Type',
    'Logical.Type',
    'DateTime.Type',
    'Date.Type',
    'Time.Type',
    'type integer',
    'type number',
    'type text',
    'type logical',
    'type datetime',
    'type date',
    'type time',
    'Replacer.ReplaceValue',
    'List.Sum',
    'List.Min',
    'List.Max',
    'List.Count',
    'Table.RowCount',
    '_',
    'QuoteStyle.None',
    'JoinKind.Inner',
    'JoinKind.LeftOuter',
  }.contains(name);

  MRuntimePredicate _evaluatePredicate(MExpression expression) {
    switch (expression) {
      case MBinary(operator: 'and', :final left, :final right):
        return MRuntimePredicateAnd(<MRuntimePredicate>[
          _evaluatePredicate(left),
          _evaluatePredicate(right),
        ]);
      case MBinary(operator: 'or', :final left, :final right):
        return MRuntimePredicateOr(<MRuntimePredicate>[
          _evaluatePredicate(left),
          _evaluatePredicate(right),
        ]);
      case MUnary(operator: 'not', :final operand):
        return MRuntimePredicateNot(_evaluatePredicate(operand));
      case MBinary(
        :final operator,
        left: MFieldReference(:final name),
        right: MLiteral(:final kind, :final value),
        :final span,
      ):
        if (kind == MLiteralKind.nullValue) {
          if (operator == '=') {
            return MRuntimePredicateLeaf(columnName: name, operator: 'isNull');
          }
          if (operator == '<>') {
            return MRuntimePredicateLeaf(
              columnName: name,
              operator: 'isNotNull',
            );
          }
          _fail(
            'runtime.nullPredicateUnsupported',
            'Null supports equality predicates only.',
            span,
          );
        }
        return MRuntimePredicateLeaf(
          columnName: name,
          operator: _comparisonOperator(operator, span),
          value: MRuntimeScalar(kind, value),
        );
      default:
        _fail(
          'runtime.predicateUnsupported',
          'M predicate is outside the supported typed subset.',
          expression.span,
        );
    }
  }
}
