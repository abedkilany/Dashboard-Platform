library dashboard_diagnostics_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.diagnostics;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class DiagnosticsEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
