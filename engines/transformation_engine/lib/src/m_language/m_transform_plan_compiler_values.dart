part of 'm_transform_plan_compiler.dart';

mixin _MTransformPlanValues {
  Map<String, ColumnId> get columnIdsByName;
  Map<String, String> get logicalTypesByName;
  Map<String, Map<String, ColumnId>> get sourceColumnIdsByName;
  Map<String, Map<String, String>> get sourceLogicalTypesByName;

  TransformStep _step(
    String id,
    String operator,
    Map<String, TransformArgument> args,
    TransformInputRef input, {
    List<TransformInputRef> additionalInputs = const [],
  }) => TransformStep.structured(
    id: id,
    operator: operator,
    structuredArgs: args,
    inputRefs: [input, ...additionalInputs],
  );

  List<String> _columnIds(List<String> names) {
    final ids = <String>[];
    for (final name in names) {
      ids.add(_columnId(name));
    }
    if (ids.isEmpty || ids.toSet().length != ids.length) {
      throw const TransformProtocolException('m.compileInvalidColumns');
    }
    return ids;
  }

  String _columnId(String name) {
    final id = columnIdsByName[name];
    if (id == null || id.isEmpty) {
      throw const TransformProtocolException('m.compileUnknownColumn');
    }
    return id;
  }

  List<String> _allColumnIdsExcept(Set<String> excluded) => <String>[
    for (final entry in columnIdsByName.entries)
      if (!excluded.contains(entry.value)) entry.value,
  ];

  String _textDelimiter(MFunctionCall call, String expectedFunction) {
    if (call.function != expectedFunction ||
        (call.args.length != 1 && call.args.length != 2) ||
        call.args[0] is! MLiteral ||
        (call.args[0] as MLiteral).kind != MLiteralKind.text ||
        (call.args.length == 2 &&
            (call.args[1] is! MIdentifier ||
                (call.args[1] as MIdentifier).name != 'QuoteStyle.None'))) {
      throw const TransformProtocolException('m.compileTextHelperUnsupported');
    }
    return (call.args[0] as MLiteral).value as String;
  }

  String _mType(MExpression expression) {
    if (expression is! MIdentifier) {
      throw const TransformProtocolException('m.compileTypeRequired');
    }
    return switch (expression.name) {
      'Int64.Type' || 'type integer' => 'integer',
      'Decimal.Type' || 'type number' => 'decimal',
      'Text.Type' || 'type text' => 'text',
      'Logical.Type' || 'type logical' => 'boolean',
      'DateTime.Type' || 'type datetime' => 'datetime',
      'Date.Type' || 'type date' => 'date',
      'Time.Type' || 'type time' => 'time',
      _ => throw const TransformProtocolException('m.compileTypeUnsupported'),
    };
  }

  List<(String, MExpression)> _rawPairs(MExpression expression) {
    if (expression is! MList || expression.values.isEmpty) {
      throw const TransformProtocolException('m.compilePairListRequired');
    }
    return <(String, MExpression)>[
      for (final item in expression.values)
        if (item is MList &&
            item.values.length == 2 &&
            item.values.first is MLiteral &&
            (item.values.first as MLiteral).kind == MLiteralKind.text)
          ((item.values.first as MLiteral).value as String, item.values.last)
        else
          throw const TransformProtocolException('m.compilePairInvalid'),
    ];
  }

  TransformArgument _outputColumn(
    String stepId,
    String name,
    String logicalType,
  ) {
    final id = 'm-generated:$stepId:$name';
    if (name.isEmpty || name.length > 256 || id.length > 256) {
      throw const TransformProtocolException('m.compileOutputNameInvalid');
    }
    return RecordTransformArgument({
      'id': _text(id),
      'name': _text(name),
      'logicalType': _text(logicalType),
      'nullable': _boolean(true),
    });
  }

  String? _aggregateName(MExpression expression) => expression is MIdentifier
      ? switch (expression.name) {
          'List.Sum' => 'sum',
          'List.Min' => 'min',
          'List.Max' => 'max',
          'List.Count' => 'countListItems',
          'Table.RowCount' => 'countRows',
          _ => null,
        }
      : null;

  TransformArgument _scalar(MLiteral literal) =>
      ScalarTransformArgument(switch (literal.kind) {
        MLiteralKind.nullValue => const NullValue(),
        MLiteralKind.boolean => BooleanValue(literal.value as bool),
        MLiteralKind.number => _number(literal.value),
        MLiteralKind.text => TextValue(literal.value as String),
        MLiteralKind.date => _dateOnly(literal.value as MTemporalValue),
        MLiteralKind.datetime => DateTimeValue(
          _date(literal.value as MTemporalValue, true),
        ),
      });

  List<String> _stringList(MExpression expression) {
    if (expression is! MList || expression.values.isEmpty) {
      throw const TransformProtocolException('m.compileListRequired');
    }
    return <String>[
      for (final item in expression.values)
        if (item is MLiteral && item.kind == MLiteralKind.text)
          item.value as String
        else
          throw const TransformProtocolException('m.compileTextRequired'),
    ];
  }

  List<(String, String)> _pairs(MExpression expression) {
    if (expression is! MList || expression.values.isEmpty) {
      throw const TransformProtocolException('m.compilePairListRequired');
    }
    return <(String, String)>[
      for (final item in expression.values)
        if (item is MList &&
            item.values.length == 2 &&
            item.values[0] is MLiteral &&
            (item.values[0] as MLiteral).kind == MLiteralKind.text &&
            item.values[1] is MLiteral &&
            (item.values[1] as MLiteral).kind == MLiteralKind.text)
          (
            (item.values[0] as MLiteral).value as String,
            (item.values[1] as MLiteral).value as String,
          )
        else if (item is MList &&
            item.values.length == 2 &&
            item.values[0] is MLiteral &&
            (item.values[0] as MLiteral).kind == MLiteralKind.text &&
            item.values[1] is MIdentifier)
          (
            (item.values[0] as MLiteral).value as String,
            (item.values[1] as MIdentifier).name,
          )
        else
          throw const TransformProtocolException('m.compilePairInvalid'),
    ];
  }

  TransformArgument _predicate(MExpression expression) {
    switch (expression) {
      case MBinary(operator: 'and', :final left, :final right):
        return RecordTransformArgument({
          'op': _text('and'),
          'args': ListTransformArgument([_predicate(left), _predicate(right)]),
        });
      case MBinary(operator: 'or', :final left, :final right):
        return RecordTransformArgument({
          'op': _text('or'),
          'args': ListTransformArgument([_predicate(left), _predicate(right)]),
        });
      case MUnary(operator: 'not', :final operand):
        return RecordTransformArgument({
          'op': _text('not'),
          'arg': _predicate(operand),
        });
      case MBinary(
        :final operator,
        left: MFieldReference(:final name),
        right: MLiteral(:final kind, :final value),
      ):
        final columnId = _columnId(name);
        if (kind == MLiteralKind.nullValue && operator == '=') {
          return RecordTransformArgument({
            'op': _text('isNull'),
            'columnId': _text(columnId),
          });
        }
        if (kind == MLiteralKind.nullValue && operator == '<>') {
          return RecordTransformArgument({
            'op': _text('isNotNull'),
            'columnId': _text(columnId),
          });
        }
        final op = switch (operator) {
          '=' => 'eq',
          '<>' => 'ne',
          '<' => 'lt',
          '<=' => 'lte',
          '>' => 'gt',
          '>=' => 'gte',
          _ => throw const TransformProtocolException('m.compilePredicateOp'),
        };
        return RecordTransformArgument({
          'op': _text(op),
          'columnId': _text(columnId),
          'value': ScalarTransformArgument(_typedScalar(kind, value)),
        });
      default:
        throw const TransformProtocolException('m.compilePredicateUnsupported');
    }
  }

  TypedValue _typedScalar(MLiteralKind kind, Object? value) => switch (kind) {
    MLiteralKind.nullValue => const NullValue(),
    MLiteralKind.boolean => BooleanValue(value as bool),
    MLiteralKind.number => _number(value),
    MLiteralKind.text => TextValue(value as String),
    MLiteralKind.date => _dateOnly(value as MTemporalValue),
    MLiteralKind.datetime => DateTimeValue(
      _date(value as MTemporalValue, true),
    ),
  };

  List<TransformArgument> _scalarList(MList list) {
    return <TransformArgument>[
      for (final value in list.values)
        if (value is MLiteral)
          _scalar(value)
        else
          throw TransformProtocolException('m.compileScalarRequired'),
    ];
  }

  TypedValue _number(Object? value) {
    final text = value.toString();
    final integer = int.tryParse(text);
    if (integer != null) return IntegerValue(integer);
    if (!RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(text)) {
      throw const TransformProtocolException('m.compileNumberInvalid');
    }
    return DecimalValue(text);
  }

  DateTime _date(MTemporalValue value, bool hasTime) {
    final parts = value.parts;
    return DateTime.utc(
      parts[0],
      parts[1],
      parts[2],
      hasTime ? parts[3] : 0,
      hasTime ? parts[4] : 0,
      hasTime ? parts[5] : 0,
    );
  }

  DateOnlyValue _dateOnly(MTemporalValue value) {
    final parts = value.parts;
    return DateOnlyValue(
      '${parts[0].toString().padLeft(4, '0')}-'
      '${parts[1].toString().padLeft(2, '0')}-'
      '${parts[2].toString().padLeft(2, '0')}',
    );
  }

  TransformArgument _text(String value) =>
      ScalarTransformArgument(TextValue(value));

  TransformArgument _boolean(bool value) =>
      ScalarTransformArgument(BooleanValue(value));

  TransformArgument _integer(int value) =>
      ScalarTransformArgument(IntegerValue(value));

  TransformArgument _null() => const ScalarTransformArgument(NullValue());

  TransformArgument _textList(List<String> values) =>
      ListTransformArgument(values.map(_text));
  String _derivedStepId(
    String name,
    String suffix,
    Map<String, TransformInputRef> refs,
    Set<String> reservedBindingNames,
  ) {
    final prefix = name.length > 200 ? name.substring(0, 200) : name;
    var candidate = 'm_${prefix}_$suffix';
    var sequence = 2;
    while (refs.containsKey(candidate) ||
        reservedBindingNames.contains(candidate)) {
      candidate = 'm_${prefix}_${suffix}_$sequence';
      sequence++;
    }
    return candidate;
  }
}
