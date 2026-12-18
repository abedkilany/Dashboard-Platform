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

`BasicErrorDiscoveryReport` is an explicit page result, not a rewritten table.
It retains each error row's original values and attaches safe per-cell
`BasicRowIssue` entries in an ephemeral side channel. It reports total unique
error rows, reason counts, bounded row/issue examples, and `sampled` when the
input is partial **or** has a continuation cursor. It never embeds a diagnostic
in a scalar, silently drops a row, or substitutes null/zero for an error.
Upstream typed conversion/parser errors pass as `inputErrorIssues`; codes must
be safe lowercase identifiers, row/column references must belong to the page,
and an explicit upstream marker takes precedence over inferred type mismatch
for the same cell. The markers are not persisted or serialized in `QueryBatch`.

`BasicQualityReport` provides per-column row/null/distinct/error counts and
per-reason error distribution for the supplied page. Error examples are
bounded, with `issuesTruncated` explicit. Distinct overflow fails with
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
  conversion/parser error markers; returns original error rows with safe reason
  and count metadata, subject to explicit page/sample limits.
- F033: reports null, distinct, per-column error and reason distributions;
  partial pages and continuation cursors are explicitly labeled sampled.

Tests are authored and **NOT RUN** under Part A. This contract does not claim
production registration, runtime acceptance, or complete W02 stage acceptance.
