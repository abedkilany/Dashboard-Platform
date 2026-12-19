import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../connection/sql_server_session_registry.dart';
import 'framed_host_transport.dart';
import 'sql_server_execute_codec.dart';
import 'sql_server_execute_frame_validator.dart';

/// Structural D03 binding callback from W02 R1.
typedef ResolveProviderExecuteFrame = Future<EngineResult<ContractPayload>> Function(
  SessionRef session,
  AuthorizedPlan plan,
  PageRequest page,
  OperationContext context,
);

/// Validates a registered execute frame and binds it to the connector session.
final class SqlServerExecuteTransport {
  const SqlServerExecuteTransport({
    required SqlServerSessionRegistry sessions,
    required ResolveProviderExecuteFrame? resolver,
  }) : _sessions = sessions, _resolver = resolver;

  final SqlServerSessionRegistry _sessions;
  final ResolveProviderExecuteFrame? _resolver;

  /// Executes exactly one bounded page from the D03 registered plan.
  /// Missing or stale authority fails before native I/O; the host session ID
  /// is inserted only by [SqlServerSessionRegistry].
  Stream<EngineResult<QueryBatch>> execute(
    SessionRef session,
    AuthorizedPlan plan,
    OperationContext context, {
    PageRequest page = const PageRequest(limit: 100),
  }) async* {
    final resolver = _resolver;
    if (resolver == null ||
        plan.schemaVersion != 2 ||
        plan.fields.keys.toSet().difference(const {'authorizationRef'}).isNotEmpty ||
        plan.fields['authorizationRef'] is! String ||
        (plan.fields['authorizationRef'] as String).isEmpty ||
        context.projectId == null ||
        context.principalId == null ||
        context.principalId!.trim().isEmpty ||
        context.modelRevision == null ||
        page.limit < 1 ||
        page.limit > 1000) {
      yield _queryFailure('provider_authorization_unavailable', false);
      return;
    }

    try {
      context.checkActive();
      final generation = await _sessions.generationForSession(session, context);
      final identity = await _sessions.identityForSession(session, context);
      if (generation == null ||
          identity == null ||
          generation.projectId != context.projectId ||
          generation.sourceId == null ||
          (context.sourceScope.isNotEmpty &&
              (context.sourceScope.length != 1 ||
                  context.sourceScope.single != generation.sourceId)) ||
          identity.kind != 'sql_server_login' ||
          identity.principal == null ||
          identity.principal!.trim().isEmpty) {
        yield _queryFailure('source_generation_changed', false);
        return;
      }

      // Resolve immediately before dispatch. The binder owns plan, grant,
      // schema, privacy, role and purpose checks; D02 independently rechecks
      // its profile generation and authenticated host binding below.
      final resolved = await resolver(session, plan, page, context);
      if (resolved is! EngineSuccess<ContractPayload>) {
        yield _queryFailure('provider_authorization_denied', false);
        return;
      }
      final firstFrame = SqlServerExecuteFrameValidator.validate(
        frame: resolved.value,
        generation: generation,
        context: context,
        page: page,
      );
      if (firstFrame == null) {
        yield _queryFailure('provider_authorization_denied', false);
        return;
      }

      // Re-resolve the same opaque plan immediately before I/O. This catches
      // grant/schema revocation between initial binding and host dispatch.
      final current = await resolver(session, plan, page, context);
      if (current is! EngineSuccess<ContractPayload>) {
        yield _queryFailure('provider_authorization_denied', false);
        return;
      }
      final currentFrame = SqlServerExecuteFrameValidator.validate(
        frame: current.value,
        generation: generation,
        context: context,
        page: page,
      );
      if (currentFrame == null || !_sameJson(firstFrame, currentFrame)) {
        yield _queryFailure('provider_authorization_changed', false);
        return;
      }

      final payload = currentFrame['payload']! as Map<String, Object?>;
      final requestId = currentFrame['requestId']! as String;
      final native = await _sessions.request(
        session,
        'execute',
        payload,
        context,
        requestId: requestId,
      );
      final batch = SqlServerExecuteCodec.parseQueryBatch(native);
      final requestPayload = currentFrame['payload']! as Map<String, Object?>;
      final expectedColumns = requestPayload['projection']! as List<Object?>;
      if (batch.rows.length > page.limit ||
          batch.columns.length != expectedColumns.length ||
          !List<int>.generate(expectedColumns.length, (index) => index).every(
            (index) => expectedColumns[index] == batch.columns[index].id,
          ) ||
          (batch.continuation != null && !batch.partial) ||
          (batch.partial && batch.continuation == null &&
              !batch.warnings.contains('query_limit_reached')) ||
          (batch.partial && batch.rows.isEmpty) ||
          (batch.continuation != null && batch.rows.length != page.limit)) {
        throw const HostTransportException('provider_protocol_error');
      }

      // Do not expose a page after a mid-I/O authority or generation change.
      final after = await resolver(session, plan, page, context);
      final afterGeneration = await _sessions.generationForSession(session, context);
      final afterFrame = after is EngineSuccess<ContractPayload>
          ? SqlServerExecuteFrameValidator.validate(
                frame: after.value,
                generation: generation,
                context: context,
                page: page,
              )
          : null;
      if (after is! EngineSuccess<ContractPayload> ||
          afterGeneration == null ||
          afterGeneration != generation ||
          afterFrame == null ||
          !_sameJson(currentFrame, afterFrame)) {
        yield _queryFailure('provider_authorization_changed', false);
        return;
      }
      context.checkActive();
      yield EngineResult<QueryBatch>.success(batch);
    } on OperationCancelled {
      yield _queryFailure('operation_cancelled', true);
    } on OperationDeadlineExceeded {
      yield _queryFailure('operation_timeout', true);
    } on HostTransportException catch (error) {
      yield _queryFailure(error.code, true);
    } on Object {
      yield _queryFailure('provider_execution_failed', true);
    }
  }

  bool _sameJson(Map<String, Object?> left, Map<String, Object?> right) =>
      jsonEncode(left) == jsonEncode(right);

  EngineResult<QueryBatch> _queryFailure(String code, bool retryable) =>
      EngineResult<QueryBatch>.failure(EngineFailure(
        code: code,
        message: 'SQL Server query could not be authorized or completed.',
        retryable: retryable,
      ));


}
