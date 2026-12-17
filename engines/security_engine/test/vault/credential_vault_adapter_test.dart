import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_security_engine/src/vault/credential_vault_adapter.dart';
import 'package:dashboard_security_engine/src/vault/secure_secret_store.dart';
import 'package:test/test.dart';

void main() {
  group('CredentialVaultAdapter', () {
    late _MemorySecureSecretStore store;
    late _MemoryCredentialOwnerResolver ownerResolver;
    late _MemorySourceInvalidationPort invalidator;
    late CredentialVaultAdapter vault;

    setUp(() {
      store = _MemorySecureSecretStore();
      invalidator = _MemorySourceInvalidationPort();
      ownerResolver = _MemoryCredentialOwnerResolver(<CredentialOwner>[
        CredentialOwner(
          projectId: 'project-1',
          profileId: 'profile-1',
          incarnationId: '00000000000000000000000000000001',
          profileRevision: 1,
        ),
      ]);
      vault = CredentialVaultAdapter(
        store: store,
        providerId: 'provider.test',
        ownerResolver: ownerResolver,
        invalidator: invalidator,
      );
    });

    test(
      'stores only an opaque reference and reads the original bytes',
      () async {
        final secretBytes = <int>[0, 1, 127, 255];
        final secret = SecretMaterial(secretBytes);
        final reference = await vault.put(
          'profile-1',
          secret,
          _context(projectId: 'project-1'),
        );

        expect(secret.isDisposed, isTrue);
        expect(reference.providerId, 'provider.test');
        expect(reference.id, isNotEmpty);
        expect(store.values.values.single, isNot(contains('profile-1')));
        expect(store.values.values.single, isNot(contains('REDACTED')));
        final readBack = await vault.read(
          reference,
          _context(projectId: 'project-1'),
        );
        expect(readBack?.exposeForVault(), secretBytes);
        expect(readBack.toString(), 'SecretMaterial([REDACTED])');
      },
    );

    test(
      'delete removes the credential and a second read returns null',
      () async {
        final reference = await vault.put(
          'profile-1',
          SecretMaterial([1, 2, 3]),
          _context(projectId: 'project-1'),
        );

        await vault.delete(reference, _context(projectId: 'project-1'));

        expect(store.values, isEmpty);
        expect(
          await vault.read(reference, _context(projectId: 'project-1')),
          isNull,
        );
        expect(invalidator.requests, hasLength(1));
        expect(invalidator.requests.single.previousCredential, reference);
      },
    );

    test('rejects a reference scoped to another provider', () async {
      const foreignReference = CredentialReference(
        id: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        providerId: 'provider.other',
      );

      await expectLater(
        vault.delete(foreignReference, _context(projectId: 'project-1')),
        throwsA(isA<CredentialVaultInputException>()),
      );
      expect(store.values, isEmpty);
    });

    test('rejects empty profile identifiers before writing', () async {
      await expectLater(
        vault.put('  ', SecretMaterial([1]), _context(projectId: 'project-1')),
        throwsA(isA<CredentialVaultInputException>()),
      );
      expect(store.values, isEmpty);
    });

    test('does not write when the operation was cancelled', () async {
      final cancellation = CancellationToken()..cancel();
      final secret = SecretMaterial([1]);
      await expectLater(
        vault.put(
          'profile-1',
          secret,
          OperationContext(
            correlationId: 'test-correlation',
            cancellation: cancellation,
            deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
            projectId: 'project-1',
          ),
        ),
        throwsA(isA<OperationCancelled>()),
      );
      expect(store.values, isEmpty);
      expect(secret.isDisposed, isTrue);
    });

    test('maps backend failures to a redacted safe error', () async {
      store.failReads = true;
      const reference = CredentialReference(
        id: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        providerId: 'provider.test',
      );

      await expectLater(
        vault.read(reference, _context(projectId: 'project-1')),
        throwsA(
          isA<CredentialVaultStorageException>().having(
            (error) => error.correlationId,
            'correlationId',
            'corr-1',
          ),
        ),
      );
    });

    test('prevents reads outside the owning project', () async {
      final reference = await vault.put(
        'profile-1',
        SecretMaterial([5, 6]),
        _context(projectId: 'project-1'),
      );
      store.failReads = true;

      await expectLater(
        vault.read(reference, _context(projectId: 'project-2')),
        throwsA(isA<CredentialVaultInputException>()),
      );
    });

    test(
      'copied reference does not expose the originating project secret',
      () async {
        final original = _context(projectId: 'project-1');
        final foreign = _context(projectId: 'project-2');
        final reference = await vault.put(
          'profile-1',
          SecretMaterial([7, 8, 9]),
          original,
        );
        ownerResolver.owners = const [
          CredentialOwner(
            projectId: 'project-2',
            profileId: 'copied-profile',
            incarnationId: '00000000000000000000000000000001',
            profileRevision: 1,
          ),
        ];
        expect(await vault.read(reference, foreign), isNull);
        await vault.delete(reference, foreign);
        expect(store.values, hasLength(1));
        ownerResolver.owners = const [
          CredentialOwner(
            projectId: 'project-1',
            profileId: 'profile-1',
            incarnationId: '00000000000000000000000000000001',
            profileRevision: 1,
          ),
        ];
        final originalSecret = await vault.read(reference, original);
        expect(originalSecret?.exposeForVault(), [7, 8, 9]);
        originalSecret?.dispose();
      },
    );

    test(
      'confirms only the matching persisted attachment and consumes proof',
      () async {
        final reference = await vault.put(
          'profile-1',
          SecretMaterial([3, 2, 1]),
          _context(projectId: 'project-1'),
        );
        final context = _context(projectId: 'project-1');

        await expectLater(
          vault.confirmAttachment(reference, 'profile-other', context),
          throwsA(isA<CredentialVaultInputException>()),
        );
        ownerResolver.owners = <CredentialOwner>[
          const CredentialOwner(
            projectId: 'project-1',
            profileId: 'profile-other',
            incarnationId: '00000000000000000000000000000001',
            profileRevision: 1,
          ),
        ];
        await expectLater(
          vault.confirmAttachment(reference, 'profile-1', context),
          throwsA(isA<CredentialVaultInputException>()),
        );
        expect(store.values, hasLength(1));

        ownerResolver.owners = <CredentialOwner>[
          const CredentialOwner(
            projectId: 'project-1',
            profileId: 'profile-1',
            incarnationId: '00000000000000000000000000000001',
            profileRevision: 1,
          ),
        ];
        await vault.confirmAttachment(reference, 'profile-1', context);

        await expectLater(
          vault.rollbackUnattached(reference, 'profile-1', context),
          throwsA(isA<CredentialVaultInputException>()),
        );
        expect(store.values, hasLength(1));
      },
    );

    test('rolls back only a pending write with no persisted owner', () async {
      final reference = await vault.put(
        'profile-1',
        SecretMaterial([4, 5, 6]),
        _context(projectId: 'project-1'),
      );
      final context = _context(projectId: 'project-1');

      await expectLater(
        vault.rollbackUnattached(reference, 'profile-other', context),
        throwsA(isA<CredentialVaultInputException>()),
      );
      await expectLater(
        vault.rollbackUnattached(
          reference,
          'profile-1',
          _context(projectId: 'project-other'),
        ),
        throwsA(isA<CredentialVaultInputException>()),
      );
      expect(store.values, hasLength(1));

      ownerResolver.owners = <CredentialOwner>[
        const CredentialOwner(
          projectId: 'project-1',
          profileId: 'profile-1',
          incarnationId: '00000000000000000000000000000001',
          profileRevision: 1,
        ),
      ];
      await expectLater(
        vault.rollbackUnattached(reference, 'profile-1', context),
        throwsA(isA<CredentialVaultInputException>()),
      );
      expect(store.values, hasLength(1));

      ownerResolver.owners = <CredentialOwner>[];
      await vault.rollbackUnattached(reference, 'profile-1', context);
      expect(store.values, isEmpty);
      await expectLater(
        vault.rollbackUnattached(reference, 'profile-1', context),
        throwsA(isA<CredentialVaultInputException>()),
      );
      await expectLater(
        vault.delete(reference, context),
        throwsA(isA<CredentialVaultInputException>()),
      );
    });

    test(
      'revokes a project owner and its generation before deleting secret',
      () async {
        final ownerResolver = _MemoryCredentialOwnerResolver(<CredentialOwner>[
          const CredentialOwner(
            projectId: 'project-1',
            profileId: 'profile-1',
            incarnationId: '00000000000000000000000000000001',
            profileRevision: 4,
            sourceId: 'source-1',
          ),
        ]);
        final invalidator = _MemorySourceInvalidationPort();
        final scopedVault = _scopedVault(ownerResolver, invalidator, store);
        final reference = await scopedVault.put(
          'profile-1',
          SecretMaterial([9, 8, 7]),
          _context(projectId: 'project-1'),
        );

        await scopedVault.delete(reference, _context(projectId: 'project-1'));

        expect(ownerResolver.revoked, hasLength(1));
        final request = invalidator.requests.single;
        expect(request.reason, SourceInvalidationReason.credentialRevoked);
        expect(request.previous.projectId, 'project-1');
        expect(request.previous.profileId, 'profile-1');
        expect(request.previous.profileRevision, 4);
        expect(request.current.profileRevision, 5);
        expect(request.previousCredential, reference);
        expect(request.currentCredential, isNull);
        // Consumers compare generation stamps before admitting results or cache
        // entries; the prior stamp can no longer match the current generation.
        expect(request.previous, isNot(request.current));
        expect(store.values, isEmpty);
      },
    );

    test(
      'fails closed when the credential has no owner in the active project',
      () async {
        final ownerResolver = _MemoryCredentialOwnerResolver(const []);
        final invalidator = _MemorySourceInvalidationPort();
        final scopedVault = _scopedVault(ownerResolver, invalidator, store);
        final reference = await scopedVault.put(
          'profile-1',
          SecretMaterial([1]),
          _context(projectId: 'project-1'),
        );

        await expectLater(
          scopedVault.delete(reference, _context(projectId: 'project-1')),
          throwsA(isA<CredentialVaultInputException>()),
        );

        expect(store.values, hasLength(1));
        expect(ownerResolver.revoked, isEmpty);
        expect(invalidator.requests, isEmpty);
      },
    );

    test(
      'rejects a cross-project owner without revoking or deleting',
      () async {
        final ownerResolver = _MemoryCredentialOwnerResolver(<CredentialOwner>[
          const CredentialOwner(
            projectId: 'project-other',
            profileId: 'profile-1',
            incarnationId: '00000000000000000000000000000001',
            profileRevision: 2,
          ),
        ]);
        final invalidator = _MemorySourceInvalidationPort();
        final scopedVault = _scopedVault(ownerResolver, invalidator, store);
        final reference = await scopedVault.put(
          'profile-1',
          SecretMaterial([1]),
          _context(projectId: 'project-1'),
        );

        await expectLater(
          scopedVault.delete(reference, _context(projectId: 'project-1')),
          throwsA(isA<CredentialVaultInputException>()),
        );

        expect(store.values, hasLength(1));
        expect(ownerResolver.revoked, isEmpty);
        expect(invalidator.requests, isEmpty);
      },
    );

    test(
      'retains secret when invalidation fails after profile revocation',
      () async {
        final ownerResolver = _MemoryCredentialOwnerResolver(<CredentialOwner>[
          const CredentialOwner(
            projectId: 'project-1',
            profileId: 'profile-1',
            incarnationId: '00000000000000000000000000000001',
            profileRevision: 1,
          ),
        ]);
        final invalidator = _MemorySourceInvalidationPort()..fail = true;
        final scopedVault = _scopedVault(ownerResolver, invalidator, store);
        final reference = await scopedVault.put(
          'profile-1',
          SecretMaterial([1, 2]),
          _context(projectId: 'project-1'),
        );

        await expectLater(
          scopedVault.delete(reference, _context(projectId: 'project-1')),
          throwsA(isA<CredentialVaultStorageException>()),
        );

        expect(ownerResolver.revoked.single.profileRevision, 2);
        expect(invalidator.requests.single.previous.profileRevision, 1);
        expect(invalidator.requests.single.current.profileRevision, 2);
        expect(store.values, hasLength(1));
      },
    );

    test('cancellation after revocation fails closed', () async {
      final ownerResolver = _MemoryCredentialOwnerResolver(<CredentialOwner>[
        const CredentialOwner(
          projectId: 'project-1',
          profileId: 'profile-1',
          incarnationId: '00000000000000000000000000000001',
          profileRevision: 7,
        ),
      ])..cancelAfterRevoke = true;
      final invalidator = _MemorySourceInvalidationPort();
      final scopedVault = _scopedVault(ownerResolver, invalidator, store);
      final reference = await scopedVault.put(
        'profile-1',
        SecretMaterial([1]),
        _context(projectId: 'project-1'),
      );
      final cancellation = CancellationToken();

      await expectLater(
        scopedVault.delete(
          reference,
          _context(projectId: 'project-1', cancellation: cancellation),
        ),
        throwsA(isA<OperationCancelled>()),
      );

      expect(ownerResolver.revoked.single.profileRevision, 8);
      expect(invalidator.requests, hasLength(1));
      expect(invalidator.requests.single.previous.profileRevision, 7);
      expect(invalidator.requests.single.current.profileRevision, 8);
      expect(store.values, hasLength(1));
    });
  });
}

CredentialVaultAdapter _scopedVault(
  _MemoryCredentialOwnerResolver ownerResolver,
  _MemorySourceInvalidationPort invalidator,
  SecureSecretStore store,
) => CredentialVaultAdapter(
  store: store,
  providerId: 'provider.test',
  ownerResolver: ownerResolver,
  invalidator: invalidator,
);

OperationContext _context({
  String? projectId,
  CancellationToken? cancellation,
}) => OperationContext(
  correlationId: 'corr-1',
  cancellation: cancellation ?? CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: projectId,
);

final class _MemorySecureSecretStore implements SecureSecretStore {
  final Map<String, String> values = <String, String>{};
  bool failReads = false;

  @override
  Future<void> write(String key, String encodedSecret) async {
    values[key] = encodedSecret;
  }

  @override
  Future<String?> read(String key) async {
    if (failReads) throw StateError('private backend detail');
    return values[key];
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

final class _MemoryCredentialOwnerResolver implements CredentialOwnerResolver {
  _MemoryCredentialOwnerResolver(this.owners);

  List<CredentialOwner> owners;
  final List<CredentialOwner> revoked = <CredentialOwner>[];
  bool cancelAfterRevoke = false;

  @override
  Future<List<CredentialOwner>> resolveOwners(
    CredentialReference reference,
    OperationContext context,
  ) async => owners;

  @override
  Future<CredentialOwner> revoke(
    CredentialOwner owner,
    CredentialReference reference,
    OperationContext context,
  ) async {
    final updated = CredentialOwner(
      projectId: owner.projectId,
      profileId: owner.profileId,
      sourceId: owner.sourceId,
      incarnationId: owner.incarnationId,
      profileRevision: owner.profileRevision + 1,
    );
    revoked.add(updated);
    if (cancelAfterRevoke) context.cancellation.cancel();
    return updated;
  }
}

final class _MemorySourceInvalidationPort implements SourceInvalidationPort {
  final List<SourceInvalidationRequest> requests =
      <SourceInvalidationRequest>[];
  bool fail = false;

  @override
  Future<void> invalidate(
    SourceInvalidationRequest request,
    OperationContext context,
  ) async {
    requests.add(request);
    if (fail) throw StateError('private invalidation detail');
  }
}
