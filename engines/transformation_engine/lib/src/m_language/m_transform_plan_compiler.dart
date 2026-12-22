import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../advanced/advanced_value_semantics.dart';
import '../operator_protocol.dart';
import 'm_syntax.dart';

part 'm_transform_plan_compiler_lowering.dart';
part 'm_transform_plan_compiler_join.dart';
part 'm_transform_plan_compiler_values.dart';
part 'm_transform_plan_compiler_columns.dart';

/// Compiles the fully reviewed M subset to persisted TransformPlan V2. Column
/// names must resolve to stable IDs from the current validated schema.
final class MTransformPlanCompiler
    with _MTransformPlanValues, _MTransformPlanJoinLowering {
  MTransformPlanCompiler({
    required Map<String, ColumnId> columnIdsByName,
    Map<String, String> logicalTypesByName = const {},
    Map<String, Map<String, ColumnId>> sourceColumnIdsByName = const {},
    Map<String, Map<String, String>> sourceLogicalTypesByName = const {},
    Map<String, String> sourceIdsByName = const {},
  }) : columnIdsByName = Map.unmodifiable(columnIdsByName),
       logicalTypesByName = Map.unmodifiable(logicalTypesByName),
       sourceColumnIdsByName = _freezeColumnSchemas(
         sourceColumnIdsByName.isEmpty
             ? {'Source': columnIdsByName}
             : sourceColumnIdsByName,
       ),
       sourceLogicalTypesByName = _freezeTypeSchemas(
         sourceLogicalTypesByName.isEmpty
             ? {'Source': logicalTypesByName}
             : sourceLogicalTypesByName,
       ),
       sourceIdsByName = Map.unmodifiable(sourceIdsByName);

  final Map<String, ColumnId> columnIdsByName;
  final Map<String, String> logicalTypesByName;
  final Map<String, Map<String, ColumnId>> sourceColumnIdsByName;
  final Map<String, Map<String, String>> sourceLogicalTypesByName;

  /// M-visible source names mapped to stable registered source identities.
  final Map<String, String> sourceIdsByName;

  static Map<String, Map<String, ColumnId>> _freezeColumnSchemas(
    Map<String, Map<String, ColumnId>> values,
  ) => Map.unmodifiable({
    for (final entry in values.entries)
      entry.key: Map<String, ColumnId>.unmodifiable(entry.value),
  });

  static Map<String, Map<String, String>> _freezeTypeSchemas(
    Map<String, Map<String, String>> values,
  ) => Map.unmodifiable({
    for (final entry in values.entries)
      entry.key: Map<String, String>.unmodifiable(entry.value),
  });

  MPlanCompilationResult compile(MQuery query, {required int revision}) {
    try {
      final stableSourceIds = <String, String>{
        for (final name in sourceColumnIdsByName.keys)
          name: sourceIdsByName[name] ?? name,
      };
      if (sourceColumnIdsByName.isEmpty ||
          sourceColumnIdsByName.keys.any((name) => name.isEmpty)) {
        return _failure('m.compileSourceInputsInvalid', _emptySpan);
      }
      if (!sourceColumnIdsByName.keys.toSet().containsAll(
            sourceIdsByName.keys,
          ) ||
          stableSourceIds.values.toSet().length != stableSourceIds.length ||
          stableSourceIds.values.any(
            (id) => id.isEmpty || id.length > 256 || id.contains('\u0000'),
          )) {
        return _failure('m.compileSourceInputsInvalid', _emptySpan);
      }
      final refs = <String, TransformInputRef>{
        for (final name in sourceColumnIdsByName.keys)
          name: TransformInputRef(
            kind: TransformInputKind.source,
            id: stableSourceIds[name]!,
          ),
      };
      final steps = <TransformStep>[];
      final schemas = <String, _MCompileColumns>{
        for (final entry in sourceColumnIdsByName.entries)
          entry.key: _MCompileColumns([
            for (final column in entry.value.entries)
              (
                id: column.value,
                name: column.key,
                type: sourceLogicalTypesByName[entry.key]?[column.key],
              ),
          ]),
      };
      final reservedBindingNames = query.bindings
          .map((binding) => binding.name)
          .toSet();
      MLetBinding? pendingJoin;
      for (final binding in query.bindings) {
        try {
          if (pendingJoin != null) {
            if (binding.value is! MTableCall ||
                (binding.value as MTableCall).function != 'ExpandTableColumn') {
              return _failure(
                'm.compileNestedJoinMustBeExpandedImmediately',
                pendingJoin.span,
              );
            }
            final expansion = _compileNestedJoinExpansion(
              pendingJoin,
              binding,
              refs,
              reservedBindingNames,
            );
            if (expansion is MPlanCompilationResult) return expansion;
            final (expansionSteps, columns) =
                expansion as (List<TransformStep>, _MCompileColumns);
            for (final step in expansionSteps) {
              final descriptor = TransformOperatorCatalog.forId(step.operator);
              if (descriptor == null || descriptor.validate(step) != null) {
                return _failure('m.compileOperatorArguments', binding.span);
              }
              steps.add(step);
              reservedBindingNames.add(step.id);
            }
            refs[binding.name] = TransformInputRef(
              kind: TransformInputKind.step,
              id: expansionSteps.last.id,
            );
            schemas[binding.name] = columns;
            pendingJoin = null;
            continue;
          }
          switch (binding.value) {
            case MIdentifier(:final name):
              final reference = refs[name];
              if (reference == null) {
                return _failure('m.compileUnknownInput', binding.span);
              }
              refs[binding.name] = reference;
              final columns = schemas[name];
              if (columns != null) schemas[binding.name] = columns;
            case MTableCall(function: 'NestedJoin'):
              pendingJoin = binding;
              continue;
            case MTableCall(function: 'ExpandTableColumn'):
              return _failure('m.compileExpandWithoutNestedJoin', binding.span);
            case MTableCall():
              final call = binding.value as MTableCall;
              if (call.function == 'Profile' &&
                  (binding.name != query.bindings.last.name ||
                      query.result is! MIdentifier ||
                      (query.result as MIdentifier).name != binding.name)) {
                return _failure('m.compileProfileMustBeFinal', call.span);
              }
              final sourceExpression = call.args.firstOrNull;
              final sourceName = switch (sourceExpression) {
                MIdentifier(:final name) => name,
                MList(values: [MIdentifier(:final name), ...])
                    when call.function == 'Combine' =>
                  name,
                _ => null,
              };
              final current = schemas[sourceName];
              final compiled = _MCompileCall(current)
                  ._compileCall(binding.name, call, refs, reservedBindingNames);
              if (compiled is MPlanCompilationResult) return compiled;
              final resolvedSteps = compiled is TransformStep
                  ? [compiled]
                  : compiled as List<TransformStep>;
              for (final step in resolvedSteps) {
                final descriptor = TransformOperatorCatalog.forId(
                  step.operator,
                );
                if (descriptor == null || descriptor.validate(step) != null) {
                  return _failure(
                    'm.compileOperatorArguments',
                    _bindingErrorSpan(binding),
                  );
                }
                steps.add(step);
                reservedBindingNames.add(step.id);
              }
              if (current == null) {
                return _failure('m.compileBindingSchemaUnknown', call.span);
              }
              schemas[binding.name] = resolvedSteps.fold(
                current,
                (columns, step) => columns.after(step),
              );
              refs[binding.name] = TransformInputRef(
                kind: TransformInputKind.step,
                id: binding.name,
              );
            default:
              return _failure('m.compileUnsupportedExpression', binding.span);
          }
        } on TransformProtocolException catch (error) {
          return _failure(error.code, _bindingErrorSpan(binding));
        } on AdvancedValueProblem catch (error) {
          return _failure(error.code, _bindingErrorSpan(binding));
        } on ArgumentError {
          return _failure(
            'm.compileInvalidArguments',
            _bindingErrorSpan(binding),
          );
        }
      }
      if (pendingJoin != null) {
        return _failure(
          'm.compileNestedJoinMustBeExpandedImmediately',
          pendingJoin.span,
        );
      }
      final result = query.result;
      if (result is! MIdentifier || !refs.containsKey(result.name)) {
        return _failure('m.compileResultMustBeTable', result.span);
      }
      final neededSteps = <String>{};
      final usedInputs = <String>{};
      final pending = <TransformInputRef>[refs[result.name]!];
      final stepsById = {for (final step in steps) step.id: step};
      while (pending.isNotEmpty) {
        final reference = pending.removeLast();
        if (reference.kind == TransformInputKind.source) {
          usedInputs.add(reference.id);
        } else if (neededSteps.add(reference.id)) {
          pending.addAll(stepsById[reference.id]!.inputRefs);
        }
      }
      return MPlanCompilationResult.success(
        TransformPlan(
          schemaVersion: 2,
          revision: revision,
          declaredInputs: sourceColumnIdsByName.keys
              .map((name) => stableSourceIds[name]!)
              .where(usedInputs.contains)
              .toList(),
          steps: steps.where((step) => neededSteps.contains(step.id)).toList(),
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
