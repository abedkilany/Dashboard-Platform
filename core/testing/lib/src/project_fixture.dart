import 'package:dashboard_contracts/dashboard_contracts.dart';

ProjectDocument emptyProjectFixture({String id = 'fixture-project'}) =>
    ProjectDocument(
      id: id,
      name: 'Fixture project',
      schemaVersion: 1,
      revision: 1,
      updatedAt: DateTime.utc(2026),
      data: const <String, Object?>{},
    );
