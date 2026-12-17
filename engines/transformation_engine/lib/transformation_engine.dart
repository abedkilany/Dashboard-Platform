library dashboard_transformation_engine;

export 'package:dashboard_contracts/dashboard_contracts.dart';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.transformation;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class TransformationEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
