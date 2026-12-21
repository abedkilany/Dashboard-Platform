import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Validated upper bounds for one PostgreSQL provider page.
///
/// This is a local policy helper, not a connector or authorization grant. The
/// query engine must validate the immutable AST and current grants first.
final class PgReadPolicy {
  const PgReadPolicy._({
    required this.sessionId,
    required this.planId,
    required this.pageLimit,
    required this.maxRows,
    required this.maxBytes,
    required this.timeoutMs,
  });

  static PgReadPolicy validate({
    required String sessionId,
    required String planId,
    required int pageLimit,
    required int maxRows,
    required int maxBytes,
    required int timeoutMs,
  }) {
    if (!_opaqueId(sessionId) || !_opaqueId(planId)) {
      throw const InvalidPgReadPolicy('correlationId');
    }
    if (pageLimit < 1 || pageLimit > 500 ||
        maxRows < 1 || maxRows > 1000 || pageLimit > maxRows) {
      throw const InvalidPgReadPolicy('rowBudget');
    }
    if (maxBytes < 1 || maxBytes > 2 * 1024 * 1024) {
      throw const InvalidPgReadPolicy('byteBudget');
    }
    if (timeoutMs < 1 || timeoutMs > 30000) {
      throw const InvalidPgReadPolicy('timeout');
    }
    return PgReadPolicy._(
      sessionId: sessionId,
      planId: planId,
      pageLimit: pageLimit,
      maxRows: maxRows,
      maxBytes: maxBytes,
      timeoutMs: timeoutMs,
    );
  }

  /// Validates the frozen V2 scalar bindings before a provider adapter binds
  /// them. Binary values are not legal AST parameters; no SQL text is accepted.
  static List<QueryParameter> validateParameters(
    List<QueryParameter> parameters,
  ) {
    if (parameters.length > 2000) {
      throw const InvalidPgReadPolicy('parameterLimit');
    }
    final names = <String>{};
    var encodedBytes = 2; // JSON array delimiters.
    for (final parameter in parameters) {
      if (!RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,127}$')
              .hasMatch(parameter.name) ||
          !names.add(parameter.name)) {
        throw const InvalidPgReadPolicy('parameterName');
      }
      final wireValue = switch (parameter.value) {
        NullValue() => <String, Object>{'kind': 'null'},
        BooleanValue(:final value) => <String, Object>{
          'kind': 'boolean', 'value': value,
        },
        IntegerValue(:final value) => <String, Object>{
          'kind': 'integer', 'value': value.toString(),
        },
        DecimalValue(:final value)
            when value.length <= 512 &&
                RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$')
                    .hasMatch(value) => <String, Object>{
          'kind': 'decimal', 'value': value,
        },
        TextValue(:final value)
            when !value.contains('\u0000') &&
                utf8.encode(value).length <= 65536 => <String, Object>{
          'kind': 'text', 'value': value,
        },
        DateTimeValue(:final value) when value.isUtc => <String, Object>{
          'kind': 'datetime', 'value': value.toIso8601String(),
        },
        DateOnlyValue(:final value) => <String, Object>{
          'kind': 'date', 'value': value,
        },
        TimeOnlyValue(:final value) => <String, Object>{
          'kind': 'time', 'value': value,
        },
        _ => throw const InvalidPgReadPolicy('parameterType'),
      };
      encodedBytes += utf8.encode(jsonEncode(<String, Object>{
        'name': parameter.name,
        'value': wireValue,
      })).length + (encodedBytes > 2 ? 1 : 0);
      if (encodedBytes > 512 * 1024) {
        throw const InvalidPgReadPolicy('parameterBudget');
      }
    }
    return List<QueryParameter>.unmodifiable(parameters);
  }

  static bool _opaqueId(String value) =>
      value.isNotEmpty && value.length <= 128 && !value.contains('\u0000');

  final String sessionId;
  final String planId;
  final int pageLimit;
  final int maxRows;
  final int maxBytes;
  final int timeoutMs;
}

final class InvalidPgReadPolicy implements Exception {
  const InvalidPgReadPolicy(this.code);
  final String code;
  @override
  String toString() => 'Invalid PostgreSQL read policy: $code';
}
