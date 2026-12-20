import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_types.dart';

/// Strict ISO-8601 datetime parsing with an explicit UTC offset.
abstract final class BasicDateTime {
  static DateOnlyValue parseDateOnly(String value) {
    try {
      return DateOnlyValue(value);
    } on ArgumentError {
      throw const BasicOperatorFailure('conversion_invalid_value');
    }
  }

  static TimeOnlyValue parseTimeOnly(String value) {
    try {
      return TimeOnlyValue(value);
    } on ArgumentError {
      throw const BasicOperatorFailure('conversion_invalid_value');
    }
  }

  static DateTime parseIso8601(String value) {
    final strictIso = RegExp(
      r'^(\d{4})-(\d\d)-(\d\d)[Tt](\d\d):(\d\d):(\d\d)(?:\.\d+)?(Z|[+-](\d\d):(\d\d))$',
    );
    final match = strictIso.firstMatch(value);
    if (match == null) {
      throw const BasicOperatorFailure('conversion_invalid_value');
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);
    final offsetHour = int.tryParse(match.group(8) ?? '0') ?? 0;
    final offsetMinute = int.tryParse(match.group(9) ?? '0') ?? 0;
    final calendarDate = DateTime.utc(year, month, day);
    if (calendarDate.year != year ||
        calendarDate.month != month ||
        calendarDate.day != day ||
        hour > 23 ||
        minute > 59 ||
        second > 59 ||
        offsetHour > 14 ||
        offsetMinute > 59 ||
        (offsetHour == 14 && offsetMinute != 0)) {
      throw const BasicOperatorFailure('conversion_invalid_value');
    }
    final date = DateTime.tryParse(value);
    if (date == null) {
      throw const BasicOperatorFailure('conversion_invalid_value');
    }
    return date.toUtc();
  }
}
