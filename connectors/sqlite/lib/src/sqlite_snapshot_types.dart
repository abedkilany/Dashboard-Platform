import 'package:dashboard_contracts/dashboard_contracts.dart';

typedef SqliteFileStamp = ({int size, DateTime modified, DateTime changed});

final class SqliteSnapshotTable {
  SqliteSnapshotTable(this.name, Iterable<SqliteSnapshotColumn> columns)
    : columns = List.unmodifiable(columns);

  final String name;
  final List<SqliteSnapshotColumn> columns;
}

final class SqliteSnapshotColumn {
  const SqliteSnapshotColumn({
    required this.name,
    required this.declaredType,
    required this.nullable,
    required this.primaryKeyOrdinal,
  });

  final String name;
  final String declaredType;
  final bool nullable;
  final int primaryKeyOrdinal;
}

final class SqliteSnapshotCatalog {
  SqliteSnapshotCatalog(this.stamp, Iterable<SqliteSnapshotTable> tables)
    : tables = List.unmodifiable(tables);

  final SqliteFileStamp stamp;
  final List<SqliteSnapshotTable> tables;
}

final class SqliteSnapshotPage {
  SqliteSnapshotPage({
    required Iterable<Iterable<TypedValue>> rows,
    required this.nextOffset,
  }) : rows = List.unmodifiable(rows.map(List<TypedValue>.unmodifiable));

  final List<List<TypedValue>> rows;
  final int? nextOffset;
}

final class SqliteSnapshotException implements Exception {
  const SqliteSnapshotException(this.code);
  final String code;

  @override
  String toString() => 'SqliteSnapshotException($code)';
}
