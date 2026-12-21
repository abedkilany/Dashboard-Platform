# W02 S11 engineering decisions

## Baseline and scope

- Starting branch: `codex/w02-s10`
- Starting commit: `55843b803e2c6cec4f12748fd0fa874eb6cbf618`
- Working branch: `codex/w02-s11`
- PR: #35, draft against `main`
- Scope: close the seven S10 partials F003, F008, F010, F012, F035, F113 and F124. Preserve the accepted F001–F150 baseline and the 59 prior W02 source-complete rows.

All source status decisions are Part A source assessments. No functional acceptance is marked accepted and no tests were executed.

## Decisions

1. `ProjectSourceBundle` is the registry input for the authenticated bootstrap. A stable source identity binds provider, project, profile and incarnation. Profiles receive independent capabilities, context, grants, privacy evidence, credential references, deadlines and cleanup. Existing SQL Server composition remains supported; source-only projects do not require a SQL session.
2. SQL Server sessions are profile-scoped. Revalidation, invalidation, result/cache cleanup, and close/discard target the affected profile session. Non-SQL relational, SQLite, local-import and Web API sources use declared typed routes; no credentials are inferred from caller-supplied source text.
3. Imported datasets require a durable, encrypted owner/privacy authority record, immutable dataset revision/schema and current per-dataset `importRead` grant. Existing data without this authority record fails closed. Local and profile-backed authorization/privacy are dispatched by typed source identity.
4. Composite execution keeps the QueryModePolicy security boundary. It requires per-source current session/generation and table-grant authority and exact privacy compatibility. A separate metadata-only preflight reads no page payload and runs before derivation resolves any input page. Authority and privacy are rechecked before publication.
5. DirectQuery refresh invalidates the exact scoped cache entry and executes the registered provider route with cache bypass. The refreshed result is reauthorized before display, and the previous result lease is released.
6. Folding is admitted only for validated, schema-bound operations with established null/type and result-bound behavior. Grouped folding uses a `maxGroups + 1` overflow sentinel rejected before result registration. Numeric SUM remains bounded local when provider width/precision/scale parity is unavailable; these fallback outcomes have explicit reason codes.
7. M source is stored using the same revision/CAS pipeline contract as transformation plans. The editor validates source without persistence side effects, exposes parser/compiler locations, saves/reopens with revision checks, and executes only through current workspace authority. Provider folding is an optional typed outcome: only unavailable plans may use bounded local derivation; rejection fails closed.
8. The new and changed test sources are authored evidence, not passing runtime evidence. All remain NOT RUN; all functional acceptance decisions remain NOT ACCEPTED.

## Dependency and licensing review

The only dependency manifest changes raise the `test` dev dependency to `^1.32.0` to resolve the existing `flutter_test` constraint across workspace packages. No connector runtime dependency was added. The lockfile was refreshed by locked dependency resolution. Dependency resolution is not a test or application build. No source data or credentials were added.

## Out of scope

No W03 work, main merge, branch deletion, app build/launch, database connection, Actions run, or test execution was performed. This Part A change does not claim runtime acceptance or release readiness.
