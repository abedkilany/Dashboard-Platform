# D08/S02 W1 handoff

## Scope and F-ID mapping

- **F049, F071:** Reuse the existing locale-aware format callbacks and accessible table/card presentation. The table renderer now accepts only the authorized visual envelope and validates its v1 table DTO before display: `apps/dashboard/lib/features/visuals/tabular/visual_table.dart`, `visual_table_data.dart`, `visual_table_source.dart`.
- **F072:** Matrix DTO shape, exact bounded aggregation, currency code binding checks, all-null currency handling, mixed-currency rejection, decimal bounds, and no exact totals from partial or continued batches: `engines/visualization_engine/lib/src/tabular/matrix_projection.dart`, `matrix_aggregation.dart`, `tabular_visual_projectors.dart`; app validation/rendering is in `apps/dashboard/lib/features/visuals/tabular/visual_matrix_data.dart` and `visual_matrix_table.dart`.
- **F073:** Exact first-match typed conditional rules, bounded rule sets, and literal colors only: `engines/visualization_engine/lib/src/tabular/conditional_rule_parser.dart`, `conditional_values.dart`, `conditional_rule_set.dart`; app resolution is in `apps/dashboard/lib/features/visuals/tabular/conditional_cell_style_resolver.dart` and `visual_cell_style.dart`.
- **F074:** Matrix formatting continues through the existing formatter/format configuration. `currencyCodeColumnId` is read only when the authorized currency-sum binding is present; empty currency totals remain null, and mixed/mismatched currencies fail closed.
- **F096:** The renderer uses W3's `AuthorizedVisualView` gate and consumes `AuthorizedVisualData`; the W1 projector returns `VisualData` only and does not assert authorization or freshness.

## Authored test sources (NOT RUN)

- `engines/visualization_engine/test/tabular/matrix_projection_test.dart`: unauthorized currency binding, all-null currency, mixed/mismatched currency, partial and continuation rejection, canonical decimal bounds, and matrix DTO fields.
- `engines/visualization_engine/test/tabular/table_projection_test.dart`: visible bound columns only and explicit partial/capped states.
- `engines/visualization_engine/test/tabular/conditional_rule_set_test.dart`: decimal threshold/value bounds.
- `engines/visualization_engine/test/tabular/tabular_visual_projectors_test.dart`: table allowlisted DTO, matrix complete DTO, and partial matrix failure.
- `apps/dashboard/test/features/visuals/tabular/visual_matrix_data_test.dart`, `visual_table_data_test.dart`: strict DTO parsing and rejection cases.
- `apps/dashboard/test/features/visuals/tabular/conditional_cell_style_resolver_test.dart`: typed first-match thresholds, nulls, bound columns, maximum rules, literal color validation, and decimal bounds.

Widget accessibility assertions were not authored: the app has no `flutter_test` dependency, and the approved S02 rules prohibit dependency changes/bypasses. Existing accessible table semantics were retained behind the authorization gate. Flutter/Dart/.NET SDKs are unavailable in this Cloud environment, so tests, analyzer, formatter, and builds are NOT RUN.

## Remaining integration

The renderer now imports the W3 public app authorization wrapper, and `TabularVisualProjectors` is intended to be exported by W3's visualization-engine barrel for adapter composition. W3 owns both paths; manager integration must confirm those files are merged before evaluating the combined branch. This worker did not run tests or static analysis.

Implementation commit: `1dba8ebc5b29ed29b3dda58fe92479ac87b656d6`.

The final branch head and ownership-guard evidence will be recorded in the manager's Issue #1 checkpoint.
