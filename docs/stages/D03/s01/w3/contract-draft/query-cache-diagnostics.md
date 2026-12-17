# D03/S01 W3 contract draft — query, cache, diagnostics

**Status:** proposal for architect review; not frozen and not a shared interface. It records the intended constraints for F008–F010 and F122–F125 against D01-contracts-0.2.0 and G0.3. Downstream workers must wait for architect disposition before depending on this draft.

## Typed relational request

A query is a bounded, versioned relational AST, never SQL text. The decoder accepts exactly the declared keys at each node, rejects unknown keys, duplicate keys, unknown enum values, invalid value types, and unsupported schema versions, and enforces a maximum AST depth of 32 and maximum node count of 2,000 before planning. Node variants: `scan(tableId)`, `project(input, columns)`, `filter(input, predicate)`, `aggregate(input, groups, measures)`, `sort(input, keys)`, and `limit(input, count)`. A scan binds only to a table and columns in the current authorized schema snapshot. Projection and grouping lists are nonempty, duplicate-free, and refer to resolved column IDs. Sort keys are resolved columns or aggregate aliases with explicit ascending/descending and null ordering. Limit is positive and at most the operation row budget.

Predicates are typed comparisons (`eq`, `ne`, `lt`, `lte`, `gt`, `gte`, `isNull`, `isNotNull`, `in`, `and`, `or`, `not`) over resolved columns and typed literal/parameter references. `in` lists and boolean child lists are nonempty and bounded; null uses explicit null predicates, never equality-to-null. Aggregate allowlist is `countRows`, `count`, `countDistinct`, `sum`, `average`, `min`, `max`. Type checking rejects invalid operator/type pairs, invalid aggregate inputs, and ambiguous decimal/null semantics before dialect compilation. No function calls, raw fragments, joins outside the authorized model graph, subqueries, arbitrary expressions, multiple statements, writes, DDL, procedures, locking, external access, or unknown grammar. No fallback to caller SQL.

Parameter values are separate from the AST and carry declared logical type plus nullable value; parameter names are generated/resolved by the planner. Literal data never enters SQL text. Dialect compilers quote only identifiers resolved from the snapshot, emit placeholders for all values, and return SQL plus an ordered typed binding list in a private execution plan. Plans cannot be caller-constructed or executed after their source generation, schema revision, policy grant, or authorization expiry changes.

## Authorization, planning, and execution

Planning resolves source/table/column IDs, checks project and source scope, effective permissions, role/RLS policy, privacy compatibility, current `SourceGenerationStamp`, grant expiry, and supported dialect capabilities. The provider independently validates the opaque authorized plan and its generation/grant before execution. The plan binds one source scope; cross-source composition requires an explicit privacy-approved bounded local plan and may not widen either input scope. Import materialization is allowed only when the selected mode and privacy policy authorize it. DirectQuery reauthorizes on every request and may not serve a cached prior result after revocation. Composite plans preserve each source's independent authorization and privacy scope.

Execution is read-only and parameterized. Each request has a monotonic elapsed measurement, cooperative cancellation, and deadline. Defaults follow G0.3: 30 s, 1,000 rows, 2 MiB per batch, two concurrent source operations, preview 100 rows (hard preview cap 1,000). Effective bounds are the strictest of caller, policy and provider limits; invalid or exceeded bounds fail with a typed safe error rather than silently truncating. Batch iteration checks cancellation, deadline, generation and grant freshness before each fetch and before publishing each result. Cancellation closes provider resources where supported; results obtained after cancellation, deadline, revocation or generation change are discarded. No overlapping refresh/query job for the same scoped operation.

## Cache identity and invalidation

Cache identity includes project, principal, role, source and profile incarnation/revision, source/schema revision, model revision, canonical typed AST, canonical parameter values, effective filters, privacy/import mode, and policy/grant revision. Cache lookup checks all identity components, current generation, active unexpired grant, TTL, and authorization before returning data. An incomplete/unknown scope is a miss/deny, never a wildcard. Different principals, roles, projects, source generations, filters, or import modes cannot share entries.

Invalidate on source/profile replacement or deletion, credential revocation, grant/role/RLS change, schema drift, model/filter changes, source revision change, privacy policy change, or explicit refresh. Deletion and recreation with the same profile ID is distinguished by incarnation (ABA). In-flight reads recheck the authoritative generation after I/O and discard stale output even if cleanup events were missed. Revoked grants and expired grants deny cache hits and trigger invalidation. Persistent imported data is encrypted at rest and remains project/principal/policy scoped; no plaintext disk cache by default.

## Diagnostics

Query diagnostics expose correlation/request ID, safe source alias, dialect identifier, normalized AST/plan summary, start/elapsed monotonic duration, outcome category, bounded rows/bytes, cancellation/timeout flags, and redacted error category. They must not include credentials, credential references, parameter values, SQL literals, raw SQL, returned rows, private endpoints, or unredacted identifiers. Redaction is applied before storage and before display/export; diagnostic payload size and retention are bounded. F122 reports a redacted plan summary; F123 reports measured elapsed duration and canceled outcome distinctly.

## Required negative-case test authoring (Part A tests are not run)

- Reject unknown AST keys/operators/types, malformed typed values, excessive depth/node/list sizes, invalid decimal/null comparisons, and invalid aggregate type combinations.
- Verify all compiled values are bound parameters and identifiers come only from the schema snapshot; raw SQL and SQL-like payloads cannot enter any node.
- Deny unsupported dialect operations without SQL fallback; verify read-only plans and bounded row/byte/time/concurrency budgets.
- Cache miss/deny after schema/source revision, role/grant revocation, grant expiry, privacy-mode change, and changed effective filters; prevent cross-project/principal/role/source hits.
- Recreate a profile with the same profile ID and a new incarnation (ABA); ensure old cache and session are rejected.
- Change generation or revoke authorization while provider I/O is pending; stale-after-I/O data must be discarded before publication.
- Verify import, DirectQuery and composite execution preserve source, privacy, principal and role scopes; DirectQuery reauthorizes each request.
- Verify diagnostics redact parameters, literals, credentials, endpoint data and result rows; timeout and cancellation have distinct safe categories.
