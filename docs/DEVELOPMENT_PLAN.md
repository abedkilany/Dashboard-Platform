# Development Plan D01–D10 — proposed V1.0

Status: proposed for owner review; G0 remains OPEN. This document allocates the full approved functional baseline without changing IDs, priorities or engine ownership. [Engineering Governance](ENGINEERING_GOVERNANCE.md) is binding. No coding, builds, application execution or tests are authorized. Source data read-only; greenfield Flutter/Dart; Windows first; all six platforms remain architectural targets. No migration of old code.

## Delivery sequence

**Scheduling revision V2.0:** [Parallel Execution and Code Maintainability](PARALLEL_EXECUTION.md) proposes five conditional waves with up to four concurrent cloud managers. It supersedes the serial entry/prerequisite schedule below for planning purposes; all F-ID and worker-lane allocations remain unchanged. Contract-readiness, exact file ownership and wave integration gates must be finalized in G0. No parallel start without those gates.

| Stage | Scope | Primary F-IDs | Count | Prerequisites |
|---|---|---|---:|---|
| D01 | Foundation, project storage and connection profiles | F004–F005, F014–F015; F118; F129–F130, F137 | 8 | G0 |
| D02 | SQL Server, catalog and effective permissions | F001–F002, F110, F112; F006–F007, F016–F017, F138; F111, F139–F142 | 14 | D01 |
| D03 | Multi-source connectivity and query execution | F012; F003, F011, F013, F113; F008–F010, F122–F125 | 12 | D01–D02 |
| D04 | Data preparation and transformation | F018–F025, F033; F026–F032; F034–F035 | 18 | D01–D03 |
| D05 | Semantic model, relationships and row security | F036–F045; F046–F048, F052; F114–F116 | 17 | D01–D04 |
| D06 | KPI definitions and calculation engine | F053–F055, F143; F050–F051, F056–F062, F068; F063–F067, F069–F070 | 21 | D01–D05 |
| D07 | KPI mapping, validation and refresh lifecycle | F144–F146; F147–F149, F131; F119–F120, F126–F128 | 12 | D01–D06 |
| D08 | Visualization engine and visual components | F049, F071–F074, F096; F075–F082; F083–F089, F104 | 22 | D01–D07 |
| D09 | Dashboard designer, filters and reusable reports | F090–F095, F107, F132; F097–F103; F105–F106, F108–F109, F133–F134 | 21 | D01–D08 |
| D10 | Integrated application, export, performance and delivery readiness | F117, F135–F136; F150; F121 | 5 | D01–D09 |
| Total | | F001–F150 | 150 | |

Each requirement has one primary delivery stage and one proposed worker lane. Supporting work and integration may cross stages through reviewed contracts; earlier foundations are not represented as runtime proof of later integration. No ID is silently deferred. Stage count is not an effort estimate.

## Work packages and exit conditions

### D01 — Foundation, project storage and connection profiles

Entry: G0 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Core contracts, workspace and profile lifecycle | F004, F005, F014, F015 |
| W2 | Security vault and platform adapters | F118 |
| W3 | Project persistence and connection interchange | F129, F130, F137 |

Stage deliverable: Workspace, pinned SDK/config, public contracts, platform capability adapters, shared design/localization foundation, project store and vault; profile changes invalidate sessions and dependent bindings through defined events. Fixture-based port tests written. Define read-only policy and policy hooks now. PBIDS compatibility requires G0 specification; no credential export.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D02 — SQL Server, catalog and effective permissions

Entry: D01 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | SQL Server connection, authentication and transport | F001, F002, F110, F112 |
| W2 | Catalog, preview and metadata screens | F006, F007, F016, F017, F138 |
| W3 | Permission engine, grant policy and audit screen | F111, F139, F140, F141, F142 |

Stage deliverable: Bundled Windows connection path, safe metadata and bounded preview, permission report distinguishing granted/denied/unknown and excess privileges. No source write probes. Source capability/auth contracts reused for later adapters; connection and database selection screens authored. Write real-source integration tests using controlled fixtures; do not connect to production or execute tests.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D03 — Multi-source connectivity and query execution

Entry: D01–D02 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Relational connectors beyond SQL Server | F012 |
| W2 | File/API connectors, multi-source profiles and privacy | F003, F011, F013, F113 |
| W3 | Read-only query, import/composite modes, cache and diagnostics | F008, F009, F010, F122, F123, F124, F125 |

Stage deliverable: Implement all approved source types (PostgreSQL, MySQL, MariaDB, Oracle, SQLite, Excel, CSV, JSON, Web/API), gateway protocol and platform-specific paths per G0 capability matrix. Implement typed query plan, read-only validation and dialects, parameter binding, limits/cancellation, source isolation, import/composite storage and cache scope. Do not claim browser direct TCP or uniform platform support. Later stages add semantic plans/RLS via frozen ports. Write adapter, dialect, security and query tests.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D04 — Data preparation and transformation

Entry: D01–D03 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Projection, rename, filter, sort, null, type, dedup and quality | F018, F019, F020, F021, F022, F023, F024, F025, F033 |
| W2 | Split/merge/replace, group, joins, append and pivot | F026, F027, F028, F029, F030, F031, F032 |
| W3 | Transform pipeline persistence and M-language editing | F034, F035 |

Stage deliverable: Typed reproducible transformations, validation, execution/pushdown through D03 contracts, preview/error UX and step history. M compatibility and supported grammar/functions explicitly frozen in G0; no fake M editor. Write transform, null, join, type and compatibility tests.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D05 — Semantic model, relationships and row security

Entry: D01–D04 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Model graph and relationship semantics | F036, F037, F038, F039, F040, F041, F042, F043, F044, F045 |
| W2 | Visibility, hierarchies, date tables and fact/dimension modeling | F046, F047, F048, F052 |
| W3 | Roles, RLS and role preview | F114, F115, F116 |

Stage deliverable: Model and relationship editor, validation of cardinality, ambiguity and fanout, date semantics and security propagation. Enforce RLS through D03 query/cache ports before protected results are consumed; deny by default when enforcement is unavailable. Write model and negative authorization tests.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D06 — KPI definitions and calculation engine

Entry: D01–D05 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Metric editor, quick measures, metric library and expression semantics | F053, F054, F055, F143 |
| W2 | Calculated columns/tables, aggregations, conditions and dependency evaluation | F050, F051, F056, F057, F058, F059, F060, F061, F062, F068 |
| W3 | Time intelligence, ranking, calculation groups and DAX | F063, F064, F065, F066, F067, F069, F070 |

Stage deliverable: Typed metric definitions, dependency graph, compiler/evaluator, aggregation and filter context, date/fiscal semantics and sector library. DAX compatibility (grammar, functions and semantics) frozen in G0; no claim of unsupported compatibility. Worker lanes share the frozen expression AST/evaluator contracts; independent source ownership. Write reference dataset and negative tests.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D07 — KPI mapping, validation and refresh lifecycle

Entry: D01–D06 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | KPI-first selection, required inputs and mapping suggestions | F144, F145, F146 |
| W2 | Mapping verification, incomplete bindings, schema impact and model persistence | F147, F148, F149, F131 |
| W3 | Refresh, incremental policies and model optimization | F119, F120, F126, F127, F128 |

Stage deliverable: KPI selection before mapping, explicit mappings with validated types/grain/relations, reference totals, missing/drift state, persisted revisions. Refresh scheduling and bounded policy, cache invalidation and schema-change events; no fabricated validation success. Implement feature screens and write end-to-end workflow/refresh test definitions.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D08 — Visualization engine and visual components

Entry: D01–D07 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Cards, tables, matrix, field/currency format and conditional formatting | F049, F071, F072, F073, F074, F096 |
| W2 | Cartesian, pie/donut, area, combo and gauge charts | F075, F076, F077, F078, F079, F080, F081, F082 |
| W3 | Advanced visuals, geographic maps, safe custom visuals and tooltips | F083, F084, F085, F086, F087, F088, F089, F104 |

Stage deliverable: Shared visual registry, result/format contracts, error/empty/loading states and accessible widget components. Custom visual execution must follow frozen sandbox/extension security decision, geographic data/provider policy and licensing. All chart types authored with representative fixture tests; no UI execution.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D09 — Dashboard designer, filters and reusable reports

Entry: D01–D08 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Pages, drag/resize, alignment, styling, themes, duplication and layout persistence | F090, F091, F092, F093, F094, F095, F107, F132 |
| W2 | Filter scopes, slicers, cross-filter and drill navigation | F097, F098, F099, F100, F101, F102, F103 |
| W3 | Bookmarks, navigation, accessibility, responsive layout and template interchange | F105, F106, F108, F109, F133, F134 |

Stage deliverable: Designer/viewer with saved layouts, scoped filter context connected to semantic query plans, navigation, reusable templates, keyboard and responsive behavior. No source access from widgets. Write widget, state, persistence and interaction tests.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

### D10 — Integrated application, export, performance and delivery readiness

Entry: D01–D09 accepted; applicable G0 contracts and exact allowed paths frozen. Pin current GitHub main commit in assignment.

| Lane | Responsibility | Primary IDs |
|---|---|---|
| W1 | Export policy and authorized PDF/CSV | F117, F135, F136 |
| W2 | Integrated six-stage setup and application composition | F150 |
| W3 | Visual performance instrumentation, platform/release integration | F121 |

Stage deliverable: Integrate every earlier feature screen into six-stage wizard with recovery, permissions, navigation and dependency invalidation. Enforce export authorization end-to-end, sanitized diagnostic/performance reporting, finalize localization/update engines, platform adapters and packaging source/config. Prepare complete test inventory and regression workflows with execution disabled in Part A. No builds, tests or practical app execution; independent static review and coverage reconciliation only.

Review: all assigned code and test sources present; analyzer evidence recorded; public contracts respected; integration/source inspection and traceability complete. The architect approves or returns defects under governance. Tests remain NOT RUN.

## Staffing and scheduling

The lanes above define a maximum of three worker scopes, not a mandatory headcount. The manager may combine lanes under one or two workers if practical; one manager only, never more than three workers, Luna 6 High for all. No manager coding. Fresh manager conversation and workers per stage. A session is at most 180 minutes including the final 15 minutes for integration and reporting. Large stages (especially multi-source adapters, M/DAX, advanced visuals) may require multiple fresh sessions; no stage is guaranteed to finish in one session. The deadline is a hard session cap, not an instruction to truncate scope. Stop and checkpoint on GitHub before the deadline; resume unfinished work in a fresh conversation. No dependent stage before its required gate is accepted; independent parallel stages follow the V2.0 wave plan, subject to G0 validation. Do not run tests during D01–D10; static analysis allowed.

## G0 prerequisites and unresolved engineering decisions

Before coding: freeze source/platform matrix and packaging constraints; exact M/DAX/PBIDS compatibility; gateway/native adapter and library/license choices; API signatures, dependency DAG, physical storage and security model; UI wireframes; per-function acceptance and test IDs; exact worker file boundaries; branch/CI enforcement. Source-stage allocations do not replace these specifications. Where an adapter/library or format cannot meet requirements, raise explicit G0 decision; do not substitute or remove scope. The 21-engine and 10-team structure remains the logical ownership model, while D01–D10 define temporal execution order.

## Full traceability ledger — initial planning state

All requirements below are copied verbatim from the approved functional inventory. Status is PLANNED / NOT RUN for all rows, not implementation or verification evidence. Test IDs, file paths, concrete acceptance and evidence will be added during G0 before work packages are authorized.

| ID | Priority | Function | Stage | Worker lane | Status |
|---|---|---|---|---|---|
| F001 | P1 | الاتصال بـ SQL Server محلياً | D02 | W1 | PLANNED / NOT RUN |
| F002 | P1 | الاتصال بـ SQL Server عبر الشبكة | D02 | W1 | PLANNED / NOT RUN |
| F003 | P1 | الاتصال بعدة مصادر بيانات | D03 | W2 | PLANNED / NOT RUN |
| F004 | P1 | إدارة إعدادات الاتصال | D01 | W1 | PLANNED / NOT RUN |
| F005 | P1 | إدارة بيانات المصادقة | D01 | W1 | PLANNED / NOT RUN |
| F006 | P1 | اكتشاف الجداول وواجهات Views | D02 | W2 | PLANNED / NOT RUN |
| F007 | P1 | معاينة البيانات | D02 | W2 | PLANNED / NOT RUN |
| F008 | P1 | DirectQuery — الاستعلام المباشر | D03 | W3 | PLANNED / NOT RUN |
| F009 | P2 | Import — استيراد البيانات محلياً | D03 | W3 | PLANNED / NOT RUN |
| F010 | P3 | Composite Models — الدمج بين أوضاع الاتصال | D03 | W3 | PLANNED / NOT RUN |
| F011 | P2 | الاتصال بملفات Excel وCSV وJSON | D03 | W2 | PLANNED / NOT RUN |
| F012 | P2 | الاتصال بـ PostgreSQL وMySQL وغيرها | D03 | W1 | PLANNED / NOT RUN |
| F013 | P3 | الاتصال بمصادر Web وAPI | D03 | W2 | PLANNED / NOT RUN |
| F014 | P1 | تغيير مصدر البيانات | D01 | W1 | PLANNED / NOT RUN |
| F015 | P2 | إعداد معاملات الاتصال Parameters | D01 | W1 | PLANNED / NOT RUN |
| F016 | P1 | اكتشاف أسماء الأعمدة | D02 | W2 | PLANNED / NOT RUN |
| F017 | P1 | اكتشاف أنواع البيانات | D02 | W2 | PLANNED / NOT RUN |
| F018 | P1 | تحديد الأعمدة المطلوبة | D04 | W1 | PLANNED / NOT RUN |
| F019 | P1 | إعادة تسمية الأعمدة ضمن النموذج | D04 | W1 | PLANNED / NOT RUN |
| F020 | P1 | تصفية السجلات | D04 | W1 | PLANNED / NOT RUN |
| F021 | P1 | فرز البيانات | D04 | W1 | PLANNED / NOT RUN |
| F022 | P1 | معالجة القيم الفارغة | D04 | W1 | PLANNED / NOT RUN |
| F023 | P1 | تحويل أنواع البيانات | D04 | W1 | PLANNED / NOT RUN |
| F024 | P2 | إزالة التكرار | D04 | W1 | PLANNED / NOT RUN |
| F025 | P1 | اكتشاف أخطاء البيانات | D04 | W1 | PLANNED / NOT RUN |
| F026 | P2 | تقسيم الأعمدة | D04 | W2 | PLANNED / NOT RUN |
| F027 | P2 | دمج الأعمدة | D04 | W2 | PLANNED / NOT RUN |
| F028 | P2 | استبدال القيم | D04 | W2 | PLANNED / NOT RUN |
| F029 | P1 | تجميع البيانات Group By | D04 | W2 | PLANNED / NOT RUN |
| F030 | P1 | دمج الجداول Merge | D04 | W2 | PLANNED / NOT RUN |
| F031 | P2 | إلحاق الجداول Append | D04 | W2 | PLANNED / NOT RUN |
| F032 | P3 | Pivot وUnpivot | D04 | W2 | PLANNED / NOT RUN |
| F033 | P2 | تحليل جودة البيانات وتوزيعها | D04 | W1 | PLANNED / NOT RUN |
| F034 | P2 | حفظ خطوات معالجة البيانات | D04 | W3 | PLANNED / NOT RUN |
| F035 | P3 | تحرير الاستعلامات بلغة M | D04 | W3 | PLANNED / NOT RUN |
| F036 | P1 | إنشاء نموذج بيانات موحد | D05 | W1 | PLANNED / NOT RUN |
| F037 | P1 | عرض الجداول والعلاقات بصرياً | D05 | W1 | PLANNED / NOT RUN |
| F038 | P1 | الاكتشاف التلقائي للعلاقات | D05 | W1 | PLANNED / NOT RUN |
| F039 | P1 | إنشاء العلاقات يدوياً | D05 | W1 | PLANNED / NOT RUN |
| F040 | P1 | علاقات One-to-One | D05 | W1 | PLANNED / NOT RUN |
| F041 | P1 | علاقات One-to-Many | D05 | W1 | PLANNED / NOT RUN |
| F042 | P2 | علاقات Many-to-Many | D05 | W1 | PLANNED / NOT RUN |
| F043 | P1 | تحديد اتجاه الفلترة بين الجداول | D05 | W1 | PLANNED / NOT RUN |
| F044 | P2 | العلاقات النشطة وغير النشطة | D05 | W1 | PLANNED / NOT RUN |
| F045 | P1 | تعديل العلاقات وحذفها من النموذج | D05 | W1 | PLANNED / NOT RUN |
| F046 | P1 | إخفاء الجداول والأعمدة غير الضرورية | D05 | W2 | PLANNED / NOT RUN |
| F047 | P2 | إنشاء التسلسل الهرمي Hierarchies | D05 | W2 | PLANNED / NOT RUN |
| F048 | P1 | إنشاء جداول التواريخ | D05 | W2 | PLANNED / NOT RUN |
| F049 | P1 | تحديد تنسيق الحقول والعملات | D08 | W1 | PLANNED / NOT RUN |
| F050 | P2 | إنشاء Calculated Columns | D06 | W2 | PLANNED / NOT RUN |
| F051 | P2 | إنشاء Calculated Tables | D06 | W2 | PLANNED / NOT RUN |
| F052 | P1 | تنظيم جداول الحقائق والأبعاد | D05 | W2 | PLANNED / NOT RUN |
| F053 | P1 | إنشاء مؤشرات Measures | D06 | W1 | PLANNED / NOT RUN |
| F054 | P1 | الحسابات الجاهزة Quick Measures | D06 | W1 | PLANNED / NOT RUN |
| F055 | P1 | إنشاء معادلات مخصصة | D06 | W1 | PLANNED / NOT RUN |
| F056 | P1 | المجموع SUM | D06 | W2 | PLANNED / NOT RUN |
| F057 | P1 | المتوسط AVERAGE | D06 | W2 | PLANNED / NOT RUN |
| F058 | P1 | العد COUNT | D06 | W2 | PLANNED / NOT RUN |
| F059 | P1 | العد الفريد DISTINCT COUNT | D06 | W2 | PLANNED / NOT RUN |
| F060 | P1 | الحد الأدنى والأقصى | D06 | W2 | PLANNED / NOT RUN |
| F061 | P1 | النسب المئوية | D06 | W2 | PLANNED / NOT RUN |
| F062 | P1 | الحسابات الشرطية | D06 | W2 | PLANNED / NOT RUN |
| F063 | P1 | المقارنة بالفترة السابقة | D06 | W3 | PLANNED / NOT RUN |
| F064 | P1 | احتساب نسبة النمو | D06 | W3 | PLANNED / NOT RUN |
| F065 | P1 | المجموع التراكمي | D06 | W3 | PLANNED / NOT RUN |
| F066 | P2 | المتوسط المتحرك | D06 | W3 | PLANNED / NOT RUN |
| F067 | P1 | ترتيب النتائج Ranking | D06 | W3 | PLANNED / NOT RUN |
| F068 | P1 | استخدام مؤشر داخل مؤشر آخر | D06 | W2 | PLANNED / NOT RUN |
| F069 | P3 | مجموعات الحسابات Calculation Groups | D06 | W3 | PLANNED / NOT RUN |
| F070 | P3 | لغة المعادلات DAX | D06 | W3 | PLANNED / NOT RUN |
| F071 | P1 | بطاقة مؤشر KPI | D08 | W1 | PLANNED / NOT RUN |
| F072 | P1 | بطاقة رقمية Card | D08 | W1 | PLANNED / NOT RUN |
| F073 | P1 | الجداول Table | D08 | W1 | PLANNED / NOT RUN |
| F074 | P1 | الجداول المحورية Matrix | D08 | W1 | PLANNED / NOT RUN |
| F075 | P1 | الرسوم العمودية Column Chart | D08 | W2 | PLANNED / NOT RUN |
| F076 | P1 | الرسوم الأفقية Bar Chart | D08 | W2 | PLANNED / NOT RUN |
| F077 | P1 | الرسوم الخطية Line Chart | D08 | W2 | PLANNED / NOT RUN |
| F078 | P1 | الرسوم الدائرية Pie Chart | D08 | W2 | PLANNED / NOT RUN |
| F079 | P1 | Donut Chart | D08 | W2 | PLANNED / NOT RUN |
| F080 | P2 | Area Chart | D08 | W2 | PLANNED / NOT RUN |
| F081 | P2 | Combo Chart | D08 | W2 | PLANNED / NOT RUN |
| F082 | P1 | Gauge Chart | D08 | W2 | PLANNED / NOT RUN |
| F083 | P2 | Waterfall Chart | D08 | W3 | PLANNED / NOT RUN |
| F084 | P2 | Funnel Chart | D08 | W3 | PLANNED / NOT RUN |
| F085 | P2 | Scatter Chart | D08 | W3 | PLANNED / NOT RUN |
| F086 | P2 | Treemap | D08 | W3 | PLANNED / NOT RUN |
| F087 | P3 | الخرائط الجغرافية | D08 | W3 | PLANNED / NOT RUN |
| F088 | P3 | Decomposition Tree | D08 | W3 | PLANNED / NOT RUN |
| F089 | P3 | Custom Visuals | D08 | W3 | PLANNED / NOT RUN |
| F090 | P1 | إنشاء صفحات متعددة | D09 | W1 | PLANNED / NOT RUN |
| F091 | P1 | السحب والإفلات | D09 | W1 | PLANNED / NOT RUN |
| F092 | P1 | تغيير أحجام العناصر | D09 | W1 | PLANNED / NOT RUN |
| F093 | P1 | محاذاة العناصر وتنظيمها | D09 | W1 | PLANNED / NOT RUN |
| F094 | P1 | تخصيص الألوان والخطوط | D09 | W1 | PLANNED / NOT RUN |
| F095 | P2 | قوالب التصميم Themes | D09 | W1 | PLANNED / NOT RUN |
| F096 | P1 | التنسيق الشرطي حسب النتائج | D08 | W1 | PLANNED / NOT RUN |
| F097 | P1 | فلاتر على مستوى العنصر | D09 | W2 | PLANNED / NOT RUN |
| F098 | P1 | فلاتر على مستوى الصفحة | D09 | W2 | PLANNED / NOT RUN |
| F099 | P1 | فلاتر على مستوى التقرير | D09 | W2 | PLANNED / NOT RUN |
| F100 | P1 | أدوات الفلترة Slicers | D09 | W2 | PLANNED / NOT RUN |
| F101 | P1 | الفلترة المتبادلة بين الرسوم | D09 | W2 | PLANNED / NOT RUN |
| F102 | P1 | الانتقال إلى مستويات التفاصيل Drill Down | D09 | W2 | PLANNED / NOT RUN |
| F103 | P2 | الانتقال إلى تقرير تفصيلي Drillthrough | D09 | W2 | PLANNED / NOT RUN |
| F104 | P2 | عرض معلومات إضافية Tooltips | D08 | W3 | PLANNED / NOT RUN |
| F105 | P2 | حفظ حالات العرض Bookmarks | D09 | W3 | PLANNED / NOT RUN |
| F106 | P2 | الأزرار والتنقل بين الصفحات | D09 | W3 | PLANNED / NOT RUN |
| F107 | P1 | نسخ العناصر وصفحات التقارير | D09 | W1 | PLANNED / NOT RUN |
| F108 | P2 | دعم سهولة الوصول Accessibility | D09 | W3 | PLANNED / NOT RUN |
| F109 | P3 | تصميم عرض مناسب للموبايل | D09 | W3 | PLANNED / NOT RUN |
| F110 | P1 | إدارة المصادقة على مصدر البيانات | D02 | W1 | PLANNED / NOT RUN |
| F111 | P1 | إدارة إعدادات صلاحيات الاتصال | D02 | W3 | PLANNED / NOT RUN |
| F112 | P1 | تشفير الاتصال بالمصدر وفق قدرات الموصل | D02 | W1 | PLANNED / NOT RUN |
| F113 | P2 | إدارة مستويات خصوصية المصادر | D03 | W2 | PLANNED / NOT RUN |
| F114 | P2 | تحديد أدوار داخل النموذج | D05 | W3 | PLANNED / NOT RUN |
| F115 | P2 | تقييد الوصول إلى السجلات RLS | D05 | W3 | PLANNED / NOT RUN |
| F116 | P2 | معاينة النتائج وفق دور محدد | D05 | W3 | PLANNED / NOT RUN |
| F117 | P1 | إدارة إمكانية تصدير البيانات | D10 | W1 | PLANNED / NOT RUN |
| F118 | P1 | مسح بيانات الاعتماد المحفوظة | D01 | W2 | PLANNED / NOT RUN |
| F119 | P1 | تحديث البيانات يدوياً | D07 | W3 | PLANNED / NOT RUN |
| F120 | P1 | تحديث الصفحة تلقائياً في DirectQuery | D07 | W3 | PLANNED / NOT RUN |
| F121 | P1 | تحليل أداء الرسوم والمؤشرات | D10 | W3 | PLANNED / NOT RUN |
| F122 | P1 | تشخيص الاستعلامات | D03 | W3 | PLANNED / NOT RUN |
| F123 | P1 | قياس مدة تنفيذ الاستعلام | D03 | W3 | PLANNED / NOT RUN |
| F124 | P2 | Query Folding | D03 | W3 | PLANNED / NOT RUN |
| F125 | P2 | إدارة التخزين المؤقت | D03 | W3 | PLANNED / NOT RUN |
| F126 | P2 | تحسين نماذج البيانات | D07 | W3 | PLANNED / NOT RUN |
| F127 | P3 | إعداد سياسات التحديث التراكمي | D07 | W3 | PLANNED / NOT RUN |
| F128 | P1 | اكتشاف تغيرات هيكل البيانات عند التحديث | D07 | W3 | PLANNED / NOT RUN |
| F129 | P1 | حفظ المشروع محلياً | D01 | W3 | PLANNED / NOT RUN |
| F130 | P1 | فتح المشاريع المحفوظة | D01 | W3 | PLANNED / NOT RUN |
| F131 | P1 | حفظ نموذج البيانات والمعادلات | D07 | W2 | PLANNED / NOT RUN |
| F132 | P1 | حفظ تصميم التقارير | D09 | W1 | PLANNED / NOT RUN |
| F133 | P2 | إنشاء قوالب قابلة لإعادة الاستخدام | D09 | W3 | PLANNED / NOT RUN |
| F134 | P2 | استيراد القوالب | D09 | W3 | PLANNED / NOT RUN |
| F135 | P1 | تصدير PDF | D10 | W1 | PLANNED / NOT RUN |
| F136 | P1 | تصدير بيانات العناصر إلى CSV | D10 | W1 | PLANNED / NOT RUN |
| F137 | P2 | تصدير إعدادات الاتصال PBIDS | D01 | W3 | PLANNED / NOT RUN |
| F138 | — | اكتشاف قواعد البيانات المتاحة على السيرفر | D02 | W2 | PLANNED / NOT RUN |
| F139 | — | فحص الصلاحيات الفعلية لحساب الاتصال | D02 | W3 | PLANNED / NOT RUN |
| F140 | — | مقارنة الصلاحيات المتاحة بالمطلوبة | D02 | W3 | PLANNED / NOT RUN |
| F141 | — | كشف الصلاحيات الزائدة والخطرة | D02 | W3 | PLANNED / NOT RUN |
| F142 | — | إعادة التحقق من الصلاحيات عند تغيرها | D02 | W3 | PLANNED / NOT RUN |
| F143 | — | مكتبة مؤشرات جاهزة حسب القطاع التجاري | D06 | W1 | PLANNED / NOT RUN |
| F144 | — | اختيار المؤشرات قبل اختيار الجداول | D07 | W1 | PLANNED / NOT RUN |
| F145 | — | تحديد متطلبات البيانات لكل مؤشر تلقائياً | D07 | W1 | PLANNED / NOT RUN |
| F146 | — | اقتراح الجداول والأعمدة المناسبة لكل مؤشر | D07 | W1 | PLANNED / NOT RUN |
| F147 | — | اعتماد الربط بعد التحقق من صحة النتائج | D07 | W2 | PLANNED / NOT RUN |
| F148 | — | كشف المؤشرات التي ينقصها ربط البيانات | D07 | W2 | PLANNED / NOT RUN |
| F149 | — | كشف المؤشرات المتأثرة بتغير هيكل قاعدة البيانات | D07 | W2 | PLANNED / NOT RUN |
| F150 | — | معالج إعداد متسلسل وفق المراحل الست | D10 | W2 | PLANNED / NOT RUN |

Validation: 150 baseline IDs; 150 allocations; 150 unique; missing 0; duplicates 0; unknown 0; 10 stages; at most 3 lanes each.

## Part B (separate after D10 acceptance)

Full regression → separate PASS / FAIL / SKIP / BLOCKED / NOT RUN → fix and run only individually named failed tests → repeat full regression until all required tests pass → build/install Windows and practical validation → log/repair runtime issues → final regression and affected-flow verification before release. Follow the approved governance; this is not an eleventh development stage.

## Binding operational amendment — ADR-004
All D01–D10 reviews now include Branch Cleanup Gate after protected squash merge and verified source preservation; dependent stage admission requires cleanup closure. See docs/g0/09_BRANCH_CLEANUP.md. No change to the 150 F-ID baseline, lane distribution or Part A/Part B boundary.
