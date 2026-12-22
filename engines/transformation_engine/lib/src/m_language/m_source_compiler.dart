import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'm_parser.dart';
import 'm_syntax.dart';
import 'm_transform_plan_compiler.dart';

/// Parses editable M text and lowers it against the caller's current schema.
///
/// This class is pure: it resolves no source, reads no data, and performs no
/// persistence. The schema and revision must come from the authorized caller.
final class MSourceCompiler {
  MSourceCompiler({
    required Map<String, ColumnId> columnIdsByName,
    Map<String, String> logicalTypesByName = const {},
    Map<String, Map<String, ColumnId>> sourceColumnIdsByName = const {},
    Map<String, Map<String, String>> sourceLogicalTypesByName = const {},
    Map<String, String> sourceIdsByName = const {},
    MParser? parser,
  }) : columnIdsByName = Map.unmodifiable(columnIdsByName),
       logicalTypesByName = Map.unmodifiable(logicalTypesByName),
       sourceColumnIdsByName = _freezeNested(sourceColumnIdsByName),
       sourceLogicalTypesByName = _freezeNested(sourceLogicalTypesByName),
       sourceIdsByName = Map.unmodifiable(sourceIdsByName),
       parser =
           parser ??
           MParser(
             sourceNames: sourceColumnIdsByName.isEmpty
                 ? const {'Source'}
                 : sourceColumnIdsByName.keys.toSet(),
           );

  final Map<String, ColumnId> columnIdsByName;
  final Map<String, String> logicalTypesByName;
  final Map<String, Map<String, ColumnId>> sourceColumnIdsByName;
  final Map<String, Map<String, String>> sourceLogicalTypesByName;
  final Map<String, String> sourceIdsByName;
  final MParser parser;

  static Map<String, Map<String, V>> _freezeNested<V>(
    Map<String, Map<String, V>> values,
  ) => Map.unmodifiable({
    for (final entry in values.entries)
      entry.key: Map<String, V>.unmodifiable(entry.value),
  });

  MSourceCompilationResult compile(String source, {required int revision}) {
    final parsed = parser.parse(source);
    if (!parsed.isSuccess) {
      return MSourceCompilationResult.failure(parsed.diagnostics);
    }
    final compiled = MTransformPlanCompiler(
      columnIdsByName: columnIdsByName,
      logicalTypesByName: logicalTypesByName,
      sourceColumnIdsByName: sourceColumnIdsByName,
      sourceLogicalTypesByName: sourceLogicalTypesByName,
      sourceIdsByName: sourceIdsByName,
    ).compile(parsed.query!, revision: revision);
    if (!compiled.isSuccess) {
      return MSourceCompilationResult.failure(compiled.diagnostics);
    }
    return MSourceCompilationResult.success(compiled.plan!);
  }
}

final class MSourceCompilationResult {
  MSourceCompilationResult._({this.plan, required this.diagnostics});

  factory MSourceCompilationResult.success(TransformPlan plan) =>
      MSourceCompilationResult._(plan: plan, diagnostics: const []);

  factory MSourceCompilationResult.failure(
    List<MParseDiagnostic> diagnostics,
  ) => MSourceCompilationResult._(
    diagnostics: List<MParseDiagnostic>.unmodifiable(diagnostics),
  );

  final TransformPlan? plan;
  final List<MParseDiagnostic> diagnostics;
  bool get isSuccess => plan != null && diagnostics.isEmpty;
}
