import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'api_authenticated_executor.dart';
import 'api_request_policy.dart';
import 'public_api_network.dart';

/// Resolves the current grant, credential ownership and allowed target.
/// The callback must consult current trusted policy for each invocation.
typedef ValidateApiTransportAuthority = Future<bool> Function(
  CredentialReference credential,
  SourceGenerationStamp generation,
  Uri target,
  OperationContext context,
);

/// HTTPS GET transport for explicitly configured bearer credentials.
/// Redirects are returned to the executor for separate authorization.
final class HttpsBearerApiTransport implements AuthenticatedApiTransportPort {
  const HttpsBearerApiTransport({
    required this.vault,
    required this.validateAuthority,
  });

  final CredentialVaultPort vault;
  final ValidateApiTransportAuthority validateAuthority;

  @override
  Future<ApiTransportResponse> sendGet({
    required Uri uri,
    required CredentialReference credential,
    required SourceGenerationStamp generation,
    required int maxResponseBytes,
    required OperationContext context,
  }) async {
    context.checkActive();
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        maxResponseBytes < 0 ||
        maxResponseBytes > maxApiResponseBytes ||
        credential.id.isEmpty ||
        credential.providerId.isEmpty ||
        generation.projectId != context.projectId ||
        generation.sourceId == null ||
        !context.sourceScope.contains(generation.sourceId)) {
      throw const ApiExecutionException('transport_scope_denied');
    }
    validateResolvedGeneration(generation);
    Future<void> checkAuthority() async {
      context.checkActive();
      if (!await validateAuthority(credential, generation, uri, context)) {
        throw const ApiExecutionException('transport_authority_denied');
      }
      context.checkActive();
    }

    await checkAuthority();
    SecretMaterial? secret;
    List<int>? bytes;
    final client = HttpClient()
      ..autoUncompress = false
      ..findProxy = null
      ..connectionFactory = (target, proxyHost, proxyPort) {
        if (target != uri || proxyHost != null || proxyPort != null) {
          throw const ApiExecutionException('transport_scope_denied');
        }
        return openPublicApiSocket(target, context);
      };
    final remaining = context.deadlineUtc.difference(DateTime.now().toUtc());
    if (remaining <= Duration.zero) {
      client.close(force: true);
      throw const ApiExecutionException('operation_deadline');
    }
    client.connectionTimeout = remaining;
    void cancel() => client.close(force: true);
    final timer = Timer(remaining, cancel);
    context.cancellation.addListener(cancel);
    try {
      secret = await vault.read(credential, context);
      context.checkActive();
      if (secret == null)
        throw const ApiExecutionException('credential_unavailable');
      bytes = secret.exposeForVault();
      if (bytes.isEmpty || bytes.length > 8192) {
        throw const ApiExecutionException('credential_invalid');
      }
      final token = ascii.decode(bytes, allowInvalid: false);
      if (!RegExp(r'^[A-Za-z0-9._~+/-]+=*$').hasMatch(token)) {
        throw const ApiExecutionException('credential_invalid');
      }
      await checkAuthority();
      final request = await client.getUrl(uri);
      context.checkActive();
      request.followRedirects = false;
      await checkAuthority();
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close();
      context.checkActive();
      final encoding = response.headers.value(
        HttpHeaders.contentEncodingHeader,
      );
      if (encoding != null && encoding.toLowerCase() != 'identity') {
        throw const ApiExecutionException('response_encoding_denied');
      }
      final length = response.contentLength;
      if (length > maxResponseBytes)
        throw const ApiExecutionException('response_limit');
      final output = BytesBuilder(copy: true);
      var total = 0;
      await for (final chunk in response) {
        context.checkActive();
        if (chunk.length > maxResponseBytes - total) {
          throw const ApiExecutionException('response_limit');
        }
        total += chunk.length;
        output.add(chunk);
      }
      context.checkActive();
      await checkAuthority();
      final redirect =
          response.statusCode == 301 ||
          response.statusCode == 302 ||
          response.statusCode == 303 ||
          response.statusCode == 307 ||
          response.statusCode == 308;
      Uri? location;
      if (redirect) {
        final value = response.headers.value(HttpHeaders.locationHeader);
        if (value == null || value.length > 4096) {
          throw const ApiExecutionException('redirect_denied');
        }
        location = uri.resolve(value);
      }
      return ApiTransportResponse(
        statusCode: response.statusCode,
        body: Stream.value(output.takeBytes()),
        redirectLocation: location,
        declaredBytes: length < 0 ? null : length,
      );
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on ApiExecutionException {
      rethrow;
    } on Object {
      context.checkActive();
      throw const ApiExecutionException('transport_failed');
    } finally {
      bytes?.fillRange(0, bytes.length, 0);
      secret?.dispose();
      timer.cancel();
      context.cancellation.removeListener(cancel);
      client.close(force: true);
    }
  }
}
