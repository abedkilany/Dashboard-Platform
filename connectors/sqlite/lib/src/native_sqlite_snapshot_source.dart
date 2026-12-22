import 'dart:isolate';
import 'dart:math' as math;

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'sqlite_read_only_policy.dart';
import 'sqlite_snapshot_database.dart';
import 'sqlite_snapshot_types.dart';

typedef AuthorizeSqliteSnapshot = Future<bool> Function(
  SourceGenerationStamp generation,
  String? table,
  List<String> projection,
  OperationContext context,
);

/// Native reader for finalized SQLite snapshots chosen by the authorized host.
final class NativeSqliteSnapshotSource {
  const NativeSqliteSnapshotSource({
    required this.profiles,
    required this.authorize,
  });

  final ConnectionProfilePort profiles;
  final AuthorizeSqliteSnapshot authorize;

  Future<SqliteSnapshotCatalog> catalog(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    const projection = <String>[];
    final path = await _resolve(generation, null, projection, context);
    final catalog = await _run(() => readSqliteSnapshotCatalog(path), context);
    if (await _resolve(generation, null, projection, context) != path) {
      throw const SqliteSnapshotException('authority_changed');
    }
    return catalog;
  }

  Future<SqliteSnapshotPage> readPage({
    required SourceGenerationStamp generation,
    required SqliteFileStamp expected,
    required String table,
    required Iterable<String> projection,
    required OperationContext context,
    int offset = 0,
    int limit = 100,
  }) async {
    final columns = List<String>.unmodifiable(projection.take(257));
    final budget = context.budget;
    final rowLimit = math.min(1000, budget?.maxRows ?? 1000);
    final maxBytes = math.min(
      2 * 1024 * 1024,
      budget?.maxBytes ?? 2 * 1024 * 1024,
    );
    if (!_id(table) ||
        columns.isEmpty ||
        columns.length > 256 ||
        columns.toSet().length != columns.length ||
        columns.any((id) => !_id(id)) ||
        offset < 0 ||
        limit < 1 ||
        limit > 500 ||
        offset >= rowLimit ||
        limit > rowLimit - offset ||
        maxBytes < 1) {
      throw const SqliteSnapshotException('page_scope_denied');
    }
    final path = await _resolve(generation, table, columns, context);
    final page = await _run(
      () => readSqliteSnapshotPage(
        path: path,
        expected: expected,
        table: table,
        projection: columns,
        offset: offset,
        limit: limit,
        maxBytes: maxBytes,
      ),
      context,
    );
    if (await _resolve(generation, table, columns, context) != path) {
      throw const SqliteSnapshotException('authority_changed');
    }
    if (page.nextOffset case final next? when next >= rowLimit) {
      throw const SqliteSnapshotException('page_row_limit');
    }
    return page;
  }

  Future<String> _resolve(
    SourceGenerationStamp stamp,
    String? table,
    List<String> projection,
    OperationContext context,
  ) async {
    context.checkActive();
    validateResolvedGeneration(stamp);
    if (context.projectId != stamp.projectId ||
        context.principalId?.isNotEmpty != true ||
        context.roleId?.isNotEmpty != true ||
        !context.sourceScope.contains(stamp.sourceId) ||
        !await authorize(stamp, table, projection, context)) {
      throw const SqliteSnapshotException('authority_denied');
    }
    final profile = await profiles.getById(stamp.profileId, context);
    context.checkActive();
    if (profile == null ||
        profile.providerId != 'sqlite' ||
        profile.projectId != stamp.projectId ||
        profile.id != stamp.profileId ||
        profile.incarnationId != stamp.incarnationId ||
        profile.revision != stamp.profileRevision ||
        profile.credential != null ||
        profile.endpoint.scheme != 'file' ||
        profile.endpoint.hasQuery ||
        profile.endpoint.hasFragment ||
        profile.endpoint.host.isNotEmpty ||
        profile.endpoint.userInfo.isNotEmpty) {
      throw const SqliteSnapshotException('profile_unavailable');
    }
    return SqliteReadOnlyPolicy.validate(profile.endpoint.toFilePath())
        .databasePath;
  }

  static bool _id(String value) =>
      value.isNotEmpty && value.length <= 256 && !value.contains('\u0000');

  static Future<T> _run<T>(
    T Function() operation,
    OperationContext context,
  ) async {
    context.checkActive();
    final remaining = context.deadlineUtc.difference(DateTime.now().toUtc());
    final configured = context.budget?.timeout ?? const Duration(seconds: 30);
    final timeout = remaining < configured ? remaining : configured;
    try {
      final result = await Isolate.run(operation).timeout(timeout);
      context.checkActive();
      return result;
    } on SqliteSnapshotException {
      rethrow;
    } on Object {
      context.checkActive();
      throw const SqliteSnapshotException('snapshot_read_failed');
    }
  }
}
