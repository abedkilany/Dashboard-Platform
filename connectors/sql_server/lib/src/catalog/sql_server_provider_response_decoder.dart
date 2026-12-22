import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'sql_server_catalog_metadata.dart';

/// Strict decoder for the fixed SQL Server host catalog and grant envelopes.
final class SqlServerProviderResponseDecoder {
  const SqlServerProviderResponseDecoder();

  Map<String, Object?> pagePayload(PageRequest page) => _pagePayload(page);

  void validatePage(Object? page, int maximum) {
    final value = _object(page);
    _requireKeys(value, const {'limit', 'cursor'});
    final limit = value['limit'];
    if (limit is! int) throw const FormatException('Invalid page limit.');
    CatalogPageLimits.validate(limit, maximum);
    _nullableCursor(value['cursor']);
  }

  String readString(Object? value, {required int maximum}) =>
      _string(value, maximum: maximum);

  String decodeDatabaseId(String id, String sourceId) =>
      _decodeDatabaseId(id, sourceId);

  Page<CatalogDatabase> decodeDatabases(
    Map<String, Object?> payload,
    String sourceId,
    PageRequest request,
  ) {
    final page = _decodeDatabases(payload, sourceId);
    if (page.items.length > request.limit ||
        (page.items.isEmpty && page.nextCursor != null) ||
        (page.nextCursor != null && page.nextCursor == request.cursor)) {
      throw const FormatException('Database page is incomplete or repeated.');
    }
    return page;
  }

  SchemaSnapshot decodeSchema(
    Map<String, Object?> payload,
    String sourceId,
    DatabaseId requestedDatabase,
    PageRequest request,
  ) {
    final snapshot = _decodeSchema(payload, sourceId, requestedDatabase);
    if (snapshot.tables.length > request.limit ||
        (snapshot.tables.isEmpty && snapshot.nextCursor != null) ||
        (snapshot.nextCursor != null && snapshot.nextCursor == request.cursor)) {
      throw const FormatException('Schema page is incomplete or repeated.');
    }
    return snapshot;
  }

  Map<String, Object?> _pagePayload(PageRequest page) {
    // Bounds are checked asynchronously in the port method and return a typed failure.
    return <String, Object?>{'limit': page.limit, 'cursor': page.cursor};
  }

  Page<CatalogDatabase> _decodeDatabases(
    Map<String, Object?> payload,
    String sourceId,
  ) {
    _requireKeys(payload, const {'items', 'nextCursor'});
    final rawItems = payload['items'];
    if (rawItems is! List || rawItems.length > CatalogPageLimits.databases) {
      throw const FormatException('Invalid database page.');
    }
    final items = <CatalogDatabase>[];
    final seen = <String>{};
    for (final raw in rawItems) {
      final item = _object(raw);
      _requireKeys(item, const {'id', 'name', 'providerMetadata'});
      final id = _string(item['id'], maximum: 4096);
      final name = _string(item['name'], maximum: 128);
      final databaseName = _decodeDatabaseId(id, sourceId);
      if (name != databaseName || !seen.add(id)) {
        throw const FormatException('Invalid database identity.');
      }
      final metadata = _object(item['providerMetadata']);
      _requireKeys(metadata, const {'visibility'});
      final visibility = _string(metadata['visibility'], maximum: 32);
      if (!const {'accessible', 'inaccessible', 'unknown'}.contains(visibility)) {
        throw const FormatException('Invalid database visibility.');
      }
      items.add(CatalogDatabase(
        schemaVersion: 1,
        sourceId: sourceId,
        id: id,
        name: name,
        providerMetadata: <String, String>{'visibility': visibility},
      ));
    }
    return Page<CatalogDatabase>(
      items: items,
      nextCursor: _nullableCursor(payload['nextCursor']),
    );
  }

  SchemaSnapshot _decodeSchema(
    Map<String, Object?> payload,
    String sourceId,
    DatabaseId requestedDatabase,
  ) {
    _requireKeys(payload, const {
      'schemaVersion', 'sourceId', 'databaseId', 'revision', 'fingerprint',
      'visibility', 'tables', 'columns', 'keys', 'nextCursor',
    });
    if (payload['schemaVersion'] != 2 || payload['sourceId'] != sourceId ||
        payload['databaseId'] != requestedDatabase) {
      throw const FormatException('Schema scope changed.');
    }
    final databaseName = _decodeDatabaseId(requestedDatabase, sourceId);
    final revision = _positiveInt(payload['revision']);
    final fingerprint = _string(payload['fingerprint'], maximum: 128);
    if (!RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(fingerprint)) {
      throw const FormatException('Invalid schema fingerprint.');
    }
    final rawTables = payload['tables'];
    final rawColumns = payload['columns'];
    final rawKeys = payload['keys'];
    if (rawTables is! List || rawTables.length > CatalogPageLimits.schemaObjects ||
        rawColumns is! List || rawColumns.length > 100000 ||
        rawKeys is! List || rawKeys.isNotEmpty) {
      throw const FormatException('Invalid schema page bounds.');
    }
    final tables = <SchemaTable>[];
    final allColumns = <SchemaColumn>[];
    final tableIds = <String>{};
    final nestedColumns = <String, SchemaColumn>{};
    final nestedWireMetadata = <String, (String, int)>{};
    final nestedOrder = <String>[];
    for (final rawTable in rawTables) {
      final table = _object(rawTable);
      _requireKeys(table, const {
        'id', 'physicalName', 'catalogName', 'schemaName', 'objectKind', 'columns',
      });
      final id = _string(table['id'], maximum: 4096);
      final name = _string(table['physicalName'], maximum: 128);
      final catalogName = _string(table['catalogName'], maximum: 128);
      final schemaName = _string(table['schemaName'], maximum: 128);
      final kind = _string(table['objectKind'], maximum: 16);
      final expectedId = SqlServerCatalogIdentity.object(
        sourceId: sourceId, catalogName: databaseName,
        schemaName: schemaName, objectName: name,
      );
      if (id != expectedId || catalogName != databaseName || !tableIds.add(id) ||
          !const {'table', 'view'}.contains(kind)) {
        throw const FormatException('Invalid schema table identity.');
      }
      final rawNested = table['columns'];
      if (rawNested is! List || rawNested.length > 100000 - allColumns.length) {
        throw const FormatException('Invalid schema column bounds.');
      }
      final columns = <SchemaColumn>[];
      for (final rawColumn in rawNested) {
        final decoded = _decodeSchemaColumn(rawColumn, id);
        final column = decoded.value;
        if (nestedColumns.containsKey(column.id)) {
          throw const FormatException('Duplicate schema column.');
        }
        nestedColumns[column.id] = column;
        nestedWireMetadata[column.id] = (decoded.providerType, decoded.ordinal);
        nestedOrder.add(column.id);
        columns.add(column);
      }
      allColumns.addAll(columns);
      tables.add(SchemaTable(
        id: id,
        physicalName: name,
        objectKind: kind == 'table' ? SchemaObjectKind.table : SchemaObjectKind.view,
        columns: columns,
      ));
    }
    final flattened = <String, SchemaColumn>{};
    final flattenedWireMetadata = <String, (String, int)>{};
    final flattenedOrder = <String>[];
    for (final rawColumn in rawColumns) {
      final decoded = _decodeSchemaColumn(rawColumn, null);
      final column = decoded.value;
      if (flattened.containsKey(column.id)) {
        throw const FormatException('Duplicate flattened schema column.');
      }
      flattened[column.id] = column;
      flattenedWireMetadata[column.id] = (decoded.providerType, decoded.ordinal);
      flattenedOrder.add(column.id);
    }
    if (flattened.length != nestedColumns.length ||
        flattened.entries.any((entry) => !_sameColumn(entry.value, nestedColumns[entry.key])) ||
        flattenedWireMetadata.length != nestedWireMetadata.length ||
        flattenedWireMetadata.entries.any((entry) => nestedWireMetadata[entry.key] != entry.value) ||
        flattenedOrder.length != nestedOrder.length ||
        List<int>.generate(flattenedOrder.length, (index) => index)
            .any((index) => flattenedOrder[index] != nestedOrder[index])) {
      throw const FormatException('Flattened schema columns differ from table columns.');
    }
    final visibility = switch (payload['visibility']) {
      'unknown' => SchemaVisibility.unknown,
      'authorizedSubset' => SchemaVisibility.authorizedSubset,
      'complete' => SchemaVisibility.complete,
      _ => throw const FormatException('Invalid schema visibility.'),
    };
    return SchemaSnapshot(
      schemaVersion: 2,
      sourceId: sourceId,
      databaseId: requestedDatabase,
      revision: revision,
      fingerprint: fingerprint,
      visibility: visibility,
      tables: tables,
      columns: allColumns,
      keys: const <SchemaKey>[],
      nextCursor: _nullableCursor(payload['nextCursor']),
    );
  }

  ({SchemaColumn value, String providerType, int ordinal}) _decodeSchemaColumn(
    Object? raw,
    String? tableId,
  ) {
    final column = _object(raw);
    _requireKeys(column, const {
      'id', 'physicalName', 'logicalType', 'providerType', 'nullable',
      'precision', 'scale', 'ordinal',
    });
    final id = _string(column['id'], maximum: 4096);
    final name = _string(column['physicalName'], maximum: 128);
    final providerType = _string(column['providerType'], maximum: 128);
    final logicalType = _string(column['logicalType'], maximum: 128);
    if (column['nullable'] is! bool ||
        (tableId != null && id != SqlServerCatalogIdentity.column(objectId: tableId, name: name)) ||
        !_validTypeMapping(providerType, logicalType, column['precision'], column['scale'])) {
      throw const FormatException('Invalid schema column metadata.');
    }
    final precision = _nullableInt(column['precision']);
    final scale = _nullableInt(column['scale']);
    final ordinal = _positiveInt(column['ordinal']);
    return (
      value: SchemaColumn(
        id: id,
        physicalName: name,
        logicalType: logicalType,
        nullable: column['nullable']! as bool,
        precision: precision,
        scale: scale,
      ),
      providerType: providerType,
      ordinal: ordinal,
    );
  }

  bool _validTypeMapping(String providerType, String logicalType, Object? precision, Object? scale) {
    try {
      final mapped = SqlServerTypeMapper.map(
        providerType: providerType,
        precision: _nullableInt(precision),
        scale: _nullableInt(scale),
      );
      return mapped.logicalType == logicalType;
    } on Object {
      return false;
    }
  }

  bool _sameColumn(SchemaColumn left, SchemaColumn? right) =>
      right != null && left.id == right.id && left.physicalName == right.physicalName &&
      left.logicalType == right.logicalType && left.nullable == right.nullable &&
      left.precision == right.precision && left.scale == right.scale;

  String _decodeDatabaseId(String id, String sourceId) {
    final parts = _identityParts(id, 'sqlserver:v1:database:${_encodedPart(sourceId)}:', 1);
    final name = _decodePart(parts.single);
    if (SqlServerCatalogIdentity.database(sourceId, name) != id) {
      throw const FormatException('Invalid database identity.');
    }
    return name;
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

  int _positiveInt(Object? value) {
    if (value is! int || value < 1) throw const FormatException('Invalid provider response number.');
    return value;
  }

  int? _nullableInt(Object? value) {
    if (value == null) return null;
    if (value is! int || value < 0) throw const FormatException('Invalid provider response number.');
    return value;
  }

  String? _nullableCursor(Object? value) {
    if (value == null) return null;
    final cursor = _string(value, maximum: 2048);
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cursor)) {
      throw const FormatException('Invalid provider cursor.');
    }
    return cursor;
  }

}
