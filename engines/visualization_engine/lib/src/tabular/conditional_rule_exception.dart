final class ConditionalRuleException implements Exception {
  const ConditionalRuleException(this.message);

  final String message;

  @override
  String toString() => 'ConditionalRuleException: $message';
}
