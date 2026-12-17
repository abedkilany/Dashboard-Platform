# F012 relational provider checkpoint (W1)

Status: native-provider binding is blocked; bounded source policies and acceptance cases are recorded here. This checkpoint does not claim any connector works.

## Provider and redistribution matrix

| Provider | Native provider direction | Licensing / redistribution evidence | Status |
| --- | --- | --- | --- |
| PostgreSQL | Npgsql ADO.NET provider hosted in the Windows native host; TLS policy configured by application, certificate chain and hostname validation on | Npgsql is MIT licensed and its upstream project permits redistribution; exact version/package approval and host project reference remain outside W1's grants | Provider source cannot compile or bind until host project dependency is authorized |
| MySQL | MySqlConnector ADO.NET provider in the Windows native host; TLS required/verified by default policy | MySqlConnector is MIT licensed and upstream permits redistribution; exact version/package approval and host reference remain outside W1's grants | Provider source cannot compile or bind until host project dependency is authorized |
| MariaDB | MySqlConnector protocol provider, with explicit MariaDB server identity/version capability reporting; do not silently label as MySQL | Same MIT upstream package and redistribution terms as above; compatibility must be verified against supported MariaDB versions | Provider source cannot compile or bind until host project dependency is authorized |
| Oracle | No provider selected | No official evidence in this work package establishes that Oracle's managed provider/runtime can be redistributed in the self-contained Windows client. Oracle license terms and packaging rights must be reviewed against official current terms. | **BLOCKED.** Do not ship an Oracle connector, substitute another provider, or claim support until written official redistribution evidence and exact package/version approval exist. |
| SQLite | Microsoft.Data.Sqlite ADO.NET provider; open database in read-only mode and deny create/write/extension loading | Microsoft.Data.Sqlite is MIT licensed; SQLite native library is public domain; exact version/package approval and host reference remain outside W1's grants | Provider source cannot compile or bind until host project dependency is authorized |

No package versions are pinned here: W1 is forbidden from editing manifests, lockfiles, host project files, package references, or public entry points. Upstream licensing statements are not legal advice and do not replace dependency review. No vendor binaries are vendored.

## Contract and security behavior

All providers must consume only the D01 frozen `ConnectorPort`/`AuthorizedPlan` boundary. No raw SQL from UI/profile payloads; provider query generation accepts validated relational AST only, values are bound parameters, and every query is bounded by row/byte/deadline budgets. Operations must check cancellation before dispatch and while reading; cancellation closes/cancels the active provider command and returns a typed cancellation failure. Deadline expiry is distinct from caller cancellation. Provider exceptions are mapped to stable typed categories (authentication, TLS/certificate, network, timeout, cancelled, unsupported capability, permission denied, invalid plan, resource limit, provider fault); messages and diagnostics redact credentials, connection strings, SQL literals and customer data.

Remote PostgreSQL/MySQL/MariaDB connections require TLS with chain and hostname validation. Invalid certificates fail closed. No trust-all callback or downgrade retry is allowed. SQLite is opened read-only, must not create missing files, and must reject write statements even if an upstream caller bypasses normal query construction. Native host process boundary is the appropriate provider location: it avoids browser TCP and allows a self-contained Windows package, subject to approved provider dependencies.

Provider capability metadata must include provider identity, server product/version, supported auth/TLS modes, read-only/query/catalog capabilities, and explicit unsupported reasons. Unknown server/version/capability stays unknown or unsupported; never infer a successful capability from a successful socket connection.

## Authored acceptance cases (NOT RUN)

1. PostgreSQL TLS valid chain + matching hostname connects; invalid chain and hostname mismatch fail closed.
2. MySQL and MariaDB TLS validation rejects invalid certificates; server product/version identifies MariaDB separately.
3. SQLite read-only open succeeds for an existing fixture, fails for a missing path without creating it, and rejects insert/update/delete/DDL/extension loading.
4. Each provider rejects raw/unversioned/unknown relational AST nodes, binds typed values, enforces row and byte bounds, and never sends a write operation.
5. Cancellation before dispatch sends no command; cancellation during a streaming read stops the command and closes resources. Deadline expiry maps separately.
6. Authentication, permission, TLS, timeout, cancellation, and provider faults map to stable typed codes; messages contain no credential or query values.
7. Capability report records server and provider versions; unknown features are not reported as supported.
8. Oracle remains explicitly blocked until official redistribution rights, supported platforms, provider/runtime versions, and package hashes are reviewed and recorded.

The current source subset is deliberately limited: SQLite has a path/read-only policy DTO (empty paths rejected; adapter still must enforce read-only open and no-create), and PostgreSQL has a stable redacted failure vocabulary (driver-to-category mapping remains adapter work). Authored tests cover those pure policies and are **NOT RUN**. The remaining cases above are test specifications. No network connection, TLS handshake, database access, native compilation, or end-to-end query behavior is implemented or verified. MySQL/MariaDB/Oracle provider source remains absent. Native provider integration and query-level AC implementation are pending authorized host dependency/project binding; Oracle additionally needs official redistribution evidence.
