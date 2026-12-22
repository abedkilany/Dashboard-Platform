import 'package:dashboard_contracts/dashboard_contracts.dart';

List<Map<String, Object?>> encodeProviderParameters(
  Iterable<QueryParameter> parameters,
) => [
  for (final parameter in parameters)
    {'name': parameter.name, 'value': encodeProviderScalar(parameter.value)},
];

List<Map<String, Object?>> encodeProviderOrder(Iterable<QuerySort> order) => [
  for (final sort in order)
    {'columnId': sort.columnId, 'ascending': sort.ascending},
];

Map<String, Object?> encodeProviderScalar(TypedValue value) => switch (value) {
  NullValue() => <String, Object?>{'kind': 'null'},
  BooleanValue(:final value) => <String, Object?>{
    'kind': 'boolean',
    'value': value,
  },
  IntegerValue(:final value) => <String, Object?>{
    'kind': 'integer',
    'value': value.toString(),
  },
  DecimalValue(:final value) => <String, Object?>{
    'kind': 'decimal',
    'value': value,
  },
  TextValue(:final value) => <String, Object?>{'kind': 'text', 'value': value},
  DateTimeValue(:final value) => <String, Object?>{
    'kind': 'datetime',
    'value': value.toUtc().toIso8601String(),
  },
  DateOnlyValue(:final value) => <String, Object?>{
    'kind': 'date',
    'value': value,
  },
  TimeOnlyValue(:final value) => <String, Object?>{
    'kind': 'time',
    'value': value,
  },
  BinaryValue() => throw const FormatException(
    'Binary query parameters are unsupported.',
  ),
};

/// maxGroups is a registry-owned overflow proof, not a provider operation.
/// The V2 provider AST receives the same bounded aggregate with the sentinel
/// limit already in its wire budget. No other AST fields are removed.
Map<String, Object?> encodeProviderAst(
  Map<String, Object?> root, {
  required int? maxGroups,
}) {
  var found = false;
  Map<String, Object?> visit(Map<String, Object?> node) {
    final result = Map<String, Object?>.of(node);
    if (result.containsKey('maxGroups')) {
      if (found || result['op'] != 'aggregate' ||
          maxGroups == null || result['maxGroups'] != maxGroups) {
        throw const FormatException('Invalid grouped aggregate guard.');
      }
      found = true;
      result.remove('maxGroups');
    }
    final input = result['input'];
    if (input is Map<String, Object?>) result['input'] = visit(input);
    return result;
  }
  final output = visit(root);
  if ((maxGroups != null) != found) {
    throw const FormatException('Missing grouped aggregate guard.');
  }
  return output;
}
