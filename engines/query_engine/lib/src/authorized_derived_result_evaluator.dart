import 'package:dashboard_connection_engine/connection_engine.dart'
    show CompositeSourceGrantSet, QueryExecutionMode, QueryModePolicy;
import 'package:dashboard_security_engine/security_engine.dart';

import 'current_transform_pipeline_resolver.dart';
import 'registered_query_lineage.dart';
import 'result_page_authority_metadata.dart';

typedef AuthorizeDerivedMaterialization = Future<EngineResult<void>> Function(
  List<ResultSchemaProvenance> schemas,
  OperationContext context,
);

typedef ResolveTransformOutputColumns = Future<List<QueryColumn>?> Function(
  TransformPlan plan,
  Map<String, List<QueryColumn>> inputColumns,
  OperationContext context,
);

final class DerivedResultDraft {
  DerivedResultDraft({
    required this.planIdentity,
    required this.page,
    required List<QueryResultRef> parents,
    required List<ResultSchemaProvenance> schemas,
    required Set<ColumnId> authorizedColumnIds,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.intent,
  }) : parents = List<QueryResultRef>.unmodifiable(parents),
       schemas = List<ResultSchemaProvenance>.unmodifiable(schemas),
       authorizedColumnIds = Set<ColumnId>.unmodifiable(authorizedColumnIds);

  final TransformPlanIdentity planIdentity;
  final ErrorAwareResultPage page;
  final List<QueryResultRef> parents;
  final List<ResultSchemaProvenance> schemas;
  final Set<ColumnId> authorizedColumnIds;
  final String projectId;
  final String principalId;
  final String? roleId;
  final int modelRevision;
  final ResultReadIntent intent;
}

/// Computes a derived draft from re-resolved query pages. This class never
/// issues a result reference; the D03 registry remains the sole issuer.
final class AuthorizedDerivedResultEvaluator {
  const AuthorizedDerivedResultEvaluator({
    required this.pipelineResolver,
    required this.transformation,
    this.authorizeMaterialization,
    this.resolveOutputColumns,
    this.compositeModePolicy,
    this.permissionAuthorization,
    this.sourcePrivacyPolicy,
  });

  final RepositoryCurrentTransformPipelineResolver pipelineResolver;
  final ErrorAwareTransformationPort transformation;
  final AuthorizeDerivedMaterialization? authorizeMaterialization;
  final ResolveTransformOutputColumns? resolveOutputColumns;
  final QueryModePolicy? compositeModePolicy;
  final PermissionAuthorizationPort? permissionAuthorization;
  final SourcePrivacyPolicy? sourcePrivacyPolicy;
  static const _lineage = RegisteredQueryLineage();

  Future<EngineResult<DerivedResultDraft>> deriveAuthorized({
    required TransformPlanIdentity identity,
    required TransformPlan callerPlan,
    required Map<String, List<ResultPageLease>> declaredInputs,
    required ErrorAwareQueryResultsPort results,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      if (context.projectId == null ||
          context.principalId == null ||
          context.modelRevision == null) {
        return _denied('result.derivation_scope_unavailable');
      }
      final storedResult = await pipelineResolver.resolve(
        identity.pipelineId,
        expectedRevision: identity.revision,
        context: context,
      );
      if (storedResult is! EngineSuccess<StoredTransformPipeline>) {
        return _denied('result.transform_plan_unavailable');
      }
      final stored = storedResult.value;
      if (identity.schemaVersion != 2 ||
          stored.identity.schemaVersion != 2 ||
          !_samePlan(stored.plan, callerPlan)) {
        return _denied('result.transform_plan_mismatch');
      }
      final plan = stored.plan;
      final declared = plan.declaredInputs;
      if (declared.isEmpty ||
          declared.length != declaredInputs.length ||
          declared.toSet().length != declared.length ||
          !declared.toSet().containsAll(declaredInputs.keys)) {
        return _denied('result.declared_inputs_mismatch');
      }
      if (context.sourceScope.length > 1) {
        final preflight = await authorizeCompositeInputsBeforeRead(
          declaredInputs.values
              .expand((pages) => pages)
              .map(ResultPageAuthorityMetadata.fromLease)
              .toList(),
          context,
        );
        context.checkActive();
        if (preflight is! EngineSuccess<void>) {
          return EngineResult.failure(
            (preflight as EngineFailed<void>).failure,
          );
        }
      }
      final pages = <String, ErrorAwareResultPage>{};
      final inputLeases = <ResultPageLease>[];
      final inputRefs = <String>{};
      var ancestryCount = 0;
      for (final inputId in declared) {
        context.checkActive();
        final supplied = declaredInputs[inputId];
        if (supplied == null ||
            supplied.isEmpty ||
            supplied.length > 256 ||
            inputLeases.length > 256 - supplied.length) {
          return _denied('result.input_page_shape_unsupported');
        }
        final currentPages = <ResultPageLease>[];
        for (final requested in supplied) {
          final scoped = _lineage.scopeForInput(requested, context);
          if (scoped == null)
            return _denied('result.input_authority_unavailable');
          final currentResult = await results.resolveCurrentResultPage(
            requested.ref,
            scoped,
          );
          context.checkActive();
          if (currentResult is! EngineSuccess<ResultPageLease>) {
            return _denied('result.input_authority_unavailable');
          }
          final current = currentResult.value;
          if (current.ref.value != requested.ref.value ||
              !inputRefs.add(current.ref.value) ||
              (current.intent != ResultReadIntent.query &&
                  current.intent != ResultReadIntent.importData) ||
              current.projectId != context.projectId ||
              current.principalId != context.principalId ||
              current.roleId != context.roleId ||
              current.modelRevision != context.modelRevision) {
            return _denied('result.input_authority_unavailable');
          }
          if (current.parentResults.length > 256) {
            return _denied('result.input_lineage_invalid');
          }
          final chainRefs = <String>{};
          for (final ancestor in [...current.parentResults, current.ref]) {
            if (++ancestryCount > 4096 || !chainRefs.add(ancestor.value)) {
              return _denied('result.input_lineage_invalid');
            }
          }
          final revalidated = await results.revalidateResult(
            current.ref,
            scoped,
          );
          context.checkActive();
          if (revalidated is! EngineSuccess<void>) {
            return _denied('result.input_authority_unavailable');
          }
          currentPages.add(current);
          inputLeases.add(current);
        }
        final combined = _combineInputPages(currentPages, context);
        if (combined == null) return _denied('result.input_page_chain_invalid');
        pages[inputId] = combined;
      }
      final lineage = _flattenLineage(inputLeases, context);
      if (lineage == null) return _denied('result.input_lineage_invalid');
      final materialization = authorizeMaterialization;
      final sourceIds = lineage
          .map((schema) => schema.generation.sourceId!)
          .toSet();
      if (sourceIds.length > 1 && materialization == null) {
        return _denied('result.derived_materialization_denied');
      }
      if (materialization != null &&
          await materialization(lineage, context) is! EngineSuccess<void>) {
        return _denied('result.derived_materialization_denied');
      }
      context.checkActive();

      ErrorAwareResultPage? output;
      await for (final item in transformation.evaluateErrorAware(
        plan,
        Map<String, ErrorAwareResultPage>.unmodifiable(pages),
        context,
      )) {
        context.checkActive();
        if (item is! EngineSuccess<ErrorAwareResultPage> || output != null) {
          return _denied('result.transform_evaluation_unavailable');
        }
        output = item.value;
      }
      context.checkActive();
      if (output == null || !output.complete) {
        return _denied('result.transform_incomplete');
      }
      for (final lease in inputLeases) {
        final scoped = _lineage.scopeForInput(lease, context);
        if (scoped == null)
          return _denied('result.input_authority_unavailable');
        final revalidated = await results.revalidateResult(lease.ref, scoped);
        context.checkActive();
        if (revalidated is! EngineSuccess<void>) {
          return _denied('result.input_authority_unavailable');
        }
      }
      final inputColumns = inputLeases
          .expand((lease) => lease.authorizedColumnIds)
          .toSet();
      final outputSchema = output.maskedBatchForErrorAwareProcessing.columns;
      final outputColumns = outputSchema.map((column) => column.id).toSet();
      if (!inputColumns.containsAll(outputColumns)) {
        final expected = await resolveOutputColumns?.call(plan, {
          for (final entry in pages.entries)
            entry.key: entry.value.maskedBatchForErrorAwareProcessing.columns,
        }, context);
        if (!matchTransformOutputColumns(outputSchema, expected)) {
          return _denied('result.output_columns_unavailable');
        }
      }
      context.checkActive();
      final finalPipelineResult = await pipelineResolver.resolve(
        identity.pipelineId,
        expectedRevision: identity.revision,
        context: context,
      );
      context.checkActive();
      if (finalPipelineResult is! EngineSuccess<StoredTransformPipeline> ||
          finalPipelineResult.value.identity.pipelineId !=
              stored.identity.pipelineId ||
          finalPipelineResult.value.identity.revision !=
              stored.identity.revision ||
          finalPipelineResult.value.identity.schemaVersion !=
              stored.identity.schemaVersion ||
          !_samePlan(finalPipelineResult.value.plan, plan)) {
        return _denied('result.transform_plan_changed');
      }
      return EngineResult.success(
        DerivedResultDraft(
          planIdentity: stored.identity,
          page: output,
          parents: inputLeases.map((lease) => lease.ref).toList(),
          schemas: lineage,
          authorizedColumnIds: outputColumns,
          projectId: context.projectId!,
          principalId: context.principalId!,
          roleId: context.roleId,
          modelRevision: context.modelRevision!,
          intent: ResultReadIntent.query,
        ),
      );
    } on Object {
      return _denied('result.transform_derivation_unavailable');
    }
  }

  Future<EngineResult<void>> authorizeCompositeInputsBeforeRead(
    List<ResultPageAuthorityMetadata> requestedPages,
    OperationContext context,
  ) async {
    final modePolicy = compositeModePolicy;
    final authorization = permissionAuthorization;
    final privacy = sourcePrivacyPolicy;
    if (modePolicy == null || authorization == null || privacy == null) {
      return _denied('result.derived_materialization_denied');
    }
    final modes = <String, QueryExecutionMode>{};
    final sessions = <String, SessionRef>{};
    final generations = <String, SourceGenerationStamp>{};
    final scopesBySource = <String, Map<String, RequiredScope>>{};
    final grantsBySource = <String, Map<String, PermissionGrantRef>>{};
    final privacyBySource = <String, SourcePrivacyStamp>{};
    for (final page in requestedPages) {
      context.checkActive();
      if (page.projectId != context.projectId ||
          page.principalId != context.principalId ||
          page.roleId != context.roleId ||
          page.modelRevision != context.modelRevision ||
          !page.expiresAt.isAfter(DateTime.now().toUtc()) ||
          page.schemas.isEmpty) {
        return _denied('result.derived_materialization_denied');
      }
      final intentMode = page.intent == ResultReadIntent.importData
          ? QueryExecutionMode.import
          : (page.intent == ResultReadIntent.query
                ? QueryExecutionMode.directQuery
                : null);
      if (intentMode == null) {
        return _denied('result.derived_materialization_denied');
      }
      for (final schema in page.schemas) {
        final sourceId = schema.generation.sourceId;
        if (sourceId == null ||
            schema.generation.projectId != context.projectId ||
            !context.sourceScope.contains(sourceId) ||
            schema.grants.isEmpty ||
            schema.schemaRevision < 0 ||
            schema.schemaFingerprint.isEmpty) {
          return _denied('result.derived_materialization_denied');
        }
        final previousMode = modes[sourceId];
        final previousSession = sessions[sourceId];
        final previousGeneration = generations[sourceId];
        final previousPrivacy = privacyBySource[sourceId];
        if ((previousMode != null && previousMode != intentMode) ||
            (previousSession != null &&
                previousSession.value != schema.session.value) ||
            (previousGeneration != null &&
                previousGeneration != schema.generation) ||
            (previousPrivacy != null &&
                !_samePrivacy(previousPrivacy, schema.privacy))) {
          return _denied('result.derived_materialization_denied');
        }
        modes[sourceId] = intentMode;
        sessions[sourceId] = schema.session;
        generations[sourceId] = schema.generation;
        privacyBySource[sourceId] = schema.privacy;
        final sourceContext = _sourceContext(context, sourceId);
        final sourceScopes = scopesBySource.putIfAbsent(
          sourceId,
          () => <String, RequiredScope>{},
        );
        final sourceGrants = grantsBySource.putIfAbsent(
          sourceId,
          () => <String, PermissionGrantRef>{},
        );
        var hasTableGrant = false;
        for (final reference in schema.grants) {
          sourceContext.checkActive();
          final result = await authorization.resolveCurrentGrant(
            reference,
            sourceContext,
          );
          if (result is! EngineSuccess<PermissionGrantSnapshot>) {
            return _denied('result.derived_materialization_denied');
          }
          final grant = result.value;
          final operation = intentMode == QueryExecutionMode.import
              ? ReadPermissionOperations.importRead
              : ReadPermissionOperations.queryRead;
          if (grant.ref.value != reference.value ||
              grant.session.value != schema.session.value ||
              grant.generation != schema.generation ||
              grant.principalId != context.principalId ||
              grant.roleId != context.roleId ||
              grant.scope.resource.id.isEmpty ||
              grant.scope.schemaVersion != 1 ||
              grant.scope.operations.length != 1 ||
              grant.checkedAt.isAfter(DateTime.now().toUtc()) ||
              !grant.expiresAt.isAfter(DateTime.now().toUtc())) {
            return _denied('result.derived_materialization_denied');
          }
          // Real SQL leases retain source and database catalog grants as
          // well as table grants. Resolve and validate those catalog grants
          // before reading; only table grants belong in the mode policy.
          final resource = grant.scope.resource;
          if (resource.kind == ReadPermissionOperations.sourceResource ||
              resource.kind == ReadPermissionOperations.databaseResource) {
            final expectedId =
                resource.kind == ReadPermissionOperations.sourceResource
                    ? sourceId
                    : schema.databaseId;
            if (resource.id != expectedId ||
                grant.scope.operations.single !=
                    ReadPermissionOperations.catalogRead) {
              return _denied('result.derived_materialization_denied');
            }
            continue;
          }
          if (resource.kind != ReadPermissionOperations.tableResource ||
              grant.scope.operations.single != operation) {
            return _denied('result.derived_materialization_denied');
          }
          hasTableGrant = true;
          final tableId = resource.id;
          final previousScope = sourceScopes[tableId];
          final previousGrant = sourceGrants[tableId];
          if (previousScope != null &&
              (previousScope.schemaVersion != grant.scope.schemaVersion ||
                  previousScope.resource.kind != grant.scope.resource.kind ||
                  previousScope.resource.id != grant.scope.resource.id ||
                  previousScope.operations
                      .toSet()
                      .difference(grant.scope.operations.toSet())
                      .isNotEmpty ||
                  grant.scope.operations
                      .toSet()
                      .difference(previousScope.operations.toSet())
                      .isNotEmpty ||
                  previousGrant?.value != reference.value)) {
            return _denied('result.derived_materialization_denied');
          }
          sourceScopes[tableId] = grant.scope;
          sourceGrants[tableId] = reference;
        }
        if (!hasTableGrant) {
          return _denied('result.derived_materialization_denied');
        }
      }
    }
    if (modes.length != context.sourceScope.length ||
        !modes.keys.toSet().containsAll(context.sourceScope)) {
      return _denied('result.derived_materialization_denied');
    }
    final sourceGrantSets = <String, CompositeSourceGrantSet>{};
    for (final sourceId in context.sourceScope) {
      final mode = modes[sourceId];
      final generation = generations[sourceId];
      final session = sessions[sourceId];
      final sourceScopes = scopesBySource[sourceId];
      final sourceGrants = grantsBySource[sourceId];
      if (mode == null ||
          generation == null ||
          session == null ||
          sourceScopes == null ||
          sourceGrants == null ||
          sourceScopes.length != sourceGrants.length) {
        return _denied('result.derived_materialization_denied');
      }
      sourceGrantSets[sourceId] = CompositeSourceGrantSet(
        sourceId: sourceId,
        mode: mode,
        session: session,
        generation: generation,
        tableScopes: sourceScopes.values.toList(growable: false),
        grants: sourceGrants.values.toList(growable: false),
      );
    }
    try {
      await modePolicy.validateCompositeAuthorized(
        sources: sourceGrantSets,
        privacyEvidence: privacyBySource.values.toList(growable: false),
        authorization: authorization,
        privacyPolicy: privacy,
        context: context,
      );
      return const EngineResult<void>.success(null);
    } on Object {
      return _denied('result.derived_materialization_denied');
    }
  }

  bool _samePrivacy(SourcePrivacyStamp left, SourcePrivacyStamp right) =>
      left.generation == right.generation &&
      left.label == right.label &&
      left.policyRevision == right.policyRevision &&
      left.labelRevision == right.labelRevision &&
      left.purposeId == right.purposeId &&
      left.audienceId == right.audienceId &&
      left.evidenceId == right.evidenceId;

  OperationContext _sourceContext(OperationContext context, String sourceId) =>
      OperationContext(
        correlationId: context.correlationId,
        requestId: context.requestId,
        cancellation: context.cancellation,
        deadline: context.deadline,
        projectId: context.projectId,
        principalId: context.principalId,
        roleId: context.roleId,
        sourceScope: <String>[sourceId],
        budget: context.budget,
        modelRevision: context.modelRevision,
      );

  ErrorAwareResultPage? _combineInputPages(
    List<ResultPageLease> pages,
    OperationContext context,
  ) {
    if (pages.isEmpty || pages.length > 256) return null;
    final first = pages.first;
    final identity = first.queryPlanIdentity;
    final transformIdentity = first.transformPlanIdentity;
    final isImportLeaf = first.intent == ResultReadIntent.importData;
    if ((isImportLeaf &&
            (identity != null ||
                transformIdentity != null ||
                first.parentResults.isNotEmpty ||
                pages.length != 1)) ||
        (!isImportLeaf &&
            identity == null &&
            (transformIdentity == null || first.parentResults.isEmpty)) ||
        first.pageOrdinal != 0 ||
        first.requestedCursor != null) {
      return null;
    }
    final rowBudget =
        context.budget == null ||
            context.budget!.maxRows > ErrorAwareResultPage.maxRows
        ? ErrorAwareResultPage.maxRows
        : context.budget!.maxRows;
    final byteBudget =
        context.budget == null ||
            context.budget!.maxBytes > ErrorAwareResultPage.maxBytes
        ? ErrorAwareResultPage.maxBytes
        : context.budget!.maxBytes;
    final firstBatch = first.page.maskedBatchForErrorAwareProcessing;
    final rows = <List<TypedValue>>[];
    final issues = <ResultCellIssue>[];
    final warnings = <String>[];
    var measuredBytes = 0;
    for (var index = 0; index < pages.length; index++) {
      final lease = pages[index];
      final batch = lease.page.maskedBatchForErrorAwareProcessing;
      if (lease.intent != first.intent ||
          lease.pageOrdinal != index ||
          !_sameQueryIdentity(identity, lease.queryPlanIdentity) ||
          !_sameTransformIdentity(
            transformIdentity,
            lease.transformPlanIdentity,
          ) ||
          !_sameSchemas(first.schemas, lease.schemas) ||
          !_sameSet(first.authorizedColumnIds, lease.authorizedColumnIds) ||
          !_sameColumns(firstBatch.columns, batch.columns) ||
          batch.rows.any((row) => row.length != batch.columns.length) ||
          (index == 0 && lease.requestedCursor != null) ||
          (index > 0 &&
              (first.executionId == null ||
                  lease.executionId != first.executionId ||
                  lease.requestedCursor !=
                      pages[index - 1]
                          .page
                          .maskedBatchForErrorAwareProcessing
                          .continuation)) ||
          (index < pages.length - 1 &&
              (batch.continuation == null || !batch.partial)) ||
          (index == pages.length - 1 && !lease.page.complete)) {
        return null;
      }
      measuredBytes += lease.page.measuredBytes;
      if (measuredBytes > byteBudget ||
          rows.length > rowBudget - batch.rows.length) {
        return null;
      }
      final rowOffset = rows.length;
      rows.addAll(batch.rows);
      issues.addAll(
        lease.page.issues.map(
          (issue) => ResultCellIssue(
            rowIndex: rowOffset + issue.rowIndex,
            columnId: issue.columnId,
            code: issue.code,
          ),
        ),
      );
      for (final warning in batch.warnings) {
        if (warnings.length < 32 && !warnings.contains(warning)) {
          warnings.add(warning);
        }
      }
    }
    try {
      return ErrorAwareResultPage(
        maskedBatch: QueryBatch(
          columns: firstBatch.columns,
          rows: rows,
          partial: false,
          warnings: warnings,
        ),
        issues: issues,
      );
    } on ArgumentError {
      return null;
    }
  }

  bool _sameQueryIdentity(QueryPlanIdentity? left, QueryPlanIdentity? right) =>
      left?.planId == right?.planId &&
      left?.revision == right?.revision &&
      left?.schemaFingerprint == right?.schemaFingerprint;

  bool _sameTransformIdentity(
    TransformPlanIdentity? left,
    TransformPlanIdentity? right,
  ) =>
      left?.pipelineId == right?.pipelineId &&
      left?.revision == right?.revision &&
      left?.schemaVersion == right?.schemaVersion;

  bool _sameSchemas(
    List<ResultSchemaProvenance> left,
    List<ResultSchemaProvenance> right,
  ) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (index) => _lineage.sameSchema(left[index], right[index]),
      ).every((same) => same);

  bool _sameColumns(List<QueryColumn> left, List<QueryColumn> right) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (index) =>
            left[index].id == right[index].id &&
            left[index].name == right[index].name &&
            left[index].logicalType == right[index].logicalType &&
            left[index].nullable == right[index].nullable,
      ).every((same) => same);

  bool _sameSet<T>(Set<T> left, Set<T> right) =>
      left.length == right.length && left.containsAll(right);

  List<ResultSchemaProvenance>? _flattenLineage(
    List<ResultPageLease> inputs,
    OperationContext context,
  ) {
    final byKey = <(String, String), ResultSchemaProvenance>{};
    for (final lease in inputs) {
      if (lease.schemas.isEmpty || lease.schemas.length > 64) return null;
      for (final schema in lease.schemas) {
        final key = (schema.generation.sourceId!, schema.databaseId);
        if (schema.generation.projectId != context.projectId ||
            !context.sourceScope.contains(schema.generation.sourceId))
          return null;
        final prior = byKey[key];
        final merged = prior == null
            ? schema
            : _lineage.mergeSchemaGrants(prior, schema);
        if (merged == null) return null;
        byKey[key] = merged;
      }
    }
    final ordered = byKey.values.toList(growable: false);
    final sourceIds = ordered
        .map((schema) => schema.generation.sourceId)
        .toSet();
    if (ordered.isEmpty ||
        ordered.length > 64 ||
        sourceIds.length != context.sourceScope.length ||
        !sourceIds.containsAll(context.sourceScope))
      return null;
    final first = ordered.first.privacy;
    if (ordered.any(
      (schema) =>
          schema.privacy.label != first.label ||
          schema.privacy.label == SourcePrivacyLabel.unknown ||
          schema.privacy.purposeId != first.purposeId ||
          schema.privacy.audienceId != first.audienceId,
    ))
      return null;
    return ordered;
  }

  bool _samePlan(TransformPlan a, TransformPlan b) {
    if (a.schemaVersion != b.schemaVersion ||
        a.revision != b.revision ||
        !_sameList(a.declaredInputs, b.declaredInputs) ||
        a.steps.length != b.steps.length)
      return false;
    for (var i = 0; i < a.steps.length; i++) {
      final x = a.steps[i], y = b.steps[i];
      if (x.id != y.id ||
          x.operator != y.operator ||
          x.isStructured != y.isStructured ||
          x.inputRef != y.inputRef ||
          !_sameList(x.inputRefs, y.inputRefs) ||
          !_sameTypedMap(x.args, y.args) ||
          !_sameArgumentMap(x.structuredArgs, y.structuredArgs))
        return false;
    }
    return true;
  }

  bool _sameList<T>(List<T> a, List<T> b) =>
      a.length == b.length &&
      List.generate(
        a.length,
        (i) => _sameValue(a[i], b[i]),
      ).every((same) => same);

  bool _sameTypedMap(Map<String, TypedValue> a, Map<String, TypedValue> b) =>
      a.length == b.length &&
      a.keys.toSet().containsAll(b.keys) &&
      a.entries.every((entry) => _sameValue(entry.value, b[entry.key]));

  bool _sameArgumentMap(
    Map<String, TransformArgument> a,
    Map<String, TransformArgument> b,
  ) =>
      a.length == b.length &&
      a.keys.toSet().containsAll(b.keys) &&
      a.entries.every((entry) => _sameArgument(entry.value, b[entry.key]!));

  bool _sameArgument(TransformArgument a, TransformArgument b) {
    if (a is ScalarTransformArgument && b is ScalarTransformArgument) {
      return _sameValue(a.value, b.value);
    }
    if (a is ListTransformArgument && b is ListTransformArgument) {
      return _sameArgumentList(a.values, b.values);
    }
    if (a is RecordTransformArgument && b is RecordTransformArgument) {
      return _sameArgumentMap(a.fields, b.fields);
    }
    return false;
  }

  bool _sameArgumentList(
    List<TransformArgument> a,
    List<TransformArgument> b,
  ) =>
      a.length == b.length &&
      List.generate(
        a.length,
        (i) => _sameArgument(a[i], b[i]),
      ).every((same) => same);

  bool _sameValue(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is TransformInputRef && b is TransformInputRef)
      return a.kind == b.kind && a.id == b.id;
    if (a is String && b is String) return a == b;
    if (a is NullValue && b is NullValue) return true;
    if (a is BooleanValue && b is BooleanValue) return a.value == b.value;
    if (a is IntegerValue && b is IntegerValue) return a.value == b.value;
    if (a is DecimalValue && b is DecimalValue) return a.value == b.value;
    if (a is TextValue && b is TextValue) return a.value == b.value;
    if (a is DateTimeValue && b is DateTimeValue)
      return a.value.toUtc() == b.value.toUtc();
    if (a is DateOnlyValue && b is DateOnlyValue) return a.value == b.value;
    if (a is TimeOnlyValue && b is TimeOnlyValue) return a.compareTo(b) == 0;
    if (a is BinaryValue && b is BinaryValue)
      return _bytesEqual(a.value, b.value);
    return false;
  }

  bool _bytesEqual(List<int> a, List<int> b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => a[i] == b[i]).every((same) => same);

  static EngineFailed<DerivedResultDraft> _denied(String code) =>
      EngineFailed<DerivedResultDraft>(
        EngineFailure(
          code: code,
          message: 'Authorized result derivation is unavailable.',
        ),
      );
}

bool matchTransformOutputColumns(
  List<QueryColumn> actual,
  List<QueryColumn>? expected,
) =>
    expected != null &&
    actual.length == expected.length &&
    actual.indexed.every((entry) {
      final candidate = expected[entry.$1];
      final column = entry.$2;
      return column.id == candidate.id &&
          column.name == candidate.name &&
          column.logicalType == candidate.logicalType;
    });
