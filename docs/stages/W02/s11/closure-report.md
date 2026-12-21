# W02 S11 source closure report

## Result

The S11 source review changes the seven S10 partial rows to `SOURCE_COMPLETE`. The S11 evidence matrix records **66/66 SOURCE_COMPLETE, 0 PARTIAL, 0 BLOCKED, and 0 NOT_IMPLEMENTED** at the source level. This is not functional acceptance: all 66 acceptance decisions remain NOT ACCEPTED, and every test remains NOT RUN under Part A.

## Package A — multi-source production integration

F003, F012 and F113 are wired through the authenticated project bootstrap. `ProjectSourceBundle` is consumed by the source registry and workspace, which enumerate stable project/profile/incarnation identities and route typed relational, SQLite, import and Web API operations. The existing SQL Server route remains available. A project can run without a SQL Server session. SQL Server profile sessions own separate generation, credentials, grant/privacy context, caches/results and cleanup. Revocation, deadline and close paths fail closed and clean up the affected session.

Imported datasets now require durable local owner/privacy authority, immutable dataset lineage and exact `importRead` grants. Cross-source use is authorized against current privacy stamps; no raw result cache or credential is shared across source/user scopes. A source registry test, SQL session-pool tests, native import authority tests, and focused privacy/storage coverage were authored.

## Package B — query execution and composite models

F008’s dashboard refresh path issues a new authorized query, bypasses and invalidates the matching cache, checks cancellation/deadline, revalidates the result, and releases the replaced lease. F010 preserves QueryModePolicy’s security boundary and adds per-source authority checks. Registered result metadata is inspected before any input page is resolved; the metadata contract contains no row payload. Composition remains local and bounded, with authority and privacy rechecks before publication.

F124 validates provider folds against current schema and grants. Safe projections, predicates, supported count forms and bounded aggregate shapes can be issued to the provider. Group overflow is detected with a `maxGroups + 1` sentinel before registration. SUM is left in the local bounded path where provider numeric width or decimal precision/scale equivalence cannot be proven; the implementation returns explicit reason codes. F125 was reviewed with refresh and invalidation. A source-content change that does not alter the provider’s available revision/grant/privacy signals may remain cached until its configured TTL (maximum five minutes); no arbitrary source-content notification contract exists in W02.

## Package C — M production editor

F035 now has a source editor workspace connected to the parser, compiler, revision-aware project pipeline repository and authorized execution route. Validation is side-effect free; save/reopen uses revision CAS and concurrent edits surface conflict. Diagnostics retain source spans. The conformance map covers F018–F034 transformations and existing/new suites cover parser/compiler, edit lifecycle, permissions, errors, NULL, numeric/date values and merge/group/pivot behavior. Provider folds can be attempted through a typed callback. Local fallback occurs only for declared unavailability; rejection does not retry locally.

## Authored tests and static evidence

S11 adds **66 test invocations**: Package A 9, Package B 24, Package C 33. They are written but NOT RUN. No application or test build, application launch, live database connection, or GitHub Actions workflow was run.

On the formatted integrated revision, `flutter analyze --no-pub --fatal-infos` completed with `No issues found!` using Flutter 3.50.3 / Dart 3.14.3. `dart format --output=none --set-exit-if-changed` reported all 55 changed Dart files formatted. `git diff --check` passed. Locked dependency resolution had previously succeeded after the manifest updates and is not a build or test.

## Integration and security review

The principal safeguards are source-scoped identities and sessions, exact typed grants, current privacy evidence, separate credential references, scoped result/cache keys, cancellation/deadline propagation, revocation invalidation, metadata-only preflight, immutable import lineage, bounded local fallback, and rollback/release when registration or execution fails. No auth or privacy guard was removed to enable composition. Connector operations remain read-only.

Remaining review limits: provider-backed non-SQL routes expose typed bounded source operations rather than a universal arbitrary DirectQuery language; grouped SUM is intentionally local because numeric parity is not established; Part B still must execute the authored G0 test inventory and practical acceptance. These are recorded behavior/evidence limits, not hidden deferrals of the source implementation.

## GitHub handoff

The branch is `codex/w02-s11`. The source-and-test integration commit reviewed in this report is `1bf2932c5442d71a7a5a5e13c013e410fb0c7f71`. The PR remains draft and targets `main`; no merge is performed. The final documentation checkpoint commit and pushed PR head are recorded in the GitHub handoff.
