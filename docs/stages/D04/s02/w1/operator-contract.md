# D04/S02 W1 basic operator contract

This document records W1's exact `TransformStep.structuredArgs` fields for
W02-C0.3.0. The dispatcher calls
`BasicOperatorDescriptor.forId(operatorId)?.validateArguments(args)` before
mapping the immutable arguments to the pure operators below. Unknown fields,
missing required fields, wrong scalar tags and unsupported predicates fail
closed. Stable `ColumnId` values are used throughout; names are presentation
data only.

| Operator ID | Exact fields | Implementation entry point |
| --- | --- | --- |
| `selectColumns` | `columnIds`: ordered nonempty list of text IDs | `BasicProjection.selectColumns` |
| `renameColumns` | `renames`: nonempty record from column ID to text name | `BasicProjection.renameColumns` |
| `filterRows` | `predicate`: recursive predicate record | `BasicStructuredPredicate.parse`, then `BasicFilterSort.filterRowsByPredicate` |
| `sortRows` | `keys`: ordered nonempty list of records `{columnId: Text, ascending: Boolean, nullsFirst: Boolean}` | `BasicFilterSort.sortRows` |
| `replaceNulls` | `columnIds`: text list; `replacement`: one nonbinary nonnull scalar | `BasicNullConversion.replaceNulls` |
| `removeRowsWithNulls` | `columnIds`: text list | `BasicNullConversion.removeRowsWithNulls` |
| `convertTypes` | `conversions`: ordered list of records `{columnId: Text, targetType: Text, precision?: Integer, scale?: Integer}`; decimal precision/scale appear together | `BasicTypeConversion.convert` |
| `distinctRows` | `keyColumnIds`: ordered text list | `BasicDistinctQuality.distinctRows` |
| `selectRowsWithErrors` | optional `columnIds`: text list; omitted means every input column | `BasicDistinctQuality.discoverRowsWithErrors` |
| `profile` | required `columnIds`: text list; optional integer `maxDistinctValues`, `maxIssueRecords` | `BasicDistinctQuality.analyzeQuality` |

Predicate records use exact keys: leaves are `{op: Text, columnId: Text,
value?: Scalar}`; null leaves `isNull` and `isNotNull` omit `value`, while
`eq`, `ne`, `lt`, `lte`, `gt`, `gte`, `contains`, `startsWith`, and `endsWith`
require a nonnull scalar. Boolean groups use `{op: 'and'|'or', args: [predicate,
...]}` with at least one child, and negation uses `{op: 'not', arg: predicate}`.
`NullValue` comparisons must use an explicit null predicate. Binary values and
unknown operators are rejected. Tree depth and node count are bounded.

## B05 error-side-channel binding

`BasicErrorPage` is a structural Dart record matching W3's B05 shape:
`({QueryBatch batch, List<({int rowIndex, String columnId, String code})>
issues})`. W1 defines the matching aliases in `basic_error_side_channel.dart`
and never imports W3's private protocol file. Each issue identifies one cell on
the current page. Its value in `batch` is a masked `NullValue` placeholder,
which is not an ordinary null and must never be interpreted without its
mandatory issue. The closed safe codes are `conversion.invalid`,
`conversion.overflow`, `operator.domain`, and `operator.error`; raw values and
provider exception text are never codes.

`BasicErrorSideChannel.fromBasicIssues` maps W1-local issues to the closed code
set and masks the corresponding cells. `BasicErrorSideChannel.validate` checks
page bounds, existing columns, unique cell coordinates, safe codes and masked
values. It rejects more than 4,096 issues; it never truncates. Legacy issue
mapping: `conversion_invalid_value` and `type_mismatch` map to
`conversion.invalid`; `conversion_precision_overflow` maps to
`conversion.overflow`; `non_nullable_null` maps to `operator.domain`; other
sanitized W1 failures map to `operator.error`.

`BasicErrorSideChannel.normalize` scans unmarked typed cells before
error-aware operator dispatch, turns declared-type mismatches and nonnullable
nulls into safe issues, and masks them before a result can be returned.
Existing marked cells are not reclassified as ordinary nulls or duplicate type
errors.

The structured dispatcher should use `BasicErrorAwareOperators` for issue
pages. It supplies projection/rename/filter/sort/null/conversion/distinct,
F025 selection, and F033 profile entry points. Projection retains only issues
in selected columns; row filters and sorts reindex retained issues and fail
closed when they must evaluate an error-bearing predicate/key. Null operations
fail closed on affected error cells. Conversion keeps successful typed values
and emits masked placeholders plus one issue for each failed cell. A result
with issues must remain an error page; it must not be returned as successful
raw `QueryBatch` data.

`BasicDistinctQuality.discoverRowsWithErrors` supports an optional restricted
column list for deciding which rows to select; selected rows retain issues in
all their columns. It returns masked row values and full per-cell issues. More
than the configured issue or row cap returns a typed failure, never truncation.
Upstream typed conversion/parser errors pass as `inputErrorIssues`; safe code,
row/column references and unique coordinates are validated, and an upstream
marker takes precedence over inferred type mismatch on the same cell. Markers
are ephemeral and never persisted or serialized in `QueryBatch`.

`BasicQualityReport` provides per-column row/null/distinct/error counts and
per-reason error distribution for the supplied page. Error examples are
bounded, with `issuesTruncated` explicit; a masked placeholder is excluded from
null counts and counted only as its error. Distinct overflow fails with
`distinct_limit_exceeded`; no partial distinct count is presented as complete.
Numeric profile statistics beyond the approved null/distinct/error inventory
are not claimed here.

## AC mapping

- F018/F019: stable-ID projection and rename; existing regression sources cover
  ordering, missing IDs, alias collisions and input immutability.
- F020: scalar and compound typed filters; explicit null operators; zero,
  empty text and null stay distinct. Existing and new regression sources cover
  null/compound behavior and malformed trees.
- F021: deterministic multi-key sort includes explicit null ordering.
- F022: replacement/removal applies only to explicit null values.
- F023: exact typed conversion and decimal precision/scale; existing tests
  cover invalid values and precision overflow without zero coercion.
- F024: stable-key distinct retains the first complete row.
- F025: discovers typed mismatches, nonnullable-null violations and supplied
  conversion/parser error markers; restricted selection retains all error
  cells in the selected rows, masked with mandatory safe issues and counts.
- F033: reports null, distinct, per-column error and reason distributions;
  partial pages and continuation cursors are explicitly labeled sampled.

Tests are authored and **NOT RUN** under Part A. This contract does not claim
production registration, runtime acceptance, or complete W02 stage acceptance.
