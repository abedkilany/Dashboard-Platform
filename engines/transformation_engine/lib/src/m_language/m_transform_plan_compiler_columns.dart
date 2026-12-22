part of 'm_transform_plan_compiler.dart';

typedef _MCompileColumn = ({String id, String name, String? type});

/// Carries the declared columns through each compiled binding. A removed
/// column is unavailable even if it still appears in the original input.
final class _MCompileColumns {
  _MCompileColumns(this.values) {
    if (values.map((column) => column.id).toSet().length != values.length ||
        values.map((column) => column.name).toSet().length != values.length) {
      throw const TransformProtocolException('m.compileDuplicateOutputColumn');
    }
  }

  final List<_MCompileColumn> values;

  _MCompileColumns after(TransformStep step) {
    final args = step.structuredArgs;
    final byId = {for (final column in values) column.id: column};
    List<_MCompileColumn> selected(String key) => [
      for (final id in _texts(args[key]!)) byId[id]!,
    ];

    switch (step.operator) {
      case 'selectColumns':
        return _MCompileColumns(selected('columnIds'));
      case 'renameColumns':
        final names = _fields(args['renames']!);
        return _MCompileColumns([
          for (final column in values)
            (
              id: column.id,
              name: switch (names[column.id]) {
                final name? => _textValue(name),
                null => column.name,
              },
              type: column.type,
            ),
        ]);
      case 'convertTypes':
        final types = {
          for (final item in _list(args['conversions']!))
            _textValue(_fields(item)['columnId']!): _textValue(
              _fields(item)['targetType']!,
            ),
        };
        return _MCompileColumns([
          for (final column in values)
            (
              id: column.id,
              name: column.name,
              type: types[column.id] ?? column.type,
            ),
        ]);
      case 'splitColumn':
        final removed = _textValue(args['sourceColumnId']!);
        return _MCompileColumns([
          ...values.where((column) => column.id != removed),
          ..._list(args['outputs']!).map(_output),
        ]);
      case 'combineColumns':
        final removed = _texts(args['sourceColumnIds']!).toSet();
        return _MCompileColumns([
          ...values.where((column) => !removed.contains(column.id)),
          _output(args['output']!),
        ]);
      case 'group':
        return _MCompileColumns([
          ...selected('keyColumnIds'),
          for (final aggregate in _list(args['aggregates']!))
            _output(_fields(aggregate)['output']!),
        ]);
      case 'unpivot':
        return _MCompileColumns([
          ...selected('keyColumnIds'),
          _output(args['attributeOutput']!),
          _output(args['valueOutput']!),
        ]);
      case 'pivot':
        final pivot = byId[_textValue(args['pivotColumnId']!)]!;
        final value = byId[_textValue(args['valueColumnId']!)]!;
        final aggregate = args['aggregate'];
        return _MCompileColumns([
          ...selected('keyColumnIds'),
          for (final item in _list(args['pivotValues']!))
            _pivotColumn(
              pivot,
              (item as ScalarTransformArgument).value,
              aggregate != null && _textValue(aggregate) == 'countValues'
                  ? 'integer'
                  : value.type,
            ),
        ]);
      default:
        return this;
    }
  }

  static _MCompileColumn _pivotColumn(
    _MCompileColumn pivot,
    TypedValue category,
    String? type,
  ) {
    final identity = AdvancedValueSemantics.valueIdentity(category);
    final name = AdvancedValueSemantics.displayValue(category);
    return (
      id: 'pivot:${pivot.id}:${base64Url.encode(utf8.encode(identity))}',
      name: '${pivot.name}=$name',
      type: type,
    );
  }

  static _MCompileColumn _output(TransformArgument argument) {
    final fields = _fields(argument);
    return (
      id: _textValue(fields['id']!),
      name: _textValue(fields['name']!),
      type: _textValue(fields['logicalType']!),
    );
  }

  static Map<String, TransformArgument> _fields(TransformArgument value) =>
      (value as RecordTransformArgument).fields;
  static List<TransformArgument> _list(TransformArgument value) =>
      (value as ListTransformArgument).values;
  static String _textValue(TransformArgument value) =>
      ((value as ScalarTransformArgument).value as TextValue).value;
  static Iterable<String> _texts(TransformArgument value) =>
      _list(value).map(_textValue);
}
