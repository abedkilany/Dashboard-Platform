import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

enum LocalImportFormat { csv, json, xlsx }

enum LocalDatasetOperation { importData, readData }

/// The adapter must resolve the platform-owned input reference, enforce the
/// byte ceiling while reading, and reject malformed files without writing them.
typedef ReadLocalImportRows = Stream<Map<String, Object?>> Function(
  InputRef input,
  LocalImportFormat format,
  int maxInputBytes,
  OperationContext context,
);

/// Consults current project policy for the exact input or dataset identity.
typedef AuthorizeLocalDataset = Future<bool> Function(
  LocalDatasetOperation operation,
  String sourceId,
  String resourceId,
  OperationContext context,
);

final class LocalDatasetRef {
  const LocalDatasetRef({
    required this.id,
    required this.sourceId,
    required this.rows,
  });
  final String id;
  final String sourceId;
  final int rows;
}

final class LocalDatasetException implements Exception {
  const LocalDatasetException(this.code);
  final String code;
  @override
  String toString() => 'LocalDatasetException($code)';
}

/// Stores imported rows in a dedicated app-private directory. Project metadata
/// never contains row data. A same-directory rename publishes a complete file.
final class ProjectLocalDatasetStore {
  ProjectLocalDatasetStore({
    required this.privateDirectory,
    required this.readInput,
    required this.authorize,
    Random? random,
  }) : _random = random ?? Random.secure();

  final Directory privateDirectory;
  final ReadLocalImportRows readInput;
  final AuthorizeLocalDataset authorize;
  final Random _random;

  static const maxInputBytes = 250 * 1024 * 1024;
  static const maxRows = 100000;
  static const maxRowBytes = 2 * 1024 * 1024;
  static const maxStoredBytes = 512 * 1024 * 1024;

  String _project(OperationContext context, String source) {
    context.checkActive();
    final project = context.projectId;
    if (project == null ||
        project.isEmpty ||
        project.length > 256 ||
        context.principalId == null ||
        context.principalId!.isEmpty ||
        context.roleId == null ||
        context.roleId!.isEmpty ||
        source.isEmpty ||
        source.length > 256 ||
        !context.sourceScope.contains(source)) {
      throw const LocalDatasetException('scope_denied');
    }
    return project;
  }

  Directory _directory(String project) => Directory.fromUri(
    privateDirectory.absolute.uri
        .resolve('imports-v1/')
        .resolve(base64Url.encode(utf8.encode(project)) + '/'),
  );

  Future<void> _allowed(
    LocalDatasetOperation operation,
    String source,
    String resource,
    OperationContext context,
  ) async {
    _project(context, source);
    if (!await authorize(operation, source, resource, context)) {
      throw const LocalDatasetException('authorization_denied');
    }
    context.checkActive();
  }

  Future<LocalDatasetRef> importFile({
    required InputRef input,
    required LocalImportFormat format,
    required String sourceId,
    required OperationContext context,
    int byteLimit = maxInputBytes,
    int rowLimit = maxRows,
  }) async {
    final project = _project(context, sourceId);
    if (input.value.isEmpty ||
        byteLimit < 1 ||
        byteLimit > maxInputBytes ||
        rowLimit < 1 ||
        rowLimit > maxRows) {
      throw const LocalDatasetException('invalid_limits');
    }
    await _allowed(
      LocalDatasetOperation.importData,
      sourceId,
      input.value,
      context,
    );
    final directory = _directory(project);
    File? staging;
    File? published;
    RandomAccessFile? file;
    var committed = false;
    var storedBytes = 0;
    try {
      await directory.create(recursive: true);
      final id = List.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final pending = File.fromUri(directory.uri.resolve(id + '.pending'));
      final destination = File.fromUri(directory.uri.resolve(id + '.jsonl'));
      if (await destination.exists())
        throw const LocalDatasetException('identity_conflict');
      await pending.create(exclusive: true);
      staging = pending;
      file = await pending.open(mode: FileMode.writeOnly);
      Future<void> writeLine(Object value) async {
        final bytes = utf8.encode(jsonEncode(value) + '\n');
        if (bytes.length > maxRowBytes ||
            bytes.length > maxStoredBytes - storedBytes) {
          throw const LocalDatasetException('row_limit');
        }
        await file!.writeFrom(bytes);
        storedBytes += bytes.length;
      }

      await writeLine({
        'version': 1,
        'project': project,
        'source': sourceId,
        'id': id,
      });
      var count = 0;
      await for (final row in readInput(input, format, byteLimit, context)) {
        context.checkActive();
        if (count >= rowLimit ||
            row.isEmpty ||
            row.length > 4096 ||
            row.keys.any((key) => key.isEmpty || key.length > 256) ||
            row.values.any(
              (value) =>
                  value != null &&
                  value is! String &&
                  value is! bool &&
                  value is! num,
            ) ||
            row.values.any(
              (value) => value is String && value.length > 1024 * 1024,
            ) ||
            row.values.any((value) => value is num && !value.isFinite)) {
          throw const LocalDatasetException('row_limit_or_type');
        }
        await writeLine(row);
        count++;
      }
      await file.flush();
      await file.close();
      file = null;
      await _allowed(
        LocalDatasetOperation.importData,
        sourceId,
        input.value,
        context,
      );
      if (await destination.exists())
        throw const LocalDatasetException('identity_conflict');
      published = await pending.rename(destination.path);
      staging = null;
      await _allowed(
        LocalDatasetOperation.importData,
        sourceId,
        input.value,
        context,
      );
      committed = true;
      return LocalDatasetRef(id: id, sourceId: sourceId, rows: count);
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on LocalDatasetException {
      rethrow;
    } on Object {
      throw const LocalDatasetException('import_failed');
    } finally {
      if (!committed && published != null) await _remove(published);
      if (file != null) {
        try {
          await file.close();
        } on Object {}
      }
      if (staging != null) await _remove(staging);
    }
  }

  Stream<Map<String, Object?>> readRows(
    LocalDatasetRef ref,
    OperationContext context,
  ) async* {
    final project = _project(context, ref.sourceId);
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(ref.id)) {
      throw const LocalDatasetException('invalid_identity');
    }
    await _allowed(
      LocalDatasetOperation.readData,
      ref.sourceId,
      ref.id,
      context,
    );
    final file = File.fromUri(
      _directory(project).uri.resolve(ref.id + '.jsonl'),
    );
    try {
      if (await file.length() > maxStoredBytes)
        throw const LocalDatasetException('invalid_dataset');
      final lines = file
          .openRead()
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      var header = false;
      var count = 0;
      await for (final line in lines) {
        context.checkActive();
        if (line.length > maxRowBytes)
          throw const LocalDatasetException('invalid_dataset');
        final value = jsonDecode(line);
        if (!header) {
          if (value is! Map ||
              value['version'] != 1 ||
              value['project'] != project ||
              value['source'] != ref.sourceId ||
              value['id'] != ref.id) {
            throw const LocalDatasetException('invalid_dataset');
          }
          header = true;
          continue;
        }
        if (value is! Map<String, Object?> || ++count > maxRows) {
          throw const LocalDatasetException('invalid_dataset');
        }
        await _allowed(
          LocalDatasetOperation.readData,
          ref.sourceId,
          ref.id,
          context,
        );
        yield Map<String, Object?>.unmodifiable(value);
      }
      if (!header || count != ref.rows)
        throw const LocalDatasetException('invalid_dataset');
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on LocalDatasetException {
      rethrow;
    } on Object {
      throw const LocalDatasetException('read_failed');
    }
  }

  Future<void> _remove(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on Object {}
  }
}
