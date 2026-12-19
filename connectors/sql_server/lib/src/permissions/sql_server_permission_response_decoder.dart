import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../catalog/sql_server_catalog_metadata.dart';

/// Strict SQL Server grants decoder; evidence must bind to the exact resource.
final class SqlServerPermissionResponseDecoder {
  const SqlServerPermissionResponseDecoder();

  void validateResource(Object? raw, String sourceId) {
    final resource = _object(raw);
    _requireKeys(resource, const {'kind', 'id'});
    _validateResourceIdentity(
      _string(resource['kind'], maximum: 16),
      _string(resource['id'], maximum: 4096),
      sourceId,
    );
  }

  ObservedGrants decodeGrants(
    Map<String, Object?> payload,
    String sourceId,
    SecurityResource requested,
  ) {
    _requireKeys(payload, const {'schemaVersion', 'resource', 'operations', 'evidence'});
    if (payload['schemaVersion'] != 1) {
      throw const FormatException('Unknown grants schema.');
    }
    final resource = _object(payload['resource']);
    _requireKeys(resource, const {'kind', 'id'});
    final kind = _string(resource['kind'], maximum: 16);
    final id = _string(resource['id'], maximum: 4096);
    _validateResourceIdentity(kind, id, sourceId);
    if (kind != requested.kind || id != requested.id) {
      throw const FormatException('Grant resource mismatch.');
    }
    final rawOperations = payload['operations'];
    final rawEvidence = payload['evidence'];
    if (rawOperations is! List || rawOperations.length > 260 ||
        rawEvidence is! List || rawEvidence.length != rawOperations.length) {
      throw const FormatException('Invalid grants bounds.');
    }
    final operations = <PermissionItem>[];
    final states = <String, PermissionState>{};
    for (final raw in rawOperations) {
      final item = _object(raw);
      _requireKeys(item, const {'operation', 'state'});
      final operation = _string(item['operation'], maximum: 128);
      final state = switch (item['state']) {
        'granted' => PermissionState.granted,
        'denied' => PermissionState.denied,
        'unknown' => PermissionState.unknown,
        _ => throw const FormatException('Unknown grant state.'),
      };
      if (states.containsKey(operation)) throw const FormatException('Duplicate grant operation.');
      states[operation] = state;
      operations.add(PermissionItem(operation: operation, state: state));
    }
    final requiredOperations = switch (kind) {
      'source' || 'database' => const <String>{'catalog.read'},
      'table' => const <String>{'preview.read', 'query.read', 'import.read'},
      _ => throw const FormatException('Invalid grant resource kind.'),
    };
    if (!states.keys.toSet().containsAll(requiredOperations) ||
        states.keys.any((operation) =>
            !requiredOperations.contains(operation) &&
            !RegExp(r'^sqlserver\.permission\.[a-z0-9]{1,48}$').hasMatch(operation))) {
      throw const FormatException('Incomplete provider grant operations.');
    }
    final evidence = <PermissionEvidence>[];
    final evidenceOps = <String>{};
    for (final raw in rawEvidence) {
      final item = _object(raw);
      _requireKeys(item, const {'kind', 'reference', 'observedAt'});
      final evidenceKind = _string(item['kind'], maximum: 160);
      if (!evidenceKind.startsWith('grant:')) throw const FormatException('Invalid grant evidence.');
      final operation = evidenceKind.substring('grant:'.length);
      if (!states.containsKey(operation) || !evidenceOps.add(operation)) {
        throw const FormatException('Grant evidence does not match operations.');
      }
      final reference = _string(item['reference'], maximum: 64);
      final observedAt = DateTime.tryParse(_string(item['observedAt'], maximum: 64));
      if (!RegExp(r'^sqlserver:[0-9a-f]{40}$').hasMatch(reference) ||
          observedAt == null || !observedAt.isUtc) {
        throw const FormatException('Invalid grant evidence metadata.');
      }
      evidence.add(PermissionEvidence(
        kind: evidenceKind,
        reference: reference,
        observedAt: observedAt,
      ));
    }
    return ObservedGrants(
      schemaVersion: 1,
      resource: SecurityResource(kind: kind, id: id),
      operations: operations,
      evidence: evidence,
    );
  }

  void _validateResourceIdentity(String kind, String id, String sourceId) {
    if (kind == 'source') {
      if (id != sourceId) throw const FormatException('Invalid source grant identity.');
      return;
    }
    if (kind == 'database') {
      _decodeDatabaseId(id, sourceId);
      return;
    }
    if (kind == 'table') {
      final parts = _identityParts(id, 'sqlserver:v1:object:${_encodedPart(sourceId)}:', 3);
      final database = _decodePart(parts[0]);
      final schema = _decodePart(parts[1]);
      final table = _decodePart(parts[2]);
      if (SqlServerCatalogIdentity.object(
        sourceId: sourceId, catalogName: database,
        schemaName: schema, objectName: table,
      ) != id) throw const FormatException('Invalid table grant identity.');
      return;
    }
    throw const FormatException('Invalid grant resource kind.');
  }

  String _decodeDatabaseId(String id, String sourceId) {
    final parts = _identityParts(id, 'sqlserver:v1:database:${_encodedPart(sourceId)}:', 1);
    final database = _decodePart(parts.single);
    if (SqlServerCatalogIdentity.database(sourceId, database) != id) {
      throw const FormatException('Invalid database grant identity.');
    }
    return database;
  }

  List<String> _identityParts(String id, String prefix, int count) {
    if (!id.startsWith(prefix)) throw const FormatException('Invalid catalog identity.');
    final parts = id.substring(prefix.length).split(':');
    if (parts.length != count) throw const FormatException('Invalid catalog identity.');
    return parts;
  }

  String _encodedPart(String value) => base64Url.encode(utf8.encode(value)).replaceAll('=', '');

  String _decodePart(String value) {
    if (value.isEmpty || value.length > 2048 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      throw const FormatException('Invalid catalog identity part.');
    }
    final decoded = utf8.decode(base64Url.decode(base64Url.normalize(value)));
    if (decoded.isEmpty || decoded.length > 128 || decoded.contains('\u0000')) {
      throw const FormatException('Invalid catalog identity part.');
    }
    return decoded;
  }

  Map<String, Object?> _object(Object? value) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw const FormatException('Invalid provider response object.');
    }
    return value.cast<String, Object?>();
  }

  void _requireKeys(Map<String, Object?> value, Set<String> expected) {
    if (value.keys.toSet().difference(expected).isNotEmpty ||
        expected.difference(value.keys.toSet()).isNotEmpty) {
      throw const FormatException('Provider response fields changed.');
    }
  }

  String _string(Object? value, {required int maximum}) {
    if (value is! String || value.isEmpty || value.length > maximum ||
        value.contains('\u0000') || value.contains('\n') || value.contains('\r')) {
      throw const FormatException('Invalid provider response string.');
    }
    return value;
  }
}
