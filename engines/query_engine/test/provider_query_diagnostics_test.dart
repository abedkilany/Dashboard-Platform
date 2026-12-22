import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/provider_query_diagnostics.dart';
import 'package:test/test.dart';

void main() {
  test('records only safe outcome and elapsed fields', () async {
    final context = OperationContext(
      correlationId: 'db.internal/password=secret',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(seconds: 30)),
      principalId: 'principal-secret',
      sourceScope: const <String>['customer-db-secret'],
    );
    SafeEvent? captured;
    final diagnostics = ProviderQueryDiagnostics((event, passedContext) async {
      captured = event;
      expect(passedContext, same(context));
    });

    await diagnostics.observer(
      elapsed: const Duration(milliseconds: 7),
      succeeded: true,
      context: context,
    );

    expect(captured, isNotNull);
    expect(captured!.fields['kind'], 'provider_query');
    expect(captured!.fields['correlationId'], 'redacted');
    expect(captured!.fields['sourceAlias'], 'source');
    expect(captured!.fields['elapsedMicros'], 7000);
    expect(captured!.fields['outcome'], 'success');
    expect(captured!.fields.keys, <String>{
      'kind',
      'correlationId',
      'sourceAlias',
      'elapsedMicros',
      'outcome',
    });
    expect(captured!.fields.toString(), isNot(contains('secret')));
    expect(captured!.fields.toString(), isNot(contains('db.internal')));
  });

  test('maps failure to a fixed label and ignores negative duration', () async {
    final context = OperationContext(
      correlationId: 'request-1',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(seconds: 30)),
    );
    SafeEvent? captured;
    var calls = 0;
    final diagnostics = ProviderQueryDiagnostics((event, _) async {
      calls++;
      captured = event;
    });

    await diagnostics.observer(
      elapsed: const Duration(microseconds: -1),
      succeeded: false,
      context: context,
    );
    expect(calls, 0);
    await diagnostics.observer(
      elapsed: Duration.zero,
      succeeded: false,
      context: context,
    );
    expect(captured!.fields['outcome'], 'failed');
    expect(captured!.fields['elapsedMicros'], 0);
  });

  test(
    'preserves a canonical UUID and ignores a diagnostics sink failure',
    () async {
      final context = OperationContext(
        correlationId: '123e4567-e89b-42d3-a456-426614174000',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(seconds: 30)),
      );
      final diagnostics = ProviderQueryDiagnostics((event, _) async {
        expect(event.fields['correlationId'], context.correlationId);
        throw StateError('unsafe sink details');
      });
      await expectLater(
        diagnostics.observer(
          elapsed: const Duration(milliseconds: 1),
          succeeded: true,
          context: context,
        ),
        completes,
      );
    },
  );
}
