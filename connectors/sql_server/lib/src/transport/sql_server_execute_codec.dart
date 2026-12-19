import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'framed_host_transport.dart';

/// Strict decoder for the provider's typed QueryBatch V2 response.
abstract final class SqlServerExecuteCodec {
  static final _safeCodePattern = RegExp(r'^[a-z][a-z0-9_.]{0,255}$');
  static final _integerPattern = RegExp(r'^(0|-?[1-9][0-9]*)$');
  static final _decimalPattern = RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$');

  static QueryBatch parseQueryBatch(Map<String, Object?> response) {
    if (!exactKeys(response, const {
          'schemaVersion',
          'columns',
          'rows',
          'continuation',
          'partial',
          'warnings',
        }) ||
        response['schemaVersion'] != 2 ||
        response['columns'] is! List<Object?> ||
        response['rows'] is! List<Object?> ||
        response['partial'] is! bool ||
        response['warnings'] is! List<Object?> ||
        (response['continuation'] != null &&
            response['continuation'] is! String)) {
      throw const HostTransportException('provider_protocol_error');
    }
    final columns = <QueryColumn>[];
    final columnIds = <String>{};
    for (final value in response['columns']! as List<Object?>) {
      if (value is! Map<String, Object?> ||
          !exactKeys(value, const {'id', 'name', 'logicalType', 'nullable'}) ||
          value['id'] is! String ||
          value['name'] is! String ||
          value['logicalType'] is! String ||
          value['nullable'] is! bool ||
          !(value['id'] as String).isNotEmpty ||
          !(value['name'] as String).isNotEmpty ||
          !columnIds.add(value['id']! as String)) {
        throw const HostTransportException('provider_protocol_error');
      }
      columns.add(QueryColumn(
        id: value['id']! as String,
        name: value['name']! as String,
        logicalType: value['logicalType']! as String,
        nullable: value['nullable']! as bool,
      ));
    }
    if (columns.isEmpty || columns.length > 256) {
      throw const HostTransportException('provider_protocol_error');
    }
    final rows = <List<TypedValue>>[];
    for (final row in response['rows']! as List<Object?>) {
      if (row is! List<Object?> || row.length != columns.length || rows.length >= 1000) {
        throw const HostTransportException('provider_protocol_error');
      }
      rows.add(List<TypedValue>.unmodifiable(row.map(parseTypedValue)));
    }
    final warnings = <String>[];
    for (final warning in response['warnings']! as List<Object?>) {
      if (warning is! String ||
          !_safeCodePattern.hasMatch(warning) ||
          warnings.length >= 32) {
        throw const HostTransportException('provider_protocol_error');
      }
      warnings.add(warning);
    }
    final continuation = response['continuation'] as String?;
    if (continuation != null &&
        (continuation.isEmpty || continuation.length > 2048 ||
            !(response['partial']! as bool))) {
      throw const HostTransportException('provider_protocol_error');
    }
    return QueryBatch(
      columns: columns,
      rows: rows,
      continuation: continuation,
      partial: response['partial']! as bool,
      warnings: warnings,
    );
  }

  static TypedValue parseTypedValue(Object? value) {
    if (value is! Map<String, Object?> || value['kind'] is! String) {
      throw const HostTransportException('provider_protocol_error');
    }
    switch (value['kind']) {
      case 'null':
        if (!exactKeys(value, const {'kind'})) break;
        return const NullValue();
      case 'boolean':
        if (exactKeys(value, const {'kind', 'value'}) && value['value'] is bool) {
          return BooleanValue(value['value']! as bool);
        }
        break;
      case 'integer':
        final raw = value['value'];
        if (exactKeys(value, const {'kind', 'value'}) &&
            raw is String &&
            _integerPattern.hasMatch(raw) &&
            int.tryParse(raw) != null) {
          return IntegerValue(int.parse(raw));
        }
        break;
      case 'decimal':
        final raw = value['value'];
        if (exactKeys(value, const {'kind', 'value'}) &&
            raw is String &&
            raw.length <= 512 &&
            _decimalPattern.hasMatch(raw)) {
          return DecimalValue(raw);
        }
        break;
      case 'text':
        if (exactKeys(value, const {'kind', 'value'}) && value['value'] is String) {
          return TextValue(value['value']! as String);
        }
        break;
      case 'datetime':
        final raw = value['value'];
        if (exactKeys(value, const {'kind', 'value'}) &&
            raw is String &&
            raw.endsWith('Z')) {
          final parsed = DateTime.tryParse(raw);
          if (parsed != null && parsed.isUtc) return DateTimeValue(parsed);
        }
        break;
      case 'date':
        final raw = value['value'];
        if (exactKeys(value, const {'kind', 'value'}) && raw is String) {
          try {
            return DateOnlyValue(raw);
          } on ArgumentError {
            // Rejected below as a malformed provider response.
          }
        }
        break;
      case 'time':
        final raw = value['value'];
        if (exactKeys(value, const {'kind', 'value'}) && raw is String) {
          try {
            return TimeOnlyValue(raw);
          } on ArgumentError {
            // Rejected below as a malformed provider response.
          }
        }
        break;
      case 'binary':
        final raw = value['value'];
        if (exactKeys(value, const {'kind', 'value'}) && raw is String) {
          try {
            final bytes = base64Decode(raw);
            if (bytes.length <= 1024 * 1024 && base64Encode(bytes) == raw) {
              return BinaryValue(bytes);
            }
          } on FormatException {
            // Rejected below as a malformed provider response.
          }
        }
        break;
    }
    throw const HostTransportException('provider_protocol_error');
  }

  static bool exactKeys(Map<String, Object?> value, Set<String> expected) =>
      value.length == expected.length && value.keys.toSet().containsAll(expected);


}
