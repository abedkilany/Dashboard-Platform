library dashboard_query_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';
export 'src/registered_query_results.dart'
    show RegisteredQueryResults, ReauthorizeResultPage;

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.query;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class QueryEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
