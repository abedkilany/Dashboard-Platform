import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';

typedef TransformStepHandler = EngineResult<TransformErrorPageRecord> Function(
  TransformStep step,
  List<TransformErrorPageRecord> inputs,
  OperationContext context,
);

typedef TransformPlanFoldDelegate = EngineResult<QueryPlan> Function(
  TransformPlan plan,
  Map<String, SchemaSnapshot> declaredInputSchemas,
  OperationContext context,
);
