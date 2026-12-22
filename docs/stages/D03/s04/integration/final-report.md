# D03 W02/S04 Integration Report

**Status: PARTIAL — no F-ID accepted.** This checkpoint implements trusted single-source query issuance, current authority rechecks, bounded B01 frame construction, in-memory R2 root/derived result registration and revocation, a B02 preview authorizer, transformation resolution/evaluation and a bounded safe folding subset. It is source work only; Part A tests were authored but not executed. Architect review and application/host composition remain outstanding.

## Checkpoint

- Baseline: `e58d033a1253b780c6fa2c1ab9859b9d5fdcee1f`
- Branch: `d03/W02/s04/integration`
- Exact code checkpoint (parent of this report commit): `2b00a376e2c1aa1e5a739d9460913ebf14da41f0`
- Parent target: `architect/W02/s03/integration`
- Ownership manifest: `docs/ownership/D03-S04.json`; latest independently anchored SHA-256 `4594a47a33e7b4ccdd46d30ca320eb47a62f305e52da4a464e0508a4bf578b20`
- Worker changes were audited against their exact manifest grants. `git diff --check` passed.

## Implemented

- Trusted query-plan registry issues opaque authorization refs and stores immutable canonical plans/bindings. It binds current project, principal/role, model, source generation, schema, grants, page and identity; callers cannot execute an opaque-shaped ref that was not registered.
- B01 execution resolves a registry-owned single-source binding, rechecks original current grant refs and privacy/schema authority before and after provider I/O, builds the strict bounded Execute V2 frame, preserves child request ID/deadline semantics and registers only measured bounded R2 pages. Root provider leases preserve the parent request ID. Provider frame construction and execution are injectable; the integration is not composed into the D02 native host/application here.
- R2 result resolution compares current execution binding and lease provenance; ownership refs are consumer-scoped. Derived evaluation uses the repository's stored transform plan as sole executable authority, rechecks it after evaluation before publication, keeps exact parent/schema/grant/privacy lineage, rejects preview/import derivation and bounds ancestry. Revoking/expiring an ancestor invalidates descendants.
- B02 authorizes only a canonical one-table V2 scan/project with exact ordered projection, source/database `catalog.read`, table `preview.read`, and one bounded page. Preview refs retain intent and cannot resolve through the general query route.
- Current query authority resolves a stable selected schema subset, session generation, exact source/database/table permission refs and current privacy stamp; it re-resolves the original grant refs and rejects changed evidence.
- Current transform resolution checks stored project/pipeline identity, schema version and revision. Error-aware derived evaluator requires exact caller/stored plan equality and evaluates only the repository copy.
- Query folding currently supports a bounded single-source/table `selectColumns` subset, flattening chained projections; unsupported semantics return typed failures.
- Cache access snapshots original refs and revalidates exact grants after schema/privacy awaits; preview and composite cache entries are denied.
- Safe query diagnostics record bounded duration and fixed success/failure outcome only. They contain no query literal, row identifier or raw provider text.

## F-ID status

All statuses remain **PARTIAL** or **BLOCKED**. No tests were executed and no runtime acceptance is claimed.

| F-ID | Status | Evidence and remaining gap |
|---|---|---|
| F003 | PARTIAL | Source/database identity is kept exact and provider execution is single-source. Cross-source execution/join composition is not implemented in this lane. |
| F008 | PARTIAL | Opaque trusted plan issuer, exact binding rechecks and B01 frame binder are present. D02 host/application composition and runtime evidence are missing. |
| F009 | PARTIAL/BLOCKED | Isolated local import execution is not implemented; current import/result policy seams do not establish a production reader. |
| F010 | PARTIAL | Current schema, grant and privacy rechecks are implemented behind authoritative callbacks. Durable privacy authority and production composition remain absent. |
| F011 | PARTIAL/BLOCKED | CSV/JSON policy/import code exists. Excel archive policy does not include a reviewed OOXML workbook reader. |
| F012 | BLOCKED | PostgreSQL/MySQL/MariaDB/SQLite have policy helpers but no approved provider hosts/drivers; Oracle redistribution/platform/version evidence is unresolved. No dependencies or hosts were added. |
| F013 | PARTIAL/BLOCKED | Web API request policy exists; production HTTP transport, credential resolver and gateway composition are not provided here. |
| F113 | PARTIAL | Source privacy scope, evidence and revocation are rechecked. Durable policy repository and application composition remain outstanding. |
| F122 | PARTIAL | Provider completion/failure diagnostics use fixed safe events. A richer typed plan summary and runtime diagnostic evidence are outstanding. |
| F123 | PARTIAL | Provider-page elapsed duration is measured with a monotonic stopwatch. Tests were not run and runtime performance evidence is absent. |
| F124 | PARTIAL | Safe same-source projection folding is implemented. Other operators deliberately fail closed; no provider folding runtime proof exists. |
| F125 | PARTIAL | Cache rechecks stable original grants/context after current schema/privacy lookups and rejects preview/composite use. Runtime evidence and production callback composition remain outstanding. |

Related W02 obligations: F007 has the B02 authorizer but the current D02 host does not accept `preview.read`, and SQL Server continuation is unsupported; no promotion to `query.read` is allowed. D04 F034 current pipeline resolution and error-aware data-page derivation are connected through the evaluator, while unsupported/multi-page paths fail closed. F033 typed quality-report output still has no D03 registration path. D02 preview identities are resolved separately; the current execution route/provider cannot service them. D08 can consume registered R2 refs, but application bootstrap/current visual-spec composition remains Architect work.

## Explicit blockers and coordination

- D02's current SQL Server validator/host accepts a single table `query.read` scope and rejects B02's `preview.read` path. It also rejects continuations. Do not change intent or claim preview/provider continuation support; Architect/D02 coordination is required.
- D03 provider page execution is injectable through the exact page-preserving callback and the frame is constructed from trusted binding metadata. D02 native transport/driver composition, package exports and application bootstrap are still separate Architect integration work.
- Approved driver dependencies, host projects, Oracle redistribution/RID evidence and an Excel OOXML parser remain unresolved; no fake implementation, dependency or host was added.

## Verification

- Ownership manifest preflights and worker delta audits passed for the integrated scope.
- `git diff --check` passed on the integrated tree.
- Dart/Flutter analyzers were unavailable on `PATH`; no tests, builds, apps, databases, Actions or static analyzer were run. Authored tests remain NOT RUN.
- No F-ID acceptance, W02 closure, W03 admission or main merge is claimed. Architect review is required on this exact checkpoint.
