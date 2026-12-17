# G0 owner decisions — 2026-12-17

The product owner explicitly approved the following three decisions. These decisions do not authorize starting D01 or running tests.

| ID | Approved decision | Binding implication |
|---|---|---|
| ADR-001 | M and DAX compatibility sufficient for all 150 functional requirements, not complete Power BI language/library parity | Implement real supported syntax and semantics, explicit unsupported errors, conformance cases for required functions; no silent feature removal. |
| ADR-002 | Standalone Windows; secure gateway for Web/mobile database connectivity | Bundle required Windows runtime/provider; no mandatory gateway or separate driver installation for Windows. Preserve cross-platform contracts. No mandatory expenditure now; gateway deployment/cost subject to later owner approval. |
| ADR-003 | Protect main against direct changes and unapproved merges | Require reviewed PR integration; prevent force push and deletion; central architect review, no worker bypass. Configuration and evidence still required. |

Scope clarification: this approval specifically covers the three decisions presented to the owner. Custom visual ABI, PBIDS scope, UI details and performance/security defaults remain as proposed specifications, not individually approved changes to functional requirements. Escalate material tradeoffs, not ordinary engineering details.

Operational status: branch protection approval is not proof of activation. Connected GitHub tools do not expose branch protection/ruleset mutation or verification. Exact SDK/package versions, provider license/redistribution, cloud model/workspace readiness, and explicit D01 authorization remain to be resolved. No code, builds, tests or manager launch.

## ADR-004 — Branch Cleanup Gate
Owner approved 2026-12-17; [decision record](https://github.com/abedkilany/Dashboard-Platform/issues/1#issuecomment-7822477036). Stage closure requires verified merged source, evidence preservation and cleanup of all verified integrated temporary stage branches; unresolved branches block administrative closure. Main protection and no-test Part A rules remain binding. [Protocol](09_BRANCH_CLEANUP.md).
