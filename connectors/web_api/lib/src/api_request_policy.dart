/// Policy boundary for API sources. This file validates configuration and
/// request metadata only; it performs no network access.
const int maxApiPageSize = 1000;
const int maxApiPageTokenChars = 2048;
const int maxApiResponseBytes = 2 * 1024 * 1024;
const int maxApiAliasChars = 64;

final class ApiRouteRequest {
  const ApiRouteRequest({
    required this.alias,
    required this.routeId,
    this.pageSize = 1000,
    this.pageToken,
  });
  final String alias;
  final String routeId;
  final int pageSize;
  final String? pageToken;
}

/// Safe failure identifier; never includes URL, token, credential or payload.
final class ApiPolicyException implements Exception {
  const ApiPolicyException(this.code);
  final String code;
  @override
  String toString() => 'ApiPolicyException($code)';
}

/// Validates an API request against server-owned aliases and route templates.
/// `aliases` and `routePaths` must come from trusted application configuration.
Uri validateApiRequest(
  ApiRouteRequest request, {
  required Map<String, Uri> aliases,
  required Map<String, Map<String, String>> routePaths,
}) {
  if (!_validAlias(request.alias))
    throw const ApiPolicyException('invalid_alias');
  final base = aliases[request.alias];
  final routes = routePaths[request.alias];
  if (base == null || routes == null)
    throw const ApiPolicyException('alias_denied');
  _validateBase(base);
  if (request.routeId.isEmpty ||
      request.routeId.length > 64 ||
      !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(request.routeId)) {
    throw const ApiPolicyException('invalid_route');
  }
  final route = routes[request.routeId];
  if (route == null) throw const ApiPolicyException('route_denied');
  if (request.pageSize < 1 || request.pageSize > maxApiPageSize) {
    throw const ApiPolicyException('page_limit');
  }
  final token = request.pageToken;
  if (token != null &&
      (token.isEmpty ||
          token.length > maxApiPageTokenChars ||
          token.contains(RegExp(r'[\r\n]')))) {
    throw const ApiPolicyException('invalid_page_token');
  }
  final path = _joinPath(base.path, route);
  return base.replace(
    path: path,
    queryParameters: <String, String>{
      'limit': request.pageSize.toString(),
      if (token != null) 'cursor': token,
    },
  );
}

/// Transport redirect gate: only the original HTTPS origin and configured
/// base-path subtree are permitted. Transport must disable auto-redirects and
/// call this for every hop before issuing the next request.
bool isAllowedApiRedirect(Uri configuredBase, Uri candidate) =>
    isContainedApiPath(configuredBase, candidate);

/// Checks same-origin path containment after strict percent decoding. Encoded
/// separators, dot segments and backslashes fail closed.
bool isContainedApiPath(Uri configuredBase, Uri candidate) {
  if (configuredBase.scheme != 'https' ||
      candidate.scheme != 'https' ||
      configuredBase.host.toLowerCase() != candidate.host.toLowerCase() ||
      configuredBase.port != candidate.port ||
      candidate.userInfo.isNotEmpty ||
      candidate.hasFragment)
    return false;
  final base = _safePathSegments(configuredBase.path);
  final path = _safePathSegments(candidate.path);
  if (base == null || path == null || path.length < base.length) return false;
  for (var i = 0; i < base.length; i++) {
    if (base[i] != path[i]) return false;
  }
  return true;
}

List<String>? _safePathSegments(String path) {
  final parts = path.split('/').where((part) => part.isNotEmpty).toList();
  final decoded = <String>[];
  try {
    for (final part in parts) {
      final value = Uri.decodeComponent(part);
      if (value.isEmpty ||
          value == '.' ||
          value == '..' ||
          value.contains('/') ||
          value.contains('\\') ||
          value.contains('%') ||
          value.contains(RegExp(r'[\r\n\x00]')))
        return null;
      decoded.add(value);
    }
  } on FormatException {
    return null;
  }
  return decoded;
}

/// Stateful response accounting for one authenticated pagination operation.
/// The caller must resolve auth afresh for the profile generation and must
/// disable automatic redirects so every hop can pass [isAllowedApiRedirect].
final class ApiPaginationGuard {
  ApiPaginationGuard({
    this.maxPages = 100,
    this.maxRows = 100000,
    this.maxTotalBytes = 64 * 1024 * 1024,
  }) {
    if (maxPages < 1 || maxRows < 1 || maxTotalBytes < 1) {
      throw const ApiPolicyException('invalid_pagination_budget');
    }
  }

  final int maxPages;
  final int maxRows;
  final int maxTotalBytes;
  final Set<String> _seenNextTokens = <String>{};
  int _pages = 0;
  int _rows = 0;
  int _bytes = 0;

  int get pagesRead => _pages;
  int get rowsRead => _rows;
  int get bytesRead => _bytes;

  /// Returns true when the source has another page. Repeated opaque cursors
  /// fail closed instead of looping or accidentally replaying cached rows.
  bool recordPage({
    required int responseBytes,
    required int rowCount,
    required String? nextToken,
  }) {
    if (_pages >= maxPages ||
        responseBytes < 0 ||
        rowCount < 0 ||
        responseBytes > maxTotalBytes - _bytes ||
        rowCount > maxRows - _rows) {
      throw const ApiPolicyException('pagination_budget');
    }
    enforceApiResponseLimit(responseBytes);
    _pages++;
    _bytes += responseBytes;
    _rows += rowCount;
    if (nextToken == null) return false;
    if (nextToken.isEmpty ||
        nextToken.length > maxApiPageTokenChars ||
        nextToken.contains(RegExp(r'[\r\n\x00]')) ||
        !_seenNextTokens.add(nextToken)) {
      throw const ApiPolicyException('invalid_or_repeated_page_token');
    }
    return true;
  }
}

/// Enforces a byte ceiling before a transport or decoder retains a body.
void enforceApiResponseLimit(
  int receivedBytes, {
  int maxBytes = maxApiResponseBytes,
}) {
  if (maxBytes < 0 || receivedBytes < 0 || receivedBytes > maxBytes) {
    throw const ApiPolicyException('response_limit');
  }
}

/// Fixed diagnostic fields only. Never pass request URLs, tokens, headers,
/// credential references, response bodies or API error text to diagnostics.
Map<String, String> safeApiDiagnostic(String code) {
  const allowed = <String>{
    'invalid_alias',
    'alias_denied',
    'invalid_route',
    'route_denied',
    'page_limit',
    'invalid_page_token',
    'invalid_base',
    'response_limit',
  };
  return Map.unmodifiable(<String, String>{
    'event': 'api_request_rejected',
    'code': allowed.contains(code) ? code : 'request_rejected',
  });
}

bool _validAlias(String value) =>
    value.length <= maxApiAliasChars &&
    RegExp(r'^[a-z][a-z0-9_-]*$').hasMatch(value);

void _validateBase(Uri base) {
  final host = base.host.toLowerCase();
  if (!base.isAbsolute ||
      base.scheme != 'https' ||
      host.isEmpty ||
      base.userInfo.isNotEmpty ||
      base.hasQuery ||
      base.hasFragment ||
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      _isIpLiteral(host) ||
      _safePathSegments(base.path) == null) {
    throw const ApiPolicyException('invalid_base');
  }
}

bool _isIpLiteral(String host) =>
    RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$').hasMatch(host) || host.contains(':');

String _joinPath(String prefix, String route) {
  if (route.isEmpty ||
      route.startsWith('/') ||
      route.contains('\\') ||
      route.contains('?') ||
      route.contains('#')) {
    throw const ApiPolicyException('invalid_route');
  }
  final segments = route.split('/');
  if (segments.any(
    (s) =>
        s.isEmpty ||
        s == '.' ||
        s == '..' ||
        !RegExp(r'^[a-zA-Z0-9._~-]+$').hasMatch(s),
  )) {
    throw const ApiPolicyException('invalid_route');
  }
  final base = prefix.endsWith('/')
      ? prefix.substring(0, prefix.length - 1)
      : prefix;
  return '$base/${segments.join('/')}';
}
