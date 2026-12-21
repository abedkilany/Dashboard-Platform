import 'dart:convert';
import 'dart:math' as math;

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'api_authenticated_executor.dart';
import 'api_request_policy.dart';
import 'https_bearer_api_transport.dart';
import 'project_api_execution_authority.dart';

/// Reads an authorized JSON feed shaped as {rows: [...], nextCursor: ...}.
/// Cursors and provider response bodies stay inside this adapter.
final class ProjectPaginatedApiSource {
  factory ProjectPaginatedApiSource({
    required ProjectApiExecutionAuthority authority,
    required CredentialVaultPort vault,
  }) => ProjectPaginatedApiSource.withTransport(
    authority: authority,
    transport: HttpsBearerApiTransport(
      vault: vault,
      validateAuthority: authority.permitsTransport,
    ),
  );

  ProjectPaginatedApiSource.withTransport({
    required ProjectApiExecutionAuthority authority,
    required AuthenticatedApiTransportPort transport,
  }) : _authority = authority,
       _executor = AuthenticatedApiExecutor(
         authority: authority,
         transport: transport,
       );

  final ProjectApiExecutionAuthority _authority;
  final AuthenticatedApiExecutor _executor;

  Stream<List<Map<String, Object?>>> readPages({
    required String profileId,
    required String alias,
    required String routeId,
    required OperationContext context,
    int pageSize = 500,
  }) async* {
    context.checkActive();
    final budget = context.budget;
    final maxRows = math.min(100000, budget?.maxRows ?? 100000);
    final maxBytes = math.min(
      64 * 1024 * 1024,
      budget?.maxBytes ?? 64 * 1024 * 1024,
    );
    if (pageSize < 1 ||
        pageSize > maxApiPageSize ||
        maxRows < 1 ||
        maxBytes < 1) {
      throw const ApiExecutionException('invalid_pagination_budget');
    }
    final guard = ApiPaginationGuard(maxRows: maxRows, maxTotalBytes: maxBytes);
    final authority = await _authority.authorize(profileId, alias, context);
    final routes = authority.approvedRoutes!;
    String? cursor;
    do {
      context.checkActive();
      final limit = math.min(pageSize, maxRows - guard.rowsRead);
      final bytesLeft = math.min(
        maxApiResponseBytes,
        maxBytes - guard.bytesRead,
      );
      if (guard.pagesRead >= guard.maxPages || limit < 1 || bytesLeft < 1) {
        throw const ApiExecutionException('pagination_budget');
      }
      final response = await _executor.get(
        profileId: profileId,
        request: ApiRouteRequest(
          alias: alias,
          routeId: routeId,
          pageSize: limit,
          pageToken: cursor,
        ),
        aliases: {alias: authority.baseUri},
        routePaths: {alias: routes},
        context: context,
        maxResponseBytes: bytesLeft,
        expectedAuthority: authority,
      );
      if (response.statusCode != 200) {
        throw const ApiExecutionException('response_status_denied');
      }
      final page = _decodePage(response.bytes, limit, context);
      guard.recordPage(
        responseBytes: response.bytes.length,
        rowCount: page.rows.length,
        nextToken: page.cursor,
      );
      await _authority.validateCurrent(authority, context);
      context.checkActive();
      cursor = page.cursor;
      yield page.rows;
    } while (cursor != null);
  }

  static ({List<Map<String, Object?>> rows, String? cursor}) _decodePage(
    List<int> bytes,
    int limit,
    OperationContext context,
  ) {
    try {
      final Object? body = jsonDecode(utf8.decode(bytes));
      if (body is! Map<String, Object?> ||
          body.length != 2 ||
          !body.containsKey('nextCursor') ||
          body['rows'] is! List<Object?>) {
        throw const ApiExecutionException('response_shape_denied');
      }
      final rawRows = body['rows']! as List<Object?>;
      final token = body['nextCursor'];
      if (rawRows.length > limit ||
          (token != null && (token is! String || rawRows.isEmpty))) {
        throw const ApiExecutionException('response_shape_denied');
      }
      final output = <Map<String, Object?>>[];
      for (final row in rawRows) {
        context.checkActive();
        if (row is! Map<String, Object?> ||
            row.isEmpty ||
            row.length > 256 ||
            row.entries.any(
              (entry) =>
                  entry.key.isEmpty ||
                  entry.key.length > 256 ||
                  entry.key.contains('\u0000') ||
                  !_validScalar(entry.value),
            )) {
          throw const ApiExecutionException('response_shape_denied');
        }
        output.add(Map<String, Object?>.unmodifiable(row));
      }
      return (rows: List.unmodifiable(output), cursor: token as String?);
    } on FormatException {
      throw const ApiExecutionException('response_shape_denied');
    }
  }

  static bool _validScalar(Object? value) =>
      value == null ||
      value is bool ||
      (value is num && value.isFinite) ||
      (value is String && value.length <= 65536);
}
