# D01 contract DTO precision and open fields

The public port interfaces in `core/contracts/lib/src/engine/engine_ports.dart` materialize the G0.1 port table. Core DTO fields explicitly listed in that specification are modeled as concrete fields, including query plans and batches, schema snapshots and columns, permission reports, transform steps, relationship edges, metric definitions and bindings, filter contexts, visual specifications, dashboard documents, refresh policies, export requests, and project references.

`ContractPayload` remains only for nested data where G0.1 names the concept without fixing a field schema or grammar. Its `schemaVersion` and immutable `fields` map preserve versioning and nominal top-level API types; the map is an explicit unresolved schema boundary and must be replaced or constrained by the owning stage before runtime acceptance. Current examples include:

- `RequiredScope`, `ObservedGrants`, and `CatalogDatabase`: exact scope/catalog identifiers and provider-specific permission metadata are not frozen.
- `Projection`, `SchemaDelta`, relational AST nodes, query predicates/aggregates, transform validation, and `JoinPath`: exact operators, AST node variants, and validation details are not defined in G0.1.
- `MetricGrain`, `MetricInput`, date/null policy, `ExpressionAst`, `TypedExpression`, metric graphs and validation: supported M/DAX grammar and policy field schemas are stage specifications.
- Hierarchies/calendar, visual format/style/interaction/data, dashboard layout/theme/commands/bookmarks and setup state: conceptual fields are named but their wire forms require the relevant product contracts.
- Refresh events, performance samples/reports/recommendations, cache entry metadata, security decisions, export artifact details, safe diagnostics, locale format specs, and update verification/plan internals: exact payload fields are not given in G0.1.

These types do not claim runtime support, serialization compatibility, query correctness or security acceptance. The responsible engine stage must freeze a concrete schema before binding implementations. Project identity is explicit in `OperationContext`, `ConnectionProfile`, and `ConnectionProfileDraft`; profile names are scoped to a project. `OperationContext` retains the original required fields and adds optional project, principal, role, request, source-scope, budget and model-revision metadata.
