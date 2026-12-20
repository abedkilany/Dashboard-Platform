import 'package:test/test.dart';

import '../lib/src/api_request_policy.dart';

void main() {
  final aliases = <String, Uri>{
    'sales': Uri(scheme: 'https', host: 'api.example.test', path: '/v1'),
  };
  const routes = <String, Map<String, String>>{
    'sales': <String, String>{'orders': 'orders/list'},
  };

  test('builds HTTPS route only from configured alias and route ID', () {
    final uri = validateApiRequest(
      const ApiRouteRequest(
        alias: 'sales',
        routeId: 'orders',
        pageSize: 25,
        pageToken: 'next',
      ),
      aliases: aliases,
      routePaths: routes,
    );
    expect(
      uri.toString(),
      'https://api.example.test/v1/orders/list?limit=25&cursor=next',
    );
  });

  test('denies unknown aliases, routes and malformed request values', () {
    expect(
      () => validateApiRequest(
        const ApiRouteRequest(alias: 'other', routeId: 'orders'),
        aliases: aliases,
        routePaths: routes,
      ),
      throwsA(isA<ApiPolicyException>()),
    );
    expect(
      () => validateApiRequest(
        const ApiRouteRequest(alias: 'sales', routeId: 'https://evil.test'),
        aliases: aliases,
        routePaths: routes,
      ),
      throwsA(isA<ApiPolicyException>()),
    );
    expect(
      () => validateApiRequest(
        const ApiRouteRequest(
          alias: 'sales',
          routeId: 'orders',
          pageSize: 1001,
        ),
        aliases: aliases,
        routePaths: routes,
      ),
      throwsA(isA<ApiPolicyException>()),
    );
  });

  test('rejects unsafe endpoint configuration and route traversal', () {
    expect(
      () => validateApiRequest(
        const ApiRouteRequest(alias: 'sales', routeId: 'orders'),
        aliases: {'sales': Uri(scheme: 'http', host: 'api.example.test')},
        routePaths: routes,
      ),
      throwsA(isA<ApiPolicyException>()),
    );
    expect(
      () => validateApiRequest(
        const ApiRouteRequest(alias: 'sales', routeId: 'orders'),
        aliases: aliases,
        routePaths: const {
          'sales': {'orders': '../admin'},
        },
      ),
      throwsA(isA<ApiPolicyException>()),
    );
  });

  test(
    'redirects stay on the configured origin and normalized path subtree',
    () {
      final base = Uri.parse('https://api.example.test/v1/');
      expect(
        isAllowedApiRedirect(
          base,
          Uri.parse('https://api.example.test/v1/next'),
        ),
        isTrue,
      );
      expect(
        isAllowedApiRedirect(base, Uri.parse('https://evil.test/v1/next')),
        isFalse,
      );
      expect(
        isAllowedApiRedirect(
          base,
          Uri.parse('https://api.example.test/v10/next'),
        ),
        isFalse,
      );
      expect(
        isAllowedApiRedirect(
          base,
          Uri.parse('https://api.example.test/v1/%2e%2e/admin'),
        ),
        isFalse,
      );
      expect(
        isAllowedApiRedirect(
          base,
          Uri.parse('https://api.example.test/v1/%252e%252e/admin'),
        ),
        isFalse,
      );
    },
  );

  test('pagination guard bounds aggregate pages, rows, bytes, and repeated cursors', () {
    final guard = ApiPaginationGuard(
      maxPages: 2,
      maxRows: 3,
      maxTotalBytes: 12,
    );
    expect(
      guard.recordPage(responseBytes: 5, rowCount: 2, nextToken: 'opaque-1'),
      isTrue,
    );
    expect(guard.pagesRead, 1);
    expect(guard.rowsRead, 2);
    expect(guard.bytesRead, 5);
    expect(
      () => guard.recordPage(
        responseBytes: 5,
        rowCount: 1,
        nextToken: 'opaque-1',
      ),
      throwsA(isA<ApiPolicyException>()),
    );

    final rowLimit = ApiPaginationGuard(
      maxPages: 2,
      maxRows: 2,
      maxTotalBytes: 12,
    );
    rowLimit.recordPage(responseBytes: 4, rowCount: 2, nextToken: 'next');
    expect(
      () => rowLimit.recordPage(responseBytes: 4, rowCount: 1, nextToken: null),
      throwsA(isA<ApiPolicyException>()),
    );
  });

  test('bounds responses and diagnostics contain no request data', () {
    expect(() => enforceApiResponseLimit(maxApiResponseBytes), returnsNormally);
    expect(
      () => enforceApiResponseLimit(maxApiResponseBytes + 1),
      throwsA(isA<ApiPolicyException>()),
    );
    expect(safeApiDiagnostic('unknown-secret-token'), {
      'event': 'api_request_rejected',
      'code': 'request_rejected',
    });
  });
}
