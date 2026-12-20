part 'structured_transform_types.dart';

/// Nominal identifiers keep references explicit at engine boundaries.
typedef SourceId = String;
typedef DatabaseId = String;
typedef TableId = String;
typedef ColumnId = String;
typedef MetricId = String;
typedef RequestId = String;
typedef ProjectId = String;
typedef VisualId = String;
typedef RoleId = String;

/// Bounded page request; providers must reject values outside declared limits.
final class PageRequest {
  const PageRequest({required this.limit, this.cursor});
  final int limit;
  final String? cursor;
}

final class Page<T> {
  Page({required List<T> items, this.nextCursor})
    : items = List<T>.unmodifiable(items);
  final List<T> items;
  final String? nextCursor;
}

/// Versioned extension payload used only where G0.1 names a concept but leaves
/// its nested fields to the owning stage specification. Never put secrets here.
class ContractPayload {
  ContractPayload({
    required this.schemaVersion,
    required Map<String, Object?> fields,
  }) : fields = Map<String, Object?>.unmodifiable(fields) {
    if (schemaVersion < 1) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion');
    }
  }
  final int schemaVersion;
  final Map<String, Object?> fields;
}

final class SessionRef {
  const SessionRef(this.value);
  final String value;
}

final class CapabilitySet {
  CapabilitySet({
    required Set<String> operations,
    required Set<String> authModes,
    required Set<String> features,
    required Map<String, String> unsupportedReasons,
  }) : operations = Set<String>.unmodifiable(operations),
       authModes = Set<String>.unmodifiable(authModes),
       features = Set<String>.unmodifiable(features),
       unsupportedReasons = Map<String, String>.unmodifiable(
         unsupportedReasons,
       );
  final Set<String> operations;
  final Set<String> authModes;
  final Set<String> features;
  final Map<String, String> unsupportedReasons;
}

final class ExecutionBudget {
  const ExecutionBudget({
    required this.maxRows,
    required this.maxBytes,
    required this.timeout,
    required this.maxConcurrency,
  });
  final int maxRows;
  final int maxBytes;
  final Duration timeout;
  final int maxConcurrency;
}

/// Required provider operations on one explicit resource scope.
final class RequiredScope {
  RequiredScope({
    required this.schemaVersion,
    required this.resource,
    required List<String> operations,
  }) : operations = List<String>.unmodifiable(operations) {
    if (schemaVersion < 1 || operations.any((operation) => operation.isEmpty)) {
      throw ArgumentError('Invalid required permission scope.');
    }
  }

  final int schemaVersion;
  final SecurityResource resource;
  final List<String> operations;
}

/// Provider-observed operations and redacted evidence for one resource.
final class ObservedGrants {
  ObservedGrants({
    required this.schemaVersion,
    required this.resource,
    required List<PermissionItem> operations,
    required List<PermissionEvidence> evidence,
  }) : operations = List<PermissionItem>.unmodifiable(operations),
       evidence = List<PermissionEvidence>.unmodifiable(evidence) {
    if (schemaVersion < 1) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion');
    }
  }

  final int schemaVersion;
  final SecurityResource resource;
  final List<PermissionItem> operations;
  final List<PermissionEvidence> evidence;
}

final class PermissionEvidence {
  const PermissionEvidence({
    required this.kind,
    required this.reference,
    required this.observedAt,
  });
  final String kind;
  final String reference;
  final DateTime observedAt;
}

enum PermissionState { granted, denied, unknown }

final class PermissionItem {
  const PermissionItem({required this.operation, required this.state});
  final String operation;
  final PermissionState state;
}

/// G0.1 report shape. Evidence references must be redacted and safe to persist.
final class PermissionReport {
  PermissionReport({
    required this.scope,
    required List<PermissionItem> required,
    required List<PermissionItem> observed,
    required List<PermissionItem> unknown,
    required List<PermissionItem> excess,
    required List<PermissionEvidence> evidence,
    required this.checkedAt,
    required this.revision,
  }) : required = List<PermissionItem>.unmodifiable(required),
       observed = List<PermissionItem>.unmodifiable(observed),
       unknown = List<PermissionItem>.unmodifiable(unknown),
       excess = List<PermissionItem>.unmodifiable(excess),
       evidence = List<PermissionEvidence>.unmodifiable(evidence);

  final RequiredScope scope;
  final List<PermissionItem> required;
  final List<PermissionItem> observed;
  final List<PermissionItem> unknown;
  final List<PermissionItem> excess;
  final List<PermissionEvidence> evidence;
  final DateTime checkedAt;
  final int revision;
}

/// Stable source-scoped database identity plus non-secret provider metadata.
final class CatalogDatabase {
  CatalogDatabase({
    required this.schemaVersion,
    required this.sourceId,
    required this.id,
    required this.name,
    Map<String, String> providerMetadata = const <String, String>{},
  }) : providerMetadata = Map<String, String>.unmodifiable(providerMetadata) {
    if (schemaVersion < 1 || sourceId.isEmpty || id.isEmpty || name.isEmpty) {
      throw ArgumentError('Invalid provider catalog database.');
    }
  }

  final int schemaVersion;
  final SourceId sourceId;
  final DatabaseId id;
  final String name;
  final Map<String, String> providerMetadata;
}

final class SchemaColumn {
  const SchemaColumn({
    required this.id,
    required this.physicalName,
    required this.logicalType,
    required this.nullable,
    this.precision,
    this.scale,
  });
  final ColumnId id;
  final String physicalName;
  final String logicalType;
  final bool nullable;
  final int? precision;
  final int? scale;
}

/// A catalog object kind must be supplied by provider metadata, never an ID.
enum SchemaObjectKind { unknown, table, view }

/// Overall catalog visibility is distinct from the current page's contents.
enum SchemaVisibility { unknown, authorizedSubset, complete }

final class SchemaTable {
  SchemaTable({
    required this.id,
    required this.physicalName,
    required List<SchemaColumn> columns,
    this.objectKind = SchemaObjectKind.unknown,
  }) : columns = List<SchemaColumn>.unmodifiable(columns);
  final TableId id;
  final String physicalName;
  final List<SchemaColumn> columns;
  final SchemaObjectKind objectKind;
}

final class SchemaKey {
  SchemaKey({
    required this.id,
    required this.tableId,
    required List<ColumnId> columns,
    required this.isPrimary,
  }) : columns = List<ColumnId>.unmodifiable(columns);
  final String id;
  final TableId tableId;
  final List<ColumnId> columns;
  final bool isPrimary;
}

/// Stable source/database snapshot with explicit revision and page metadata.
/// V1 is legacy/unknown visibility. V2 carries provider-observed visibility and
/// an opaque cursor bound to this source, database and snapshot revision.
final class SchemaSnapshot {
  SchemaSnapshot({
    required this.sourceId,
    required this.databaseId,
    required List<SchemaTable> tables,
    required List<SchemaColumn> columns,
    required List<SchemaKey> keys,
    required this.revision,
    required this.fingerprint,
    this.schemaVersion = 1,
    this.visibility = SchemaVisibility.unknown,
    this.nextCursor,
  }) : tables = List<SchemaTable>.unmodifiable(tables),
       columns = List<SchemaColumn>.unmodifiable(columns),
       keys = List<SchemaKey>.unmodifiable(keys) {
    if (schemaVersion != 1 && schemaVersion != 2) {
      throw ArgumentError('Unsupported schema snapshot version.');
    }
    final cursor = nextCursor;
    if (cursor != null &&
        (cursor.isEmpty || cursor.length > 2048 || cursor.contains('\u0000'))) {
      throw ArgumentError('Invalid schema continuation cursor.');
    }
    if (schemaVersion == 1 &&
        (visibility != SchemaVisibility.unknown ||
            cursor != null ||
            tables.any(
              (table) => table.objectKind != SchemaObjectKind.unknown,
            ))) {
      throw ArgumentError('Catalog metadata requires schema snapshot V2.');
    }
  }

  final int schemaVersion;
  final SourceId sourceId;
  final DatabaseId databaseId;
  final List<SchemaTable> tables;
  final List<SchemaColumn> columns;
  final List<SchemaKey> keys;
  final int revision;
  final String fingerprint;
  final SchemaVisibility visibility;
  final String? nextCursor;
}

enum SchemaChangeKind { added, removed, logicalTypeChanged }

final class SchemaChange {
  const SchemaChange({
    required this.kind,
    required this.tableId,
    required this.columnId,
    this.previousLogicalType,
    this.currentLogicalType,
  });

  final SchemaChangeKind kind;
  final TableId tableId;
  final ColumnId columnId;
  final String? previousLogicalType;
  final String? currentLogicalType;
}

/// Versioned schema-revision transition; owner stages define comparison policy.
final class SchemaDelta {
  SchemaDelta({
    required this.schemaVersion,
    required this.sourceId,
    required this.previousRevision,
    required this.currentRevision,
    required this.previousFingerprint,
    required this.currentFingerprint,
    required List<SchemaChange> changes,
  }) : changes = List<SchemaChange>.unmodifiable(changes) {
    if (schemaVersion < 1 || currentRevision <= previousRevision) {
      throw ArgumentError('Invalid schema revision transition.');
    }
  }

  final int schemaVersion;
  final SourceId sourceId;
  final int previousRevision;
  final int currentRevision;
  final String previousFingerprint;
  final String currentFingerprint;
  final List<SchemaChange> changes;
}

/// Projection references columns from one validated schema revision.
final class Projection {
  Projection({
    required this.schemaVersion,
    required List<ColumnId> columns,
    required this.schemaFingerprint,
  }) : columns = List<ColumnId>.unmodifiable(columns) {
    if (schemaVersion < 1 || schemaFingerprint.isEmpty) {
      throw ArgumentError('Invalid schema projection.');
    }
  }

  final int schemaVersion;
  final List<ColumnId> columns;
  final String schemaFingerprint;
}

/// Tagged scalar values preserve null/decimal semantics across providers.
sealed class TypedValue {
  const TypedValue();
}

final class NullValue extends TypedValue {
  const NullValue();
}

final class BooleanValue extends TypedValue {
  const BooleanValue(this.value);
  final bool value;
}

final class IntegerValue extends TypedValue {
  const IntegerValue(this.value);
  final int value;
}

/// Decimal is represented as a canonical decimal string, never binary float.
final class DecimalValue extends TypedValue {
  const DecimalValue(this.value);
  final String value;
}

final class TextValue extends TypedValue {
  const TextValue(this.value);
  final String value;
}

final class DateTimeValue extends TypedValue {
  const DateTimeValue(this.value);
  final DateTime value;
}

/// Calendar date without a time or timezone. The ISO value is validated at
/// construction and retained byte-for-byte as its canonical representation.
final class DateOnlyValue extends TypedValue
    implements Comparable<DateOnlyValue> {
  DateOnlyValue(this.value) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (match == null) throw ArgumentError.value(value, 'value');
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final date = DateTime.utc(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      throw ArgumentError.value(value, 'value');
    }
  }

  final String value;

  @override
  int compareTo(DateOnlyValue other) => value.compareTo(other.value);

  @override
  bool operator ==(Object other) =>
      other is DateOnlyValue && value == other.value;

  @override
  int get hashCode => value.hashCode;
}

/// Time of day without a date or timezone. Fractional seconds retain up to
/// nine digits so storage and transport do not truncate source precision.
final class TimeOnlyValue extends TypedValue
    implements Comparable<TimeOnlyValue> {
  TimeOnlyValue(this.value) {
    final match = RegExp(r'^(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?$')
        .firstMatch(value);
    if (match == null ||
        int.parse(match.group(1)!) > 23 ||
        int.parse(match.group(2)!) > 59 ||
        int.parse(match.group(3)!) > 59) {
      throw ArgumentError.value(value, 'value');
    }
  }

  final String value;

  BigInt get nanosecondsSinceMidnight {
    final parts = value.split('.');
    final time = parts.first.split(':').map(int.parse).toList();
    final fraction = parts.length == 1 ? '' : parts[1];
    final nanos = int.parse((fraction + '000000000').substring(0, 9));
    return BigInt.from(((time[0] * 60 + time[1]) * 60 + time[2])) *
            BigInt.from(1000000000) +
        BigInt.from(nanos);
  }

  @override
  int compareTo(TimeOnlyValue other) =>
      nanosecondsSinceMidnight.compareTo(other.nanosecondsSinceMidnight);

  @override
  bool operator ==(Object other) =>
      other is TimeOnlyValue && compareTo(other) == 0;

  @override
  int get hashCode => nanosecondsSinceMidnight.hashCode;
}

final class BinaryValue extends TypedValue {
  BinaryValue(List<int> value) : value = List<int>.unmodifiable(value);
  final List<int> value;
}

final class QueryColumn {
  const QueryColumn({
    required this.id,
    required this.name,
    required this.logicalType,
    this.nullable = true,
  });
  final ColumnId id;
  final String name;
  final String logicalType;
  final bool nullable;
}

/// Bounded typed page of query results; no implicit full-table materialization.
final class QueryBatch {
  QueryBatch({
    required List<QueryColumn> columns,
    required List<List<TypedValue>> rows,
    this.continuation,
    required this.partial,
    List<String> warnings = const <String>[],
  }) : columns = List<QueryColumn>.unmodifiable(columns),
       rows = List<List<TypedValue>>.unmodifiable(
         rows.map(List<TypedValue>.unmodifiable),
       ),
       warnings = List<String>.unmodifiable(warnings);
  final List<QueryColumn> columns;
  final List<List<TypedValue>> rows;
  final String? continuation;
  final bool partial;
  final List<String> warnings;
}

final class QueryResultMeta {
  const QueryResultMeta({
    required this.elapsed,
    required this.rows,
    required this.bytes,
    required this.sourceRevision,
    required this.cacheHit,
    required this.complete,
  });
  final Duration elapsed;
  final int rows;
  final int bytes;
  final int sourceRevision;
  final bool cacheHit;
  final bool complete;
}

final class QueryValue extends ContractPayload {
  QueryValue({required super.schemaVersion, required super.fields});
}

final class QueryParameter {
  const QueryParameter({required this.name, required this.value});
  final String name;
  final TypedValue value;
}

final class QueryPredicate extends ContractPayload {
  QueryPredicate({required super.schemaVersion, required super.fields});
}

final class QueryAggregate extends ContractPayload {
  QueryAggregate({required super.schemaVersion, required super.fields});
}

final class QuerySort {
  const QuerySort({required this.columnId, required this.ascending});
  final ColumnId columnId;
  final bool ascending;
}

final class SecurityScope {
  const SecurityScope({required this.principalId, this.roleId});
  final String principalId;
  final RoleId? roleId;
}

/// G0.1 query plan shape; AST and predicate grammar are stage-owned specs.
final class QueryPlan {
  QueryPlan({
    required List<SourceId> sourceScopes,
    required this.ast,
    required List<QueryParameter> parameterValues,
    required List<ColumnId> projection,
    required List<QueryPredicate> filters,
    required List<QueryAggregate> aggregates,
    required List<QuerySort> order,
    required this.limit,
    required this.securityScope,
    required this.revision,
  }) : sourceScopes = List<SourceId>.unmodifiable(sourceScopes),
       parameterValues = List<QueryParameter>.unmodifiable(parameterValues),
       projection = List<ColumnId>.unmodifiable(projection),
       filters = List<QueryPredicate>.unmodifiable(filters),
       aggregates = List<QueryAggregate>.unmodifiable(aggregates),
       order = List<QuerySort>.unmodifiable(order);
  final List<SourceId> sourceScopes;
  final RelationalQueryAst ast;
  final List<QueryParameter> parameterValues;
  final List<ColumnId> projection;
  final List<QueryPredicate> filters;
  final List<QueryAggregate> aggregates;
  final List<QuerySort> order;
  final int limit;
  final SecurityScope securityScope;
  final int revision;
}

final class RelationalQueryAst extends ContractPayload {
  RelationalQueryAst({required super.schemaVersion, required super.fields});
}

final class AuthorizedPlan extends ContractPayload {
  AuthorizedPlan({required super.schemaVersion, required super.fields});
}

final class PlanSummary extends ContractPayload {
  PlanSummary({required super.schemaVersion, required super.fields});
}

final class RelationshipTableRef {
  const RelationshipTableRef({
    required this.id,
    required this.sourceId,
    required this.tableId,
  });
  final String id;
  final SourceId sourceId;
  final TableId tableId;
}

enum RelationshipCardinality { oneToOne, oneToMany, manyToMany }

enum FilterDirection { single, both }

final class RelationshipEdge {
  const RelationshipEdge({
    required this.fromColumn,
    required this.toColumn,
    required this.cardinality,
    required this.direction,
    required this.active,
  });
  final ColumnId fromColumn;
  final ColumnId toColumn;
  final RelationshipCardinality cardinality;
  final FilterDirection direction;
  final bool active;
}

final class RelationshipGraph {
  RelationshipGraph({
    required List<RelationshipTableRef> tables,
    required List<RelationshipEdge> edges,
    required List<ContractPayload> hierarchies,
    this.calendar,
    required this.revision,
  }) : tables = List<RelationshipTableRef>.unmodifiable(tables),
       edges = List<RelationshipEdge>.unmodifiable(edges),
       hierarchies = List<ContractPayload>.unmodifiable(hierarchies);
  final List<RelationshipTableRef> tables;
  final List<RelationshipEdge> edges;
  final List<ContractPayload> hierarchies;
  final ContractPayload? calendar;
  final int revision;
}

final class ModelValidation extends ContractPayload {
  ModelValidation({required super.schemaVersion, required super.fields});
}

final class JoinPath extends ContractPayload {
  JoinPath({required super.schemaVersion, required super.fields});
}

/// V1 scalar step remains available for legacy fixtures and explicit migration.
/// V2 uses the structured constructor, never mixing V1 and V2 fields.
final class TransformStep {
  TransformStep({
    required this.id,
    required this.operator,
    required Map<String, TypedValue> args,
    this.inputRef,
  }) : args = Map<String, TypedValue>.unmodifiable(args),
       structuredArgs = const <String, TransformArgument>{},
       inputRefs = const <TransformInputRef>[],
       isStructured = false;

  TransformStep.structured({
    required this.id,
    required this.operator,
    required Map<String, TransformArgument> structuredArgs,
    required List<TransformInputRef> inputRefs,
  }) : args = const <String, TypedValue>{},
       inputRef = null,
       structuredArgs = Map<String, TransformArgument>.unmodifiable(
         _boundedFields(structuredArgs),
       ),
       inputRefs = _boundedInputRefs(inputRefs),
       isStructured = true {
    if (!_validTransformIdentifier(id) ||
        !_validTransformIdentifier(operator)) {
      throw ArgumentError('Invalid transform step identity.');
    }
    _TransformArgumentBudget().addFields(this.structuredArgs, 1);
  }

  final String id;
  final String operator;
  final Map<String, TypedValue> args;
  final String? inputRef;
  final Map<String, TransformArgument> structuredArgs;
  final List<TransformInputRef> inputRefs;
  final bool isStructured;
}

final class TransformPlan {
  TransformPlan({
    required List<TransformStep> steps,
    required this.revision,
    this.schemaVersion = 1,
    List<String> declaredInputs = const <String>[],
  }) : steps = _boundedSteps(steps),
       declaredInputs = _boundedSourceInputs(declaredInputs) {
    if (schemaVersion != 1 && schemaVersion != 2) {
      throw ArgumentError('Unsupported transform plan version.');
    }
    if (schemaVersion == 1) {
      if (this.declaredInputs.isNotEmpty ||
          this.steps.any((step) => step.isStructured)) {
        throw ArgumentError('Structured transforms require plan V2.');
      }
    } else {
      if (revision < 0) {
        throw ArgumentError('Invalid transform plan revision.');
      }
      _validateStructuredPlan(this);
    }
  }

  final int schemaVersion;
  final List<TransformStep> steps;
  final List<String> declaredInputs;
  final int revision;
}

final class TransformValidation extends ContractPayload {
  TransformValidation({required super.schemaVersion, required super.fields});
}

final class MetricGrain extends ContractPayload {
  MetricGrain({required super.schemaVersion, required super.fields});
}

final class MetricInput extends ContractPayload {
  MetricInput({required super.schemaVersion, required super.fields});
}

final class MetricDatePolicy extends ContractPayload {
  MetricDatePolicy({required super.schemaVersion, required super.fields});
}

final class MetricNullPolicy extends ContractPayload {
  MetricNullPolicy({required super.schemaVersion, required super.fields});
}

/// Definition shape from G0.1; expression and policy internals remain typed
/// extension DTOs until the calculation specification fixes their grammar.
final class MetricDefinition {
  MetricDefinition({
    required this.id,
    required this.expressionAst,
    required this.grain,
    required this.unit,
    required List<MetricInput> requiredInputs,
    required List<ColumnId> dimensions,
    required this.datePolicy,
    required this.nullPolicy,
    required this.revision,
  }) : requiredInputs = List<MetricInput>.unmodifiable(requiredInputs),
       dimensions = List<ColumnId>.unmodifiable(dimensions);
  final MetricId id;
  final ExpressionAst expressionAst;
  final MetricGrain grain;
  final String unit;
  final List<MetricInput> requiredInputs;
  final List<ColumnId> dimensions;
  final MetricDatePolicy datePolicy;
  final MetricNullPolicy nullPolicy;
  final int revision;
}

final class InputSpec extends ContractPayload {
  InputSpec({required super.schemaVersion, required super.fields});
}

final class BindingCandidate extends ContractPayload {
  BindingCandidate({required super.schemaVersion, required super.fields});
}

final class JoinRef extends ContractPayload {
  JoinRef({required super.schemaVersion, required super.fields});
}

final class MetricBinding {
  MetricBinding({
    required this.metricId,
    required List<ColumnId> sourceColumnRefs,
    required List<JoinRef> joins,
    required this.validatedAgainst,
    required this.validationState,
    required this.revision,
  }) : sourceColumnRefs = List<ColumnId>.unmodifiable(sourceColumnRefs),
       joins = List<JoinRef>.unmodifiable(joins);
  final MetricId metricId;
  final List<ColumnId> sourceColumnRefs;
  final List<JoinRef> joins;
  final String validatedAgainst;
  final String validationState;
  final int revision;
}

final class ValidationReport extends ContractPayload {
  ValidationReport({required super.schemaVersion, required super.fields});
}

final class MetricValidation extends ContractPayload {
  MetricValidation({required super.schemaVersion, required super.fields});
}

final class MetricGraph extends ContractPayload {
  MetricGraph({required super.schemaVersion, required super.fields});
}

final class ExpressionAst extends ContractPayload {
  ExpressionAst({required super.schemaVersion, required super.fields});
}

final class TypedExpression extends ContractPayload {
  TypedExpression({required super.schemaVersion, required super.fields});
}

final class TypedResult {
  const TypedResult(this.value);
  final TypedValue value;
}

final class VisualSpec {
  VisualSpec({
    required this.id,
    required this.type,
    required List<VisualBinding> bindings,
    required this.format,
    required this.style,
    required this.interaction,
    required this.revision,
  }) : bindings = List<VisualBinding>.unmodifiable(bindings);
  final VisualId id;
  final String type;
  final List<VisualBinding> bindings;
  final FormatSpec format;
  final VisualStyle style;
  final VisualInteraction interaction;
  final int revision;
}

final class VisualBinding {
  const VisualBinding({required this.role, required this.columnId});
  final String role;
  final ColumnId columnId;
}

final class VisualStyle extends ContractPayload {
  VisualStyle({required super.schemaVersion, required super.fields});
}

final class VisualInteraction extends ContractPayload {
  VisualInteraction({required super.schemaVersion, required super.fields});
}

final class VisualValidation extends ContractPayload {
  VisualValidation({required super.schemaVersion, required super.fields});
}

final class VisualData extends ContractPayload {
  VisualData({required super.schemaVersion, required super.fields});
}

final class FilterIntent extends ContractPayload {
  FilterIntent({required super.schemaVersion, required super.fields});
}

final class DashboardPage {
  const DashboardPage({
    required this.id,
    required this.name,
    required this.sortOrder,
  });
  final String id;
  final String name;
  final int sortOrder;
}

final class DashboardLayout extends ContractPayload {
  DashboardLayout({required super.schemaVersion, required super.fields});
}

final class DashboardTheme extends ContractPayload {
  DashboardTheme({required super.schemaVersion, required super.fields});
}

final class DashboardDocument {
  DashboardDocument({
    required this.id,
    required List<DashboardPage> pages,
    required List<VisualSpec> visuals,
    required this.layout,
    required this.theme,
    required List<ContractPayload> bookmarks,
    required this.revision,
  }) : pages = List<DashboardPage>.unmodifiable(pages),
       visuals = List<VisualSpec>.unmodifiable(visuals),
       bookmarks = List<ContractPayload>.unmodifiable(bookmarks);
  final String id;
  final List<DashboardPage> pages;
  final List<VisualSpec> visuals;
  final DashboardLayout layout;
  final DashboardTheme theme;
  final List<ContractPayload> bookmarks;
  final int revision;
}

final class DashboardCommand extends ContractPayload {
  DashboardCommand({required super.schemaVersion, required super.fields});
}

final class LayoutValidation extends ContractPayload {
  LayoutValidation({required super.schemaVersion, required super.fields});
}

final class SetupState extends ContractPayload {
  SetupState({required super.schemaVersion, required super.fields});
}

final class FilterSelection extends ContractPayload {
  FilterSelection({required super.schemaVersion, required super.fields});
}

final class FilterContext {
  FilterContext({
    required this.reportId,
    this.pageId,
    this.visualId,
    this.roleId,
    required List<FilterSelection> selection,
    required this.revision,
  }) : selection = List<FilterSelection>.unmodifiable(selection);
  final String reportId;
  final String? pageId;
  final String? visualId;
  final RoleId? roleId;
  final List<FilterSelection> selection;
  final int revision;
}

final class EffectiveFilter extends ContractPayload {
  EffectiveFilter({required super.schemaVersion, required super.fields});
}

enum RefreshMode { manual, scheduled, incremental, directQuery }

final class PartitionRange {
  const PartitionRange({required this.start, required this.end});
  final DateTime start;
  final DateTime end;
}

/// Refresh policy fields defined in G0.1; interval semantics use Duration and
/// zone is an IANA identifier.
final class RefreshPolicy {
  const RefreshPolicy({
    required this.mode,
    this.interval,
    this.partitionRange,
    this.retention,
    this.zone,
  });
  final RefreshMode mode;
  final Duration? interval;
  final PartitionRange? partitionRange;
  final Duration? retention;
  final String? zone;
}

final class JobRef {
  const JobRef(this.value);
  final String value;
}

final class RefreshEvent extends ContractPayload {
  RefreshEvent({required super.schemaVersion, required super.fields});
}

final class PerformanceSample extends ContractPayload {
  PerformanceSample({required super.schemaVersion, required super.fields});
}

final class PerformanceReport extends ContractPayload {
  PerformanceReport({required super.schemaVersion, required super.fields});
}

final class Recommendation extends ContractPayload {
  Recommendation({required super.schemaVersion, required super.fields});
}

final class CacheKey {
  const CacheKey(this.value);
  final String value;
}

final class CacheEntry extends ContractPayload {
  CacheEntry({required super.schemaVersion, required super.fields});
}

enum SecurityAction { connect, query, preview, refresh, export, persist }

final class SecurityResource {
  const SecurityResource({required this.kind, required this.id});
  final String kind;
  final String id;
}

final class PolicyDecision extends ContractPayload {
  PolicyDecision({required super.schemaVersion, required super.fields});
}

enum ExportFormat { pdf, csv, pbids, template, project }

enum ExportScope { report, page, visual, data, project }

/// Export request shape from G0.1.
final class ExportRequest {
  const ExportRequest({
    required this.format,
    required this.scope,
    required this.filter,
    this.role,
    required this.revision,
    required this.outputRef,
  });
  final ExportFormat format;
  final ExportScope scope;
  final FilterContext filter;
  final RoleId? role;
  final int revision;
  final OutputRef outputRef;
}

final class ExportArtifact extends ContractPayload {
  ExportArtifact({required super.schemaVersion, required super.fields});
}

final class SafeEvent extends ContractPayload {
  SafeEvent({required super.schemaVersion, required super.fields});
}

final class DiagnosticBundle extends ContractPayload {
  DiagnosticBundle({required super.schemaVersion, required super.fields});
}

final class LocaleTag {
  const LocaleTag(this.value);
  final String value;
}

final class FormatSpec extends ContractPayload {
  FormatSpec({required super.schemaVersion, required super.fields});
}

final class UpdateManifest extends ContractPayload {
  UpdateManifest({required super.schemaVersion, required super.fields});
}

final class Verification extends ContractPayload {
  Verification({required super.schemaVersion, required super.fields});
}

final class UpdatePlan extends ContractPayload {
  UpdatePlan({required super.schemaVersion, required super.fields});
}

final class InputRef {
  const InputRef(this.value);
  final String value;
}

final class OutputRef {
  const OutputRef(this.value);
  final String value;
}

final class ClockToken {
  const ClockToken(this.value);
  final int value;
}

abstract interface class Clock {
  DateTime utcNow();
  Duration elapsedSince(ClockToken token);
}
