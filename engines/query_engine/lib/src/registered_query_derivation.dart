import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'authorized_derived_result_evaluator.dart';

typedef RegisterDerivedResultPage = Future<EngineResult<QueryResultRef>> Function(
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
  });

  final AuthorizedDerivedResultEvaluator evaluator;
  final RegisterDerivedResultPage registerPage;
  final ResolveDerivedResultExpiry resolveExpiry;
  final Random _random = Random.secure();

  Future<EngineResult<QueryResultRef>> derive({
    required TransformPlanIdentity identity,
    required TransformPlan plan,
    required Map<String, List<QueryResultRef>> declaredInputs,
    required ErrorAwareQueryResultsPort results,
    required OperationContext context,
  }) async {
    final inputLeases = <String, List<ResultPageLease>>{};
    for (final entry in declaredInputs.entries) {
      final leases = <ResultPageLease>[];
      for (final ref in entry.value) {
        final resolved = await results.resolveCurrentResultPage(ref, context);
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
    final expiry = resolveExpiry(draft.parents, context);
    if (!expiry.isAfter(DateTime.now().toUtc())) return _denied('result.derivation_expired');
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

  String _newReference() => base64UrlEncode(
    List<int>.generate(32, (_) => _random.nextInt(256)),
  ).replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(code: code, message: 'Current derived result authority is unavailable.'),
  );
}
