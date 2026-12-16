# G0.1 — Architecture and contract specification
Status: design specification, pending final readiness review. No implementation exists.

## Architecture
Flutter/Dart application with 21 named engine packages, separate connector/platform packages, and pure Dart contracts. D01 owns public interfaces and package manifests; each later stage owns implementation and feature-specific tests. Use constructor injection, no global mutable service locator. All platform APIs hidden behind ports; web builds must not transitively import dart:io or dart:ffi. A native provider host is an adapter, not the core. See PARALLEL_EXECUTION.md for primary stage ownership.

Dependency arrows point from consumer to supplier:
- core/contracts → Dart SDK only; core/testing → contracts, test SDK (development only).
- Every engine → core/contracts. Engine-to-engine imports are prohibited by default; exchange typed DTOs and injected ports. Engines implement their respective ports. No direct dependency on connectors, platforms, app or other engine implementations.
- connectors → core/contracts, packages/gateway_protocol (remote adapters only), selected driver library or host transport. Each connector independent of others.
- platforms → core/contracts and selected platform plugins; no engine or application dependencies.
- gateway_protocol → core/contracts; separate provider host/gateway consumes the wire schema, not Dart packages.
- packages/design_system → Flutter and core/contracts for presentation types only.
- apps/dashboard feature presentation → Flutter, core/contracts, design_system, feature use cases via public ports; no native imports. Feature packages/dirs cannot import one another's private implementation.
- apps/dashboard/bootstrap → public APIs of engines, platform/connector factory and feature registrations; sole composition root. Conditional imports select native or browser adapters.
- integration tests → composed app and core/testing; no production dependence on test fixtures.
- distribution → packaged artifacts only. tools → metadata/config; never production dependencies.

Verify actual pubspec graph AND Dart import graph; reject cycles, unapproved package edges, cross-package lib/src imports, IO in domain, and implicit shared file writes. No promise of graph independence until D01 manifests and guard are reviewed.

## Contract conventions
The signatures below are API design, not code files. All futures return Result<T> (sealed Ok<T>/Err), domain errors include code, safe message, correlation ID, retryable flag, structured redacted fields. Never expose secrets or full SQL literals. Stream failures use terminal typed Result event; no unbounded materialization. Cancellation token and deadline included in OperationContext. IDs immutable opaque strings; UUID v4 for local objects, source-scoped stable native identity when available, canonical qualified names fallback with schema version. Entity revisions optimistic-concurrency checked. All DTOs immutable with explicit schemaVersion. Times UTC, IANA zone for presentation/business dates; decimal/fixed-point money, no binary floating-point for exact financial sums; NULL distinct from zero/empty. Date/time zone, collation, SQL NULL semantics and overflow explicit.

Core DTO shapes:
- OperationContext {requestId, projectId, principalId, roleId?, sourceScope, deadlineUtc, cancellation, budget, modelRevision}; ExecutionBudget {maxRows,maxBytes,timeout,maxConcurrency}; CapabilitySet {operations,authModes,features,unsupportedReasons}; ConnectionProfile {id,provider,endpoint,database?,options,credentialRef,revision}; never raw secrets in profile.
- Catalog {sourceId,databases,revision}; SchemaSnapshot {sourceId,databaseId,tables,columns,keys,revision,fingerprint}; Column {id,physicalName,logicalType,nullable,precision,scale}; PermissionReport {scope,required,observed,unknown,excess,evidence,checkedAt,revision}; each permission GRANTED/DENIED/UNKNOWN, never assume missing metadata is DENIED.
- QueryPlan {sourceScopes, typed relational AST, parameterValues, projection, filters, aggregate, order, limit, securityScope, revision}; QueryBatch {typedColumns,rows,continuation,partial,warnings}; QueryResultMeta {elapsed,rows,bytes,sourceRevision,cacheHit,complete}; no raw SQL accepted from UI.
- TransformPlan {steps:[id,operator,args,inputRef],revision}; RelationshipGraph {tables,edges,cardinality,direction,active,hierarchies,calendar,revision}; MetricDefinition {id,expressionAST,grain,unit,requiredInputs,dimensions,datePolicy,nullPolicy,revision}; MetricBinding {metricId,sourceColumnRefs,joins,validatedAgainst,validationState,revision}; FilterContext {report,page,visual,role,selection,revision}.
- VisualSpec {id,type,bindings,format,style,interaction,revision}; DashboardDocument {id,pages,visuals,layout,theme,bookmarks,revision}; ProjectDocument {id,version,modelRevision,refs}; RefreshPolicy {mode,interval,partitionRange,retention,zone}; ExportRequest {format,scope,filter,role,revision,outputRef}; no credentials in any.
- CredentialRef opaque; SecretEnvelope exists only within vault/connector boundary and must not be serialized to logs, models or browser storage.

## Public port signatures and implementation ownership
Notation C=OperationContext, R<T>=Future<Result<T>>, S<T>=Stream<Result<T>>. Page requests are bounded; revision passed on writes. Auth and policy decisions before access, not after result delivery. Public Dart type signatures must be materialized in D01; acceptance checks below are contract obligations.

| Port / owner | Operations (arguments → result) |
|---|---|
| ConnectionPort / connection | validateProfile(profile,C)→R<CapabilitySet>; open(profile,credentialRef,C)→R<SessionRef>; close(session,C)→R<void>; changeProfile(id,patch,expectedRevision,C)→R<ConnectionProfile>; capabilities(session,C)→R<CapabilitySet> |
| ConnectorPort / connectors | connect(profile,secret,C)→R<SessionRef>; listDatabases(session,page,C)→R<Page<Database>>; schema(session,database,page,C)→R<SchemaSnapshot>; grants(session,scope,C)→R<ObservedGrants>; execute(session,authorizedPlan,C)→S<QueryBatch>; cancel(session,requestId)→R<void>; close(session,C)→R<void> |
| PermissionPort / permission | evaluate(session,requiredScope,C)→R<PermissionReport>; recheck(reportId,C)→R<PermissionReport>; compare(observed,required,C)→R<PermissionReport> |
| DiscoveryPort / discovery | databases(session,page,C)→R<Page<Database>>; snapshot(session,database,C)→R<SchemaSnapshot>; preview(table,projection,page,C)→S<QueryBatch> |
| RelationshipPort / relationship | propose(snapshot,C)→R<RelationshipGraph>; validate(graph,C)→R<ModelValidation>; resolvePath(graph,grain,dimensions,C)→R<JoinPath>; update(graph,expectedRevision,C)→R<RelationshipGraph> |
| TransformationPort / transformation | validate(plan,schema,C)→R<TransformValidation>; compile(plan,C)→R<QueryPlan>; evaluate(plan,boundedInput,C)→S<QueryBatch>; parseM(text,C)→R<TransformPlan> |
| MappingPort / mapping | requirements(metric,C)→R<InputSpec>; suggest(metric,snapshot,graph,C)→R<List<BindingCandidate>>; validate(binding,reference,C)→R<ValidationReport>; approve(binding,evidence,expectedRevision,C)→R<MetricBinding>; impact(snapshotDelta,C)→R<List<MetricId>> |
| KpiPort / kpi | catalog(sector,page,C)→R<Page<MetricDefinition>>; create(def,C)→R<MetricDefinition>; validate(def,C)→R<MetricValidation>; dependencies(id,C)→R<MetricGraph> |
| CalculationPort / calculation | parseDax(text,C)→R<ExpressionAst>; typecheck(ast,model,C)→R<TypedExpression>; compile(metric,binding,filter,C)→R<QueryPlan>; evaluate(expression,rows,filter,C)→R<TypedValue> |
| QueryPort / query | authorize(plan,C)→R<AuthorizedPlan>; execute(plan,C)→S<QueryBatch>; explain(plan,C)→R<PlanSummary>; cancel(requestId,C)→R<void> |
| VisualizationPort / visualization | validate(spec,columns,C)→R<VisualValidation>; prepare(spec,batches,C)→R<VisualData>; interaction(event,C)→R<FilterIntent> |
| DashboardPort / dashboard | create(doc,C)→R<DashboardDocument>; apply(command,expectedRevision,C)→R<DashboardDocument>; validate(doc,C)→R<LayoutValidation>; resumeSetup(project,C)→R<SetupState> |
| FilterPort / filter | apply(context,intent,graph,C)→R<FilterContext>; resolve(context,visual,C)→R<EffectiveFilter>; drill(context,target,C)→R<FilterContext> |
| RefreshPort / refresh | configure(policy,C)→R<RefreshPolicy>; enqueue(scope,C)→R<JobRef>; cancel(job,C)→R<void>; events(job,C)→S<RefreshEvent> |
| PerformancePort / performance | record(sample,C)→R<void>; summarize(scope,C)→R<PerformanceReport>; advise(plan,stats,C)→R<List<Recommendation>> |
| CachePort / cache | get(scopedKey,C)→R<CacheEntry?>; put(scopedKey,boundedResult,C)→R<void>; invalidate(scope,revision,C)→R<void> |
| SecurityPort / security | authorize(action,resource,C)→R<PolicyDecision>; rowPredicate(resource,C)→R<ExpressionAst>; exportDecision(request,C)→R<PolicyDecision>; redact(event)→SafeEvent |
| VaultPort / security | store(secret,C)→R<CredentialRef>; resolve(ref,C)→R<SecretEnvelope>; delete(ref,C)→R<void> |
| StoragePort / storage | open(projectId,C)→R<ProjectDocument>; save(doc,expectedRevision,C)→R<Revision>; transact(changeSet,C)→R<Revision>; migrate(from,to,C)→R<MigrationReport>; exportTemplate(project,C)→R<TemplateBytes>; importTemplate(bytes,C)→R<ProjectDocument> |
| ExportPort / export | export(request,C)→R<ExportArtifact>; cancel(requestId,C)→R<void> |
| DiagnosticsPort / diagnostics | record(safeEvent,C)→R<void>; report(scope,C)→R<DiagnosticBundle> |
| LocalizationPort / localization | locale()→LocaleTag; setLocale(locale,C)→R<void>; format(value,formatSpec,locale)→String |
| UpdatePort / update | check(channel,C)→R<UpdateManifest?>; verify(manifest,artifact,C)→R<Verification>; prepare(verifiedArtifact,C)→R<UpdatePlan> |
| PlatformPort / platforms | capabilities()→CapabilitySet; pickInput(spec,C)→R<InputRef>; openOutput(spec,C)→R<OutputRef>; secureVault()→VaultPort; projectStore()→StoragePort; monotonicClock()→Clock |

Connector transport (desktop child process): framed JSON-RPC over private stdin/stdout, protocol version, handshake, request IDs, bounded batches, cancellation, EOF cleanup, process launched with fixed executable and no user-supplied shell arguments. Secret in private pipe only, never argv/env/log. Gateway transport: authenticated HTTPS, same typed semantics, scoped source alias, request ID and streamed bounded result, no arbitrary SQL or URL proxy. Provider host independently validates allowed read-only operations and authorization scope. Browser never receives DB credential. Protocol schema must specify exact tagged value encodings, decimal as string, datetime ISO UTC, binary base64 with size cap, null explicit. Unknown versions fail closed.

## Composition and integration
D01 defines contracts, fixture implementations (tests only), manifests and registration interfaces. D02/D03/D04/D08 can author against those contracts; D05/D06/D09 after W02 gate; D07 after W03; D10 real composition. W02 reconcile SQL Server query/discovery bindings; W03 reconcile semantic model/RLS/filter/KPI. D10 resolve ALL outstanding bindings and prove via source review and static analysis that production composition contains no fixture adapters. Every port has success, malformed input, denial/cancellation/timeout and version mismatch test sources where applicable. Actual tests remain NOT RUN until Part B. Contract signatures are proposed freeze candidate; toolchain resolution and runtime compatibility remain unverified.
