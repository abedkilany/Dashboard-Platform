part of 'm_parser.dart';

mixin _MParserValues on _MParserStateBase {
  MExpression _parseDate(bool hasTime, MToken start) {
    _expectSymbol('(');
    final values = <int>[_integerLiteral()];
    final count = hasTime ? 6 : 3;
    while (values.length < count) {
      _expectSymbol(',');
      values.add(_integerLiteral());
    }
    final end = _expectSymbol(')');
    final valid = hasTime ? _validDateTime(values) : _validDate(values);
    if (!valid) {
      _fail(
        'literal.invalidDate',
        'Date literal components are out of range.',
        start,
      );
    }
    return MLiteral(
      span: _span(start, end),
      value: MTemporalValue(values),
      kind: hasTime ? MLiteralKind.datetime : MLiteralKind.date,
    );
  }

  int _integerLiteral() {
    final token = _expect(
      MTokenKind.number,
      'Expected an integer date component.',
    );
    final value = int.tryParse(token.lexeme);
    if (value == null) {
      _fail('literal.invalidDate', 'Date components must be integers.', token);
    }
    return value;
  }

  bool _validDate(List<int> value) {
    if (value.length != 3 ||
        value[1] < 1 ||
        value[1] > 12 ||
        value[2] < 1 ||
        value[2] > 31)
      return false;
    final date = DateTime.utc(value[0], value[1], value[2]);
    return date.year == value[0] &&
        date.month == value[1] &&
        date.day == value[2];
  }

  bool _validDateTime(List<int> value) =>
      _validDate(value.take(3).toList()) &&
      value[3] >= 0 &&
      value[3] <= 23 &&
      value[4] >= 0 &&
      value[4] <= 59 &&
      value[5] >= 0 &&
      value[5] <= 59;

  MExpression _parseList(MToken start) {
    final values = <MExpression>[];
    if (!_checkSymbol('}')) {
      do {
        if (values.length >= 256) {
          _fail(
            'budget.collectionCount',
            'M list exceeds the item limit.',
            _peek(),
          );
        }
        values.add(_nested(_parseExpression));
      } while (_matchSymbol(','));
    }
    final end = _expectSymbol('}');
    return MList(span: _span(start, end), values: values);
  }

  MExpression _parseRecordOrField(MToken start) {
    if (_peek().kind == MTokenKind.identifier && !_checkSymbolAt(1, '=')) {
      final field = _advance();
      final end = _expectSymbol(']');
      return MFieldReference(span: _span(start, end), name: field.lexeme);
    }
    final fields = <MRecordField>[];
    final names = <String>{};
    if (!_checkSymbol(']')) {
      do {
        final name = _expectIdentifier();
        if (!names.add(name.lexeme)) {
          _fail(
            'syntax.duplicateRecordField',
            'Record field name is repeated.',
            name,
          );
        }
        _expectSymbol('=');
        final value = _nested(_parseExpression);
        fields.add(
          MRecordField(
            name: name.lexeme,
            value: value,
            span: _span(name, _previous),
          ),
        );
      } while (_matchSymbol(','));
    }
    final end = _expectSymbol(']');
    return MRecord(span: _span(start, end), fields: fields);
  }

  MExpression _parseTableCall(MToken table) {
    _expectSymbol('.');
    final function = _expectIdentifier();
    if (!allowedTableFunctions.contains(function.lexeme)) {
      _fail(
        'operator.unsupported',
        'Table function is outside the approved subset.',
        function,
      );
    }
    _expectSymbol('(');
    final args = <MExpression>[];
    if (!_checkSymbol(')')) {
      do {
        if (args.length >= 64) {
          _fail(
            'budget.argumentCount',
            'Table call exceeds the argument limit.',
            _peek(),
          );
        }
        args.add(_nested(_parseExpression));
      } while (_matchSymbol(','));
    }
    final end = _expectSymbol(')');
    if (function.lexeme == 'SelectRows' &&
        (args.length != 2 || args[1] is! MEach)) {
      _fail(
        'operator.argumentType',
        'SelectRows requires an input and one supported each predicate.',
        function,
      );
    }
    if (function.lexeme != 'SelectRows' &&
        function.lexeme != 'Group' &&
        args.any((arg) => arg is MEach)) {
      _fail(
        'operator.argumentType',
        'each is only supported by SelectRows and bounded Group aggregates.',
        function,
      );
    }
    return MTableCall(
      span: _span(table, end),
      function: function.lexeme,
      args: args,
    );
  }
}
