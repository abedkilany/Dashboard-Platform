library dashboard_kpi_engine;

export 'package:dashboard_contracts/dashboard_contracts.dart';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.kpi;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class KpiEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
