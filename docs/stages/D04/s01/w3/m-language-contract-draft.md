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
literal        = null | true | false | number | text | date | datetime ;
date           = "#date", "(", integer, ",", integer, ",", integer, ")" ;
datetime       = "#datetime", "(", integer, ",", integer, ",", integer,
                 ",", integer, ",", integer, ",", integer, ")" ;
```

The tokenizer preserves zero-based Unicode code-point offsets plus 1-based line and column and enforces source/token/text byte caps before parsing. Text uses doubled quote escaping (`"a""b"`). Numbers are parsed as decimal lexemes, not binary floating-point; exponent notation and leading integer zeroes are rejected. Identifiers are case-sensitive ASCII `[A-Za-z_][A-Za-z0-9_]*`; escaped identifiers are unsupported. Date/time components must be integers and valid calendar values; the parser does not infer a timezone. Comments, arbitrary member access, lambdas other than a single-column comparison in a reviewed `each` predicate, user function declarations, recursion, `#shared`, environment access, IO, network, dynamic evaluation and unknown `Table.*` names are unsupported and fail closed. `each` is never general executable code.

## Draft operator mapping

Each supported `Table.*` call becomes one ordered `TransformStep` using the existing D01 contract (`id`, stable operator identifier, typed argument map, optional prior-step reference). Let bindings that alias an earlier table reference do not create steps. The final table binding defines the query result. Unknown operators or version tags are validation errors. No step may serialize executable source text, secret values, provider credentials, filesystem paths or raw SQL.

The basic and advanced workers own their argument schemas. This draft reflects W1 revision `a2220ee3fbe17dc749e49aeabac1858cdf3d50f7` and W2 revision `4e6920a841ee1218e01302eebbfd9668f108eed8`; both remain proposals, not architect-frozen contracts. W1's numbered scalar keys can fit the existing D01 argument map but are not approved for persistence. W2's compound records/lists cannot be represented losslessly by it, and its append/join references exceed the single `inputRef`, so those bindings need an architect-approved seam.

| M function | F-ID | Owning operator lane | Status |
| --- | --- | --- | --- |
| `Table.SelectColumns` | F018 | W1 basic | `select_columns`; `column.count`, `column.N` |
| `Table.RenameColumns` | F019 | W1 basic | `rename_columns`; `rename.count`, `rename.N.column_id`, `rename.N.name`; output aliases compare exactly, case-sensitively, without normalization |
| `Table.SelectRows` | F020 | W1 basic | `filter_rows`; `predicate.column_id`, `predicate.operator`, optional `predicate.value` |
| `Table.Sort` | F021 | W1 basic | `sort_rows`; `key.count`, `key.N.column_id`, `key.N.direction`, `key.N.null_order`; ordinal comparison fixed in revised W1 draft |
| `Table.ReplaceValue` with null-removal/replacement intent | F022 | W1 basic | `handle_nulls`; `column.count`, `column.N`, `mode`, optional `replacement` |
| `Table.TransformColumnTypes` | F023 | W1 basic | Operator keys are drafted (`convert_types` and numbered columns); M `type` descriptor syntax and descriptor-to-target mapping are unresolved |
| `Table.Distinct` | F024 | W1 basic | `distinct_rows`; `key.count`, `key.N.column_id`, optional `keep` |
| error-handling function | F025 | W1 basic | No named M function in G0.2; do not infer `Table.RemoveRowsWithErrors` or another name |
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

Additional M syntax gaps remain explicit. W1's approved `is_null` and
`is_not_null` operator IDs have no frozen M predicate spelling; `each [c] =
null` is not silently rewritten to either one. W1's text contains/prefix/suffix
operators likewise lack an approved M expression mapping. `Table.TransformColumnTypes`
uses a typed M descriptor form, but the current parser does not parse `type`
expressions and no descriptor-to-canonical-target mapping is approved. These
F020/F023 cases stay outside executable M coverage until the architect freezes
their grammar; the parser currently accepts only the documented simple
comparison form.

For the revised W1 draft, decimal operator values are exact base-10 lexemes
without exponents, leading integer zeroes or separators; normalization removes
an optional plus and trailing fractional zeroes, with negative zero normalized
to zero. Integer values are bounded to the portable signed range
`[-9007199254740991, 9007199254740991]`. The M parser preserves every numeric
lexeme as text and does not convert it to binary floating point; later
schema-aware binding must select integer or decimal and enforce these bounds.
W1's accepted input logical type spellings are exactly `text`/`string`,
`boolean`/`bool`, `integer`/`int`, `decimal`, and `datetime`/`date`/`timestamp`
(lowercase and case-sensitive); conversion target spellings remain canonical.

F025/F033 mapping gap: G0.2's approved M inventory lists transformation
functions and general error handling, but it does not name a concrete
quality/profile function. F035's acceptance corpus covers F018–F034, including
F025 and F033. Do not invent `Table.Profile` or any other function name. Until
the architect decides the exact syntax, F025/F033 stay callable only through
their separately reviewed operator contract, and the M corpus for these IDs is
blocked. This proposal requests that decision explicitly.

Function overloads and optional arguments are not implied by names. After architect review, the accepted grammar must enumerate positional arity, list/record shapes, enum spellings, required type descriptors and defaults for each operator. The current parser performs syntax and name checks only; it does not compile or execute a call while arity/schema decisions remain open. No arbitrary argument map passes through silently.

## TransformPlan and persistence boundary

The parser/compiler proposal returns the existing immutable `TransformPlan(schemaVersion: 1, revision: n)` and `TransformStep` contract when a lossless argument seam has been approved. W1's scalar map can represent the numbered-key form, but W2's explicit records/lists cannot be flattened into `Map<String, TypedValue>` without an architect-approved contract revision. A source range and diagnostics are held in a parser result wrapper, not inserted into an operator's semantic arguments. M source column names also require a schema-aware binding step to obtain stable `ColumnId`s; `TransformationPort.parseM(text, context)` has no schema parameter, so parsing must retain symbolic names until schema validation or the port must be revised. Validation resolves every input reference to the declared source or an earlier step, rejects forward/cyclic/duplicate IDs and unknown operator versions, and leaves the original plan unchanged on failure.

Pipeline edits are commands with `expectedRevision`; successful updates create a new immutable ordered revision, and undo/redo selects prior revisions without mutating them. A durable `PipelineRepository` adapter is an integration reservation because D04's project-storage extension and shared internal operator protocol require an architect-owned exact path/API slot. Proposed serial paths for architect assignment are `engines/transformation_engine/lib/src/operator_protocol.dart` for the W1/W2/W3 internal operator contract and `engines/transformation_engine/lib/src/project_pipeline_repository.dart` for the project adapter; neither is authorized by this worker manifest. W3's current history helper is editor-memory state only. Production save/reopen remains blocked until those serial interfaces and storage policy are approved; no in-memory adapter may be described as production persistence.

## D03 compile mapping proposal (not frozen)

The pipeline compiler should lower only operators that D03's frozen typed relational AST explicitly represents. D03's current worker proposal is not frozen and must not be consumed as a contract. Its reported candidate subset is scan/project/filter/aggregate/sort/limit. The only candidate transform mappings are `SelectColumns` to project, `RenameColumns` to project aliases if the final project node carries reviewed aliases, `SelectRows` to a supported typed filter predicate, and `Sort` to sort keys with explicit null order. Even these mappings remain unavailable until D03 publishes and the architect freezes exact node schemas and the project confirms resolved IDs. There is no candidate distinct or type-cast node for `Distinct` or `TransformColumnTypes`. Joins, append, pivot and unpivot also lack an accepted mapping. Unsupported/unavailable nodes return a typed `unsupportedPushdown` diagnostic containing the transform step ID and source range; they are never emitted as arbitrary SQL. Local evaluation consumes only the authorized bounded `QueryBatch` and operation budget. No remote/provider behavior or pushdown success is claimed in this draft.

## Error and side-effect rules

The parser's current stable diagnostic inventory is
`syntax.unexpectedToken`, `syntax.expectedToken`, `syntax.expectedIdentifier`,
`syntax.duplicateBinding`, `syntax.duplicateRecordField`,
`syntax.unterminatedText`, `syntax.nonCanonicalNumber`,
`syntax.unsupportedNumber`, `literal.invalidDate`, `name.unknownBinding`,
`operator.unsupported`, `operator.unsupportedPredicate`,
`operator.argumentType`, `budget.sourceBytes`, `budget.tokenCount`,
`budget.textBytes`, `budget.nesting`, `budget.bindingCount`,
`budget.collectionCount`, and `budget.argumentCount`. The evaluator adds
`runtime.*` diagnostics and preserves safe diagnostic codes from its injected
input validator and operator resolver. Every parser diagnostic contains
start/end code-point offset, line, column, and a safe message. The parser is
pure: failure returns diagnostics and no plan write/evaluation. Limits cap
source bytes, tokens, nesting, bindings, collections and call arguments;
exceeding a limit fails before a query is returned.

## Acceptance and pending contracts

- F034 source tests: ordered insert/update/remove, optimistic revision conflict, reopen through repository contract, invalid/unknown version, stable step IDs, earlier-step reference, rollback on failed validation.
- F035 source tests: let/in success and round trip, each supported literal and operator corpus, source-location diagnostics, duplicate/forward/unknown references, unsupported syntax/function, malformed text, budget limits, no side effects, cancellation and stale generation rejection at the caller boundary.
- Authored tests remain **NOT RUN**. This document's syntax, type mappings, predicate grammar, exact argument schemas and durable repository interface require W1/W2 exchange and architect review before shared binding.

## W3 implementation checkpoint

The W3 source provides a bounded syntax parser/name validator, a safe
`let`/`in` evaluator, an immutable editor-revision helper, and presentation
shells. Evaluation resolves literals, ordered binding aliases and bounded
lists/records; it emits one simple typed field comparison for `SelectRows` and
delegates allowlisted table calls only through an injected feature-local
resolver. Before the first resolver call it validates the whole query shape,
checks `OperationContext` cancellation/deadline and verifies input/output row
and byte budgets. It never opens a provider or interprets source as code.

The exact authored executable corpus is limited to table queries such as
`let S = Source, O = Table.SelectColumns(S, {"col-id"}) in O` and
`let O = Table.SelectRows(Source, each [amount] >= 10) in O`, when a reviewed
operator resolver is supplied. The evaluator requires an injected input
authority validator before it evaluates a query and passes the validated batch
to the `Source` binding. The G0.1 `QueryBatch` shape carries no source or
generation identity, so an actual stale-generation check still needs the
architect-approved caller/adapter to bind that batch to `OperationContext`
scope and revision. This worker has not wired a production validator or
operator resolver; test fixtures are NOT RUN and do not establish production
support.
`Table.TransformColumnTypes` typed descriptors, null predicates, compound
`and`/`or`, general scalar arithmetic, F025/F033 error/profile syntax, W2
structured arguments and multi-input append/join, D03 pushdown mappings,
stable-column-ID binding, and durable save/reopen remain explicitly blocked or
unsupported. The parser does not compile calls into `TransformPlan`.

The UI files are presentation-only because `apps/dashboard` has no registered
package at this baseline; they are not in workspace analyzer coverage until
the architect registers the package and reserves dependency/route integration.
They keep `package:flutter/material.dart`: `material_ui` is absent from the
pinned SDK/lock and the app manifest is reserved. The reorder list uses
`onReorderItem` to avoid Flutter's deprecated `onReorder` callback; app-level
Flutter API compatibility remains unverified until package integration.
Engine test files are authored but the transformation package has no test
development dependency; analyzer/test package coverage is blocked pending the
architect's serial manifest reservation. All tests remain **NOT RUN**.
