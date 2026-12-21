import 'dart:async';
import 'dart:typed_data';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'api_request_policy.dart';

const int defaultApiMaxRedirects = 5;

/// Source profile, credential, privacy and permission authority for one API
/// operation. Implementations must resolve all four from current project state;
/// this DTO is only a snapshot and does not authorize transport by itself.
final class ApiExecutionAuthority {
  const ApiExecutionAuthority({
    required this.profileId,
    required this.providerId,
    required this.generation,
    required this.credential,
    required this.baseUri,
    required this.policyRevision,
    this.alias,
    this.approvedRoutes,
    this.privacy,
  });

  final String profileId;
  final String providerId;
  final SourceGenerationStamp generation;
  final CredentialReference credential;
  final Uri baseUri;
  final int policyRevision;
  final String? alias;
  final Map<String, String>? approvedRoutes;
  final SourcePrivacyStamp? privacy;
}

/// Must re-read the current profile generation, credential owner, API grant,
/// and privacy/purpose/audience evidence on every call. A cached positive
/// result is not sufficient for a request or redirect hop.
abstract interface class ApiExecutionAuthorityPort {
  Future<ApiExecutionAuthority> authorize(
    String profileId,
    String alias,
    OperationContext context,
  );

  Future<void> validateCurrent(
    ApiExecutionAuthority expected,
    OperationContext context,
  );
}

/// Trusted transport boundary. The implementation resolves [credential] only
/// for this current [generation], disables automatic redirects, enforces the
/// supplied response ceiling while receiving bytes, and never logs secrets,
/// request targets, headers, or response bodies.
abstract interface class AuthenticatedApiTransportPort {
  Future<ApiTransportResponse> sendGet({
    required Uri uri,
    required CredentialReference credential,
    required SourceGenerationStamp generation,
    required int maxResponseBytes,
    required OperationContext context,
  });
}

/// Network response metadata with a streaming body. [redirectLocation] is
/// populated only for an HTTP redirect; transports must not follow it.
final class ApiTransportResponse {
  const ApiTransportResponse({
    required this.statusCode,
    required this.body,
    this.redirectLocation,
    this.declaredBytes,
  });

  final int statusCode;
  final Stream<List<int>> body;
  final Uri? redirectLocation;
  final int? declaredBytes;
}

final class BoundedApiResponse {
  BoundedApiResponse({required this.statusCode, required List<int> bytes})
    : bytes = Uint8List.fromList(bytes);

  final int statusCode;
  final Uint8List bytes;
}

/// Safe fixed identifiers. No exception includes a URL, profile, credential,
/// header, response text, or provider error string.
final class ApiExecutionException implements Exception {
  const ApiExecutionException(this.code);
  final String code;

  @override
  String toString() => 'ApiExecutionException($code)';
}

/// Executes one configured GET through a trusted authenticated transport.
/// Redirects are followed explicitly and re-authorized at each hop. Pagination
/// remains a separate request per page and must use [ApiPaginationGuard].
final class AuthenticatedApiExecutor {
  const AuthenticatedApiExecutor({
    required ApiExecutionAuthorityPort authority,
    required AuthenticatedApiTransportPort transport,
    this.maxRedirects = defaultApiMaxRedirects,
  }) : _authority = authority,
       _transport = transport;

  final ApiExecutionAuthorityPort _authority;
  final AuthenticatedApiTransportPort _transport;
  final int maxRedirects;

  Future<BoundedApiResponse> get({
    required String profileId,
    required ApiRouteRequest request,
    required Map<String, Uri> aliases,
    required Map<String, Map<String, String>> routePaths,
    required OperationContext context,
    int maxResponseBytes = maxApiResponseBytes,
    ApiExecutionAuthority? expectedAuthority,
  }) async {
    if (maxRedirects < 0 ||
        maxRedirects > 10 ||
        maxResponseBytes < 0 ||
        maxResponseBytes > maxApiResponseBytes) {
      throw const ApiExecutionException('invalid_transport_budget');
    }
    context.checkActive();
    final authority =
        expectedAuthority ??
        await _authority.authorize(profileId, request.alias, context);
    context.checkActive();
    _validateAuthority(authority, profileId, request.alias, aliases, context);

    final configuredBase = aliases[request.alias]!;
    var target = validateApiRequest(
      request,
      aliases: aliases,
      routePaths: authority.approvedRoutes == null
          ? routePaths
          : {request.alias: authority.approvedRoutes!},
    );
    var redirects = 0;
    while (true) {
      context.checkActive();
      await _authority.validateCurrent(authority, context);
      context.checkActive();
      final response = await _transport.sendGet(
        uri: target,
        credential: authority.credential,
        generation: authority.generation,
        maxResponseBytes: maxResponseBytes,
        context: context,
      );
      context.checkActive();
      await _authority.validateCurrent(authority, context);
      context.checkActive();

      if (_isRedirect(response.statusCode)) {
        final location = response.redirectLocation;
        if (location == null ||
            redirects >= maxRedirects ||
            location.path != target.path ||
            !isAllowedApiRedirect(configuredBase, location)) {
          throw const ApiExecutionException('redirect_denied');
        }
        // Reject any redirect body; it is not data and must not be retained.
        await _drainBounded(response.body, 0, context);
        target = location;
        redirects++;
        continue;
      }
      if (response.redirectLocation != null) {
        throw const ApiExecutionException('unexpected_redirect_metadata');
      }
      final declared = response.declaredBytes;
      if (declared != null && (declared < 0 || declared > maxResponseBytes)) {
        throw const ApiExecutionException('response_limit');
      }
      final bytes = await _drainBounded(
        response.body,
        maxResponseBytes,
        context,
      );
      context.checkActive();
      await _authority.validateCurrent(authority, context);
      context.checkActive();
      return BoundedApiResponse(statusCode: response.statusCode, bytes: bytes);
    }
  }

  static void _validateAuthority(
    ApiExecutionAuthority authority,
    String profileId,
    String alias,
    Map<String, Uri> aliases,
    OperationContext context,
  ) {
    final base = aliases[alias];
    if (authority.profileId != profileId ||
        (authority.alias != null && authority.alias != alias) ||
        authority.providerId.isEmpty ||
        authority.credential.providerId != authority.providerId ||
        authority.credential.id.isEmpty ||
        authority.generation.profileId != profileId ||
        context.projectId != authority.generation.projectId ||
        context.principalId == null ||
        context.principalId!.isEmpty ||
        authority.generation.sourceId == null ||
        authority.generation.sourceId!.isEmpty ||
        !context.sourceScope.contains(authority.generation.sourceId) ||
        authority.generation.profileRevision < 1 ||
        authority.policyRevision < 1 ||
        base == null ||
        authority.baseUri != base) {
      throw const ApiExecutionException('authority_scope_mismatch');
    }
    try {
      validateResolvedGeneration(authority.generation);
    } on ArgumentError {
      throw const ApiExecutionException('authority_generation_invalid');
    }
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  static Future<List<int>> _drainBounded(
    Stream<List<int>> body,
    int maximum,
    OperationContext context,
  ) async {
    final output = BytesBuilder(copy: false);
    var total = 0;
    context.checkActive();
    final remaining = context.deadlineUtc.difference(DateTime.now().toUtc());
    if (remaining <= Duration.zero) {
      throw const ApiExecutionException('operation_deadline');
    }
    final result = Completer<void>();
    var settled = false;
    var subscriptionReady = false;
    var cancelAfterListen = false;
    late StreamSubscription<List<int>> subscription;
    void fail(String code) {
      if (settled) return;
      settled = true;
      if (subscriptionReady) {
        unawaited(subscription.cancel());
      } else {
        cancelAfterListen = true;
      }
      result.completeError(ApiExecutionException(code));
    }

    subscription = body.listen(
      (chunk) {
        if (settled) return;
        try {
          context.checkActive();
        } on Object {
          fail('operation_inactive');
          return;
        }
        if (chunk.length > maximum - total) {
          fail('response_limit');
          return;
        }
        total += chunk.length;
        output.add(chunk);
      },
      onError: (Object _, StackTrace __) => fail('transport_stream_failed'),
      onDone: () {
        if (settled) return;
        settled = true;
        result.complete();
      },
      cancelOnError: true,
    );
    subscriptionReady = true;
    if (cancelAfterListen) unawaited(subscription.cancel());
    final timer = Timer(remaining, () => fail('operation_deadline'));
    void cancel() => fail('operation_cancelled');
    context.cancellation.addListener(cancel);
    try {
      await result.future;
      context.checkActive();
      return output.takeBytes();
    } finally {
      timer.cancel();
      context.cancellation.removeListener(cancel);
      await subscription.cancel();
    }
  }
}
