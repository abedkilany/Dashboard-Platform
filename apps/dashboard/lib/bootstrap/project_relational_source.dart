import 'dart:convert';
import 'dart:math' as math;

import 'package:dashboard_connector_sql_server/sql_server.dart';
import 'package:dashboard_security_engine/security_engine.dart'
    show SourcePrivacyAuthority, SourcePrivacyAuthorizationState;

typedef AuthorizeRelationalSnapshot = Future<bool> Function(
  SourceGenerationStamp generation,
  CredentialReference credential,
  String schema,
  String table,
  List<String> projection,
  OperationContext context,
);

typedef AuthorizeRelationalCatalog = Future<bool> Function(
  SourceGenerationStamp generation,
  String schema,
  OperationContext context,
);

final class RelationalCatalogObject {
  const RelationalCatalogObject({required this.name, required this.kind});
  final String name;
  final String kind;
}

final class RelationalCatalogPage {
  const RelationalCatalogPage({
    required this.fingerprint,
    required this.total,
    required this.objects,
    required this.nextCursor,
  });
  final String fingerprint;
  final int total;
  final List<RelationalCatalogObject> objects;
  final String? nextCursor;
}

final class RelationalCatalogHostPage {
  const RelationalCatalogHostPage({
    required this.fingerprint,
    required this.total,
    required this.objects,
    required this.nextOffset,
  });
  final String fingerprint;
  final int total;
  final List<RelationalCatalogObject> objects;
  final int? nextOffset;
}

/// Strict decoder for one bounded page from the native provider host.
final class RelationalCatalogHostPageCodec {
  const RelationalCatalogHostPageCodec();

  RelationalCatalogHostPage? decode(
    Map<String, Object?> response, {
    required int offset,
    required int limit,
  }) {
    if (response.length != 5 ||
        response['schemaVersion'] != 1 ||
        response['fingerprint'] is! String ||
        response['total'] is! int ||
        response['objects'] is! List<Object?> ||
        (response['nextOffset'] != null && response['nextOffset'] is! int)) {
      return null;
    }
    final fingerprint = response['fingerprint'] as String;
    final total = response['total'] as int;
    final rawObjects = response['objects'] as List<Object?>;
    final nextOffset = response['nextOffset'] as int?;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint) ||
        total < 0 ||
        total > 1000 ||
        offset < 0 ||
        offset > total ||
        limit < 1 ||
        limit > 100 ||
        rawObjects.length > limit ||
        offset + rawObjects.length > total) {
      return null;
    }
    final objects = <RelationalCatalogObject>[];
    final names = <String>{};
    for (final raw in rawObjects) {
      if (raw is! Map<String, Object?> ||
          raw.length != 2 ||
          raw['name'] is! String ||
          raw['kind'] != 'table') {
        return null;
      }
      final name = raw['name'] as String;
      if (!_catalogIdentifier(name) || !names.add(name)) return null;
      objects.add(RelationalCatalogObject(name: name, kind: 'table'));
    }
    if (nextOffset == null) {
      if (offset + objects.length != total) return null;
    } else if (nextOffset != offset + objects.length ||
        nextOffset <= offset ||
        nextOffset >= total) {
      return null;
    }
    return RelationalCatalogHostPage(
      fingerprint: fingerprint,
      total: total,
      objects: List<RelationalCatalogObject>.unmodifiable(objects),
      nextOffset: nextOffset,
    );
  }

  static bool _catalogIdentifier(String input) =>
      input.isNotEmpty &&
      input.length <= 128 &&
      !input.contains(RegExp(r'[\x00-\x1f\x7f]'));
}

/// Uses the packaged native host to sample one approved relational table.
/// Each request has its own process and read-only database transaction.
final class ProjectRelationalSource {
  ProjectRelationalSource({
    required this.profiles,
    required this.vault,
    required this.privacy,
    required this.authorize,
    required this.authorizeCatalog,
    required String relationalHostExecutablePath,
  }) : _host = FixedWindowsProviderHostFactory(
         executablePath: relationalHostExecutablePath,
       );

  final ConnectionProfilePort profiles;
  final CredentialVaultPort vault;
  final SourcePrivacyAuthority privacy;
  final AuthorizeRelationalSnapshot authorize;
  final AuthorizeRelationalCatalog authorizeCatalog;
  final ProviderHostProcessFactory _host;
  final Map<String, _RelationalCatalogCursor> _catalogCursors = {};
  final math.Random _cursorRandom = math.Random.secure();

  /// Invalidates outstanding app-side continuations for one source generation.
  /// Provider work is short lived and owns no session after its operation ends.
  void invalidateSource(String sourceId) {
    _catalogCursors.removeWhere((_, cursor) => cursor.sourceId == sourceId);
  }

  /// Clears every retained continuation when the authenticated project owner
  /// closes this adapter.
  void close() => _catalogCursors.clear();

  /// Reads one schema catalog page under a fresh catalog grant and privacy
  /// check. Continuations are app-issued, single-use references; the host is
  /// asked to re-read the provider catalog on every page and return its stable
  /// fingerprint before the page can be released.
  Future<EngineResult<RelationalCatalogPage>> catalog({
    required SourceGenerationStamp generation,
    required String schema,
    required OperationContext context,
    int limit = 100,
    String? cursor,
  }) async {
    if (!_identifier(schema) ||
        limit < 1 ||
        limit > 100 ||
        limit > (context.budget?.maxRows ?? 100) ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != generation.sourceId) {
      return _catalogDenied;
    }
    final projectId = context.projectId;
    final principalId = context.principalId;
    final roleId = context.roleId;
    if (projectId == null || principalId == null || roleId == null) {
      return _catalogDenied;
    }
    var offset = 0;
    String? expectedFingerprint;
    if (cursor != null) {
      final binding = _catalogCursors.remove(cursor);
      if (binding == null ||
          !binding.expiresAtUtc.isAfter(DateTime.now().toUtc()) ||
          binding.projectId != projectId ||
          binding.principalId != principalId ||
          binding.roleId != roleId ||
          binding.sourceId != generation.sourceId ||
          !_sameGeneration(binding.generation, generation) ||
          binding.schema != schema ||
          binding.limit != limit) {
        return _catalogDenied;
      }
      offset = binding.offset;
      expectedFingerprint = binding.fingerprint;
    }

    try {
      context.checkActive();
      final profile = await _currentProfile(generation, context);
      if (profile == null) return _catalogDenied;
      final credential = profile.credential!;
      final evidence = await privacy.resolveCurrent(generation, context);
      if (evidence == null || evidence.generation != generation) {
        return _catalogDenied;
      }
      Future<bool> currentAuthority() async {
        context.checkActive();
        final current = await _currentProfile(generation, context);
        if (current == null ||
            current.endpoint != profile.endpoint ||
            current.database != profile.database ||
            current.credential?.id != credential.id ||
            !await authorizeCatalog(generation, schema, context)) {
          return false;
        }
        final decision = await privacy.authorizeMaterialization(
          evidence,
          context,
        );
        context.checkActive();
        return decision.state == SourcePrivacyAuthorizationState.granted &&
            decision.policyRevision == evidence.policyRevision &&
            decision.evidenceId == evidence.evidenceId;
      }

      if (!await currentAuthority()) return _catalogDenied;
      final material = await vault.read(credential, context);
      if (material == null) return _catalogDenied;
      List<int>? password;
      FramedHostTransport? transport;
      Map<String, Object?>? payload;
      try {
        if (!await currentAuthority()) return _catalogDenied;
        final username = profile.parameters['username'];
        if (username is! TextParameterValue || !_identifier(username.value)) {
          return _catalogDenied;
        }
        final remaining = context.deadlineUtc.difference(
          DateTime.now().toUtc(),
        );
        final allowed = context.budget?.timeout ?? const Duration(seconds: 30);
        final seconds = math.min(
          30,
          math.min(remaining.inSeconds, allowed.inSeconds),
        );
        if (seconds < 1) return _catalogDenied;
        password = material.exposeForVault();
        if (password.isEmpty || password.length > 8192) return _catalogDenied;
        payload = {
          'provider': profile.providerId,
          'host': profile.endpoint.host,
          'port': profile.endpoint.port,
          'database': profile.database,
          'schema': schema,
          'username': username.value,
          'password': utf8.decode(password),
          'offset': offset,
          'limit': limit,
          'timeoutSeconds': seconds,
        };
        transport = await FramedHostTransport.start(
          _host,
          context,
          expectedHost: 'relational_snapshot',
        );
        if (!await currentAuthority()) return _catalogDenied;
        final response = await transport.request('schema', payload, context);
        if (!await currentAuthority()) return _catalogDenied;
        final decoded = const RelationalCatalogHostPageCodec().decode(
          response,
          offset: offset,
          limit: limit,
        );
        if (decoded == null ||
            (expectedFingerprint != null &&
                decoded.fingerprint != expectedFingerprint)) {
          return _catalogDenied;
        }
        final next = decoded.nextOffset;
        final nextCursor = next == null
            ? null
            : _issueCatalogCursor(
                generation: generation,
                context: context,
                schema: schema,
                limit: limit,
                fingerprint: decoded.fingerprint,
                offset: next,
              );
        return EngineResult.success(
          RelationalCatalogPage(
            fingerprint: decoded.fingerprint,
            total: decoded.total,
            objects: decoded.objects,
            nextCursor: nextCursor,
          ),
        );
      } finally {
        payload?.remove('password');
        if (password != null) password.fillRange(0, password.length, 0);
        material.dispose();
        await transport?.close();
      }
    } on Object {
      return _catalogDenied;
    }
  }

  static const _providers = {'postgresql', 'mysql', 'mariadb', 'oracle'};

  Future<EngineResult<QueryBatch>> sample({
    required SourceGenerationStamp generation,
    required String schema,
    required String table,
    required List<String> projection,
    required OperationContext context,
    int limit = 100,
  }) async {
    if (!_identifier(schema) ||
        !_identifier(table) ||
        projection.isEmpty ||
        projection.length > 128 ||
        projection.any((column) => !_identifier(column)) ||
        projection.toSet().length != projection.length ||
        limit < 1 ||
        limit > 500 ||
        limit > (context.budget?.maxRows ?? 500))
      return _denied;
    final columns = List<String>.unmodifiable(projection);
    try {
      context.checkActive();
      final profile = await _currentProfile(generation, context);
      if (profile == null) return _denied;
      final credential = profile.credential!;
      final evidence = await privacy.resolveCurrent(generation, context);
      if (evidence == null || evidence.generation != generation) return _denied;
      Future<bool> currentAuthority() async {
        context.checkActive();
        final current = await _currentProfile(generation, context);
        if (current == null ||
            current.endpoint != profile.endpoint ||
            current.database != profile.database ||
            current.credential?.id != credential.id ||
            !await authorize(
              generation,
              credential,
              schema,
              table,
              columns,
              context,
            )) {
          return false;
        }
        final decision = await privacy.authorizeMaterialization(
          evidence,
          context,
        );
        context.checkActive();
        return decision.state == SourcePrivacyAuthorizationState.granted &&
            decision.policyRevision == evidence.policyRevision &&
            decision.evidenceId == evidence.evidenceId;
      }

      if (!await currentAuthority()) return _denied;
      final material = await vault.read(credential, context);
      if (material == null) return _denied;
      List<int>? password;
      FramedHostTransport? transport;
      Map<String, Object?>? payload;
      try {
        if (!await currentAuthority()) return _denied;
        final username = profile.parameters['username'];
        if (username is! TextParameterValue || !_identifier(username.value))
          return _denied;
        final remaining = context.deadlineUtc.difference(
          DateTime.now().toUtc(),
        );
        final allowed = context.budget?.timeout ?? const Duration(seconds: 30);
        final seconds = math.min(
          30,
          math.min(remaining.inSeconds, allowed.inSeconds),
        );
        final bytes = math.min(
          768 * 1024,
          context.budget?.maxBytes ?? 768 * 1024,
        );
        if (seconds < 1 || bytes < 1) return _denied;
        password = material.exposeForVault();
        if (password.isEmpty || password.length > 8192) return _denied;
        payload = {
          'provider': profile.providerId,
          'host': profile.endpoint.host,
          'port': profile.endpoint.port,
          'database': profile.database,
          'schema': schema,
          'table': table,
          'columns': columns,
          'username': username.value,
          'password': utf8.decode(password),
          'limit': limit,
          'maxBytes': bytes,
          'timeoutSeconds': seconds,
        };
        transport = await FramedHostTransport.start(
          _host,
          context,
          expectedHost: 'relational_snapshot',
        );
        if (!await currentAuthority()) return _denied;
        final response = await transport.request('execute', payload, context);
        if (!await currentAuthority()) return _denied;
        return EngineResult.success(
          _decode(response, generation, schema, table, columns, limit),
        );
      } finally {
        payload?.remove('password');
        if (password != null) password.fillRange(0, password.length, 0);
        material.dispose();
        await transport?.close();
      }
    } on Object {
      return _denied;
    }
  }

  Future<ConnectionProfile?> _currentProfile(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    validateResolvedGeneration(generation);
    if (generation.projectId != context.projectId ||
        context.principalId?.isNotEmpty != true ||
        context.roleId?.isNotEmpty != true ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != generation.sourceId)
      return null;
    final profile = await profiles.getById(generation.profileId, context);
    context.checkActive();
    if (profile == null ||
        profile.projectId != generation.projectId ||
        profile.id != generation.profileId ||
        profile.incarnationId != generation.incarnationId ||
        profile.revision != generation.profileRevision ||
        !_providers.contains(profile.providerId) ||
        profile.credential?.providerId != profile.providerId ||
        profile.credential?.id.isNotEmpty != true ||
        profile.endpoint.scheme != profile.providerId ||
        profile.endpoint.host.isEmpty ||
        profile.endpoint.port < 1 ||
        profile.endpoint.port > 65535 ||
        profile.endpoint.userInfo.isNotEmpty ||
        profile.endpoint.hasQuery ||
        profile.endpoint.hasFragment ||
        profile.database == null ||
        !_identifier(profile.database!))
      return null;
    return profile;
  }

  static QueryBatch _decode(
    Map<String, Object?> response,
    SourceGenerationStamp generation,
    String schema,
    String table,
    List<String> expected,
    int limit,
  ) {
    if (response
        case {
          'columns': final List<Object?> columns,
          'rows': final List<Object?> rows,
          'partial': final bool partial,
        }
        when response.length == 3 &&
            columns.length == expected.length &&
            rows.length <= limit) {
      final projection = <QueryColumn>[];
      for (var index = 0; index < expected.length; index++) {
        if (columns[index]
            case {
              'name': final String name,
              'logicalType': final String type,
              'nullable': final bool nullable,
            }
            when name == expected[index] &&
                const {
                  'integer',
                  'decimal',
                  'text',
                  'boolean',
                  'date',
                  'datetime',
                  'time',
                }.contains(type)) {
          final identity = jsonEncode([
            generation.sourceId,
            schema,
            table,
            name,
          ]);
          projection.add(
            QueryColumn(
              id: 'relational:${base64Url.encode(utf8.encode(identity))}',
              name: name,
              logicalType: type,
              nullable: nullable,
            ),
          );
        } else {
          throw const FormatException('Provider column mismatch.');
        }
      }
      return QueryBatch(
        columns: projection,
        rows: rows
            .map((row) {
              if (row is! List<Object?> || row.length != projection.length) {
                throw const FormatException('Provider row mismatch.');
              }
              return [
                for (var index = 0; index < row.length; index++)
                  _decodeCell(row[index], projection[index]),
              ];
            })
            .toList(growable: false),
        partial: partial,
        warnings: partial ? const ['query_limit_reached'] : const [],
      );
    }
    throw const FormatException('Provider response mismatch.');
  }

  static TypedValue _decodeCell(Object? wire, QueryColumn column) {
    final value = SqlServerExecuteCodec.parseTypedValue(wire);
    final matches = switch (value) {
      NullValue() => column.nullable,
      IntegerValue() => column.logicalType == 'integer',
      DecimalValue() => column.logicalType == 'decimal',
      TextValue() => column.logicalType == 'text',
      BooleanValue() => column.logicalType == 'boolean',
      DateOnlyValue() => column.logicalType == 'date',
      DateTimeValue() => column.logicalType == 'datetime',
      TimeOnlyValue() => column.logicalType == 'time',
      _ => false,
    };
    if (!matches) throw const FormatException('Provider cell kind mismatch.');
    return value;
  }

  String _issueCatalogCursor({
    required SourceGenerationStamp generation,
    required OperationContext context,
    required String schema,
    required int limit,
    required String fingerprint,
    required int offset,
  }) {
    final token = List<int>.generate(
      32,
      (_) => _cursorRandom.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final now = DateTime.now().toUtc();
    _catalogCursors.removeWhere((_, value) => !value.expiresAtUtc.isAfter(now));
    while (_catalogCursors.length >= 512) {
      _catalogCursors.remove(_catalogCursors.keys.first);
    }
    _catalogCursors[token] = _RelationalCatalogCursor(
      projectId: context.projectId!,
      principalId: context.principalId!,
      roleId: context.roleId!,
      sourceId: generation.sourceId!,
      generation: generation,
      schema: schema,
      limit: limit,
      fingerprint: fingerprint,
      offset: offset,
      expiresAtUtc: now.add(const Duration(minutes: 2)),
    );
    return token;
  }

  static bool _sameGeneration(
    SourceGenerationStamp left,
    SourceGenerationStamp right,
  ) =>
      left.projectId == right.projectId &&
      left.profileId == right.profileId &&
      left.incarnationId == right.incarnationId &&
      left.profileRevision == right.profileRevision &&
      left.sourceId == right.sourceId;

  static bool _identifier(String input) =>
      input.isNotEmpty &&
      input.length <= 128 &&
      !input.contains(RegExp(r'[\x00-\x1f\x7f]'));

  static const _denied = EngineResult<QueryBatch>.failure(
    EngineFailure(
      code: 'relational.snapshot_unavailable',
      message: 'The authorized relational sample is unavailable.',
    ),
  );

  static const _catalogDenied = EngineResult<RelationalCatalogPage>.failure(
    EngineFailure(
      code: 'relational.catalog_unavailable',
      message: 'The authorized relational catalog is unavailable.',
    ),
  );
}

final class _RelationalCatalogCursor {
  const _RelationalCatalogCursor({
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.sourceId,
    required this.generation,
    required this.schema,
    required this.limit,
    required this.fingerprint,
    required this.offset,
    required this.expiresAtUtc,
  });

  final String projectId, principalId, roleId, sourceId, schema, fingerprint;
  final SourceGenerationStamp generation;
  final int limit, offset;
  final DateTime expiresAtUtc;
}
