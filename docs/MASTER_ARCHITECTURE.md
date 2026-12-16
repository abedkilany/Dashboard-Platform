# Dashboard — Master Architecture V1.0

2026-12-16 | Draft engineering baseline | Greenfield project

This document records the architecture prepared so far, not a frozen implementation specification. [Functional baseline](FUNCTIONAL_BASELINE.md) is authoritative for all 150 IDs. [Preparation gate](PREPARATION_GATE.md) tracks unfinished work.

## 1. Scope and decisions

Flutter/Dart; modular monorepo; Windows first, Android/iOS/Web/Linux/macOS architectural targets. No reuse of old application. Generic BI, not a supermarket-specific product. Source databases read-only. No separate runtime, manual driver installation or mandatory external service for Windows. Web browsers cannot directly open arbitrary database TCP connections; an authenticated HTTPS gateway is the proposed Web approach. Native platforms may use direct adapters or the same gateway. Gateway deployment, authentication, reachability and cost require approval before Web release. Never expose database credentials to browser code.

## 2. Repository structure (proposed; documentation only at this checkpoint)

```text
apps/dashboard/              # Flutter shell, feature screens, composition root
core/contracts/              # immutable DTOs, ports, errors, capability definitions
core/testing/                # shared fixtures and contract test harness
engines/<name>/              # 21 independently owned packages
connectors/<source>/         # source-specific implementations
platforms/<platform>/        # native/browser adapters
packages/design_system/      # shared widgets and themes
packages/gateway_protocol/   # versioned HTTPS contract
gateway/                     # optional separately deployed service
tests/                       # integration, end-to-end, acceptance
docs/                        # ADRs, inventory, contracts, traceability
tools/                       # lint, dependency checks, developer tooling
distribution/                # packaging and signing
```

Dart Pub Workspaces, one dependency lockfile, pinned Flutter SDK, strict analyzer, public package exports, private implementation in lib/src, test/, README, ownership and changelog per package. Suggested engine package layout: lib/<engine>.dart, lib/src/domain/, lib/src/application/, lib/src/infrastructure/, test/, pubspec.yaml, README.md, CHANGELOG.md. UI packages may depend on Flutter; analytical domain remains pure Dart. No platform imports in domain, cycles, cross-package private imports, SQL or calculation logic in widgets, or duplicated functionality. Composition root injects implementations. Short-lived reviewed branches into protected main are proposed (not configured). Contract changes require architect review.

## 3. Engine ownership and traceability (draft)

Each ID has exactly one accountable engine; other engines can contribute through public contracts. Engine folders use the suffix _engine.

| Engine | Primary functional IDs | Responsibilities / dependencies via ports | Team |
|---|---|---|---|
| connection | F001–F005, F008–F015, F138 | Profiles, capabilities, sessions; security | T02 |
| permission | F139–F142 | Effective grants, actual vs required; connection, discovery | T03 |
| discovery | F006–F007, F016–F017 | Catalog, preview, types; connection, query | T04 |
| relationship | F036–F048, F052 | Model graph, cardinality, date dimension; discovery | T04 |
| transformation | F018–F035 | Typed transformation plans; discovery | T04 |
| mapping | F144–F149 | Semantic bindings, validation, impact; discovery, relationship, KPI | T05 |
| kpi | F053–F055, F143 | Metric definitions, sector library; calculation contracts | T05 |
| calculation | F050–F051, F056–F070 | Typed expressions, aggregation, time intelligence; core | T05 |
| query | F124 | Logical plan, dialect compilation, bounded execution; connection, security | T06 |
| visualization | F049, F071–F089, F096, F104 | Visual specs, formatting; core | T07 |
| dashboard | F090–F095, F103, F105–F109, F150 | Report layout, setup workflow; public use cases | T08 |
| filter | F097–F102 | Filter scope, propagation; relationship | T07 |
| refresh | F119–F120, F127–F128 | Refresh orchestration, schema drift; query, discovery, cache | T09 |
| performance | F121, F126 | Budgets, plan evaluation; query telemetry | T06 |
| cache | F125 | Bounded scoped result cache; storage | T06 |
| security | F110–F118 | Vault, encryption, policy, export authorization | T03 |
| storage | F129–F134, F137 | Versioned project persistence, templates | T09 |
| export | F135–F136 | PDF/CSV, authorized result snapshots | T09 |
| diagnostics | F122–F123 | Redacted telemetry, error diagnostics | T10 |
| localization | Supports F108 | Localization, RTL, formatting | T10 |
| update | Supports distribution | Signed releases and migration safety | T10 |

T01 owns contracts, composition standards, dependency checks and integration architecture. T02 also owns source connector implementation; T10 owns platform adapters and distribution. Supporting responsibilities are not extra IDs. The listed engine dependencies are conceptual port relationships, not a frozen package import graph. DAX and M (F070/F035) require explicit compatibility scope and conformance evidence; any deviation must be visible and approved, not a silent omission. PBIDS (F137) likewise needs a precise compatibility decision.

## 4. Contracts and dependency boundaries

Core immutable versioned types: SourceId, DatabaseId, TableId, ColumnId, QualifiedName, CapabilitySet, PermissionReport, SchemaSnapshot, RelationshipGraph, TransformPlan, MetricDefinition, MetricBinding, QueryPlan, QueryResult, FilterContext, VisualSpec, DashboardDocument, ExecutionBudget, AppError. Stable IDs separate from display names. Asynchronous operations support cancellation, deadline and typed failures.

Proposed ports: Connector.open/close/capabilities/catalog/permissions/execute; CredentialVault.get/put/delete; ProjectStore.load/save/migrate; MetricCompiler.compile; QueryExecutor.execute; ResultCache.get/put/invalidate; Exporter.export; PlatformServices.capabilities. Define concrete signatures and contract tests before implementation. Typed query AST rather than raw UI SQL. Application orchestrates discovery → permission evaluation → model/mapping → calculation → query → visual. Connector owns dialect and transport. Permission audit may use catalog metadata but must not invoke discovery orchestration recursively. Query engine does not call KPI engine. Cross-engine collaboration through DTOs or injected ports, not private implementation imports. Cache keys include source, user/security scope, model revision, query and filters.

## 5. Sources and platform strategy

Full product source scope: SQL Server, PostgreSQL, MySQL, MariaDB, Oracle, SQLite, Excel, CSV, JSON, Web/API and connectivity specified in baseline. Native SQL Server candidate Microsoft.Data.SqlClient behind adapter; PostgreSQL Npgsql, MySQL/MariaDB MySqlConnector and Oracle ODP.NET are candidate gateway/native-host providers, not universal Flutter dependencies. Evaluate pure Dart or bundled native adapters per platform. Do not force .NET onto all platforms. SQLite native candidate and browser persistence through platform adapter; file picker/stream abstraction. Gateway is optional separately deployed infrastructure, never mandatory for Windows. Verify licenses, TLS/auth, supported source versions, target architectures, packaging and cancellation per source/platform before choosing libraries. Report unsupported capabilities accurately. Cross-source joins use bounded local analytics or supported pushdown, not assumed cross-server SQL.

## 6. Storage and security

Logical schema: projects, source_profiles, database_selections, schema_snapshots, permission_snapshots, models, relationships, transforms, metric_definitions, metric_bindings, dashboards, pages, visuals, filters, refresh_policies, revisions, cache_metadata. Native SQLite and browser IndexedDB (or equivalent) candidates behind ProjectStore. Transactional saves, migrations, backups, schema versioning.

Secrets only in OS secure storage or gateway vault; never in exports/logs/browser database credentials. TLS validation by default; any trusted-certificate exception explicitly confirmed with warning. Least privilege; audit effective permissions with metadata and safe read probes, never write probes. Unknown permissions remain unknown; excess privileges flagged. Read-only query compiler allowlist, parameterized values, validated dialect-quoted identifiers, deny DDL/DML/procedures and unsafe functions. Require read-only source account as defense in depth; enforce RLS/export policy at execution. Public repository must contain no secrets or real customer data.

## 7. UX and calculation correctness

Six-stage setup: connection → available databases and permission report → database selection → KPI selection → mapping and validation → dashboard layout.

Screens: project home, connection manager, permissions, database picker, KPI catalog/editor, schema/relationship explorer, mapping editor, result validation, dashboard designer/viewer, refresh/diagnostics/settings. Preserve progress, revisit stages, invalidate dependent bindings on changes. Show actual/required/unknown permission states. Metrics define grain, units, aggregation, date semantics, required inputs, dimensions, null/zero policy. Detect join fanout, ambiguous relationships, missing fields, incompatible types and mixed currencies. Verify results against known reference totals before publishing. Never represent synthetic data as live. Keyboard, RTL, accessibility and responsive layouts.

## 8. Performance and reliability (proposed budgets)

Validate on representative hardware: 16.7 ms UI frame target at 60 Hz, default preview 100 rows, default query timeout 30 seconds, default max 2 concurrent source queries per profile, configurable byte/row limits, cancellation, bounded cache, refresh backoff/no overlaps. Push filters/aggregations to source when supported; do not silently download whole tables. Measure p50/p95 latency, memory, rows/bytes, source load. Explicit timeout/partial/stale-result labels. No blanket guarantee of remote DB latency.

## 9. Verification and acceptance

Ledger per F001–F150: ID, owner, contract, implementation, test ID, supported platforms, evidence, status. Every function needs observable positive/negative acceptance criteria and integration evidence; source presence is not acceptance. Contract tests for all adapters; pure Dart calculation tests; golden datasets for joins/metrics; wizard/dashboard widget tests; security denial tests; platform smoke and clean-machine packaging tests. Permission tests use read-only fixtures; no production load testing. Record exact SDK, commit and regression evidence before release. Test execution cadence requires owner approval. No tests have been executed in this preparation stage.

## 10. Proposed delivery gates and parallel work

**Supersession note (2026-12-17):** [Engineering Governance V1.0](ENGINEERING_GOVERNANCE.md) is authoritative for execution. G1–G6 below are conceptual technical dependency groups only, not approved execution stages. Replace them with exactly ten development stages (no test execution; static analysis allowed), then a separate full regression, targeted repair, final regression and practical validation phase. No runtime acceptance in Part A.

- G0: freeze functional ledger, source/platform matrix, verified libraries, API signatures, dependency DAG, storage schema, UX wireframes, acceptance and engineering plan; T01 coordinates all teams.
- G1: contracts, skeleton, fixture adapters and CI checks. Independent work starts after applicable contract freeze.
- G2: connectors, permissions, discovery, model, transformation.
- G3: KPI, mapping, calculation, query, cache.
- G4: visual, filters, designer, storage, refresh, export.
- G5: integrated security, diagnostics, localization, performance, packaging, Windows acceptance.
- G6: remaining platform adapter validation and release readiness against the same contracts.

All source and feature scope remains tracked. Gates are sequencing, not silent deferral. Each engineer receives exact file ownership, functional IDs, dependencies, input/output contracts, acceptance tests, deliverables. Architect resolves contract changes and reviews integration. No code assignment before G0 approval.

## 11. Remaining G0 work

Exact per-function acceptance criteria; concrete Dart API signatures; verified driver/platform matrix and versions/licenses; physical schema and migrations; detailed wireframes; benchmark hardware/datasets; gateway deployment/security model; dependency DAG; governance and executable work packages. Proposed budgets, ownership and gateway need validation. No guarantee of identical direct DB connectivity across platforms. The new repository exists; this checkpoint contains documentation, not implementation.
