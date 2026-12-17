# Parallel Execution & Code Maintainability — V2.0

2026-12-17 | Owner-approved maximum of four concurrent cloud managers; engineering schedule and code standards proposed for review. G0 remains OPEN. This document revises scheduling, not the approved functional scope. No coding, builds, agent launch or test execution authorized.

## 1. Revised execution schedule

The ten stages and all F001–F150 primary allocations in DEVELOPMENT_PLAN.md remain unchanged. One manager per active stage, 1–3 workers per manager; maximum four managers / twelve workers (sixteen agents) concurrently, all on cloud using owner-designated Luna 6 High subject to actual availability. Manager coordinates, integrates and reports only; no coding. The architect centrally admits stages, reviews, and approves merges.

| Wave | Manager A | Manager B | Manager C | Manager D | Entry gate | Functions |
|---|---|---|---|---|---|---:|
| W01 | D01 Foundation | — | — | — | G0 approved | 8 |
| W02 | D02 SQL Server/catalog/permissions | D03 Other sources/query/cache | D04 Transformations | D08 Visual components | D01 accepted; interface-readiness gates below | 66 |
| W03 | D05 Semantic model/RLS | D06 KPI/calculations | D09 Dashboard designer/filters | — | W02 accepted; interface-readiness gates below | 59 |
| W04 | D07 KPI mapping/refresh | — | — | — | W03 accepted | 12 |
| W05 | D10 Composition/export/release integration | — | — | — | W04 accepted | 5 |
| Total | | | | | | 150 |

Manager A–D are scheduling slots, not persistent conversations or permanent staff. Each stage starts with a fresh manager and workers. Session cap 180 minutes including last 15 minutes for integration/report; unfinished work resumes in a new session from GitHub evidence. A wave completes only when every included stage is independently accepted by the architect. Five waves imply a nominal 15 hours of manager-session wall-clock time **only if** all sessions finish in one timebox and waves overlap perfectly; excludes G0, architect reviews, corrections, continuation sessions, cloud capacity and Part B. Not a deadline or promise. Workload is not proportional to F-ID counts.

## 2. Conditional parallelism — no assumed dependency removal

Separate compile-time import dependencies, contract prerequisites, implementation prerequisites and end-to-end runtime acceptance. D01 must deliver frozen executable public ports/DTOs, fixture adapters and contract test sources, typed read-only query/result/security contracts, transform/model/metric/filter/visual specs and persistence extension boundaries, workspace skeleton, design system interfaces, package manifests and feature registration interfaces for all downstream stages. G0 must first finalize signatures, ownership, versions, security semantics and concrete package DAG. No placeholder production success.

| Stage | Accepted implementation prerequisite | Contract-only inputs permitted during parallel authoring | Later integration |
|---|---|---|---|
| D01 | G0 | None | Shared foundation |
| D02 | D01 | Query executor/transport ports; catalog and permission DTOs | D03 query/discovery integration at W02 closure |
| D03 | D01 | Connector and permission contracts; per-source adapters | D02 real SQL Server adapter binding at W02 closure; RLS binding at W03 closure |
| D04 | D01 | Query/transform execution contracts, catalog and storage ports; fixture data | W02 query integration |
| D08 | D01 | VisualSpec, typed result, format, filter-event, design contracts; fixture result provider | D09 composition and D10 live results |
| D05 | W02 | Metric/filter extension contracts; no import of unfinished D06/D09 internals | W03 semantic/RLS wiring |
| D06 | W02 | Frozen model graph, date/filter context and query contracts; contract fixtures for D05 | W03 semantic metric integration |
| D09 | W02 | Frozen model/filter, metric result, persistence and refresh ports; fixtures for D05/D06/D07 | W03 semantic/filter wiring; D07 refresh binding |
| D07 | W03 | Accepted model, metrics, query, cache, storage and dashboard public ports | D10 end-to-end composition |
| D10 | W04 | Accepted engine and feature APIs | Final integrated source/static acceptance |

These are conditional admission rules, not proof that a concrete dependency graph is already acyclic. Where a real implementation is mandatory, or a frozen contract/fixture is insufficient, delay that specific lane or stage until its predecessor is accepted. Do not invent or replace a production implementation with a fake. At wave closure, reconcile integration obligations and analyze the integrated tree. Any dependent implementation may not be called complete before required binding is authored and reviewed. D10 closes all remaining end-to-end source integration obligations; Part B verifies runtime. No dependency-related silent deferrals.

## 3. Exclusive ownership and proposed paths

Exact allowlists are to be generated from the frozen repository tree at G0/D01; this is the namespace plan, not evidence of existing files. Each stage owns its feature-specific tests under the corresponding package and its own docs/stages/<stage>/ and traceability fragment. Each worker receives disjoint subpaths; manager may integrate their commits but cannot author fixes.

| Stage | Exclusive primary paths (within monorepo) | Worker scopes (up to 3) |
|---|---|---|
| D01 | core/**, workspace/config files, packages/design_system/**, packages/gateway_protocol/**, engines/connection_engine/lib/src/profiles/**, engines/security_engine/lib/src/vault/**, engines/storage_engine/lib/src/project/**, platforms/*/foundation/** | W1 core/workspace/profiles; W2 vault/platform foundation; W3 storage/interchange |
| D02 | connectors/sql_server/**, engines/discovery_engine/**, engines/permission_engine/**, engines/security_engine/lib/src/source_auth/**, apps/dashboard/lib/features/{connection,catalog,permissions}/** | W1 SQL/auth; W2 discovery/UI; W3 permission/UI |
| D03 | connectors/{postgresql,mysql,mariadb,oracle,sqlite,excel,csv,json,web_api}/**, gateway/**, engines/connection_engine/lib/src/{adapters,modes}/**, engines/query_engine/**, engines/cache_engine/**, engines/diagnostics_engine/lib/src/query/**, engines/security_engine/lib/src/source_privacy/** | W1 relational; W2 file/API and privacy; W3 query/cache/diagnostics |
| D04 | engines/transformation_engine/**, apps/dashboard/lib/features/transformation/** | W1 basic operators; W2 advanced operators; W3 M/pipeline |
| D08 | engines/visualization_engine/**, apps/dashboard/lib/features/visuals/** | W1 cards/tables/format; W2 common charts; W3 advanced charts |
| D05 | engines/relationship_engine/**, engines/security_engine/lib/src/row_policy/**, apps/dashboard/lib/features/{model,roles}/** | W1 relationships; W2 semantic metadata; W3 RLS |
| D06 | engines/kpi_engine/**, engines/calculation_engine/**, apps/dashboard/lib/features/kpi/** | W1 metric definitions; W2 basic calculations; W3 time/DAX |
| D09 | engines/dashboard_engine/lib/src/{layout,designer,navigation}/**, engines/filter_engine/**, engines/storage_engine/lib/src/{reports,templates}/**, apps/dashboard/lib/features/{designer,filters,reports}/** | W1 layout; W2 filters; W3 navigation/templates |
| D07 | engines/mapping_engine/**, engines/refresh_engine/**, engines/performance_engine/lib/src/model/**, engines/storage_engine/lib/src/model/**, apps/dashboard/lib/features/{mapping,refresh}/** | W1 suggestions; W2 validation/persistence; W3 refresh |
| D10 | engines/export_engine/**, engines/security_engine/lib/src/export_policy/**, engines/performance_engine/lib/src/visual/**, engines/dashboard_engine/lib/src/setup/**, engines/{localization,update}_engine/**, apps/dashboard/lib/{app,bootstrap,features/setup,features/export}/**, distribution/**, tests/integration/** | W1 exports; W2 composition; W3 diagnostics/platform/release |

Shared surfaces (root pubspec/lockfile, analyzer configuration, package public barrels/manifests, platform runner files, route registry, schema migrations, central ledger, CI, common fixtures) are single-writer locks held by the architect or an explicitly assigned worker in a serial integration window. D01 creates initial manifests/ports; later stages propose changes rather than edit shared files concurrently. Shared engine subtrees (connection, security, storage, dashboard, performance) have distinct subpath ownership; the same rules apply to their tests. New packages/dependencies, migration numbers, code generation and shared localization keys require a reserved owner and integration step. Stage-specific registration modules are composed centrally rather than having everyone edit main.dart. No manager may manually resolve a substantive source conflict by coding; return to responsible worker or architect. No blanket allowlist overriding a more specific reserved path. Authoritative explicit file lists and ownership manifest must precede each assignment.

## 4. Professional maintainability standards (proposed)

Use modular packages organized by responsibility and feature; pure Dart domain and typed interfaces, platform-specific code behind adapters, UI renders state and delegates use cases. Public API is deliberate; no imports into another package's lib/src, no cyclic dependencies, no global mutable service locators, no duplicated calculations or SQL in widgets. Prefer composition, explicit dependencies, immutable models, typed errors, cancellation, parameterized read-only queries. One source of truth for business rules. Avoid unnecessary abstractions and micro-files created solely to satisfy line counts.

Example:
```text
engines/kpi_engine/
  lib/kpi_engine.dart              # public exports only
  lib/src/domain/
    metric_definition.dart
    metric_dependency_graph.dart
  lib/src/application/
    create_metric.dart
    validate_metric.dart
  lib/src/infrastructure/
    metric_repository_adapter.dart
  test/domain/
    metric_definition_test.dart
  test/application/
    validate_metric_test.dart
  pubspec.yaml
  README.md
apps/dashboard/lib/features/kpi/
  presentation/pages/kpi_catalog_page.dart
  presentation/widgets/metric_card.dart
  presentation/state/kpi_catalog_controller.dart
```

| Metric (handwritten Dart) | Target | Review rule |
|---|---|---|
| File length (physical lines) | <= 250 | 251–400: justify in review; >400: split or architect-approved documented exception |
| Function/method length | <= 40 | >60: refactor or documented exception |
| Class length | <= 150 | >250: split or documented exception |
| Nesting depth | <= 3 | >4: review/refactor |
| Cyclomatic complexity per function | <= 10 | >15: refactor or documented exception |

Measure consistently with pinned tooling; generated code, localization resources, schemas and data fixtures excluded from handwritten-code limits but remain reviewed for correctness. These are engineering review thresholds, not claims that short files alone guarantee quality. Keep coherent algorithms intact where splitting harms clarity; no mechanical fragmentation. Use snake_case filenames, UpperCamelCase types, lowerCamelCase Dart members, descriptive names, named constants, clear public API documentation, small pure widgets/use cases, consistent formatting and strict analyzer rules. Tests organized by feature and scenario; no monolithic test files. Avoid giant main.dart, engine.dart, services.dart, utils.dart or screen.dart files.

## 5. Cloud isolation, GitHub and acceptance

- Separate stage branches from an exact approved wave baseline; each worker has isolated worktree/branch or equivalent cloud workspace. Example dev/D02/session-01 and dev/D02/session-01/w1. No direct concurrent writes to main, no force-push, no deletion of protected main. Feature branches temporary. Each manager merges only worker work within their stage branch and opens a PR; architect centrally controls sequential integration to main after review.
- Before each merge, check changed paths against the approved allowlist, check for overlapping locks, verify current main, reconcile any changed contract and re-run permitted static analysis on the integrated revision. If a contract changes, suspend affected lanes, publish a new version and update consumers before continuing.
- Enforce formatting, static analysis, dependency DAG/private-import checks, path ownership, size/complexity checks, secret scanning and ledger validation without executing application/tests in Part A. Actual scripts, branch protection, cloud quota/model/worktree capabilities and CI settings are G0 deliverables; not configured yet. Automated test workflows must stay disabled through Part A.
- Stage reports contain exact base/final SHA, allowed/changed paths, F-IDs, tests authored (NOT RUN), static analyzer evidence, exceptions, pending bindings, blockers, timing and resume checkpoint. Architect repairs small deficiencies where capable; major issues return to responsible worker via manager. No wave closure until review and required integration reconciled. GitHub is single source of truth.
- Part B remains unchanged: full regression, isolated failing-test repair, full regression again, practical Windows use and issue logging, repair and final regression. No tests run in this plan revision.

## ADR-004 closure gate
Freeze and reconcile each stage's exact remote refs and expected SHAs before architect merge and cleanup. Delete only verified integrated refs after merge; never another active stage's refs. Preserve worker evidence. Dependent stage admission requires CLOSED, not CLEANUP_PENDING. Follow docs/g0/09_BRANCH_CLEANUP.md.
