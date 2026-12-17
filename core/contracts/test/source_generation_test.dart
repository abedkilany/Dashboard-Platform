import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  test(
    'generation equality includes project, profile incarnation and revision',
    () {
      const original = SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: 'incarnation-a',
        profileRevision: 1,
      );
      const same = SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: 'incarnation-a',
        profileRevision: 1,
      );
      const recreated = SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: 'incarnation-b',
        profileRevision: 1,
      );
      const otherProject = SourceGenerationStamp(
        projectId: 'project-2',
        profileId: 'profile-1',
        incarnationId: 'incarnation-a',
        profileRevision: 1,
      );

      expect(original, same);
      expect(original.hashCode, same.hashCode);
      expect(original, isNot(recreated));
      expect(original, isNot(otherProject));
    },
  );

  test('invalidation cannot bridge different incarnations', () {
    expect(
      () => SourceInvalidationRequest(
        previous: const SourceGenerationStamp(
          projectId: 'project-1',
          profileId: 'profile-1',
          incarnationId: 'old',
          profileRevision: 4,
        ),
        current: const SourceGenerationStamp(
          projectId: 'project-1',
          profileId: 'profile-1',
          incarnationId: 'new',
          profileRevision: 5,
        ),
        reason: SourceInvalidationReason.profileReplaced,
      ),
      throwsArgumentError,
    );
  });
}
