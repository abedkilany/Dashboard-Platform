# D02/S02 W3 handoff

Status: **PARTIAL — source and test cases authored; static analysis pending.**

## Revision and ownership

- Worker branch: `dev/D02/s02/w3`
- Pinned parent: `ff3bf2cee1e8372b636b23cce59f0f6f915b93c7`
- Manifest commit: `515373a135e7b3690102d451f65442546b118ea7`
- External manifest SHA-256: `d362a4c15dbca1a2cccc599bb074f0b017c6b02f1fe4000006f078187190cda5`
- Draft PR to the integration branch: [#14](https://github.com/abedkilany/Dashboard-Platform/pull/14)
- Trusted ownership guard: `OWNERSHIP OK stage=D02 session=S02 worker=W3 ... changed_paths=12` (run from approved-main `tools/check_ownership.py` after commit).

## Work mapping

| F-ID | Source | Authored cases | Result |
|---|---|---|---|
| F111 | Existing `PermissionPolicyRepository` plus `PermissionAuthorizationAdapter` bind read requests to exact project/profile/principal/role/session/source/resource/operations and re-read the policy before dispatch, after provider I/O, and before returning a grant reference. | `permission_authorization_adapter_test.dart`: registered current grant; forged/cross-principal refs; policy change during provider I/O. | Source authored; NOT RUN. |
| F139 | `SqlServerPermissionHostHandler` with its metadata helper reads SQL Server `HAS_PERMS_BY_NAME` and `sys.fn_my_permissions` for source/database/table resources. Unknown provider observations remain `unknown`; evidence references are redacted hashes. | `SqlServerPermissionIdentityCases.cs`: source-bound table identity decoding and malformed/cross-scope rejection. | Source authored; NOT RUN. |
| F140 | `PermissionScopePolicy` compares the exact required operation set to uniquely evidenced provider observations; authorization requires one exact `grant:<operation>` evidence item per requested operation. | `permission_authorization_adapter_test.dart`: missing evidence does not authorize; engine adapter retains missing/duplicate/unknown behavior. | Source authored; NOT RUN. |
| F141 | Native permission observations also return provider permission names under `sqlserver.permission.*`; engine classifies excess write/admin grants for warning only and does not expand application authorization. | Host identity cases plus existing scope-policy test sources. | Source authored; NOT RUN. |
| F142 | The new authorization registry serializes each full scope key, advances a monotonic in-memory grant revision on evidence/policy changes, revokes references before invalidation, and performs current provider/policy/profile rereads on resolve. Legacy report evaluation is also serialized and rechecks policy revision before handoff. | `permission_authorization_adapter_test.dart`: evidence change revokes and invalidates, expiry, profile replacement; `permission_port_adapter_test.dart`: concurrent evidence evaluations serialize revisions. | Source authored; NOT RUN. |

## Cross-stage host API

W1 confirmed the required per-session `OperationGate` on `SqlServerHostSession`. The handler API is `SqlServerPermissionHostHandler.GrantsAsync(requestId, envelope, cancellationToken)`; route only the frozen `grants` operation. The request uses the canonical `{sessionId, resource:{kind,id}}` payload and outer generation. Response follows provider-wire R1 exactly; policy/grant revisions remain in Dart and are never caller-asserted over the wire.

## Verification and limits

- `git diff --check`: clean.
- Ownership guard: passed for all changed paths; no symlinks or reserved edits reported.
- Flutter/Dart/.NET SDKs are unavailable in this Cloud environment; format/analyzers and native source analyzers are NOT RUN. No dependency or lockfile changes.
- Authored tests are NOT RUN. No builds, app execution, database access, Actions, or runtime checks were performed.
- Stage acceptance remains pending exact integration, SDK-backed static checks, architect review, and cross-stage D03 registration/wiring.
