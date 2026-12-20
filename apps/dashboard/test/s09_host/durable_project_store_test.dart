import 'dart:io';

import 'package:dashboard_app/bootstrap/host/durable_project_store.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  test(
    'project metadata and profile adapters reopen the durable database',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'dashboard-project-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final context = OperationContext(
        correlationId: 'durable-project-test',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(minutes: 2)),
        projectId: 'project-1',
        principalId: 'test-principal',
        roleId: 'test-role',
        sourceScope: const [],
      );
      final first = await DurableProjectStore.open(
        appPrivateDataDirectory: directory,
      );
      await first.storage.saveProject(
        ProjectWrite(
          id: context.projectId!,
          name: 'Project',
          schemaVersion: 1,
          expectedRevision: null,
          data: const <String, Object?>{'settings': <String, Object?>{}},
        ),
        context,
      );
      await first.close();

      final reopened = await DurableProjectStore.open(
        appPrivateDataDirectory: directory,
      );
      try {
        final project = await reopened.storage.readProject(
          context.projectId!,
          context,
        );
        expect(project?.name, 'Project');
        expect(project?.schemaVersion, 1);
        expect(
          File('${directory.path}/project-metadata/dashboard-projects.sqlite')
              .existsSync(),
          isTrue,
        );
      } finally {
        await reopened.close();
      }
    },
  );
}
