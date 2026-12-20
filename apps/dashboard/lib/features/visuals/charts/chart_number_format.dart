/// Formats a finite chart tick with locale-specific decimal and group marks.
///
/// The coordinate is an approximate double; exact source decimals remain in
/// the point's canonical `displayValue` and are never rebuilt from this label.
String formatChartAxisNumber(double value, String languageCode) {
  if (!value.isFinite) return '—';
  if (value == 0) return '0';

  final rendered = value.toStringAsPrecision(4);
  final exponentAt = rendered.indexOf(RegExp('[eE]'));
  final mantissa = exponentAt < 0
      ? rendered
      : rendered.substring(0, exponentAt);
  final exponent = exponentAt < 0 ? '' : rendered.substring(exponentAt);
  final negative = mantissa.startsWith('-');
  final unsigned = negative ? mantissa.substring(1) : mantissa;
  final decimalAt = unsigned.indexOf('.');
  final integerPart = decimalAt < 0
      ? unsigned
      : unsigned.substring(0, decimalAt);
  final fraction = decimalAt < 0
      ? ''
      : unsigned.substring(decimalAt + 1).replaceFirst(RegExp(r'0+$'), '');
  final separators = _localeSeparators(languageCode);
  final integer = _groupDigits(integerPart, separators.group);
  final decimal = fraction.isEmpty ? '' : separators.decimal + fraction;
  return '${negative ? '-' : ''}$integer$decimal$exponent';
}

({String decimal, String group}) _localeSeparators(String languageCode) {
  if (languageCode == 'fr') return (decimal: ',', group: '\u202f');
  if (languageCode == 'ru' || languageCode == 'uk') {
    return (decimal: ',', group: '\u00a0');
  }
  if (const <String>{
    'de',
    'es',
    'it',
    'nl',
    'pt',
    'tr',
    'pl',
    'sv',
    'da',
    'no',
    'fi',
    'cs',
    'hu',
    'el',
  }.contains(languageCode)) {
    return (decimal: ',', group: '.');
  }
  if (languageCode == 'ar') return (decimal: '٫', group: '٬');
  return (decimal: '.', group: ',');
}

String _groupDigits(String digits, String separator) {
  final output = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) {
      output.write(separator);
    }
    output.write(digits[index]);
  }
  return output.toString();
}
