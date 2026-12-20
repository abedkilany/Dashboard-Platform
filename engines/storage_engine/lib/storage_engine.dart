library dashboard_storage_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/project/connection_profile_store_adapter.dart';
export 'src/project/project_local_dataset_store.dart';
export 'src/project/local_dataset_sql_port.dart';
export 'src/project/native_local_dataset_database.dart';
export 'src/project/drift_local_dataset_sql_port.dart';
export 'src/project/sqlite_local_dataset_store.dart';
export 'src/project/drift_project_database.dart';
export 'src/project/pbids_exporter.dart';
export 'src/project/project_database.dart';
export 'src/project/project_migrations.dart';
export 'src/project/project_store_adapter.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.storage;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class StorageEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
