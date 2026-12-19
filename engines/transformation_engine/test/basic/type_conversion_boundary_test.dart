import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_error_side_channel.dart';
import '../../lib/src/basic/basic_type_conversion.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  test('F023 converts strict booleans and offset datetimes, preserving null', () {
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
  });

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

  test('F023 rejects date/time targets through both conversion paths', () {
    final input = batch(
      columns: const <QueryColumn>[
        QueryColumn(id: 'value', name: 'Value', logicalType: 'text'),
      ],
      rows: const <List<TypedValue>>[
        <TypedValue>[TextValue('2024-01-02')],
      ],
    );
    for (final targetType in <String>['date', 'time']) {
      final conversions = <BasicColumnConversion>[
        BasicColumnConversion(columnId: 'value', targetType: targetType),
      ];
      expect(
        () => BasicTypeConversion.convert(
          input: input,
          conversions: conversions,
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>().having(
            (failure) => failure.code,
            'code',
            'invalid_argument',
          ),
        ),
      );
      expect(input.columns.single.logicalType, 'text');
      expect(input.rows, const <List<TypedValue>>[
        <TypedValue>[TextValue('2024-01-02')],
      ]);

      expect(
        () => BasicTypeConversion.convertWithIssues(
          input: (batch: input, issues: const <BasicErrorIssue>[]),
          conversions: conversions,
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>().having(
            (failure) => failure.code,
            'code',
            'invalid_argument',
          ),
        ),
      );
      expect(input.columns.single.logicalType, 'text');
      expect(input.rows, const <List<TypedValue>>[
        <TypedValue>[TextValue('2024-01-02')],
      ]);
    }
  });
}
