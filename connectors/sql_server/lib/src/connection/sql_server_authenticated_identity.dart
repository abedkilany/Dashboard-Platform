/// Redacted, typed identity scope returned by the host after authentication.
final class SqlServerAuthenticatedIdentity {
  const SqlServerAuthenticatedIdentity({required this.kind, required this.principal});
  final String kind;
  final String? principal;
}
