# D04 M language and pipeline contract — draft 0.1

Status: worker proposal for architect review. This is not a frozen shared API. It deliberately does not define D03's relational AST or wire format. Source implementations in this worker lane must reject forms outside this declared subset with a source location and must not evaluate arbitrary code.

## Supported query grammar

The initial conformance language is a single `let … in …` query. `let` bindings are ordered, names are unique within the query, and the final expression must resolve to a supported transformation value. Supported expression forms are:

```ebnf
query          = "let", binding, { ",", binding }, "in", expression ;
binding        = identifier, "=", expression ;
expression     = literal
               | identifier
               | list
               | record
               | table_call
               | parenthesized ;
table_call     = "Table", ".", allowed_function, "(", [ arguments ], ")" ;
arguments      = expression, { ",", expression } ;
list           = "{", [ expression, { ",", expression } ], "}" ;
record         = "[", [ field, { ",", field } ], "]" ;
field          = identifier, "=", expression ;
parenthesized  = "(", expression, ")" ;
literal        = null | true | false | number | text | #date | #datetime ;
```

The tokenizer must preserve byte-independent Unicode code-point offsets plus 1-based line and column. Text uses doubled quote escaping (`"a""b"`). Numbers are parsed as decimal lexemes, not binary floating-point. Identifiers are case-sensitive. Comments, arbitrary member access, lambdas other than a separately reviewed `each` predicate form, user function declarations, recursion, `#shared`, environment access, IO, network, dynamic evaluation and unknown `Table.*` names are unsupported and fail closed. `each` support, if landed, is limited to the predicate grammar in the operator schema; it is never general executable code.

## Draft operator mapping

Each supported `Table.*` call becomes one ordered `TransformStep` using the existing D01 contract (`id`, stable operator identifier, typed argument map, optional prior-step reference). Let bindings that alias an earlier table reference do not create steps. The final table binding defines the query result. Unknown operators or version tags are validation errors. No step may serialize executable source text, secret values, provider credentials, filesystem paths or raw SQL.

The basic and advanced workers own their argument schemas. W1/W2 drafts are summarized below; neither is architect-frozen. W1's numbered scalar keys can fit the existing D01 argument map. W2's compound records/lists cannot be represented losslessly by it without an architect-approved seam.

| M function | F-ID | Owning operator lane | Status |
| --- | --- | --- | --- |
| `Table.SelectColumns` | F018 | W1 basic | `select_columns`; `column.count`, `column.N` |
| `Table.RenameColumns` | F019 | W1 basic | `rename_columns`; `rename.count`, `rename.N.column_id`, `rename.N.name` |
| `Table.SelectRows` | F020 | W1 basic | `filter_rows`; `predicate.column_id`, `predicate.operator`, optional `predicate.value` |
| `Table.Sort` | F021 | W1 basic | `sort_rows`; `key.count`, `key.N.column_id`, `key.N.direction`, `key.N.null_order`, optional `text_collation` |
| `Table.ReplaceValue` with null-removal/replacement intent | F022 | W1 basic | `handle_nulls`; `column.count`, `column.N`, `mode`, optional `replacement` |
| `Table.TransformColumnTypes` | F023 | W1 basic | `convert_types`; `column.count`, `column.N.id`, `column.N.target`, optional precision/scale/date format |
| `Table.Distinct` | F024 | W1 basic | `distinct_rows`; `key.count`, `key.N.column_id`, optional `keep` |
| data quality/profile function | F033 | W1 basic | `data_quality` is available only as the separately reviewed operator contract; no approved M `Table.*` name is defined |
| `Table.SplitColumn` | F026 | W2 advanced | `d04.advanced.split_column@1`; structured schema still needs approved payload seam |
| `Table.CombineColumns` | F027 | W2 advanced | `d04.advanced.combine_columns@1`; structured schema still needs approved payload seam |
| `Table.ReplaceValue` for ordinary typed value replacement | F028 | W2 advanced | `d04.advanced.replace_value@1`; typed match/replacement need approved payload seam |
| `Table.Group` | F029 | W2 advanced | `d04.advanced.group@1`; structured schema still needs approved payload seam |
| `Table.NestedJoin` | F030 | W2 advanced | `d04.advanced.nested_join@1`; structured schema still needs approved payload seam |
| `Table.Combine` | F031 | W2 advanced | `d04.advanced.append@1`; batches/mappings need approved payload seam |
| `Table.Pivot` / `Table.Unpivot` | F032 | W2 advanced | `d04.advanced.pivot@1` / `d04.advanced.unpivot@1`; structured schema still needs approved payload seam |

F022 and F028 are intentionally separate semantics: F022 addresses only
`NullValue` replacement or removal and must preserve empty text, numeric zero,
and false; F028 replaces a caller-specified typed value under a declared
comparison mode and may match `NullValue` only when the match argument is
explicitly null. The same M function spelling can map to either operation only
after its M replacement sentinel/arguments are unambiguously inspected; do not
infer the target from function name alone.

F025/F033 mapping gap: G0.2's approved M inventory lists transformation
functions and general error handling, but it does not name a concrete
quality/profile function. F035's acceptance corpus covers F018–F034, including
F025 and F033. Do not invent `Table.Profile` or any other function name. Until
the architect decides the exact syntax, F025/F033 stay callable only through
their separately reviewed operator contract, and the M corpus for these IDs is
blocked. This proposal requests that decision explicitly.

Function overloads and optional arguments are not implied by names. After architect review, the accepted grammar must enumerate positional arity, list/record shapes, enum spellings, required type descriptors and defaults for each operator. No arbitrary argument map passes through silently.

## TransformPlan and persistence boundary

The parser/compiler proposal returns the existing immutable `TransformPlan(schemaVersion: 1, revision: n)` and `TransformStep` contract when a lossless argument seam has been approved. W1's scalar map can represent the numbered-key form, but W2's explicit records/lists cannot be flattened into `Map<String, TypedValue>` without an architect-approved contract revision. A source range and diagnostics are held in a parser result wrapper, not inserted into an operator's semantic arguments. M source column names also require a schema-aware binding step to obtain stable `ColumnId`s; `TransformationPort.parseM(text, context)` has no schema parameter, so parsing must retain symbolic names until schema validation or the port must be revised. Validation resolves every input reference to the declared source or an earlier step, rejects forward/cyclic/duplicate IDs and unknown operator versions, and leaves the original plan unchanged on failure.

Pipeline edits are commands with `expectedRevision`; successful updates create a new immutable ordered revision, and undo/redo selects prior revisions without mutating them. A durable `PipelineRepository` adapter is an integration reservation because D04's project-storage extension and shared internal operator protocol require an architect-owned exact path/API slot. W3 can author the pipeline domain/port and deterministic isolated test adapter; production save/reopen remains blocked until that serial integration is approved. No in-memory adapter may be described as production persistence.

## D03 compile mapping proposal (not frozen)

The pipeline compiler should lower only operators that D03's frozen typed relational AST explicitly represents. Candidate direct mappings are projection for `SelectColumns`/`RenameColumns`, filter for `SelectRows`, order-by for `Sort`, projection/type-conversion nodes for `TransformColumnTypes`, distinct, grouping/aggregation, join, union/append, and pivot/unpivot nodes if and only if D03 publishes those exact versioned nodes and semantics. Unsupported/unavailable nodes return a typed `unsupportedPushdown` diagnostic containing the transform step ID and source range; they are never emitted as arbitrary SQL. Local evaluation consumes only the authorized bounded `QueryBatch` and operation budget. No remote/provider behavior or pushdown success is claimed in this draft.

## Error and side-effect rules

Diagnostics use stable codes `syntax.unexpectedToken`, `syntax.expectedToken`, `syntax.duplicateBinding`, `syntax.unterminatedText`, `name.unknownBinding`, `operator.unsupported`, `operator.arity`, `operator.argumentType`, `plan.unknownOperatorVersion`, `plan.invalidReference`, `plan.revisionConflict`, and `compile.unsupportedAstNode`. Every parse error contains start/end offset, line and column, and safe message. The parser and validator are pure: failure returns diagnostics and no plan write/evaluation. Limits must cap source bytes, tokens, nesting, bindings, steps and literal bytes from the supplied operation budget; exceeding any limit fails before returning a plan.

## Acceptance and pending contracts

- F034 source tests: ordered insert/update/remove, optimistic revision conflict, reopen through repository contract, invalid/unknown version, stable step IDs, earlier-step reference, rollback on failed validation.
- F035 source tests: let/in success and round trip, each supported literal and operator corpus, source-location diagnostics, duplicate/forward/unknown references, unsupported syntax/function, malformed text, budget limits, no side effects, cancellation and stale generation rejection at the caller boundary.
- Authored tests remain **NOT RUN**. This document's syntax, type mappings, predicate grammar, exact argument schemas and durable repository interface require W1/W2 exchange and architect review before shared binding.
