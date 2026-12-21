import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/registry/project_visual_spec_store.dart';

void main() {
  late _Storage storage;
  late ProjectVisualSpecStore store;
  late OperationContext context;

  setUp(() {
    storage = _Storage();
    context = OperationContext(
      correlationId: 'visual-store-test',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      projectId: 'project-a',
      principalId: 'user-a',
      roleId: 'editor',
    );
    store = ProjectVisualSpecStore(
      storage: storage,
      authorize:
          ({required operation, required visualId, required context}) async =>
              context.projectId == 'project-a' &&
              context.principalId == 'user-a' &&
              context.roleId == 'editor' &&
              visualId == 'visual-a' &&
              const <String>{'read', 'write', 'delete'}.contains(operation),
    );
  });

  test(
    'persists typed visual specs with per-visual revisions and CAS',
    () async {
      await store.save(
        spec: _spec(1),
        expectedRevision: null,
        context: context,
      );
      final loaded = await store.resolve('visual-a', context);
      expect(loaded?.revision, 1);
      expect(loaded?.bindings.single.columnId, 'amount');
      expect(loaded?.interaction.fields['selectionEnabled'], isTrue);

      await store.save(spec: _spec(2), expectedRevision: 1, context: context);
      expect((await store.resolve('visual-a', context))?.revision, 2);
      await expectLater(
        store.save(spec: _spec(3), expectedRevision: 1, context: context),
        throwsA(isA<Exception>()),
      );
      await store.delete(
        visualId: 'visual-a',
        expectedRevision: 2,
        context: context,
      );
      expect(await store.resolve('visual-a', context), isNull);
      await store.save(spec: _spec(4), expectedRevision: 3, context: context);
      expect((await store.resolve('visual-a', context))?.revision, 4);
    },
  );

  test('fails closed for other project, owner and role scopes', () async {
    await store.save(spec: _spec(1), expectedRevision: null, context: context);
    final otherProject = _context(project: 'project-b');
    final otherOwner = _context(owner: 'user-b');
    final otherRole = _context(role: 'viewer');
    expect(await store.resolve('visual-a', otherProject), isNull);
    expect(await store.resolve('visual-a', otherOwner), isNull);
    expect(await store.resolve('visual-a', otherRole), isNull);
    await store.delete(
      visualId: 'visual-a',
      expectedRevision: 1,
      context: context,
    );
  });
}

VisualSpec _spec(int revision) => VisualSpec(
  id: 'visual-a',
  type: 'table',
  revision: revision,
  bindings: const <VisualBinding>[
    VisualBinding(role: 'value', columnId: 'amount'),
  ],
  format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
  style: VisualStyle(schemaVersion: 1, fields: const <String, Object?>{}),
  interaction: VisualInteraction(
    schemaVersion: 1,
    fields: const <String, Object?>{'selectionEnabled': true},
  ),
);

OperationContext _context({
  String project = 'project-a',
  String owner = 'user-a',
  String role = 'editor',
}) => OperationContext(
  correlationId: 'visual-store-other',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: project,
  principalId: owner,
  roleId: role,
);

final class _Storage implements StoragePort {
  ProjectDocument? document = ProjectDocument(
    id: 'project-a',
    name: 'Project A',
    schemaVersion: 1,
    revision: 1,
    updatedAt: DateTime.now().toUtc(),
    data: const <String, Object?>{},
  );

  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => id == document?.id ? document : null;

  @override
  Future<ProjectDocument> saveProject(
    ProjectWrite write,
    OperationContext context,
  ) async {
    if (write.expectedRevision != document?.revision) {
      throw const StorageException(
        StorageErrorCode.revisionConflict,
        'revision',
      );
    }
    return document = ProjectDocument(
      id: write.id,
      name: write.name,
      schemaVersion: write.schemaVersion,
      revision: document!.revision + 1,
      updatedAt: DateTime.now().toUtc(),
      data: write.data,
      modelRevision: write.modelRevision,
      refs: write.refs,
    );
  }

  @override
  Future<List<ProjectDocument>> listProjects(OperationContext context) async =>
      document == null ? <ProjectDocument>[] : <ProjectDocument>[document!];

  @override
  Future<void> deleteProject(
    String id,
    int expectedRevision,
    OperationContext context,
  ) async {
    if (document?.revision != expectedRevision) {
      throw const StorageException(
        StorageErrorCode.revisionConflict,
        'revision',
      );
    }
    document = null;
  }
}
