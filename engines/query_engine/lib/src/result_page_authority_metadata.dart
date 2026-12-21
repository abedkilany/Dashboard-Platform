import 'package:dashboard_security_engine/security_engine.dart';

/// Row-free authority metadata used to authorize composite inputs before the
/// result registry returns any page payload.
final class ResultPageAuthorityMetadata {
  ResultPageAuthorityMetadata({
    required this.ref,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.intent,
    required List<ResultSchemaProvenance> schemas,
    required this.expiresAt,
  }) : schemas = List<ResultSchemaProvenance>.unmodifiable(schemas);

  final QueryResultRef ref;
  final String projectId;
  final String principalId;
  final String? roleId;
  final int modelRevision;
  final ResultReadIntent intent;
  final List<ResultSchemaProvenance> schemas;
  final DateTime expiresAt;

  factory ResultPageAuthorityMetadata.fromLease(ResultPageLease page) =>
      ResultPageAuthorityMetadata(
        ref: page.ref,
        projectId: page.projectId,
        principalId: page.principalId,
        roleId: page.roleId,
        modelRevision: page.modelRevision,
        intent: page.intent,
        schemas: page.schemas,
        expiresAt: page.expiresAt,
      );
}
