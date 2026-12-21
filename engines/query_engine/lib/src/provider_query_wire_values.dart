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
