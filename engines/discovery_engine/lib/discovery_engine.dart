library dashboard_discovery_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/catalog/catalog_access_guard.dart';
export 'src/catalog/catalog_current_schema_resolver.dart';
export 'src/catalog/catalog_discovery_service.dart'
    show CatalogDiscoveryService, ResolveCurrentCatalogSchema;
export 'src/catalog/catalog_preview_result_handoff.dart';
export 'src/catalog/catalog_preview_service.dart'
    show AuthorizeCatalogPreview, CatalogPreviewService;

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.discovery;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class DiscoveryEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
