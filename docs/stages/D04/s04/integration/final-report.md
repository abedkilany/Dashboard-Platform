# D04/W02/S04 Integration Report

**Disposition: PARTIAL source delivery for Architect review. No F-ID is accepted. All authored tests are NOT RUN.** The work continues from the approved S04 baseline and preserves S01–S03 implementation; it does not repeat that work.

## Session and baseline

- Repository: `abedkilany/Dashboard-Platform`.
- Approved base: `architect/W02/s04/integration` at exact SHA `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6` (Architect Draft PR #26).
- D04 branch: `d04/W02/s04/integration`; Draft PR #27 targets the approved Architect branch.
- Report: `docs/stages/D04/s04/integration/final-report.md`. The final integration SHA is recorded in PR #27 and Issue #1.
- Worker branch tips: W1 `82eb22210924f69e64fc11fdd8eef78772e99874`; W2 `946986d8942e2c2e5c045dd05095049abca53444`; W3 `db678e78b6c9b289d5609b542a94734f1c566f8f`. Each is preserved in the integration history.
- Session start: `2026-12-19 12:04:10 UTC`; stop-new-implementation boundary: `14:49:10 UTC`; hard deadline: `15:04:10 UTC`.
- Three workers used separate worktrees and non-overlapping grants. Worker overrides were `gpt-6-luna` / high. The manager model selection cannot be independently introspected by this API.

## Ownership and path evidence

- Fresh ownership manifest: `/workspace/scratch/D04-W02-S04-ownership.json`; SHA-256 `b820bc9b1793ee30a0ef5761dbd07dcfb732ccbaa9125258d4a3751501c2c568`.
- The manifest and its current grants were anchored before W2's catalog edits in Issue #1 comment `7867331779`, superseding earlier corrections `7866767332` and `7866791438`.
- The user's reserved Transformation paths were honored: `engines/transformation_engine/lib/**`, `engines/transformation_engine/test/**`, `apps/dashboard/lib/features/transformation/**`, `apps/dashboard/test/features/transformation/**`, and `docs/stages/D04/s04/**`. The manifest reserves shared contracts, Query Engine, Bootstrap, public engine barrel, package manifest, ownership files, and the integration report from worker edits.
- The trusted ownership guard passed from the pinned baseline at the final worker tips: W1 `OWNERSHIP OK`, 7 changed paths; W2 `OWNERSHIP OK`, 15 changed paths; W3 `OWNERSHIP OK`, 38 changed paths.
- The integrated diff contains only D04 Transformation implementation/tests and assigned D04 reports. No shared contract, Query Engine production, Bootstrap, dependency, or shared manifest was changed. D03 lineage is exercised from tests only.
- S01–S03 source behavior and cases were retained. S04 boundary tests were moved into focused companion files; the W1/W2 reports record the byte-for-byte baseline comparisons for their original test suites.

## F-ID status

All statuses remain **PARTIAL** pending Architect review and authorized runtime evidence.

| F-ID | D04 delivery evidence | Remaining gap |
|---|---|---|
| F018 | Retained stable-ID column projection and missing-column handling; existing F018 cases remain in the S01–S03 baseline suite. | PARTIAL; authored tests NOT RUN. |
| F019 | Retained stable-ID rename and duplicate-alias validation; M nested-table expansion lowers selected/renamed output columns in declared order. | PARTIAL; authored tests NOT RUN. |
| F020 | Added boundary coverage for nested and ordinal predicates, malformed groups, NULL behavior, and M select-row source locations. | PARTIAL; authored tests NOT RUN. |
| F021 | Added explicit NULL placement tests for ascending and descending sorts. | PARTIAL; authored tests NOT RUN. |
| F022 | Retained configured NULL replacement/removal semantics and type validation. | PARTIAL; authored tests NOT RUN. |
| F023 | Retained supported boolean, number, text, and datetime conversions with fail-closed error reporting and no mutation on unsupported date/time-only targets. M `DateTime.Type` uses the supported `datetime` conversion. | PARTIAL; `date` and `time` conversion remain blocked by missing shared typed-value/canonical semantics (see below). |
| F024 | Added tests for distinct NULL keys, empty/zero values, exact caps, and rejection of error markers in keys and non-key columns. | PARTIAL; authored tests NOT RUN. |
| F025 | Added tests for invalid-cell discovery, nullability, issue examples, and error-discovery/report caps. | PARTIAL; authored tests NOT RUN. |
| F026 | Split scans only the declared output count plus one segment before overflow detection; remainder reconstruction uses the original text. Added remainder overflow and empty-delimiter cases. | PARTIAL; authored tests NOT RUN. |
| F027 | Retained combine null policies/type checks; added missing-input coverage. M literal split/combine helpers are bounded and reject unsupported shapes. | PARTIAL; authored tests NOT RUN. |
| F028 | Retained declared replacement semantics; added ordinal vs case-insensitive matching cases. M replacement lowers only literal `Replacer.ReplaceValue` for one target column. | PARTIAL; authored tests NOT RUN. |
| F029 | Retained bounded typed grouping; added configured group-cap coverage. Added M `List.Count([column])` lowering to null-inclusive `countListItems`, returning integer zero for an empty global group. | PARTIAL; authored tests NOT RUN; other `List.Count` forms remain unsupported. |
| F030 | Retained key/fanout/output limits and explicit NULL-key behavior; added full-join rejection coverage. M supports direct named-source inner/left `Table.NestedJoin` followed immediately by terminal `Table.ExpandTableColumn`, with type/key/schema/name checks. | PARTIAL; unsupported join kinds, transformed-source joins, nonterminal expansion, and other nested-value uses fail closed. |
| F031 | Retained schema validation, append order, warnings, cumulative bounds, and partial-state behavior. | PARTIAL; authored S02/S03 cases NOT RUN. |
| F032 | Retained pivot/unpivot validation and bounds. Optional typed ordered `pivotValues` preserves declared category order, checks uniqueness/type, and rejects undeclared categories; empty pivot and all-null unpivot cases were added. | PARTIAL; authored tests NOT RUN; M Pivot requires explicit values and Unpivot requires known homogeneous types. |
| F033 | D04 returns typed `QualityReportResult` through `QualityReportTransformationPort`; complete pages remain unsampled, while partial/continued input is marked sampled. M `Table.Profile` accepts an authorized `ErrorAwareResultPage`, evaluates reviewed preceding table calls through the injected resolver, preserves masked cells/issues/partial/continuation/warnings, and returns the typed report. Standard one/two/three-argument defaults, bounded ordered column selection, terminal shape, cancellation and call-cap cases are authored. | D04 typed side PARTIAL. D03 registration is Architect-owned and absent; the shared result type also lacks numeric min/max/average fields. D04 does not convert to `QueryBatch` or issue a result reference. |
| F034 | Added persisted-plan evaluation that reads the current plan immediately before execution and validates pipeline/project/schema/revision identity, with typed invalid, unavailable, stale, cancelled and deadline failures. M V2 save/reopen/replay compares encoded plan/revision and direct vs persisted success/failure outputs. | PARTIAL; authored tests NOT RUN; integrated runtime/composition and Architect review remain. |
| F035 | Added bounded M lowering for reviewed conversion/split/combine/replace/group/list-count/combine/pivot/unpivot forms and nested join plus immediate expansion. Unsupported forms are source-located. Safe folding admits only projection because the public fold implementation supports `selectColumns` only. | PARTIAL; full M parity and wider fold support are not established. M `Table.Profile` is available only through the separate typed result path; persisted-plan compiler/ordinary resolver remain `QueryBatch`-based. |

### F023 date and time limitation

The approved conversion behavior names date and time, but shared `TypedValue` has only `DateTimeValue`, which represents a complete UTC instant. It has no date-only or time-only tag or canonical encoding. Existing conversion accepts complete ISO-8601 instants, normalizes to UTC, and serializes the full timestamp. Treating midnight as a date or inventing an anchor date for a time would silently choose semantics not in the contract. Precision, overflow, offset, and timezone rules are also undefined. D04 therefore rejects `date` and `time` targets as unsupported instead of misrepresenting them. Closing this gap requires Architect-approved date-only/time-only types or equally unambiguous canonical rules; no shared contract was changed.

### F033 D03 registration requirement

Architect/D03 must provide a typed registration path that accepts an already-authorized `ErrorAwareResultPage`, invokes the D04 `QualityReportTransformationPort`, and registers/returns `QualityReportResult` with the authorized parent reference and stored transform plan/revision. The path must preserve current authority, lineage, ownership, invalidation, cancellation, and privacy checks. It must remain typed. D04 neither converts the report into `QueryBatch` nor creates or issues a result reference. No Query Engine code was changed.

### D03 derived-result page-chain boundary

D04-facing tests exercise the existing public derived-result evaluator for a complete ordered chain of 256 pages, issue offsets, cursor identity, final-page completeness, row-budget overflow, cancellation, and rejecting page 257 before page resolution. A separate quality-report case checks a complete 256-row page remains unsampled. These are authored tests only; Query Engine production code was not changed and the tests do not establish runtime acceptance.

## Authored test inventory

All listed tests/fixtures are authored and **NOT RUN**. New companion files isolate S04 cases; modified baseline files contain retained or reorganized S04 assertions.

- Advanced: `engines/transformation_engine/test/advanced/advanced_basic_boundary_cases_test.dart`, `advanced_group_boundary_cases_test.dart`, `advanced_pivot_declared_values_test.dart`, `advanced_pivot_empty_boundary_test.dart`, `advanced_structured_boundary_cases_test.dart`, `operator_protocol_pivot_test.dart`.
- Basic: `engines/transformation_engine/test/basic/distinct_key_boundary_test.dart`, `predicate_boundary_test.dart`, `quality_profile_boundary_test.dart`, `quality_report_result_test.dart`, `sort_null_order_boundary_test.dart`, `type_conversion_boundary_test.dart`.
- M language: `engines/transformation_engine/test/m_language/m_evaluator_failure_test.dart`, `m_evaluator_test.dart`, `m_evaluator_value_test.dart`, `m_group_list_count_test.dart`, `m_nested_join_compiler_test.dart`, `m_nested_join_rejection_test.dart`, `m_nested_join_test_support.dart`, `m_parser_test.dart`, `m_profile_evaluator_test.dart`, `m_profile_evaluator_test_support.dart`, `m_profile_sequence_evaluator_test.dart`, `m_transform_plan_compiler_conformance_test.dart`, `m_transform_plan_compiler_test.dart`.
- Pipeline: `engines/transformation_engine/test/pipeline/default_handler_registration_test.dart`, `m_plan_repository_replay_support.dart`, `m_plan_repository_replay_test.dart`, `quality_report_contract_test.dart`, `structured_pipeline_guardrails_test.dart`, `transform_plan_folding_adapter_test.dart`.
- Dashboard lineage: `apps/dashboard/test/features/transformation/d03_input_chain_boundary_test.dart`, `d03_input_chain_test_support.dart`.

## Verification limits and delivery

- Ownership guard passed for each worker's exact range using the manifest SHA above. Integrated `git diff --check` passed after merging all worker handoffs.
- No test, analyzer, formatter, build, restore, application, database/provider, or GitHub Actions command was run. Test sources remain **NOT RUN** as instructed.
- Draft PR #27 targets `architect/W02/s04/integration`. The final exact SHA, worker tips, manifest digest, per-F-ID status, tests written, and remaining blockers are recorded in the PR and Issue #1 delivery comment.
- No F-ID is accepted. Architect review and later authorized runtime/test evidence remain required. Main was not merged and W03 was not started.
