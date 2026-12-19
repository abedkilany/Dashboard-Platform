# W02 F-ID Source Status Matrix

This matrix covers all 66 W02 assignments in D02, D03, D04 and D08. `SOURCE_COMPLETE` describes source implementation only. `PARTIAL`, `BLOCKED` and `NOT_IMPLEMENTED` describe source gaps. **Functional acceptance is NOT ACCEPTED for every row**; authored tests are **NOT RUN** for every row. No status below implies runtime success.

| F-ID | Stage | Source status | Source evidence / outstanding source gap | Functional acceptance | Tests |
|---|---|---|---|---|---|
| F001 | D02 | PARTIAL | Local SQL Server session and query execution path authored; application/native-host composition and clean Windows evidence remain. | NOT ACCEPTED | NOT RUN |
| F002 | D02 | PARTIAL | Network SQL Server path, TLS defaults and constrained certificate consent authored; application/native-host composition and live network/certificate evidence remain. | NOT ACCEPTED | NOT RUN |
| F006 | D02 | PARTIAL | Qualified table/view discovery with current grant checks implemented; production binding and controlled inaccessible-object evidence remain. | NOT ACCEPTED | NOT RUN |
| F007 | D02 | BLOCKED | Preview authorization exists, but current SQL Server host accepts query.read, not preview.read; D03 issuance/registration binding is incomplete. | NOT ACCEPTED | NOT RUN |
| F016 | D02 | PARTIAL | Stable qualified column identities and schema/grant checks are implemented; production binding and provider conformance remain. | NOT ACCEPTED | NOT RUN |
| F017 | D02 | PARTIAL | Typed mapping exists; float/real and other source types remain unsupported or precision constrained. | NOT ACCEPTED | NOT RUN |
| F110 | D02 | PARTIAL | Application principal and provider login identities are separated and session-bound; full application auth composition and runtime cases remain. | NOT ACCEPTED | NOT RUN |
| F111 | D02 | PARTIAL | Grant observation/recheck exists; durable policy and end-to-end current authorization composition are incomplete. | NOT ACCEPTED | NOT RUN |
| F112 | D02 | PARTIAL | TLS and explicit scoped consent path exist; trusted consent composition, durable audit ownership, and distribution evidence remain. | NOT ACCEPTED | NOT RUN |
| F138 | D02 | PARTIAL | Database discovery with source identity and visibility distinctions is implemented; production binding and controlled visibility evidence remain. | NOT ACCEPTED | NOT RUN |
| F139 | D02 | PARTIAL | Actual grant evidence mapping exists; full provider evidence and composition cases remain. | NOT ACCEPTED | NOT RUN |
| F140 | D02 | PARTIAL | Required-operation comparison exists; current policy sequence and production composition remain. | NOT ACCEPTED | NOT RUN |
| F141 | D02 | PARTIAL | Excess grants are reported without granting writes; risk classification evidence remains. | NOT ACCEPTED | NOT RUN |
| F142 | D02 | PARTIAL | Permission revision recheck and session invalidation hooks exist; end-to-end D03 cache/result/D08 lease revocation binding remains. | NOT ACCEPTED | NOT RUN |
| F003 | D03 | PARTIAL | Source-scoped identity and single-source execution exist; production multi-source execution/composition does not. | NOT ACCEPTED | NOT RUN |
| F008 | D03 | PARTIAL | Trusted query-plan issue, reauthorization and bounded B01 frame binding exist; D02 host/application composition and runtime result path remain. | NOT ACCEPTED | NOT RUN |
| F009 | D03 | NOT_IMPLEMENTED | No production isolated local import execution path is present; reader, atomic commit and integration must be implemented. | NOT ACCEPTED | NOT RUN |
| F010 | D03 | PARTIAL | Mixed-source policy gates and authority callbacks exist; durable current privacy/schema authority and production composition remain. | NOT ACCEPTED | NOT RUN |
| F011 | D03 | NOT_IMPLEMENTED | CSV/JSON support exists, but no reviewed bounded OOXML/XLSX reader is present. | NOT ACCEPTED | NOT RUN |
| F012 | D03 | NOT_IMPLEMENTED | Provider hosts/drivers for PostgreSQL, MySQL, MariaDB, Oracle and SQLite are absent; provider selection/licensing/RID are unresolved. | NOT ACCEPTED | NOT RUN |
| F013 | D03 | NOT_IMPLEMENTED | Request policy exists, but production HTTP transport, credential resolution and gateway composition are absent. | NOT ACCEPTED | NOT RUN |
| F113 | D03 | PARTIAL | Source privacy checks and revocation exist; durable policy authority and production query/cache/handoff composition remain. | NOT ACCEPTED | NOT RUN |
| F122 | D03 | SOURCE_COMPLETE | Bounded safe query diagnostics with fixed outcomes are implemented; runtime evidence remains. | NOT ACCEPTED | NOT RUN |
| F123 | D03 | SOURCE_COMPLETE | Monotonic provider-page duration measurement is implemented; runtime budget evidence remains. | NOT ACCEPTED | NOT RUN |
| F124 | D03 | PARTIAL | Semantics-preserving projection folding is implemented; no other pushdown is currently proven through the public fold implementation. | NOT ACCEPTED | NOT RUN |
| F125 | D03 | PARTIAL | Bounded scoped cache and current grant rechecks exist; production callback composition and runtime invalidation evidence remain. | NOT ACCEPTED | NOT RUN |
| F018 | D04 | SOURCE_COMPLETE | Stable-ID column selection and missing-column failures implemented. | NOT ACCEPTED | NOT RUN |
| F019 | D04 | SOURCE_COMPLETE | Stable-ID rename and duplicate alias validation implemented. | NOT ACCEPTED | NOT RUN |
| F020 | D04 | SOURCE_COMPLETE | Typed filters, null behavior and malformed-predicate rejection implemented. | NOT ACCEPTED | NOT RUN |
| F021 | D04 | SOURCE_COMPLETE | Multi-key sorting with explicit null placement implemented. | NOT ACCEPTED | NOT RUN |
| F022 | D04 | SOURCE_COMPLETE | Configured null replacement/removal and type validation implemented. | NOT ACCEPTED | NOT RUN |
| F023 | D04 | PARTIAL | Boolean/number/text/datetime conversions exist; date-only and time-only types, canonical encoding and temporal comparison rules are undefined and rejected. | NOT ACCEPTED | NOT RUN |
| F024 | D04 | SOURCE_COMPLETE | Key-scoped deduplication, deterministic boundaries and error-key rejection implemented. | NOT ACCEPTED | NOT RUN |
| F025 | D04 | SOURCE_COMPLETE | Typed error discovery, safe reasons, examples and bounds implemented. | NOT ACCEPTED | NOT RUN |
| F026 | D04 | SOURCE_COMPLETE | Bounded text split with explicit count/remainder and overflow rejection implemented. | NOT ACCEPTED | NOT RUN |
| F027 | D04 | SOURCE_COMPLETE | Column combine with configured null/type semantics implemented. | NOT ACCEPTED | NOT RUN |
| F028 | D04 | SOURCE_COMPLETE | Declared replacement semantics and matching rules implemented. | NOT ACCEPTED | NOT RUN |
| F029 | D04 | SOURCE_COMPLETE | Typed grouping and aggregate budgets implemented. | NOT ACCEPTED | NOT RUN |
| F030 | D04 | PARTIAL | Bounded typed joins implemented; full join and unsupported M join shapes fail closed. | NOT ACCEPTED | NOT RUN |
| F031 | D04 | SOURCE_COMPLETE | Schema-checked append with row bounds and warnings implemented. | NOT ACCEPTED | NOT RUN |
| F032 | D04 | SOURCE_COMPLETE | Typed pivot/unpivot bounds and declared category order implemented. | NOT ACCEPTED | NOT RUN |
| F033 | D04/D03 | BLOCKED | D04 returns typed `QualityReportResult`, but D03 has no typed registration/storage path; quality schema lacks numeric min/max/average and average precision is unspecified. | NOT ACCEPTED | NOT RUN |
| F034 | D04 | PARTIAL | Persisted transform plan replay checks current identity/revision, but integrated application composition and result registration remain. | NOT ACCEPTED | NOT RUN |
| F035 | D04 | PARTIAL | Bounded M evaluator/compiler implements reviewed forms; the approved full F018–F034 conformance corpus is not implemented, and unsupported syntax remains. | NOT ACCEPTED | NOT RUN |
| F049 | D08 | PARTIAL | Typed currency/formatting and mixed-currency guards implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F071 | D08 | PARTIAL | KPI card value/comparator/status and explicit missing/error states implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F072 | D08 | PARTIAL | Numeric card units and explicit null/missing/error states implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F073 | D08 | PARTIAL | Page-aware table, typed cell errors and stable row selection implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F074 | D08 | PARTIAL | Matrix bounds, currency authorization and incomplete total handling implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F075 | D08 | PARTIAL | Column chart projection and explicit data states implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F076 | D08 | PARTIAL | Bar projection, negative values and bounded geometry implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F077 | D08 | PARTIAL | Date ordering and explicit line gaps implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F078 | D08 | PARTIAL | Pie input validation and explicit empty state implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F079 | D08 | PARTIAL | Donut proportions, legend and zero-total state implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F080 | D08 | PARTIAL | Area axis/baseline and bounded geometry implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F081 | D08 | PARTIAL | Combo series and separate-scale validation implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F082 | D08 | PARTIAL | Gauge bounds/target and accessible summary implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F083 | D08 | PARTIAL | Waterfall partial totals are omitted and completeness is surfaced; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F084 | D08 | PARTIAL | Funnel ordering, missing partial stages and zero-total state implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F085 | D08 | PARTIAL | Scatter null coordinates and bounded geometry implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F086 | D08 | PARTIAL | Treemap nonnegative weights and overflow-safe normalization implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F087 | D08 | BLOCKED | Region geometry source, exact license, dataset version and SHA-256 are unverified; no unapproved asset is used. | NOT ACCEPTED | NOT RUN |
| F088 | D08 | PARTIAL | Bounded decomposition intents preserve typed selection identity; persisted current-spec binding and D09 reauthorization composition remain. | NOT ACCEPTED | NOT RUN |
| F089 | D08 | PARTIAL | Visual payload is declarative/data-only and bounded; trusted persisted spec store and approved extension registration remain. | NOT ACCEPTED | NOT RUN |
| F096 | D08 | PARTIAL | Typed literal conditional rules and masked-error behavior implemented; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |
| F104 | D08 | PARTIAL | Tooltips use bounded typed projected fields and omission summaries; persisted current-spec store binding remains. | NOT ACCEPTED | NOT RUN |

## S04 authored test inventory

All files below contain authored/changed test code and remain NOT RUN. Existing test suites from S01–S03 are retained. The D02/D03 reports enumerate their earlier test paths; the following inventory lists the S04 added or modified test files from the integrated deliveries.

### D04

`engines/transformation_engine/test/advanced/`: `advanced_basic_boundary_cases_test.dart`, `advanced_group_boundary_cases_test.dart`, `advanced_pivot_declared_values_test.dart`, `advanced_pivot_empty_boundary_test.dart`, `advanced_structured_boundary_cases_test.dart`, `operator_protocol_pivot_test.dart`.

`engines/transformation_engine/test/basic/`: `distinct_key_boundary_test.dart`, `predicate_boundary_test.dart`, `quality_profile_boundary_test.dart`, `quality_report_result_test.dart`, `sort_null_order_boundary_test.dart`, `type_conversion_boundary_test.dart`.

`engines/transformation_engine/test/m_language/`: `m_evaluator_failure_test.dart`, `m_evaluator_test.dart`, `m_evaluator_value_test.dart`, `m_group_list_count_test.dart`, `m_nested_join_compiler_test.dart`, `m_nested_join_rejection_test.dart`, `m_parser_test.dart`, `m_profile_evaluator_test.dart`, `m_profile_sequence_evaluator_test.dart`, `m_transform_plan_compiler_conformance_test.dart`, `m_transform_plan_compiler_test.dart`.

`engines/transformation_engine/test/pipeline/`: `default_handler_registration_test.dart`, `m_plan_repository_replay_test.dart`, `quality_report_contract_test.dart`, `structured_pipeline_guardrails_test.dart`, `transform_plan_folding_adapter_test.dart`.

`apps/dashboard/test/features/transformation/`: `d03_input_chain_boundary_test.dart`.

### D08

`engines/visualization_engine/test/advanced/`: `advanced_visual_fixture_projector_test.dart`, `advanced_visual_empty_partial_test.dart`, `advanced_visual_map_tree_test.dart`, `advanced_visual_geometry_test.dart`, `advanced_custom_visual_fixture_test.dart`.

`engines/visualization_engine/test/charts/`: `chart_data_limits_test.dart`, `chart_projection_test.dart`, `chart_validation_test.dart`, `chart_visual_projector_test.dart`.

`engines/visualization_engine/test/format/`: `typed_value_formatter_test.dart`.

`engines/visualization_engine/test/registry/`: `registered_visual_registry_lineage_test.dart`, `registered_visual_registry_test.dart`.

`engines/visualization_engine/test/tabular/`: `error_aware_tabular_projectors_test.dart`, `matrix_projection_test.dart`.

`apps/dashboard/test/features/visuals/`: `advanced_decomposition_intent_test.dart`, `advanced_visual_geometry_test.dart`, `advanced_visual_presentation_state_test.dart`, `advanced_visual_tooltip_text_test.dart`, `chart_geometry_test.dart`, `chart_visual_partial_accessibility_test.dart`, `visual_selection_intent_test.dart`, `visual_matrix_data_test.dart`, `visual_metric_cards_test.dart`, `visual_state_panel_test.dart`, `visual_table_data_test.dart`, `visual_table_source_test.dart`.

S04 diff inventory: 29 D04 test files and 25 D08 test files (54 test files added or changed, including retained suites that D04/D08 edited). Test support sources are described in the stage reports but are not counted as test files.

## Source report references

- D02: `docs/stages/D02/s04/integration/final-report.md`
- D03: `docs/stages/D03/s04/integration/final-report.md`
- D04: `docs/stages/D04/s04/integration/final-report.md`
- D08: `docs/stages/D08/s04/integration-report.md`
- Acceptance definitions: `docs/g0/05_ACCEPTANCE_MATRIX.md`
