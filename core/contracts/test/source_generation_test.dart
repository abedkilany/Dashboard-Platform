import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('accepts only store-format 128-bit lowercase hex incarnations', () {
    expect(
      isValidProfileIncarnationId('00000000000000000000000000000001'),
      isTrue,
    );
    expect(
      isValidProfileIncarnationId('0000000000000000000000000000000g'),
      isFalse,
    );
    expect(isValidProfileIncarnationId('short'), isFalse);
  });

  test(
    'generation equality includes project, profile incarnation and revision',
    () {
      const original = SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: '00000000000000000000000000000001',
        profileRevision: 1,
      );
      const same = SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: '00000000000000000000000000000001',
        profileRevision: 1,
      );
      const recreated = SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: '00000000000000000000000000000002',
        profileRevision: 1,
      );
      const otherProject = SourceGenerationStamp(
        projectId: 'project-2',
        profileId: 'profile-1',
        incarnationId: '00000000000000000000000000000001',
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
          incarnationId: '00000000000000000000000000000001',
          profileRevision: 4,
        ),
        current: const SourceGenerationStamp(
          projectId: 'project-1',
          profileId: 'profile-1',
          incarnationId: '00000000000000000000000000000002',
          profileRevision: 5,
        ),
        reason: SourceInvalidationReason.profileReplaced,
      ),
      throwsArgumentError,
    );
  });
}
