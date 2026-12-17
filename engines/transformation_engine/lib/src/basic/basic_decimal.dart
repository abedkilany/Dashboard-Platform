import 'basic_types.dart';

/// Exact base-10 decimal with no binary floating-point conversion.
final class DecimalNumber implements Comparable<DecimalNumber> {
  const DecimalNumber(this.coefficient, this.scale);

  factory DecimalNumber.parse(String source) {
    final match = RegExp(r'^([+-]?)(0|[1-9][0-9]*)(?:\.([0-9]+))?$')
        .firstMatch(source);
    if (match == null) {
      throw const BasicOperatorFailure('conversion_invalid_value');
    }
    final sign = match.group(1) == '-' ? -1 : 1;
    final integer = match.group(2)!;
    final fraction = match.group(3) ?? '';
    var coefficient = BigInt.parse('$integer$fraction') * BigInt.from(sign);
    var scale = fraction.length;
    while (scale > 0 && coefficient % BigInt.from(10) == BigInt.zero) {
      coefficient ~/= BigInt.from(10);
      scale--;
    }
    if (coefficient == BigInt.zero) scale = 0;
    return DecimalNumber(coefficient, scale);
  }

  final BigInt coefficient;
  final int scale;

  @override
  int compareTo(DecimalNumber other) {
    final commonScale = scale > other.scale ? scale : other.scale;
    final left = coefficient * BigInt.from(10).pow(commonScale - scale);
    final right =
        other.coefficient * BigInt.from(10).pow(commonScale - other.scale);
    return left.compareTo(right);
  }

  @override
  String toString() {
    if (scale == 0) return coefficient.toString();
    final negative = coefficient.isNegative;
    final digits = coefficient.abs().toString().padLeft(scale + 1, '0');
    final split = digits.length - scale;
    final body = '${digits.substring(0, split)}.${digits.substring(split)}';
    return negative ? '-$body' : body;
  }
}
