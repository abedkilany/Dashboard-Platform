# D02 W02/S04 W2 handoff

## Scope delivered

- SQL Server grant observation now runs each multi-result provider batch once and reads the initial result plus its permission-name result from the same reader. The database branch reads permission names from the second result set rather than trying to read them from the first.
- Database and table checks execute in the target database context, use database-local object names for `HAS_PERMS_BY_NAME` / `fn_my_permissions`, and restore the connection's original database in `finally`. The host session operation gate serializes this context switch.
- Native database discovery and schema disclosure recheck current provider catalog grants while holding the existing operation gate. Failure or unknown permission evidence fails closed.
- Session bindings capture the application principal and role from the successful connect context. Requests and closes recheck project/principal/role and that the same binding remains registered across asynchronous profile-generation reads. Ordinary typed provider errors no longer discard an otherwise current host session; stale generation/session and host/protocol failures still invalidate it.

## F-ID status

- F006, F016, F017, F138: PARTIAL. Current provider-backed grant and schema metadata checks are present, including fail-closed current-source/database checks. Runtime DB verification and complete end-to-end acceptance remain unverified.
- F007: PARTIAL/BLOCKED on D03 B02 result issuer and current-plan binding. D02 preview continues consuming the existing `ErrorAwareQueryResultsPort` / `ResultPageLease` contract; no alternate contract was introduced.
- F111, F139–F142: PARTIAL. Existing permission policy, current-grant authorization, and invalidation fanout remain in place. Durable audit/consent composition and end-to-end runtime proof are not provided by the W2 path.

## Tests and checks

- Authored production source changes only; no test files changed in this worker branch. W1 owns the connection AC test/fixture paths; the required distinct application-principal versus SQL-login case was sent to the manager for W1's source-test handoff because the existing fixture currently uses a null application principal.
- Tests, builds, application execution, DB access, restore, and Actions: NOT RUN, per assignment.
- `git diff --check` and ownership guard are run before checkpointing.
