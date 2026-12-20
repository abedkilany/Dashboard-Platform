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

/// Uses the packaged native host to sample one approved relational table.
/// Each request has its own process and read-only database transaction.
final class ProjectRelationalSource {
  ProjectRelationalSource({
    required this.profiles,
    required this.vault,
    required this.privacy,
    required this.authorize,
    required String hostExecutablePath,
  }) : _host = FixedWindowsProviderHostFactory(
         executablePath: hostExecutablePath,
       );

  final ConnectionProfilePort profiles;
  final CredentialVaultPort vault;
  final SourcePrivacyAuthority privacy;
  final AuthorizeRelationalSnapshot authorize;
  final ProviderHostProcessFactory _host;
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
}
