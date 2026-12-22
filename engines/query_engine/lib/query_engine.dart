library dashboard_query_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/authorized_derived_result_evaluator.dart';
export 'src/catalog_preview_plan_authorizer.dart';
export 'src/current_query_authority_resolver.dart';
export 'src/current_transform_pipeline_resolver.dart';
export 'src/imported_dataset_query.dart';
export 'src/project_query_plan_authorizer.dart';
export 'src/provider_execute_frame_binder.dart';
export 'src/provider_query_diagnostics.dart';
export 'src/query_plan_snapshot.dart'
    show FoldedGroupOverflowGuard, QueryPlanSnapshot, RegisteredQueryPlanIntent;
export 'src/registered_catalog_preview.dart';
export 'src/registered_catalog_preview_execution.dart';
export 'src/registered_import_dataset_execution.dart';
export 'src/registered_quality_reports.dart';
export 'src/registered_query_execution.dart';
export 'src/registered_query_results.dart'
    show RegisteredQueryResults, ReauthorizeResultPage;
export 'src/transform_query_folding.dart';
export 'src/trusted_query_plan_registry.dart'
    show AuthorizeTrustedQueryPlan, TrustedQueryPlanRegistry;

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.query;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class QueryEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
