import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'currency_codes.dart';
import 'format_exception.dart';
import 'locale_profile.dart';

enum FieldFormatKind { general, number, currency, percent, date, text }

enum CurrencyDisplay { symbol, code }

enum DateFormatStyle { short, medium, long, isoDate }

/// Validated interpretation of the versioned D08 field-format payload.
final class FormatConfiguration {
  const FormatConfiguration({
    required this.kind,
    required this.locale,
    required this.nullDisplay,
    required this.minimumFractionDigits,
    required this.maximumFractionDigits,
    required this.grouping,
    required this.currencyCode,
    required this.currencyDisplay,
    required this.dateStyle,
    required this.includeTime,
  });

  factory FormatConfiguration.fromSpec(FormatSpec spec) {
    if (spec.schemaVersion != 1) {
      throw const FormatSpecException('Unsupported format schema version.');
    }
    final fields = spec.fields;
    _checkKeys(fields, const <String>{
      'kind',
      'locale',
      'nullDisplay',
      'number',
      'currency',
      'date',
    }, 'format');
    final kind = _enumValue(
      fields['kind'],
      FieldFormatKind.values,
      FieldFormatKind.general,
      'kind',
    );
    final locale = LocaleProfile.parse(fields['locale']);
    final nullDisplay = fields['nullDisplay'];
    if (nullDisplay != null &&
        (nullDisplay is! String || nullDisplay.isEmpty)) {
      throw const FormatSpecException('nullDisplay must be a nonempty string.');
    }

    final number = _map(fields['number'], 'number');
    _checkKeys(number, const <String>{
      'minimumFractionDigits',
      'maximumFractionDigits',
      'grouping',
      'rounding',
    }, 'number');
    final minimum = _int(
      number['minimumFractionDigits'],
      0,
      'minimumFractionDigits',
    );
    final maximum = _int(
      number['maximumFractionDigits'],
      2,
      'maximumFractionDigits',
    );
    if (minimum < 0 || maximum > 15 || minimum > maximum) {
      throw const FormatSpecException(
        'Fraction digits must satisfy 0 <= min <= max <= 15.',
      );
    }
    final groupingValue = number['grouping'];
    if (groupingValue != null && groupingValue is! bool) {
      throw const FormatSpecException('number.grouping must be a boolean.');
    }
    final rounding = number['rounding'];
    if (rounding != null && rounding != 'halfAwayFromZero') {
      throw const FormatSpecException(
        'Only halfAwayFromZero decimal rounding is supported.',
      );
    }

    final currency = _map(fields['currency'], 'currency');
    _checkKeys(currency, const <String>{'code', 'display'}, 'currency');
    final rawCode = currency['code'];
    final currencyCode = rawCode == null ? null : _currencyCode(rawCode);
    final currencyDisplay = _enumValue(
      currency['display'],
      CurrencyDisplay.values,
      CurrencyDisplay.symbol,
      'currency.display',
    );
    if (kind == FieldFormatKind.currency && currencyCode == null) {
      throw const FormatSpecException(
        'currency.code is required for currency format.',
      );
    }

    final date = _map(fields['date'], 'date');
    _checkKeys(date, const <String>{'style', 'includeTime'}, 'date');
    final dateStyle = _enumValue(
      date['style'],
      DateFormatStyle.values,
      DateFormatStyle.short,
      'date.style',
    );
    final includeTime = date['includeTime'];
    if (includeTime != null && includeTime is! bool) {
      throw const FormatSpecException('date.includeTime must be a boolean.');
    }

    return FormatConfiguration(
      kind: kind,
      locale: locale,
      nullDisplay: nullDisplay as String? ?? '—',
      minimumFractionDigits: minimum,
      maximumFractionDigits: maximum,
      grouping: groupingValue as bool? ?? true,
      currencyCode: currencyCode,
      currencyDisplay: currencyDisplay,
      dateStyle: dateStyle,
      includeTime: includeTime as bool? ?? false,
    );
  }

  final FieldFormatKind kind;
  final LocaleProfile locale;
  final String nullDisplay;
  final int minimumFractionDigits;
  final int maximumFractionDigits;
  final bool grouping;
  final String? currencyCode;
  final CurrencyDisplay currencyDisplay;
  final DateFormatStyle dateStyle;
  final bool includeTime;
}

T _enumValue<T extends Enum>(
  Object? value,
  List<T> values,
  T fallback,
  String field,
) {
  if (value == null) return fallback;
  if (value is! String) throw FormatSpecException('$field must be a string.');
  for (final candidate in values) {
    if (candidate.name == value) return candidate;
  }
  throw FormatSpecException('Unsupported $field value: $value.');
}

Map<String, Object?> _map(Object? value, String field) {
  if (value == null) return const <String, Object?>{};
  if (value is! Map) throw FormatSpecException('$field must be an object.');
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw FormatSpecException('$field keys must be strings.');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

void _checkKeys(
  Map<String, Object?> fields,
  Set<String> allowed,
  String label,
) {
  if (fields.keys.any((key) => !allowed.contains(key))) {
    throw FormatSpecException('Unsupported $label field.');
  }
}

int _int(Object? value, int fallback, String field) {
  if (value == null) return fallback;
  if (value is! int) throw FormatSpecException('$field must be an integer.');
  return value;
}

String _currencyCode(Object? value) {
  if (value is! String || !supportedCurrencyCodes.contains(value)) {
    throw const FormatSpecException(
      'currency.code must be an active ISO-4217 code.',
    );
  }
  return value;
}
