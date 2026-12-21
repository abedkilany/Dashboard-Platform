import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/catalog/catalog_cursor_registry.dart';

void main() {
  test('ordered JSON identity rejects delimiter-colliding callers', () {
    final registry = CatalogCursorRegistry();
    final generationA = SourceGenerationStamp(
      projectId: 'b\u001fc',
      profileId: 'profile-1',
      incarnationId: '0123456789abcdef0123456789abcdef',
      profileRevision: 3,
      sourceId: 'source-1',
    );
    final generationB = SourceGenerationStamp(
      projectId: 'c',
      profileId: 'profile-1',
      incarnationId: '0123456789abcdef0123456789abcdef',
      profileRevision: 3,
      sourceId: 'source-1',
    );
    final bindingA = CatalogCursorBinding(
      session: const SessionRef('a'),
      projectId: 'b\u001fc',
      principalId: 'd',
      roleId: null,
      generation: generationA,
      resources: const <SecurityResource>[
        SecurityResource(kind: 'source', id: 'source-1'),
      ],
      operation: 'listDatabases',
      purpose: 'catalog.read',
      pageLimit: 20,
      grantRevisions: const <String>['grant-A'],
    );
    final bindingB = CatalogCursorBinding(
      session: const SessionRef('a\u001fb'),
      projectId: 'c',
      principalId: 'd',
      roleId: null,
      generation: generationB,
      resources: const <SecurityResource>[
        SecurityResource(kind: 'source', id: 'source-1'),
      ],
      operation: 'listDatabases',
      purpose: 'catalog.read',
      pageLimit: 20,
      grantRevisions: const <String>['grant-A'],
    );

    // A separator-joined tuple would collapse these distinct identities.
    expect(
      <String>['a', 'b\u001fc', 'd', ''].join('\u001f'),
      <String>['a\u001fb', 'c', 'd', ''].join('\u001f'),
    );
    final cursor = registry.issue(
      providerCursor: 'provider-cursor',
      binding: bindingA,
    );

    expect(registry.resolve(cursor, binding: bindingA), isNotNull);
    expect(registry.resolve(cursor, binding: bindingB), isNull);
  });
}
