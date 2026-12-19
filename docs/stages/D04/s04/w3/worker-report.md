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
cancellation and deadline handling. `m_plan_repository_replay_test.dart` (with local test support) compiles
M to V2, saves and reopens through `ProjectTransformPipelineRepository`,
compares the exact encoded plan/revision, and compares direct versus persisted
replay for both a controlled failure and successful selected rows, warnings, and
schema. F034 remains partial pending integrated
runtime/composition evidence and architect review.

## F035 — PARTIAL

The existing bounded M parser, compiler and evaluator remain the supported
subset, with source spans and explicit unsupported-expression diagnostics.
S04 bootstrap already binds the public D03 `foldTransformPlan` delegate.
Inspection shows that public fold implementation currently lowers only
`selectColumns`, so D04 now prefilters to that operator alone. Rename, filter,
sort, distinct, profile, and other operators fail with
`transform.foldingUnsupported` before delegation; callers can use the separate
bounded local evaluator where its handler supports the plan. Tests assert the
delegate is not invoked for every operator previously admitted plus profile.
F035 remains partial: full M parity and integrated acceptance are not
established.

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

- `apps/dashboard/test/features/transformation/d03_input_chain_boundary_test.dart`
- `engines/transformation_engine/test/m_language/m_evaluator_failure_test.dart`
- `engines/transformation_engine/test/m_language/m_evaluator_test.dart`
- `engines/transformation_engine/test/m_language/m_evaluator_value_test.dart`
- `engines/transformation_engine/test/m_language/m_group_list_count_test.dart`
- `engines/transformation_engine/test/m_language/m_nested_join_compiler_test.dart`
- `engines/transformation_engine/test/m_language/m_nested_join_rejection_test.dart`
- `engines/transformation_engine/test/m_language/m_parser_test.dart`
- `engines/transformation_engine/test/m_language/m_profile_evaluator_test.dart`
- `engines/transformation_engine/test/m_language/m_profile_sequence_evaluator_test.dart`
- `engines/transformation_engine/test/m_language/m_transform_plan_compiler_conformance_test.dart`
- `engines/transformation_engine/test/m_language/m_transform_plan_compiler_test.dart`
- `engines/transformation_engine/test/pipeline/default_handler_registration_test.dart`
- `engines/transformation_engine/test/pipeline/m_plan_repository_replay_test.dart`
- `engines/transformation_engine/test/pipeline/quality_report_contract_test.dart`
- `engines/transformation_engine/test/pipeline/structured_pipeline_guardrails_test.dart`
- `engines/transformation_engine/test/pipeline/transform_plan_folding_adapter_test.dart`

Changed test support fixtures:

- `apps/dashboard/test/features/transformation/d03_input_chain_test_support.dart`
- `engines/transformation_engine/test/m_language/m_nested_join_test_support.dart`
- `engines/transformation_engine/test/m_language/m_profile_evaluator_test_support.dart`
- `engines/transformation_engine/test/pipeline/m_plan_repository_replay_support.dart`
- Tests were authored and **NOT RUN**, as instructed.
- `git diff --check` passed.
- No analyzer, formatter, build, app, database, restore, Actions or runtime
  checks were run.

## F035 conformance slice added in this branch

The M compiler now lowers the reviewed standard call forms for
`Table.TransformColumnTypes`, `Table.SplitColumn`, `Table.CombineColumns`,
`Table.ReplaceValue`, `Table.Group` with `Table.RowCount`, `List.Sum`,
`List.Min`, `List.Max`, and `List.Count([column])` within `Table.Group`, plus
`Table.Combine`, `Table.Pivot` with explicit `pivotValues`, `Table.Unpivot`, and
`Table.Profile` on its typed result path. `List.Count` lowers to D04-local `countListItems`, preserving
M's null-inclusive item count. Existing lowering covers
`SelectColumns`, `RenameColumns`, `SelectRows`, `Sort`, `Distinct`, and
`SelectRowsWithErrors`. The parser/evaluator accept the required literal,
identifier, helper-call, and `each` forms within those contexts. New lowering
and value helpers live in focused compiler parts. The `Table.NestedJoin` plus
immediate `Table.ExpandTableColumn` pattern is now supported for direct named
source inputs with explicit per-source ID/type schemas. It emits a bounded
`nestedJoin`, then projection and rename steps to preserve M expansion order
and output names. The expanded table must be the terminal result; all other
nested-value uses fail at the call site. Input defaults remain `Source`, and
V2 `declaredInputs` preserve the configured source-name order.

Mappings are deliberately narrower than all legal M overloads: split/combine
text helpers require literal delimiters and `QuoteStyle.None`; replacement
requires literal values, `Replacer.ReplaceValue`, and one target column; Group
requires schema-bound aggregate types and the supported aggregate bodies;
Unpivot requires known homogeneous value types; Pivot requires explicit pivot
values to preserve declared category order. Unsupported forms return a
source-located diagnostic. `Table.NestedJoin` is accepted only when immediately
expanded with literal existing columns and optional unique non-colliding names;
only inner and left outer joins are lowered. Standalone/unexpanded, reused,
escaped, transformed-source joins, unsupported comparers, missing/duplicate
keys, missing expansion columns, and trailing operations after expansion fail
closed. The source schema maps are supplied per named input; key types must be
known and equal or compatible integer/decimal. `nullsEqual` is enabled to match
M's null key equality. The direct M `Table.Profile` path accepts an authorized
`ErrorAwareResultPage` and calls `QualityReportTransformationPort`, returning
`QualityReportResult` without a `QueryBatch` conversion or result reference.
It evaluates preceding reviewed table calls through the injected resolver and
passes the exact resulting page, including masked cells, issue codes, partial
state, continuation, and warnings, into the quality port. Standard Profile
calls with one, two, or three arguments are supported: omitted or null
`optionalColumns` selects every current column in schema order, while a
nonempty literal list selects bounded columns in declared order. Only null or
empty `additionalAggregates` are accepted; malformed shapes and non-terminal
profiles fail with source spans. The shared result type has no numeric
min/max/average fields, so those wider R1 statistics remain unavailable. The
persisted-plan compiler and ordinary table resolver continue to reject Profile
because their result type is `QueryBatch`. Other `List.Count` shapes
are rejected; the supported column form uses `countListItems`, which counts
group rows including null values and returns zero for an empty global group.
Date and time-only conversion types, timezone and duration semantics are
rejected; `DateTime.Type` remains mapped to the supported `datetime` coercion.
The public folding binding supports projection only.

Focused source tests cover M join plan inputs/arguments/order/names, unsupported
join and expansion forms, List.Count null-inclusive evaluation, direct typed
Profile defaults, bounded selection, aggregate rejection, exact resolver page
and issue-scope preservation, resolver failure, folding rejection before
delegation, and F034 save/reopen/replay equivalence. D03 page-chain tests remain
authored.
Files between 251 and 400 lines retain cohesive responsibilities. The evaluator
runtime (394 lines) centralizes shared M execution/value behavior; the compiler
lowering switch (381 lines) keeps the reviewed canonical operator mappings
together, and its typed scalar/predicate helpers (280 lines) isolate value
conversion. The Profile evaluator (345 lines) owns sequence preflight,
error-aware page conversion, and the typed terminal port boundary. The
structured pipeline engine (394 lines) coordinates persisted-plan validation,
resolution, budgeting, cancellation, and handler execution as one lifecycle.
The guardrails test (392 lines) keeps the persisted pipeline resolver/evaluator
failure matrix beside their shared fixture setup. Join lowering and rejection
cases, Profile scenarios, and folding tests are split into focused sibling
files. All test sources remain **NOT RUN** as instructed; no build, analyzer,
or formatter was run.
