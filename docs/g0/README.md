# G0 readiness review — 2026-12-17

Status: **design package prepared; G0 NOT CLOSED; no implementation authorization.** Greenfield project, 150 functions, 21 engines, ten stages, up to four cloud managers. All source databases read-only. Windows first, cross-platform architecture.

| Area | Design deliverable | Status |
|---|---|---|
| P01 | [Contracts and dependency boundaries](01_CONTRACTS_AND_DEPENDENCIES.md) | Specified; confirm signature freeze and actual D01 graph |
| P02 | [Technology/platform design](02_TECHNOLOGY_AND_PLATFORM.md) | Documentation-reviewed; exact dependency lock, redistribution and runtime compatibility not verified |
| P02 | [Storage/security/performance](03_STORAGE_SECURITY_AND_PERFORMANCE.md) | Physical schema, migration, threat controls and measurable budgets specified |
| P03 | [UX specification](04_UI_UX_SPECIFICATION.md) | Screen and flow design prepared; owner UX approval and later runtime trial |
| P04 | [Acceptance matrix](05_ACCEPTANCE_MATRIX.md) | 150/150 IDs matched to functional baseline and stage/lane plan; all test suites specified, NOT RUN |
| P05 | [GitHub execution controls](06_GITHUB_AND_EXECUTION_CONTROLS.md) | Rules and templates written; protection/guard enforcement pending |
| P06 | [Development plan](../DEVELOPMENT_PLAN.md) / [parallel execution](../PARALLEL_EXECUTION.md) | Ten-stage allocation and conditional five-wave plan prepared; actual paths and readiness checked before assignment |

Repository templates: [manager mission](../../.github/ISSUE_TEMPLATE/manager-mission.md), [stage report](../../.github/ISSUE_TEMPLATE/stage-report.md), [practical defect](../../.github/ISSUE_TEMPLATE/practical-defect.md), [agent rules](../../AGENTS.md). No tests, builds, source code, old-code migration or agents started.

## Owner decisions and remaining specification details
1. **Approved:** M/DAX support for the required functional scope, not full parity. Other proposed compatibility details: M and DAX subsets covering approved functions rather than full Microsoft language/library parity; declarative custom visuals instead of Power BI binary plugin ABI; documented supported PBIDS export. All F-IDs retained; no silent scope reduction. If full parity is required, redesign and re-estimate before coding.
2. **Approved:** gateway for Web/mobile server databases; Windows remains standalone using bundled provider host. No service purchase authorized; deployment/cost and reachable gateway must be decided before affected platform release. Flutter/Dart remains core.
3. **Approved:** main protection and reviewed merges; actual settings pending.
4. UI workflow/screens and performance/security defaults remain proposed initial specifications, not measured claims. See [owner decisions](07_OWNER_DECISIONS.md).

## Operational gates and evidence
- Owner/authorized admin configures main protection and records settings; available GitHub connector cannot mutate/verify rulesets. Do not claim enabled.
- Verify cloud model availability, isolated workspaces and session/worker caps; no substitution without approval.
- Resolve exact SDK/dependency versions, provider redistribution/Oracle compatibility, and manifest/lockfile in a controlled preflight or D01 under explicit authorization. No runtime or test execution in Part A. If unresolved, affected implementation is blocked and reported.
- Before parallel W02: D01 approved, actual package/import DAG, public contracts, fixture adapters, ownership manifest, static guard and PR enforcement ready. Exact worker paths and baseline SHA filled per mission. No independent stage starts if dependency cannot be isolated.
- Before Part B: ten stages accepted by architect and inventory complete; owner authorizes execution. No runtime verification claimed now.
- Final authorization: three owner decisions recorded; resolve remaining material details and G0 entry conditions, then architect issues exact D01 mission. Do not dispatch based on design completion alone.

Validation performed: acceptance table read back from main; 150 unique F-IDs, 150 corresponding AC IDs, labels identical to original baseline, stage/worker allocations matched; no missing or duplicate IDs. This was documentation reconciliation only, not software test execution.
