# D01/S03 W1 — persisted profile incarnation

## Decision

Each stored connection profile has a store-issued, immutable 128-bit random
`incarnationId`, separate from the caller supplied profile ID and optimistic
`revision`. The incarnation remains fixed during replacement and credential
revocation. A delete followed by a create, including recreation under the same
project and profile IDs, receives a new incarnation. Project deletion cascades
its profile rows; later recreation starts new profile incarnations as well.
The canonical encoding is exactly 32 lowercase hexadecimal characters; persisted
rows and credential owners with any other value fail closed.

`ConnectionProfilePort.getById` is the authoritative generation lookup. Its
implementation must read persisted state for the active project on every call.
Reconnect checks both revision and incarnation immediately before and after
provider connect; missing rows, unknown incarnations, or lookup errors cannot
authorize a session. Cleanup and invalidation remain defense in depth: a stale
result is rejected by the authoritative lookup even if invalidation failed.

`SourceGenerationStamp` equality includes the incarnation. Credential owners
carry it and revocation compares it as well as project, profile, revision and
opaque reference. Empty/unknown incarnation is invalid at the credential vault
boundary. Replacement and revocation retain the incarnation and advance the
optimistic revision; delete/recreate changes the incarnation even when the
revision resets.

Invalidation events describe revision changes within one persisted profile
incarnation. Delete/recreate does not emit a synthetic cross-incarnation event:
the old row is gone and the recreated row begins a new identity. Existing D01
consumers are limited to reconnect and credential ownership; reconnect uses the
authoritative lookup above. Any later provider/query/cache consumer must perform
the same current-generation comparison and must not rely on receiving a delete
invalidation event to reject old results.

## Persistence and restore boundary

The Drift profile table stores `incarnation_id`. `ensureSchema` adds the column
to an existing table and backfills each legacy row with a fresh random value;
malformed or still-missing persisted values fail profile decoding closed. New
profiles get a store-created random value. Replacement accepts only the current
stored incarnation, then writes that authoritative value, so callers cannot
roll a profile back to a prior generation.

The current project snapshot codec serializes project metadata/payload and
references; it does not serialize connection-profile rows. Restored project
metadata therefore has no authority to supply profile incarnations. Any later
profile import/restore implementation is owned by D01 W3 (import/composite
modes). Its required contract is: discard incoming incarnation values and
create each imported profile through the profile store so it receives a new
incarnation; never restore a deleted incarnation or credential ownership from
snapshot payload. This downstream importer contract is frozen but not claimed
as implemented here.

## Static checks and authored regressions

- Storage tests assert same-ID delete/recreate returns a different incarnation
  and reads back the persisted value.
- Reconnect tests model same-ID recreation during provider connect and require
  rejection/close of the stale session.
- Existing replacement, revision conflict, project-scope and credential revoke
  fixtures now carry explicit incarnation values.
- Drift migration/backfill and real database reopen coverage remains to be
  added with the database test harness; no test or build was executed in S03.
- No credentials or secret material are stored in the profile database or this
  report.
