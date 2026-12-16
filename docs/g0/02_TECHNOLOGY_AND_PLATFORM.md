# G0.2 — Technology decisions and platform capability matrix
Documentation review: 2026-12-17. Selected design stack below is supported by published documentation, not verified through dependency resolution, builds, runtime tests or clean-machine installation. No paid dependency or mandatory external Windows service approved.

## Chosen stack
- Flutter stable 3.50.0 / bundled Dart 3.14 (baseline candidate, not latest-patch claim); pin exact Flutter artifact and SDK revision in D01 from official archive; Dart Pub Workspaces, one root lockfile, Flutter material widgets, constructor DI + ChangeNotifier/ValueNotifier where needed, pure Dart domain. No state-management framework requirement.
- Drift/SQLite native and Drift WASM browser storage behind StoragePort. Browser worker/wasm assets bundled; persistence capacity/eviction explicitly reported. SQLite local source separate from project store.
- flutter_secure_storage native vault behind VaultPort; no persistent DB secrets in Web. Linux system keyring prerequisites and Apple entitlements must be verified for target packaging.
- file_picker for input/output selection (streams/bytes rather than assuming absolute file paths); csv for CSV; dart:convert for JSON; excel package candidate for XLSX read (bounded archives, verify license and supported cells; no macro execution); http for Web/API; pdf for PDF bytes, bundled redistribution-permitted fonts; fl_chart for supported charts, own widgets for unsupported matrix/gauge/waterfall/funnel/treemap/decomposition etc. No commercial chart library selected.
- Desktop SQL provider host: C#/.NET 10 self-contained, bundled per desktop RID, private IPC, Microsoft.Data.SqlClient, Npgsql, MySqlConnector (MySQL/MariaDB), Oracle.ManagedDataAccess.Core subject to redistribution/support review. Flutter remains app/core; no separate user-installed .NET or ODBC, Docker or server required. .NET gateway uses same provider adapters with HTTPS. Native mobile uses gateway for server databases in initial architecture; direct mobile provider is not claimed. Gateway is optional for Windows and deployed near DB on approved infrastructure, never hosted by us by default. Mobile/Web remote DB access requires reachable gateway; owner approval of deployment/cost needed.
- Maps: offline geometry and attribution-capable renderer; no hard dependency on paid map API. Custom visuals declarative extension specification; no arbitrary downloaded native code or JS execution. Exact extension compatibility scope is a product decision, not Power BI binary visual compatibility claim.

## Source capability design (planned, not tested)
D=direct through bundled desktop provider, L=local file/embedded reader, H=HTTPS gateway for DB network access, A=HTTP API subject to CORS/auth. All are planned pathways, not blanket supported-version claims.
| Source | Windows | macOS | Linux | Android | iOS | Web |
|---|---|---|---|---|---|---|
| SQL Server local/network | D | D | D | H | H | H |
| PostgreSQL | D | D | D | H | H | H |
| MySQL / MariaDB | D | D | D | H | H | H |
| Oracle | D* | D* | D* | H* | H* | H* |
| SQLite | L | L | L | L | L | L (selected file copied read-only into WASM sandbox) |
| Excel XLSX / CSV / JSON | L | L | L | L | L | L |
| Web/API | A | A | A | A | A | A or H for CORS/auth restrictions |

*Oracle release/OS/architecture and license redistribution gate unresolved. Desktop provider auth modes differ; no claim of universal Windows integrated auth outside Windows. SQL Server auth/password and Windows integrated identity where supported, PostgreSQL/MySQL/Oracle password/TLS first design; other modes explicitly capability advertised. Windows x64 first, additional architectures require validation. DB server versions must be pinned in controlled fixture matrix after provider versions selected. Gateway does not bypass database privileges; credentials managed server-side, user/session-specific role scope, TLS, source allowlist, deny arbitrary outbound destinations. Browser cannot open arbitrary database TCP sockets. No local service listens on LAN.

## Compatibility semantics — M/DAX scope approved
F035 M: implement a real parser/evaluator for the transformations F018–F034 using let/in, literals, identifiers, references, supported Table.* functions (SelectColumns, RenameColumns, SelectRows, Sort, TransformColumnTypes, Distinct, SplitColumn, CombineColumns, ReplaceValue, Group, NestedJoin, Combine, Pivot/Unpivot, error handling). Reject unsupported syntax/functions precisely; no unrestricted network/file calls in formulas. Full Microsoft M library parity not claimed.
F070 DAX: typed parser with arithmetic/comparison/logical operators, measure/column/table references and declared functions for F053–F069 (SUM, AVERAGE, COUNT, DISTINCTCOUNT, MIN/MAX, DIVIDE, IF, CALCULATE with explicit supported filter modifiers, DATEADD/previous period, RANKX, rolling/cumulative equivalents). Specify row/filter context, BLANK, dates, calculated tables and calculation-group precedence in conformance corpus. Unsupported semantics rejected, not approximated silently. Full DAX language/library parity not claimed. F089 declarative custom visuals are not Power BI plugin ABI compatibility. F137 PBIDS: documented single-source version 0.1 JSON connections, protocol/address/mode; export no passwords/tokens; unsupported protocols error; later validate open in actual Power BI Desktop.
Owner approved required M/DAX compatibility rather than full language/library parity and the Windows standalone / Web-mobile gateway direction (see [owner decisions](07_OWNER_DECISIONS.md)). Other compatibility proposals remain subject to material-scope review; no silent omissions.

## Release gates
D01: record exact SDK versions and checksums, resolve one workspace lockfile, inventory dependency license texts and transitive notices; no floating versions after freeze. Select specific provider versions from official supported lifecycles, native RID packages, verify Oracle redistribution terms before shipping. No runtime/build/test execution during Part A; static analysis allowed. If package resolution or static inspection fails, report blocker, never silently swap. Part B: test controlled source versions, TLS/auth, cancellation, read-only enforcement, cold start and clean Windows VM with no manually installed dependencies; platform-specific packaging/runtime evidence before each platform release. Cloud development not a requirement on customer machines.

## Reviewed sources (official documentation/package listings)
- https://docs.flutter.dev/reference/supported-platforms ; https://docs.flutter.dev/release/whats-new ; https://dart.dev/tools/pub/workspaces
- https://pub.dev/packages/drift ; https://pub.dev/packages/drift_flutter ; https://pub.dev/packages/flutter_secure_storage ; https://pub.dev/packages/file_picker
- https://pub.dev/packages/fl_chart ; https://pub.dev/packages/pdf ; https://pub.dev/packages/csv ; https://pub.dev/packages/excel ; https://pub.dev/packages/http
- https://learn.microsoft.com/sql/connect/ado-net/download-microsoft-sqlclient-data-provider ; https://learn.microsoft.com/en-us/dotnet/core/deploying/
- https://www.npgsql.org/doc/basic-usage.html ; https://mysqlconnector.net/ ; https://docs.oracle.com/en/database/oracle/oracle-database/26/odpnt/InstallSystemRequirements.html
- https://developer.mozilla.org/en-US/docs/Web/API/WebSockets_API
- https://learn.microsoft.com/en-us/powerquery-m/ ; https://learn.microsoft.com/en-us/dax/ ; https://learn.microsoft.com/en-us/power-bi/connect-data/desktop-data-sources
Exact dependency version and license lock cannot be asserted until D01 dependency resolution. No externally paid service or library purchase authorized.
