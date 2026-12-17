# D01/S02 shared contract freeze

**Status:** typed handoff boundaries are frozen for independent stage work. The
downstream schemas below remain stage-owned specifications; they are not claims
of executable provider, query, calculation, or visualization support.

## Boundary ownership

| Boundary | Inputs and outputs frozen here | Validation and version rule | Concrete owner for remaining fields |
| --- | --- | --- | --- |
| Provider permission scope | `RequiredScope` + operation/resource pairs into `PermissionPort`; `ObservedGrants` + provider observations/evidence out; `PermissionReport` separates required, observed, unknown, excess | Missing evidence is `unknown`, never denied/granted by inference. Evidence references must be redacted. Capability and grant names are opaque provider operation IDs. Versioned nested fields require an explicit positive schema version; unknown versions fail closed. | D02 permission/discovery provider adapters define provider catalog metadata and grant evidence details. |
| Provider catalog and schema | `CatalogDatabase`, `SchemaSnapshot`, `SchemaTable`, `SchemaColumn`, `SchemaKey`, source-scoped stable IDs and schema fingerprint; `Projection` selects known `ColumnId`s | Page bounds apply; IDs must resolve against the supplied snapshot; pagination is required for discovery; snapshots carry a revision/fingerprint. Never infer inaccessible metadata as absent. | D02 owns provider catalog metadata and schema refresh mapping; D07 owns drift detection. |
| Query plan and relational AST | `QueryPlan` keeps source scopes, versioned relational AST, typed parameter values, projection/filter/aggregate/order, limit, security scope and revision. `QueryBatch` is the only bounded result handoff. | UI/provider input is never raw SQL. Values are bound parameters, decimals remain canonical strings, result batches are bounded, cancellation/deadline are mandatory, and source scope must be authorized. Unknown AST version/operator fails closed. | D03 query work owns the exact relational node/operator grammar and provider serialization. `QueryPredicate`, `QueryAggregate`, and `RelationalQueryAst` are versioned extension points until that specification lands. |
| Transform plan | `TransformPlan` carries ordered steps with stable IDs, operator IDs, typed argument values, optional prior-step references, and revision; validate/compile/evaluate return typed results | Input references must resolve to earlier steps or declared input; unsupported operators fail closed; no formula can access arbitrary network/filesystem. No raw SQL fallback. | D04 owns the exact M grammar, operator allowlist, argument schema, and error vocabulary under G0.2; D03 owns query-plan serialization. |
| Visual input | `VisualSpec` has stable visual ID/type, role-to-column bindings, versioned format/style/interaction payloads and revision. `QueryBatch` supplies bounded typed values. | Bindings must resolve to authorized query columns. Visual presentation never widens query scope or invents values; unknown style/interaction schema versions fail closed. | D08 owns visual type catalog, style/interaction grammar, accessibility and renderer inputs. |
| Source generation and invalidation | `SourceGenerationStamp` identifies project/profile/source generation; `SourceInvalidationRequest` transitions previous to current generation with a reason and opaque credential references; `CredentialOwnerResolver` scopes credential owner resolution and revision-checked revoke | Project ID is required. Profile revision strictly advances. Revoke clears only the exact matching reference. Invalidation follows persistence and failure/cancellation remains fail-closed. Secret bytes are not represented. | D01 provides the typed seam and profile adapter. Real session/query/cache consumers are D02/D03/D10 composition and remain unverified here. |

## Extension rules

`ContractPayload` remains only where G0.1 leaves nested grammar open. It is a
versioned handoff, not permission to accept arbitrary production input. Each
owner must publish a schema before binding a runtime implementation, including
the exact allowed keys, value types, maximum sizes, unknown-field behavior,
validation errors, and compatibility policy. Version 1 readers reject unknown
versions and unsupported operators. Additive fields require a new documented
minor contract revision; semantic/operator changes require a new schema version.
No extension map may contain credentials, raw SQL, executable code, or unbounded
collections. Callers must validate IDs/revisions against their supplied project,
schema, and authorization context before use.

## Explicitly downstream, still open

The nested query predicate/aggregate grammar, relational AST node set, M parser
and operator grammar, provider-specific scope/catalog metadata, visualization
format/style/interaction grammar, and actual session/cache invalidation bindings
remain owned by D02/D03/D04/D08/D10 as listed above. They must not be reported as
accepted production contracts or implemented by this D01 closure.

## Ownership guard usage

The S02 reservation is in `docs/ownership/D01-S02.json`, pinned to the exact
S01 head and expiring at the S02 deadline. The manager reviews this manifest
before dispatch. Check an active worker range with explicit expectations:

```sh
python3 tools/check_ownership.py \
  --manifest docs/ownership/D01-S02.json \
  --worker W1 --expected-workers W1 W2 W3 \
  --stage D01 --session S02 \
  --baseline f5407b5e5af294d11f282899dc9ce894c9336d13 \
  --range-base f5407b5e5af294d11f282899dc9ce894c9336d13
```

`--range-head` bounds the inspected commit interval. Rename source and target
paths are both checked, and tracked symlinks are checked in the pinned and
target commit trees; working-tree symlinks are also checked when no head is
given. An expired assignment is blocked for active checks. The optional
`--historical-audit` mode is recordkeeping only and prints `AUDIT ONLY`; it does
not extend or restore write authorization. Every expected owner must have one
nonempty, disjoint assignment and no grant may overlap a reserved path.
