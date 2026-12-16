# Dashboard Platform

Greenfield cross-platform business intelligence application built with Flutter and Dart.

## Project checkpoint — 2026-12-16

**Status: G0 design package prepared; operational checks and owner approval pending; implementation not authorized.** This repository is the new project reference. Do not migrate old application code, dependencies, database schemas, tests, or architecture. Retain the approved functional requirements only.

Owner-approved direction:
- Generic BI platform, independent of any particular business or database schema.
- 150 stable functional requirements, using Microsoft Power BI Desktop as the sole functional reference plus 13 Dashboard-specific requirements.
- Windows first; Android, iOS, Web, Linux and macOS are architectural targets from day one, not future redesigns.
- Flutter/Dart modular monorepo; proposed 21 engines and 10 engineering workstreams.
- Multiple data sources; source databases are read-only. Windows client must not require separately installed runtime, driver or server infrastructure.
- Six-stage workflow: connect to server; discover databases and effective permissions; select databases; select KPIs; map and validate tables/columns/relationships; design dashboard.
- Full scope retained. Priorities are sequencing, not permission to remove functionality.

## Documentation
- [Functional baseline F001–F150](docs/FUNCTIONAL_BASELINE.md)
- [Master Architecture V1.0 (draft)](docs/MASTER_ARCHITECTURE.md)
- [Preparation and execution gate](docs/PREPARATION_GATE.md)
- [Engineering Governance V1.0 — owner-approved](docs/ENGINEERING_GOVERNANCE.md)
- [Development Plan D01–D10 — proposed](docs/DEVELOPMENT_PLAN.md)
- [Parallel Execution and Code Maintainability V2.0](docs/PARALLEL_EXECUTION.md)
- [G0 readiness review and technical specifications](docs/g0/README.md)
- [Approved G0 owner decisions](docs/g0/07_OWNER_DECISIONS.md)
- [Agent instructions](AGENTS.md)

Execution governance is approved: ten development stages without test execution (static analysis permitted), followed by a separate regression/validation phase. Up to four concurrent cloud managers, one per active stage, each with 1–3 workers per session, Luna 6 High, hard 180-minute cap including reporting. No source code, builds, tests or implementation assignments are authorized by this checkpoint. The product owner decides functionality, cost and user experience; the lead architect prepares technical choices and escalates material tradeoffs. Engineering managers and engineers execute only approved work packages.

Repository is public: never commit passwords, real business data, private connection details or secrets.
