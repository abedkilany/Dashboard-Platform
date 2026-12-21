# D08 chart data schema draft v1

Status: worker draft for W1/W3 and architect review; not a shared frozen contract.

- Schema identifier: `d08.chart-series/1`.
- Input must be caller-verified as an authorized bounded `QueryBatch`; bindings resolve by exact `ColumnId`. The pure preparer itself cannot verify authority or generation. The renderer does not query sources, infer missing rows, or widen fields.
- A chart spec has `kind`, a category column (optional for gauge), 1..N typed value-series bindings, optional axis bounds, optional gauge min/max/target, and a positive `pointBudget` capped at 2,000 points per series.
- Series are column/bar/line/area; combo uses explicit per-series kind and axis (primary or secondary). Unsupported bindings/configurations fail with a typed validation result.
- Decimal strings remain the source value; only finite parsed projections are plotted. Null values stay explicit gaps (never zero). Category order follows the caller-verified batch except date axes, which sort by instant with stable ties. Missing dates are not synthesized.
- Pie/donut reject negative slices; zero total is an explicit empty state. Gauge requires finite min < max, target/value within range.
- If input exceeds point budget, preparation returns a typed point-budget error; there is no implicit sampling or truncation. This preserves chart proportions, category coverage, null gaps, and totals. A partial QueryBatch remains marked partial and visible as such.
- Safe category selection is proposed as a declarative filter intent over the bound category, but no interaction output is implemented until W3's versioned FilterIntent grammar and D03's generation/provenance gate are frozen.
- Unknown schema version, stale/unauthorized generation, or malformed batch must fail closed at the contract boundary; no such generation token exists in current QueryBatch, so that cross-stage binding remains reserved for W02 reconciliation.

Open coordination: W1 owns format/conditional rules; W3 owns visual registry/style/interaction contract. This worker draft does not change D01 contracts or public barrels.

## Proposed D01 VisualData payload for W2 charts

In coordination with W3, W2 proposes to consume the existing public
`VisualData(schemaVersion: 1)` envelope with `fields` containing
`{chartSchema: 1, kind, state, series, warnings}`. Each series contains
`{id, label, renderKind, axis, points}`. Each point contains
`{category, value, displayValue, sourceRow}` where `value` is a finite display
projection or null, `displayValue` preserves a safe source representation,
and `sourceRow` is its deterministic ordinal in the caller-verified bounded batch.
This proposal is not architect-frozen. No aggregate total is computed from
binary floating-point display projections. The application chart widget rejects
unknown schemas and malformed fields.

The current D01 QueryBatch has no authority/generation provenance fields. A
chart preparer receiving a bare batch cannot establish that it is authorized or
current; the production binding remains BLOCKED until the architect freezes the
D03 public provenance/current-generation handoff and the caller verifies it.

## W2 implementation status and integration gates

W2 source implements bounded cartesian, pie/donut and gauge preparation, with
fixture test sources. The app chart widget consumes only D01 public
`VisualSpec`/`VisualData`, validates the proposed payload shape, renders axes,
category ticks, series/slice legends, negative-capable bars, null gaps, area
fills, combo primary/secondary scales, pie/donut proportions and gauge
min/max/value/target labels. Loading, error, empty and partial states are
explicit; screen-reader summaries list bounded category/value samples and gauge
bounds. No test/build/app execution occurred.

Still requiring architect serial integration or a frozen cross-stage contract:

- Engine public barrel and app/package registration are reserved paths and were
  not changed. Export/registration is needed before this app feature can be
  called through a composed production route.
- Axis ticks currently use bounded raw numeric labels. W1's FormatSpec formatter
  is private to its implementation subtree and not yet exported through a
  reviewed API; locale/currency/conditional formatting on chart axes is not
  bound here.
- Click/selection-to-filter output is not implemented. W3's FilterIntent
  grammar and D03's result generation/provenance validation are not frozen.
  Bare QueryBatch has no authority/generation proof, so a production caller must
  fail closed until that D03 handoff exists.
- D03 row/byte caps and authorization cannot be independently checked by this
  pure preparer. W2 enforces a per-series point limit before allocating chart
  projections; the caller must enforce and attest source, row, byte and
  generation policy.

The W2 draft is a proposal and is not an architect-frozen shared contract.
