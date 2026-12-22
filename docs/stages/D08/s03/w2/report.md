# D08/S03 W2 chart decoder and projection handoff

## Scope and implementation

W2 owns F075–F082 under the fresh manifest M
`f4119c17ab7c96d31aca96bf3a6a527dae0ef835`, with exact baseline C
`566844e6f246d2d80ce32fa9de7c2bc3e5730679`.

Added `ChartVisualProjector` in
`engines/visualization_engine/lib/src/charts/chart_visual_projector.dart`.
It decodes the W02 R2 X04 persisted input grammar with exact style and
interaction keys, version checks, ordered series, exact role-to-column
bindings, finite ranges, chart-kind restrictions, and 2–2,000 point budgets.
The decoder maps only declared `value:<seriesId>` roles and `category` to a
`ChartSpec`; it never infers a binding from label or column order. Its adapter
method returns a typed failure for invalid specs or data instead of a visual
payload.

The richer pure `prepare` method also returns typed chart-point selection
bindings for W3's registry: canonical JSON element locators
`["chart",seriesId,zeroBasedPointIndex]`, exact bound category ColumnId, and
the original `TypedValue`. It omits null values and creates no `FilterIntent`,
selection authority, or live result reference. Existing chart output V1 stays
unchanged.

## F-ID and source evidence

| F-ID | Existing semantics retained / S03 source coverage | Status |
|---|---|---|
| F075 | Signed column values, null gaps, finite explicit range; S02 projection and point-budget cases retained. | Candidate source; NOT RUN |
| F076 | Horizontal bar geometry, zero-inclusive negative ranges and explicit bar kind. | Candidate source; NOT RUN |
| F077 | Typed date ordering with stable source-row ties and explicit null gaps. | Candidate source; NOT RUN |
| F078 | Area projection, null gaps and bounded finite chart geometry. | Candidate source; NOT RUN |
| F079 | Pie requires one primary series and rejects negative values. | Candidate source; NOT RUN |
| F080 | Donut follows the same one-series and nonnegative-value policy. | Candidate source; NOT RUN |
| F081 | Combo requires 2–8 explicit column/line/area series, exact bound roles, secondary range iff a secondary series exists, and rejects bar/secondary-area combinations. | Candidate source; NOT RUN |
| F082 | Gauge requires one bound value series, min < max, optional in-range target, one input row at preparation, and no category selection. | Candidate source; NOT RUN |

New authored cases are in:

- `engines/visualization_engine/test/charts/chart_visual_projector_test.dart`:
  exact ordered mapping; unknown style and binding rejection; unsupported
  versions and invalid/missing combo secondary range; typed canonical selection
  bindings; disabled selection with continuation/empty partial state; typed
  point-budget failure.
- `apps/dashboard/test/features/visuals/charts/chart_visual_partial_accessibility_test.dart`:
  partial empty state and warnings remain present in the renderer's accessible
  summary; output remains the frozen V1 envelope without selection fields.

Prior S02 chart source tests and implementation remain in place, including
`chart_projection_test.dart`, `chart_validation_test.dart`,
`chart_data_limits_test.dart`, parser alignment/strictness tests, geometry and
locale number formatting tests. All tests are **NOT RUN**.

## Integration limits and blockers

- `ChartVisualProjector.project` has the exact callback shape accepted by
  `AuthorizedVisualizationAdapter`'s W2 `additionalProjectors` map. The shared
  adapter composition and public barrel are architect-reserved and remain
  unwired here.
- `ChartVisualProjector.prepare` exposes typed chart-point bindings to W3 within
  the visualization engine, but the trusted visual/selection registry, opaque
  selection refs, expiry/revocation binding, and D09 reauthorization still need
  W3 and serial architect composition. No UI-generated value or display label
  is treated as selection authority.
- The pure projector receives `QueryBatch`; it cannot inspect the R2 error
  side-channel. Production must pass only D03-authorized clean results, with
  R2's `ErrorAwareQueryResultsPort` rejecting error-bearing pages for charts.
  D03's live implementation is not present in this baseline, so this handoff
  does not claim error-aware production integration or current authorization.
- `VisualSpec.format` is checked for version 1; its nested formatting fields
  remain governed by R1. Locale/currency chart axis formatting still lacks a
  shared public formatter seam.
- Existing chart selection DTO/output V1 was not expanded. D09 must validate a
  future resolved `FilterIntent` against current model, filter and source
  authority before application.
- The dashboard's `flutter_test` dependency and shared lockfile are
  architect-reserved; the added app source case uses the package's existing
  `test` dependency and does not alter manifests.
- Dart/Flutter SDK checks, formatting/analyzers and static verification are
  **NOT RUN** under this lane. No dependency install/restore, tests, build, app,
  database/provider access or Actions were used.

## Readiness

PARTIAL source handoff. F075–F082 have authored decoder/projection and case
coverage, but live result authority, error-aware integration, chart projector
registration, trusted typed selection resolution and independent static
verification remain pending. This is not stage acceptance.
