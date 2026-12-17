import 'package:dashboard_contracts/dashboard_contracts.dart';

OperationContext fixtureContext({String correlationId = 'fixture-request'}) =>
    OperationContext(
      correlationId: correlationId,
      cancellation: CancellationToken(),
      deadline: DateTime.utc(2099),
    );
