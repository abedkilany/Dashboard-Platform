library dashboard_security_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/source_privacy/project_source_privacy_authority.dart';
export 'src/source_privacy/source_privacy_policy.dart';
export 'src/vault/credential_vault_adapter.dart';
export 'src/vault/secure_secret_store.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.security;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class SecurityEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
