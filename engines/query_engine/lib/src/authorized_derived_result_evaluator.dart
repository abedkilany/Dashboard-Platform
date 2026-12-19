import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_transform_pipeline_resolver.dart';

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
  });

  final RepositoryCurrentTransformPipelineResolver pipelineResolver;
  final ErrorAwareTransformationPort transformation;

  Future<EngineResult<DerivedResultDraft>> deriveAuthorized({
    required TransformPlanIdentity identity,
    required TransformPlan callerPlan,
    required Map<String, List<ResultPageLease>> declaredInputs,
    required ErrorAwareQueryResultsPort results,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      if (context.projectId == null || context.principalId == null ||
          context.modelRevision == null) {
        return _denied('result.derivation_scope_unavailable');
      }
      final storedResult = await pipelineResolver.resolve(
        identity.pipelineId, expectedRevision: identity.revision, context: context,
      );
      if (storedResult is! EngineSuccess<StoredTransformPipeline>) {
        return _denied('result.transform_plan_unavailable');
      }
      final stored = storedResult.value;
      if (identity.schemaVersion != 2 || stored.identity.schemaVersion != 2 ||
          !_samePlan(stored.plan, callerPlan)) {
        return _denied('result.transform_plan_mismatch');
      }
      final plan = stored.plan;
      final declared = plan.declaredInputs;
      if (declared.isEmpty || declared.length != declaredInputs.length ||
          declared.toSet().length != declared.length ||
          !declared.toSet().containsAll(declaredInputs.keys)) {
        return _denied('result.declared_inputs_mismatch');
      }
      final pages = <String, ErrorAwareResultPage>{};
      final inputLeases = <ResultPageLease>[];
      final inputRefs = <String>{};
      var ancestryCount = 0;
      ResultReadIntent? intent;
      for (final inputId in declared) {
        context.checkActive();
        final supplied = declaredInputs[inputId];
        if (supplied == null || supplied.length != 1) {
          return _denied('result.input_page_shape_unsupported');
        }
        final currentResult = await results.resolveCurrentResultPage(
          supplied.single.ref, context,
        );
        context.checkActive();
        if (currentResult is! EngineSuccess<ResultPageLease>) {
          return _denied('result.input_authority_unavailable');
        }
        final current = currentResult.value;
        if (current.ref.value != supplied.single.ref.value ||
            !inputRefs.add(current.ref.value) ||
            current.intent != ResultReadIntent.query ||
            (intent != null && intent != current.intent) ||
            !current.page.complete ||
            current.projectId != context.projectId ||
            current.principalId != context.principalId ||
            current.roleId != context.roleId ||
            current.modelRevision != context.modelRevision) {
          return _denied('result.input_authority_unavailable');
        }
        if (current.parentResults.length > 64) {
          return _denied('result.input_lineage_invalid');
        }
        final chainRefs = <String>{};
        for (final ancestor in [...current.parentResults, current.ref]) {
          if (++ancestryCount > 4096 || !chainRefs.add(ancestor.value)) {
            return _denied('result.input_lineage_invalid');
          }
        }
        intent = current.intent;
        final revalidated = await results.revalidateResult(current.ref, context);
        context.checkActive();
        if (revalidated is! EngineSuccess<void>) {
          return _denied('result.input_authority_unavailable');
        }
        pages[inputId] = current.page;
        inputLeases.add(current);
      }
      final lineage = _flattenLineage(inputLeases, context);
      if (lineage == null) return _denied('result.input_lineage_invalid');

      ErrorAwareResultPage? output;
      await for (final item in transformation.evaluateErrorAware(
        plan, Map<String, ErrorAwareResultPage>.unmodifiable(pages), context,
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
        final revalidated = await results.revalidateResult(lease.ref, context);
        context.checkActive();
        if (revalidated is! EngineSuccess<void>) {
          return _denied('result.input_authority_unavailable');
        }
      }
      final inputColumns = inputLeases.expand((lease) => lease.authorizedColumnIds).toSet();
      final outputColumns = output.maskedBatchForErrorAwareProcessing.columns
          .map((column) => column.id).toSet();
      if (!inputColumns.containsAll(outputColumns)) {
        return _denied('result.output_columns_unavailable');
      }
      context.checkActive();
      final finalPipelineResult = await pipelineResolver.resolve(
        identity.pipelineId, expectedRevision: identity.revision, context: context,
      );
      context.checkActive();
      if (finalPipelineResult is! EngineSuccess<StoredTransformPipeline> ||
          finalPipelineResult.value.identity.pipelineId != stored.identity.pipelineId ||
          finalPipelineResult.value.identity.revision != stored.identity.revision ||
          finalPipelineResult.value.identity.schemaVersion != stored.identity.schemaVersion ||
          !_samePlan(finalPipelineResult.value.plan, plan)) {
        return _denied('result.transform_plan_changed');
      }
      return EngineResult.success(DerivedResultDraft(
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
      ));
    } on Object {
      return _denied('result.transform_derivation_unavailable');
    }
  }

  List<ResultSchemaProvenance>? _flattenLineage(
    List<ResultPageLease> inputs, OperationContext context,
  ) {
    final ordered = <ResultSchemaProvenance>[];
    final byKey = <(String, String), ResultSchemaProvenance>{};
    for (final lease in inputs) {
      if (lease.schemas.isEmpty || lease.schemas.length > 64) return null;
      for (final schema in lease.schemas) {
        final key = (schema.generation.sourceId!, schema.databaseId);
        if (schema.generation.projectId != context.projectId ||
            !context.sourceScope.contains(schema.generation.sourceId)) return null;
        final prior = byKey[key];
        if (prior == null) {
          byKey[key] = schema;
          ordered.add(schema);
        } else if (!_sameSchema(prior, schema)) {
          return null;
        }
      }
    }
    if (ordered.isEmpty || ordered.length > 64) return null;
    final first = ordered.first.privacy;
    if (ordered.any((schema) => schema.privacy.label != first.label ||
        schema.privacy.label == SourcePrivacyLabel.unknown ||
        schema.privacy.purposeId != first.purposeId ||
        schema.privacy.audienceId != first.audienceId)) return null;
    return ordered;
  }

  bool _sameSchema(ResultSchemaProvenance a, ResultSchemaProvenance b) =>
      a.session.value == b.session.value && a.generation == b.generation &&
      a.databaseId == b.databaseId && a.schemaRevision == b.schemaRevision &&
      a.schemaFingerprint == b.schemaFingerprint && _samePrivacy(a.privacy, b.privacy) &&
      a.grants.length == b.grants.length &&
      List.generate(a.grants.length, (i) => a.grants[i].value == b.grants[i].value)
          .every((same) => same);

  bool _samePrivacy(SourcePrivacyStamp a, SourcePrivacyStamp b) =>
      a.generation == b.generation && a.label == b.label &&
      a.policyRevision == b.policyRevision && a.labelRevision == b.labelRevision &&
      a.purposeId == b.purposeId && a.audienceId == b.audienceId && a.evidenceId == b.evidenceId;

  bool _samePlan(TransformPlan a, TransformPlan b) {
    if (a.schemaVersion != b.schemaVersion || a.revision != b.revision ||
        !_sameList(a.declaredInputs, b.declaredInputs) || a.steps.length != b.steps.length) return false;
    for (var i = 0; i < a.steps.length; i++) {
      final x = a.steps[i], y = b.steps[i];
      if (x.id != y.id || x.operator != y.operator || x.isStructured != y.isStructured ||
          x.inputRef != y.inputRef || !_sameList(x.inputRefs, y.inputRefs) ||
          !_sameTypedMap(x.args, y.args) || !_sameArgumentMap(x.structuredArgs, y.structuredArgs)) return false;
    }
    return true;
  }

  bool _sameList<T>(List<T> a, List<T> b) => a.length == b.length &&
      List.generate(a.length, (i) => _sameValue(a[i], b[i])).every((same) => same);

  bool _sameTypedMap(Map<String, TypedValue> a, Map<String, TypedValue> b) =>
      a.length == b.length && a.keys.toSet().containsAll(b.keys) &&
      a.entries.every((entry) => _sameValue(entry.value, b[entry.key]));

  bool _sameArgumentMap(Map<String, TransformArgument> a, Map<String, TransformArgument> b) =>
      a.length == b.length && a.keys.toSet().containsAll(b.keys) &&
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

  bool _sameArgumentList(List<TransformArgument> a, List<TransformArgument> b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => _sameArgument(a[i], b[i])).every((same) => same);

  bool _sameValue(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is TransformInputRef && b is TransformInputRef) return a.kind == b.kind && a.id == b.id;
    if (a is String && b is String) return a == b;
    if (a is NullValue && b is NullValue) return true;
    if (a is BooleanValue && b is BooleanValue) return a.value == b.value;
    if (a is IntegerValue && b is IntegerValue) return a.value == b.value;
    if (a is DecimalValue && b is DecimalValue) return a.value == b.value;
    if (a is TextValue && b is TextValue) return a.value == b.value;
    if (a is DateTimeValue && b is DateTimeValue) return a.value.toUtc() == b.value.toUtc();
    if (a is BinaryValue && b is BinaryValue) return _bytesEqual(a.value, b.value);
    return false;
  }

  bool _bytesEqual(List<int> a, List<int> b) => a.length == b.length &&
      List.generate(a.length, (i) => a[i] == b[i]).every((same) => same);

  static EngineFailed<DerivedResultDraft> _denied(String code) =>
      EngineFailed<DerivedResultDraft>(EngineFailure(
        code: code, message: 'Authorized result derivation is unavailable.',
      ));
}
