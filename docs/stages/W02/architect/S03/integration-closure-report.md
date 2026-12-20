# تقرير تكامل المعمارية — W02/S03

**النتيجة: تكامل جزئي، ولا يوجد قبول لأي F-ID أو إغلاق لـW02.** دُمجت نقاط التسليم المثبتة وحُفظ تاريخها، ونُفذت إصلاحات العقود والربط الممكنة في فرع Architect. بقيت سلطات إصدار الخطط والتنفيذ الإنتاجي التي لم تُسلّمها الوحدات fail-closed. لا يُفتح W03 قبل قبول معماري صريح وتفويض المالك.

## نقاط التسليم والفرع

| النقطة | SHA المثبت | دمجها في المرشح |
|---|---|---|
| Main | `eeb032affb1cc818d95aab9183bae68bcf8dff55` | أساس الفرع، لم يتغير |
| R2 | `64bb794015c1f68606b2ad5cbfd36d3dff3a1236` | محفوظ كسلف |
| D02 | `2ba3117ce7b1b1f75c91623de1bdadbf29ffa5bf` | `45ea16dc95230b5b76d20789aad556c77efbc58a` |
| D03 | `c1a971e85b1488c19b4f8c836010a332caebf9e1` | `bf685ebf1e5be98dfee2def37d84e04b57118fe7` |
| D04 | `839c866a0df7ddc35191618d53d3bb591e6c7d97` | `303d794340ab6336e5f5d38a5742be39c7450bec` |
| D08 | `b08ecb04d675e17d3416f7a4c35c0d123cfe3e3e` | `b308c6dec62701a2853825dc069a2154e8f4253f` |

فرع العمل: `architect/W02/s03/integration`. دمجت النقاط الأربع بدمج تاريخي بلا حذف أو إعادة كتابة، وجميعها سلف للفرع. آخر commit للشفرة والعقود قبل التقرير: **`3abb9fede4bba3c802d078dd90647015a1a7a978`**؛ التغييرات الأساسية في `c49aa05b609ec9efc9383efdc08b4def35fc2fd8`. سيُسجل SHA النهائي لرأس الفرع بعد إضافة التقرير في Issue #1 وDraft PR.

## الإصلاحات المنفذة

- أضيفت هويات immutable لخطة الاستعلام وخطة التحويل، وربطت هوية التحويل بالمفتاح والإصدار في `StoredTransformPipeline`. يشترط سجل النتائج هوية خطة للاستعلام والمعاينة، ولا يقبل هوية تحويل لمجرد أن شكلها صحيح.
- أضيفت حقول تنفيذ وصفحة ومؤشر الطلب في `ResultPageLease` للتحقق من تسلسل المؤشر، وهوية التنفيذ، وترتيب الصفحات.
- نفذت `RegisteredQueryResults` مقابض ملكية عشوائية مستقلة ومحدودة، وربطت تحرير المقبض بسياق المشروع والمستخدم والدور وإصدار النموذج ونطاق المصدر. تحرير مستهلك لا يلغي نتيجة يملكها مستهلك آخر؛ الإبطال وانتهاء الصلاحية ينظفان المقابض.
- رُبطت معاينة الكتالوج بعقد `ErrorAwareQueryResultsPort` و`ResultPageLease`. تفحص معاينة R2 نية preview، وعدم وجود أخطاء أو lineage مشتق، والجلسة وقاعدة البيانات والمخطط والأعمدة وهوية الخطة والمؤشر والصلاحيات الحالية قبل التسليم، وتحتفظ بملكية مستهلك منفصلة.
- وسّع سجل D08 معالجة النتائج لتقبل حتى 256 صفحة ضمن حدود الصفوف والبايتات، وتتحقق من تطابق cursor chain والمخطط والصلاحيات وهوية الخطط قبل الإسقاط وبعده. أُسجلت إسقاطات table وmatrix وchart والأنواع المتقدمة افتراضياً. تحرير visual أو إبطاله يحرر مقابض نتائجه فقط؛ معرفات visual والاختيار عشوائية تشفيرياً.
- أضيف عقد جودة typed ومحدود لـF033، وربط `ErrorAwareTransformationAdapter` بمحلل D04 القائم لإرجاع تقرير sampled مع رموز أخطاء منقحة.
- أضيفت اختبارات مصدرية لهذه التغييرات، ولم تُشغّل وفق تعليمات المهمة.

## العقود المشتركة والترابط

| الحد | الحالة الحالية |
|---|---|
| `ResultReadIntent`, `QueryPlanIdentity`, `TransformPlanIdentity` | موحدة ومصدرة من `dashboard_contracts`؛ لا تمنح أي منها صلاحية بمفردها. |
| R2 page identity / pagination | العقد يحمل execution ID وordinal وrequested cursor وهويات الخطط؛ التحقق fail-closed في D03/D08. |
| result ownership / release | العقد مشترك؛ D03 يطبق مقابض المستهلك، وD08 ومعاينة D02 تستخدمها. يظل `releaseResult` طريق إبطال للمالك المنتج. |
| F033 quality report | عقد typed عام ومصدر من الحزمة، وD04 يملؤه من المشغل الموجود. تسجيله كـderived result عبر D03 غير مكتمل. |
| D02 ↔ D03 تنفيذ SQL Server | ناقل SQL Server والتحقق من envelope موجودان، لكن `executeWithProvenance` في D03 ما زال يفشل مغلقاً؛ لا يوجد issuer/resolver أو ربط host إنتاجي. |
| D02 ↔ D03 catalog/preview | صار مستهلك D02 يطلب صفحة R2 ويراجع grants/schema الحالية؛ لا يمكن إنتاج نتيجة preview فعلية قبل B02 وخطة D03 الحالية. |
| D03 ↔ D04 lineage/folding | D04 يملك محول الأخطاء وD03 يرفض الاشتقاق حتى وجود مستودع يعيد حل هوية الخطة الحالية. لا يوجد derived-result issuer ولا folding delegate إنتاجي. |
| D03 ↔ D08 visual | سجل D08 يستهلك منفذ D03 R2 ويعيد التحقق من كل مرجع ويسجل إسقاطات الصفحات؛ لا يوجد composition root موثوق يحقن D03 والمخزن الحالي لمواصفات visual. |
| التطبيق/bootstrap | لا يوجد bootstrap يجمع هذه الوحدات الأربع، وحزمة التطبيق لا تعتمد على محركاتها. لم أضف composition شكلياً أو stubs. |

## البنية والتحليل الساكن

- لم تتغير manifests أو lockfiles أو التبعيات الخارجية. المحركات والموصلات تعتمد على `dashboard_contracts` فقط؛ لم تُضف تبعية بين محركين، لذلك لا تنشأ دورة جديدة. التطبيق لا يملك حالياً تبعيات المحركات أو bootstrap إنتاجياً.
- روجعت exports المشتركة: أضيف تصدير `QualityReport` في contracts، وتصدير منفذ D03 للنتائج المسجلة من query engine، وتصدير projector الصفحات من visualization engine. يبقى موصل SQL Server بلا composition عام مكتمل.
- لم تتغير ملفات Flutter أو Windows-first ولا مشاريع host. `Random.secure()` يستخدم لتوليد المراجع العشوائية، بلا اعتماد native إضافي.
- **المسموح والمنفذ:** `git diff --check` نجح. فُحصت manifests وحواف imports والتبعيات يدوياً دون ظهور تبعية دائرية.
- **غير منفذ:** Dart/Flutter/.NET SDK غير متاحة على PATH، لذا لم تتوفر أدوات analyzer أو formatter أو static analysis الخاصة بهذه اللغات. لم تُشغّل اختبارات أو build أو التطبيق أو قاعدة بيانات/موصل أو restore أو Actions.

## حالة F-ID والدليل والنواقص

لا يوجد F-ID مقبول. الحالات أدناه **PARTIAL** حتى مع وجود source أو authored tests، لأن اختبارات القبول لم تُشغّل ولأن التحقق الإنتاجي أو التفويض الحالي غير مكتمل.

| المدير / F-ID | الدليل الموجود في المرشح | الحالة والنقص الذي يمنع القبول |
|---|---|---|
| D02 — F001, F002, F110, F112 | ناقل SQL Server ومسار native scan/project محدود؛ `docs/stages/D02/s03/integration/final-report.md` | PARTIAL: استمرار cursor ودلالات SQL الكاملة وربط D03 الحالي غير موجودة؛ موافقة TLS الإنتاجية ومصدر consent وaudit دائم غير مركبة. |
| D02 — F006, F016, F017, F138 | `SqlServerCatalogMetadata` وربط cursor المحسن في تسليم W2 | PARTIAL: لا يوجد ربط فعلي بمصدر grants/schema الحالي أو استيثاق تشغيل provider. |
| D02 — F007 | `CatalogPreviewService` وR2 handoff بعد هذا التكامل | PARTIAL: يعتمد على issuer/B02 في D03، وD03 لا ينتج نتيجة بعد. |
| D02 — F111, F139, F140, F141, F142 | عقود الصلاحيات وconsent/audit seam في تسليم D02 | PARTIAL: لا يوجد دليل runtime لصلاحيات الحساب أو إعادة الفحص، ولا consent source أو durable audit composition. |
| D03 — F003 | سياسة XLSX/ZIP السابقة | PARTIAL/BLOCKED: لا يوجد OOXML reader أو parser معتمد لفك workbook/table. |
| D03 — F008 | validator V2 وسجل refs الحالي؛ آخر `executeWithProvenance` يفشل مغلقاً | PARTIAL: trusted plan issuer/lookup وB01 execution-frame binding غير موجودين. |
| D03 — F009 | SQL compiler والسياسات السابقة | PARTIAL: لا provider host/driver إنتاجي ولا مسار plan-to-driver. |
| D03 — F010, F113 | سياسات الخصوصية وcache scopes المحسنة في التسليم | PARTIAL: لا source privacy authority أو تنفيذ محلي مركب يعيد فحص كل مصدر/قاعدة/غرض قبل وبعد materialization. |
| D03 — F011, F013 | API execution seam محدود ومحقون في تسليم D03 | PARTIAL: لا HTTP transport أو credential resolver أو gateway composition. |
| D03 — F012 | `docs/stages/D03/s03/w1/provider-blocker.md` | PARTIAL/BLOCKED: host projects/drivers غير موجودة؛ يلزم اعتماد dependencies/license/redistribution/RID، وOracle ما زال غير محسوم. |
| D03 — F122, F123 | تشخيصات redacted وmonotonic سابقة | PARTIAL: لا provider path يثبت جمع diagnostics/مدة التنفيذ. |
| D03 — F124 | root final-sort validation وcache scope في تسليم D03 | PARTIAL: folding غير منفذ ولا توجد نتيجة runtime تثبته. |
| D03 — F125 | cache get/put يطلبان current schema/privacy/grant callback | PARTIAL: callback seam فقط، بلا تركيب session/provider فعلي أو runtime evidence. |
| D04 — F018–F025 | factory لتسعة page-producing operators واختبارات source في تسليم D04 | PARTIAL: لا evidence قبول؛ التحقق الساكن والاختبارات محظوران في هذه المهمة. |
| D04 — F026–F032 | operator implementation السابقة وحالات العقد الإضافية في تسليم W2 | PARTIAL: لا evidence قبول أو تشغيل؛ يلزم استكمال المراجعة المملوكة لكل AC. |
| D04 — F033 | `QualityReportResult`, `QualityReportTransformationPort`, ومحول D04 الجديد | PARTIAL: التقرير typed محلي فقط؛ D03 لا يصرح بالمدخل أو يسجل lineage لنتيجة مشتقة. |
| D04 — F034 | مستودع pipeline CAS السابق | PARTIAL: لا composition مع D03 لإعادة حل pipeline وإصدار derived result. |
| D04 — F035 | bounded M subset وfolding adapter seam | PARTIAL: لا full M parity ولا query-folding implementation؛ الغياب يفشل صراحة. |
| D08 — F071 | واجهة KPI القائمة فقط | PARTIAL: تسليم W1 لا يقدم evidence لـcurrent value/comparator/status أو missing-data AC. |
| D08 — F049 | تنسيق الحقول وcurrency السابق وإسقاطات table | PARTIAL: لا evidence AC للـcurrency أو mixed-currency behavior على التسليم النهائي. |
| D08 — F072 | واجهة numeric card القائمة | PARTIAL: لا evidence AC للوحدة والتنسيق وحالة blank/error دون zero مصطنع. |
| D08 — F073 | table page projector، issues منقحة وpagination | PARTIAL: الإسقاط مربوط بالسجل الآن، لكن D03 producer الفعلي غير متوفر. |
| D08 — F074 | matrix page projector وtotals fail-closed | PARTIAL: الإسقاط مربوط بالسجل الآن، لكن D03 producer الفعلي غير متوفر؛ matrix يبقى blank/partial عند الأخطاء. |
| D08 — F075–F082 | chart decoder وprojector؛ تسجيل افتراضي في السجل | PARTIAL: لا live D03 clean-result authority أو tests/analyzer، وواجهة application composition غائبة. |
| D08 — F083–F086 | advanced projector registry وlive lease view السابق | PARTIAL: current persisted spec resolver وD03 composition غير مربوطين في التطبيق. |
| D08 — F087 | map projector | PARTIAL/BLOCKED: geometry artifact وSHA/license/attribution غير متاحة؛ لا ملف/اعتماد غير موثق أضيف. |
| D08 — F088, F104 | typed selection refs وtooltip bounds | PARTIAL: registry يحل selections محلياً، لكن D09 reauthorization داخل model/filter engine غير مربوط ولا يوجد app bootstrap. |
| D08 — F089 | declarative visual validator/projector | PARTIAL: source قائم، لكن production registration/resolver وAC runtime غير مثبتين. |
| D08 — F096 | conditional-rule code السابق وtable/matrix registration | PARTIAL: لم تُثبت AC عتبات matched/unmatched أو تسجيله في التطبيق. |

## أعمال إعادة التكليف المطلوبة

- **D03 (أولوية):** تنفيذ issuer/registry لخطة الاستعلام، B01 binder الذي يراجع frame قبل/بعد I/O، وB02 catalog/preview binder. أضف repository-backed current transform resolver وإصدار derived lineage بعد D04، مع ancestors/revocation/expiry. اربط D02 host فعلياً ثم D08 بتركيب D03.
- **D02:** استكمال SQL continuation والدلالات المدعومة، تركيب TLS consent من قرار موثوق وaudit دائم، وإثبات current provider grants. يتطلب عمل F001/F002/F006/F007/F016/F017/F110–F112/F138–F142 وفق فجوات الجدول.
- **D04:** ربط typed F033 وerror-aware adapter بتسجيل D03 المشتق، وتركيب folding delegate فعلياً، واستكمال F034/F035 ضمن النطاق المعتمد.
- **D08:** إنشاء composition root وresolver من مخزن visual الحالي، التحقق مع D03، وإكمال AC لـF071/F072/F096؛ حل F087 فقط بعد دليل artifact موثوق، ثم reauthorization للتفاعل عبر D09.
- **البنية المشتركة:** حسم قرار host/dependencies/RID/licensing/redistribution وOOXML قبل أي manifests أو host projects. لم أبدأ worker أو manager جديداً.

## التوصية

أبقِ W02/S03 بحالة **PARTIAL** ولا تغلقه هندسياً الآن. بعد تركيب B01/B02 ومزود النتائج الحالي والـlineage بين D03/D04/D08، يلزم تحليل ساكن على exact head وأدلة AC لكل F-ID من دون قبول شكلي. الاختبارات وbuild والتشغيل لم تُجرَ، وتبقى ضمن الحظر الحالي. **W03 يبقى HOLD** حتى قبول معماري صريح وتفويض المالك.
