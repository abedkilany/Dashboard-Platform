# D08/S01 W3 — visual grammar and renderer input draft v0.1

Status: **draft for manager and W1/W2 review; not an architect-frozen shared contract**. This document proposes schemas only. W3 owns visual registry/style/interaction/renderer-input definitions inside its grant. D03 owns authorization and generation-scoped result provenance. Until that handoff supplies verifiable authority, an arbitrary `QueryBatch` is not render-authorized and must be rejected at the integration boundary.

## Goals and bounds

- Version every persisted visual grammar payload. Reject unknown versions, unknown visual types, unknown property names and malformed tagged values; do not silently coerce.
- The renderer accepts only bounded typed results already produced for an authorized plan. It cannot issue queries, widen projections, read a database, or infer permission from a visual specification.
- Preserve `NullValue` versus numeric zero/empty text and `DecimalValue` canonical strings. Do not use binary floating point for exact financial aggregates.
- Use a deterministic per-visual point/row budget. Over-budget inputs fail with an explicit limit state by default; never silently truncate or sample. A later versioned opt-in sampler would need architect approval, preserve a partial warning, and never imply exact totals.
- W3 does not claim Power BI ABI, arbitrary extension execution, geocoding, or online map support.

## Persisted visual payload

Existing D01 `VisualSpec` remains the storage envelope: `id`, `type`, role-to-`ColumnId` bindings, versioned `FormatSpec`, `VisualStyle`, `VisualInteraction`, and `revision`. Its generic `ContractPayload.fields` maps carry the following versioned JSON grammar. No core contract edits are part of this reservation.

```json
{
  "schemaVersion": 1,
  "type": "waterfall",
  "bindings": [
    {"role": "category", "columnId": "period"},
    {"role": "delta", "columnId": "net_change"}
  ],
  "style": {"schemaVersion": 1, "fields": {}},
  "interaction": {"schemaVersion": 1, "fields": {"selection": "single"}},
  "revision": 3
}
```

Supported W3 type identifiers proposed for v1: `waterfall`, `funnel`, `scatter`, `treemap`, `map`, `decomposition_tree`, and `custom_declarative`. Each registry entry declares its schema version, required/optional binding roles and accepted logical types. A binding must resolve to exactly one projected `QueryColumn.id`; missing, duplicate, incompatible or unprojected bindings fail validation.

### Type-specific binding roles

| Type | Required roles | Validation |
|---|---|---|
| waterfall | category, delta | Categories are stable and unique; null delta is labeled as missing and never treated as zero. Running totals use decimal-safe arithmetic. |
| funnel | stage, value | Stage order is explicitly declared; values are nonnegative; duplicate stage labels reject because the current contract has no stable distinct-stage key. |
| scatter | x, y | Each value is numeric/date as declared; null coordinate is skipped with an explicit count/state, not plotted at origin. Optional series role must be categorical. |
| treemap | label, weight | Weights are numeric and nonnegative; zero total has an explicit empty state; deterministic child ordering by stable key. |
| map | latitude, longitude | Coordinate mode accepts explicit numeric coordinates in legal bounds. Region keys require licensed bundled offline geometry and attribution; they remain blocked until that asset and notice are approved. |
| decomposition_tree | root_value, dimension_1..n | Dimensions are allowlisted projected columns with an explicit aggregation and order; expansion cannot request additional source fields. |
| custom_declarative | marks, value roles declared by the selected built-in grammar | Spec is data-only and validated against the built-in mark/property allowlist; the fixture projector validates and returns only the safe static declarative spec for the built-in mark painter; its output remains fixture-only and is never production success. |

Optional roles must be declared by the registry entry; undeclared roles are invalid. Aggregation, sort, null and decimal policies are explicit fields in the per-type schema, not widget defaults.

## Style and formatting

`VisualStyle.schemaVersion=1` permits only bounded design tokens: theme color token or literal validated opaque sRGB color, font-size token, line width, opacity in [0,1], legend visibility/position, axis labels and grid visibility. No asset path, arbitrary font family load, network URL, HTML or script. Unknown tokens are validation errors. W1 owns `FormatSpec` v1 fields `kind`, `locale`, `nullDisplay`, and typed `number`/`currency`/`date` options; W3 consumes those exact fields and `conditionalRules` v1 (first-match rules capped at 64 per column), and must not invent a competing format grammar.

Map attribution is mandatory when geometry data requires it; the attribution string and geometry dataset identifier are visible in the visual accessibility description and map footer. Geometry must be local and licensed for redistribution. No geocoding or tile/network request. No bundled geometry source is present in the pinned base, so a distributable region map remains BLOCKED until a licensed offline dataset and notice are approved; explicit-coordinate fixture rendering can be authored without external data.

## Interactions

`VisualInteraction.schemaVersion=1` supports `none`, `single` or `multi` selection and an accessibility description. A renderer event may emit only a typed `FilterIntent` for an already-bound `ColumnId` and selected value(s) copied from the authorized current batch. The W3 draft payload uses `schemaVersion=1` with fields `{intent: visualSelection, visualId, nodeKey, filters:[{columnId, operator: equals, value: TypedValue}]}`. Decomposition nodes carry their bound dimension values as filters; expansion changes only the local tree view. This intent shape is a proposal pending D01/D09 acceptance and has no effect until the authorized filter consumer validates it. It cannot carry SQL, arbitrary predicates, unbound column IDs, source endpoints or credentials. Reject events after a result generation changes. No selection is success with an explicit empty state; errors remain typed and visible.

## Renderer input and authorization gate

For chart widget coordination, proposed `VisualData.schemaVersion=1` uses fields `{chartSchema: 1, kind, state, series: [{id, label, renderKind, axis, points}], warnings}`. Shared point keys are `category`, finite display projection `value`, canonical/display `displayValue`, and `sourceRow`; advanced points add only type-specific keys and contain no unbound columns. Exact totals remain canonical decimal strings and are never calculated from doubles. This is aligned as a worker draft with W2 `d08.chart-series/1`; it is not frozen. Fixture output is always `state=fixture` with `sourceProvenance=unverified-query-batch` and must not be displayed as live. The W3 app view rejects fixture states for normal visuals; the built-in static custom-mark grammar may be shown only in an explicitly labeled “Fixture preview — not production” card.

The proposed internal `VisualRendererInputV1` is a non-persisted boundary wrapper with:

- a validated `VisualSpec` and registry schema version;
- the bounded `QueryBatch` from D03 plus a provenance stamp whose exact type/fields must come from D03's public handoff;
- verified project/profile/source generation, model/schema/query revisions and authorization scope, also from the D03 public handoff;
- row/byte/point limits and a current-generation validator supplied by the D03 integration seam.

The pinned `QueryBatch` itself contains only columns, typed rows, continuation, partial and warnings; it carries no authority/generation stamp. Therefore W3 source must not infer these attributes from `VisualSpec`, UI state, a fixture, or batch contents. Production rendering fails closed when provenance is absent/unknown, authorization is not confirmed, any generation/revision is stale, the requested field is absent, or bounds are exceeded. D03 must provide an adapter/handoff that establishes current authority before emitting and before handing each bounded batch to D08. No D03 private imports.

When an authorized batch has `partial=true`, the renderer preserves that fact in output metadata and shows a partial-data indicator; it never presents partial values as complete totals. The current contract has no row/byte metadata, so a wrapper cannot claim those limits are satisfied without an authoritative D03-provided measurement. The D03 contract must either supply the measurement or document an enforceable cap at batch production.

## Declarative custom visual safety

`custom_declarative` references a named, built-in registry profile/version only. Allowed primitives are a fixed set of Flutter-owned marks (rect, line, circle, text, path from bounded inline coordinates) and role-bound encodings (x/y/color/size/text) with literal/theme-token style. Geometry/path point count and nesting are capped; field references resolve only to current authorized bindings. Reject executable bytes, JavaScript/WASM, downloaded packages, native plugin references, expression strings, dynamic function names, arbitrary URLs, file paths, reflection and unrecognized marks/properties. Unknown profile or schema version fails closed. This is a constrained renderer configuration, not an extension ABI.

## Required negative/fixture cases

1. Unknown visual/style/interaction/registry schema version.
2. Missing, duplicated, unprojected or type-incompatible role binding.
3. Unsafe custom-visual executable, URL, path, expression, mark, excessive nesting or oversized inline geometry; safe static fixture marks retain fixture state and cannot claim live success.
4. Missing/unknown/stale generation or authorization evidence; stale result after profile/model/schema change.
5. Empty batch, null coordinates, zero treemap/funnel totals, negative treemap/funnel/pie values and partial batches.
6. Tooltip field not bound or absent from authorized result; tooltip exposes only bound values and provides an accessible text alternative.
7. Point/byte/row budget overflow returns an explicit limit state; no silent drop, sampling or fabricated data.
8. Map with unrecognized region, missing attribution or unavailable licensed local geometry produces a typed unsupported/blocked state.

## Handoff questions for W1/W2 and manager

- W1: please review that v1 style tokens consume your format and conditional-rule draft, and send exact field/type names to W3 before freezing.
- W2: please review the common axis/series/null semantics needed by these advanced types and send the chart schema version and numeric representation. W3 does not add a dependency to reuse your renderer.
- Manager/architect: D03's exact public authorized-batch handoff is not in the pinned repository. Until supplied and frozen, W3 can implement pure validation, fixture projection, and app display components that reject fixture/unverified states, but production binding to an authorized current result is BLOCKED. Region geometry is also BLOCKED pending a licensed offline dataset and attribution notice. Any shared contract change must be separately reserved and architect-frozen.
