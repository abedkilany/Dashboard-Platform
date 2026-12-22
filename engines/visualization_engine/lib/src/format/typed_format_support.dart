import 'format_configuration.dart';
import 'format_exception.dart';
import 'locale_profile.dart';

String formatDecimalText(String raw, FormatConfiguration config) {
  final parts = _decimalParts(raw);
  final rounded = _round(parts, config.maximumFractionDigits);
  var fraction = rounded.fraction;
  while (fraction.length > config.minimumFractionDigits &&
      fraction.endsWith('0')) {
    fraction = fraction.substring(0, fraction.length - 1);
  }
  while (fraction.length < config.minimumFractionDigits) {
    fraction = fraction + '0';
  }

  var whole = rounded.whole;
  if (config.grouping) {
    final grouped = StringBuffer();
    for (var index = 0; index < whole.length; index++) {
      if (index > 0 && (whole.length - index) % 3 == 0) {
        grouped.write(config.locale.groupingSeparator);
      }
      grouped.write(whole[index]);
    }
    whole = grouped.toString();
  }
  final isNonZero = whole != '0' || fraction.contains(RegExp('[1-9]'));
  final sign = rounded.negative && isNonZero ? '-' : '';
  final result = fraction.isEmpty
      ? sign + whole
      : sign + whole + config.locale.decimalSeparator + fraction;
  return localizeDigits(result, config.locale);
}

String shiftDecimalText(String value, int places) {
  final parts = _decimalParts(value);
  final digits = parts.whole + parts.fraction;
  final newScale = parts.fraction.length - places;
  String whole;
  String fraction;
  if (newScale <= 0) {
    whole = digits + _zeros(-newScale);
    fraction = '';
  } else if (newScale >= digits.length) {
    whole = '0';
    fraction = _zeros(newScale - digits.length) + digits;
  } else {
    whole = digits.substring(0, digits.length - newScale);
    fraction = digits.substring(digits.length - newScale);
  }
  whole = whole.replaceFirst(RegExp(r'^0+(?=[0-9])'), '');
  if (whole.isEmpty) whole = '0';
  final sign = parts.negative ? '-' : '';
  return fraction.isEmpty ? sign + whole : sign + whole + '.' + fraction;
}

String formatDateText(
  DateTime value,
  FormatConfiguration config,
  DateFormatStyle style,
) {
  final year = value.year.toString().padLeft(4, '0');
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  late final String date;
  switch (style) {
    case DateFormatStyle.isoDate:
      date = year + '-' + month + '-' + day;
    case DateFormatStyle.short:
      if (config.locale.tag == 'en-US') {
        date =
            value.month.toString() +
            '/' +
            value.day.toString() +
            '/' +
            (value.year % 100).toString().padLeft(2, '0');
      } else if (config.locale.tag == 'ar-EG') {
        date = day + '/' + month + '/' + year;
      } else if (config.locale.tag == 'de-DE') {
        date = day + '.' + month + '.' + year;
      } else {
        date = day + '/' + month + '/' + year;
      }
    case DateFormatStyle.medium:
      date = day + ' ' + config.locale.monthNames[value.month - 1] + ' ' + year;
    case DateFormatStyle.long:
      if (config.locale.tag == 'en-US' || config.locale.tag == 'en-GB') {
        date =
            config.locale.monthNames[value.month - 1] +
            ' ' +
            value.day.toString() +
            ', ' +
            year;
      } else {
        date =
            day + ' ' + config.locale.monthNames[value.month - 1] + ' ' + year;
      }
  }
  if (!config.includeTime) return localizeDigits(date, config.locale);
  final hour = value.hour.toString().padLeft(2, '0');
  final minute = value.minute.toString().padLeft(2, '0');
  final seconds = value.second == 0
      ? ''
      : ':' + value.second.toString().padLeft(2, '0');
  return localizeDigits(
    date + ' ' + hour + ':' + minute + seconds,
    config.locale,
  );
}

String currencySymbol(String code) {
  const symbols = <String, String>{
    'USD': r'$',
    'EUR': '€',
    'GBP': '£',
    'JPY': '¥',
    'CAD': r'CA$',
    'AUD': r'AU$',
    'EGP': 'ج.م.',
    'INR': '₹',
    'CHF': 'CHF',
  };
  return symbols[code] ?? code;
}

String localizeDigits(String value, LocaleProfile locale) {
  if (!locale.useArabicDigits) return value;
  const digits = <String>['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
  return value.replaceAllMapped(RegExp(r'[0-9]'), (match) {
    return digits[int.parse(match[0]!)];
  });
}

({String whole, String fraction, bool negative}) _decimalParts(String raw) {
  if (raw.length > 512) {
    throw const FormatSpecException('Decimal value exceeds 512 characters.');
  }
  if (!RegExp(r'^[+-]?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(raw)) {
    throw const FormatSpecException('Decimal value is not in canonical form.');
  }
  final negative = raw.startsWith('-');
  final unsigned = raw.startsWith('-') || raw.startsWith('+')
      ? raw.substring(1)
      : raw;
  final split = unsigned.split('.');
  return (
    whole: split.first,
    fraction: split.length == 2 ? split.last : '',
    negative: negative,
  );
}

({String whole, String fraction, bool negative}) _round(
  ({String whole, String fraction, bool negative}) parts,
  int scale,
) {
  final padded = parts.fraction.padRight(scale + 1, '0');
  final kept = scale == 0 ? '' : padded.substring(0, scale);
  final roundUp = padded.length > scale && padded[scale].compareTo('5') >= 0;
  final combined = parts.whole + kept;
  final rounded = roundUp ? _incrementDigits(combined) : combined;
  if (scale == 0) {
    return (whole: rounded, fraction: '', negative: parts.negative);
  }
  final fixed = rounded.padLeft(scale + 1, '0');
  return (
    whole: fixed.substring(0, fixed.length - scale),
    fraction: fixed.substring(fixed.length - scale),
    negative: parts.negative,
  );
}

String _incrementDigits(String value) {
  final digits = value.codeUnits.toList();
  for (var index = digits.length - 1; index >= 0; index--) {
    if (digits[index] < 57) {
      digits[index]++;
      return String.fromCharCodes(digits);
    }
    digits[index] = 48;
  }
  return '1' + String.fromCharCodes(digits);
}

String _zeros(int count) => List<String>.filled(count, '0').join();
