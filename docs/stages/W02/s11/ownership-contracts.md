# W02 S11 ownership and shared contracts

## Baseline

- Source branch: `codex/w02-s10`
- Verified source commit: `55843b803e2c6cec4f12748fd0fa874eb6cbf618`
- Working branch: `codex/w02-s11`
- S10 source review: 59 `SOURCE_COMPLETE`, 7 `PARTIAL`, 0 `BLOCKED`, 0 `NOT_IMPLEMENTED`.
- Tests may be authored but must not be run in Part A. Application builds, execution,
  database access, and GitHub Actions are prohibited in Part A.

## Package ownership

| Package | F-IDs | Exclusive implementation ownership |
|---|---|---|
| A — multi-source production integration | F003, F012, F113 | `connectors/{postgresql,mysql,mariadb,oracle,sqlite}/**`; `connectors/relational_host/**`; `engines/storage_engine/lib/src/project/**` and matching local dataset tests; `engines/security_engine/lib/src/source_privacy/**`; `apps/dashboard/lib/bootstrap/**`; matching connector, host, storage, security, dashboard bootstrap and `s09_sources` tests. |
| B — query execution and composite models | F008, F010, F124; review F125 | `engines/query_engine/**`; `engines/connection_engine/lib/src/modes/**` and matching tests; `engines/transformation_engine/lib/src/pipeline/**` and matching tests. B implements the M-source persistence subtype and pre-read composite authority gate. |
| C — M production editor | F035 | `engines/transformation_engine/lib/src/m_language/**` and matching tests; `apps/dashboard/lib/features/transformation/**` and matching tests; additive `core/contracts/lib/src/engine/structured_transformation_ports.dart`, its existing public barrel export, and focused contract-surface tests. |
| Architect integration | traceability and closure evidence | `docs/stages/W02/s11/**`, the S11 evidence matrix, package integration/decision/security reports, and final review. |

No worker may edit another package's paths. Root package manifests/lockfiles,
central app route registries, CI, and G0 acceptance criteria are reserved and
require an explicit serialized integration handoff. Package C has the
path-specific contract assignment shown above; its M-source repository subtype
must preserve existing repository implementers and use the same project/pipeline
revision CAS as plan persistence. Cross-package source/API changes must be additive and reported before
implementation; no worker may relax existing authorization or privacy checks.

## Shared contracts and security invariants

1. Source identity and lifecycle are source-scoped. Each source's connector,
   session/generation, capability set, protected credential reference, catalog,
   grants, privacy evidence, cancellation/deadline, and cleanup are independently
   owned. Never use caller text to select credentials or provider routes.
2. Provider access remains read-only. Current table grants and generation are
   resolved before each provider read. Source privacy is re-resolved before data
   materialization, cache use/handoff, and publication. Unknown or stale evidence,
   mixed privacy labels, purpose/audience drift, or incomplete source scope fail
   closed.
3. `SourcePrivacyPolicy.authorizeMaterialization` is the existing multi-source
   boundary: callers provide the exact set of current source stamps and an
   `OperationContext` whose `sourceScope` exactly names those sources. It checks
   current evidence and per-source materialization authorization. Composite
   evaluation is local; it must never be pushed to one provider.
4. `QueryModePolicy.validateAuthorized` currently accepts one-source authority
   and explicitly denies `composite`. Composite support must add authoritative
   per-source session/generation/table-grant validation, preserve all existing
   single-source checks, and invoke the multi-source privacy boundary. Removing
   the denial or treating booleans/DTOs as authority is prohibited.
5. DirectQuery refresh must bypass or invalidate cached results and re-enter the
   registered production query path against current provider state. Ordinary
   cache hits stay bound to exact query, principal/role, project/session,
   source/schema/privacy revisions and grants, with current reauthorization.
6. Folding is permitted only for operations whose type/null/overflow behavior,
   result bounds, and provider parity are established. Otherwise execute locally
   under explicit row/byte/deadline limits and report the reason.
7. M editor validation is side-effect free. Save/reopen/execute must use current
   authorization and revision-aware conflict handling. Diagnostics must include
   source locations without query data, credentials, or unauthorized values.

## Updated production authority contracts

- Profile-backed sources use `ConnectionProfilePort`, stable
  `provider:project:profile:incarnation` IDs, exact single-source operation
  contexts, current credential references, source grants, and current privacy
  stamps. Relational and API operations are one-shot; SQLite revalidates the
  immutable snapshot stamp for each bounded read.
- SQL Server keeps the existing route and may open profile-scoped sessions from
  the shared project runtime. Each session binds one profile generation and is
  invalidated, cache-cleared, and closed independently.
- Imported datasets use the encrypted local store's durable owner/privacy
  record, immutable dataset revision, exact per-dataset `importRead` grant,
  source-local session generation, current schema, and current dataset ACL.
  Missing legacy authority records fail closed.
- Composite evaluation validates every source generation, session, table grant,
  principal/role, and matching current privacy evidence before resolving input
  pages. It rechecks input authority after evaluation and before publication.
- Query folding admits only validator-backed plans whose current schema and
  registered grants match. Grouped folding uses a `maxGroups + 1` sentinel that
  is rejected before cache or page registration. Aggregates without proven
  provider parity remain bounded local operations with a reason code.

## Review and evidence rules

Each package must report exact paths, implementation route, tests authored
(unrun), static analysis command/result if run, unresolved integration needs,
security/failure behavior, and any dependency/license evidence. Package
`SOURCE_COMPLETE` claims require production route binding and authored G0
coverage; tests are not runtime-accepted in Part A. Final status must be derived
from code review, not from the requested target.
