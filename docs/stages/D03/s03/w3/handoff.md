# D03/S03 W3 handoff — partial source checkpoint

Status: **PARTIAL; no D03 acceptance claim.** This lane continues W3-owned
query, cache, mode, diagnostics and test paths from the anchored S03 reservation
M `8ae7f412ad687b46a9d0a95956a4eb23652e9f34` (C
`3bd5d8b5ee8ec56139be5c285b9b26468c4e2f4f`). All authored test sources are
**NOT RUN**.

## Source authored

- B03: `RelationalPlanValidator` now accepts explicit null ordering only when
  the `sort` is the AST root, where the SQL compiler can preserve final order.
  Sorts beneath filters/limits or other operators fail closed rather than
  being hoisted to the global result. The root key still has to match the
  ordered `QueryPlan.order` mirror, and the compiler uses AST `nullsFirst`.
- F124 / B04: `QueryCacheScope` now binds exact session and database identity,
  schema revision/fingerprint, generation, purpose/audience and full privacy
  evidence. Every authorized cache get/put requires a current authority
  resolver and rechecks those values as well as each D02 table grant's exact
  session and opaque ref. The legacy scope lacks composite per-database
  provenance, so this cache path explicitly denies composite mode.
- R2 result-reference base: `RegisteredQueryResults` stores process-local R2
  page refs only after an injected current-authority callback succeeds, checks
  project/principal/role/model/source scope and expiry on every resolve,
  caps retention at 128 pages/128 MiB with at most five-minute leases, revokes
  registered refs on release or lost authority, scopes revocation
  events to their owner, and refuses lossy conversion through the R1
  `QueryResultLease` API. Derived refs are not issuable until the plan identity
  blocker is resolved. The registry has no public barrel export.
- Added 10 test source cases across the W3 query/cache suites: 2 for final and
  nested sort semantics; 2 for cache schema/privacy reauthorization; and 6 for
  R2 registration/legacy denial, owner-scoped revocation, preview derivation
  denial, exact declared transform input matching and registry capacity.
  They are **NOT RUN**.

## Exact continuation gaps

- B01 trusted plan issue/lookup and provider execute-frame resolver are not
  implemented. No current D03 session-generation resolver or provider host is
  available in these W3 grants; `executeWithProvenance` returns a typed
  fail-closed result.
- B02 catalog/preview plan binder is not implemented. Current source/database
  catalog grant composition and the separate `preview.read` table grant
  resolver are missing from the available integration; no preview plan is
  issued.
- Error-aware derivation is fail-closed. The frozen shared `TransformPlan`
  contains schema version, revision, steps and declared inputs, but no
  immutable plan ID required by R2 lineage. The registry checks exact declared
  input names and source refs, rejects preview inputs, and returns
  `result.transform_plan_identity_unavailable` before invoking D04. No digest
  or caller-supplied substitute identity is used.
- Local multi-source composite execution remains blocked: no current
  per-source session/schema/privacy composition and independently authorized
  local join executor exists in the frozen interfaces. The single-source
  validator and cache remain fail-closed for composite claims.
- F008–F010 plan issuance/execution, F122–F125 full result/cache/diagnostic
  handoff, plus cross-stage query-to-transform lineage remain **PARTIAL**.
  Provider execution and end-to-end composition are not established by these
  W3 changes.

No dependency, package manifest, shared contract, barrel, app/bootstrap,
provider/database access or integration branch file was changed by W3. No
tests, builds, application, dependency restore or Actions were run.
