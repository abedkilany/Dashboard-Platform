import 'package:dashboard_app/bootstrap/project_visual_loader.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('ProjectVisualLoader request scope', () {
    test('requires matching project and included source generation', () {
      final generation = SourceGenerationStamp(
        projectId: 'project-a',
        profileId: 'profile-a',
        incarnationId: 'incarnation-a',
        profileRevision: 1,
        sourceId: 'source-a',
      );
      final context = OperationContext(
        correlationId: 'request-a',
        cancellation: CancellationToken(),
        deadline: DateTime.utc(2030),
        projectId: 'project-a',
        principalId: 'principal-a',
        roleId: 'role-a',
        sourceScope: const ['source-a'],
      );

      expect(
        ProjectVisualLoader.matchesRequestScope(
          const SessionRef('session-a'),
          generation,
          context,
        ),
        isTrue,
      );
      expect(
        ProjectVisualLoader.matchesRequestScope(
          const SessionRef('session-a'),
          SourceGenerationStamp(
            projectId: 'project-a',
            profileId: 'profile-a',
            incarnationId: 'incarnation-a',
            profileRevision: 1,
            sourceId: 'source-a',
          ),
          OperationContext(
            correlationId: 'request-no-role',
            cancellation: CancellationToken(),
            deadline: DateTime.utc(2030),
            projectId: 'project-a',
            principalId: 'principal-a',
            sourceScope: const ['source-a'],
          ),
        ),
        isFalse,
      );
      expect(
        ProjectVisualLoader.matchesRequestScope(
          const SessionRef('session-a'),
          SourceGenerationStamp(
            projectId: 'project-b',
            profileId: 'profile-a',
            incarnationId: 'incarnation-a',
            profileRevision: 1,
            sourceId: 'source-a',
          ),
          context,
        ),
        isFalse,
      );
      expect(
        ProjectVisualLoader.matchesRequestScope(
          const SessionRef('session-a'),
          SourceGenerationStamp(
            projectId: 'project-a',
            profileId: 'profile-a',
            incarnationId: 'incarnation-a',
            profileRevision: 1,
            sourceId: 'source-b',
          ),
          context,
        ),
        isFalse,
      );
    });
  });

  group('ProjectVisualLoader result references', () {
    test('accepts one to 256 unique registered references', () {
      expect(
        ProjectVisualLoader.validResultReferences([
          QueryResultRef('result-a'),
          QueryResultRef('result-b'),
        ]),
        isTrue,
      );
      expect(
        ProjectVisualLoader.validResultReferences([
          for (var index = 0; index < 256; index++)
            QueryResultRef('result-$index'),
        ]),
        isTrue,
      );
    });

    test('rejects missing, duplicate, and oversized references', () {
      expect(ProjectVisualLoader.validResultReferences(const []), isFalse);
      expect(
        ProjectVisualLoader.validResultReferences([
          QueryResultRef('same'),
          QueryResultRef('same'),
        ]),
        isFalse,
      );
      expect(
        ProjectVisualLoader.validResultReferences([
          for (var index = 0; index < 257; index++)
            QueryResultRef('result-$index'),
        ]),
        isFalse,
      );
    });
  });
}
