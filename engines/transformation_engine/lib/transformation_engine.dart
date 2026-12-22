library dashboard_transformation_engine;

import 'package:dashboard_contracts/dashboard_contracts.dart';

export 'package:dashboard_contracts/dashboard_contracts.dart';

export 'src/m_language/m_evaluator.dart'
    show
        MExecutionResult,
        MInputBatchValidator,
        MTableOperatorCall,
        MTableOperatorResolver,
        MQueryEvaluator;
export 'src/m_language/m_parser.dart' show MParser;
export 'src/m_language/m_source_compiler.dart'
    show MSourceCompiler, MSourceCompilationResult;
export 'src/m_language/m_syntax.dart'
    show MSourceSpan, MParseDiagnostic, MParseResult, MQuery;
export 'src/m_language/m_transform_plan_compiler.dart'
    show MTransformPlanCompiler, MPlanCompilationResult;
export 'src/operator_protocol.dart'
    show
        TransformCellIssue,
        TransformCellIssueRecord,
        TransformErrorPage,
        TransformErrorPageRecord,
        TransformOperatorCatalog,
        TransformOperatorDescriptor,
        TransformPlanV2Codec,
        TransformProtocolException;
export 'src/pipeline/error_aware_transformation_adapter.dart'
    show ErrorAwareTransformationAdapter;
export 'src/pipeline/project_pipeline_repository.dart'
    show ProjectTransformPipelineRepository;
export 'src/pipeline/structured_transformation_engine.dart'
    show StructuredTransformationEngine;
export 'src/pipeline/transform_plan_folding_adapter.dart'
    show TransformPlanFoldingAdapter;
export 'src/pipeline/transform_step_handler.dart'
    show TransformPlanFoldDelegate, TransformStepHandler;

/// Stable identifier for this engine's public lifecycle contract.
const EngineId engineId = EngineId.transformation;

/// Engine-specific implementations must add real owned use cases before acceptance.
abstract interface class TransformationEngine implements EngineContract {
  @override
  EngineId get id => engineId;
}
