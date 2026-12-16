# G0.5 — Functional acceptance and test inventory

Exactly 150 requirements, each assigned an acceptance obligation and stable test suite ID AC-Fnnn. Each suite has positive and negative cases, not necessarily one executable test. Stage, worker and priority are inherited unchanged from DEVELOPMENT_PLAN.md. No tests have been written or executed. Status: SPECIFIED / NOT RUN. Tests must use deterministic synthetic fixtures, controlled database instances and authorized test data, not production systems. Evidence includes exact test IDs/command/commit/environment/logs; test absence, skip and block are not PASS. Actual test filenames and individual test IDs are recorded by workers before stage review.

Universal criteria: observable result and failure behavior match frozen contracts; no source writes; no hidden placeholder success; relevant permissions, cancellation, persistence and platform capability verified. Formula/compatibility cases refer to the approved scope in 02_TECHNOLOGY_AND_PLATFORM.md; that scope still needs explicit owner approval. Platform-specific tests may be additional and must remain tracked; Windows release requires all applicable tests, others require their own release evidence.

| ID | Stage/lane | Test suite | Function | Acceptance: positive + negative |
|---|---|---|---|---|
| F001 | D02/W1 | AC-F001 | الاتصال بـ SQL Server محلياً | Connect to a controlled local SQL Server using a valid profile; invalid credentials return typed denial with no secret in log. |
| F002 | D02/W1 | AC-F002 | الاتصال بـ SQL Server عبر الشبكة | Connect to remote SQL Server over validated TLS; unreachable host or bad certificate returns a bounded failure. |
| F003 | D03/W2 | AC-F003 | الاتصال بعدة مصادر بيانات | Open two source types in one project with separate IDs and capabilities; no cross-source credential or cache leakage. |
| F004 | D01/W1 | AC-F004 | إدارة إعدادات الاتصال | Create/edit/persist a connection profile; reject invalid host/port and duplicate scoped name. |
| F005 | D01/W1 | AC-F005 | إدارة بيانات المصادقة | Save credentials via vault and reconnect through reference; project DB and log contain no raw password. |
| F006 | D02/W2 | AC-F006 | اكتشاف الجداول وواجهات Views | List fixture tables and views with qualified names; inaccessible objects are not misrepresented as accessible. |
| F007 | D02/W2 | AC-F007 | معاينة البيانات | Preview exactly the requested bounded page with typed columns; cancel and over-limit cases do not download whole table. |
| F008 | D03/W3 | AC-F008 | DirectQuery — الاستعلام المباشر | Run live read-only query on fixture and reflect source change on refresh; deny unsafe plan and mark timeout explicitly. |
| F009 | D03/W3 | AC-F009 | Import — استيراد البيانات محلياً | Import permitted fixture rows into isolated project dataset; blocked policy/size does not leave partial committed import. |
| F010 | D03/W3 | AC-F010 | Composite Models — الدمج بين أوضاع الاتصال | Combine imported and direct model tables using supported join and filter semantics; reject unsupported mixed-source plan. |
| F011 | D03/W2 | AC-F011 | الاتصال بملفات Excel وCSV وJSON | Read XLSX sheet, CSV quoting and JSON array fixtures; corrupt/oversized file rejected without modifying original. |
| F012 | D03/W1 | AC-F012 | الاتصال بـ PostgreSQL وMySQL وغيرها | Connect and read controlled PostgreSQL, MySQL, MariaDB, Oracle and SQLite fixtures via declared routes; unsupported auth/version reports capability failure. |
| F013 | D03/W2 | AC-F013 | الاتصال بمصادر Web وAPI | Read paginated authenticated API fixture; invalid URL, denied host or CORS failure does not bypass policy. |
| F014 | D01/W1 | AC-F014 | تغيير مصدر البيانات | Replace source profile and invalidate old sessions/bindings; no stale old-source result treated as live. |
| F015 | D01/W1 | AC-F015 | إعداد معاملات الاتصال Parameters | Bind typed connection parameters to profile; missing/invalid parameter produces actionable validation. |
| F016 | D02/W2 | AC-F016 | اكتشاف أسماء الأعمدة | Discover exact column names including quoted/reserved identifiers; duplicate unqualified names retain distinct IDs. |
| F017 | D02/W2 | AC-F017 | اكتشاف أنواع البيانات | Map source numeric/date/text/null types with precision; unknown type explicitly marked unsupported. |
| F018 | D04/W1 | AC-F018 | تحديد الأعمدة المطلوبة | Select subset of columns in transform output; missing column error, original untouched. |
| F019 | D04/W1 | AC-F019 | إعادة تسمية الأعمدة ضمن النموذج | Rename model column while retaining stable ID; reject duplicate scoped alias. |
| F020 | D04/W1 | AC-F020 | تصفية السجلات | Filter fixture rows by typed predicate; NULL behavior correct and unsupported operator rejected. |
| F021 | D04/W1 | AC-F021 | فرز البيانات | Sort fixture by multiple keys and explicit null order; invalid key rejected. |
| F022 | D04/W1 | AC-F022 | معالجة القيم الفارغة | Apply configured null replacement/removal; distinguish NULL, zero and empty string. |
| F023 | D04/W1 | AC-F023 | تحويل أنواع البيانات | Convert valid types preserving precision; invalid value surfaces row error without silent zero coercion. |
| F024 | D04/W1 | AC-F024 | إزالة التكرار | Deduplicate specified keys with documented deterministic tie rule; no accidental full-row collapse. |
| F025 | D04/W1 | AC-F025 | اكتشاف أخطاء البيانات | Identify invalid typed fixture rows with reason and count; error rows not silently discarded. |
| F026 | D04/W2 | AC-F026 | تقسيم الأعمدة | Split text using configured delimiter and missing-part policy; invalid separator rejected. |
| F027 | D04/W2 | AC-F027 | دمج الأعمدة | Combine selected columns with delimiter and null policy; missing input rejected. |
| F028 | D04/W2 | AC-F028 | استبدال القيم | Replace only matching values under declared comparison rules; preserve nonmatches. |
| F029 | D04/W2 | AC-F029 | تجميع البيانات Group By | Group fixture by key and compute known sum/count; null group semantics match contract. |
| F030 | D04/W2 | AC-F030 | دمج الجداول Merge | Merge fixture tables by specified join keys/type; ambiguous fanout flagged and unsupported join rejected. |
| F031 | D04/W2 | AC-F031 | إلحاق الجداول Append | Append compatible datasets with known row count; schema mismatch reported or explicit mapping required. |
| F032 | D04/W2 | AC-F032 | Pivot وUnpivot | Pivot and unpivot known fixture preserving declared aggregates; duplicate ambiguous cells rejected unless aggregator specified. |
| F033 | D04/W1 | AC-F033 | تحليل جودة البيانات وتوزيعها | Compute null/distinct/error distribution and sample scope; incomplete sample labeled not full scan. |
| F034 | D04/W3 | AC-F034 | حفظ خطوات معالجة البيانات | Save ordered transformation steps and reopen with same result; reject invalid or unknown operator version. |
| F035 | D04/W3 | AC-F035 | تحرير الاستعلامات بلغة M | Parse/edit/execute approved M conformance corpus for F018–034; unsupported syntax reports location and no side effects. |
| F036 | D05/W1 | AC-F036 | إنشاء نموذج بيانات موحد | Create model containing tables and stable relations; reject dangling references. |
| F037 | D05/W1 | AC-F037 | عرض الجداول والعلاقات بصرياً | Show model graph with correct nodes, edges and cardinalities; empty graph shows explicit state. |
| F038 | D05/W1 | AC-F038 | الاكتشاف التلقائي للعلاقات | Suggest relations from keys and fixture evidence; ambiguous candidate not auto-approved. |
| F039 | D05/W1 | AC-F039 | إنشاء العلاقات يدوياً | Create explicit valid relation and persist; incompatible key types rejected. |
| F040 | D05/W1 | AC-F040 | علاقات One-to-One | Validate 1:1 fixture uniqueness both sides; duplicate key fails. |
| F041 | D05/W1 | AC-F041 | علاقات One-to-Many | Validate 1:N fixture with uniqueness on one side; duplicates on one side flagged. |
| F042 | D05/W1 | AC-F042 | علاقات Many-to-Many | Model many-to-many through approved semantics and verify known totals; ambiguous fanout blocked. |
| F043 | D05/W1 | AC-F043 | تحديد اتجاه الفلترة بين الجداول | Change filter direction and reproduce expected propagated filter; circular ambiguity rejected. |
| F044 | D05/W1 | AC-F044 | العلاقات النشطة وغير النشطة | Toggle active/inactive relation; default filter uses only active relation unless explicitly invoked. |
| F045 | D05/W1 | AC-F045 | تعديل العلاقات وحذفها من النموذج | Edit/delete model relation and invalidate dependent calculations; source schema unchanged. |
| F046 | D05/W2 | AC-F046 | إخفاء الجداول والأعمدة غير الضرورية | Hide selected table/column in field picker while retaining valid model dependencies; no source mutation. |
| F047 | D05/W2 | AC-F047 | إنشاء التسلسل الهرمي Hierarchies | Build ordered hierarchy and drill levels; duplicate/cyclic/invalid members rejected. |
| F048 | D05/W2 | AC-F048 | إنشاء جداول التواريخ | Generate calendar with boundaries, leap dates and configured zone/fiscal rules; invalid range rejected. |
| F049 | D08/W1 | AC-F049 | تحديد تنسيق الحقول والعملات | Display correct decimal/currency format without changing numeric value; mixed currency not silently summed. |
| F050 | D06/W2 | AC-F050 | إنشاء Calculated Columns | Create calculated column on fixture with expected row values; dependency cycle/type error blocked. |
| F051 | D06/W2 | AC-F051 | إنشاء Calculated Tables | Create calculated table from approved expression with expected rows/schema; unbounded/unsupported plan rejected. |
| F052 | D05/W2 | AC-F052 | تنظيم جداول الحقائق والأبعاد | Identify/configure fact and dimension roles and verify grain; invalid ambiguous key mapping flagged. |
| F053 | D06/W1 | AC-F053 | إنشاء مؤشرات Measures | Create and persist measure with typed expression and stable ID; invalid expression rejected. |
| F054 | D06/W1 | AC-F054 | الحسابات الجاهزة Quick Measures | Generate quick measure from valid selections and verify known result; missing field blocked. |
| F055 | D06/W1 | AC-F055 | إنشاء معادلات مخصصة | Parse custom expression and evaluate known fixture; reject unknown function/type mismatch. |
| F056 | D06/W2 | AC-F056 | المجموع SUM | SUM known numeric values including null and decimal precision; overflow reported. |
| F057 | D06/W2 | AC-F057 | المتوسط AVERAGE | AVERAGE known non-null values; empty denominator returns defined blank, not misleading zero. |
| F058 | D06/W2 | AC-F058 | العد COUNT | COUNT under defined column/row semantics with null fixture; invalid input rejected. |
| F059 | D06/W2 | AC-F059 | العد الفريد DISTINCT COUNT | DISTINCT COUNT under defined null/collation policy matches fixture; unsupported type reported. |
| F060 | D06/W2 | AC-F060 | الحد الأدنى والأقصى | MIN/MAX known ordered numeric/date values; all-null yields defined blank. |
| F061 | D06/W2 | AC-F061 | النسب المئوية | Compute percentage from known numerator/denominator; zero denominator follows defined blank/error policy. |
| F062 | D06/W2 | AC-F062 | الحسابات الشرطية | Evaluate IF/conditional expression with true/false/null fixtures; incompatible branches rejected. |
| F063 | D06/W3 | AC-F063 | المقارنة بالفترة السابقة | Compare equal prior-period fixture using calendar and filter context; incomplete prior period labeled. |
| F064 | D06/W3 | AC-F064 | احتساب نسبة النمو | Compute growth against prior value with expected sign; zero base not reported as infinite valid percentage. |
| F065 | D06/W3 | AC-F065 | المجموع التراكمي | Compute cumulative total across ordered dates and reset policy; invalid date order rejected. |
| F066 | D06/W3 | AC-F066 | المتوسط المتحرك | Compute moving average using explicit window and missing-period policy; invalid window rejected. |
| F067 | D06/W3 | AC-F067 | ترتيب النتائج Ranking | Rank values with specified ties and filter scope; verify deterministic expected ranks. |
| F068 | D06/W2 | AC-F068 | استخدام مؤشر داخل مؤشر آخر | Reference another measure and evaluate dependency DAG; self/circular reference rejected. |
| F069 | D06/W3 | AC-F069 | مجموعات الحسابات Calculation Groups | Apply approved calculation-group precedence to fixture measure; ambiguous group selection rejected. |
| F070 | D06/W3 | AC-F070 | لغة المعادلات DAX | Parse and evaluate approved DAX conformance corpus with row/filter context; reject unsupported functions without approximation. |
| F071 | D08/W1 | AC-F071 | بطاقة مؤشر KPI | Render KPI card with current value, comparator and status; missing data shown explicitly. |
| F072 | D08/W1 | AC-F072 | بطاقة رقمية Card | Render numeric card with unit, format and blank/error state; no fabricated zero. |
| F073 | D08/W1 | AC-F073 | الجداول Table | Render paged table with aligned typed cells, headers and selection; empty result state accessible. |
| F074 | D08/W1 | AC-F074 | الجداول المحورية Matrix | Render matrix with known grouped rows/columns and totals; ambiguous aggregation flagged. |
| F075 | D08/W2 | AC-F075 | الرسوم العمودية Column Chart | Render column chart with correct categories/values; missing series shows explicit state. |
| F076 | D08/W2 | AC-F076 | الرسوم الأفقية Bar Chart | Render bar chart with correct labels/scale; negative values displayed correctly. |
| F077 | D08/W2 | AC-F077 | الرسوم الخطية Line Chart | Render line chart in date order and correct gaps; missing dates not invented. |
| F078 | D08/W2 | AC-F078 | الرسوم الدائرية Pie Chart | Render pie chart proportions on nonnegative fixture; invalid negative data produces validation. |
| F079 | D08/W2 | AC-F079 | Donut Chart | Render donut chart with correct proportions and legend; zero total explicit empty. |
| F080 | D08/W2 | AC-F080 | Area Chart | Render area chart with ordered series and declared baseline; invalid axis data rejected. |
| F081 | D08/W2 | AC-F081 | Combo Chart | Render combo chart with separate labeled scales and correct values; incompatible series configuration rejected. |
| F082 | D08/W2 | AC-F082 | Gauge Chart | Render gauge with configured min/max/target and known value; invalid range rejected. |
| F083 | D08/W3 | AC-F083 | Waterfall Chart | Render waterfall with deltas and correct running total; missing categories labeled. |
| F084 | D08/W3 | AC-F084 | Funnel Chart | Render funnel with declared stages and values; invalid stage ordering/configuration rejected. |
| F085 | D08/W3 | AC-F085 | Scatter Chart | Render scatter points with correct x/y binding; null coordinate handled explicitly. |
| F086 | D08/W3 | AC-F086 | Treemap | Render treemap proportional to valid weights; invalid negative weights rejected. |
| F087 | D08/W3 | AC-F087 | الخرائط الجغرافية | Render geography fixture with explicit coordinates/regions and attribution if required; unknown geography not guessed. |
| F088 | D08/W3 | AC-F088 | Decomposition Tree | Expand decomposition tree using approved dimensions and aggregation; totals and filter context correct. |
| F089 | D08/W3 | AC-F089 | Custom Visuals | Load approved declarative custom visual spec and render fixture; invalid/untrusted executable extension rejected. |
| F090 | D09/W1 | AC-F090 | إنشاء صفحات متعددة | Create multiple pages and persist stable order; duplicate IDs rejected. |
| F091 | D09/W1 | AC-F091 | السحب والإفلات | Drag visual to valid grid location and save; invalid placement constrained; keyboard alternative. |
| F092 | D09/W1 | AC-F092 | تغيير أحجام العناصر | Resize visual within bounds; minimum size respected and persisted. |
| F093 | D09/W1 | AC-F093 | محاذاة العناصر وتنظيمها | Align selected visuals and maintain relative geometry; invalid selection harmless. |
| F094 | D09/W1 | AC-F094 | تخصيص الألوان والخطوط | Apply color/font settings and persist; invalid color/font falls back explicitly. |
| F095 | D09/W1 | AC-F095 | قوالب التصميم Themes | Apply saved theme consistently; unknown theme version rejected. |
| F096 | D08/W1 | AC-F096 | التنسيق الشرطي حسب النتائج | Set conditional format threshold and verify matched/unmatched cells; invalid rule rejected. |
| F097 | D09/W2 | AC-F097 | فلاتر على مستوى العنصر | Apply visual-only filter without changing others; invalid field rejected. |
| F098 | D09/W2 | AC-F098 | فلاتر على مستوى الصفحة | Apply page filter to page visuals only; other pages unaffected. |
| F099 | D09/W2 | AC-F099 | فلاتر على مستوى التقرير | Apply report filter to all eligible visuals; role restrictions cannot be overridden. |
| F100 | D09/W2 | AC-F100 | أدوات الفلترة Slicers | Select slicer value and clear; bound visuals update expected context. |
| F101 | D09/W2 | AC-F101 | الفلترة المتبادلة بين الرسوم | Cross-filter from visual selection to linked visuals; incompatible mapping yields explicit no-effect/error. |
| F102 | D09/W2 | AC-F102 | الانتقال إلى مستويات التفاصيل Drill Down | Drill down hierarchy to known child values; invalid level blocked. |
| F103 | D09/W2 | AC-F103 | الانتقال إلى تقرير تفصيلي Drillthrough | Drillthrough to detail page with exact authorized context; unauthorized rows not shown. |
| F104 | D08/W3 | AC-F104 | عرض معلومات إضافية Tooltips | Show tooltip for bound data and accessibility alternative; no unauthorized fields. |
| F105 | D09/W3 | AC-F105 | حفظ حالات العرض Bookmarks | Save/restore bookmark including selected filter/layout state; removed references reported. |
| F106 | D09/W3 | AC-F106 | الأزرار والتنقل بين الصفحات | Navigate via button to allowed target; missing target shows safe error. |
| F107 | D09/W1 | AC-F107 | نسخ العناصر وصفحات التقارير | Duplicate visual/page with fresh IDs and preserved settings; original unchanged. |
| F108 | D09/W3 | AC-F108 | دعم سهولة الوصول Accessibility | Keyboard navigation, focus, semantics and contrast reviewed against defined accessibility checklist; essential controls reachable. |
| F109 | D09/W3 | AC-F109 | تصميم عرض مناسب للموبايل | Save responsive mobile layout with no clipped essential controls at reference widths; preserve desktop layout. |
| F110 | D02/W1 | AC-F110 | إدارة المصادقة على مصدر البيانات | Authenticate with supported source mode and report identity scope; invalid credentials not exposed. |
| F111 | D02/W3 | AC-F111 | إدارة إعدادات صلاحيات الاتصال | Persist scoped connection policy and apply it at query authorization; unauthorized mode denied. |
| F112 | D02/W1 | AC-F112 | تشفير الاتصال بالمصدر وفق قدرات الموصل | Connect with valid TLS and fail on invalid certificate by default; scoped exception requires explicit consent. |
| F113 | D03/W2 | AC-F113 | إدارة مستويات خصوصية المصادر | Enforce privacy levels on cross-source composition; incompatible mixing denied. |
| F114 | D05/W3 | AC-F114 | تحديد أدوار داخل النموذج | Create model roles with stable names and predicates; invalid role or predicate rejected. |
| F115 | D05/W3 | AC-F115 | تقييد الوصول إلى السجلات RLS | Verify RLS fixture gives different allowed rows per role across query/cache/export; bypass attempt denied. |
| F116 | D05/W3 | AC-F116 | معاينة النتائج وفق دور محدد | Preview role and verify known restricted result; original privileges not escalated. |
| F117 | D10/W1 | AC-F117 | إدارة إمكانية تصدير البيانات | Deny unauthorized export before writing file; permitted export contains only authorized scope. |
| F118 | D01/W2 | AC-F118 | مسح بيانات الاعتماد المحفوظة | Clear vault credential and invalidate session/cache; reconnect requires credentials. |
| F119 | D07/W3 | AC-F119 | تحديث البيانات يدوياً | Manual refresh updates fixture revision and timestamp; failure retains clearly stale result. |
| F120 | D07/W3 | AC-F120 | تحديث الصفحة تلقائياً في DirectQuery | Configure direct-query automatic refresh and observe no overlapping jobs; cancel stops scheduling. |
| F121 | D10/W3 | AC-F121 | تحليل أداء الرسوم والمؤشرات | Record visual/metric duration and scope, p50/p95 report; missing measurement not fabricated. |
| F122 | D03/W3 | AC-F122 | تشخيص الاستعلامات | Capture redacted query diagnostic with correlation ID and plan summary; no credentials/literals leaked. |
| F123 | D03/W3 | AC-F123 | قياس مدة تنفيذ الاستعلام | Measure monotonic query elapsed duration for known delayed fixture; canceled operation marked. |
| F124 | D03/W3 | AC-F124 | Query Folding | Push supported transform predicates/aggregates to source and compare reference result; unsupported operation explicitly local/bounded. |
| F125 | D03/W3 | AC-F125 | إدارة التخزين المؤقت | Cache hit under identical scope and invalidate on revision/role change; cross-user hit impossible. |
| F126 | D07/W3 | AC-F126 | تحسين نماذج البيانات | Suggest model optimization backed by recorded plan/stats; no silent semantics change. |
| F127 | D07/W3 | AC-F127 | إعداد سياسات التحديث التراكمي | Incremental refresh updates defined partitions/watermark with known rows and preserves unchanged partitions; failure rolls back watermark. |
| F128 | D07/W3 | AC-F128 | اكتشاف تغيرات هيكل البيانات عند التحديث | Detect fixture schema removal/type change on refresh and report affected revision; no silent reuse of invalid plan. |
| F129 | D01/W3 | AC-F129 | حفظ المشروع محلياً | Save project atomically and reopen persisted metadata; failed write retains previous revision. |
| F130 | D01/W3 | AC-F130 | فتح المشاريع المحفوظة | Open supported saved project with correct state; newer unsupported schema rejected without mutation. |
| F131 | D07/W2 | AC-F131 | حفظ نموذج البيانات والمعادلات | Persist model, relations, expressions and bindings with stable IDs; dangling references rejected. |
| F132 | D09/W1 | AC-F132 | حفظ تصميم التقارير | Save report design and restore pages, positions, themes and filters; revision conflict reported. |
| F133 | D09/W3 | AC-F133 | إنشاء قوالب قابلة لإعادة الاستخدام | Export reusable template without credentials or restricted data; invalid template request denied. |
| F134 | D09/W3 | AC-F134 | استيراد القوالب | Import valid template into new project with fresh IDs; invalid version/archive rejected atomically. |
| F135 | D10/W1 | AC-F135 | تصدير PDF | Export authorized dashboard PDF with correct labels, layout and font rendering; failure leaves no claimed success. |
| F136 | D10/W1 | AC-F136 | تصدير بيانات العناصر إلى CSV | Export authorized visual CSV with expected rows, quoting and formula-injection protection; denied scope produces no file. |
| F137 | D01/W3 | AC-F137 | تصدير إعدادات الاتصال PBIDS | Export documented PBIDS supported single-source profile without secrets and validate schema/open in Power BI Desktop later; unsupported protocol rejected. |
| F138 | D02/W2 | AC-F138 | اكتشاف قواعد البيانات المتاحة على السيرفر | Discover accessible databases with stable source-scoped IDs; inaccessible/unknown visibility distinguished. |
| F139 | D02/W3 | AC-F139 | فحص الصلاحيات الفعلية لحساب الاتصال | Report actual grants from metadata and safe read evidence; unavailable evidence stays UNKNOWN. |
| F140 | D02/W3 | AC-F140 | مقارنة الصلاحيات المتاحة بالمطلوبة | Compare observed permissions against required operation set and show missing/unknown items; no false pass. |
| F141 | D02/W3 | AC-F141 | كشف الصلاحيات الزائدة والخطرة | Flag excess write/admin rights on fixture account; application still refuses write path. |
| F142 | D02/W3 | AC-F142 | إعادة التحقق من الصلاحيات عند تغيرها | Recheck changed grants and invalidate affected sessions/cache/visuals; revoked access cannot serve old rows. |
| F143 | D06/W1 | AC-F143 | مكتبة مؤشرات جاهزة حسب القطاع التجاري | Display sector metric library with definitions, grain, units and required inputs; no sector-specific schema hardcoding. |
| F144 | D07/W1 | AC-F144 | اختيار المؤشرات قبل اختيار الجداول | Select KPI before table mapping and persist selection; missing mappings remain explicit. |
| F145 | D07/W1 | AC-F145 | تحديد متطلبات البيانات لكل مؤشر تلقائياً | Derive required fields/types/grain/relations from metric definition; unresolved input reported. |
| F146 | D07/W1 | AC-F146 | اقتراح الجداول والأعمدة المناسبة لكل مؤشر | Suggest ranked table/column candidates with reasons; ambiguity not automatically approved. |
| F147 | D07/W2 | AC-F147 | اعتماد الربط بعد التحقق من صحة النتائج | Validate binding against independent reference totals and require explicit approval; mismatch remains unapproved. |
| F148 | D07/W2 | AC-F148 | كشف المؤشرات التي ينقصها ربط البيانات | List selected KPIs with missing/invalid mappings and block affected use; valid KPIs remain distinguishable. |
| F149 | D07/W2 | AC-F149 | كشف المؤشرات المتأثرة بتغير هيكل قاعدة البيانات | Detect impacted KPI dependencies after schema change and invalidate only affected bindings; no silent stale result. |
| F150 | D10/W2 | AC-F150 | معالج إعداد متسلسل وفق المراحل الست | Complete six-stage wizard in required order, save/resume and invalidate downstream state on change; denied permissions or invalid mapping prevent progression. |

## Cross-cutting suites (additional, not extra F-IDs)
INT-001 full six-stage flow against deterministic fixture, persistent restart and schema drift; SEC-001 source read-only attack/deny cases; SEC-002 role/cache/export isolation; SEC-003 vault/TLS/gateway/file threat model; STORE-001 migration/rollback/restore; PERF-001 budgets and cancellation; PLATFORM-001 clean Windows packaging/no separate installs; PLATFORM-002 per-target capability/adapter conformance; UX-001 accessibility/keyboard/RTL/responsive flow; UPDATE-001 signed update rejection. Each suite must have recorded execution evidence in Part B. Static analysis is not acceptance of runtime behavior.
