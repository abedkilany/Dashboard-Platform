# D02/S03 W2 lane report — PARTIAL

**Pinned parent:** `9a0206dab3c096b5af3a0955bc14069c63e44ee7` (composite C plus manifest M at dispatch: `c1b6b6089b0adc002d0f3324879bcc6a336d7dd7`).

## Scope and source changes

- Catalog discovery cursors now bind an ordered JSON identity containing the exact session reference, project, principal, nullable role, complete source generation, ordered resource tuple, catalog operation, purpose, page limit, and the relevant current policy/grant revision tuple. Structured JSON encoding prevents delimiter collisions.
- Missing principal identity now fails closed. A null role matches only a grant with the same null role; it is not treated as a wildcard. The authority still issues and resolves a fresh grant reference before and after each provider page. Since those references are intentionally random per authorization call, cursor equality uses their stable exact policy and grant revisions after each fresh resolution.
- Schema cursor entries retain the schema fingerprint and revision and the discovery service checks those values against the next returned page. Source and database grants are re-resolved before and after each schema page.
- The native SQL Server host cursor registry also binds operation, page limit, session, generation, resource and provider snapshot fingerprint. This closes continuation reuse between operation/resource/limit shapes while preserving the existing bounded page implementation.

## Authored cases

Added source cases for delimiter-colliding identities, parent/child session reuse, cross-principal reuse, exact null-role scope, changed page limit, cross-operation reuse, absent principal, policy/grant revision changes, and changed schema fingerprint/revision. Existing bounded paging and response checks remain in place. Native host cases cover mismatched operation, resource, fingerprint, session and page limit.

**All tests are NOT RUN.** No build, application, provider, database, dependency restore or Actions workflow was run. No shared dependency or manifest was edited.

## D02 F-ID status and remaining gaps

F006, F007, F016, F017 and F138 remain **PARTIAL**. No acceptance or runtime claim is made. F007 still requires the D03 authorized preview-plan binder and cross-stage composition. The native host independently binds its session/generation and observes the current provider catalog; no runtime provider revocation behavior was exercised. Formatting, analyzer and native static checks remain unverified under this lane.
