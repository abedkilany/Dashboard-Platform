import 'dart:io';
import 'dart:typed_data';

import 'package:dashboard_connector_csv/csv_import.dart';
import 'package:dashboard_connector_excel/excel.dart';
import 'package:dashboard_connector_json/json_import.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';

/// Resolves only platform-owned input references in the current operation.
typedef OpenLocalImportBytes = Stream<List<int>> Function(
  InputRef input,
  OperationContext context,
);

final class LocalImportReader {
  const LocalImportReader({required this.openInput, this.sheetName});
  final OpenLocalImportBytes openInput;
  final String? sheetName;

  Stream<Map<String, Object?>> read(
    InputRef input,
    LocalImportFormat format,
    int maxInputBytes,
    OperationContext context,
  ) async* {
    if (maxInputBytes < 1 ||
        maxInputBytes > ProjectLocalDatasetStore.maxInputBytes) {
      throw const LocalDatasetException('invalid_limits');
    }
    final bytes = BytesBuilder(copy: true);
    await for (final chunk in openInput(input, context)) {
      context.checkActive();
      if (chunk.length > maxInputBytes - bytes.length) {
        throw const LocalDatasetException('input_limit');
      }
      bytes.add(chunk);
    }
    context.checkActive();
    final data = bytes.takeBytes();
    switch (format) {
      case LocalImportFormat.csv:
        final table = parseCsv(data, maxBytes: maxInputBytes);
        for (final row in table.rows) {
          context.checkActive();
          yield {
            for (var i = 0; i < table.columns.length; i++)
              table.columns[i]: row[i],
          };
        }
      case LocalImportFormat.json:
        for (final row in parseJsonRows(data, maxBytes: maxInputBytes)) {
          context.checkActive();
          yield row;
        }
      case LocalImportFormat.xlsx:
        for (final row in const XlsxWorksheetReader().read(
          data,
          sheetName: sheetName,
        )) {
          context.checkActive();
          yield row;
        }
    }
  }
}

/// Composes the platform input resolver with the isolated import store.
/// The host supplies current source and dataset authorization.
ProjectLocalDatasetStore composeLocalImport({
  required Directory privateDirectory,
  required OpenLocalImportBytes openInput,
  required AuthorizeLocalDataset authorize,
  String? sheetName,
}) {
  final reader = LocalImportReader(openInput: openInput, sheetName: sheetName);
  return ProjectLocalDatasetStore(
    privateDirectory: privateDirectory,
    readInput: reader.read,
    authorize: authorize,
  );
}

/// Composes the same readers with a dedicated Drift SQLite local-source DB.
SqliteLocalDatasetStore composeSqliteLocalImport({
  required LocalDatasetSqlPort database,
  required OpenLocalImportBytes openInput,
  required AuthorizeLocalDataset authorize,
  String? sheetName,
}) {
  final reader = LocalImportReader(openInput: openInput, sheetName: sheetName);
  return SqliteLocalDatasetStore(
    database: database,
    readInput: reader.read,
    authorize: authorize,
  );
}
