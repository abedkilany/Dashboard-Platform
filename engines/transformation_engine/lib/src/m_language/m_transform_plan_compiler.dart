import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';
import 'm_syntax.dart';

part 'm_transform_plan_compiler_lowering.dart';
part 'm_transform_plan_compiler_values.dart';

/// Compiles the fully reviewed M subset to persisted TransformPlan V2. Column
/// names must resolve to stable IDs from the current validated schema.
final class MTransformPlanCompiler with _MTransformPlanValues, _MTransformPlanLowering {
  MTransformPlanCompiler({
    required Map<String, ColumnId> columnIdsByName,
    Map<String, String> logicalTypesByName = const {},
  }) : columnIdsByName = Map.unmodifiable(columnIdsByName),
       logicalTypesByName = Map.unmodifiable(logicalTypesByName);

  final Map<String, ColumnId> columnIdsByName;
  final Map<String, String> logicalTypesByName;

  MPlanCompilationResult compile(MQuery query, {required int revision}) {
    try {
      final refs = <String, TransformInputRef>{
        'Source': const TransformInputRef(
          kind: TransformInputKind.source,
          id: 'Source',
        ),
      };
      final steps = <TransformStep>[];
      for (final binding in query.bindings) {
        try {
          switch (binding.value) {
            case MIdentifier(:final name):
              final reference = refs[name];
              if (reference == null) {
                return _failure('m.compileUnknownInput', binding.span);
              }
              refs[binding.name] = reference;
            case MTableCall():
              final compiled = _compileCall(
                binding.name,
                binding.value as MTableCall,
                refs,
              );
              if (compiled is MPlanCompilationResult) return compiled;
              final step = compiled as TransformStep;
              final descriptor = TransformOperatorCatalog.forId(step.operator);
              if (descriptor == null || descriptor.validate(step) != null) {
                return _failure(
                  'm.compileOperatorArguments',
                  _bindingErrorSpan(binding),
                );
              }
              steps.add(step);
              refs[binding.name] = TransformInputRef(
                kind: TransformInputKind.step,
                id: binding.name,
              );
            default:
              return _failure('m.compileUnsupportedExpression', binding.span);
          }
        } on TransformProtocolException catch (error) {
          return _failure(error.code, _bindingErrorSpan(binding));
        } on ArgumentError {
          return _failure('m.compileInvalidArguments', _bindingErrorSpan(binding));
        }
      }
      final result = query.result;
      if (result is! MIdentifier || !refs.containsKey(result.name)) {
        return _failure('m.compileResultMustBeTable', result.span);
      }
      return MPlanCompilationResult.success(
        TransformPlan(
          schemaVersion: 2,
          revision: revision,
          declaredInputs: const ['Source'],
          steps: steps,
        ),
      );
    } on TransformProtocolException catch (error) {
      return MPlanCompilationResult.failure(
        MParseDiagnostic(
          code: error.code,
          message: 'M query could not be compiled safely.',
          span: _emptySpan,
        ),
      );
    } on ArgumentError {
      return MPlanCompilationResult.failure(
        MParseDiagnostic(
          code: 'm.compileInvalidPlan',
          message: 'M query could not be compiled safely.',
          span: _emptySpan,
        ),
      );
    }
  }

  static MSourceSpan _bindingErrorSpan(MLetBinding binding) =>
      binding.value is MTableCall
      ? (binding.value as MTableCall).span
      : binding.span;

  static MPlanCompilationResult _failure(String code, MSourceSpan span) =>
      MPlanCompilationResult.failure(
        MParseDiagnostic(
          code: code,
          message: 'M query could not be compiled safely.',
          span: span,
        ),
      );

  static const MSourceSpan _emptySpan = MSourceSpan(
    startOffset: 0,
    endOffset: 0,
    line: 1,
    column: 1,
  );
}

final class MPlanCompilationResult {
  MPlanCompilationResult._({this.plan, required this.diagnostics});

  factory MPlanCompilationResult.success(TransformPlan plan) =>
      MPlanCompilationResult._(plan: plan, diagnostics: const []);

  factory MPlanCompilationResult.failure(MParseDiagnostic diagnostic) =>
      MPlanCompilationResult._(diagnostics: [diagnostic]);

  final TransformPlan? plan;
  final List<MParseDiagnostic> diagnostics;
  bool get isSuccess => plan != null && diagnostics.isEmpty;
}
