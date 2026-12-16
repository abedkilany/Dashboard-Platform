# G0 — Preparation and execution gate

Checkpoint: 2026-12-16. Status: OPEN / design package prepared; see [G0 readiness review](g0/README.md) for exact remaining gates. No implementation assignment, source coding, build, test execution or migration from the old application is authorized.

## Six preparation workstreams

| ID | Workstream | Current status | Required deliverable before implementation |
|---|---|---|---|
| P01 | Architecture | Detailed design prepared | Review engine boundaries, all 150 assignments, import dependency DAG, cross-platform boundaries, versioned storage design |
| P02 | Technical specifications | Design prepared; dependency/license verification pending | Concrete typed Dart contracts, error/cancellation semantics, source-by-platform capability matrix, evidence-based library/SDK/license selection, gateway feasibility, physical storage schema and migrations |
| P03 | UI/UX | Specification prepared; owner review pending | Six-stage wizard and every supporting screen; navigation, states, responsive layouts, keyboard/accessibility/RTL; owner approval on UX |
| P04 | Quality and testing | 150/150 acceptance specifications prepared; not run | Per-function acceptance criteria, test IDs and evidence matrix; security and calculation correctness; representative datasets, measurable performance budgets and platform packaging validation |
| P05 | Engineering governance | Workflow approved, templates prepared; enforcement pending | Final package ownership, naming/analyzer rules, dependency guards, integration policy, review and branch policy, test execution policy and decision log |
| P06 | Execution plan | Ten-stage allocation and conditional four-manager schedule prepared; exact assignment paths and preflight pending | Work breakdown by engine and F-ID, dependency order, contracts, acceptance criteria, deliverables, handoff and integration gates; assignments to ten proposed teams |

## Working rules

[Engineering Governance V1.0](ENGINEERING_GOVERNANCE.md) is owner-approved and governs all future development and validation. The exact ten development-stage contents, enforcement controls and acceptance criteria remain open.

Product owner approves product functionality, user experience, costs and material scope or delivery tradeoffs. Lead architect prepares technical decisions, interfaces and dependency rules. Managers coordinate work packages. Engineers implement only their assigned files and public contracts. No cross-team private imports or unreviewed shared contract changes. Architecture is cross-platform from inception; Windows is the first release, not the only target. No old code migration. No source database writes. No real credentials or customer data in this public repository.

## G0 completion checklist

- [ ] Review and freeze full F001–F150 traceability ledger (no omissions or renumbering).
- [ ] Finalize package dependency DAG, API signatures, DTOs, errors, cancellation and contracts.
- [ ] Verify source/platform compatibility, security, licensing and deployment constraints.
- [ ] Finalize storage schema, migrations, credential boundaries and gateway design.
- [ ] Review screen specifications and user flows.
- [ ] Define per-function acceptance and measurable reliability/performance targets.
- [ ] Adopt engineering governance and exact ownership rules.
- [ ] Prepare parallel execution assignments and integration order.
- [ ] Resolve material decisions with owner; obtain explicit authorization to begin implementation.

## Next action

Review the [G0 readiness package](g0/README.md), three owner decisions are recorded in [owner decisions](g0/07_OWNER_DECISIONS.md); resolve remaining technical and operational prerequisites; obtain explicit D01 authorization. No engineer should be assigned coding tasks until applicable G0 conditions are approved. Record every material decision in the new repository and keep owner summaries concise without reducing functional scope.

## Reference documents

- [Functional baseline](FUNCTIONAL_BASELINE.md): 150 owner-approved requirements and six-stage workflow.
- [Master architecture](MASTER_ARCHITECTURE.md): proposed technical architecture; not final.
- [Engineering governance](ENGINEERING_GOVERNANCE.md): approved execution rules.
- [Development plan D01–D10](DEVELOPMENT_PLAN.md): proposed allocation of all 150 requirements; detailed contracts and acceptance pending.
- [Parallel execution V2.0](PARALLEL_EXECUTION.md): proposed five-wave schedule, ownership and maintainability standards; enforceable paths and tooling pending.
- [G0 readiness and specifications](g0/README.md): six prepared technical specifications, acceptance matrix, templates and explicit remaining gates.
