import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'format_configuration.dart';
import 'format_exception.dart';
import 'typed_format_support.dart';

/// Formats typed result values for display only; it never rewrites source data.
final class TypedValueFormatter {
  const TypedValueFormatter();

  String format(TypedValue value, FormatConfiguration configuration) {
    if (value is NullValue) return configuration.nullDisplay;
    return switch (configuration.kind) {
      FieldFormatKind.general => _general(value, configuration),
      FieldFormatKind.text => _text(value),
      FieldFormatKind.number => _number(value, configuration),
      FieldFormatKind.currency => _currency(value, configuration),
      FieldFormatKind.percent => _percent(value, configuration),
      FieldFormatKind.date => _date(value, configuration),
    };
  }

  String _general(TypedValue value, FormatConfiguration config) {
    return switch (value) {
      BooleanValue(:final value) => value ? 'True' : 'False',
      IntegerValue(:final value) => formatDecimalText(value.toString(), config),
      DecimalValue(:final value) => formatDecimalText(value, config),
      TextValue(:final value) => value,
      DateTimeValue(:final value) => formatDateText(
        value,
        config,
        DateFormatStyle.isoDate,
      ),
      DateOnlyValue(:final value) => formatDateText(
        DateTime.utc(
          int.parse(value.substring(0, 4)),
          int.parse(value.substring(5, 7)),
          int.parse(value.substring(8, 10)),
        ),
        config,
        DateFormatStyle.isoDate,
      ),
      TimeOnlyValue(:final value) => localizeDigits(value, config.locale),
      BinaryValue() => throw const FormatSpecException(
        'Binary values cannot be rendered as a table cell.',
      ),
      NullValue() => config.nullDisplay,
    };
  }

  String _text(TypedValue value) {
    if (value case TextValue(:final value)) return value;
    throw const FormatSpecException('Text format requires a text value.');
  }

  String _number(TypedValue value, FormatConfiguration config) {
    final raw = switch (value) {
      IntegerValue(:final value) => value.toString(),
      DecimalValue(:final value) => value,
      _ => throw const FormatSpecException(
        'Number format requires an integer or decimal value.',
      ),
    };
    return formatDecimalText(raw, config);
  }

  String _currency(TypedValue value, FormatConfiguration config) {
    final code = config.currencyCode;
    if (code == null) {
      throw const FormatSpecException('Currency format has no currency code.');
    }
    final formattedAmount = _number(value, config);
    // Keep the sign ahead of a prefixed currency symbol. Concatenating the
    // symbol directly with a signed amount yields the misleading "$-12".
    final isNegative = formattedAmount.startsWith('-');
    final amount = isNegative
        ? formattedAmount.substring(1)
        : formattedAmount;
    final token = config.currencyDisplay == CurrencyDisplay.code
        ? code
        : currencySymbol(code);
    final separator = config.currencyDisplay == CurrencyDisplay.code
        ? '\u00a0'
        : '';
    final suffixCurrency = config.locale.tag == 'de-DE' ||
        config.locale.tag == 'fr-FR' ||
        config.locale.tag == 'ar-EG';
    if (suffixCurrency) {
      return (isNegative ? '-' : '') + amount + separator + token;
    }
    return (isNegative ? '-' : '') + token + separator + amount;
  }

  String _percent(TypedValue value, FormatConfiguration config) {
    final raw = switch (value) {
      IntegerValue(:final value) => value.toString(),
      DecimalValue(:final value) => value,
      _ => throw const FormatSpecException(
        'Percent format requires an integer or decimal value.',
      ),
    };
    return formatDecimalText(shiftDecimalText(raw, 2), config) +
        config.locale.percentSymbol;
  }

  String _date(TypedValue value, FormatConfiguration config) {
    if (value case DateTimeValue(:final value)) {
      return formatDateText(value, config, config.dateStyle);
    }
    if (value case DateOnlyValue(:final value)) {
      return formatDateText(
        DateTime.utc(
          int.parse(value.substring(0, 4)),
          int.parse(value.substring(5, 7)),
          int.parse(value.substring(8, 10)),
        ),
        config,
        config.dateStyle,
      );
    }
    throw const FormatSpecException('Date format requires a date-time value.');
  }
}
