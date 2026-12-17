# D01/S02 W2 — credential lifecycle closure

## Delivered

- `CredentialVaultAdapter` requires an active project for writes, resolves credential owners in that project before reads and deletes, and rejects absent or cross-project owners before touching protected storage.
- `ScopedCredentialRevocationHandler` revokes each matching profile owner by optimistic revision, emits a typed `credentialRevoked` transition through `SourceInvalidationPort`, then allows the vault entry to be removed. Empty owner sets, duplicate owners, mismatched scope/generation, cancellation, persistence errors, or invalidation errors fail closed and retain the vault entry.
- Each successful `put` creates an in-memory project/profile write receipt. `confirmAttachment` consumes it only after the exact profile/reference is visible in the scoped owner resolver. `rollbackUnattached` deletes only with the matching unconsumed receipt and an empty current project owner set; generic `delete` still rejects ownerless references. Confirmed references cannot use the rollback path.
- Test sources cover generation transitions, project isolation, missing owners, invalidation failure after profile revocation, cancellation after profile revision advances, pending-write confirmation, and fail-closed rollback. **Tests were authored and NOT RUN.**

## Boundary and remaining risk

`SourceGenerationStamp` is the D01 contract for tagging sessions, bindings, results, and cache entries; consumers must admit an artifact only when its stamp matches the current project/profile/source generation. The `SourceInvalidationPort` is the typed seam used when a profile is replaced or its credential is revoked.

D01 does not contain runtime session, query, binding, or cache consumers that enforce generation checks. That composition belongs to D02/D03/D10, so runtime stale-result rejection remains **PARTIAL / downstream-owned**. Profile replacement likewise persists a newer revision before invoking the typed invalidation seam.

The profile revoke and invalidation are separate persistence operations. If cancellation or invalidation failure occurs after the profile credential is cleared and its revision advances, the handler attempts invalidation, then fails the operation and leaves the protected vault entry in place. The prior generation is stale by the persisted revision, but D01 has no runtime consumer to enforce that check; do not claim live stale-session/cache rejection. In a multi-owner reference, earlier owners may already be revoked when a later owner fails; the vault entry remains available while those profiles are detached.

An ownerless credential can be removed only while its exact pending write receipt remains in the same adapter instance and the active project/profile arguments match. If the receipt is lost on process restart, or any persisted profile owner is found, rollback refuses deletion and retains the protected secret. If a write is interrupted before returning a reference and backend cleanup also fails, the caller cannot confirm or roll back that reference; any remaining in-memory proof is not exposed.

## Verification

- `git diff --check`: exit 0.
- Dart formatter/analyzer: NOT RUN (`dart` and `flutter` unavailable on PATH).
- Tests: authored, NOT RUN. Builds, app launches, and CI: NOT RUN.

No provider session was opened.
