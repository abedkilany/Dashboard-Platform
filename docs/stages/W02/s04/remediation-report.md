# W02/S04 Owner-Authorized Remediation and Closure Review

## Disposition

This report supersedes the earlier closure disposition for current source status. The approved S04 checkpoints and their ancestry are unchanged. Remediation is on the separate `architect/W02/s04/remediation` branch created from `a8605c1c282705b2cc4ccbf4861de62f0da2e845`; no manager or worker was launched. This is a source review only: no F-ID has functional acceptance and no test has been run.

## Delivered source repairs

### F033 — quality report

- Kept `QualityReportResult` as its own type through transformation and D03 registration; it is not converted to `QueryBatch`.
- Added per-column total, valid, null, error, distinct and redacted error-reason counts. Numeric columns report exact typed min/max and an exact-decimal average rounded to 18 fractional places using round-half-even. Null and error cells are excluded; nonnumeric columns and columns with no valid numeric values have no numeric statistics. Sampled counts remain explicitly observed counts.
- Added `RegisteredQualityReports` in D03. It resolves the current D03 input, enforces column scope and owner/project/role identity, computes the typed report, revalidates before publication, and revalidates again on read. That revalidation retains parent lineage and current grant, privacy and transform-revision checks. The W02 composition factory exposes the registry and clears it on permission invalidation. Report references are bounded, opaque and expire no later than their input result.
- Added numeric summary contract and registration tests; they remain NOT RUN.

### Trusted visual spec store

- Added `ProjectVisualSpecStore`, persisted under project metadata key `visualSpecs.v1` through `StoragePort`.
- Identity is `(projectId, visualId)`. Each visual has its own monotonic revision. Writes compare both the expected visual revision and the enclosing project revision; deletion writes a revisioned tombstone so a reused visual ID cannot revive an old reference at an earlier revision.
- Read/write/delete require nonempty project, principal and role context plus an injected, fail-closed authorization callback. Reads recheck authorization after storage access. The W02 composition factory requires this store and connects its resolver to `RegisteredVisualRegistry`; visual result authority and lineage continue to be re-resolved through D03.
- Added typed round-trip, scope isolation, revision conflict and tombstone tests; they remain NOT RUN.
- The repository still has no application-root callsite that instantiates `SqlServerW02Composition`; therefore this removes the storage implementation gap but does not establish complete app runtime binding or permit SOURCE_COMPLETE statuses for D08 visuals yet.

### F023 — date and time

- Added distinct typed `DateOnlyValue` (`YYYY-MM-DD`) and `TimeOnlyValue` (`HH:mm:ss` with 1–9 optional fractional digits). They do not carry a timezone; `DateTimeValue` remains an instant.
- Added strict parsing, conversion, comparison, equality/identity, M type coercion, scalar protocol encoding, byte accounting, query/cache identity and visual formatting. Date-only values are formatted from civil fields without timezone conversion. Date/time conversions do not extract components from an instant implicitly, and invalid or timezone-bearing text fails closed.
- SQL Server metadata and transport now preserve SQL `date` and `time` as their distinct logical/wire types. SQL Server native time has 100 ns precision and rejects values beyond seven fractional digits instead of silently truncating. Other connector parameter policies preserve the typed values, but their provider execution adapters are not present in W02.
- Added conversion, comparison, SQL Server wire and provider-policy tests; they remain NOT RUN. Existing data/instant values continue to use their previous `datetime` representation.

### Integration corrections and architecture

- Reviewed implementation rather than relying only on the earlier reports. SQL Server `preview.read` is recognized by the parser/host authorization path, and the catalog preview authorizer, provider binding, execution and D03 registration are wired inside `SqlServerW02Composition`. Preview is a single bounded page and rejects continuation as specified by the preview contract. Corrected F007 from BLOCKED to PARTIAL: the remaining gap is the missing application-root callsite, not missing host permission parsing.
- Permission invalidation code fans out across SQL sessions, trusted plans, previews, D03 results/descendants and the scoped cache; D08 visual leases observe result revocation. F142 remains PARTIAL because application-root composition and runtime grant-change evidence are absent.
- Reviewed changed public exports and new dependency directions: query engine and visualization engine depend on contracts, while the app composition imports both. No new cycle was introduced by these changes. Full repository DAG analysis was unavailable.
- No external dependency, geography asset, source dataset or license claim was added. No Windows RID/redistribution claim was made.

## F-ID status audit

All 66 W02 IDs in the original D02/D03/D04/D08 allocation are retained in [the status matrix](f-id-status-matrix.md). Status counts now describe source only:

| Source status | Count | F-IDs |
|---|---:|---|
| SOURCE_COMPLETE | 17 | F018–F029; F031–F033; F122–F123 |
| PARTIAL | 44 | F001–F002, F003, F006–F008, F010, F016–F017, F030, F034–F035, F049, F071–F086, F088–F089, F096, F104, F110–F113, F124–F125, F138–F142 |
| BLOCKED | 1 | F087 |
| NOT_IMPLEMENTED | 4 | F009, F011, F012, F013 |

Compared with the prior closure matrix, F007 changes from BLOCKED to PARTIAL after correcting an inaccurate host-permission claim; F023 changes from PARTIAL to SOURCE_COMPLETE for the D04 type-conversion source contract; F033 changes from BLOCKED to SOURCE_COMPLETE after typed D03 registration and approved numeric semantics. No other F-ID status was promoted. Functional acceptance remains NOT ACCEPTED and tests remain NOT RUN for every F-ID. See the matrix for row-level evidence and limits.

## Tests authored or changed

Fifteen test files were touched in this remediation: two new files and thirteen existing files changed. Their paths and scope are listed in the remediation test section of the status matrix. The prior S04 inventory of 54 D04/D08 test files remains intact; the test lists overlap and are not additive. All test source is NOT RUN.

No `dart`, `flutter`, `dotnet` or analyzer executable is available on PATH. Therefore Dart/Flutter/C# static analyzers, tests, builds and restores were not run. `git diff --check` passed. This result checks whitespace/conflict markers only and does not establish compilability or runtime behavior.

## Remaining gaps

- **F009, F011, F012, F013 — NOT_IMPLEMENTED:** no bounded isolated import commit path, no reviewed OOXML/XLSX reader, no production PostgreSQL/MySQL/MariaDB/Oracle/SQLite provider execution, and no production HTTP transport/credential gateway. Assign new implementation work through the stage manager before any future coding continuation.
- **F087 — BLOCKED:** no exact official geometry file, release/version, commercial-distribution license evidence or SHA-256 has been verified. The owner-selected Natural Earth direction does not by itself identify and verify the actual distributable asset. No geography asset is present or used; region maps remain fail-closed.
- **Application-root composition:** `SqlServerW02Composition` has no caller in `apps/dashboard/lib`. The current tree has no app entrypoint binding the SQL Server, D03 quality registry, project visual store, authorization policy and UI route together. This leaves D02/D03/D08 integration source partial and requires a manager-owned bootstrap assignment.
- **F018–F035:** F030 full join shapes remain unsupported and fail closed. F035 has a bounded approved subset, not the full F018–F034 M conformance corpus; unsupported syntax is rejected. Folding remains projection-only where equivalence is established. Existing authored boundary tests include page chains through 256 but remain NOT RUN; no additional source fold was asserted.
- **D02:** full float/real and source-type mapping, controlled provider evidence, clean Windows packaging and exact Microsoft.Data.SqlClient licensing/redistribution/RID evidence remain. No external package was added.
- **D03:** F003 multi-source runtime composition, durable current privacy authority, complete application root and provider adapter execution remain. Current query result reauthorization is present in source; no runtime evidence exists.
- **D08:** the project-backed store and W02 resolver injection are now authored, but the application root is not bound. F088’s D09-side reauthorization/application flow remains outside W02. F089 still lacks approved extension registration. Visual assets and user interactions have no runtime acceptance evidence.
- **Static analysis:** no approved analyzer or complete import-DAG analyzer is installed. Static confirmation is limited to source inspection and `git diff --check`.

## Owner decisions and manager reassignment

The attached owner authorization resolves DEC-01 through DEC-05: civil date/time semantics, numeric quality fields and rounding, project visual identity/revisions/authorization, the Natural Earth source direction subject to exact licensing verification, and necessary free dependencies subject to licensing/platform fit. No additional product-semantics decision is needed for the repairs in this report. DEC-04 still requires authoritative evidence for the exact geometry asset before acquisition or use.

Manager reassignment is needed for the absent import/XLSX/relational-provider/HTTP implementations, actual application-root composition, remaining D02 packaging/licensing evidence and the approved M conformance corpus. These exceed a safe local architect repair in this branch. No manager or worker was launched by this mission.

## Final recommendation

**Do not close W02 programming. A continuation S05 is required.** S05 should bind the application root and visual-spec authority, assign the missing D03 implementations, resolve Windows redistribution evidence, and verify F087’s exact official asset/license/version/hash or defer it formally. Then run the approved static analysis on the integrated head. This recommendation is not a request to start W03; W03 remains gated. Even after source completion, functional acceptance remains separate and requires the owner-authorized Part B execution phase.

## Diff inventory

The pre-delivery diff changes 74 files: 56 production source files (+1,004/−18 lines), 15 test files (+483/−37 lines), and 3 documentation files (+127/−25 lines, including this report). The two earlier S04 delivery reports remain unmodified; the historical closure report has only a supersession note.

## GitHub delivery record

The reviewed branch, exact commit, independent Draft PR and Issue #1 comment are recorded after the delivery commit is created. No merge to Main, branch deletion, history rewrite, W03 work or GitHub Actions execution is authorized or performed.
