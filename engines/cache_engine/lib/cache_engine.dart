library dashboard_cache_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/query_cache_authority_revalidator.dart'
    show
        CurrentQueryCacheAuthority,
        QueryCacheScope,
        ResolveCurrentQueryCacheAuthority;
export 'src/scoped_query_cache.dart' show ScopedQueryCache;

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.cache;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class CacheEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
