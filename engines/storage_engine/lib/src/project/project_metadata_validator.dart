import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'project_snapshot_codec.dart';

void validateProjectMetadata({
  required int currentSchemaVersion,
  required String id,
  required String name,
  required int schemaVersion,
  required Map<String, Object?> data,
  int modelRevision = 0,
  List<ProjectReference> refs = const [],
}) {
  if (id.trim().isEmpty || name.trim().isEmpty) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Project ID and name are required.',
    );
  }
  if (schemaVersion != currentSchemaVersion) {
    throw StorageException(
      StorageErrorCode.unsupportedSchema,
      'Writes require schema $currentSchemaVersion.',
    );
  }
  if (modelRevision < 0 ||
      refs.any((ref) => ref.kind.trim().isEmpty || ref.id.trim().isEmpty)) {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Project model revision or references are invalid.',
    );
  }
  try {
    ProjectSnapshotCodec(currentSchemaVersion: currentSchemaVersion).validate(
      ProjectSnapshot(
        projectId: id,
        schemaVersion: schemaVersion,
        revision: 0,
        updatedAtUtc: DateTime.utc(2000),
        payload: data,
        modelRevision: modelRevision,
        refs: refs,
      ),
    );
  } on ProjectFormatException catch (error) {
    throw StorageException(StorageErrorCode.invalidDocument, error.message);
  } on Object {
    throw const StorageException(
      StorageErrorCode.invalidDocument,
      'Project metadata must contain JSON-compatible values.',
    );
  }
}
