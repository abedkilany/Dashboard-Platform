# D04/W02/S04 W3 handoff

## Scope and ownership evidence

- Branch: `d04/W02/s04/w3`.
- Pinned parent and starting HEAD: `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6`.
- Ownership manifest: `/workspace/scratch/D04-W02-S04-ownership.json`.
- Anchored manifest SHA-256 verified before edits: `bf3a0aca466b61cc05fb5bf3af101644a4d010728067dc9384cf1ab72c8ea913`.
- Starting worktree was clean. All edits are within W3's pipeline implementation and test grants plus this report.

## F034 — PARTIAL

The existing project-metadata repository continues to provide V2 CAS save/load,
readback, project identity and plan-version validation. Added a current persisted
evaluation entry point in `StructuredTransformationEngine` that reloads by
pipeline ID immediately before execution, requires the exact project, schema
version and expected revision, and evaluates the repository plan. It returns
typed failures for invalid, unavailable, stale, cancelled and deadline-expired
requests. This does not issue a derived result reference; that remains D03-owned.

Authored cases cover current exact-identity evaluation and stale revision
rejection. F034 remains partial pending integrated runtime/composition evidence
and architect review.

## F035 — PARTIAL

The existing bounded M parser, compiler and evaluator remain the supported
subset, with source spans and explicit unsupported-expression diagnostics.
Folding now delegates only the reviewed relational operators `selectColumns`,
`renameColumns`, `filterRows`, `sortRows` and `distinctRows`; local-only or
unreviewed operators fail closed before reaching the delegate. A source test
asserts that `profile` does not invoke a fold delegate. No production fold
delegate is bound here, so unsupported-plan and unavailable-delegate paths stay
typed failures.

F035 remains partial: full M parity, production fold bindings, and integrated
acceptance are not established.

## D03 page-chain boundary

D03's existing derivation evaluator combines registered pages and owns the
ordered page/cursor identity, completeness, row offsets, cancellation, budget,
lineage and 256-page cap. Query Engine sources were not changed. D04 added a
consumer-side F033 case for a complete 256-row error-aware page, asserting the
last issue offset remains 255 and the report remains unsampled. This case does
not replace D03's multi-page authority checks; explicit 257-page rejection and
page-chain identity cases must be covered at the D03 boundary.

## Authored tests and checks

- `engines/transformation_engine/test/pipeline/structured_pipeline_guardrails_test.dart`
- `engines/transformation_engine/test/pipeline/quality_report_contract_test.dart`
- Tests were authored and **NOT RUN**, as instructed.
- `git diff --check` passed.
- No analyzer, formatter, build, app, database, restore, Actions or runtime
  checks were run.
