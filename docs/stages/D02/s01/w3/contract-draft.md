# D02 W3 permission and evidence contract draft

Status: proposed implementation mapping for architect review; operation names and transport schema are not frozen here.

## Reused D01 typed contract

This lane uses the existing `RequiredScope`, `ObservedGrants`, `PermissionItem`, `PermissionState`, `PermissionEvidence`, `PermissionReport`, `PermissionPort`, `SourceGenerationStamp`, and `ConnectionProfilePort` from `dashboard_contracts`. It adds no competing wire DTO. Required operation strings are the architect-frozen vocabulary; current catalog/discovery strings such as `catalog.read` and `preview.read` are proposals only.

`RequiredScope` identifies one versioned `SecurityResource` and the operations required on it. `ObservedGrants` must identify that same resource and supported schema version. Each operation has exactly one state: `granted`, `denied`, or `unknown`. Missing, duplicate, malformed, or `unknown` observations fail closed. A `granted` state is accepted only when the snapshot includes at least one safe, redacted evidence reference. Evidence with credential-like values or raw SQL is removed before a report can leave the engine; if no safe evidence remains, the observation is unknown.

The report's `required` contains the required operation states; `observed` contains the sanitized provider observations; `unknown` lists required operations whose status is absent, duplicated, unknown, or lacks evidence; `excess` lists positively granted operations outside the required scope. Unknown and denied required operations never authorize discovery, preview, or result delivery. Excess write/admin operations are a warning and never widen this application's allowed operation set.

## Generation identity and authorization freshness

Permission observations are scoped to the captured generation tuple:

`(projectId, profileId, incarnationId, profileRevision, sourceId)`

An injected session-generation resolver supplies the captured tuple and profile ID. For every permission I/O, the implementation first calls authoritative `ConnectionProfilePort.getById(profileId, context)`, requiring matching `context.projectId`, stored profile ID, incarnation and revision, plus a non-empty matching source ID. It repeats that lookup after provider I/O and immediately before returning an authorization report. Unknown, deleted, recreated, replaced, cross-project, or changed-source state fails closed.

`PermissionReport.revision` is a monotonic per-session/resource/required-scope revision. It remains stable while sanitized operation states and evidence identity are unchanged; it increments on any grant, denial, unknown-state, or safe evidence-reference change. A change triggers the injected invalidation boundary for sessions, in-flight results and caches before the new report is returned. The timestamp may refresh without changing the permission revision. Revision tracking is currently process-local; an unknown report key after restart is rejected, never reconstructed as authorization. Durable permission snapshots require the architect's serial storage reservation.

The required operation policy is persisted under project data key `security.permissionPolicies`, record schema version 1. Records bind required operations to project/profile/source generation and resource; they contain no credentials or observed rows. Writes preserve other document fields and references and use `ProjectWrite.expectedRevision` plus a per-policy expected revision. Unknown schema, malformed records, stale generation, or either revision conflict fails closed; no automatic retry overwrites a newer edit. Reopening resolves the authoritative profile generation before returning the policy.

For a read or preview, the consumer evaluates permissions before I/O and again after I/O, immediately before handoff. It releases a result only if every required operation is granted in both reports, no unknown/denied required operation exists, the generation remains authoritative, and both reports have the same permission revision. A changed revision discards the pending result. Consumers depend only on the existing public `PermissionPort`; they do not import permission-engine private code.

## Proposed provider observation mapping

The SQL Server provider's `grants` operation returns the D01 `ObservedGrants` shape for the requested typed `SecurityResource`, with bounded evidence referring to the provider metadata source and UTC observation time. It does not execute a write probe, impersonate another principal, request admin elevation, return a principal password or raw SQL, or report missing catalog evidence as denied.

The exact SQL Server operation names and metadata evidence fields remain subject to architect freeze in coordination with D03. W3 does not change `dashboard_contracts`, connector barrels, package manifests, project files, or shared registry.

## Acceptance mapping

- F111: explicit operation scope; reject unsupported scope/version and never elevate.
- F139: return sanitized actual provider observations/evidence; partial/missing evidence becomes unknown.
- F140: compare exact required operations to observations; absent/unknown/denied operations block use.
- F141: report excess granted operations; identify write/admin risks for warning UI without permitting them.
- F142: re-observe against the same captured generation; changed evidence/status advances revision and invalidates dependent state before handoff.

Authored test sources are not executed in Part A. The existing permission-engine package manifest has no test dev dependency, and its public barrel is reserved; package/test registration and barrel integration therefore remain serial architect tasks.
