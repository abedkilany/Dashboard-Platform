# Engineering Governance V1.0 — owner-approved

Approved 2026-12-17. Applies to the greenfield Dashboard-Platform project. This policy governs future execution; G0 remains open and no implementation has been authorized. The ten development stage contents are to be defined separately. GitHub is the sole authoritative project record.

## 1. Roles and staffing

Owner-approved amendment (2026-12-17): up to four concurrent cloud managers, one per independent active stage, each with at most three workers. The [V2.0 parallel plan](PARALLEL_EXECUTION.md) defines proposed waves and ownership rules pending G0 readiness. The existing 180-minute cap, no-test rule and architect review apply separately to every manager/stage. The serial stage gate is replaced by accepted dependency and wave gates: independent stages may overlap; no dependent stage advances without its required acceptance. Each manager integrates only their stage branch; final main merges are centrally serialized.

- Product Owner: approves product functionality, cost, UX, material scope decisions and start authorization.
- Lead Architect (ChatGPT): prepares work packages and contracts; independently reviews each stage; repairs small deficiencies directly when the necessary editing capability is available; returns substantial deficiencies to a manager and the responsible worker role; verifies corrections before accepting a stage.
- Exactly one manager per development stage/session. Manager and all workers use the owner-designated **Luna 6 High** model. Verify the model selection is actually available when launching each session; do not silently substitute.
- Manager may use one, two or three workers, never more than three. Assign only the number needed. Manager duties are limited to assigning/reassigning tasks, tracking delivery, reposting work packages and reports to GitHub, integrating/merging worker changes and reporting blockers. Manager must not author application or test code or take over a worker's repair.
- Workers author source and tests, within their assigned file boundaries; no unapproved edits to shared contracts or acceptance requirements.

## 2. Part A — Development (exactly ten stages)

D01–D10, each with an explicit scope, dependencies, entry baseline, output, assigned F-IDs, acceptance checklist and independent architecture review. Contents are not yet approved. All 150 functions remain in scope.

Write implementation and corresponding tests, but **do not execute tests** (unit, widget, integration, regression, manual application execution, or automatic CI test triggers) throughout Part A. Static analysis is expressly allowed: workers may analyze their scope and the integrated stage undergoes full static analysis (e.g. dart analyze / flutter analyze, without test execution). Record commands, revision and findings; static analysis is not runtime acceptance. Automated test workflows must not run on development pushes.

Before assignments, freeze relevant public contracts and define exact permitted files, inputs/outputs, dependencies, F-IDs, expected test IDs and acceptance criteria. Maintain one central F001–F150 traceability ledger linking implementation and tests; no silent deferrals, deletions or changes to acceptance. Record all approved exceptions.

### Session timebox and context

- Hard maximum 180 minutes of wall-clock work per manager session, including integration and report; never extend the same conversation beyond that limit.
- Reserve the final 15 minutes (minute 165–180) for safe integration, GitHub checkpoint and report, rather than new implementation.
- If unfinished, stop all current-session work at the deadline; report completed and pending scope, exact reason for missing the deadline, per-worker results, defects, commit SHA, branch/PR references, file ownership, static analysis evidence, and actionable continuation. Publish before the deadline; do not claim unfinished work is complete.
- Continue unfinished stages in a fresh manager conversation using the GitHub checkpoint, not the prior conversation. New stages always start with a fresh manager conversation and fresh workers. Major defects return to the original responsible worker's assignment/role via the manager; if that worker context cannot be resumed within the timebox, give its exact scope and evidence to a new worker. Never use continuity as a reason to exceed the cap.
- Manager publishes the integrated stage and report for independent architect review. Architect assesses scope coverage, contracts, code quality, test presence and static analysis. Minor fixes may be handled by the architect; major defects go back through manager to responsible worker. Re-review all corrections. No dependent stage until its required predecessor/wave is explicitly accepted; independent stages may overlap under the approved concurrency cap. Stage acceptance in Part A means source/static acceptance only, never runtime verification.

## 3. Part B — Testing and validation

Begin only after all ten development stages pass architect review and testing is authorized.

1. Freeze the expected test inventory and integrated commit; run the full regression once. Preserve actual command, environment, commit, complete logs and per-test results.
2. Reconcile expected versus executed tests; separate PASS, FAIL, SKIP, BLOCKED and NOT RUN. Missing, skipped or blocked required tests are unresolved, not successes.
3. Assign failing tests to workers. Repair underlying causes and run only the individually named failing test. Do not repeat already-passing tests during this repair phase. No deleting, bypassing or weakening tests/acceptance criteria to force success. Track every repair, evidence and dependency impact.
4. Once all required tests are individually resolved, run the full regression again on the final integrated revision. Require 100% of required tests executed and passed, zero unresolved failures/skips/missing tests. If any fail, repeat targeted repair and then the full regression.
5. Only after full regression success, build and install the Windows application and conduct practical use. Record each defect in GitHub with reproduction steps, expected/actual behavior, severity, evidence, build/commit and owner. Practical validation is distinct from automated test acceptance.
6. Repair practical-use defects in controlled work packages, add regression tests as appropriate, run targeted verification, then run the full regression again before final release. Recheck affected runtime flows. No unresolved required defects may be silently deferred.

## 4. GitHub record and review controls

Each assignment: stage/session ID, start and hard deadline, exact baseline SHA, manager/worker role, allowed paths, contracts and dependency prerequisites, required F-IDs and tests, forbidden actions, expected deliverables and exit criteria. Each handoff: final SHA and integration state, worker outputs, traceability updates, analyzer output, tests written (not executed in Part A), gaps, blocker and restart instructions. No secrets or real customer data in this public repository.

Keep documentation, stage acceptance and actual test evidence separate. No claim of PASS without execution evidence. Branch protection/review enforcement and concrete automated guards remain to be designed/configured in G0. Owner's approval of this workflow does not approve stage contents, start coding, launch agents or authorize tests now. Actual agent/model/timebox enforcement depends on the execution environment; manual supervision is required if not enforceable automatically.

## Binding closure amendment (ADR-004)
Every stage requires the Branch Cleanup Gate in docs/g0/09_BRANCH_CLEANUP.md after acceptance and verified protected merge. The architect owns final cleanup authorization and verifies evidence preservation and unchanged main. Incomplete cleanup blocks administrative closure and dependent stage admission.
