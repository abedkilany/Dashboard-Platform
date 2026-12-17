library dashboard_calculation_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.calculation;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class CalculationEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
