import 'package:dashboard_transformation_engine/transformation_engine.dart';

typedef ResolveMSourceCompiler = Future<MSourceCompiler?> Function(
  OperationContext context,
);
typedef ResolveProjectRevision = Future<int?> Function(
  OperationContext context,
);

/// Feature use case for compiling, reopening, and saving editable M documents.
///
/// The host resolves a compiler from the current authorized schema. This class
/// never opens a source connection or reads source rows itself.
final class MEditorSession {
  MEditorSession({
    required this.pipelines,
    required this.newContext,
    required this.resolveProjectRevision,
    required this.resolveCompiler,
  });

  final MSourcePipelineRepositoryPort pipelines;
  final OperationContext Function() newContext;
  final ResolveProjectRevision resolveProjectRevision;
  final ResolveMSourceCompiler resolveCompiler;

  String _text = '';
  StoredTransformPipeline? _opened;
  int _editGeneration = 0;

  String get text => _text;
  StoredTransformPipeline? get openedPipeline => _opened;

  void edit(String text) {
    _text = text;
    _editGeneration++;
  }

  Future<MEditorCompileResult> compile({String? source, int? revision}) async {
    if (source != null && source != _text) edit(source);
    final generation = _editGeneration;
    final context = newContext();
    try {
      context.checkActive();
      final compiler = await resolveCompiler(context);
      if (compiler == null) {
        return MEditorCompileResult.failure([
          const MEditorCompileDiagnostic(
            code: 'm.schemaUnavailable',
            message: 'Current authorized schema is unavailable.',
            line: 1,
            column: 1,
          ),
        ]);
      }
      final targetRevision = revision ?? (_opened?.plan.revision ?? -1) + 1;
      final result = compiler.compile(_text, revision: targetRevision);
      if (generation != _editGeneration) {
        return MEditorCompileResult.failure([
          const MEditorCompileDiagnostic(
            code: 'm.editChangedDuringCompile',
            message: 'The query changed while it was being validated.',
            line: 1,
            column: 1,
          ),
        ]);
      }
      return result.isSuccess
          ? MEditorCompileResult.success(result.plan!)
          : MEditorCompileResult.failure([
              for (final diagnostic in result.diagnostics)
                MEditorCompileDiagnostic(
                  code: diagnostic.code,
                  message: diagnostic.message,
                  line: diagnostic.span.line,
                  column: diagnostic.span.column,
                ),
            ]);
    } on OperationCancelled {
      return MEditorCompileResult.failure([
        const MEditorCompileDiagnostic(
          code: 'm.cancelled',
          message: 'Query validation was cancelled.',
          line: 1,
          column: 1,
        ),
      ]);
    } on OperationDeadlineExceeded {
      return MEditorCompileResult.failure([
        const MEditorCompileDiagnostic(
          code: 'm.deadlineExceeded',
          message: 'Query validation exceeded its deadline.',
          line: 1,
          column: 1,
        ),
      ]);
    } on Object {
      return MEditorCompileResult.failure([
        const MEditorCompileDiagnostic(
          code: 'm.validationUnavailable',
          message: 'Query validation is unavailable.',
          line: 1,
          column: 1,
        ),
      ]);
    }
  }

  Future<EngineResult<StoredTransformPipeline>> open(String pipelineId) async {
    _opened = null;
    final generation = _editGeneration;
    final context = newContext();
    try {
      context.checkActive();
      final loaded = await pipelines.loadPipeline(pipelineId, context);
      if (loaded case EngineSuccess<StoredTransformPipeline>(:final value)) {
        if (generation != _editGeneration) {
          return const EngineResult.failure(
            EngineFailure(
              code: 'm.editChangedDuringOpen',
              message: 'The query changed while the saved query was opening.',
            ),
          );
        }
        if (value.mSource == null) {
          return const EngineResult.failure(
            EngineFailure(
              code: 'm.sourceUnavailable',
              message: 'This saved pipeline has no editable M source.',
            ),
          );
        }
        _opened = value;
        _text = value.mSource!;
        _editGeneration++;
      }
      return loaded;
    } on Object {
      return const EngineResult.failure(
        EngineFailure(
          code: 'm.documentUnavailable',
          message: 'Saved M query is unavailable.',
        ),
      );
    }
  }

  Future<EngineResult<StoredTransformPipeline>> save(String pipelineId) async {
    final target = _opened?.pipelineId == pipelineId ? _opened : null;
    final source = _text;
    final generation = _editGeneration;
    final compiled = await compile(
      source: source,
      revision: (target?.plan.revision ?? -1) + 1,
    );
    if (!compiled.isSuccess) {
      final diagnostic = compiled.diagnostics.first;
      return EngineResult.failure(
        EngineFailure(code: diagnostic.code, message: diagnostic.message),
      );
    }
    if (generation != _editGeneration) {
      return const EngineResult.failure(
        EngineFailure(
          code: 'm.editChangedDuringSave',
          message: 'The query changed while it was being saved.',
          retryable: true,
        ),
      );
    }
    final context = newContext();
    try {
      context.checkActive();
      final projectRevision = await resolveProjectRevision(context);
      if (projectRevision == null || projectRevision < 0) {
        return const EngineResult.failure(
          EngineFailure(
            code: 'm.projectRevisionUnavailable',
            message: 'Current project revision is unavailable.',
            retryable: true,
          ),
        );
      }
      if (generation != _editGeneration) {
        return const EngineResult.failure(
          EngineFailure(
            code: 'm.editChangedDuringSave',
            message: 'The query changed while it was being saved.',
            retryable: true,
          ),
        );
      }
      final saved = await pipelines.saveMSourcePipeline(
        pipelineId,
        compiled.plan!,
        source,
        target?.plan.revision,
        projectRevision,
        context,
      );
      if (saved case EngineSuccess<StoredTransformPipeline>(:final value)) {
        if (value.mSource != source ||
            value.plan.revision != compiled.plan!.revision) {
          return const EngineResult.failure(
            EngineFailure(
              code: 'm.saveUnverified',
              message: 'Saved M query could not be verified.',
            ),
          );
        }
        _opened = value;
      }
      return saved;
    } on Object {
      return const EngineResult.failure(
        EngineFailure(
          code: 'm.saveUnavailable',
          message: 'M query could not be saved.',
        ),
      );
    }
  }
}

final class MEditorCompileResult {
  MEditorCompileResult._({this.plan, required this.diagnostics});

  factory MEditorCompileResult.success(TransformPlan plan) =>
      MEditorCompileResult._(plan: plan, diagnostics: const []);

  factory MEditorCompileResult.failure(
    List<MEditorCompileDiagnostic> diagnostics,
  ) => MEditorCompileResult._(
    diagnostics: List<MEditorCompileDiagnostic>.unmodifiable(diagnostics),
  );

  final TransformPlan? plan;
  final List<MEditorCompileDiagnostic> diagnostics;
  bool get isSuccess => plan != null && diagnostics.isEmpty;
}

final class MEditorCompileDiagnostic {
  const MEditorCompileDiagnostic({
    required this.code,
    required this.message,
    required this.line,
    required this.column,
  });

  final String code;
  final String message;
  final int line;
  final int column;
}
