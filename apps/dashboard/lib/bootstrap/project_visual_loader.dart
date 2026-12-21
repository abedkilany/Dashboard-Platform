import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'dashboard_visual_page.dart';
import 'sql_server_w02_composition.dart';

typedef ResolveAuthorizedVisualResults = Future<List<QueryResultRef>?> Function(
  VisualSpec spec,
  OperationContext context,
);

/// Resolves a persisted visual and its current registered result references.
/// The supplied result resolver must return D03-owned references; this loader
/// never converts batches, preview data, or fixture data into live references.
final class ProjectVisualLoader {
  const ProjectVisualLoader({
    required this.visualId,
    required this.resolveAuthorizedResults,
  });

  final VisualId visualId;
  final ResolveAuthorizedVisualResults resolveAuthorizedResults;

  Future<DashboardVisualInput?> call(
    SqlServerW02Runtime runtime,
    SessionRef session,
    SourceGenerationStamp generation,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      if (!matchesRequestScope(session, generation, context)) return null;

      final spec = await runtime.visualSpecs.resolve(visualId, context);
      context.checkActive();
      if (spec == null || spec.id != visualId || spec.revision < 1) return null;

      final results = await resolveAuthorizedResults(spec, context);
      context.checkActive();
      if (results == null || results.isEmpty || results.length > 256) {
        return null;
      }
      final snapshot = List<QueryResultRef>.unmodifiable(results);
      if (!validResultReferences(snapshot)) return null;
      final currentSpec = await runtime.visualSpecs.resolve(visualId, context);
      context.checkActive();
      if (currentSpec == null ||
          currentSpec.id != spec.id ||
          currentSpec.revision != spec.revision) {
        return null;
      }
      return (spec: currentSpec, results: snapshot);
    } on Object {
      return null;
    }
  }

  /// Bounds and de-duplicates refs before passing them to the registry. The
  /// registry independently resolves, authorizes, and revalidates each ref.
  static bool validResultReferences(List<QueryResultRef> refs) =>
      refs.isNotEmpty &&
      refs.length <= 256 &&
      refs.every((ref) => ref.value.isNotEmpty) &&
      refs.map((ref) => ref.value).toSet().length == refs.length;

  static bool matchesRequestScope(
    SessionRef session,
    SourceGenerationStamp generation,
    OperationContext context,
  ) =>
      session.value.isNotEmpty &&
      generation.projectId.isNotEmpty &&
      generation.sourceId?.isNotEmpty == true &&
      generation.projectId == context.projectId &&
      context.principalId?.isNotEmpty == true &&
      context.roleId?.isNotEmpty == true &&
      context.sourceScope.contains(generation.sourceId);
}
