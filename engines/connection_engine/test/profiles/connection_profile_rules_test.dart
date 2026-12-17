import 'package:dashboard_connection_engine/connection_engine.dart';
import 'package:test/test.dart';

void main() {
  group('connection profile validation', () {
    test('rejects invalid host, port, and duplicate scoped name (AC-F004)', () {
      final draft = ConnectionProfileDraft(
        id: '',
        projectId: 'project-1',
        name: 'Warehouse',
        providerId: 'postgresql',
        endpoint: Uri(scheme: 'tcp', host: '', port: 70000),
      );
      final issues = validateConnectionProfile(
        draft,
        existingNames: const ['warehouse'],
      );
      expect(
        issues.map((issue) => issue.field),
        containsAll(['id', 'endpoint', 'name']),
      );
    });

    test('requires and type-checks provider parameters (AC-F015)', () {
      final draft = ConnectionProfileDraft(
        id: 'p1',
        projectId: 'project-1',
        name: 'Warehouse',
        providerId: 'postgresql',
        endpoint: Uri(scheme: 'tcp', host: 'db.example', port: 5432),
        parameters: const {
          'sslMode': BooleanParameterValue(true),
          'timeout': IntegerParameterValue(900),
        },
      );
      final issues = validateConnectionProfile(
        draft,
        parameterSpecs: const [
          ConnectionParameterSpec(
            name: 'sslMode',
            type: ProfileParameterType.text,
            required: true,
          ),
          ConnectionParameterSpec(
            name: 'timeout',
            type: ProfileParameterType.integer,
            minimum: 1,
            maximum: 120,
          ),
        ],
      );
      expect(issues, hasLength(2));
    });
  });
}
