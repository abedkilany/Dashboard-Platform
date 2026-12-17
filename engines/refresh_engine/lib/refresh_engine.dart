library dashboard_refresh_engine;

export 'package:dashboard_contracts/dashboard_contracts.dart';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.refresh;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class RefreshEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
