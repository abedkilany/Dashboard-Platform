import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'authorized_derived_result_evaluator.dart';
import 'registered_query_lineage.dart';
import 'result_page_authority_metadata.dart';

abstract interface class ResultAuthorityMetadataResolverPort {
  Future<EngineResult<ResultPageAuthorityMetadata>>
  resolveCurrentResultAuthorityMetadata(
    QueryResultRef ref,
    OperationContext context,
  );
}

typedef RegisterDerivedResultPage =
    Future<EngineResult<QueryResultRef>> Function(
      ResultPageLease page,
      OperationContext context,
    );

typedef ResolveDerivedResultExpiry = DateTime Function(
  List<QueryResultRef> parents,
  OperationContext context,
);

/// Converts an evaluator draft into a registered R2 lease. The registry stays
/// the only issuer; callers provide its private insertion callback.
final class RegisteredQueryDerivation {
  RegisteredQueryDerivation({
    required this.evaluator,
    required this.registerPage,
    required this.resolveExpiry,
    required this.resolveInput,
  });

  final AuthorizedDerivedResultEvaluator evaluator;
  final RegisterDerivedResultPage registerPage;
  final ResolveDerivedResultExpiry resolveExpiry;
  final ResolveLineageResult resolveInput;
  final Random _random = Random.secure();

  static EngineResult<Map<String, List<QueryResultRef>>> snapshotInputs({
    required TransformPlanIdentity identity,
    required TransformPlan plan,
    required Map<String, List<QueryResultRef>> declaredInputs,
  }) {
    if (identity.schemaVersion != 2 ||
        plan.schemaVersion != 2 ||
        identity.revision != plan.revision ||
        plan.declaredInputs.isEmpty ||
        plan.declaredInputs.length > 64 ||
        plan.declaredInputs.toSet().length != plan.declaredInputs.length ||
        declaredInputs.length > 64) {
      return _invalidInputs('result.declared_inputs_mismatch');
    }
    final entries = declaredInputs.entries.take(65).toList(growable: false);
    if (entries.length != declaredInputs.length ||
        entries.length > 64 ||
        entries.length != plan.declaredInputs.length) {
      return _invalidInputs('result.declared_inputs_mismatch');
    }
    final expected = plan.declaredInputs.toSet();
    final snapshot = <String, List<QueryResultRef>>{};
    final refs = <String>{};
    var totalPages = 0;
    for (final entry in entries) {
      if (!expected.contains(entry.key) || snapshot.containsKey(entry.key)) {
        return _invalidInputs('result.declared_inputs_mismatch');
      }
      final supplied = entry.value.take(257).toList(growable: false);
      totalPages += supplied.length;
      if (supplied.isEmpty || supplied.length > 256 || totalPages > 256) {
        return _invalidInputs('result.input_page_shape_unsupported');
      }
      for (final ref in supplied) {
        if (ref.value.isEmpty || !refs.add(ref.value)) {
          return _invalidInputs('result.declared_inputs_mismatch');
        }
      }
      snapshot[entry.key] = List<QueryResultRef>.unmodifiable(supplied);
    }
    if (snapshot.keys.toSet().length != expected.length ||
        !snapshot.keys.toSet().containsAll(expected)) {
      return _invalidInputs('result.declared_inputs_mismatch');
    }
    return EngineResult.success(
      Map<String, List<QueryResultRef>>.unmodifiable(snapshot),
    );
  }

  Future<EngineResult<QueryResultRef>> derive({
    required TransformPlanIdentity identity,
    required TransformPlan plan,
    required Map<String, List<QueryResultRef>> declaredInputs,
    required ErrorAwareQueryResultsPort results,
    required OperationContext context,
  }) async {
    final validated = snapshotInputs(
      identity: identity,
      plan: plan,
      declaredInputs: declaredInputs,
    );
    if (validated is! EngineSuccess<Map<String, List<QueryResultRef>>>) {
      return EngineResult.failure(
        (validated as EngineFailed<Map<String, List<QueryResultRef>>>).failure,
      );
    }
    final inputs = validated.value;
    if (context.sourceScope.length > 1) {
      if (results is! ResultAuthorityMetadataResolverPort) {
        return _denied('result.input_authority_unavailable');
      }
      final metadataResolver = results as ResultAuthorityMetadataResolverPort;
      final metadata = <ResultPageAuthorityMetadata>[];
      for (final refs in inputs.values) {
        for (final ref in refs) {
          final current = await metadataResolver
              .resolveCurrentResultAuthorityMetadata(ref, context);
          context.checkActive();
          if (current is! EngineSuccess<ResultPageAuthorityMetadata>) {
            return _denied('result.input_authority_unavailable');
          }
          metadata.add(current.value);
        }
      }
      final preflight = await evaluator.authorizeCompositeInputsBeforeRead(
        metadata,
        context,
      );
      context.checkActive();
      if (preflight is! EngineSuccess<void>) {
        return EngineResult.failure((preflight as EngineFailed<void>).failure);
      }
    }
    final inputLeases = <String, List<ResultPageLease>>{};
    for (final entry in inputs.entries) {
      final leases = <ResultPageLease>[];
      for (final ref in entry.value) {
        final resolved = await resolveInput(ref, context);
        if (resolved is! EngineSuccess<ResultPageLease>) {
          return _denied('result.input_authority_unavailable');
        }
        leases.add(resolved.value);
      }
      inputLeases[entry.key] = leases;
    }
    final draftResult = await evaluator.deriveAuthorized(
      identity: identity,
      callerPlan: plan,
      declaredInputs: inputLeases,
      results: results,
      context: context,
    );
    context.checkActive();
    if (draftResult is! EngineSuccess<DerivedResultDraft>) {
      return EngineResult.failure(
        (draftResult as EngineFailed<DerivedResultDraft>).failure,
      );
    }
    final draft = draftResult.value;
    final currentPlan = await evaluator.pipelineResolver.resolve(
      draft.planIdentity.pipelineId,
      expectedRevision: draft.planIdentity.revision,
      context: context,
    );
    context.checkActive();
    if (currentPlan is! EngineSuccess<StoredTransformPipeline> ||
        currentPlan.value.identity.schemaVersion !=
            draft.planIdentity.schemaVersion ||
        currentPlan.value.identity.revision != draft.planIdentity.revision ||
        !_samePlan(currentPlan.value.plan, plan)) {
      return _denied('result.transform_plan_changed');
    }
    final expiry = resolveExpiry(draft.parents, context);
    if (!expiry.isAfter(DateTime.now().toUtc()))
      return _denied('result.derivation_expired');
    final page = ResultPageLease(
      ref: QueryResultRef(_newReference()),
      requestId: context.requestId,
      projectId: draft.projectId,
      principalId: draft.principalId,
      roleId: draft.roleId,
      modelRevision: draft.modelRevision,
      intent: draft.intent,
      schemas: draft.schemas,
      authorizedColumnIds: draft.authorizedColumnIds,
      parentResults: draft.parents,
      page: draft.page,
      expiresAt: expiry,
      transformPlanIdentity: draft.planIdentity,
    );
    return registerPage(page, context);
  }

  String _newReference() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Current derived result authority is unavailable.',
    ),
  );

  static EngineResult<Map<String, List<QueryResultRef>>> _invalidInputs(
    String code,
  ) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Declared query result inputs are unavailable.',
    ),
  );

  bool _samePlan(TransformPlan left, TransformPlan right) =>
      left.schemaVersion == right.schemaVersion &&
      left.revision == right.revision &&
      _sameStrings(left.declaredInputs, right.declaredInputs) &&
      left.steps.length == right.steps.length &&
      List<bool>.generate(
        left.steps.length,
        (index) => _sameStep(left.steps[index], right.steps[index]),
      ).every((same) => same);

  bool _sameStep(TransformStep left, TransformStep right) =>
      left.id == right.id &&
      left.operator == right.operator &&
      left.isStructured == right.isStructured &&
      left.inputRef == right.inputRef &&
      _sameTypedMap(left.args, right.args) &&
      _sameArgumentMap(left.structuredArgs, right.structuredArgs) &&
      left.inputRefs.length == right.inputRefs.length &&
      List<bool>.generate(
        left.inputRefs.length,
        (index) =>
            left.inputRefs[index].kind == right.inputRefs[index].kind &&
            left.inputRefs[index].id == right.inputRefs[index].id,
      ).every((same) => same);

  bool _sameStrings(List<String> left, List<String> right) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (index) => left[index] == right[index],
      ).every((same) => same);

  bool _sameTypedMap(
    Map<String, TypedValue> left,
    Map<String, TypedValue> right,
  ) =>
      left.length == right.length &&
      left.keys.toSet().containsAll(right.keys) &&
      right.entries.every((entry) => _sameTyped(left[entry.key]!, entry.value));

  bool _sameArgumentMap(
    Map<String, TransformArgument> left,
    Map<String, TransformArgument> right,
  ) =>
      left.length == right.length &&
      left.keys.toSet().containsAll(right.keys) &&
      right.entries.every(
        (entry) => _sameArgument(left[entry.key]!, entry.value),
      );

  bool _sameArgument(TransformArgument left, TransformArgument right) =>
      switch ((left, right)) {
        (
          ScalarTransformArgument(value: final a),
          ScalarTransformArgument(value: final b),
        ) =>
          _sameTyped(a, b),
        (
          ListTransformArgument(values: final a),
          ListTransformArgument(values: final b),
        ) =>
          a.length == b.length &&
              List<bool>.generate(
                a.length,
                (i) => _sameArgument(a[i], b[i]),
              ).every((same) => same),
        (
          RecordTransformArgument(fields: final a),
          RecordTransformArgument(fields: final b),
        ) =>
          _sameArgumentMap(a, b),
        _ => false,
      };

  bool _sameTyped(TypedValue left, TypedValue right) => switch ((left, right)) {
    (NullValue(), NullValue()) => true,
    (BooleanValue(value: final a), BooleanValue(value: final b)) => a == b,
    (IntegerValue(value: final a), IntegerValue(value: final b)) => a == b,
    (DecimalValue(value: final a), DecimalValue(value: final b)) => a == b,
    (TextValue(value: final a), TextValue(value: final b)) => a == b,
    (DateTimeValue(value: final a), DateTimeValue(value: final b)) =>
      a.toUtc() == b.toUtc(),
    (DateOnlyValue(value: final a), DateOnlyValue(value: final b)) => a == b,
    (TimeOnlyValue(), TimeOnlyValue()) =>
      (left as TimeOnlyValue).compareTo(right as TimeOnlyValue) == 0,
    (BinaryValue(value: final a), BinaryValue(value: final b)) =>
      a.length == b.length &&
          List<bool>.generate(
            a.length,
            (i) => a[i] == b[i],
          ).every((same) => same),
    _ => false,
  };
}
