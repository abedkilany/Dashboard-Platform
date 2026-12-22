# D08 W02/S04 Integration Report

## Delivery status

**Status: PARTIAL; no F-ID acceptance is claimed.** The D08 S04 source and test changes are integrated on `d08/W02/s04/integration`. The exact baseline was `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6`. The final integration SHA is recorded in the Draft PR metadata and the delivery comment on Issue #1 after this report is committed.

The work completes the in-scope implementation and test gaps that fit the D08 grants. Two prerequisites remain outside those grants:

1. The baseline has no typed, trusted visual-spec store or persisted visual-spec schema. `CurrentVisualSpecResolver` remains a callback supplied to composition. D08 keeps current-spec checks fail-closed; it does not invent a local schema or pseudo-store. An Architect-owned typed read contract and composition adapter are required before this part can be complete.
2. No repository evidence proves a map asset's original source, exact license, dataset version, and SHA-256. Region maps remain fail-closed; F087 is blocked.

## Per-F-ID status

Statuses describe source and authored test coverage only. Tests were not run, and an Architect must review the exact PR head before accepting any F-ID.

| F-ID | Source work and evidence | Tests written or extended (NOT RUN) | Status |
|---|---|---|---|
| F049 | Currency formatting preserves typed values, places negative signs before currency tokens, bounds decimal display input, and rejects mixed-currency totals. | `typed_value_formatter_test.dart`: negative prefix/suffix currency, input bound, unchanged typed decimal; existing matrix tests cover mixed currency and bound currency-code access. | PARTIAL: current-spec store binding and independent review remain. |
| F071 | KPI cards render value, comparison, status, and explicit missing/error/partial states with accessible labels. | `visual_metric_cards_test.dart`: KPI value/comparator/status, missing, partial, error, empty, and denied states. | PARTIAL: current-spec store binding and independent review remain. |
| F072 | Numeric cards render units and explicit null/missing/error/format states; no fabricated zero. | `visual_metric_cards_test.dart`: unit, missing, typed null, invalid currency, and accessible error state. | PARTIAL: current-spec store binding and independent review remain. |
| F073 | Table projection remains page-aware; selection callbacks retain original row identity after sorting. Masked error cells no longer receive null-value conditional styling. | `error_aware_tabular_projectors_test.dart`, `visual_table_source_test.dart`, `visual_table_data_test.dart`, `visual_table_error_cells_test.dart`: derived lineage, partial rows, sorted selection, malformed rows, masked errors, and empty/error state. | PARTIAL: current-spec store binding and independent review remain. |
| F074 | Matrix retains exact totals only for complete bounded input, rejects currency count formatting, checks currency-code authorization, and preserves null totals for all-null currency values. | `matrix_projection_test.dart`, `visual_matrix_data_test.dart`: incomplete totals, mixed/all-null currency, authorized currency-code binding, count/currency rejection, and empty/partial matrix state. | PARTIAL: current-spec store binding and independent review remain. |
| F075 | Existing column projection and renderer retained; complete/empty/partial states and the 2,000-point bound are exercised without sampling. | `chart_data_limits_test.dart`, `chart_validation_test.dart`, `chart_visual_partial_accessibility_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F076 | Existing bar projection retained, including negative-value behavior and bounded geometry. | `chart_validation_test.dart`, `chart_projection_test.dart`, `chart_geometry_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F077 | Existing line projection retains typed date ordering and explicit gaps; null-only complete versus partial/continuation state is covered. | `chart_validation_test.dart`, `chart_data_limits_test.dart`, `chart_visual_partial_accessibility_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F078 | Existing pie validation rejects negative inputs; complete zero/no-valid-value output is explicit empty and incomplete output stays partial. | `chart_validation_test.dart`, `chart_visual_projector_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F079 | Existing donut projection retains explicit zero/empty behavior and accessibility summaries. | `chart_validation_test.dart`, `chart_visual_partial_accessibility_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F080 | Existing area projection retains declared axes and finite geometry; no second projection was introduced. | `chart_validation_test.dart`, `chart_projection_test.dart`, `chart_geometry_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F081 | Existing combo projection preserves separate scales and series configuration checks. | `chart_validation_test.dart`, `chart_visual_projector_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F082 | Gauge bounds and target are preserved and target accessibility includes minimum, maximum, and target. | `chart_visual_projector_test.dart`, `chart_visual_partial_accessibility_test.dart`, `chart_validation_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F083 | Partial waterfall results are explicitly incomplete; exact `runningTotal` is omitted while geometry remains marked incomplete. | `advanced_visual_fixture_projector_test.dart`, `advanced_visual_empty_partial_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F084 | Funnel stage order is strict for complete input; missing stages are labeled on partial input and zero totals become empty. | `advanced_visual_fixture_projector_test.dart`, `advanced_visual_empty_partial_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F085 | Scatter null coordinates are explicit, display coordinates are bounded, and extreme finite ranges remain geometrically bounded. | `advanced_visual_fixture_projector_test.dart`, `advanced_visual_geometry_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F086 | Treemap weights are nonnegative and normalized without summation overflow; zero totals become empty. | `advanced_visual_geometry_test.dart`, `advanced_visual_empty_partial_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F087 | No unverified geography asset or map source was added. Region geometry remains fail-closed with `offlineGeometryUnavailable`; explicit coordinate-only rendering does not use external map geometry. | `advanced_visual_map_tree_test.dart`: fixture and live region maps reject unverified geometry. | BLOCKED: source, exact license, version, and SHA-256 evidence are absent. |
| F088 | Decomposition result states and incomplete aggregates are labeled; node selections produce bounded typed intents for D09 reauthorization. | `advanced_decomposition_intent_test.dart`, `advanced_visual_empty_partial_test.dart`, `advanced_visual_map_tree_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F089 | Declarative custom visuals remain data-only and fixture-marked; payload and warning bounds are enforced. | `advanced_custom_visual_fixture_test.dart`, `advanced_visual_empty_partial_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |
| F096 | Conditional rules remain literal, typed, bounded, and first-match; error-masked cells are not styled as ordinary nulls. | Existing `conditional_rule_set_test.dart` and `conditional_cell_style_resolver_test.dart`; `visual_table_source_test.dart` adds partial-style and masked-error coverage. | PARTIAL: current-spec store binding and independent review remain. |
| F104 | Tooltips expose only bounded projected/typed fields, with accessible text and an omission summary for excessive values. | `advanced_visual_tooltip_text_test.dart`, `advanced_decomposition_intent_test.dart`, `chart_visual_partial_accessibility_test.dart`. | PARTIAL: current-spec store binding and independent review remain. |

## Cross-cutting implementation

- `RegisteredVisualRegistry` accepts either a root result with a query-plan identity or a derived result with a transform-plan identity and parents. It resolves and validates bounded parent lineage, page order/cursors, source scope, owner, expiry, cycles, and invalidation, then revalidates ancestors before publication and render. Derived results do not require `queryPlanIdentity`.
- Table, matrix, chart, and advanced projections are reused; no duplicate table/matrix/chart projection pipeline was added.
- Selection re-delegation validates the returned visual-selection envelope, handles stale/timeout/failure results, and leaves D09 responsible for its own authorization check.
- Partial, empty, error, and warning states are explicit and exposed through accessible labels or live-region status text. Exact matrix totals and waterfall running totals are not represented as complete when inputs are partial.
- No dependency, package manifest, root manifest, shared contract, Query Engine, bootstrap, public visualization barrel, or workflow changed.

## Ownership and execution evidence

- Fresh manifest: `docs/ownership/D08-S04.json`, pinned to baseline `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6`.
- SHA-256 anchored in Issue #1 before dispatch: `1a943a30f9b70804c927bffb33c0f2bfbd2bc06888216a9f8cc51efeecf74c0f`.
- Workers used separate worktrees and disjoint grants. Final ownership guard results: W1 `OWNERSHIP OK` (7 changed paths), W2 `OWNERSHIP OK` (16 changed paths), W3 `OWNERSHIP OK` (26 changed paths).
- Worker heads: W1 `84635fe4e197c539ecd5079865ee58a9c54105d3`; W2 `742785f17033f72f63ff660bb9cdaacd9a81107e`; W3 `8537e1bf85e9b39553878a59d3621ec63c59d887`.
- `git diff --check` passed on the integrated source diff. Worker diff checks also passed.
- Tests were authored but NOT RUN as instructed. No build, app, database, or GitHub Actions execution occurred.
- Dart and Flutter are absent from `PATH`, so static analysis could not be run.
- The worker sessions used `gpt-6-luna` at high reasoning. The active manager thread did not expose a model-selection control.

## Remaining work

1. Architect to supply a typed trusted visual-spec store/read contract, persisted identity/revision semantics, and authorized composition adapter; then bind and test `CurrentVisualSpecResolver` against it without changing this D08 ownership boundary.
2. Keep F087 blocked until exact original map source, license, dataset version, SHA-256, and approved asset registration are provided.
3. Architect review of the exact Draft PR head and authorized later test execution are required before any F-ID acceptance. No Main merge or W03 work was started.
