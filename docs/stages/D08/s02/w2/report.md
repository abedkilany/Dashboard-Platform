# D08/S02 W2 handoff — charts

## Scope and source changes

W2 owns F075–F082 (Cartesian, pie/donut, area, combo, and gauge charts). Existing
S01 chart implementation and tests were retained; this continuation changed:

- `ChartDataPreparer` now treats either `partial` or a continuation cursor as
  incomplete. An empty incomplete page stays `partial`, and a bounded generic
  warning is added when the provider supplied no warning.
- Result warning bounds are checked before chart preparation. Decimal source
  values must be finite fixed-point values; exponent notation is rejected.
- The app parser enforces the exact chart V1 envelope, series, point, options,
  and range keys. It rejects a false `empty` state with plotted values,
  mismatched category/source-row alignment, and display decimals that do not
  match the fixed-point contract.
- Chart warnings are visible and announced by the renderer, including on an
  empty chart. Partial pages with no usable points state that explicitly.
- Axis and gauge bound labels use locale decimal/group marks. Exact source
  decimal strings remain separate from approximate plot coordinates. Geometry
  normalization scales before subtraction so opposite finite extremes cannot
  overflow to non-finite canvas coordinates.
- `AuthorizedChartVisual` routes live chart data through W3's
  `AuthorizedVisualView`; the raw `ChartVisual` remains the low-level renderer
  and is documented as insufficient to establish current authorization.

Source/test commits: `1ddde0b31d12b29a13a4bf2df2fca668565464c1` and
`75967d67054c17d7e9cca3d53d1600609c6c7273` on `dev/D08/s02/w2`, based on M
`470aa75c62e4152166049667532cfa0259c08c1a`.

Exact changed files:

- `engines/visualization_engine/lib/src/charts/chart_data_preparer.dart`
- `engines/visualization_engine/lib/src/charts/chart_numeric.dart`
- `engines/visualization_engine/lib/src/charts/chart_validation.dart`
- `apps/dashboard/lib/features/visuals/charts/authorized_chart_visual.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_axis_painter.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_cartesian_painter.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_geometry.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_number_format.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_painter.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_pie_gauge_painter.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_shape_painter.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_visual.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_visual_payload_parser.dart`
- `apps/dashboard/lib/features/visuals/charts/chart_visual_payload_parser_helpers.dart`
- `engines/visualization_engine/test/charts/chart_data_limits_test.dart`
- `engines/visualization_engine/test/charts/chart_projection_test.dart`
- `engines/visualization_engine/test/charts/chart_validation_test.dart`
- `apps/dashboard/test/features/visuals/charts/chart_geometry_test.dart`
- `apps/dashboard/test/features/visuals/charts/chart_number_format_test.dart`
- `apps/dashboard/test/features/visuals/charts/chart_visual_payload_alignment_test.dart`
- `apps/dashboard/test/features/visuals/charts/chart_visual_payload_parser_test.dart`
- `apps/dashboard/test/features/visuals/charts/chart_visual_test_fixtures.dart`

## F-ID coverage and source cases

| F-ID | Existing chart coverage retained | S02 authored source cases | Status |
|---|---|---|---|
| F075 | Column signed values; null gaps | `chart_projection_test.dart::projects column values without changing signed source values`; `chart_data_limits_test.dart::rejects more than the declared 2000-point maximum` | Source only; NOT RUN |
| F076 | Horizontal bars and zero-inclusive negative range | `chart_validation_test.dart::includes zero in cartesian ranges for negative bars`; shared incomplete and point-budget tests | Source only; NOT RUN |
| F077 | Typed date ordering, stable ties, null gaps | `chart_projection_test.dart::sorts typed date categories stably and preserves null gaps`; `chart_validation_test.dart::a continuation cursor makes even an empty page incomplete` | Source only; NOT RUN |
| F078 | Area projection and finite axis bounds | `chart_projection_test.dart::projects an area series while preserving explicit null gaps`; `chart_geometry_test.dart::normalizes opposite finite extremes without overflow` | Source only; NOT RUN |
| F079 | Pie negative values reject; all-zero slices are empty only when complete | `chart_projection_test.dart::rejects pie negatives and keeps all-zero slices empty`; `chart_visual_payload_alignment_test.dart::rejects pie negatives and invalid gauge ranges` | Source only; NOT RUN |
| F080 | Donut uses pie value policy | `chart_projection_test.dart::applies pie value rules to donut charts` | Source only; NOT RUN |
| F081 | Combo series kinds and primary/secondary axis checks | `chart_validation_test.dart::requires a declared secondary scale for combo`; `chart_visual_payload_alignment_test.dart::rejects duplicate source rows and stale cross-series alignment` | Source only; NOT RUN |
| F082 | Gauge bounds and target/value range checks | `chart_validation_test.dart::requires one in-range value for a gauge`; `chart_visual_payload_alignment_test.dart::rejects pie negatives and invalid gauge ranges` | Source only; NOT RUN |

Additional new source tests cover noncanonical decimal exponent input, strict V1
options/series/point keys, locale decimal/group marks, and bounded scientific
notation, finite geometry across opposite extremes, and stale row alignment.
These test sources have **not** been executed.

New test case names: `chart_data_limits_test.dart::rejects decimal exponent
notation instead of coercing it`; `chart_validation_test.dart::does not label a
partial empty page as a complete empty chart`; `chart_visual_payload_parser_test.dart::rejects
unknown envelope, series, option and point keys`; `chart_visual_payload_parser_test.dart::rejects
invalid type and unknown or falsely ready states`; `chart_visual_payload_parser_test.dart::rejects
axis and gauge options unused by the chart kind`; `chart_geometry_test.dart::retains
bounded coordinates for negative-only ranges`; and
`chart_number_format_test.dart` covers English/French/German marks and bounded
scientific notation.

## Integration contracts and limits

- Chart V1 remains exactly `{chartSchema, kind, state, series, options,
  warnings}`; point keys remain `{category, value, displayValue, sourceRow}`.
  W3's authorized view wrapper can guard the `VisualData` before painting.
- Chart selection `FilterIntent` remains pending. The frozen chart point DTO
  has no typed bound values; adding fields or deriving intents from strings or
  doubles would violate the reviewed contract. W3 confirmed this schema remains
  unchanged, with D09 responsible for revalidation if a future authorized
  selection binding is approved.
- A `ChartVisualProjectors` adapter from `VisualSpec` to the in-memory
  `ChartSpec` is blocked pending an exact persisted chart-spec grammar. Pinned
  R1 defines `VisualSpec` as `id`, `type`, role-to-`ColumnId` `bindings`,
  versioned `format`, `style`, `interaction`, and `revision`. It requires the
  chart `VisualData` V1 output fields and limits, but does not define how a
  chart's kind maps from `type`, how multiple value-series IDs/labels/kinds/axes
  are represented in bindings, or where primary/secondary ranges, gauge
  minimum/maximum/target, and point budget are stored. `VisualStyle.fields` and
  `VisualInteraction.fields` are generic `ContractPayload` maps; using them as
  chart options without a versioned chart-specific key schema would invent a
  contract. The S01 W2 `chart-schema-v1.md` explicitly labels its input spec a
  worker draft, not a frozen shared contract. Until R1/architect supplies the
  exact type/role/options mapping and unknown-key/version behavior, W2 cannot
  safely provide a `VisualDataProjector` for W3's `additionalProjectors` seam.
  Existing `ChartDataPreparer` remains a pure transformer of an explicit
  `ChartSpec` and caller-provided `QueryBatch`.
- No Flutter/Dart SDK is installed in this Cloud instance. Dart formatting and
  analyzers are **NOT RUN**; no SDK bypass or dependency/lock changes were made.
- No test, build, app, database, or Actions command was run. `git diff --check`
  was run and reported no whitespace errors.
- App widget tests remain pending because `flutter_test` is absent from the
  dashboard package manifest and shared dependency/lock preparation is
  architect-reserved.

## Readiness

PARTIAL. This is a source handoff only, not runtime, analyzer, or acceptance
evidence. Final worker commit SHA and ownership guard range are supplied in the
manager's Issue #1 checkpoint after commit.
