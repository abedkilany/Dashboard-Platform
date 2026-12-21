import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Reads profiles from the authoritative persistence port before/after provider
/// I/O. A cache, missing row, unknown incarnation, or failed read cannot grant.
final class SqlServerProfileGenerationGuard {
  const SqlServerProfileGenerationGuard(this.profiles);

  final ConnectionProfilePort profiles;

  Future<bool> isCurrent(ConnectionProfile expected, OperationContext context) async {
    context.checkActive();
    if (context.projectId == null || context.projectId != expected.projectId) return false;
    final current = await profiles.getById(expected.id, context);
    context.checkActive();
    return current != null &&
        current.id == expected.id &&
        current.projectId == expected.projectId &&
        current.providerId == expected.providerId &&
        current.incarnationId == expected.incarnationId &&
        isValidProfileIncarnationId(current.incarnationId) &&
        current.revision == expected.revision &&
        current.credential?.id == expected.credential?.id &&
        current.credential?.providerId == expected.credential?.providerId;
  }

  SourceGenerationStamp capture(ConnectionProfile profile, {required String sourceId}) =>
      SourceGenerationStamp(
        projectId: profile.projectId,
        profileId: profile.id,
        incarnationId: profile.incarnationId,
        profileRevision: profile.revision,
        sourceId: sourceId,
      );
}

extension SqlServerGenerationJson on SourceGenerationStamp {
  Map<String, Object?> toSqlServerJson() => <String, Object?>{
    'projectId': projectId,
    'profileId': profileId,
    'incarnationId': incarnationId,
    'profileRevision': profileRevision,
    if (sourceId != null) 'sourceId': sourceId,
  };
}
