import '../operation/operation_context.dart';
import '../profiles/connection_profile.dart';
import '../security/source_invalidation.dart';
import 'engine_contract.dart';
import 'engine_port_types.dart';

/// Stable vocabulary. Provider capabilities alone never prove a grant.
abstract final class ReadPermissionOperations {
  static const catalogRead = 'catalog.read';
  static const previewRead = 'preview.read';
  static const queryRead = 'query.read';
  static const importRead = 'import.read';
  static const sourceResource = 'source';
  static const databaseResource = 'database';
  static const tableResource = 'table';
}

/// An opaque registry lookup key, not a bearer grant or serialized approval.
/// A public constructor does not establish authority. Never persist or log.
final class PermissionGrantRef {
  PermissionGrantRef(this.value) {
    validateAuthorityReference(value);
  }

  final String value;
}

/// Returned only by a trusted permission authority after an authoritative
/// provider/policy/profile recheck. Consumers cannot mint authorization by
/// constructing this data class.
final class PermissionGrantSnapshot {
  PermissionGrantSnapshot({
    required this.ref,
    required this.session,
    required this.generation,
    required this.principalId,
    required this.roleId,
    required this.scope,
    required this.policyRevision,
    required this.grantRevision,
    required this.checkedAt,
    required this.expiresAt,
  }) {
    validateResolvedGeneration(generation);
    if (session.value.isEmpty ||
        principalId.isEmpty ||
        (roleId?.isEmpty ?? false) ||
        scope.resource.id.isEmpty ||
        scope.resource.kind.isEmpty ||
        scope.operations.isEmpty ||
        scope.operations.toSet().length != scope.operations.length ||
        policyRevision < 1 ||
        grantRevision < 1 ||
        !expiresAt.isAfter(checkedAt) ||
        expiresAt.difference(checkedAt) > const Duration(seconds: 30)) {
      throw ArgumentError('Invalid read permission grant metadata.');
    }
  }

  final PermissionGrantRef ref;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final String principalId;
  final RoleId? roleId;
  final RequiredScope scope;
  final int policyRevision;
  final int grantRevision;
  final DateTime checkedAt;
  final DateTime expiresAt;
}

/// D02 implementation is the authority. Resolve must reread the exact policy
/// and provider grant, verify generation/principal/resource, and refuse
/// missing, revoked, superseded, expired, or unregistered references.
abstract interface class PermissionAuthorizationPort {
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  );

  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  );
}

enum SourcePrivacyLabel { unknown, public, internal, confidential, restricted }

/// Conservative V1 compatibility is necessary but not sufficient: every
/// source also requires current evidence, matching purpose/audience and an
/// independent authorization decision. No cross-label pushdown.
bool privacyLabelsMayMix(SourcePrivacyLabel left, SourcePrivacyLabel right) =>
    left != SourcePrivacyLabel.unknown && left == right;

/// A policy record describes identity, not proof of permitted materialization.
final class SourcePrivacyStamp {
  SourcePrivacyStamp({
    required this.generation,
    required this.label,
    required this.policyRevision,
    required this.labelRevision,
    required this.purposeId,
    required this.audienceId,
    required this.evidenceId,
  }) {
    validateResolvedGeneration(generation);
    if (label == SourcePrivacyLabel.unknown ||
        policyRevision < 1 ||
        labelRevision < 1 ||
        purposeId.isEmpty ||
        audienceId.isEmpty ||
        evidenceId.isEmpty) {
      throw ArgumentError('Unknown or invalid privacy evidence.');
    }
  }

  final SourceGenerationStamp generation;
  final SourcePrivacyLabel label;
  final int policyRevision;
  final int labelRevision;
  final String purposeId;
  final String audienceId;
  final String evidenceId;
}

/// Shared shape checks are defense in depth, never a grant decision.
void validateResolvedGeneration(SourceGenerationStamp generation) {
  if (generation.projectId.isEmpty ||
      generation.profileId.isEmpty ||
      !isValidProfileIncarnationId(generation.incarnationId) ||
      generation.profileRevision < 1 ||
      (generation.sourceId?.isEmpty ?? true)) {
    throw ArgumentError('A resolved current source generation is required.');
  }
}

void validateAuthorityReference(String value) {
  if (!RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(value)) {
    throw ArgumentError('Invalid opaque authority reference.');
  }
}
