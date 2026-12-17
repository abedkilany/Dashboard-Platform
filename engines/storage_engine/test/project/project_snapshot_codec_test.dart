import 'package:dashboard_storage_engine/src/project/project_snapshot_codec.dart';
import 'package:test/test.dart';

void main() {
  const codec = ProjectSnapshotCodec(currentSchemaVersion: 1);

  test('round trips UTC project metadata', () {
    final snapshot = ProjectSnapshot(
      projectId: 'project-1',
      schemaVersion: 1,
      revision: 3,
      updatedAtUtc: DateTime.utc(2026, 12, 17),
      payload: const {'credentialRef': 'vault-ref-1'},
    );

    final restored = codec.decode(codec.encode(snapshot));
    expect(restored.projectId, snapshot.projectId);
    expect(restored.revision, 3);
    expect(restored.updatedAtUtc.isUtc, isTrue);
    expect(restored.payload['credentialRef'], 'vault-ref-1');
  });

  test('rejects newer schema without creating a writable snapshot', () {
    expect(
      () => codec.decode(
        '{"schemaVersion":2,"projectId":"future","revision":0,'
        '"updatedAtUtc":"2026-12-17T00:00:00.000Z","payload":{}}',
      ),
      throwsA(isA<UnsupportedProjectSchemaException>()),
    );
  });

  test('rejects raw credential material in the project payload', () {
    expect(
      () => codec.encode(
        ProjectSnapshot(
          projectId: 'project-1',
          schemaVersion: 1,
          revision: 0,
          updatedAtUtc: DateTime.utc(2026),
          payload: const {
            'source': {'password': 'not-allowed'},
          },
        ),
      ),
      throwsA(isA<ProjectFormatException>()),
    );
  });
}
