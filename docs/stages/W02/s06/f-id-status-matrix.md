# W02 / S06 F-ID Source Status Matrix

This matrix covers all 66 W02 assignments in D02, D03, D04 and D08, incorporating the S05 carry-forward and S06 source evidence. `SOURCE_COMPLETE` describes source implementation only. `PARTIAL`, `BLOCKED` and `NOT_IMPLEMENTED` describe source gaps. **Functional acceptance is NOT ACCEPTED for every row**; authored tests are **NOT RUN** for every row. No status below implies runtime success.

| F-ID | Stage | Source status | Source evidence / outstanding source gap | Functional acceptance | Tests |
|---|---|---|---|---|---|
| F001 | D02 | PARTIAL | Local SQL Server session and query execution path authored; application/native-host composition and clean Windows evidence remain. | NOT ACCEPTED | NOT RUN |
| F002 | D02 | PARTIAL | Network SQL Server path, TLS defaults and constrained certificate consent authored; application/native-host composition and live network/certificate evidence remain. | NOT ACCEPTED | NOT RUN |
| F006 | D02 | PARTIAL | Qualified table/view discovery with current grant checks implemented; production binding and controlled inaccessible-object evidence remain. | NOT ACCEPTED | NOT RUN |
| F007 | D02 | PARTIAL | Review correction: preview.read and host preview parsing are implemented and the D02/D03 service path is composed inside SqlServerW02Composition; preview executes exactly one bounded page. No application-root callsite instantiates that composition yet, so true app binding remains. | NOT ACCEPTED | NOT RUN |
| F016 | D02 | PARTIAL | Stable qualified column identities and schema/grant checks are implemented; production binding and provider conformance remain. | NOT ACCEPTED | NOT RUN |
| F017 | D02 | PARTIAL | Typed mapping exists; float/real and other source types remain unsupported or precision constrained. | NOT ACCEPTED | NOT RUN |
| F110 | D02 | PARTIAL | Application principal and provider login identities are separated and session-bound; full application auth composition and runtime cases remain. | NOT ACCEPTED | NOT RUN |
| F111 | D02 | PARTIAL | Grant observation/recheck exists; durable policy and end-to-end current authorization composition are incomplete. | NOT ACCEPTED | NOT RUN |
| F112 | D02 | PARTIAL | TLS and explicit scoped consent path exist; trusted consent composition, durable audit ownership, and distribution evidence remain. | NOT ACCEPTED | NOT RUN |
| F138 | D02 | PARTIAL | Database discovery with source identity and visibility distinctions is implemented; production binding and controlled visibility evidence remain. | NOT ACCEPTED | NOT RUN |
| F139 | D02 | PARTIAL | Actual grant evidence mapping exists; full provider evidence and composition cases remain. | NOT ACCEPTED | NOT RUN |
| F140 | D02 | PARTIAL | Required-operation comparison exists; current policy sequence and production composition remain. | NOT ACCEPTED | NOT RUN |
| F141 | D02 | PARTIAL | Excess grants are reported without granting writes; risk classification evidence remains. | NOT ACCEPTED | NOT RUN |
| F142 | D02 | PARTIAL | Permission invalidation fan-out is implemented for SQL sessions, plans, previews, D03 results and cache; visual leases observe result revocations. The W02 composition factory still has no application-root callsite, so integrated runtime composition remains. | NOT ACCEPTED | NOT RUN |
| F003 | D03 | PARTIAL | Source-scoped identity and single-source execution exist; production multi-source execution/composition does not. | NOT ACCEPTED | NOT RUN |
| F008 | D03 | PARTIAL | Trusted query-plan issue, reauthorization and bounded B01 frame binding exist; D02 host/application composition and runtime result path remain. | NOT ACCEPTED | NOT RUN |
| F009 | D03 | PARTIAL | Dedicated local SQLite import store, atomic imports and typed datasets are authored. Host key provisioning, production import registration and unified authorized query binding remain. | NOT ACCEPTED | NOT RUN |
| F010 | D03 | PARTIAL | Mixed-source policy gates and authority callbacks exist; durable current privacy/schema authority and production composition remain. | NOT ACCEPTED | NOT RUN |
| F011 | D03 | PARTIAL | Native picker and bounded CSV/JSON/XLSX readers are authored. Production import binding and full controlled compatibility evidence remain. | NOT ACCEPTED | NOT RUN |
| F012 | D03 | PARTIAL | Source-only bounded provider sampling for PostgreSQL, MySQL, MariaDB and Oracle is authored with locked dependencies. Provider catalog/continuation, installation, permissions, Oracle redistribution approval and runtime evidence remain. | NOT ACCEPTED | NOT RUN |
| F013 | D03 | PARTIAL | Durable API route policy, credential and privacy rechecks, bounded bearer GET pagination, and production HTTPS transport are authored. Authenticated product entry flow, provider integration and live fixture evidence remain. | NOT ACCEPTED | NOT RUN |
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
| F023 | D04 | SOURCE_COMPLETE | Distinct DateOnlyValue (YYYY-MM-DD) and TimeOnlyValue (up to 9 fractional digits) preserve timezone-free semantics across conversion, comparison, M type coercion, codecs, budgets and visual formatting; SQL Server native time precision remains bounded to its 7-digit source precision. | NOT ACCEPTED | NOT RUN |
| F024 | D04 | SOURCE_COMPLETE | Key-scoped deduplication, deterministic boundaries and error-key rejection implemented. | NOT ACCEPTED | NOT RUN |
| F025 | D04 | SOURCE_COMPLETE | Typed error discovery, safe reasons, examples and bounds implemented. | NOT ACCEPTED | NOT RUN |
| F026 | D04 | SOURCE_COMPLETE | Bounded text split with explicit count/remainder and overflow rejection implemented. | NOT ACCEPTED | NOT RUN |
| F027 | D04 | SOURCE_COMPLETE | Column combine with configured null/type semantics implemented. | NOT ACCEPTED | NOT RUN |
| F028 | D04 | SOURCE_COMPLETE | Declared replacement semantics and matching rules implemented. | NOT ACCEPTED | NOT RUN |
| F029 | D04 | SOURCE_COMPLETE | Typed grouping and aggregate budgets implemented. | NOT ACCEPTED | NOT RUN |
| F030 | D04 | PARTIAL | Bounded typed joins implemented; full join and unsupported M join shapes fail closed. | NOT ACCEPTED | NOT RUN |
| F031 | D04 | SOURCE_COMPLETE | Schema-checked append with row bounds and warnings implemented. | NOT ACCEPTED | NOT RUN |
| F032 | D04 | SOURCE_COMPLETE | Typed pivot/unpivot bounds and declared category order implemented. | NOT ACCEPTED | NOT RUN |
| F033 | D04/D03 | SOURCE_COMPLETE | D04 computes total/valid/null/error/distinct and exact numeric min/max/mean (18 decimal places, round-half-even); D03 RegisteredQualityReports registers QualityReportResult separately from QueryBatch, revalidates parent authority/lineage/current transform revision on publication and read, and clears reports on permission invalidation. | NOT ACCEPTED | NOT RUN |
| F034 | D04 | PARTIAL | Persisted transform plan replay checks current identity/revision, but integrated application composition and result registration remain. | NOT ACCEPTED | NOT RUN |
| F035 | D04 | PARTIAL | Bounded M evaluator/compiler implements reviewed forms; the approved full F018–F034 conformance corpus is not implemented, and unsupported syntax remains. | NOT ACCEPTED | NOT RUN |
| F049 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F071 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F072 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F073 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F074 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F075 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F076 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F077 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F078 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F079 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F080 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F081 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F082 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F083 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F084 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F085 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F086 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F087 | D08 | PARTIAL | Natural Earth 5.1.1 geometry, checksum, attribution and reproducible generation are recorded. Production host loading and controlled render fixtures remain. | NOT ACCEPTED | NOT RUN |
| F088 | D08 | PARTIAL | Bounded decomposition intents preserve typed selection identity and current-spec store injection is authored; app-root binding and D09 reauthorization/application composition remain. | NOT ACCEPTED | NOT RUN |
| F089 | D08 | PARTIAL | Visual payload is declarative/data-only and bounded; project-backed spec persistence is implemented but app-root binding and approved extension registration remain. | NOT ACCEPTED | NOT RUN |
| F096 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |
| F104 | D08 | PARTIAL | Typed projector and bounded lineage are implemented. A durable project-backed, revisioned VisualSpec store with scoped authorization and CAS is now available and injected into the W02 composition factory; no application-root callsite yet binds it. | NOT ACCEPTED | NOT RUN |

## S06 source totals and verification

The 66 unique F-IDs total **17 SOURCE_COMPLETE and 49 PARTIAL**. S06 updates
F012 with bounded read paths for the named provider families and F087 with
verified Natural Earth asset provenance and geometry. Remaining composition,
production binding and evidence gaps keep both PARTIAL. These source counts do
not promote functional acceptance or test status.

At source-and-fixture SHA
`9ce1babbc683f3cb35ea4a03bef35a5e9d35dd0b`, Flutter 3.50.3 / Dart 3.14.3
analysis, formatting, dependency resolution and the engine-boundary guard
passed as recorded in the [S06 report](closure-report.md). On report head
`b818ac7342d6bf964110f66a74dd4f7ade30cd61`, Flutter analysis returned no
issues, formatting checked 435 files with zero changes, and
`git diff --check f0a38d2bdb4aec80700af4ced7efdcdfc5ae7e8c...HEAD` passed.
Tests, builds, application launches, provider connections and workflows were
not run.

## Carried-forward authored test inventory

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

## W02/S04 owner-authorized remediation test additions

All below are authored test source and remain **NOT RUN**:

- `engines/transformation_engine/test/basic/quality_profile_boundary_test.dart` — exact numeric extrema/average, null/error exclusion, empty numeric set and valid/total counts.
- `engines/transformation_engine/test/basic/type_conversion_boundary_test.dart` — strict civil-date/time conversions, 9-digit precision, validation, comparison and timezone independence.
- `engines/query_engine/test/registered_query_results_test.dart` — typed F033 registration, current-parent revalidation and principal isolation.
- `engines/visualization_engine/test/registry/project_visual_spec_store_test.dart` — project/user/role isolation, typed round-trip, per-visual CAS, tombstone and monotonic revision.
- `engines/visualization_engine/test/format/typed_value_formatter_test.dart` — date-only formatting without timezone conversion.
- `connectors/sql_server/test/connection/sql_server_execute_temporal_codec_test.dart` — date/time tagged values and invalid timezone/precision rejection.
- `engines/transformation_engine/test/advanced/basic_advanced_transformations_test.dart`, `group_join_advanced_transformations_test.dart`, `pivot_advanced_transformations_test.dart` — exhaustive typed-value test descriptions for the new civil date/time values.
- `engines/transformation_engine/test/m_language/m_profile_evaluator_test_support.dart` and `test/pipeline/quality_report_contract_test.dart` — explicit valid-count fixtures and contract construction.
- Provider parameter policy source tests in PostgreSQL, MySQL, MariaDB and SQLite — date-only and time-only typed parameters.

These additions do not change the baseline S04 inventory above; no test command was executed.
