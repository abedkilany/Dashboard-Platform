# D01 contract API boundaries and gaps

The public port interfaces in `core/contracts/lib/src/engine/engine_ports.dart`
materialize the G0.1 port table. Core top-level DTOs are typed, immutable
handoffs for query batches/plans, schema snapshots, permission reports,
transform steps, relationships, metrics/bindings, filters, visuals, dashboards,
refresh, exports, and projects. Profile and operation records are project-scoped
where they represent project-owned state.

D01/S02 freezes the source-generation invalidation and credential-owner API and
documents the minimum shared boundary contracts in
[`S02 contract freeze`](../s02/w1/contracts.md). The concrete resolver persists
credential removal by exact opaque reference and optimistic profile revision.
It does not claim real session, query, result, visual, or cache enforcement;
those consumer bindings belong to D02/D03/D08/D10.

`ContractPayload` remains only for nested schemas where G0.1 names a concept but
does not define its field grammar. Its positive `schemaVersion` and immutable
fields map provide a handoff boundary, not a production acceptance contract.
The current open fields are assigned as follows:

- `RequiredScope`, `ObservedGrants`, `CatalogDatabase`: D02 owns provider
  permission scope/catalog metadata and evidence mapping.
- `Projection`, `SchemaDelta`: D02 owns provider mapping; D07 owns schema drift
  semantics.
- `QueryPredicate`, `QueryAggregate`, `RelationalQueryAst`, `AuthorizedPlan`:
  D03 owns exact relational AST/operator grammar, query authorization and wire
  representation.
- `TransformValidation`: D03 owns M parser diagnostics, supported operator
  arguments and error schema.
- `MetricGrain`, `MetricInput`, date/null policy, `ExpressionAst`,
  `TypedExpression`, metric graphs and validation: D06 owns supported M/DAX
  grammar, policy schema and evaluation semantics.
- `VisualStyle`, `VisualInteraction`, `VisualData`, format and renderer inputs:
  D08 owns visual type/style/interaction schema, accessibility and renderer
  binding.
- Dashboard layout/theme/commands/bookmarks and setup state belong to D08; cache,
  diagnostics, refresh, update and export details remain assigned in G0.1 to
  their named downstream engines.

These open nested DTOs must be versioned, validated against the exact schema
published by their owner, and rejected when a schema version or operator is
unknown. They do not claim serialization compatibility, query correctness,
provider support, or security acceptance. See the S02 freeze document for
inputs/outputs, validation invariants, version rules, and concrete owners.
