# Dashboard Functional Baseline V1.0 — owner-approved reference (2026-12-16)

Owner approved retaining all 150 functions as the standard for the next engineering review. Reference platform: [Microsoft Power BI Desktop](https://learn.microsoft.com/en-us/power-bi/). F001–F137 are the selected functional inventory, not an exhaustive official Microsoft count; F138–F150 are Dashboard-specific requirements, not claims about Power BI. P1/P2/P3 are proposed project priorities (core/next/advanced), not official Microsoft priorities; additional functions have no assigned priority yet (—). Inclusion in the baseline is not automatic implementation authorization.

## Owner workflow (six stages)
1. Server connection (local or network).
2. Available databases and effective permissions; compare actual vs required.
3. Select needed database(s).
4. Select needed KPIs.
5. Map each KPI to required tables, columns, relationships and verify calculation.
6. Arrange and customize dashboard.

## Full inventory (stable IDs; do not drop or renumber)
### Data Connectivity (15)

| ID | Priority | Function |
|---|---|---|
| F001 | P1 | الاتصال بـ SQL Server محلياً |
| F002 | P1 | الاتصال بـ SQL Server عبر الشبكة |
| F003 | P1 | الاتصال بعدة مصادر بيانات |
| F004 | P1 | إدارة إعدادات الاتصال |
| F005 | P1 | إدارة بيانات المصادقة |
| F006 | P1 | اكتشاف الجداول وواجهات Views |
| F007 | P1 | معاينة البيانات |
| F008 | P1 | DirectQuery — الاستعلام المباشر |
| F009 | P2 | Import — استيراد البيانات محلياً |
| F010 | P3 | Composite Models — الدمج بين أوضاع الاتصال |
| F011 | P2 | الاتصال بملفات Excel وCSV وJSON |
| F012 | P2 | الاتصال بـ PostgreSQL وMySQL وغيرها |
| F013 | P3 | الاتصال بمصادر Web وAPI |
| F014 | P1 | تغيير مصدر البيانات |
| F015 | P2 | إعداد معاملات الاتصال Parameters |

### Power Query / Data Preparation (20)

| ID | Priority | Function |
|---|---|---|
| F016 | P1 | اكتشاف أسماء الأعمدة |
| F017 | P1 | اكتشاف أنواع البيانات |
| F018 | P1 | تحديد الأعمدة المطلوبة |
| F019 | P1 | إعادة تسمية الأعمدة ضمن النموذج |
| F020 | P1 | تصفية السجلات |
| F021 | P1 | فرز البيانات |
| F022 | P1 | معالجة القيم الفارغة |
| F023 | P1 | تحويل أنواع البيانات |
| F024 | P2 | إزالة التكرار |
| F025 | P1 | اكتشاف أخطاء البيانات |
| F026 | P2 | تقسيم الأعمدة |
| F027 | P2 | دمج الأعمدة |
| F028 | P2 | استبدال القيم |
| F029 | P1 | تجميع البيانات Group By |
| F030 | P1 | دمج الجداول Merge |
| F031 | P2 | إلحاق الجداول Append |
| F032 | P3 | Pivot وUnpivot |
| F033 | P2 | تحليل جودة البيانات وتوزيعها |
| F034 | P2 | حفظ خطوات معالجة البيانات |
| F035 | P3 | تحرير الاستعلامات بلغة M |

### Data Modeling (17)

| ID | Priority | Function |
|---|---|---|
| F036 | P1 | إنشاء نموذج بيانات موحد |
| F037 | P1 | عرض الجداول والعلاقات بصرياً |
| F038 | P1 | الاكتشاف التلقائي للعلاقات |
| F039 | P1 | إنشاء العلاقات يدوياً |
| F040 | P1 | علاقات One-to-One |
| F041 | P1 | علاقات One-to-Many |
| F042 | P2 | علاقات Many-to-Many |
| F043 | P1 | تحديد اتجاه الفلترة بين الجداول |
| F044 | P2 | العلاقات النشطة وغير النشطة |
| F045 | P1 | تعديل العلاقات وحذفها من النموذج |
| F046 | P1 | إخفاء الجداول والأعمدة غير الضرورية |
| F047 | P2 | إنشاء التسلسل الهرمي Hierarchies |
| F048 | P1 | إنشاء جداول التواريخ |
| F049 | P1 | تحديد تنسيق الحقول والعملات |
| F050 | P2 | إنشاء Calculated Columns |
| F051 | P2 | إنشاء Calculated Tables |
| F052 | P1 | تنظيم جداول الحقائق والأبعاد |

### KPI & Calculation Engine (18)

| ID | Priority | Function |
|---|---|---|
| F053 | P1 | إنشاء مؤشرات Measures |
| F054 | P1 | الحسابات الجاهزة Quick Measures |
| F055 | P1 | إنشاء معادلات مخصصة |
| F056 | P1 | المجموع SUM |
| F057 | P1 | المتوسط AVERAGE |
| F058 | P1 | العد COUNT |
| F059 | P1 | العد الفريد DISTINCT COUNT |
| F060 | P1 | الحد الأدنى والأقصى |
| F061 | P1 | النسب المئوية |
| F062 | P1 | الحسابات الشرطية |
| F063 | P1 | المقارنة بالفترة السابقة |
| F064 | P1 | احتساب نسبة النمو |
| F065 | P1 | المجموع التراكمي |
| F066 | P2 | المتوسط المتحرك |
| F067 | P1 | ترتيب النتائج Ranking |
| F068 | P1 | استخدام مؤشر داخل مؤشر آخر |
| F069 | P3 | مجموعات الحسابات Calculation Groups |
| F070 | P3 | لغة المعادلات DAX |

### Data Visualization (19)

| ID | Priority | Function |
|---|---|---|
| F071 | P1 | بطاقة مؤشر KPI |
| F072 | P1 | بطاقة رقمية Card |
| F073 | P1 | الجداول Table |
| F074 | P1 | الجداول المحورية Matrix |
| F075 | P1 | الرسوم العمودية Column Chart |
| F076 | P1 | الرسوم الأفقية Bar Chart |
| F077 | P1 | الرسوم الخطية Line Chart |
| F078 | P1 | الرسوم الدائرية Pie Chart |
| F079 | P1 | Donut Chart |
| F080 | P2 | Area Chart |
| F081 | P2 | Combo Chart |
| F082 | P1 | Gauge Chart |
| F083 | P2 | Waterfall Chart |
| F084 | P2 | Funnel Chart |
| F085 | P2 | Scatter Chart |
| F086 | P2 | Treemap |
| F087 | P3 | الخرائط الجغرافية |
| F088 | P3 | Decomposition Tree |
| F089 | P3 | Custom Visuals |

### Report Builder (20)

| ID | Priority | Function |
|---|---|---|
| F090 | P1 | إنشاء صفحات متعددة |
| F091 | P1 | السحب والإفلات |
| F092 | P1 | تغيير أحجام العناصر |
| F093 | P1 | محاذاة العناصر وتنظيمها |
| F094 | P1 | تخصيص الألوان والخطوط |
| F095 | P2 | قوالب التصميم Themes |
| F096 | P1 | التنسيق الشرطي حسب النتائج |
| F097 | P1 | فلاتر على مستوى العنصر |
| F098 | P1 | فلاتر على مستوى الصفحة |
| F099 | P1 | فلاتر على مستوى التقرير |
| F100 | P1 | أدوات الفلترة Slicers |
| F101 | P1 | الفلترة المتبادلة بين الرسوم |
| F102 | P1 | الانتقال إلى مستويات التفاصيل Drill Down |
| F103 | P2 | الانتقال إلى تقرير تفصيلي Drillthrough |
| F104 | P2 | عرض معلومات إضافية Tooltips |
| F105 | P2 | حفظ حالات العرض Bookmarks |
| F106 | P2 | الأزرار والتنقل بين الصفحات |
| F107 | P1 | نسخ العناصر وصفحات التقارير |
| F108 | P2 | دعم سهولة الوصول Accessibility |
| F109 | P3 | تصميم عرض مناسب للموبايل |

### Security (9)

| ID | Priority | Function |
|---|---|---|
| F110 | P1 | إدارة المصادقة على مصدر البيانات |
| F111 | P1 | إدارة إعدادات صلاحيات الاتصال |
| F112 | P1 | تشفير الاتصال بالمصدر وفق قدرات الموصل |
| F113 | P2 | إدارة مستويات خصوصية المصادر |
| F114 | P2 | تحديد أدوار داخل النموذج |
| F115 | P2 | تقييد الوصول إلى السجلات RLS |
| F116 | P2 | معاينة النتائج وفق دور محدد |
| F117 | P1 | إدارة إمكانية تصدير البيانات |
| F118 | P1 | مسح بيانات الاعتماد المحفوظة |

### Performance & Refresh (10)

| ID | Priority | Function |
|---|---|---|
| F119 | P1 | تحديث البيانات يدوياً |
| F120 | P1 | تحديث الصفحة تلقائياً في DirectQuery |
| F121 | P1 | تحليل أداء الرسوم والمؤشرات |
| F122 | P1 | تشخيص الاستعلامات |
| F123 | P1 | قياس مدة تنفيذ الاستعلام |
| F124 | P2 | Query Folding |
| F125 | P2 | إدارة التخزين المؤقت |
| F126 | P2 | تحسين نماذج البيانات |
| F127 | P3 | إعداد سياسات التحديث التراكمي |
| F128 | P1 | اكتشاف تغيرات هيكل البيانات عند التحديث |

### Storage & Export (9)

| ID | Priority | Function |
|---|---|---|
| F129 | P1 | حفظ المشروع محلياً |
| F130 | P1 | فتح المشاريع المحفوظة |
| F131 | P1 | حفظ نموذج البيانات والمعادلات |
| F132 | P1 | حفظ تصميم التقارير |
| F133 | P2 | إنشاء قوالب قابلة لإعادة الاستخدام |
| F134 | P2 | استيراد القوالب |
| F135 | P1 | تصدير PDF |
| F136 | P1 | تصدير بيانات العناصر إلى CSV |
| F137 | P2 | تصدير إعدادات الاتصال PBIDS |

### Dashboard-specific requirements (13)

| ID | Priority | Function |
|---|---|---|
| F138 | — | اكتشاف قواعد البيانات المتاحة على السيرفر |
| F139 | — | فحص الصلاحيات الفعلية لحساب الاتصال |
| F140 | — | مقارنة الصلاحيات المتاحة بالمطلوبة |
| F141 | — | كشف الصلاحيات الزائدة والخطرة |
| F142 | — | إعادة التحقق من الصلاحيات عند تغيرها |
| F143 | — | مكتبة مؤشرات جاهزة حسب القطاع التجاري |
| F144 | — | اختيار المؤشرات قبل اختيار الجداول |
| F145 | — | تحديد متطلبات البيانات لكل مؤشر تلقائياً |
| F146 | — | اقتراح الجداول والأعمدة المناسبة لكل مؤشر |
| F147 | — | اعتماد الربط بعد التحقق من صحة النتائج |
| F148 | — | كشف المؤشرات التي ينقصها ربط البيانات |
| F149 | — | كشف المؤشرات المتأثرة بتغير هيكل قاعدة البيانات |
| F150 | — | معالج إعداد متسلسل وفق المراحل الست |


## Greenfield adoption — 2026-12-16

Only the functional inventory and six-stage workflow are retained from the [owner-approved source](https://github.com/abedkilany/Dashboard/issues/156#issuecomment-7776930919). The prior repair plan, old implementation, runtime findings and prior Windows-only architecture are superseded. This project starts from scratch with Flutter/Dart and Windows-first cross-platform architecture. All source data remains read-only. All 150 IDs remain in scope; exact compatibility semantics (including M, DAX and PBIDS), platform capability and acceptance criteria must be defined in G0. No implementation or acceptance is claimed.
