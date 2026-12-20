library dashboard_visualization_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/charts/chart_data_preparer.dart';
export 'src/charts/chart_spec.dart';
export 'src/advanced/offline_region_geometry.dart';
export 'src/charts/prepared_chart.dart';
export 'src/format/format_configuration.dart';
export 'src/format/format_exception.dart';
export 'src/format/locale_profile.dart';
export 'src/format/typed_value_formatter.dart';
export 'src/registry/advanced_visual_registry.dart';
export 'src/registry/authorized_visualization_adapter.dart';
export 'src/registry/registered_visual_registry.dart';
export 'src/registry/project_visual_spec_store.dart';
export 'src/registry/declarative_visual_validator.dart';
export 'src/registry/declarative_visual_types.dart';
export 'src/registry/visual_generation_gate.dart';
export 'src/interaction/decomposition_tree_intent.dart';
export 'src/interaction/tooltip_access_policy.dart';
export 'src/tabular/conditional_rule_exception.dart';
export 'src/tabular/conditional_rule_set.dart';
export 'src/tabular/conditional_rule_types.dart';
export 'src/tabular/error_aware_tabular_projectors.dart';
export 'src/tabular/matrix_aggregation.dart';
export 'src/tabular/matrix_projection.dart';
export 'src/tabular/matrix_projection_exception.dart';
export 'src/tabular/table_projection.dart';
export 'src/tabular/tabular_visual_projectors.dart';

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.visualization;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class VisualizationEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
