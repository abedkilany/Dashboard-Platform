import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_datetime.dart';
import 'basic_error_side_channel.dart';
import 'basic_types.dart';
import 'basic_validation.dart';

/// Exact scalar conversion with all-or-nothing row error handling.
abstract final class BasicTypeConversion {
  /// Converts as many cells as possible while retaining failures as masked
  /// values plus the exact W3-compatible side channel. This path must be used
  /// only by the error-aware structured dispatcher.
  static BasicErrorPage convertWithIssues({
    required BasicErrorPage input,
    required List<BasicColumnConversion> conversions,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    BasicValidation.checkInput(page.batch, context);
    if (conversions.isEmpty ||
        conversions.length > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final indexes = BasicValidation.columnIndexes(page.batch.columns);
    final targets = <int, BasicColumnConversion>{};
    for (final conversion in conversions) {
      BasicValidation.checkArgumentIds(<String>[
        conversion.columnId,
        conversion.targetType,
      ]);
      final index = indexes[conversion.columnId];
      if (index == null) {
        throw BasicOperatorFailure(
          'unknown_column',
          columnId: conversion.columnId,
        );
      }
      if (targets.containsKey(index)) {
        throw BasicOperatorFailure(
          'duplicate_column',
          columnId: conversion.columnId,
        );
      }
      _validateTarget(conversion);
      targets[index] = conversion;
    }

    final existingIssues = BasicErrorSideChannel.toBasicIssues(page);
    final issueCoordinates = <String>{
      for (final issue in existingIssues) '${issue.rowIndex}:${issue.columnId}',
    };
    final issues = <BasicRowIssue>[...existingIssues];
    final rows = <List<TypedValue>>[];
    for (var rowIndex = 0; rowIndex < page.batch.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      final row = List<TypedValue>.of(page.batch.rows[rowIndex]);
      for (final entry in targets.entries) {
        final conversion = entry.value;
        final coordinate = '$rowIndex:${conversion.columnId}';
        if (issueCoordinates.contains(coordinate)) continue;
        try {
          row[entry.key] = _convert(row[entry.key], conversion);
        } on BasicOperatorFailure catch (failure) {
          row[entry.key] = const NullValue();
          issueCoordinates.add(coordinate);
          if (issues.length >= BasicErrorSideChannel.maxIssuesPerPage) {
            throw const BasicOperatorFailure(
              'error_side_channel_limit_exceeded',
            );
          }
          issues.add(
            BasicRowIssue(
              rowIndex: rowIndex,
              columnId: conversion.columnId,
              code: failure.code,
            ),
          );
        }
      }
      rows.add(row);
    }
    final columns = <QueryColumn>[
      for (var index = 0; index < page.batch.columns.length; index++)
        QueryColumn(
          id: page.batch.columns[index].id,
          name: page.batch.columns[index].name,
          logicalType:
              targets[index]?.targetType ??
              page.batch.columns[index].logicalType,
          nullable: page.batch.columns[index].nullable,
        ),
    ];
    final result = QueryBatch(
      columns: columns,
      rows: rows,
      continuation: page.batch.continuation,
      partial: page.batch.partial,
      warnings: page.batch.warnings,
    );
    BasicValidation.checkInput(result, context);
    return BasicErrorSideChannel.fromBasicIssues(
      result,
      issues,
      context: context,
    );
  }

  static QueryBatch convert({
    required QueryBatch input,
    required List<BasicColumnConversion> conversions,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    if (conversions.isEmpty ||
        conversions.length > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final indexes = BasicValidation.columnIndexes(input.columns);
    final targets = <int, BasicColumnConversion>{};
    for (final conversion in conversions) {
      BasicValidation.checkArgumentIds(<String>[
        conversion.columnId,
        conversion.targetType,
      ]);
      final index = indexes[conversion.columnId];
      if (index == null) {
        throw BasicOperatorFailure(
          'unknown_column',
          columnId: conversion.columnId,
        );
      }
      if (targets.containsKey(index)) {
        throw BasicOperatorFailure(
          'duplicate_column',
          columnId: conversion.columnId,
        );
      }
      _validateTarget(conversion);
      targets[index] = conversion;
    }

    final rows = <List<TypedValue>>[];
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      final row = List<TypedValue>.of(input.rows[rowIndex]);
      for (final entry in targets.entries) {
        try {
          row[entry.key] = _convert(row[entry.key], entry.value);
        } on BasicOperatorFailure catch (failure) {
          throw BasicOperatorFailure(
            failure.code,
            rowIndex: rowIndex,
            columnId: entry.value.columnId,
          );
        }
      }
      rows.add(row);
    }
    final columns = <QueryColumn>[
      for (var index = 0; index < input.columns.length; index++)
        QueryColumn(
          id: input.columns[index].id,
          name: input.columns[index].name,
          logicalType:
              targets[index]?.targetType ?? input.columns[index].logicalType,
          nullable: input.columns[index].nullable,
        ),
    ];
    final result = QueryBatch(
      columns: columns,
      rows: rows,
      continuation: input.continuation,
      partial: input.partial,
      warnings: input.warnings,
    );
    BasicValidation.checkInput(result, context);
    return result;
  }

  static void _validateTarget(BasicColumnConversion conversion) {
    const targets = <String>{
      'text',
      'boolean',
      'integer',
      'decimal',
      'datetime',
      'date',
      'time',
    };
    if (!targets.contains(conversion.targetType)) {
      throw BasicOperatorFailure(
        'invalid_argument',
        columnId: conversion.columnId,
      );
    }
    if (conversion.targetType != 'decimal') {
      if (conversion.precision != null || conversion.scale != null) {
        throw BasicOperatorFailure(
          'invalid_argument',
          columnId: conversion.columnId,
        );
      }
      return;
    }
    if ((conversion.precision == null) != (conversion.scale == null)) {
      throw BasicOperatorFailure(
        'invalid_argument',
        columnId: conversion.columnId,
      );
    }
    final precision = conversion.precision ?? 38;
    final scale = conversion.scale ?? 38;
    if (precision < 1 || precision > 38 || scale < 0 || scale > precision) {
      throw BasicOperatorFailure(
        'invalid_argument',
        columnId: conversion.columnId,
      );
    }
  }

  static TypedValue _convert(
    TypedValue source,
    BasicColumnConversion conversion,
  ) {
    if (source is NullValue) return source;
    switch (conversion.targetType) {
      case 'text':
        return switch (source) {
          TextValue() => source,
          BooleanValue(:final value) => TextValue(value.toString()),
          IntegerValue(:final value) => TextValue(value.toString()),
          DecimalValue(:final value) => TextValue(
            BasicValidation.canonicalDecimal(value),
          ),
          DateTimeValue(:final value) => TextValue(
            value.toUtc().toIso8601String(),
          ),
          DateOnlyValue(:final value) => TextValue(value),
          TimeOnlyValue(:final value) => TextValue(value),
          _ => throw const BasicOperatorFailure('conversion_invalid_value'),
        };
      case 'boolean':
        if (source is BooleanValue) return source;
        if (source is TextValue &&
            (source.value == 'true' || source.value == 'false')) {
          return BooleanValue(source.value == 'true');
        }
        throw const BasicOperatorFailure('conversion_invalid_value');
      case 'integer':
        if (source is IntegerValue) return source;
        if (source is TextValue &&
            RegExp(r'^[+-]?(0|[1-9][0-9]*)$').hasMatch(source.value)) {
          return IntegerValue(
            BasicValidation.parsePortableInteger(source.value),
          );
        }
        if (source is DecimalValue) {
          final decimal = BasicValidation.decimal(source);
          if (decimal.scale == 0) {
            return IntegerValue(
              BasicValidation.parsePortableInteger(
                decimal.coefficient.toString(),
              ),
            );
          }
        }
        throw const BasicOperatorFailure('conversion_invalid_value');
      case 'decimal':
        final decimalText = switch (source) {
          IntegerValue(:final value) => value.toString(),
          DecimalValue(:final value) => value,
          TextValue(:final value) => value,
          _ => throw const BasicOperatorFailure('conversion_invalid_value'),
        };
        final parsed = BasicValidation.parseDecimal(decimalText);
        final precision = conversion.precision ?? 38;
        final scale = conversion.scale ?? 38;
        if (parsed.scale > scale) {
          throw const BasicOperatorFailure('conversion_precision_overflow');
        }
        final integerDigits =
            (parsed.coefficient.abs() ~/ BigInt.from(10).pow(parsed.scale))
                .toString()
                .replaceFirst(RegExp(r'^0+$'), '')
                .length;
        if (integerDigits + parsed.scale > precision) {
          throw const BasicOperatorFailure('conversion_precision_overflow');
        }
        return DecimalValue(parsed.toString());
      case 'datetime':
        if (source is DateTimeValue) return DateTimeValue(source.value.toUtc());
        if (source is TextValue) {
          return DateTimeValue(BasicDateTime.parseIso8601(source.value));
        }
        throw const BasicOperatorFailure('conversion_invalid_value');
      case 'date':
        if (source is DateOnlyValue) return source;
        if (source is TextValue) {
          return BasicDateTime.parseDateOnly(source.value);
        }
        throw const BasicOperatorFailure('conversion_invalid_value');
      case 'time':
        if (source is TimeOnlyValue) return source;
        if (source is TextValue) {
          return BasicDateTime.parseTimeOnly(source.value);
        }
        throw const BasicOperatorFailure('conversion_invalid_value');
      default:
        throw const BasicOperatorFailure('invalid_argument');
    }
  }
}
