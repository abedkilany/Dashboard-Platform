# D04/S02 W2 handoff

Status: **PARTIAL worker delivery; tests NOT RUN; no stage acceptance claimed.**

## Scope and implementation

| Acceptance | Implementation | Authored cases |
|---|---|---|
| AC-F026 split delimiter and missing part | `advanced_split_operator.dart`; `advanced_operator_specs.dart` | `basic_advanced_transformations_test.dart`: configured missing-part behavior and excess parts |
| AC-F027 combine with null policy | `advanced_basic_operators.dart`; `advanced_operator_specs.dart` | `basic_advanced_transformations_test.dart`: propagate, empty, skip |
| AC-F028 declared replacement matching | `advanced_basic_operators.dart`; `advanced_operator_specs.dart` | `basic_advanced_transformations_test.dart`: explicit null match and preserved nonmatch |
| AC-F029 typed group aggregation and null key | `advanced_group_join_operators.dart`; `advanced_aggregators.dart`; `advanced_operator_specs.dart` | `basic_advanced_transformations_test.dart`: deterministic null group, exact decimal sum, countValues |
| AC-F030 bounded join by keys/type | `advanced_nested_join_operator.dart`; `advanced_operator_specs.dart` | `group_join_advanced_transformations_test.dart`: preserved full-join S01 behavior, ambiguous fanout failure, cumulative output-byte limit, partial propagation |
| AC-F031 append with schema and completeness | `advanced_append_operator.dart`; `advanced_operator_specs.dart` | `group_join_advanced_transformations_test.dart`: schema drift, at least two ordered inputs, cumulative byte budget |
| AC-F032 pivot/unpivot typed results | `advanced_pivot_operators.dart`; `advanced_unpivot_operator.dart`; `advanced_aggregators.dart`; `advanced_operator_specs.dart` | `pivot_advanced_transformations_test.dart`: duplicate-cell rule and typed-null/fanout coverage |

Common limits/checks are in `advanced_budget_support.dart`, `advanced_batch_validation_support.dart`, and `advanced_operator_support.dart`: conservative no-copy byte estimates, pre-append row/cell/byte checks, bounded join-index/group/pivot working state, typed budget failures, and no conversion of partial inputs to complete outputs. The old full-join low-level operator remains for S01 compatibility; the S02 structured protocol consumer must reject `kind: full` because the approved D03 V2 AST allows only inner/left joins. W3 received the concrete operator IDs, ordered `inputRefs` use, strict structured argument schemas, public spec classes and function signatures. `AppendSpec` stays runtime-only and no `QueryBatch` is persisted.

## B05 error-envelope adapter

`advanced_error_page_support.dart` and `advanced_structured_operator_adapter.dart` implement a structural record adapter matching W3's injection signature without importing W3's stage-local DTO. It validates the exact allowed safe-code set, row/column coordinates, unique coordinates, masked `NullValue` placeholders, 4,096 issue cap, and existing row/byte bounds. The `handle(TransformStep, List<AdvancedErrorPage>, OperationContext)` dispatcher strictly decodes the eight W2 structured operators.

- Append remaps each issue by cumulative row offset, applies a common nullable mask schema across inputs, preserves partial state, and fails typed if total issues exceed the cap.
- Inner/left join rejects issues in join keys, maps retained left issues to every fanout output row, maps right issues through the deterministic `join:right:<columnId>` output ID, and fails typed if output issue expansion exceeds 4,096 or mapping memory exceeds budget. Full join is rejected by the S02 adapter while the legacy low-level operation remains unchanged.
- Split/combine/replace fail typed if an issue affects a selected source/target, while retaining safe same-row issues in unaffected columns. Group/pivot/unpivot fail typed whenever issue remapping would cross row-changing semantics.
- Every successful result remasks issue cells and returns its issue list in the record envelope. No error-bearing page is handed to the evaluator as a bare batch.
- Authored envelope cases are in `advanced_error_page_adapter_test.dart`: append row offsets and partial propagation, join fanout/right-column remap, issue-bearing key denial, actual null vs masked error, duplicate/overflow rejection. Tests remain NOT RUN.

## Static evidence

- Toolchain: official Flutter 3.50.3 / Dart 3.14.3 at `/workspace/work/sdk/extracted/flutter/bin`.
- `flutter pub get --enforce-lockfile` at workspace root succeeded; existing `pubspec.lock` SHA-256 remained `f3e118e432b042a4385386c489d3ff24c623e0438bfa877f30c44aa42650a66d`.
- `dart format engines/transformation_engine/lib/src/advanced engines/transformation_engine/test/advanced`: formatted 17 files; final check 0 changes.
- `flutter analyze --no-pub --fatal-infos engines/transformation_engine/lib/src/advanced engines/transformation_engine/test/advanced`: no issues found.
- `git diff --check`: passed.
- Authored tests **NOT RUN**. No build, app, database or Actions execution.

## Remaining scope and blockers

This lane reuses the S01 pure operators and expands their budgets/tests. It does not establish app registration, a live authorized provider/query binding, or a trusted runtime acceptance. The W3 transform dispatcher still needs to parse the exact S02 structured V2 records/input refs and must preserve `EngineFailed` and `QueryBatch.partial`. Existing case suites provide source coverage but have not been executed. Architect review remains required for the D04 stage.
