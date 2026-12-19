import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/format/format_configuration.dart';
import 'package:dashboard_visualization_engine/src/format/format_exception.dart';
import 'package:dashboard_visualization_engine/src/format/typed_value_formatter.dart';
import 'package:test/test.dart';

FormatSpec spec({
  String kind = 'number',
  String locale = 'en-US',
  Map<String, Object?>? number,
  Map<String, Object?>? currency,
  Map<String, Object?>? date,
  String? nullDisplay,
}) {
  return FormatSpec(
    schemaVersion: 1,
    fields: <String, Object?>{
      'kind': kind,
      'locale': locale,
      if (number != null) 'number': number,
      if (currency != null) 'currency': currency,
      if (date != null) 'date': date,
      if (nullDisplay != null) 'nullDisplay': nullDisplay,
    },
  );
}

void main() {
  const formatter = TypedValueFormatter();

  group('typed value formatting', () {
    test('keeps null distinct from zero and accepts an explicit label', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(kind: 'number', nullDisplay: 'No value'),
      );

      expect(formatter.format(const NullValue(), configuration), 'No value');
      expect(formatter.format(const IntegerValue(0), configuration), '0');
    });

    test('rounds arbitrary precision decimal text without binary floats', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(
          number: <String, Object?>{
            'maximumFractionDigits': 2,
            'minimumFractionDigits': 2,
          },
        ),
      );

      expect(
        formatter.format(
          const DecimalValue('12345678901234567890.125'),
          configuration,
        ),
        '12,345,678,901,234,567,890.13',
      );
      expect(
        formatter.format(const DecimalValue('-1.005'), configuration),
        '-1.01',
      );
    });

    test('uses locale grouping and decimal separators deterministically', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(
          locale: 'de-DE',
          number: <String, Object?>{'maximumFractionDigits': 2},
        ),
      );

      expect(
        formatter.format(const DecimalValue('12345.6'), configuration),
        '12.345,6',
      );
    });

    test('formats currency with an explicit code and locale position', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(
          kind: 'currency',
          locale: 'de-DE',
          currency: <String, Object?>{'code': 'EUR', 'display': 'symbol'},
          number: <String, Object?>{'maximumFractionDigits': 2},
        ),
      );

      expect(
        formatter.format(const DecimalValue('12.5'), configuration),
        '12,5€',
      );
    });

    test('keeps negative signs before prefixed currency tokens', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(
          kind: 'currency',
          currency: <String, Object?>{'code': 'USD', 'display': 'symbol'},
          number: <String, Object?>{
            'minimumFractionDigits': 2,
            'maximumFractionDigits': 2,
          },
        ),
      );

      expect(
        formatter.format(const DecimalValue('-12.5'), configuration),
        '-\$12.50',
      );
      expect(
        formatter.format(const DecimalValue('-0.001'), configuration),
        '\$0.00',
      );
    });

    test('currency display leaves the typed decimal unchanged', () {
      final value = const DecimalValue('1234.50');
      final configuration = FormatConfiguration.fromSpec(
        spec(
          kind: 'currency',
          currency: <String, Object?>{'code': 'USD'},
          number: <String, Object?>{
            'minimumFractionDigits': 2,
            'maximumFractionDigits': 2,
          },
        ),
      );

      expect(formatter.format(value, configuration), '\$1,234.50');
      expect(value.value, '1234.50');
    });

    test('keeps negative signs ahead of suffix currency tokens', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(
          kind: 'currency',
          locale: 'de-DE',
          currency: <String, Object?>{'code': 'EUR', 'display': 'code'},
          number: <String, Object?>{'maximumFractionDigits': 2},
        ),
      );

      expect(
        formatter.format(const DecimalValue('-1234.5'), configuration),
        '-1.234,5\u00a0EUR',
      );
    });

    test('rejects decimal inputs beyond the presentation bound', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(kind: 'number'),
      );

      expect(
        () => formatter.format(
          DecimalValue(List<String>.filled(513, '9').join()),
          configuration,
        ),
        throwsA(isA<FormatSpecException>()),
      );
    });

    test('falls back to currency code when no approved symbol is known', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(
          kind: 'currency',
          currency: <String, Object?>{'code': 'VUV', 'display': 'symbol'},
        ),
      );

      expect(formatter.format(const IntegerValue(10), configuration), 'VUV10');
    });

    test('formats percent without changing the underlying value', () {
      final value = const DecimalValue('0.125');
      final configuration = FormatConfiguration.fromSpec(
        spec(
          kind: 'percent',
          number: <String, Object?>{
            'maximumFractionDigits': 1,
            'minimumFractionDigits': 1,
          },
        ),
      );

      expect(formatter.format(value, configuration), '12.5%');
      expect(value.value, '0.125');
    });

    test(
      'formats dates from their civil fields and localizes Arabic digits',
      () {
        final configuration = FormatConfiguration.fromSpec(
          spec(
            kind: 'date',
            locale: 'ar-EG',
            date: <String, Object?>{'style': 'isoDate'},
          ),
        );

        expect(
          formatter.format(
            DateTimeValue(DateTime.utc(2026, 12, 17)),
            configuration,
          ),
          '٢٠٢٦-١٢-١٧',
        );
      },
    );

    test('formats date-only values without timezone conversion', () {
      final configuration = FormatConfiguration.fromSpec(
        spec(kind: 'date', date: <String, Object?>{'style': 'isoDate'}),
      );
      expect(
        formatter.format(DateOnlyValue('2026-12-17'), configuration),
        '2026-12-17',
      );
    });

    test('rejects incompatible tagged values and invalid format fields', () {
      final number = FormatConfiguration.fromSpec(spec(kind: 'number'));
      expect(
        () => formatter.format(const TextValue('42'), number),
        throwsA(isA<FormatSpecException>()),
      );
      expect(
        () => FormatConfiguration.fromSpec(
          spec(
            number: <String, Object?>{
              'minimumFractionDigits': 3,
              'maximumFractionDigits': 2,
            },
          ),
        ),
        throwsA(isA<FormatSpecException>()),
      );
      expect(
        () => FormatConfiguration.fromSpec(spec(locale: 'zz-ZZ')),
        throwsA(isA<FormatSpecException>()),
      );
      expect(
        FormatConfiguration.fromSpec(spec(locale: 'en-CA')).locale.tag,
        'en-US',
      );
      expect(
        () => FormatConfiguration.fromSpec(
          FormatSpec(
            schemaVersion: 1,
            fields: <String, Object?>{'kind': 'number', 'unit': 'unknown'},
          ),
        ),
        throwsA(isA<FormatSpecException>()),
      );
      expect(
        () => FormatConfiguration.fromSpec(
          spec(number: <String, Object?>{'rounding': 'bankers'}),
        ),
        throwsA(isA<FormatSpecException>()),
      );
      expect(
        () => FormatConfiguration.fromSpec(
          spec(kind: 'currency', currency: <String, Object?>{'code': 'XYZ'}),
        ),
        throwsA(isA<FormatSpecException>()),
      );
    });
  });
}
