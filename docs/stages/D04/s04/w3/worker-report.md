# D04/W02/S04 W3 handoff

## Scope and ownership evidence

- Branch: `d04/W02/s04/w3`.
- Pinned parent and starting HEAD: `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6`.
- Ownership manifest: `/workspace/scratch/D04-W02-S04-ownership.json`.
- Anchored manifest SHA-256 verified before edits: `b820bc9b1793ee30a0ef5761dbd07dcfb732ccbaa9125258d4a3751501c2c568` (re-anchored; grants unchanged).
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
rejection, invalid ID rejection before repository access, project mismatch,
cancellation and deadline handling. F034 remains partial pending integrated
runtime/composition evidence and architect review.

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
lineage and 256-page cap. Query Engine sources were not changed. D04 added
`apps/dashboard/test/features/transformation/d03_input_chain_boundary_test.dart`
to exercise that existing evaluator from the D04 side: a complete ordered
256-page chain, final row issue offset, 257-page snapshot rejection, reordered
cursor identity, incomplete final page, row-budget overflow and cancellation
before D04 evaluation. `quality_report_contract_test.dart` separately checks a
complete 256-row error-aware page stays unsampled. These are authored boundary
cases only; they do not establish runtime acceptance.

## Authored tests and checks

- `engines/transformation_engine/test/pipeline/structured_pipeline_guardrails_test.dart`
- `engines/transformation_engine/test/pipeline/quality_report_contract_test.dart`
- `engines/transformation_engine/test/m_language/m_parser_test.dart`
- `apps/dashboard/test/features/transformation/d03_input_chain_boundary_test.dart`
- Tests were authored and **NOT RUN**, as instructed.
- `git diff --check` passed.
- No analyzer, formatter, build, app, database, restore, Actions or runtime
  checks were run.

## F035 conformance slice added in this branch

The M compiler now lowers the reviewed standard call forms for
`Table.TransformColumnTypes`, `Table.SplitColumn`, `Table.CombineColumns`,
`Table.ReplaceValue`, `Table.Group` with `Table.RowCount`, `List.Sum`,
`List.Min`, `List.Max`, and `List.Count([column])` within `Table.Group`, plus
`Table.Combine`, `Table.Pivot` with explicit `pivotValues`, and
`Table.Unpivot`. `List.Count` lowers to D04-local `countListItems`, preserving
M's null-inclusive item count. Existing lowering covers
`SelectColumns`, `RenameColumns`, `SelectRows`, `Sort`, `Distinct`, and
`SelectRowsWithErrors`. The parser/evaluator accept the required literal,
identifier, helper-call, and `each` forms within those contexts. New lowering
and value helpers live in `m_transform_plan_compiler_lowering.dart` and
`m_transform_plan_compiler_values.dart` to keep each implementation source
below the review size limit.

Mappings are deliberately narrower than all legal M overloads: split/combine
text helpers require literal delimiters and `QuoteStyle.None`; replacement
requires literal values, `Replacer.ReplaceValue`, and one target column; Group
requires schema-bound aggregate types and the supported aggregate bodies;
Unpivot requires known homogeneous value types; Pivot requires explicit pivot
values to preserve declared category order. Unsupported forms return a
source-located diagnostic. `Table.NestedJoin` remains unsupported because the
D04 handler protocol cannot represent M's nested-table output. `Table.Profile`
requires a typed `QualityReportResult` port, so it is rejected before a table
resolver can run; it is not coerced to `QueryBatch`. Other `List.Count` shapes
are rejected; the supported column form uses `countListItems`, which counts
group rows including null values and returns zero for an empty global group.
Date and time-only conversion types are rejected; `DateTime.Type` remains
mapped to the supported `datetime` coercion. No production folding delegate is claimed.

Added authored conformance/failure cases in
`m_transform_plan_compiler_conformance_test.dart` (including null-containing
`List.Count` evaluation), `m_evaluator_failure_test.dart`, and
`m_evaluator_value_test.dart`.
All test sources remain **NOT RUN**. The `dart` executable was unavailable, so
no formatter, analyzer, build, or test command was run in this environment.
