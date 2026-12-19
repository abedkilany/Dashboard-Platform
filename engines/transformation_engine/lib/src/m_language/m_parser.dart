import 'm_syntax.dart';
import 'm_token.dart';
import 'm_tokenizer.dart';

part 'm_parser_expressions.dart';
part 'm_parser_values.dart';
part 'm_parser_validation.dart';
part 'm_parser_state_helpers.dart';

/// Parses the bounded, approved subset of M. Parsing never evaluates source.
final class MParser {
  MParser({
    this.maxSourceBytes = 262144,
    this.maxTokens = 16384,
    this.maxTextBytes = 65536,
    this.maxNesting = 64,
    this.maxBindings = 256,
    Set<String> sourceNames = const {'Source'},
  }) : sourceNames = Set.unmodifiable(sourceNames);

  final int maxSourceBytes;
  final int maxTokens;
  final int maxTextBytes;
  final int maxNesting;
  final int maxBindings;
  final Set<String> sourceNames;

  static const _allowedTableFunctions = {
    'SelectColumns',
    'RenameColumns',
    'SelectRows',
    'SelectRowsWithErrors',
    'Profile',
    'Sort',
    'ReplaceValue',
    'TransformColumnTypes',
    'Distinct',
    'SplitColumn',
    'CombineColumns',
    'Group',
    'NestedJoin',
    'ExpandTableColumn',
    'Combine',
    'Pivot',
    'Unpivot',
  };

  MParseResult parse(String source) {
    try {
      final tokens = MTokenizer(
        source,
        maxSourceBytes: maxSourceBytes,
        maxTokens: maxTokens,
        maxTextBytes: maxTextBytes,
      ).scan();
      return MParseResult.success(
        _MParserState(
          tokens: tokens,
          maxNesting: maxNesting,
          maxBindings: maxBindings,
          sourceNames: sourceNames,
          allowedTableFunctions: _allowedTableFunctions,
        ).parseQuery(),
      );
    } on MTokenizationException catch (error) {
      return MParseResult.failure([error.diagnostic]);
    } on _MParseException catch (error) {
      return MParseResult.failure([error.diagnostic]);
    }
  }
}

final class _MParseException implements Exception {
  const _MParseException(this.diagnostic);
  final MParseDiagnostic diagnostic;
}

final class _MParserState extends _MParserStateBase
    with _MParserExpressions, _MParserValues, _MParserValidation {
  _MParserState({
    required super.tokens,
    required super.maxNesting,
    required super.maxBindings,
    required super.sourceNames,
    required super.allowedTableFunctions,
  });

  MQuery parseQuery() {
    _expectWord('let');
    final bindings = <MLetBinding>[];
    do {
      if (_knownBindings.length >= maxBindings) {
        _fail(
          'budget.bindingCount',
          'M query exceeds the binding limit.',
          _peek(),
        );
      }
      final name = _expectIdentifier();
      if (_knownBindings.contains(name.lexeme) ||
          sourceNames.contains(name.lexeme)) {
        _fail('syntax.duplicateBinding', 'Binding name is repeated.', name);
      }
      _expectSymbol('=');
      final value = _parseExpression();
      _validateExpressionShape(value);
      final span = _span(name, _previous);
      bindings.add(MLetBinding(name: name.lexeme, value: value, span: span));
      _knownBindings.add(name.lexeme);
      if (!_matchSymbol(',')) break;
    } while (true);
    _expectWord('in');
    final result = _parseExpression();
    _expectEnd();
    _validateExpressionShape(result);
    _validateReferences(bindings, result);
    return MQuery(bindings: bindings, result: result);
  }
}
