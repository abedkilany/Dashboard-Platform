import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Canonical SQL Server catalog identity helpers; components are never SQL.
abstract final class SqlServerCatalogIdentity {
  static String database(String sourceId, String databaseName) =>
      'sqlserver:v1:database:${_part(sourceId)}:${_part(databaseName)}';

  static String object({
    required String sourceId,
    required String catalogName,
    required String schemaName,
    required String objectName,
  }) =>
      'sqlserver:v1:object:${_part(sourceId)}:${_part(catalogName)}:'
      '${_part(schemaName)}:${_part(objectName)}';

  static String column({required String objectId, required String name}) =>
      'sqlserver:v1:column:${_part(objectId)}:${_part(name)}';

  static String _part(String value) {
    if (value.isEmpty || value.contains('\u0000')) {
      throw ArgumentError.value(value, 'catalog component');
    }
    return base64Url.encode(utf8.encode(value)).replaceAll('=', '');
  }
}

/// SQL Server's delimited identifier syntax for provider-owned metadata names.
///
/// This only quotes one identifier component; callers cannot pass SQL text or
/// a qualified display name and turn it into an executable fragment.
abstract final class SqlServerIdentifier {
  static String quote(String component) {
    if (component.isEmpty || component.contains('\u0000')) {
      throw ArgumentError.value(component, 'identifier');
    }
    return '[${component.replaceAll(']', ']]')}]';
  }

  static String quoteQualified(Iterable<String> components) {
    final values = components.toList(growable: false);
    if (values.isEmpty || values.length > 4) {
      throw ArgumentError.value(values.length, 'qualified identifier parts');
    }
    return values.map(quote).join('.');
  }
}

final class SqlServerColumnType {
  const SqlServerColumnType({
    required this.logicalType,
    required this.supported,
    this.precision,
    this.scale,
  });

  final String logicalType;
  final bool supported;
  final int? precision;
  final int? scale;
}

/// Maps catalog metadata without converting unknown provider types silently.
abstract final class SqlServerTypeMapper {
  static SqlServerColumnType map({
    required String providerType,
    int? precision,
    int? scale,
  }) {
    final normalized = providerType.trim().toLowerCase();
    if (normalized.isEmpty ||
        (precision != null && precision < 0) ||
        (scale != null && scale < 0) ||
        (precision != null && scale != null && scale > precision)) {
      throw ArgumentError('Invalid SQL Server column type metadata.');
    }
    final decimalType = const {
      'decimal',
      'numeric',
      'money',
      'smallmoney',
    }.contains(normalized);
    // SQL Server decimal/numeric declarations are exact and always expose both
    // values in sys.columns. Do not let incomplete or out-of-range metadata
    // become an apparently usable decimal column.
    if (decimalType &&
        (precision == null ||
            precision < 1 ||
            precision > 38 ||
            scale == null)) {
      throw ArgumentError('Invalid SQL Server decimal precision/scale.');
    }
    final logicalType = switch (normalized) {
      'bit' => 'boolean',
      'tinyint' || 'smallint' || 'int' || 'bigint' => 'integer',
      'decimal' || 'numeric' || 'money' || 'smallmoney' => 'decimal',
      'char' ||
      'nchar' ||
      'varchar' ||
      'nvarchar' ||
      'text' ||
      'ntext' ||
      'uniqueidentifier' ||
      'xml' => 'text',
      'date' => 'date',
      'time' => 'time',
      'datetime' ||
      'datetime2' ||
      'smalldatetime' ||
      'datetimeoffset' => 'datetime',
      'binary' ||
      'varbinary' ||
      'image' ||
      'rowversion' ||
      'timestamp' => 'binary',
      _ => null,
    };
    if (logicalType == null) {
      return SqlServerColumnType(
        logicalType: 'unsupported:$normalized',
        supported: false,
        precision: precision,
        scale: scale,
      );
    }
    final numeric = logicalType == 'decimal';
    return SqlServerColumnType(
      logicalType: logicalType,
      supported: true,
      precision: numeric ? precision : null,
      scale: numeric ? scale : null,
    );
  }
}

abstract final class CatalogPageLimits {
  static const databases = 500;
  static const schemaObjects = 500;
  static const previewRows = 100;

  static void validate(int limit, int maximum) {
    if (limit < 1 || limit > maximum) {
      throw ArgumentError.value(limit, 'limit');
    }
  }
}

enum CatalogVisibility { accessible, inaccessible, unknown }

/// Missing or unrecognized metadata is unknown, never inferred as denial.
CatalogVisibility catalogVisibility(CatalogDatabase database) =>
    switch (database.providerMetadata['visibility']) {
      'accessible' => CatalogVisibility.accessible,
      'inaccessible' => CatalogVisibility.inaccessible,
      _ => CatalogVisibility.unknown,
    };

/// Ensures columns are attached to a schema revision and its fingerprint.
bool projectionMatchesSchema(Projection projection, SchemaSnapshot schema) {
  if (projection.schemaFingerprint != schema.fingerprint ||
      projection.schemaVersion < 1 ||
      projection.columns.isEmpty) {
    return false;
  }
  final available = schema.columns.map((column) => column.id).toSet();
  return projection.columns.toSet().length == projection.columns.length &&
      projection.columns.every(available.contains);
}
