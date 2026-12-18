# D04/S01 W1 basic operator schema draft

**Status:** W1 draft for W3 consumption and architect review. This is a
versioned internal argument grammar proposal; it does not change the D01 public
contract or claim provider pushdown. D01 currently exposes only
`Map<String, TypedValue>` scalar arguments, with no list/record `TypedValue`.
The numbered flat keys below are a proposal for representing collections inside
that map; their validation and persistence representation are not architect
frozen. Do not claim plans using these proposed arguments are persistable until
the architect freezes the encoding. Runtime, tests and analyzer are NOT RUN.

## Envelope and scalar types

An ordered `TransformStep` uses `schemaVersion: 1`, a stable step ID, the exact
operator ID below, and `args: Map<String, TypedValue>`. Inputs are one bounded
`QueryBatch`; each operator returns a new bounded batch (or a quality report).
`QueryBatch.partial` is preserved. No operation mutates input or accesses a
provider, filesystem, network, or raw SQL.

`TypedValue` encodings accepted by W1 are `TextValue`, `BooleanValue`,
`IntegerValue`, `DecimalValue` (canonical base-10 text), `DateTimeValue`, and
`NullValue`. `BinaryValue` is not accepted as an operator argument. Identifiers,
operator IDs, enum values and logical type names are case-sensitive UTF-8 text.
Column logical types accepted by the implementation are exactly `text`/`string`,
`boolean`/`bool`, `integer`/`int`, `decimal`, and `datetime`/`date`/`timestamp`;
all listed spellings are lowercase and case-sensitive. Conversion targets use
the canonical spellings `text`, `boolean`, `integer`, `decimal`, `datetime`.
Compound collections use numbered keys with a required non-negative `count`
(`column.count` then `column.0`, `column.1`, ...); missing, duplicate,
out-of-range or extra numbered entries are validation errors. Unknown argument
keys, missing arguments, unknown schema versions and unknown operators fail
closed. No JSON-in-a-string, delimiter-joined IDs, implicit coercion, or
unbounded argument collection.

## Operators and exact keys

| ID | Required argument keys | Optional argument keys | Output behavior |
| --- | --- | --- | --- |
| `select_columns` | `column.count: IntegerValue`; `column.N: TextValue` stable column IDs | — | Preserve requested order; IDs must be unique and present; zero columns rejected. |
| `rename_columns` | `rename.count: IntegerValue`; `rename.N.column_id: TextValue`; `rename.N.name: TextValue` | — | Keep IDs/types/nullability; reject duplicate input IDs, blank names, or duplicate exact aliases within the output scope. |
| `filter_rows` | `predicate.column_id: TextValue`; `predicate.operator: TextValue` | `predicate.value: TypedValue` except null tests | Retain matching rows. Operators: `eq`, `neq`, `lt`, `lte`, `gt`, `gte`, `contains`, `starts_with`, `ends_with`, `is_null`, `is_not_null`. |
| `sort_rows` | `key.count: IntegerValue`; `key.N.column_id: TextValue`; `key.N.direction: TextValue` (`asc`/`desc`); `key.N.null_order: TextValue` (`first`/`last`) | — | Stable lexicographic sort with ordinal text comparison; original row order breaks ties. Duplicate/missing key IDs rejected. |
| `handle_nulls` | `column.count: IntegerValue`; `column.N: TextValue`; `mode: TextValue` (`replace`/`remove_rows`) | `replacement: TypedValue` required only for `replace` | Only `NullValue` is null. Empty text, integer zero, decimal zero and false remain values. Replacement must be compatible with every selected column. |
| `convert_types` | `column.count: IntegerValue`; `column.N.id: TextValue`; `column.N.target: TextValue` | `column.N.precision: IntegerValue`; `column.N.scale: IntegerValue` (`decimal` only, supplied together or both omitted) | Supported target types: `text`, `boolean`, `integer`, `decimal`, `datetime`; datetime text uses strict ISO-8601. Any invalid value returns a typed conversion failure with row index/column ID/code; no partial output and no zero/default coercion. |
| `distinct_rows` | `key.count: IntegerValue`; `key.N.column_id: TextValue` | `keep: TextValue` (`first` only in v1) | Keep the first input row for each key tuple in input order; nulls compare equal to nulls; empty and zero are not null. No implicit full-row distinct. |
| `data_quality` | `column.count: IntegerValue`; `column.N: TextValue` | `max_distinct_values: IntegerValue` (bounded by execution budget) | Return per-column row/null/distinct/invalid counts and indexed reason codes. `QueryBatch.partial` marks all metrics `sampled`, never a full-scan claim. |

`N` indexes are contiguous from zero. `column.count` / `key.count` / `rename.count`
must be positive and cannot exceed the argument safety cap of 256 entries.
`max_distinct_values` is positive and no greater than
`ExecutionBudget.maxRows`; quality issue examples are separately capped at 512.

## Comparison, null, conversion, and deterministic behavior

- Filter argument values must match the column logical type. `NullValue` is
  accepted only by `is_null` / `is_not_null`; when a row contains `NullValue`,
  an ordinary comparison evaluates to unknown and does not retain that row.
  Boolean order is unsupported. Text operations and
  equality use exact ordinal code-point comparison; there is no locale fold in
  v1. `contains`/prefix/suffix apply only to text.
- Numeric integer and decimal comparisons use exact integer / decimal arithmetic
  (no binary floating point). A decimal is `[+-]?(0|[1-9][0-9]*)(\\.[0-9]+)?`
  with no exponent, leading integer zeroes, or separators. Decimal
  canonicalization removes an optional leading plus sign and trailing
  fractional zeroes; negative zero becomes zero. Scale/precision overflow is a
  typed error; no rounding in v1.
- Integer values and text-to-integer conversions are restricted to the exact
  portable signed range `[-9007199254740991, 9007199254740991]`; larger values
  use `decimal` to avoid platform-dependent integer precision.
- Datetimes compare as UTC instants. Text-to-datetime requires strict ISO-8601
  with explicit offset (or `Z`); local/ambiguous times are rejected. Integer
  parsing accepts a signed base-10 integer with no whitespace or separators.
  Boolean text accepts only lowercase `true` and `false`.
- A null replacement is invalid because it cannot change a null. Replacement
  must exactly match logical type; it does not parse/coerce. `remove_rows`
  drops a row if any selected cell is null.
- Deduplication key tuples use tagged equality and preserve the earliest row.
  Distinct count is exact only up to its configured cap; on exceeding the cap,
  return a `distinct_limit_exceeded` diagnostic rather than an estimate.
- Rename alias comparison in v1 is exact, case-sensitive Unicode string
  comparison. No locale-dependent case folding or normalization is applied.

## Bounds, cancellation and diagnostics

Every operator requires an `OperationContext` with a positive row/byte budget,
checks cancellation and deadline before work and at least every 64 rows, and
rejects an input whose rows or UTF-8 encoded payload exceed the budget. Output
row count cannot exceed input count. Sorting copies at most the bounded input;
distinct/quality set state is bounded by rows and `max_distinct_values`.
Diagnostics expose stable error codes, row indexes and stable column IDs only;
they never include raw cell values, credentials, or SQL literals.

Initial error codes: `invalid_batch`, `budget_required`, `budget_exceeded`,
`cancelled`, `deadline_exceeded`, `unknown_operator`,
`unsupported_schema_version`, `unknown_argument`, `missing_argument`,
`invalid_argument`, `unknown_column`, `duplicate_column`, `type_mismatch`,
`unsupported_comparison`, `conversion_invalid_value`,
`conversion_precision_overflow`, `distinct_limit_exceeded`.

## W1 to W3 handoff

W3 may reference these proposed IDs/keys in its M grammar draft but must mark
the map encoding provisional and must not claim persisted round-trip until the
architect freezes it. W1's implementation remains internal under `src/basic/**`; the
engine public barrel, shared operator protocol, pipeline binding, D03 AST
mapping and pushdown are reserved for architect review/serial integration.
This schema draft is not yet architect-frozen.
