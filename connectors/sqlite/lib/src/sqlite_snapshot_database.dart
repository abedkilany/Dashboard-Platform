import 'dart:io';
import 'dart:typed_data';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:sqlite3/sqlite3.dart';

import 'sqlite_snapshot_types.dart';

const _maxSourceFileBytes = 512 * 1024 * 1024;

SqliteSnapshotCatalog readSqliteSnapshotCatalog(String path) =>
    _readSnapshot(path, null, (database, stamp) {
      final tables = database.select(
        "SELECT name FROM pragma_table_list WHERE schema = 'main' AND "
        "type = 'table' AND name NOT LIKE 'sqlite!_%' ESCAPE '!' "
        'ORDER BY name COLLATE BINARY LIMIT 257',
      );
      if (tables.length > 256) {
        throw const SqliteSnapshotException('catalog_limit');
      }
      return SqliteSnapshotCatalog(stamp, [
        for (final table in tables)
          SqliteSnapshotTable(
            table['name'] as String,
            _columns(database, table['name'] as String),
          ),
      ]);
    });

SqliteSnapshotPage readSqliteSnapshotPage({
  required String path,
  required SqliteFileStamp expected,
  required String table,
  required List<String> projection,
  required int offset,
  required int limit,
  required int maxBytes,
}) => _readSnapshot(path, expected, (database, _) {
  final schema = database.select(
    "SELECT wr FROM pragma_table_list WHERE schema = 'main' AND "
    "type = 'table' AND name = ? AND name NOT LIKE 'sqlite!_%' ESCAPE '!'",
    [table],
  );
  if (schema.length != 1) {
    throw const SqliteSnapshotException('table_unavailable');
  }
  final columns = _columns(database, table);
  final names = columns.map((column) => column.name).toSet();
  if (!names.containsAll(projection)) {
    throw const SqliteSnapshotException('column_unavailable');
  }
  final String order;
  if (schema.single['wr'] == 0) {
    final declaredNames = database.select(
      'SELECT name FROM pragma_table_xinfo(?, ?) ORDER BY cid LIMIT 257',
      [table, 'main'],
    );
    if (declaredNames.length > 256) {
      throw const SqliteSnapshotException('column_limit');
    }
    final namesLowercase = declaredNames
        .map((column) => (column['name'] as String).toLowerCase())
        .toSet();
    final aliases = [
      'rowid',
      '_rowid_',
      'oid',
    ].where((name) => !namesLowercase.contains(name));
    if (aliases.isEmpty)
      throw const SqliteSnapshotException('order_unavailable');
    order = _identifier(aliases.first);
  } else {
    final key = columns.where((column) => column.primaryKeyOrdinal > 0).toList()
      ..sort(
        (left, right) =>
            left.primaryKeyOrdinal.compareTo(right.primaryKeyOrdinal),
      );
    if (key.isEmpty) throw const SqliteSnapshotException('order_unavailable');
    order = key.map((column) => _identifier(column.name)).join(', ');
  }
  // sqlite3 materializes the cursor row on the Dart side. Read only lengths
  // first so wide rows cannot allocate all their cell values before budgeting.
  final fields = projection.map(_identifier).toList();
  final lengths = fields
      .map((field) => 'COALESCE(length(CAST($field AS BLOB)), 0) + 16')
      .join(' + ');
  final from = 'FROM main.${_identifier(table)}';
  final sizeCheck = database.select(
    'SELECT $lengths AS row_bytes $from ORDER BY $order LIMIT ? OFFSET ?',
    [limit + 1, offset],
  );
  final selectedCount = sizeCheck.length > limit ? limit : sizeCheck.length;
  var bytes = 0;
  for (final row in sizeCheck.take(selectedCount)) {
    final size = row['row_bytes'] as int;
    if (size > maxBytes - bytes) {
      throw const SqliteSnapshotException('page_byte_limit');
    }
    bytes += size;
  }

  final statement = database.prepare(
    'SELECT ${fields.join(', ')} $from '
    'ORDER BY $order LIMIT ? OFFSET ?',
  );
  try {
    final cursor = statement.selectCursor([selectedCount, offset]);
    final rows = <List<TypedValue>>[];
    while (cursor.moveNext()) {
      rows.add(cursor.current.values.map(_value).toList(growable: false));
    }
    if (rows.length != selectedCount) {
      throw const SqliteSnapshotException('snapshot_changed');
    }
    return SqliteSnapshotPage(
      rows: rows,
      nextOffset: sizeCheck.length > limit ? offset + rows.length : null,
    );
  } finally {
    statement.close();
  }
});

T _readSnapshot<T>(
  String path,
  SqliteFileStamp? expected,
  T Function(Database database, SqliteFileStamp stamp) read,
) {
  final file = File(path);
  final stamp = _stamp(file);
  if (expected != null && stamp != expected) {
    throw const SqliteSnapshotException('snapshot_changed');
  }
  final uri = file.uri.replace(queryParameters: const {'immutable': '1'});
  final database = sqlite3.open(
    uri.toString(),
    uri: true,
    mode: OpenMode.readOnly,
  );
  try {
    database.config.doubleQuotedStringLiterals = false;
    database.execute('PRAGMA trusted_schema = OFF');
    database.execute('PRAGMA query_only = ON');
    final result = read(database, stamp);
    if (_stamp(file) != stamp)
      throw const SqliteSnapshotException('snapshot_changed');
    return result;
  } finally {
    database.close();
  }
}

SqliteFileStamp _stamp(File file) {
  if (!file.isAbsolute ||
      FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      file.resolveSymbolicLinksSync() != file.path ||
      ['-wal', '-shm', '-journal'].any(
        (suffix) =>
            FileSystemEntity.typeSync(file.path + suffix, followLinks: false) !=
            FileSystemEntityType.notFound,
      )) {
    throw const SqliteSnapshotException('snapshot_unavailable');
  }
  final stat = file.statSync();
  if (stat.size < 100 || stat.size > _maxSourceFileBytes) {
    throw const SqliteSnapshotException('snapshot_size');
  }
  return (size: stat.size, modified: stat.modified, changed: stat.changed);
}

List<SqliteSnapshotColumn> _columns(Database database, String table) {
  final rows = database.select(
    'SELECT name, type, "notnull", pk FROM pragma_table_xinfo(?, ?) '
    'WHERE hidden = 0 ORDER BY cid LIMIT 257',
    [table, 'main'],
  );
  if (rows.length > 256 || rows.isEmpty) {
    throw const SqliteSnapshotException('column_limit');
  }
  return [
    for (final row in rows)
      SqliteSnapshotColumn(
        name: row['name'] as String,
        declaredType: row['type'] as String,
        nullable: row['notnull'] == 0,
        primaryKeyOrdinal: row['pk'] as int,
      ),
  ];
}

String _identifier(String value) {
  if (value.isEmpty || value.length > 256 || value.contains('\u0000')) {
    throw const SqliteSnapshotException('identifier_invalid');
  }
  return '"${value.replaceAll('"', '""')}"';
}

TypedValue _value(Object? value) => switch (value) {
  null => const NullValue(),
  int integer => IntegerValue(integer),
  double real when real.isFinite => DecimalValue(real.toString()),
  String text => TextValue(text),
  Uint8List binary => BinaryValue(binary),
  _ => throw const SqliteSnapshotException('cell_type_denied'),
};
