# D02 W2 catalog and projection contract draft

Status: **draft for W02 reconciliation**, not a frozen shared transport contract. Version 1 shapes map to the existing D01 `ConnectorPort`, `DiscoveryPort`, `CatalogDatabase`, `SchemaSnapshot`, `SchemaTable`, `SchemaColumn`, `Projection`, `PageRequest`, `QueryBatch`, `OperationContext`, and `SourceGenerationStamp` types. No source package or public barrel change is implied.

## Request envelope

The current aligned draft uses W1's private framed IPC envelope: `protocolVersion: 1`, unique `requestId`, `operation`, `generation` (`projectId`, `profileId`, `incarnationId`, `profileRevision`, `sourceId`), and `payload`. Responses use W1's `{protocolVersion,requestId,ok,payload}` or typed bounded error shape. This remains a draft pending architect freeze. No connection string, raw SQL, role secret, or provider password is allowed on catalog/schema/preview requests. The connector caller obtains the authoritative profile through `ConnectionProfilePort.getById` before I/O, compares project/profile/provider/incarnation/revision/source scope, repeats that check after I/O, and checks again before handing any value to a consumer. Missing or mismatched values fail closed.

## Catalog discovery

Draft operation names align with W1: `listDatabases` and `schema`. Database listing adds `{page:{limit,cursor?}}`; the implementation must reject non-positive or over-limit page sizes and return only the requested page. Schema reading adds `{databaseId,page:{limit,cursor?}}`; it returns a bounded page of fully qualified database objects and typed column metadata. It never accepts caller SQL. Permission must be established on the source/database scope before returning catalog values; unknown visibility remains unknown and must not be presented as accessible.

Database/table/column identities are opaque, stable, source-scoped IDs. W2's SQL Server draft uses a versioned tag and base64url UTF-8 encoding for each exact component; the same unqualified object or column name in different schemas/tables must have distinct IDs. SQL identifier quoting is a provider-side operation over validated metadata components; a display name or ID is never interpolated as executable SQL. D01 `SchemaTable` has no object-kind field; table-versus-view propagation and a correct UI badge are blocked pending architect-approved shared contract extension/serial integration. Do not encode the kind in an opaque ID or display name.

## Schema revision and fingerprint

The authoritative `SchemaSnapshot` carries provider schema `revision` and `fingerprint`; a `Projection` is valid only when its `schemaFingerprint` equals the current snapshot fingerprint and all selected column IDs belong to that same snapshot. A stale, missing, empty, or unknown fingerprint rejects preview. The host draft is SHA-256 over UTF-8 compact JSON of a canonical ordered array: catalog name, schema name, object name, provider object kind, then columns ordered by provider ordinal, each containing exact name, provider type name, mapped logical type, nullable, precision, and scale. Nulls are explicit. A table/view kind change must change the fingerprint, even though the current D01 public DTO cannot carry the kind to the UI. The architect and W1 must confirm the canonical encoder before the transport contract is frozen.

## Preview and permission gate

Preview uses W1's `execute` operation only after D03 supplies a frozen `AuthorizedPlan`; W02 preview binding is therefore pending and must not be replaced by custom SQL or a W2-invented query payload. A future bounded preview request would require a stable table ID, non-empty projection, expected schema fingerprint, and bounded `{limit,cursor?}`, and would return typed `QueryBatch` pages only. W2 proposes permission operation `preview.read` at the table resource and catalog operation `catalog.read` at the source resource; W3/architect must freeze the canonical operation names and resource IDs. Missing evidence, unknown grants, denial, stale permission revision, cancellation, stale source generation, or a schema fingerprint mismatch prevents delivery. Permission and generation are rechecked after provider I/O and before each preview batch is handed off.

## Binding and blockers

The SQL Server metadata request/response payload schema is draft transport content only; W1 owns framing, authentication and IPC lifecycle. D03 owns query AST/authorization and wire semantics. W2 aligns operation tags and generation fields to W1's draft but does not claim a frozen binding. Until W3 freezes permission names/evidence semantics, W2 fails closed and records the preview/catalog authorization seam as blocked. The existing D01 DTO `SchemaTable` does not separately encode table versus view. W2 records kind propagation and accurate table-versus-view UI as blocked pending an architect-approved shared contract extension; it does not smuggle kind through IDs or display names. The host response carries private `objectKind` metadata and includes kind in the schema fingerprint. D01 `SchemaSnapshot` has no continuation cursor, so multi-page schema enumeration is also blocked pending an architect-approved contract extension/serial integration slot.

All AC-F006/F007/F016/F017/F138 tests in this lane are authored sources only and remain **NOT RUN**.
