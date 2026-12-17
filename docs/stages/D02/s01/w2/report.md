# D02/S01 W2 delivery checkpoint

Worker: W2, branch `dev/D02/s01/w2`, based on reservation commit `e6a153755dabb6db862d31f29b2ac1d7d26b322b`.

## Authored scope and evidence

| F-ID / suite | Authored evidence | Status |
|---|---|---|
| F006 / AC-F006 | `CatalogDiscoveryService` lists source-scoped databases only after exact profile/session generation and `catalog.read` evidence checks; result is bounded and duplicate identities fail closed. Test source checks denial before provider access and authorized page delivery. | Source authored; test NOT RUN |
| F007 / AC-F007 | `CatalogPreviewService` caps pages at 100 rows, verifies selected columns against the current schema fingerprint, checks a current session generation, requires permission evidence/revision stability, and rechecks schema/generation/permissions before each delivered batch; cancellation cancels the upstream stream. Test sources cover a typed authorized page, oversized request, and cancellation without batch delivery. | Source authored; test NOT RUN; D03 binding pending |
| F016 / AC-F016 | Source-scoped base64url database/object/column identities preserve exact qualified components; SQL Server identifier helper quotes each component with bracket escaping. Test source covers same-name objects in separate schemas and safe quoting. | Source authored; test NOT RUN |
| F017 / AC-F017 | SQL Server type mapper preserves decimal precision/scale and marks unknown provider types as `unsupported:<type>`. Host response carries provider type, mapped type, nullability, precision, scale and ordinal. Test source covers decimal and unknown types plus invalid scale. | Source authored; test NOT RUN |
| F138 / AC-F138 | Host lists visible databases with `HAS_DBACCESS` true/false/null mapped to accessible/inaccessible/unknown, without inferring denial from an omitted row. Catalog picker renders the state and defaults missing metadata to Unknown. Test source covers all three states and missing metadata. | Source authored; test NOT RUN |

Authored test files: `connectors/sql_server/test/catalog/sql_server_catalog_metadata_test.dart` covers AC-F016/F017/F138 and projection fingerprint; `connectors/sql_server/host_tests/src/cases/catalog/SqlServerCatalogIdentityCases.cs` covers stable source-scoped IDs, identifier quoting and invalid cursors; `engines/discovery_engine/test/catalog/catalog_discovery_service_test.dart` covers AC-F006 permissions/page scope and stale generation; `engines/discovery_engine/test/catalog/catalog_preview_service_test.dart` covers AC-F007 bounded success, over-limit rejection and cancellation. All are **NOT RUN**.

## Changed path intent

- `connectors/sql_server/lib/src/catalog/**`: stable IDs, safe component quoting, type mapping, page limits, visibility parser.
- `connectors/sql_server/host/src/catalog/**`: bounded read-only database/schema metadata handlers, object/column mapping and deterministic SHA-256 fingerprint including provider object kind.
- `connectors/sql_server/test/catalog/**`, `connectors/sql_server/host_tests/src/cases/catalog/**`: authored identity/type/visibility and host identity cases.
- `engines/discovery_engine/lib/src/catalog/**`: generation and permission guards, catalog pages and bounded preview handoff.
- `engines/discovery_engine/test/catalog/**`: authored AC-F006/F007 gate, typed preview, over-limit, cancellation, and stale-generation cases.
- `apps/dashboard/lib/features/catalog/**`: catalog/database selector, schema object and column picker, preview table, loading/error states and visibility tags.
- `docs/stages/D02/s01/w2/**`: contract draft and this report.

No project manifest, public barrel, host project file, entry point, router, root lockfile, or shared contract was modified. These are serial integration reservations.

## Blockers and limits

- W3 permission operation names and exact resource/evidence semantics remain unfrozen; `catalog.read` and `preview.read` are explicit proposals. The implementation fails closed and compares pre/post report revisions.
- D03 owns the authorized query AST/execute binding. W2 consumes the existing `DiscoveryPort.preview` contract but cannot claim a registered end-to-end SQL Server preview path until D03 and the architect freeze and bind the query transport.
- D01 `SchemaTable` carries no table/view kind, and `SchemaSnapshot` carries no continuation cursor. The host keeps `objectKind` in private transport metadata and fingerprints kind changes, but accurate kind presentation and multi-page schema enumeration are blocked pending architect-approved shared contract extension/serial integration.
- The checkout has no `apps/dashboard` package shell or package registration. Feature sources are therefore unregistered and cannot receive package analyzer coverage until serial app integration.
- Discovery engine and native host test project manifests are reserved and cannot be edited in W2. `package:test` and xUnit test source registration is pending serial integration. `dart`, `flutter`, and `dotnet` are unavailable on PATH in this worker environment; formatting/analyzer/native checks were NOT RUN.
- The native host test helper currently requires its eventual test assembly to grant access to the host-internal identity helper (for example, an explicit friend assembly entry in the reserved project configuration). No project file was changed to add that wiring.
- Test/build/app commands, dependency restore, database access, and runtime execution were NOT RUN.
