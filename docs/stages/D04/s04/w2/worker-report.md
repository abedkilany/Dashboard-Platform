# D04/W02/S04 W2 handoff

Status: **partial source delivery; authored tests NOT RUN; no stage acceptance or runtime claim.**

## Ownership and baseline

- Worker: W2; branch `d04/W02/s04/w2`; worktree pinned to `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6` before edits.
- Original external ownership manifest `/workspace/scratch/D04-W02-S04-ownership.json` SHA-256: `bf3a0aca466b61cc05fb5bf3af101644a4d010728067dc9384cf1ab72c8ea913`. It granted W2 `advanced/**`, `test/advanced/**`, and `docs/stages/D04/s04/w2/**`; the initial zero-change check passed before edits.
- Ownership was later re-anchored in Issue #1 comment `7867331779`. The corrected manifest SHA-256 is `b820bc9b1793ee30a0ef5761dbd07dcfb732ccbaa9125258d4a3751501c2c568`; it added sole W2 write ownership of `engines/transformation_engine/lib/src/operator_protocol.dart`. The `pivotValues` descriptor/catalog extension and the follow-up `countListItems` work were done after this re-anchor.
- The pinned parent, branch, and manifest digest were rechecked; the W2 ownership guard passed for the re-anchored scope. All changed paths stayed within W2's grants.

## F026–F032 status

S02/S03 already supplied the advanced implementations and baseline cases. This continuation addresses one concrete F026 memory gap: split previously materialized every delimiter-separated segment before rejecting excess parts or combining overflow into the configured remainder output. The split path now scans at most the declared output count plus one segment to detect overflow and reconstructs the remainder directly from the source string. Existing missing-part policies, trimming, null handling, extra-part error code, output validation, input warnings, and partial-state propagation remain in place. An authored case covers overflow into a configured remainder.

The final test-only pass compared the stage acceptance matrix and S01–S03 cases. It adds focused cases for F026 empty delimiter rejection, F027 missing selected input, F028 ordinal versus case-insensitive matching, F029 configured group cap, F030 structured full-join rejection, and F032 empty pivot output and all-null unpivot omission. Existing S03 cases already covered the remaining listed acceptance behaviors, including F030 key/fanout/row limits and F031 append ordering/schema/partial handling.

The later S04 cases have been moved out of the S01–S03 baseline suites into focused companion tests. Baseline files `basic_advanced_transformations_test.dart`, `group_join_advanced_transformations_test.dart`, `pivot_advanced_transformations_test.dart`, and `advanced_error_page_adapter_test.dart` are restored unchanged from the pinned parent. Each new companion test file is at most 250 lines.

## F035 pivot support handoff

For the W3 M `Table.Pivot` seam, `PivotSpec`, the structured pivot adapter, and the D04-local operator catalog now accept optional `pivotValues: List<TypedValue>`. In structured arguments this is the optional `pivotValues` list of scalar arguments. If omitted, the existing dynamic, sorted category behavior is unchanged. If supplied, declared values are type-checked against the pivot column, must be unique, retain caller order, count toward the pivot column and memory limits, produce sparse nullable columns, and reject rows with undeclared categories. The existing aggregate behavior applies to declared categories as well. W3 should map M `pivotValues` to this exact argument name and shape. Direct and adapter cases cover order, sparse output, null category handling, declaration validation, and omitted-argument compatibility; descriptor cases cover valid absent/present values and malformed list shapes. Tests are authored but NOT RUN. This is only advanced operator support, not M parser/compiler integration or stage acceptance.

For the W3 M `List.Count([column])` group-aggregate seam, D04 now accepts the internal aggregate operation `countListItems`. It requires a source column and counts every grouped row entry, including `NullValue`, producing integer zero for an empty global group. Existing `countRows` behavior remains unchanged and `countValues` continues excluding null entries. The QueryBatch contract stores scalar typed cells, so group entries are the column values across rows; no shared list-valued type was introduced. The authored group cases are NOT RUN.

| Feature | Source status | Test source status |
|---|---|---|
| F026 split | Bounded segment materialization; split argument/type checks and configured missing/remainder semantics retained | Existing S02/S03 cases plus remainder and empty-delimiter cases; NOT RUN |
| F027 combine | Existing null policies and text type checks retained | Existing S02/S03 cases plus missing-column case; NOT RUN |
| F028 replace | Existing declared type and replacement matching retained | Existing S02/S03 cases plus explicit comparison-mode case; NOT RUN |
| F029 grouping | Existing typed aggregates, deterministic ordering, empty global aggregate, and working/output budgets retained | Existing S02/S03 cases plus configured group cap; NOT RUN |
| F030 merge/join | Existing canonical numeric keys, explicit null matching, fanout/row/byte bounds, output ordering and partial propagation retained | Existing S02/S03 cases plus structured unsupported-full-join case; NOT RUN |
| F031 append | Existing exact schema, source ordering, warning ordering, cumulative limits and partial propagation retained | Existing S02/S03 cases; NOT RUN |
| F032 pivot/unpivot | Existing typed values, deterministic ordering, duplicate policy, null handling, and column/row/memory limits retained | Existing S02/S03 cases plus empty pivot and all-null omission; NOT RUN |

## Verification limits

- Ownership guard and `git diff --check` passed for the re-anchored changes; no tests, analyzer, formatter, build, application, database, restore, or Actions were run.
- Baseline S01–S03 test files are unchanged from the pinned parent. S04 companion inventory (**all NOT RUN**): `advanced_basic_boundary_cases_test.dart` (147 lines), `advanced_group_boundary_cases_test.dart` (159 lines), `advanced_structured_boundary_cases_test.dart` (141 lines), `advanced_pivot_declared_values_test.dart` (202 lines), `advanced_pivot_empty_boundary_test.dart` (86 lines), and `operator_protocol_pivot_test.dart` (68 lines).
- Remaining risk: changes are statically reviewed only. Existing S02/S03 advanced cases remain unexecuted, so no runtime acceptance is claimed. Architect review is still required.
