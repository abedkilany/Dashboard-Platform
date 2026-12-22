import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/permission_invalidation_fanout.dart';
import '../../lib/src/permission_session_invalidation_callback.dart';

void main() {
  test(
    'forwards the exact scoped transition to the D02 session callback',
    () async {
      final context = OperationContext(
        correlationId: 'permission-invalidation',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(seconds: 5)),
        projectId: 'project-1',
        principalId: 'app-principal-1',
        roleId: 'role-1',
      );
      final event = PermissionInvalidationEvent(
        session: const SessionRef('session-1'),
        resource: const SecurityResource(kind: 'table', id: 'table-1'),
        previousGeneration: _generation(1),
        currentGeneration: _generation(2),
        previousRevision: 4,
        currentRevision: 5,
      );
      PermissionInvalidationEvent? received;
      OperationContext? receivedContext;
      final binding = CallbackPermissionSessionInvalidator((
        event,
        context,
      ) async {
        received = event;
        receivedContext = context;
      });

      await binding.invalidateSession(event, context);

      expect(received, same(event));
      expect(receivedContext, same(context));
      expect(received?.session, const SessionRef('session-1'));
      expect(
        received?.resource,
        const SecurityResource(kind: 'table', id: 'table-1'),
      );
      expect(received?.currentRevision, 5);
    },
  );
}

SourceGenerationStamp _generation(int revision) => SourceGenerationStamp(
  projectId: 'project-1',
  profileId: 'profile-1',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: revision,
  sourceId: 'sql_server:source-1',
);
