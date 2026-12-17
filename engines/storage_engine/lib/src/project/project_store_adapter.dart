import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'project_database.dart';
import 'project_metadata_validator.dart';
import 'project_migrations.dart';

/// Converts stored project rows to the public StoragePort while preserving
/// optimistic concurrency and all-or-nothing writes.
final class ProjectStoreAdapter implements StoragePort {
  ProjectStoreAdapter({
    required ProjectDatabase database,
    required ProjectMigrationRegistry migrations,
    required this.currentSchemaVersion,
  }) : _database = database,
       _migrations = migrations;

  final ProjectDatabase _database;
  final ProjectMigrationRegistry _migrations;
  final int currentSchemaVersion;

  @override
  Future<ProjectDocument?> readProject(String id, OperationContext context) =>
      _run(
        context,
        () => _database.transaction((tx) async {
          final record = await tx.findProject(id);
          if (record == null) return null;
          final migrated = _migrate(record);
          if (!identical(migrated, record) &&
              !await tx.replaceProject(
                migrated,
                expectedRevision: record.revision,
              )) {
            throw const StorageException(
              StorageErrorCode.revisionConflict,
              'Project changed while its schema was being migrated.',
            );
          }
          context.checkActive();
          return migrated.toDocument();
        }),
      );

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) => _run(
    context,
    () => _database.transaction((tx) async {
      validateProjectMetadata(
        currentSchemaVersion: currentSchemaVersion,
        id: write.id,
        name: write.name,
        schemaVersion: write.schemaVersion,
        data: write.data,
        modelRevision: write.modelRevision,
        refs: write.refs,
      );
      final existing = await tx.findProject(write.id);
      final expected = write.expectedRevision;
      if (existing == null) {
        if (expected != null) {
          throw const StorageException(
            StorageErrorCode.notFound,
            'Project does not exist.',
          );
        }
        final created = StoredProject(
          id: write.id,
          name: write.name.trim(),
          schemaVersion: write.schemaVersion,
          revision: 0,
          updatedAt: DateTime.now().toUtc(),
          data: Map<String, Object?>.unmodifiable(write.data),
          modelRevision: write.modelRevision,
          refs: write.refs,
        );
        await tx.insertProject(created);
        context.checkActive();
        return created.toDocument();
      }
      if (expected == null) {
        throw const StorageException(
          StorageErrorCode.alreadyExists,
          'Project already exists; an expected revision is required.',
        );
      }
      if (existing.revision != expected) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Project revision changed since it was opened.',
        );
      }
      final updated = StoredProject(
        id: write.id,
        name: write.name.trim(),
        schemaVersion: write.schemaVersion,
        revision: existing.revision + 1,
        updatedAt: DateTime.now().toUtc(),
        data: Map<String, Object?>.unmodifiable(write.data),
        modelRevision: write.modelRevision,
        refs: write.refs,
      );
      if (!await tx.replaceProject(
        updated,
        expectedRevision: existing.revision,
      )) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Project revision changed before the save was committed.',
        );
      }
      context.checkActive();
      return updated.toDocument();
    }),
  );

  @override
  Future<List<ProjectDocument>> listProjects(OperationContext context) => _run(
    context,
    () => _database.transaction((tx) async {
      final projects = await tx.allProjects();
      final result = <ProjectDocument>[];
      for (final project in projects) {
        final migrated = _migrate(project);
        if (!identical(migrated, project) &&
            !await tx.replaceProject(
              migrated,
              expectedRevision: project.revision,
            )) {
          throw const StorageException(
            StorageErrorCode.revisionConflict,
            'Project changed while its schema was being migrated.',
          );
        }
        result.add(migrated.toDocument());
      }
      context.checkActive();
      return List<ProjectDocument>.unmodifiable(result);
    }),
  );

  @override
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  ) => _run(
    context,
    () => _database.transaction((tx) async {
      final existing = await tx.findProject(id);
      if (existing == null) {
        throw const StorageException(
          StorageErrorCode.notFound,
          'Project does not exist.',
        );
      }
      if (existing.revision != expectedRevision) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Project revision changed since it was opened.',
        );
      }
      if (!await tx.removeProject(id, expectedRevision: expectedRevision)) {
        throw const StorageException(
          StorageErrorCode.revisionConflict,
          'Project revision changed before deletion was committed.',
        );
      }
      context.checkActive();
    }),
  );

  StoredProject _migrate(StoredProject project) {
    if (project.schemaVersion > currentSchemaVersion) {
      throw StorageException(
        StorageErrorCode.unsupportedSchema,
        'Project schema ${project.schemaVersion} is newer than supported schema '
        '$currentSchemaVersion.',
      );
    }
    if (project.schemaVersion == currentSchemaVersion) {
      validateProjectMetadata(
        currentSchemaVersion: currentSchemaVersion,
        id: project.id,
        name: project.name,
        schemaVersion: project.schemaVersion,
        data: project.data,
        modelRevision: project.modelRevision,
        refs: project.refs,
      );
      return project;
    }
    final migratedData = _migrations.migrate(
      fromVersion: project.schemaVersion,
      toVersion: currentSchemaVersion,
      data: project.data,
    );
    validateProjectMetadata(
      currentSchemaVersion: currentSchemaVersion,
      id: project.id,
      name: project.name,
      schemaVersion: currentSchemaVersion,
      data: migratedData,
      modelRevision: project.modelRevision,
      refs: project.refs,
    );
    return StoredProject(
      id: project.id,
      name: project.name,
      schemaVersion: currentSchemaVersion,
      revision: project.revision + 1,
      updatedAt: DateTime.now().toUtc(),
      data: Map<String, Object?>.unmodifiable(migratedData),
      modelRevision: project.modelRevision,
      refs: project.refs,
    );
  }

  Future<T> _run<T>(
    OperationContext context,
    Future<T> Function() action,
  ) async {
    try {
      context.checkActive();
      return await action();
    } on OperationCancelled {
      throw const StorageException(
        StorageErrorCode.cancelled,
        'Storage operation cancelled.',
      );
    } on OperationDeadlineExceeded {
      throw const StorageException(
        StorageErrorCode.cancelled,
        'Storage operation deadline elapsed.',
      );
    }
  }
}
