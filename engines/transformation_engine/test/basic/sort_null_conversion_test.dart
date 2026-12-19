import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/basic/basic_error_side_channel.dart';
import '../../lib/src/basic/basic_filter_sort.dart';
import '../../lib/src/basic/basic_null_conversion.dart';
import '../../lib/src/basic/basic_type_conversion.dart';
import '../../lib/src/basic/basic_types.dart';
import 'support.dart';

void main() {
  group('AC-F021 stable sort', () {
    test('sorts multiple keys, explicit nulls and stable ties', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'group', name: 'Group', logicalType: 'text'),
          QueryColumn(id: 'value', name: 'Value', logicalType: 'integer'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('b'), IntegerValue(1)],
          <TypedValue>[TextValue('a'), NullValue()],
          <TypedValue>[TextValue('a'), IntegerValue(2)],
          <TypedValue>[TextValue('a'), IntegerValue(2)],
        ],
      );
      final output = BasicFilterSort.sortRows(
        input: input,
        keys: const <BasicSortKey>[
          BasicSortKey(columnId: 'group', ascending: true, nullsFirst: false),
          BasicSortKey(columnId: 'value', ascending: false, nullsFirst: false),
        ],
        context: context(),
      );
      expect(output.rows, const <List<TypedValue>>[
        <TypedValue>[TextValue('a'), IntegerValue(2)],
        <TypedValue>[TextValue('a'), IntegerValue(2)],
        <TypedValue>[TextValue('a'), NullValue()],
        <TypedValue>[TextValue('b'), IntegerValue(1)],
      ]);
      expect(input.rows.first.first, const TextValue('b'));
    });

    test('rejects boolean ordering', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'flag', name: 'Flag', logicalType: 'boolean'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[BooleanValue(false)],
        ],
      );
      expect(
        () => BasicFilterSort.sortRows(
          input: input,
          keys: const <BasicSortKey>[
            BasicSortKey(columnId: 'flag', ascending: true, nullsFirst: true),
          ],
          context: context(),
        ),
        throwsA(isA<BasicOperatorFailure>()),
      );
    });

    test('keeps null placement explicit regardless of sort direction', () {
      final input = batch(
        columns: integerColumn,
        rows: const <List<TypedValue>>[
          <TypedValue>[IntegerValue(1)],
          <TypedValue>[NullValue()],
          <TypedValue>[IntegerValue(3)],
        ],
      );
      final descending = BasicFilterSort.sortRows(
        input: input,
        keys: const <BasicSortKey>[
          BasicSortKey(columnId: 'n', ascending: false, nullsFirst: true),
        ],
        context: context(),
      );
      expect(descending.rows, const <List<TypedValue>>[
        <TypedValue>[NullValue()],
        <TypedValue>[IntegerValue(3)],
        <TypedValue>[IntegerValue(1)],
      ]);

      final ascending = BasicFilterSort.sortRows(
        input: input,
        keys: const <BasicSortKey>[
          BasicSortKey(columnId: 'n', ascending: true, nullsFirst: true),
        ],
        context: context(),
      );
      expect(ascending.rows.first.single, const NullValue());
      expect(
        ascending.rows.skip(1).map((row) => row.single).toList(),
        const <TypedValue>[IntegerValue(1), IntegerValue(3)],
      );
    });
  });

  group('AC-F022 null handling', () {
    final input = batch(
      columns: integerColumn,
      rows: const <List<TypedValue>>[
        <TypedValue>[NullValue()],
        <TypedValue>[IntegerValue(0)],
        <TypedValue>[IntegerValue(3)],
      ],
    );
    test('replaces only null, keeping zero distinct', () {
      final output = BasicNullConversion.replaceNulls(
        input: input,
        columnIds: const <String>['n'],
        replacement: const IntegerValue(7),
        context: context(),
      );
      expect(output.rows, const <List<TypedValue>>[
        <TypedValue>[IntegerValue(7)],
        <TypedValue>[IntegerValue(0)],
        <TypedValue>[IntegerValue(3)],
      ]);
    });
    test('removes rows null in any selected column', () {
      final output = BasicNullConversion.removeRowsWithNulls(
        input: input,
        columnIds: const <String>['n'],
        context: context(),
      );
      expect(output.rows, const <List<TypedValue>>[
        <TypedValue>[IntegerValue(0)],
        <TypedValue>[IntegerValue(3)],
      ]);
    });

    test('preserves empty text independently from null', () {
      final textInput = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'text', name: 'Text', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[NullValue()],
          <TypedValue>[TextValue('')],
          <TypedValue>[TextValue('value')],
        ],
      );
      final output = BasicNullConversion.replaceNulls(
        input: textInput,
        columnIds: const <String>['text'],
        replacement: const TextValue('replacement'),
        context: context(),
      );
      expect(output.rows[0].single, const TextValue('replacement'));
      expect(output.rows[1].single, const TextValue(''));
      expect(output.rows[2].single, const TextValue('value'));
    });
  });

  group('AC-F023 strict conversion', () {
    test('preserves exact decimal text without binary floating point', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'amount', name: 'Amount', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('0.1000')],
        ],
      );
      final output = BasicTypeConversion.convert(
        input: input,
        conversions: const <BasicColumnConversion>[
          BasicColumnConversion(
            columnId: 'amount',
            targetType: 'decimal',
            precision: 5,
            scale: 4,
          ),
        ],
        context: context(),
      );
      expect(
        output.rows.single.single,
        isA<DecimalValue>().having((value) => value.value, 'value', '0.1'),
      );
      expect(output.columns.single.id, 'amount');
      expect(output.columns.single.logicalType, 'decimal');
    });

    test('surfaces invalid row without partial output or zero coercion', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'count', name: 'Count', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('12')],
          <TypedValue>[TextValue('bad')],
        ],
      );
      expect(
        () => BasicTypeConversion.convert(
          input: input,
          conversions: const <BasicColumnConversion>[
            BasicColumnConversion(columnId: 'count', targetType: 'integer'),
          ],
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>()
              .having(
                (failure) => failure.code,
                'code',
                'conversion_invalid_value',
              )
              .having((failure) => failure.rowIndex, 'rowIndex', 1),
        ),
      );
      expect(input.rows.last.single, const TextValue('bad'));
    });

    test('rejects precision loss instead of rounding', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'amount', name: 'Amount', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('1.235')],
        ],
      );
      expect(
        () => BasicTypeConversion.convert(
          input: input,
          conversions: const <BasicColumnConversion>[
            BasicColumnConversion(
              columnId: 'amount',
              targetType: 'decimal',
              precision: 4,
              scale: 2,
            ),
          ],
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>().having(
            (failure) => failure.code,
            'code',
            'conversion_precision_overflow',
          ),
        ),
      );
      expect(input.rows.single.single, const TextValue('1.235'));
    });

    test('rejects integers outside the exact portable range', () {
      final input = batch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'n', name: 'N', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('9007199254740992')],
        ],
      );
      expect(
        () => BasicTypeConversion.convert(
          input: input,
          conversions: const <BasicColumnConversion>[
            BasicColumnConversion(columnId: 'n', targetType: 'integer'),
          ],
          context: context(),
        ),
        throwsA(
          isA<BasicOperatorFailure>().having(
            (failure) => failure.code,
            'code',
            'conversion_precision_overflow',
          ),
        ),
      );
    });

    test(
      'converts strict booleans and offset datetimes while preserving null',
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

    test('rejects malformed boolean literals instead of coercing them', () {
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

    test('fails closed for unsupported date and time target values', () {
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
  });
}
