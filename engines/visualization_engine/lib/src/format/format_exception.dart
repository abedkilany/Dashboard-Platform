final class FormatSpecException implements Exception {
  const FormatSpecException(this.message);

  final String message;

  @override
  String toString() => 'FormatSpecException: $message';
}
