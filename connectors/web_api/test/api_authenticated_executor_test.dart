import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../lib/src/api_authenticated_executor.dart';
import '../lib/src/api_request_policy.dart';

const _generation = SourceGenerationStamp(
  projectId: 'project-1',
  profileId: 'profile-1',
  incarnationId: '00000000000040008000000000000001',
  profileRevision: 2,
  sourceId: 'source-1',
);
const _credential = CredentialReference(
  id: 'credential-ref-1',
  providerId: 'web_api',
);
final _base = Uri(scheme: 'https', host: 'api.example.test', path: '/v1');
final _aliases = <String, Uri>{'sales': _base};
const _routes = <String, Map<String, String>>{
  'sales': <String, String>{'orders': 'orders/list'},
};

OperationContext _context() => OperationContext(
  correlationId: 'request-1',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  projectId: 'project-1',
  principalId: 'principal-1',
  sourceScope: const <String>['source-1'],
);

ApiExecutionAuthority _lease() => ApiExecutionAuthority(
  profileId: 'profile-1',
  providerId: 'web_api',
  generation: _generation,
  credential: _credential,
  baseUri: _base,
  policyRevision: 3,
);

void main() {
  test(
    're-authorizes each same-origin redirect and returns bounded bytes',
    () async {
      final transport = _FakeTransport(<ApiTransportResponse>[
        ApiTransportResponse(
          statusCode: 302,
          body: const Stream<List<int>>.empty(),
          redirectLocation: Uri.parse(
            'https://api.example.test/v1/orders/list?cursor=opaque',
          ),
        ),
        ApiTransportResponse(
          statusCode: 200,
          body: Stream<List<int>>.value(<int>[1, 2, 3]),
          declaredBytes: 3,
        ),
      ]);
      final authority = _FakeAuthority();
      final executor = AuthenticatedApiExecutor(
        authority: authority,
        transport: transport,
      );

      final response = await executor.get(
        profileId: 'profile-1',
        request: const ApiRouteRequest(alias: 'sales', routeId: 'orders'),
        aliases: _aliases,
        routePaths: _routes,
        context: _context(),
        maxResponseBytes: 3,
      );

      expect(response.statusCode, 200);
      expect(response.bytes, <int>[1, 2, 3]);
      expect(transport.uris, <Uri>[
        Uri.parse('https://api.example.test/v1/orders/list?limit=1000'),
        Uri.parse('https://api.example.test/v1/orders/list?cursor=opaque'),
      ]);
      // Initial authorization plus a pre-send and post-read check per response.
      expect(authority.validations, 5);
      expect(transport.credentials, everyElement(_credential));
      expect(transport.generations, everyElement(_generation));
    },
  );

  test('rejects cross-origin redirect before sending it', () async {
    final transport = _FakeTransport(<ApiTransportResponse>[
      ApiTransportResponse(
        statusCode: 302,
        body: const Stream<List<int>>.empty(),
        redirectLocation: Uri.parse('https://evil.example.test/v1/steal'),
      ),
    ]);
    final executor = AuthenticatedApiExecutor(
      authority: _FakeAuthority(),
      transport: transport,
    );

    await expectLater(
      executor.get(
        profileId: 'profile-1',
        request: const ApiRouteRequest(alias: 'sales', routeId: 'orders'),
        aliases: _aliases,
        routePaths: _routes,
        context: _context(),
      ),
      throwsA(isA<ApiExecutionException>()),
    );
    expect(transport.uris, hasLength(1));
  });

  test('rejects a response stream that exceeds its byte budget', () async {
    final transport = _FakeTransport(<ApiTransportResponse>[
      ApiTransportResponse(
        statusCode: 200,
        body: Stream<List<int>>.value(<int>[1, 2, 3]),
        declaredBytes: 3,
      ),
    ]);
    final executor = AuthenticatedApiExecutor(
      authority: _FakeAuthority(),
      transport: transport,
    );

    await expectLater(
      executor.get(
        profileId: 'profile-1',
        request: const ApiRouteRequest(alias: 'sales', routeId: 'orders'),
        aliases: _aliases,
        routePaths: _routes,
        context: _context(),
        maxResponseBytes: 2,
      ),
      throwsA(isA<ApiExecutionException>()),
    );
  });

  test('revalidates authority immediately before transport', () async {
    final transport = _FakeTransport(<ApiTransportResponse>[]);
    final authority = _FakeAuthority(failValidation: true);
    final executor = AuthenticatedApiExecutor(
      authority: authority,
      transport: transport,
    );

    await expectLater(
      executor.get(
        profileId: 'profile-1',
        request: const ApiRouteRequest(alias: 'sales', routeId: 'orders'),
        aliases: _aliases,
        routePaths: _routes,
        context: _context(),
      ),
      throwsStateError,
    );
    expect(transport.uris, isEmpty);
  });
}

final class _FakeAuthority implements ApiExecutionAuthorityPort {
  _FakeAuthority({this.failValidation = false});

  final bool failValidation;
  int validations = 0;

  @override
  Future<ApiExecutionAuthority> authorize(
    String profileId,
    String alias,
    OperationContext context,
  ) async => _lease();

  @override
  Future<void> validateCurrent(
    ApiExecutionAuthority expected,
    OperationContext context,
  ) async {
    validations++;
    if (failValidation) throw StateError('stale source');
  }
}

final class _FakeTransport implements AuthenticatedApiTransportPort {
  _FakeTransport(this.responses);

  final List<ApiTransportResponse> responses;
  final List<Uri> uris = <Uri>[];
  final List<CredentialReference> credentials = <CredentialReference>[];
  final List<SourceGenerationStamp> generations = <SourceGenerationStamp>[];

  @override
  Future<ApiTransportResponse> sendGet({
    required Uri uri,
    required CredentialReference credential,
    required SourceGenerationStamp generation,
    required int maxResponseBytes,
    required OperationContext context,
  }) async {
    uris.add(uri);
    credentials.add(credential);
    generations.add(generation);
    if (responses.isEmpty) throw StateError('unexpected transport request');
    return responses.removeAt(0);
  }
}
