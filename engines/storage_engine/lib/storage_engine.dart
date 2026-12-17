library dashboard_storage_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.storage;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class StorageEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
