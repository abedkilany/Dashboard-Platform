# D02 W02/S04 W2 handoff

## Scope delivered

- SQL Server grant observation now runs each multi-result provider batch once and reads the initial result plus its permission-name result from the same reader. The database branch reads permission names from the second result set rather than trying to read them from the first.
- Database and table checks execute through a bounded, fully qualified `database.sys.sp_executesql` call with bound object parameters. The procedure executes in the target database's securable context and returns without changing the host connection's selected database.
- Native database discovery and schema disclosure recheck current provider catalog grants both before and after reading metadata while holding the existing operation gate. Failure or unknown permission evidence fails closed.
- If final page sizing rejects a response after a continuation token was allocated, the unused opaque token is bounded by the existing cursor registry's 2-minute lifetime, pruning, and 10,000-entry capacity. It carries no authority without a live session, matching generation, resource, fingerprint, and page limit.
- Session bindings capture the application principal and role from the successful connect context. Requests and closes recheck project/principal/role and that the same binding remains registered across asynchronous profile-generation reads. Ordinary typed provider errors no longer discard an otherwise current host session; stale generation/session and host/protocol failures still invalidate it.
- `SqlServerConnectionClient` now implements the existing `ConnectorPort`: listDatabases, schema, grants, cancel, close, and execute use the connector-owned session registry / existing execute transport. Catalog/grant responses are strictly decoded against current generation and canonical resource IDs; malformed shapes fail with typed provider errors and explicit `unknown` grant states are retained.
- Catalog decoding verifies page limits/cursors, canonical database/table/column IDs, schema fingerprint and visibility, exact table-nested versus flattened column order and metadata, and grant operation/evidence correspondence. Permission evidence references must have the host's redacted 40-hex digest form and UTC timestamps.

## F-ID status

- F006, F016, F017, F138: PARTIAL. Current provider-backed grant and schema metadata checks are present, including fail-closed current-source/database checks. Runtime DB verification and complete end-to-end acceptance remain unverified.
- F007: PARTIAL/BLOCKED on D03 B02 result issuer and current-plan binding. D02 preview continues consuming the existing `ErrorAwareQueryResultsPort` / `ResultPageLease` contract; no alternate contract was introduced.
- F111, F139–F142: PARTIAL. Existing permission policy, current-grant authorization, and invalidation fanout remain in place. Durable audit/consent composition and end-to-end runtime proof are not provided by the W2 path.

## Tests and checks

- Added synthetic framed-host source tests for production ConnectorPort database/schema/grant roundtrips, app-principal/provider-login separation, callback invalidation binding, and fail-closed preview authorization when grant revisions change. Existing discovery preview tests also cover current schema handoff and stale-result release. Tests, builds, application execution, DB access, restore, and Actions: NOT RUN, per assignment.
- `CallbackPermissionSessionInvalidator` implements the existing permission session invalidation port without importing a connector package. D02 composition can bind it to `SqlServerSessionRegistry.invalidateSession(event.session, context)` and fail the callback if it returns false. The existing `CompositePermissionStateInvalidator` then attempts sessions, result discard, and cache invalidation in order; D03 owns the result and cache callbacks and must discard/reject R2 result leases and cached materializations for the event's resource/session scope.
- `git diff --check` and ownership guard are run before checkpointing.
