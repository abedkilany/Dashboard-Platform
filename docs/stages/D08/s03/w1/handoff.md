# D08/S03 W1 handoff — source and authored tests only

## Scope and ownership

W1 owns F049, F071–F074 and F096 from the frozen S03 manifest M. This continuation adds an error-aware tabular projection helper over already-resolved R2 result-page leases, bounded page concatenation, default table/matrix projector registrations for the W3 adapter, and visible accessible cell-error markers. It does not resolve, issue, authorize, or revalidate query references. No production D03 adapter was available in this lane; composition remains for W3/architect serial integration.

## F-ID / AC evidence

- **F049, F071 — table output and bounded paging:** `engines/visualization_engine/lib/src/tabular/error_aware_tabular_projectors.dart` accepts 1–256 R2 `ResultPageLease` pages, enforces common project/principal/role/model and database schema provenance, matching columns, a combined 2 MiB budget and 1,000 output rows. It requires explicit `allPagesResolved` plus a cursor chain ending in a complete page before marking a table complete. Excess rows yield `partial` and `wasCapped`; error issues retain safe row/column/code tuples. `apps/dashboard/lib/features/visuals/tabular/visual_table_data.dart` parses bounded issues and requires masked nulls. `visual_table_source.dart` distinguishes those cells with a safe-code tooltip, icon and screen-reader label; ordinary null cells retain existing rendering. `visual_table.dart` announces the issue count.
- **F072, F074 — matrix projection and totals:** clean complete page chains use the existing `TabularVisualProjectors.matrix` and exact aggregation/currency checks. Incomplete/capped chains or any masked issue return a blank partial DTO without totals; `visual_matrix_table.dart` reports that totals are unavailable and gives the bounded error count. `visual_matrix_data.dart` rejects error-bearing complete matrices.
- **F073 — conditional style rules:** existing typed first-match, bounded literal style implementation remains unchanged at `engines/visualization_engine/lib/src/tabular/conditional_rule_set.dart` and `apps/dashboard/lib/features/visuals/tabular/conditional_cell_style_resolver.dart`.
- **F096 — registration seam:** `TabularVisualProjectors.defaultProjectors` exposes an immutable `table`/`matrix` map with the existing `(VisualSpec, QueryBatch) -> EngineResult<VisualData>` signature for `AuthorizedVisualizationAdapter.withAdvancedVisuals(additionalProjectors: ...)`. Registry authorization/revalidation remains W3-owned. The page-aware helper is in the engine `src` tree; W3 must export and wire it through the R2 port if the live registry gains page resolution. Until then, it is not a production integration claim.

## Added/updated source files

- `engines/visualization_engine/lib/src/tabular/error_aware_tabular_projectors.dart`
- `engines/visualization_engine/lib/src/tabular/tabular_visual_projectors.dart`
- `apps/dashboard/lib/features/visuals/tabular/visual_table_data.dart`
- `apps/dashboard/lib/features/visuals/tabular/visual_table_source.dart`
- `apps/dashboard/lib/features/visuals/tabular/visual_table.dart`
- `apps/dashboard/lib/features/visuals/tabular/visual_matrix_data.dart`
- `apps/dashboard/lib/features/visuals/tabular/visual_matrix_table.dart`

## Authored test sources — NOT RUN

- `engines/visualization_engine/test/tabular/error_aware_tabular_projectors_test.dart`: default table/matrix registration; complete two-page cursor chain with masked issue propagation; unresolved page state; 1,000-row cap behavior; matrix errors suppress all totals.
- `apps/dashboard/test/features/visuals/tabular/visual_table_data_test.dart`: accepts safe masked issues; rejects issue metadata on a non-null cell.
- `apps/dashboard/test/features/visuals/tabular/visual_table_error_cells_test.dart`: explicit conversion issue renders a code-specific tooltip and accessible marker; ordinary null remains unmarked.
- `apps/dashboard/test/features/visuals/tabular/visual_matrix_data_test.dart`: complete matrices reject issue provenance.

Tests, builds, app execution, database/provider access, dependency restore, formatters and analyzers are **NOT RUN**. No static pass is claimed.

## Integration gaps

- `ErrorAwareQueryResultsPort` exposes result-page lease resolution, but the existing W3 `AuthorizedVisualizationAdapter` still accepts the raw single-page `AuthorizedQueryResultsPort`. W3/architect serial work must wire page leases and call `ErrorAwareTabularProjectors`, revalidate every ref before publish/render, and export the helper from the visualization-engine barrel (owned by W3).
- Authored lease fixtures establish projection DTO behavior only; they do not prove live authority, paging cursor linkage, revocation behavior or inter-module operation.
- This work does not close F-ID acceptance. The candidate remains partial pending owned-lane review, W3 integration, static verification authorization, and stage architect acceptance.
