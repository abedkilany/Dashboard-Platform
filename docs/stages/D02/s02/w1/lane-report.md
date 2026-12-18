# D02/S02 W1 lane checkpoint

Status: **PARTIAL**. This checkpoint reuses the completed S01 connection work and records only S02 continuation changes. Tests, builds, application execution, database connections, dependency restore and CI/Actions were not run.

## Baseline and ownership

- Pinned parent C: `ff3bf2cee1e8372b636b23cce59f0f6f915b93c7`.
- Manifest M: `515373a135e7b3690102d451f65442546b118ea7`.
- External manifest SHA-256: `d362a4c15dbca1a2cccc599bb074f0b017c6b02f1fe4000006f078187190cda5` (Issue #1 comment #7835727417).
- Worker branch: `dev/D02/s02/w1`.

## S02 changes

- F001/F002/F110/F112: use the frozen `TlsCertificateConsentPort` rather than a caller-created consent DTO. The connect client binds an approved pin to profile generation, endpoint, SQL principal and expiry, and emits only the exact R1 pin fields. Exceptions remain unavailable when no trusted port is injected, a context check fails, or the profile/auth scope does not match.
- F112: the host validates canonical Base64 DER, SHA-256, certificate validity and one-attempt expiry; applies the verified certificate through `SqlConnectionStringBuilder.ServerCertificate`; and removes its per-user temporary certificate file immediately after TLS open. The actual principal must be known and match before a session is registered. `TrustServerCertificate=true` is rejected.
- F001/F002: connect frames are limited to the exact R1 fields. Mutable Dart credential/frame buffers and host DER/password byte buffers are cleared promptly. Immutable JSON/base64/password strings cannot be guaranteed zeroized; references are dropped after send/open.
- F001/F002: added a bounded fixed dispatcher with strict UTF-8 framing, duplicate/unknown-key rejection, unique request correlation, typed failures, a 32-request cap, and a per-session `OperationGate`. Cancellation is scoped to the exact active request, host session and generation; `close` serializes disposal with in-flight catalog/grant operations.
- The host dispatcher, frame codec, payload validator and request lifecycle are separate W1-granted files (39, 38, 106, 178 and 169 lines respectively); the final tip `81cccf904eaa890d2f437ba5e34d063cd0e4cecf` passed the approved-main ownership guard with 16 changed paths and `git diff --check`; no file exceeds the governance 250-line review target.
- F001/F002: added the Windows self-contained .NET 10 project with Microsoft.Data.SqlClient `8.0.0` as the owner-directed source candidate. The `ServerCertificate` API was verified from the official `dotnet/SqlClient` `v8.0.0` source (`SqlConnectionStringBuilder.cs`, blob `60e437bbc69678966f23054ebdbcc9e88a0c1f34`). Package restore, license/advisory closure and RID evidence remain pending.
- F112: authored Dart trusted-port serialization/default-deny cases and a native malformed-pin case. These are source only; they were not run.

## Cross-stage interface and blockers

- Canonical host operation names are `hello`, `connect`, `close`, `listDatabases`, `schema`, `grants`, `execute`, `cancel`. The W1 dispatcher is wired to W2 `ListDatabasesAsync`/`SchemaAsync` and W3 `GrantsAsync` as agreed.
- `execute` remains fail-closed with `provider_operation_unavailable`. B01's `ResolveProviderExecuteFrame` receives opaque `SessionRef` but its required full R1 frame includes W1-private host `sessionId` and exact host generation. W1 cannot safely accept caller-supplied values or derive the private ID from the public reference. Architect clarification is pending Issue #1 comment #7836177733. No raw SQL or caller session/generation is accepted.
- No production consent/audit adapter is injected by current app composition, so certificate exception approval remains disabled in production. The host pin path and trusted port are not operating acceptance evidence.
- Flutter/Dart/.NET SDKs are absent in the selected Cloud environment. Formatters and analyzers are NOT RUN; no network/security bypass was attempted.

## Verification evidence

- Required ownership guard was run with the trusted script matching approved main and the anchored digest against M before dispatch; it reported `OWNERSHIP OK` with zero worker changes.
- The manager independently reviewed the final range's changed paths, symlinks and ancestry; the guard and `git diff --check` results are recorded above.
- Tests, static analysis, builds, app launch, DB access and Actions are **NOT RUN**. No PASS or stage acceptance is claimed.
