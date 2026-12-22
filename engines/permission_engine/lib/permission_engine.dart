library dashboard_permission_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/permission_authorization_adapter.dart';
export 'src/permission_invalidation_fanout.dart';
export 'src/permission_policy_provisioner.dart';
export 'src/permission_policy_repository.dart';
export 'src/permission_port_adapter.dart';
export 'src/permission_session_invalidation_callback.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.permission;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class PermissionEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
