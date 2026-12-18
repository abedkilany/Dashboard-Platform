import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Feature-local adapter for the public transformation port. The app screen
/// receives diagnostics and a validated V2 plan without importing engine code.
final class MEditorSession {
  MEditorSession({required this.transformation, required this.context});

  final TransformationPort transformation;
  final OperationContext context;

  String _text = '';
  String get text => _text;

  Future<MEditorCompileResult> compile(String text) async {
    _text = text;
    final result = await transformation.parseM(text, context);
    return switch (result) {
      EngineFailed<TransformPlan>(:final failure) => MEditorCompileResult(
        diagnostics: [
          MEditorCompileDiagnostic(
            code: failure.code,
            message: failure.message,
          ),
        ],
      ),
      EngineSuccess<TransformPlan>(:final value) =>
        value.schemaVersion == 2
            ? MEditorCompileResult(plan: value, diagnostics: const [])
            : MEditorCompileResult(
                diagnostics: [
                  MEditorCompileDiagnostic(
                    code: 'm.planVersionUnsupported',
                    message: 'M source did not compile to a structured plan.',
                  ),
                ],
              ),
    };
  }
}

final class MEditorCompileDiagnostic {
  const MEditorCompileDiagnostic({required this.code, required this.message});

  final String code;
  final String message;
}

final class MEditorCompileResult {
  MEditorCompileResult({
    this.plan,
    required List<MEditorCompileDiagnostic> diagnostics,
  }) : diagnostics = List<MEditorCompileDiagnostic>.unmodifiable(diagnostics);

  final TransformPlan? plan;
  final List<MEditorCompileDiagnostic> diagnostics;
  bool get isSuccess => plan != null && diagnostics.isEmpty;
}
