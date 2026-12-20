import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/permissions/sql_server_permission_response_decoder.dart';

void main() {
  const decoder = SqlServerPermissionResponseDecoder();
  const sourceId = 'source-1';

  Map<String, Object?> response({
    String resourceId = sourceId,
    String operation = 'catalog.read',
    String state = 'unknown',
    String evidenceOperation = 'catalog.read',
    String reference = 'sqlserver:0123456789abcdef0123456789abcdef01234567',
  }) => <String, Object?>{
    'schemaVersion': 1,
    'resource': <String, Object?>{'kind': 'source', 'id': resourceId},
    'operations': <Object?>[
      <String, Object?>{'operation': operation, 'state': state},
    ],
    'evidence': <Object?>[
      <String, Object?>{
        'kind': 'grant:$evidenceOperation',
        'reference': reference,
        'observedAt': '2026-12-20T12:00:00Z',
      },
    ],
  };

  test('retains unknown, denied and granted provider states with evidence', () {
    for (final value in ['unknown', 'denied', 'granted']) {
      final grants = decoder.decodeGrants(
        response(state: value),
        sourceId,
        const SecurityResource(kind: 'source', id: sourceId),
      );
      expect(grants.operations.single.state.name, value);
      expect(grants.evidence.single.reference, startsWith('sqlserver:'));
    }
  });

  test('rejects missing, mismatched, or invalid grant evidence', () {
    final resource = const SecurityResource(kind: 'source', id: sourceId);
    expect(
      () => decoder.decodeGrants(
        response(operation: 'sqlserver.permission.select'),
        sourceId,
        resource,
      ),
      throwsFormatException,
    );
    expect(
      () => decoder.decodeGrants(
        response(evidenceOperation: 'sqlserver.permission.select'),
        sourceId,
        resource,
      ),
      throwsFormatException,
    );
    expect(
      () => decoder.decodeGrants(
        response(reference: 'sqlserver:not-a-hash'),
        sourceId,
        resource,
      ),
      throwsFormatException,
    );
    expect(
      () => decoder.decodeGrants(
        response(resourceId: 'other-source'),
        sourceId,
        resource,
      ),
      throwsFormatException,
    );
  });
}
