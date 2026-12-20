# W02/S05 Architect source checkpoint

## Disposition

**PARTIAL. W02 remains open; W03 remains on hold.** This checkpoint continues the architect remediation at `f919eea409b9d514fcfea49113c523ecfa8eeaf3`. No F-ID has functional acceptance. No tests, builds, application, database, provider or Actions were run by this work.

## Changes

- Added project-backed privacy rules with generation, project, principal and role checks, revisioned writes and explicit materialization grants. The write authority remains an authenticated host dependency.
- Added project model revision checks and a bounded single-table query issuer using current schema, permissions and privacy. The application composition uses the project-backed privacy, permission, transform and visual stores.
- Added an authenticated SQL startup function and catalog route. Session ownership and preview release/revocation are handled by the route host. Startup still requires the authenticated host to supply storage, vault and current authorization callbacks.
- Added a bounded HTTPS bearer GET transport with explicit redirect handling, byte limits and credential disposal. The current API authority and production credential binding remain to be composed.
- Added isolated local import staging with per-project authorization, bounded writes and atomic publication, plus CSV/JSON and strict OOXML readers. XLSX reading rejects formulas, external relationships, active content and unsupported cells. Numeric XLSX values retain their original text. Also added a Drift SQLite adapter and transactional store port for a dedicated local-source database, with row-count publication, project scoping, current grant checks and rollback tests. The app composes the reader with the SQLite store, but no host instantiates the dedicated DB or registers imported tables with D03 query execution.
- Added authored tests for privacy, query authorization, HTTPS rejection, JSONL staging cleanup, XLSX parsing and SQLite store rollback/isolation. All remain NOT RUN.

## F-ID assessment

The S04 matrix remains the baseline for IDs not listed below. Counts refer to source status only, with functional acceptance NOT ACCEPTED and tests NOT RUN for every ID.

| F-ID | Status | Remaining source work |
|---|---|---|
| F009 | PARTIAL | SQLite-backed transaction and isolation source are now authored. Bind its dedicated platform DB instance, expose imported schemas through D02/D03, and persist/import policy authority. |
| F011 | PARTIAL | Bind the platform input picker and verify workbook compatibility, limits and compressed fixtures. |
| F013 | PARTIAL | Compose a durable current API authority, credential ownership, endpoint policy and paginated source route. Bearer GET is the only authored transport mode. |
| F012 | NOT_IMPLEMENTED | PostgreSQL, MySQL, MariaDB, Oracle and SQLite provider execution and platform distribution remain open. |
| F087 | BLOCKED | Exact Natural Earth geometry, version, redistribution evidence, checksum and attribution remain unverified. |
| F001, F002, F006, F007, F016, F017, F110–F112, F138–F142 | PARTIAL | Bind authenticated host and durable audit/consent policies, complete type mapping and Windows distribution evidence. |
| F003, F010, F113, F125 | PARTIAL | Complete mixed-source execution and local-source/runtime authority composition. |
| F030, F034, F035, F124 | PARTIAL | Full join shapes, integrated model/transform binding, approved M corpus and further proven folding remain open. |
| F049, F071–F086, F088–F089, F096, F104 | PARTIAL | Complete authenticated app/visual routes, approved extension registration and D09 handoff when authorized. |

F018–F029, F031–F033 and F122–F123 remain SOURCE_COMPLETE as previously assessed. Across the 66 IDs the revised source assessment is 17 SOURCE_COMPLETE, 47 PARTIAL, 1 BLOCKED and 1 NOT_IMPLEMENTED. No acceptance is granted.

## Dependency and verification

The Excel package pins `xml: 6.6.1`. Its [published version metadata](https://pub.dev/packages/xml/versions/6.6.1) lists Windows support and its [license](https://pub.dev/packages/xml/versions/6.6.1/license) is MIT. The package lists collection, meta and petitparser as dependencies. Resolve the workspace lockfile and review exact transitive versions and notices before release. Native filesystem and decompression adapters need separate platform verification.

A local review mirror of the 24 changed files at `1562fc7e65694adb0e0e31c3a83346eb02af9046` passed `git diff --cached --check` with exit 0. This checks whitespace and conflict markers in those files. Dart, Flutter and .NET analyzers were unavailable. No compilation or runtime success is established.

## Next gate

Complete the remaining source obligations, especially provider execution, SQLite integration, Windows packaging and geometry evidence. Run the authorized static analysis on the integrated revision when the SDK is available. Review the result before any W02 acceptance. Part B tests and W03 admission remain separately gated. Main was not modified.
