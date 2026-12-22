# D04/S01 W2 advanced operator schema draft

Status: implementation draft, not architect-frozen. This is scoped to the
seven W2-owned transformations. It does not define or alter D03's relational
AST or wire format. Operator IDs are case-sensitive and versioned as
`d04.advanced.<name>@1`.

## Common rules

- Each invocation receives an already authorized, bounded `QueryBatch`, a
  request `OperationContext`, and an immutable operator spec. It may not open
  providers, query sources, perform file/network I/O, or accept raw SQL.
- `schemaVersion` and `operatorVersion` are positive integers; version 1
  readers reject unknown versions, unknown fields, missing fields, invalid
  IDs, and incompatible types. Column references are stable `ColumnId`s from
  the supplied input schema, never positional indexes or display names.
- Arguments are typed. `null` is an explicit `NullValue`, distinct from empty
  text, integer zero, and decimal zero. Decimal values use canonical base-10
  strings; no conversion through binary floating point. Integer/decimal
  overflow or invalid decimal syntax is a typed error, never coercion to zero.
- Text comparison defaults to ordinal, case-sensitive Unicode scalar
  comparison. Case-insensitive matching must be explicitly requested and uses
  locale-independent Unicode lowercase mapping; no machine-locale collation is inferred. Dates compare
  by UTC instant. Mixed scalar types fail validation unless that operator
  explicitly permits numeric integer/decimal promotion.
- Output row count is bounded by `min(input/context maxRows, operator
  maxOutputRows)`; output bytes by `OperationContext.budget.maxBytes`. If no
  budget exists, operators still reject output beyond the fixed safety caps
  documented in implementation. Cancellation/deadline are checked during row,
  group, key, pivot and fanout loops. A cancelled, expired, or over-budget
  operation returns no partial success. A bounded input's `partial` flag is
  preserved, and source continuation tokens are never attached to transformed
  outputs.
- Diagnostics use stable codes and safe messages, with source column IDs and
  row ordinal only. Never include values, credentials, SQL text, or source
  literals in diagnostics.

## Operator argument schemas

All schemas below have exact top-level fields. Unknown fields are rejected.

| ID | Required fields | Optional fields and defaults | Rules |
| --- | --- | --- | --- |
| `d04.advanced.split_column@1` | `sourceColumnId: ColumnId`, `delimiter: Text`, `outputs: non-empty list<{id: ColumnId, name: Text, logicalType: Text, nullable: boolean=true}>` | `missingPart: null` (enum `null|empty|error`), `trimWhitespace: false`, `removeSource: false` | Delimiter cannot be empty; outputs are ordered and unique by ID/name; split is literal, not regex; extra parts are rejected unless an explicit `remainderOutputIndex` names one output. Missing part is applied per output. |
| `d04.advanced.combine_columns@1` | `sourceColumnIds: non-empty ordered list<ColumnId>`, `output: {id,name,logicalType}`, `delimiter: Text` | `nullPolicy: propagate` (enum `propagate|empty|skip`), `removeSources: false` | Inputs must exist and be text-compatible. `propagate` produces null if any input is null; `empty` renders null as empty; `skip` omits null values and inserts delimiters only between emitted values. |
| `d04.advanced.replace_value@1` | `columnId: ColumnId`, `match: TypedValue`, `replacement: TypedValue` | `textComparison: ordinal` (enum `ordinal|caseInsensitive`) | Replacement type must equal input logical type (integer/decimal promotion is not implicit); null matches null only; non-matches are preserved byte-for-byte/value-for-value. |
| `d04.advanced.group@1` | `keyColumnIds: ordered list<ColumnId>`, `aggregates: non-empty list<{outputId,outputName,sourceColumnId?,operation}>` | `maxGroups` from context budget; `nullGroup: one` | Operations: `countRows`, `countValues`, `sum`, `min`, `max`. Keys preserve typed null distinctly; groups sort deterministically by typed key. `sum` accepts integer/decimal only, ignores null, returns null when all values are null; counts are integer; min/max reject mixed incomparable types. Output IDs/names must be unique. |
| `d04.advanced.nested_join@1` | `leftInputRef: source-or-earlier-step ID`, `rightInputRef: source-or-earlier-step ID`, `leftKeyIds`, `rightKeyIds` equal-length non-empty ordered lists<ColumnId>, `kind: inner|left|full`, `maxOutputRows: positive integer` | `nullsEqual: false`, `maxFanoutPerLeftRow: 1000`, `rightNamePrefix: "right."` | The two refs resolve at runtime to authorized bounded `QueryBatch` values; batches are never serialized into the plan. Null keys do not match by default. Match uses exact typed values and ordinal text comparison; integer/decimal keys compare numerically. Fanout and total rows are bounded before emitting. Duplicate right names are prefixed deterministically; stable IDs are derived from the right input scope plus source column ID. |
| `d04.advanced.append@1` | `inputRefs: ordered non-empty list<source-or-earlier-step ID>` | `columnMapping: absent` | Refs resolve at runtime to authorized bounded `QueryBatch` values and are never serialized. Schemas must have identical ordered IDs, names and logical types. Otherwise an explicit one-to-one mapping is required; missing values must be explicitly typed null. Output row cap applies across all inputs. |
| `d04.advanced.pivot@1` | `keyColumnIds`, `pivotColumnId`, `valueColumnId`, `maxPivotColumns: positive integer` | `aggregate: absent` | Distinct typed pivot values have deterministic type-tagged sort order. Duplicate key/pivot cells fail unless one of `sum|min|max|countValues` is declared. No implicit first/last wins. Output schema and rows are bounded before allocation. |
| `d04.advanced.unpivot@1` | `keyColumnIds: ordered list<ColumnId>`, `valueColumnIds: non-empty ordered list<ColumnId>`, `attributeOutput: {id,name,logicalType}`, `valueOutput: {id,name,logicalType}` | `includeNulls: true` | Key/value IDs are disjoint and exist; output IDs/names are unique. Produces one row per selected value column per input row, bounded by `maxRows`; attribute value is the original column name and value preserves its typed null/type. |

For lists of column IDs, `append.inputRefs`, `nested_join`'s two refs, optional
column mappings, and `pivot.aggregate`, the current D01 `TransformStep.args:
Map<String, TypedValue>` cannot carry nested records or lists, while
`TransformStep.inputRef` can hold only one prior-step reference. The runtime
operator APIs consume already-resolved bounded batches, never serialized
batches. Before M binding or persistence claims, architect must approve an
exact versioned structured-payload seam or another lossless extension to the
existing plan contract; this worker does not modify core contracts or invent a
wire serialization.

## Diagnostics

Stable codes: `D04_ARGUMENT_INVALID`, `D04_COLUMN_MISSING`,
`D04_TYPE_MISMATCH`, `D04_DUPLICATE_OUTPUT`, `D04_SPLIT_PART_MISSING`,
`D04_SPLIT_EXTRA_PART`, `D04_JOIN_FANOUT_LIMIT`, `D04_JOIN_ROW_LIMIT`,
`D04_PIVOT_DUPLICATE_CELL`, `D04_PIVOT_COLUMN_LIMIT`,
`D04_SCHEMA_MISMATCH`, `D04_DECIMAL_INVALID`, `D04_BUDGET_EXCEEDED`,
`D04_CANCELLED`, `D04_DEADLINE_EXCEEDED`, and `D04_OPERATOR_UNSUPPORTED`.
Messages are user-safe and do not contain raw cell contents.

## Acceptance/test inventory

Authored source tests cover split with missing/extra parts, combine null policy,
replacement exactness and null, group sum/count/null/empty input, join types and
fanout cap, append compatible/incompatible schemas, pivot duplicate cells and
limits, unpivot nulls/order, cancellation and malformed specs. Test sources are
NOT RUN; no runtime or production binding is claimed.
