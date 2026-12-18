# D03/S02 W1 implementation boundary and blockers

**Status: PARTIAL.** This work adds source-level provider request bounds and test sources. It does not claim that PostgreSQL, MySQL, MariaDB, Oracle, or SQLite provider adapters are operational.

## Confirmed boundary

- The frozen W02-C0.3.0 provider wire annex defines the common frame, generation, execute V2 payload, success page, and scalar tag shapes. The D03/S02 mission requires a native host using those shapes.
- `AuthorizedPlan` in `core/contracts/lib/src/engine/engine_port_types.dart` is an opaque `ContractPayload`; there is no frozen Dart provider-adapter method, host dispatch interface, or .NET host project contract in the repository.
- The runtime environment has no `dotnet`, Flutter, or Dart executable on PATH. W02-R1 permits source and authored-test work to continue while local static verification remains NOT RUN. The D03 mission disallows dependency restore/build until a separate dependency gate.
- Provider package candidates in the mission have not been resolved, locked, or license/advisory-reviewed in this worker lane. The reserved package manifests and root lock were not changed.

Without an approved adapter method/interface and dependency gate, adding a driver host would require inventing a protocol binding and could not be compiled or resolved. That host work is therefore blocked for this checkpoint and requires architect direction. No provider connections were attempted.

## Oracle

Oracle remains within F012 and is not silently omitted. The exact managed/native package version, Windows RID/native deployment shape, redistribution terms, transitive dependency notices, and resolved lock evidence remain unverified. Do not ship or register an Oracle adapter until the architect records official-source licensing and redistribution clearance and approves the dependency gate.

## Source/test work delivered

- PostgreSQL, MySQL and MariaDB: provider-specific policies enforce request correlation IDs, 1–500 page size, a 1,000 row ceiling, 2 MiB internal byte ceiling, and 30 second timeout. Their typed parameter validators accept only the frozen scalar tags, reject duplicate names, noncanonical decimals, non-UTC timestamps and binary parameters, and bound the encoded parameter list.
- MariaDB's existing explicit server identity policy remains separate; MySQL protocol compatibility is not treated as MariaDB identity.
- SQLite: `sqlite_query_policy.dart` enforces the same bounded request envelope and typed scalar constraints. Existing S01 path policy still denies URI open options and requires the host to open read-only with creation/extensions disabled.
- The new `package:test` sources author positive and negative synthetic cases. All tests are **NOT RUN**. Dart formatting/analyzer are **NOT RUN** because the pinned SDK is unavailable on PATH.

These helpers validate bounds and correlation fields only. They do not authorize a caller, validate or compile the checked AST, produce metadata/grants, open a provider, enforce TLS in a driver, or prove a complete result page. F012 remains incomplete pending approved host integration and verification.


## F012 subpart status matrix

| Provider | S02 source in this lane | Driver/host adapter | F012 status |
| --- | --- | --- | --- |
| PostgreSQL | Bounded execute request and typed scalar binding policy; synthetic source cases | No Npgsql host, TLS/auth enforcement, catalog/grants, execution, cancellation, or error translation | Partial / blocked |
| MySQL | Bounded execute request and typed scalar binding policy; synthetic source cases | No MySqlConnector host, TLS/auth enforcement, catalog/grants, execution, cancellation, or error translation | Partial / blocked |
| MariaDB | Bounded execute request and typed scalar binding policy; existing explicit identity policy reused | No MariaDB host or server-specific metadata/grant/execution binding | Partial / blocked |
| Oracle | No provider source; exact version and redistribution unresolved | No adapter or provider support claim | Blocked |
| SQLite | Bounded execute request and typed scalar binding policy; existing path policy reused | No Microsoft.Data.Sqlite host, file-open enforcement, schema/grants, execution, cancellation, or error translation | Partial / blocked |

## Required unblock

Two approvals/evidence groups are needed before the host-provider part can be completed:

1. **Architect-approved adapter seam:** define the typed Dart boundary that maps the existing `ConnectorPort`/`AuthorizedPlan` and `OperationContext` to the frozen private framed protocol, owns the child-process lifetime/cancellation, and translates typed success/failure into `EngineResult`/`QueryBatch`. The wire envelope is fixed, but the repository does not define this adapter API or a .NET host dispatcher contract. Do not add a guessed C# or Dart interface in this lane.
2. **Dependency gate:** approve the exact provider packages and host project references, target framework/RID/native deployment, license and redistribution evidence, lock/transitive graph and advisories for Npgsql 11.0.0, MySqlConnector 3.0.0 and Microsoft.Data.Sqlite 10.0.16 (or architect-approved alternatives). Oracle additionally needs a separately verified exact package/version, supported target/RID, and official redistribution clearance before any support claim. No such evidence was recorded by this worker.

Until both are satisfied, metadata/grants/auth/TLS/query execution and native cancellation are not implemented and F012 remains incomplete. Existing S01 policy files were reused without claiming those guards are enforced by a real provider.
