import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_error_side_channel.dart';
import '../../lib/src/basic/basic_type_conversion.dart';
import '../../lib/src/basic/basic_types.dart';
import '../../lib/src/basic/basic_validation.dart';
import 'support.dart';

void main() {
  test(
    'F023 converts strict booleans and offset datetimes, preserving null',
    () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'flag', name: 'Flag', logicalType: 'text'),
          QueryColumn(id: 'stamp', name: 'Stamp', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[
            TextValue('false'),
            TextValue('2024-01-02T03:04:05+02:00'),
          ],
          <TypedValue>[NullValue(), NullValue()],
        ],
      );
      final output = BasicTypeConversion.convert(
        input: input,
        conversions: const <BasicColumnConversion>[
          BasicColumnConversion(columnId: 'flag', targetType: 'boolean'),
          BasicColumnConversion(columnId: 'stamp', targetType: 'datetime'),
        ],
        context: context(),
      );
      expect(
        output.rows[0][0],
        isA<BooleanValue>().having((value) => value.value, 'value', false),
      );
      expect(
        output.rows[0][1],
        isA<DateTimeValue>().having(
          (value) => value.value,
          'value',
          DateTime.utc(2024, 1, 2, 1, 4, 5),
        ),
      );
      expect(output.rows[1], const <TypedValue>[NullValue(), NullValue()]);
    },
  );

  test('F023 rejects malformed boolean literals without coercion', () {
    final input = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'flag', name: 'Flag', logicalType: 'text'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('TRUE')],
      ],
    );
    expect(
      () => BasicTypeConversion.convert(
        input: input,
        conversions: const <BasicColumnConversion>[
          BasicColumnConversion(columnId: 'flag', targetType: 'boolean'),
        ],
        context: context(),
      ),
      throwsA(isA<BasicOperatorFailure>()),
    );
  });

  test('F023 preserves date-only and nine-digit time-only values', () {
    final input = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'date', name: 'Date', logicalType: 'text'),
        QueryColumn(id: 'time', name: 'Time', logicalType: 'text'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('2024-01-02'), TextValue('23:59:59.123456789')],
      ],
    );
    final conversions = const <BasicColumnConversion>[
      BasicColumnConversion(columnId: 'date', targetType: 'date'),
      BasicColumnConversion(columnId: 'time', targetType: 'time'),
    ];
    final output = BasicTypeConversion.convert(
      input: input,
      conversions: conversions,
      context: context(),
    );
    expect(output.columns.map((column) => column.logicalType), [
      'date',
      'time',
    ]);
    expect(output.rows.single[0], DateOnlyValue('2024-01-02'));
    expect(output.rows.single[1], TimeOnlyValue('23:59:59.123456789'));
    expect(input.rows.single, const [
      TextValue('2024-01-02'),
      TextValue('23:59:59.123456789'),
    ]);

    final withIssues = BasicTypeConversion.convertWithIssues(
      input: (batch: input, issues: const <BasicErrorIssue>[]),
      conversions: conversions,
      context: context(),
    );
    expect(withIssues.batch.rows.single, output.rows.single);
    expect(withIssues.issues, isEmpty);
  });

  test('F023 rejects implicit timezone and date/time coercions', () {
    for (final invalid in <(String, String)>[
      ('date', '2024-02-30'),
      ('date', '2024-01-02T00:00:00Z'),
      ('time', '24:00:00'),
      ('time', '12:00:00+02:00'),
      ('time', '12:00:00.1234567890'),
    ]) {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'value', name: 'Value', logicalType: 'text'),
        ],
        rows: <List<TypedValue>>[
          <TypedValue>[TextValue(invalid.$2)],
        ],
      );
      expect(
        () => BasicTypeConversion.convert(
          input: input,
          conversions: <BasicColumnConversion>[
            BasicColumnConversion(columnId: 'value', targetType: invalid.$1),
          ],
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    }

    final instant = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'instant', name: 'Instant', logicalType: 'datetime'),
      ],
      rows: <List<TypedValue>>[
        <TypedValue>[DateTimeValue(DateTime.utc(2024, 1, 2))],
      ],
    );
    for (final target in const ['date', 'time']) {
      expect(
        () => BasicTypeConversion.convert(
          input: instant,
          conversions: [
            BasicColumnConversion(columnId: 'instant', targetType: target),
          ],
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    }
  });

  test('F023 compares civil dates and times independently of timezone', () {
    expect(
      BasicValidation.compare(
        DateOnlyValue('2024-01-02'),
        DateOnlyValue('2024-01-03'),
      ),
      lessThan(0),
    );
    expect(
      BasicValidation.compare(
        TimeOnlyValue('12:00:00.1'),
        TimeOnlyValue('12:00:00.100000000'),
      ),
      0,
    );
    expect(
      BasicValidation.identity(TimeOnlyValue('12:00:00.1')),
      BasicValidation.identity(TimeOnlyValue('12:00:00.100000000')),
    );
  });
}
