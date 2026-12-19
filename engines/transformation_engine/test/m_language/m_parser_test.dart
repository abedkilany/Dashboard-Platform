// Authored Part A source tests; NOT RUN.
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_syntax.dart';
import 'package:test/test.dart';

void main() {
  group('MParser', () {
    test('parses ordered let bindings and one bounded each comparison', () {
      final result = MParser().parse('''
let
  SourceStep = Source,
  Filtered = Table.SelectRows(SourceStep, each [amount] >= 10.25)
in
  Filtered
''');

      expect(result.isSuccess, isTrue);
      final query = result.query!;
      expect(query.bindings.map((binding) => binding.name), [
        'SourceStep',
        'Filtered',
      ]);
      final call = query.bindings.last.value as MTableCall;
      expect(call.function, 'SelectRows');
      expect(call.args.last, isA<MEach>());
      final predicate = (call.args.last as MEach).body as MBinary;
      expect(predicate.operator, '>=');
      expect((predicate.left as MFieldReference).name, 'amount');
      expect((predicate.right as MLiteral).value, '10.25');
    });

    test('parses ordered lists, records and exact decimal lexemes', () {
      final result = MParser().parse(
        'let Columns = {"a", "b"}, Options = [Keep = 2.500] in Columns',
      );

      expect(result.isSuccess, isTrue);
      final list = result.query!.bindings.first.value as MList;
      expect(list.values.map((value) => (value as MLiteral).value), ['a', 'b']);
      final record = result.query!.bindings.last.value as MRecord;
      expect((record.fields.single.value as MLiteral).value, '2.500');
    });

    test('keeps signed decimal literals exact', () {
      final result = MParser().parse(
        'let SourceStep = Source, Filtered = Table.SelectRows(SourceStep, each [amount] < -10.25) in Filtered',
      );

      expect(result.isSuccess, isTrue);
      final call = result.query!.bindings.last.value as MTableCall;
      final predicate = (call.args.last as MEach).body as MBinary;
      expect((predicate.right as MLiteral).value, '-10.25');
    });

    test('rejects unknown table functions with a source location', () {
      const source =
          'let SourceStep = Source, Bad = Table.UnknownFunction(SourceStep) in Bad';
      final result = MParser().parse(source);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'operator.unsupported');
      expect(
        result.diagnostics.single.span.startOffset,
        source.indexOf('UnknownFunction'),
      );
      expect(result.diagnostics.single.span.line, 1);
      expect(result.diagnostics.single.span.column, greaterThan(1));
    });

    test('reports Unicode code-point offsets after astral text', () {
      const source =
          'let Caption = "🧭", SourceStep = Source, Bad = Table.UnknownFunction(SourceStep) in Bad';
      final result = MParser().parse(source);
      final expected = source
          .substring(0, source.indexOf('Table.UnknownFunction'))
          .runes
          .length;

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.span.startOffset, expected);
      expect(result.diagnostics.single.span.column, expected + 1);
    });

    test('rejects references to later steps', () {
      final result = MParser().parse(
        'let First = Second, Second = Source in Second',
      );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'name.unknownBinding');
    });

    test('rejects each outside SelectRows and compound predicate code', () {
      final outside = MParser().parse(
        'let Predicate = each [amount] > 1 in Predicate',
      );
      final compound = MParser().parse(
        'let SourceStep = Source, Bad = Table.SelectRows(SourceStep, each [amount] + 1 > 2) in Bad',
      );

      expect(outside.diagnostics.single.code, 'operator.unsupportedPredicate');
      expect(compound.diagnostics.single.code, 'operator.unsupportedPredicate');
      expect(compound.diagnostics.single.span.startOffset, greaterThan(0));
      expect(compound.diagnostics.single.span.line, 1);
      expect(compound.diagnostics.single.span.column, greaterThan(1));
    });

    test('rejects arbitrary member access', () {
      const source = 'let Step = File.Contents("secret.txt") in Step';
      final result = MParser().parse(source);

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'syntax.expectedToken');
      expect(
        result.diagnostics.single.span.startOffset,
        source.indexOf('('),
      );
      expect(result.diagnostics.single.span.line, 1);
      expect(result.diagnostics.single.span.column, greaterThan(1));
    });

    test('rejects duplicate bindings', () {
      final result = MParser().parse(
        'let Step = Source, Step = Source in Step',
      );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'syntax.duplicateBinding');
    });

    test('rejects unsupported exponent number notation', () {
      final result = MParser().parse('let Step = 1e3 in Step');

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'syntax.unsupportedNumber');
    });

    test('rejects non-canonical leading zeroes', () {
      final result = MParser().parse('let Step = 01.2 in Step');

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'syntax.nonCanonicalNumber');
    });

    test('rejects invalid date components without normalization', () {
      final result = MParser().parse('let Day = #date(2026, 2, 30) in Day');

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'literal.invalidDate');
    });

    test('enforces source byte budget before parsing', () {
      final result = MParser(maxSourceBytes: 8)
          .parse('let Long = Source in Long');

      expect(result.isSuccess, isFalse);
      expect(result.diagnostics.single.code, 'budget.sourceBytes');
    });
  });
}
