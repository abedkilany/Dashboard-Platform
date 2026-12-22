import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_security_engine/src/source_privacy/source_privacy_policy.dart';
import 'package:test/test.dart';

void main() {
  const generationA = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-a',
    incarnationId: '00000000-0000-4000-8000-000000000001',
    profileRevision: 2,
    sourceId: 'source-a',
  );
  const generationB = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-b',
    incarnationId: '00000000-0000-4000-8000-000000000002',
    profileRevision: 4,
    sourceId: 'source-b',
  );

  SourcePrivacyStamp stamp(
    SourceGenerationStamp generation, {
    SourcePrivacyLabel label = SourcePrivacyLabel.internal,
    String purpose = 'dashboard-read',
    String audience = 'analyst',
  }) => SourcePrivacyStamp(
    generation: generation,
    label: label,
    policyRevision: 3,
    labelRevision: 7,
    purposeId: purpose,
    audienceId: audience,
    evidenceId: 'evidence-${generation.sourceId}',
  );

  OperationContext context({
    List<String> scope = const ['source-a', 'source-b'],
  }) => OperationContext(
    correlationId: 'request-1',
    cancellation: CancellationToken(),
    deadline: DateTime.utc(2030),
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: 'role-1',
    sourceScope: scope,
  );

  test(
    'permits only same known label, purpose, and audience with current grants',
    () async {
      final a = stamp(generationA);
      final b = stamp(generationB);
      final policy = SourcePrivacyPolicy(
        _FakeAuthority({'source-a': a, 'source-b': b}),
      );
      final result = await policy.authorizeMaterialization([a, b], context());
      expect(result.sources, hasLength(2));
      expect(result.projectId, 'project-1');
      expect(result.purposeId, 'dashboard-read');
      expect(result.audienceId, 'analyst');
    },
  );

  test('denies absent evidence and cross-label source combinations', () async {
    final a = stamp(generationA);
    final policy = SourcePrivacyPolicy(_FakeAuthority({'source-a': a}));
    await expectLater(
      policy.authorizeMaterialization([a, stamp(generationB)], context()),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );

    final confidential = stamp(
      generationB,
      label: SourcePrivacyLabel.confidential,
    );
    final crossLabel = SourcePrivacyPolicy(
      _FakeAuthority({'source-a': a, 'source-b': confidential}),
    );
    await expectLater(
      crossLabel.authorizeMaterialization([a, confidential], context()),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );
  });

  test('denies purpose or audience mismatch and stale evidence', () async {
    final a = stamp(generationA);
    final otherPurpose = stamp(generationB, purpose: 'export');
    final policy = SourcePrivacyPolicy(
      _FakeAuthority({'source-a': a, 'source-b': otherPurpose}),
    );
    await expectLater(
      policy.authorizeMaterialization([a, otherPurpose], context()),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );

    final refreshed = SourcePrivacyStamp(
      generation: generationA,
      label: SourcePrivacyLabel.internal,
      policyRevision: 4,
      labelRevision: 8,
      purposeId: 'dashboard-read',
      audienceId: 'analyst',
      evidenceId: 'new-evidence',
    );
    await expectLater(
      SourcePrivacyPolicy(_FakeAuthority({'source-a': refreshed}))
          .authorizeMaterialization([a], context()),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );
  });

  test(
    'denies a materialization decision for different privacy evidence',
    () async {
      final a = stamp(generationA);
      await expectLater(
        SourcePrivacyPolicy(
          _FakeAuthority({
            'source-a': a,
          }, materializationEvidenceId: 'different-evidence'),
        ).authorizeMaterialization([a], context(scope: const ['source-a'])),
        throwsA(
          isA<SourcePrivacyPolicyException>().having(
            (error) => error.code,
            'code',
            SourcePrivacyDecisionCode.authorizationUnknown,
          ),
        ),
      );
    },
  );

  test('denies a missing, duplicated, or out-of-project source', () async {
    final a = stamp(generationA);
    final policy = SourcePrivacyPolicy(_FakeAuthority({'source-a': a}));
    await expectLater(
      policy.authorizeMaterialization([a, a], context()),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );
    await expectLater(
      policy.authorizeMaterialization([
        a,
      ], context(scope: const ['other-source'])),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );
  });

  test('denies ambient scope and revocation during authorization', () async {
    final a = stamp(generationA);
    final b = stamp(generationB);
    final authority = _FakeAuthority({'source-a': a, 'source-b': b});
    await expectLater(
      SourcePrivacyPolicy(authority).authorizeMaterialization([a], context()),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );

    authority.onAuthorize = () {
      authority.stamps.remove('source-a');
    };
    await expectLater(
      SourcePrivacyPolicy(authority)
          .authorizeMaterialization([a, b], context()),
      throwsA(isA<SourcePrivacyPolicyException>()),
    );
  });
}

final class _FakeAuthority implements SourcePrivacyAuthority {
  _FakeAuthority(this.stamps, {this.materializationEvidenceId});
  final Map<String, SourcePrivacyStamp> stamps;
  final String? materializationEvidenceId;
  void Function()? onAuthorize;

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async => stamps[generation.sourceId];

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async {
    onAuthorize?.call();
    return SourcePrivacyAuthorization(
      state: SourcePrivacyAuthorizationState.granted,
      evidenceId: materializationEvidenceId ?? stamp.evidenceId,
      policyRevision: stamp.policyRevision,
    );
  }
}
