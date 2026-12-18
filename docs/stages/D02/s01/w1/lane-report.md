# D02/S01 W1 lane checkpoint

Base/reservation parent: `e6a153755dabb6db862d31f29b2ac1d7d26b322b` (pinned D02 base `89aaa179ca5cf72052dc89d258cdffcc0f613cb3`).

## Authored scope

- F001/F002: fixed-path Windows host launch with no arguments or inherited environment, bounded UTF-8 JSON framing, profile-scoped SQL Server connection setup, default validated TLS, SQL/password and Windows integrated modes, timeout/cancellation cleanup, redacted typed errors.
- F110: capability-aware auth policy, vault-reference/provider match, host-reported SQL login identity from a fixed read-only identity query.
- F112: `Encrypt=true`, `TrustServerCertificate=false` in Dart and host. Exception is rejected fail-closed until architect freezes a shared consent/audit hook.
- Session registry binds each opaque session to project/profile/incarnation/revision/source identity and checks authoritative `ConnectionProfilePort.getById` before/after I/O and before identity/generation handoff. Unknown/stale state discards the host session.
- The app feature subtree contains a UI-independent connection-form model. No app package shell/router exists at the pinned base; route/package registration is reserved for serial integration.

## Test sources authored; NOT RUN

- `connectors/sql_server/test/connection/sql_server_connection_ac_test.dart`: AC-F001 local auth path, AC-F002 remote TLS default, redacted invalid credentials, certificate exception fail-closed, cancel/deadline/close cleanup, stale generation rejection and raw-SQL payload rejection. Uses only an in-memory framed host fixture; it does not connect to a database.
- `connectors/sql_server/test/connection/host_frame_codec_test.dart`: fragmented/coalesced frames and malformed/empty/oversized frames.
- `engines/security_engine/test/source_auth/sql_server_authentication_policy_test.dart`: valid SQL/password vault reference, mismatched provider reference, and unavailable Windows integrated capability.
- `connectors/sql_server/host_tests/src/cases/connection/SqlServerConnectionAcceptanceCases.cs`: controlled-fixture AC-F001 valid/invalid credentials and AC-F002 trusted/invalid TLS source cases. The native project/runner/reference are reserved and the source is not executable until serial integration.

## Verification and gaps

- Trusted ownership guard passed against the independently anchored manifest for W1 (`e2bea5c21894bf8a74ce578829568c0c0aa3b75472acd224a6dd0d8eacef5cb9`); `git diff --cached --check` passed (exit 0).
- .NET SDK/runtime version checks passed: SDK 10.0.405, runtime 10.0.16. Exact Microsoft.Data.SqlClient 8.0.0 MIT/net10 package metadata and current NuGet vulnerability snapshot are documented in `dependency-evidence.md`.
- No Dart/Flutter SDK is present in this worker environment, so Dart formatter/analyzer did not run. No .NET project file is available in the reserved paths, so the native code cannot be analyzed without serial project registration.
- No `pubspec`, `csproj`, project reference, host entry point/operation dispatcher, public barrel, route registration or lockfile was changed. No dependency restore, tests, builds, app launch, database connection or production access was performed.
- Architect freeze required for SQL credential `SecretMaterial` encoding (current implementation uses the bytes as a UTF-8 password and transmits them base64 only in the private connect frame), native project/package registration and host dispatcher, TLS exception consent/audit, and W2 catalog kind/cursor DTO extension (flagged by W2). Transitive dependency resolution/checksums/license notices remain pending because the project files are reserved.

Tests remain **NOT RUN**. No runtime PASS is claimed.
