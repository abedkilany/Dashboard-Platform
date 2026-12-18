# W02/S02 binding decisions R1 — architect disposition during active sessions

Owner requested removal of decision blockers while the four managers continue. References: #7835765831 (D03 provider seam), #7835800936 (D02 preview), #7835811369 (D03 sort/schema/privacy), #7835815632 (D04 error side channel). Read alongside the verified W02-C0.3.0 contracts and [provider wire annex](../provider-wire-r1.md).

This is a **normative design addendum**, not a new product baseline or a static/runtime pass. Existing verified architect head 90429591b23ff5e3ef396f8aff207e18bb77b6be, protected main eeb032affb1cc818d95aab9183bae68bcf8dff55, each C/M and all ownership manifests/digests remain unchanged. Implement in existing assigned paths; no rebase, shared/core/lock changes, dependency additions, or copying another lane's files. No engine-to-engine imports/dependencies. Function injection using existing public DTOs allows independent source and authored-test work; actual composition and any additive public core DTO/port changes are architect-only serial work, reviewed separately. No worker imports this document as code or references nonexistent core symbols. Missing injected authorities always fail closed; fixture success is not live acceptance.

## B01 — provider adapter / host method (D02 W1, D03 W1 and W3)

Use the already-frozen public `ConnectorPort` (engine_ports.dart) for connect, listDatabases, schema, grants, execute, cancel and close. In particular **do not invent another public execute API**:

```dart
Stream<EngineResult<QueryBatch>> execute(
  SessionRef session,
  AuthorizedPlan plan,
  OperationContext context,
);
```

AuthorizedPlan V2 is exactly a registered opaque authorizationRef; do not read AST from caller fields or try to send the reference to the host. D03 W3 owns the private registry. Exact injected function shape (implement as a Dart function in the granted query path; D02/D03 connector constructors may accept the same structural function type in their granted paths, no import of another engine):

```dart
typedef ResolveProviderExecuteFrame =
    Future<EngineResult<ContractPayload>> Function(
      SessionRef session,
      AuthorizedPlan plan,
      PageRequest page,
      OperationContext context,
    );
```

Success is a recursively immutable ContractPayload(schemaVersion: 1, fields: exact entire R1 request frame): protocolVersion 1, requestId, operation execute, generation, payload exactly Execute V2 in the annex. The payload is a private in-process envelope until strict encoding; never persist/log it. D03 resolves registered plan/current generation/session/model/schema+fingerprint/privacy/current per-table grant/purpose and parent deadline before deriving one *single-source* subplan and actual opaque page cursor. D03 may issue a registered scoped single-source subplan ref for local composite reads; never pass a composite AST to a host. Distinct bounded child request IDs are tracked to parent execution and session and correlated on responses/cancel; no arbitrary caller-generated cursor, source, operation, physical identifier, scope, SQL, or provider claim. Page limits and total result/intermediate budgets are enforced cumulatively; one bounded frame/page at a time, no automatic unbounded draining. If resolution is unavailable/denied, no I/O.

D03 W3 owns the binder; D02 W1 and D03 W1 own private transport use in their connector grants. Connector validates the binding/session/shape and exact frame, performs strict framing and correlates response; D03 rechecks policy, grant, schema, privacy and generation after I/O and before registering/publishing. Host independently resolves session and canonical provider metadata, checks actual read-only permissions and every AST scan, bound parameters, exact limits/deadline, and typed result; it must not treat trusted-client claims or planId as a bearer token. Execute uses each plan's exact registered read intent (query.read, preview.read or import.read as appropriate); require independent additional grants for multiple intents, never promote preview to query/import. Preview intent supports only bounded single-table scan/project, no arbitrary query/aggregation/join. Apply strictest cap; typed rejection rather than unsafe fallback.

Native private handler signature follows existing SQL Server handler convention, also normative on D03 provider hosts:
```csharp
public Task<object> ExecuteAsync(
    string requestId,
    JsonElement envelope,
    CancellationToken cancellationToken);
```
An async implementation is expected; caller dispatcher validates strict full envelope and exact requestId matches; request JsonElement valid for awaited lifetime or cloned; reject unknown/duplicate keys and invalid tags before I/O. Return exact R1 success/failure envelope as object for serialization, no raw exceptions or SQL. Method exposed only to private fixed dispatcher with authenticated session, bounded state and cancellation/deadline; never a network endpoint. D02 W1 implements SQL Server execute in its existing connection/host grant (e.g. host/src/connection/SqlServerExecuteHostHandler.cs) and wires existing catalog/grants handlers with W2/W3, no new path grant. D03 W1 implements corresponding methods for granted provider hosts; D03 W3 supplies binding/parser and conformance cases, never writes SQL Server paths. Exact native package candidates remain source-only; dependency/license/advisory/RID evidence and Oracle approval remain gates. No restore/test/DB work in S02.

## B02 — catalog preview plan seam (D02 W2 + D03 W3)

D03 W3 implements the following exact method `authorizeCatalogPreview` in an existing query_engine grant, export from its stage-local public barrel where appropriate. D02 W2 injects identical structural function type in discovery, with no new package dependency:
```dart
typedef AuthorizeCatalogPreview =
    Future<EngineResult<AuthorizedPlan>> Function({
      required SessionRef session,
      required SourceGenerationStamp generation,
      required DatabaseId databaseId,
      required TableId tableId,
      required Projection projection,
      required PageRequest page,
      required OperationContext context,
    });
```
D02 already has these types/arguments in CatalogPreviewService. D03 creates a canonical V2 single-table scan/project plan from the trusted current source schema and exact selected ordered columns; empty filters/aggregates/order/params; context model revision and principal/role; preview limit default 100, hard cap 1,000; exactly one requested bounded page. A cursor is only accepted from the previous registered matching preview and invalidated on change or expiry. Independently resolve catalog.read at source and database plus preview.read at selected table; validate selected source/database/table/column/schema fingerprint, generation, context, budget, privacy and request/intent, before issuing a registry ref. No caller-provided QueryPlan or guessed grant; grant scope cannot broaden to query/read of other tables. Recheck all grant refs before and after provider I/O and before resolving/painting. Store preview intent in plan/result registry and restrict consumption to the trusted preview context; no general query/export/import/visual cache promotion. If caller purpose cannot be established, deny.

D02 W2 produces a previewAuthorized path returning Stream<EngineResult<QueryResultRef>> using injected AuthorizeCatalogPreview and existing AuthorizedQueryResultsPort.executeWithProvenance; its trusted render boundary resolves/revalidates refs, checks selected columns and context, subscribes/revokes/releases. Preserve old raw DiscoveryPort.preview as legacy fixture only or fail closed in production; no new successful raw preview route. D02 W2 can implement injection and authored synthetic fixtures immediately; D03 W3 implements actual registry binder. Shared composition later by architect. Do not mark F007 complete without actual binding and authorization evidence.

## B03 — explicit null sort order (D03 W3)

No QuerySort/core revision required: R1 AST sort key {columnId,ascending,nullsFirst} is the only semantic authority for explicit null ordering; public QueryPlan.order is a redundant ordered projection {columnId,ascending}, as already specified in the wire annex. Validate exact count/order/column/direction and boolean nullsFirst; reject missing/unknown/duplicate or conflicting keys, non-final unsupported sorts. Keep a recursively immutable typed/private checked sort key including nullsFirst; compiler/local sort must use that value and explicit portable null ranking. No default based on SQL dialect, no silent loss, no wire field addition. Existing QuerySort and wire order remain unchanged. Author both null directions and asc/desc, omitted/malformed and mismatched mirror cases.

## B04 — current schema + multiple sources + privacy (D03 W2/W3, D02 catalog)

Per-source SchemaSnapshot stays single-source/database by design; QuerySchemaSnapshot is a D03 W3-owned local type, not a shared contract. Use one current schema snapshot for every separately resolved (generation, databaseId), never merge by display name or create a fictitious source/revision. Exact structural injected function shape in W3:
```dart
typedef ResolveCurrentQuerySchema =
    Future<EngineResult<SchemaSnapshot>> Function(
      SessionRef session,
      SourceGenerationStamp generation,
      DatabaseId databaseId,
      List<TableId> tableIds,
      OperationContext context,
    );

typedef ResolveCurrentSourcePrivacy =
    Future<EngineResult<SourcePrivacyStamp>> Function(
      SourceGenerationStamp generation,
      OperationContext context,
    );
```
Schema resolver uses catalog/connector on the same trusted session and checks current generation, exact resource/grants, required table/column coverage, V2 revision/fingerprint; bounded scoped lookup or bounded pages with a single stable fingerprint. It may return the verified required subset (authorizedSubset), never fabricate full catalog visibility or treat absent data as grant; reject incomplete selected metadata. D02 W2 supplies SQL catalog binding function; D03 W1/W2 supply provider/file/API schema adapters within respective grants; composition injects source-aware dispatch later, no engine import. W3 builds a local immutable multi-source registry view with each source stamp, databaseId, revision, fingerprint, exact owned table/column identities and model relationship; canonical ordered tuples, compare each exactly on authorize, cache, I/O and handoff; use canonical length-delimited/JSON tuple encoding for keys without relying on Dart hashCode or adding a dependency. Any optional digest is supplemental, not a substitute for exact tuple checks. Multiple databases require distinct per-database entries; QueryResultLease per-source provenance retains all grants and the private result registry retains all schema tuples. If public lineage shape cannot faithfully represent independent database revisions for a single source, deny that execution until architect serial extension, rather than collapse revisions. Opaque IDs must resolve uniquely in trusted model; ambiguous table/column aliases reject. Per-host AST is single-source only. Local-only inner/left join between separately authorized sources under exact active model relationship, strict same-known label + purpose/audience, intermediate budget and no cross-source pushdown. Reject stale/changed tuple or unsupported cross-source semantics.

D03 W2 implements the privacy resolver in its existing source_privacy grant, returns current SourcePrivacyStamp only after authoritative current project/principal/role/source/model/request policy authorizes the actual materialization purpose/audience. Those IDs and revisions/evidence are derived from trusted policy, never inferred from label, fabricated from context/DTO, or accepted from UI. Same label is necessary but not sufficient; W3 separately re-resolves exact grants and checks current policy+label+purpose+audience evidence for every source on all handoffs, caches and local combination. If no durable trusted policy/relationship/schema adapter exists, inject fail-closed binding and author fixtures; record remaining serial composition blocker. No new core contract, no public security barrel edit. F010/F113 partial until real binding; negative cases for stale schema, duplicate identity, policy revoke, different-purpose/audience, unknown label, source-scope confusion and partial reads.

## B05 — typed error side channel (D04 W1/W2/W3; D03 derived boundary)

No change to QueryBatch or sealed TypedValue during active S02. W3 sole owner of operator_protocol.dart defines the shared **stage-local** work envelope for W1/W2/W3:
```dart
// Constructor names/fields are normative; implementation checks bounds
// and makes immutable defensive copies.
final class TransformCellIssue {
  // required named rowIndex, columnId, code
  final int rowIndex;
  final ColumnId columnId;
  final String code;
}
final class TransformErrorPage {
  // required named batch, issues
  final QueryBatch batch;
  final List<TransformCellIssue> issues;
}
```
Exact field contracts: rowIndex zero-based within this page, existing columnId, one issue per cell, bounded known safe code (e.g. conversion.invalid, conversion.overflow, operator.domain, operator.error; mapping from existing BasicRowIssue reviewed by W1/W3, no raw provider exception/row value). Both fields immutable, max 4,096 issues AND existing per-page/intermediate/byte bounds; validate row/column ranges, unique coordinates and known code; overflow typed failure instead of truncation. Error-bearing cell has a masked NullValue placeholder in the internal batch ONLY; issues are mandatory and the placeholder is never a real null, zero or ordinary scalar. Never hand the raw batch alone to another operator, live registry, persistence or UI. If an error cannot be tied to a verified cell, return typed failure; no invented error coordinates. W1 may retain existing BasicRowIssue type and convert at W3 binding; W3 writes the shared envelope/dispatcher, W1/W2 consume or adapt in assigned paths only; no engine-private cross-import.

Exact stage-local method shape for W3 evaluator:
```dart
Stream<EngineResult<TransformErrorPage>> evaluateStructuredWithErrors(
  TransformPlan plan,
  Map<String, TransformErrorPage> declaredInputs,
  OperationContext context,
);
```
D04 W3 coordinates W1/W2; remap row/column issue coordinates on projection/reorder/filter/join/append, retain origin lineage privately where necessary, mask values during evaluation, propagate/fail on unsupported operation with issues; never silently drop issues unless explicitly removed by an authorized operation with correct semantics. Table.SelectRowsWithErrors selects actual erroneous rows (optional columns restrict error selection) and preserves their issues. Table.Profile computes valid-value/null/error distributions distinctly, explicit partial/sample coverage, no error counted as null/zero or exact totals from incomplete input. Author tests for column-restricted selection, same-row multiple cell issues, row reindex, errors vs actual null, overflow, partial and denied publication.

Existing StructuredTransformationPort.evaluateStructured returning QueryBatch may emit success only when resulting issues are empty after explicit supported semantics; otherwise typed failure (e.g. transform.error_side_channel_required). No conversion of an error-bearing output into a successful raw batch or unregistered result. D03 may consume clean transformed data only through trusted existing derived-authorization lineage; architect serial integration must add reviewed cross-engine error-aware public result representation and D03 validation/registry and D08 render handling before production error-bearing handoff. Until that exists F025/F033/F035 error-bearing **production** acceptance remains partial; W1/W3 local semantics and authored cases proceed now. D08 must not render masked placeholders or invent an error result.

## Disposition/coordination

D02/D03/D04 managers implement the decisions within their existing exact grants immediately; publish concrete callable signatures/case-path evidence and remaining genuine blockers in Issue #1. The function types are structurally identical but injected, not cross-engine dependency; do not duplicate public DTO classes. D08 continues own work unchanged; obey authorization and fail-closed outputs, report any new seam. No manager/worker writes shared files, no change to manifest, pinned C/M, timebox, SDK policy, main or contract PR. No tests run/build/app/DB/Actions or stage acceptance authorized. Architecture specification alone is not compilation or completion; missing trusted composition or dependency evidence remains pending for serial architect review.
