import 'format_exception.dart';

/// Deterministic presentation symbols for the explicitly supported languages.
final class LocaleProfile {
  const LocaleProfile({
    required this.tag,
    required this.groupingSeparator,
    required this.decimalSeparator,
    required this.percentSymbol,
    required this.useArabicDigits,
    required this.monthNames,
  });

  final String tag;
  final String groupingSeparator;
  final String decimalSeparator;
  final String percentSymbol;
  final bool useArabicDigits;
  final List<String> monthNames;

  static LocaleProfile parse(Object? value) {
    if (value != null && value is! String) {
      throw const FormatSpecException('locale must be a BCP-47 string.');
    }
    final requested = (value as String? ?? 'en-US').replaceAll('_', '-');
    if (!RegExp(r'^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})?$').hasMatch(requested)) {
      throw const FormatSpecException(
        'locale must contain a language and optional region.',
      );
    }
    final parts = requested.split('-');
    final language = parts.first.toLowerCase();
    final region = parts.length > 1 ? parts.last.toUpperCase() : '';
    switch (language) {
      case 'en':
        return LocaleProfile(
          tag: region == 'GB' ? 'en-GB' : 'en-US',
          groupingSeparator: ',',
          decimalSeparator: '.',
          percentSymbol: '%',
          useArabicDigits: false,
          monthNames: const <String>[
            'January',
            'February',
            'March',
            'April',
            'May',
            'June',
            'July',
            'August',
            'September',
            'October',
            'November',
            'December',
          ],
        );
      case 'de':
        return LocaleProfile(
          tag: 'de-DE',
          groupingSeparator: '.',
          decimalSeparator: ',',
          percentSymbol: '%',
          useArabicDigits: false,
          monthNames: const <String>[
            'Januar',
            'Februar',
            'März',
            'April',
            'Mai',
            'Juni',
            'Juli',
            'August',
            'September',
            'Oktober',
            'November',
            'Dezember',
          ],
        );
      case 'fr':
        return LocaleProfile(
          tag: 'fr-FR',
          groupingSeparator: '\u202f',
          decimalSeparator: ',',
          percentSymbol: '%',
          useArabicDigits: false,
          monthNames: const <String>[
            'janvier',
            'février',
            'mars',
            'avril',
            'mai',
            'juin',
            'juillet',
            'août',
            'septembre',
            'octobre',
            'novembre',
            'décembre',
          ],
        );
      case 'ar':
        return LocaleProfile(
          tag: 'ar-EG',
          groupingSeparator: '٬',
          decimalSeparator: '٫',
          percentSymbol: '٪',
          useArabicDigits: true,
          monthNames: const <String>[
            'يناير',
            'فبراير',
            'مارس',
            'أبريل',
            'مايو',
            'يونيو',
            'يوليو',
            'أغسطس',
            'سبتمبر',
            'أكتوبر',
            'نوفمبر',
            'ديسمبر',
          ],
        );
      default:
        throw FormatSpecException('Unsupported locale language: $language.');
    }
  }
}
