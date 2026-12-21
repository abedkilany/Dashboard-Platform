final class DecimalAmount {
  const DecimalAmount._(this.coefficient, this.scale);

  static final zero = DecimalAmount._(BigInt.zero, 0);
  final BigInt coefficient;
  final int scale;

  bool get isNegative => coefficient.isNegative;
  bool get isZero => coefficient == BigInt.zero;

  static DecimalAmount? parse(String raw) {
    final match = RegExp(r'^([+-]?)(\d+)(?:\.(\d+))?$').firstMatch(raw);
    if (match == null) return null;
    final fraction = match.group(3) ?? '';
    var value = BigInt.parse((match.group(2) ?? '') + fraction);
    if (match.group(1) == '-') value = -value;
    return DecimalAmount._(value, fraction.length)._normalized();
  }

  DecimalAmount operator +(DecimalAmount other) {
    final targetScale = scale > other.scale ? scale : other.scale;
    final factor = BigInt.from(10);
    final left = coefficient * factor.pow(targetScale - scale);
    final right = other.coefficient * factor.pow(targetScale - other.scale);
    return DecimalAmount._(left + right, targetScale)._normalized();
  }

  DecimalAmount _normalized() {
    var value = coefficient;
    var digits = scale;
    while (digits > 0 && value.remainder(BigInt.from(10)) == BigInt.zero) {
      value ~/= BigInt.from(10);
      digits--;
    }
    return DecimalAmount._(value, digits);
  }

  double? toFiniteDouble() {
    final parsed = double.tryParse(toString());
    return parsed != null && parsed.isFinite ? parsed : null;
  }

  @override
  String toString() {
    final negative = coefficient.isNegative;
    final digits = coefficient.abs().toString().padLeft(scale + 1, '0');
    final whole = scale == 0
        ? digits
        : digits.substring(0, digits.length - scale);
    final value = scale == 0
        ? whole
        : whole + '.' + digits.substring(digits.length - scale);
    return negative ? '-' + value : value;
  }
}
