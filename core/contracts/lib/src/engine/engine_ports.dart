import '../operation/operation_context.dart';
import '../profiles/connection_profile.dart';
import '../security/credential_reference.dart';
import '../security/credential_vault_port.dart';
import '../storage/project_document.dart';
import '../storage/storage_port.dart';
import 'engine_contract.dart';
import 'engine_port_types.dart';

/// Connection engine contract. Credential material only crosses into a provider
/// boundary and is never a member of a persisted profile.
abstract interface class ConnectionPort {
  Future<EngineResult<CapabilitySet>> validateProfile(
    ConnectionProfile profile,
    OperationContext context,
  );
  Future<EngineResult<SessionRef>> open(
    ConnectionProfile profile,
    CredentialReference? credential,
    OperationContext context,
  );
  Future<EngineResult<void>> close(
    SessionRef session,
    OperationContext context,
  );
  Future<EngineResult<ConnectionProfile>> changeProfile(
    String id,
    ConnectionProfilePatch patch,
    String expectedIncarnationId,
    int expectedRevision,
    OperationContext context,
  );
  Future<EngineResult<CapabilitySet>> capabilities(
    SessionRef session,
    OperationContext context,
  );
}

final class ConnectionProfilePatch extends ContractPayload {
  ConnectionProfilePatch({required super.schemaVersion, required super.fields});
}

/// Connector infrastructure shared by source-specific implementations.
abstract interface class ConnectorPort {
  Future<EngineResult<SessionRef>> connect(
    ConnectionProfile profile,
    SecretMaterial? secret,
    OperationContext context,
  );
  Future<EngineResult<Page<CatalogDatabase>>> listDatabases(
    SessionRef session,
    PageRequest page,
    OperationContext context,
  );
  Future<EngineResult<SchemaSnapshot>> schema(
    SessionRef session,
    DatabaseId database,
    PageRequest page,
    OperationContext context,
  );
  Future<EngineResult<ObservedGrants>> grants(
    SessionRef session,
    SecurityResource scope,
    OperationContext context,
  );
  Stream<EngineResult<QueryBatch>> execute(
    SessionRef session,
    AuthorizedPlan plan,
    OperationContext context,
  );
  Future<EngineResult<void>> cancel(
    SessionRef session,
    RequestId requestId,
    OperationContext context,
  );
  Future<EngineResult<void>> close(
    SessionRef session,
    OperationContext context,
  );
}

abstract interface class PermissionPort {
  Future<EngineResult<PermissionReport>> evaluate(
    SessionRef session,
    RequiredScope required,
    OperationContext context,
  );
  Future<EngineResult<PermissionReport>> recheck(
    String reportId,
    OperationContext context,
  );
  Future<EngineResult<PermissionReport>> compare(
    PermissionReport observed,
    RequiredScope required,
    OperationContext context,
  );
}

abstract interface class DiscoveryPort {
  Future<EngineResult<Page<CatalogDatabase>>> databases(
    SessionRef session,
    PageRequest page,
    OperationContext context,
  );
  Future<EngineResult<SchemaSnapshot>> snapshot(
    SessionRef session,
    DatabaseId database,
    OperationContext context,
  );
  Stream<EngineResult<QueryBatch>> preview(
    TableId table,
    Projection projection,
    PageRequest page,
    OperationContext context,
  );
}

abstract interface class RelationshipPort {
  Future<EngineResult<RelationshipGraph>> propose(
    SchemaSnapshot snapshot,
    OperationContext context,
  );
  Future<EngineResult<ModelValidation>> validate(
    RelationshipGraph graph,
    OperationContext context,
  );
  Future<EngineResult<JoinPath>> resolvePath(
    RelationshipGraph graph,
    ContractPayload grainAndDimensions,
    OperationContext context,
  );
  Future<EngineResult<RelationshipGraph>> update(
    RelationshipGraph graph,
    int expectedRevision,
    OperationContext context,
  );
}

abstract interface class TransformationPort {
  Future<EngineResult<TransformValidation>> validate(
    TransformPlan plan,
    SchemaSnapshot schema,
    OperationContext context,
  );
  Future<EngineResult<QueryPlan>> compile(
    TransformPlan plan,
    OperationContext context,
  );
  Stream<EngineResult<QueryBatch>> evaluate(
    TransformPlan plan,
    QueryBatch boundedInput,
    OperationContext context,
  );
  Future<EngineResult<TransformPlan>> parseM(
    String text,
    OperationContext context,
  );
}

abstract interface class MappingPort {
  Future<EngineResult<InputSpec>> requirements(
    MetricDefinition metric,
    OperationContext context,
  );
  Future<EngineResult<List<BindingCandidate>>> suggest(
    MetricDefinition metric,
    SchemaSnapshot snapshot,
    RelationshipGraph graph,
    OperationContext context,
  );
  Future<EngineResult<ValidationReport>> validate(
    MetricBinding binding,
    QueryBatch reference,
    OperationContext context,
  );
  Future<EngineResult<MetricBinding>> approve(
    MetricBinding binding,
    ValidationReport evidence,
    int expectedRevision,
    OperationContext context,
  );
  Future<EngineResult<List<MetricId>>> impact(
    SchemaDelta delta,
    OperationContext context,
  );
}

abstract interface class KpiPort {
  Future<EngineResult<Page<MetricDefinition>>> catalog(
    String sector,
    PageRequest page,
    OperationContext context,
  );
  Future<EngineResult<MetricDefinition>> create(
    MetricDefinition definition,
    OperationContext context,
  );
  Future<EngineResult<MetricValidation>> validate(
    MetricDefinition definition,
    OperationContext context,
  );
  Future<EngineResult<MetricGraph>> dependencies(
    MetricId id,
    OperationContext context,
  );
}

abstract interface class CalculationPort {
  Future<EngineResult<ExpressionAst>> parseDax(
    String text,
    OperationContext context,
  );
  Future<EngineResult<TypedExpression>> typecheck(
    ExpressionAst expression,
    ContractPayload model,
    OperationContext context,
  );
  Future<EngineResult<QueryPlan>> compile(
    MetricDefinition metric,
    MetricBinding binding,
    FilterContext filter,
    OperationContext context,
  );
  Future<EngineResult<TypedValue>> evaluate(
    TypedExpression expression,
    QueryBatch rows,
    FilterContext filter,
    OperationContext context,
  );
}

abstract interface class QueryPort {
  Future<EngineResult<AuthorizedPlan>> authorize(
    QueryPlan plan,
    OperationContext context,
  );
  Stream<EngineResult<QueryBatch>> execute(
    AuthorizedPlan plan,
    OperationContext context,
  );
  Future<EngineResult<PlanSummary>> explain(
    AuthorizedPlan plan,
    OperationContext context,
  );
  Future<EngineResult<void>> cancel(
    RequestId requestId,
    OperationContext context,
  );
}

abstract interface class VisualizationPort {
  Future<EngineResult<VisualValidation>> validate(
    VisualSpec spec,
    QueryBatch columns,
    OperationContext context,
  );
  Future<EngineResult<VisualData>> prepare(
    VisualSpec spec,
    Stream<QueryBatch> batches,
    OperationContext context,
  );
  Future<EngineResult<FilterIntent>> interaction(
    ContractPayload event,
    OperationContext context,
  );
}

abstract interface class DashboardPort {
  Future<EngineResult<DashboardDocument>> create(
    DashboardDocument document,
    OperationContext context,
  );
  Future<EngineResult<DashboardDocument>> apply(
    DashboardCommand command,
    int expectedRevision,
    OperationContext context,
  );
  Future<EngineResult<LayoutValidation>> validate(
    DashboardDocument document,
    OperationContext context,
  );
  Future<EngineResult<SetupState>> resumeSetup(
    ProjectId project,
    OperationContext context,
  );
}

abstract interface class FilterPort {
  Future<EngineResult<FilterContext>> apply(
    FilterContext context,
    FilterIntent intent,
    RelationshipGraph graph,
    OperationContext operation,
  );
  Future<EngineResult<EffectiveFilter>> resolve(
    FilterContext context,
    String visualId,
    OperationContext operation,
  );
  Future<EngineResult<FilterContext>> drill(
    FilterContext context,
    String target,
    OperationContext operation,
  );
}

abstract interface class RefreshPort {
  Future<EngineResult<RefreshPolicy>> configure(
    RefreshPolicy policy,
    OperationContext context,
  );
  Future<EngineResult<JobRef>> enqueue(
    ContractPayload scope,
    OperationContext context,
  );
  Future<EngineResult<void>> cancel(JobRef job, OperationContext context);
  Stream<EngineResult<RefreshEvent>> events(
    JobRef job,
    OperationContext context,
  );
}

abstract interface class PerformancePort {
  Future<EngineResult<void>> record(
    PerformanceSample sample,
    OperationContext context,
  );
  Future<EngineResult<PerformanceReport>> summarize(
    ContractPayload scope,
    OperationContext context,
  );
  Future<EngineResult<List<Recommendation>>> advise(
    PlanSummary plan,
    ContractPayload stats,
    OperationContext context,
  );
}

abstract interface class CachePort {
  Future<EngineResult<CacheEntry?>> get(CacheKey key, OperationContext context);
  Future<EngineResult<void>> put(
    CacheKey key,
    QueryBatch boundedResult,
    OperationContext context,
  );
  Future<EngineResult<void>> invalidate(
    ContractPayload scope,
    int revision,
    OperationContext context,
  );
}

abstract interface class SecurityPort {
  Future<EngineResult<PolicyDecision>> authorize(
    SecurityAction action,
    SecurityResource resource,
    OperationContext context,
  );
  Future<EngineResult<ExpressionAst>> rowPredicate(
    SecurityResource resource,
    OperationContext context,
  );
  Future<EngineResult<PolicyDecision>> exportDecision(
    ExportRequest request,
    OperationContext context,
  );
  SafeEvent redact(SafeEvent event);
}

/// Extends the baseline project metadata port without changing its frozen API.
abstract interface class ProjectLifecyclePort implements StoragePort {
  Future<EngineResult<ProjectDocument>> openProject(
    ProjectId project,
    OperationContext context,
  );
  Future<EngineResult<int>> transact(
    ProjectId project,
    ContractPayload changeSet,
    int expectedRevision,
    OperationContext context,
  );
  Future<EngineResult<ContractPayload>> migrate(
    ProjectId project,
    int fromVersion,
    int toVersion,
    OperationContext context,
  );
  Future<EngineResult<ContractPayload>> exportTemplate(
    ProjectId project,
    OperationContext context,
  );
  Future<EngineResult<ProjectDocument>> importTemplate(
    ContractPayload bytes,
    OperationContext context,
  );
}

abstract interface class ExportPort {
  Future<EngineResult<ExportArtifact>> export(
    ExportRequest request,
    OperationContext context,
  );
  Future<EngineResult<void>> cancel(
    RequestId requestId,
    OperationContext context,
  );
}

abstract interface class DiagnosticsPort {
  Future<EngineResult<void>> record(SafeEvent event, OperationContext context);
  Future<EngineResult<DiagnosticBundle>> report(
    ContractPayload scope,
    OperationContext context,
  );
}

abstract interface class LocalizationPort {
  LocaleTag locale();
  Future<EngineResult<void>> setLocale(
    LocaleTag locale,
    OperationContext context,
  );
  String format(Object value, FormatSpec spec, LocaleTag locale);
}

abstract interface class UpdatePort {
  Future<EngineResult<UpdateManifest?>> check(
    String channel,
    OperationContext context,
  );
  Future<EngineResult<Verification>> verify(
    UpdateManifest manifest,
    InputRef artifact,
    OperationContext context,
  );
  Future<EngineResult<UpdatePlan>> prepare(
    Verification verifiedArtifact,
    OperationContext context,
  );
}

abstract interface class PlatformPort {
  CapabilitySet capabilities();
  Future<EngineResult<InputRef>> pickInput(
    ContractPayload spec,
    OperationContext context,
  );
  Future<EngineResult<OutputRef>> openOutput(
    ContractPayload spec,
    OperationContext context,
  );
  CredentialVaultPort secureVault();
  StoragePort projectStore();
  Clock monotonicClock();
}
