import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Only an authoritative current policy read may refresh this evidence.
abstract interface class SourcePrivacyAuthority {
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  );

  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  );
}

enum SourcePrivacyAuthorizationState { granted, denied, unknown }

/// Evidence returned by the injected policy authority. A shaped DTO is not
/// itself proof; the authority implementation must re-read current policy and
/// enforce the exact source generation, purpose, and audience.
final class SourcePrivacyAuthorization {
  const SourcePrivacyAuthorization({
    required this.state,
    required this.evidenceId,
    required this.policyRevision,
  });

  final SourcePrivacyAuthorizationState state;
  final String evidenceId;
  final int policyRevision;
}

enum SourcePrivacyDecisionCode {
  emptySources,
  invalidGeneration,
  duplicateSource,
  scopeMismatch,
  unknownOrCrossLabel,
  purposeOrAudienceMismatch,
  staleEvidence,
  authorizationDenied,
  authorizationUnknown,
}

final class SourcePrivacyPolicyException implements Exception {
  const SourcePrivacyPolicyException(this.code);
  final SourcePrivacyDecisionCode code;

  @override
  String toString() => 'SourcePrivacyPolicyException(${code.name})';
}

/// A short-lived result for one operation. It contains no rows and must be
/// revalidated at every materialization, cache, handoff, and view boundary.
/// The private constructor prevents consumers from manufacturing a success.
final class AuthorizedPrivacySet {
  AuthorizedPrivacySet._(
    this.sources,
    this.projectId,
    this.principalId,
    this.roleId,
    this.purposeId,
    this.audienceId,
  );

  final List<SourcePrivacyStamp> sources;
  final String projectId;
  final String principalId;
  final String? roleId;
  final String purposeId;
  final String audienceId;
}

/// Validates current source evidence and an independent materialization
/// decision for every source. Cross-source work is local only; callers must
/// never push a composite operation to one provider.
final class SourcePrivacyPolicy {
  const SourcePrivacyPolicy(this._authority);
  final SourcePrivacyAuthority _authority;

  Future<AuthorizedPrivacySet> authorizeMaterialization(
    List<SourcePrivacyStamp> requested,
    OperationContext context,
  ) async {
    context.checkActive();
    if (requested.isEmpty) {
      throw const SourcePrivacyPolicyException(
        SourcePrivacyDecisionCode.emptySources,
      );
    }
    final projectId = context.projectId;
    final principalId = context.principalId;
    if (projectId == null ||
        projectId.isEmpty ||
        principalId == null ||
        principalId.isEmpty) {
      throw const SourcePrivacyPolicyException(
        SourcePrivacyDecisionCode.scopeMismatch,
      );
    }

    final sourceIds = <String>{};
    // The operation scope is the authority boundary. Requiring an exact set
    // prevents a caller from hiding an input source in the context or
    // authorizing an unrelated source as ambient scope.
    if (context.sourceScope.isEmpty ||
        context.sourceScope.toSet().length != context.sourceScope.length) {
      throw const SourcePrivacyPolicyException(
        SourcePrivacyDecisionCode.scopeMismatch,
      );
    }
    final refreshed = <SourcePrivacyStamp>[];
    for (final prior in requested) {
      context.checkActive();
      try {
        validateResolvedGeneration(prior.generation);
      } on ArgumentError {
        throw const SourcePrivacyPolicyException(
          SourcePrivacyDecisionCode.invalidGeneration,
        );
      }
      final generation = prior.generation;
      final sourceId = generation.sourceId!;
      if (generation.projectId != projectId ||
          !sourceIds.add(sourceId) ||
          !context.sourceScope.contains(sourceId)) {
        throw const SourcePrivacyPolicyException(
          SourcePrivacyDecisionCode.scopeMismatch,
        );
      }
      final current = await _authority.resolveCurrent(generation, context);
      context.checkActive();
      if (current == null ||
          current.generation != generation ||
          current.label == SourcePrivacyLabel.unknown ||
          current.label != prior.label ||
          current.policyRevision != prior.policyRevision ||
          current.labelRevision != prior.labelRevision ||
          current.purposeId != prior.purposeId ||
          current.audienceId != prior.audienceId ||
          current.evidenceId != prior.evidenceId) {
        throw const SourcePrivacyPolicyException(
          SourcePrivacyDecisionCode.staleEvidence,
        );
      }
      refreshed.add(current);
    }
    if (sourceIds.length != context.sourceScope.length ||
        !sourceIds.containsAll(context.sourceScope)) {
      throw const SourcePrivacyPolicyException(
        SourcePrivacyDecisionCode.scopeMismatch,
      );
    }

    final first = refreshed.first;
    if (refreshed.any((stamp) => stamp.label == SourcePrivacyLabel.unknown) ||
        refreshed.any((stamp) => stamp.label != first.label)) {
      throw const SourcePrivacyPolicyException(
        SourcePrivacyDecisionCode.unknownOrCrossLabel,
      );
    }
    if (refreshed.any(
      (stamp) =>
          stamp.purposeId != first.purposeId ||
          stamp.audienceId != first.audienceId,
    )) {
      throw const SourcePrivacyPolicyException(
        SourcePrivacyDecisionCode.purposeOrAudienceMismatch,
      );
    }

    for (final stamp in refreshed) {
      context.checkActive();
      final decision = await _authority.authorizeMaterialization(
        stamp,
        context,
      );
      context.checkActive();
      if (decision.policyRevision != stamp.policyRevision ||
          decision.evidenceId != stamp.evidenceId ||
          decision.state != SourcePrivacyAuthorizationState.granted) {
        throw SourcePrivacyPolicyException(
          decision.state == SourcePrivacyAuthorizationState.denied
              ? SourcePrivacyDecisionCode.authorizationDenied
              : SourcePrivacyDecisionCode.authorizationUnknown,
        );
      }
    }
    // A materialization decision may take time (or itself consult another
    // authority). Re-read every source after the last decision so a revoke or
    // label/purpose change during authorization cannot produce a success.
    for (final prior in refreshed) {
      context.checkActive();
      final current = await _authority.resolveCurrent(
        prior.generation,
        context,
      );
      context.checkActive();
      if (current == null || !_sameEvidence(current, prior)) {
        throw const SourcePrivacyPolicyException(
          SourcePrivacyDecisionCode.staleEvidence,
        );
      }
    }
    return AuthorizedPrivacySet._(
      List.unmodifiable(refreshed),
      projectId,
      principalId,
      context.roleId,
      first.purposeId,
      first.audienceId,
    );
  }

  bool _sameEvidence(SourcePrivacyStamp current, SourcePrivacyStamp prior) =>
      current.generation == prior.generation &&
      current.label == prior.label &&
      current.policyRevision == prior.policyRevision &&
      current.labelRevision == prior.labelRevision &&
      current.purposeId == prior.purposeId &&
      current.audienceId == prior.audienceId &&
      current.evidenceId == prior.evidenceId;
}
