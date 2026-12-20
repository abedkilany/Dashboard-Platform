part of 'engine_port_types.dart';

/// Structured arguments are separate from scalar query/result values.
/// V2 persists bounded trees, never QueryBatch, credentials, or executable code.
sealed class TransformArgument {
  const TransformArgument();
}

final class ScalarTransformArgument extends TransformArgument {
  const ScalarTransformArgument(this.value);
  final TypedValue value;
}

final class ListTransformArgument extends TransformArgument {
  ListTransformArgument(Iterable<TransformArgument> values)
    : values = List<TransformArgument>.unmodifiable(_boundedArguments(values));

  final List<TransformArgument> values;
}

final class RecordTransformArgument extends TransformArgument {
  RecordTransformArgument(Map<String, TransformArgument> fields)
    : fields = Map<String, TransformArgument>.unmodifiable(
        _boundedFields(fields),
      );

  final Map<String, TransformArgument> fields;
}

enum TransformInputKind { source, step }

/// Identity of a persisted immutable transformation plan. The pipeline store
/// supplies this pair and D03 re-resolves it against current project metadata
/// before registering any derived result.
final class TransformPlanIdentity {
  TransformPlanIdentity({
    required this.pipelineId,
    required this.revision,
    required this.schemaVersion,
  }) {
    if (pipelineId.isEmpty ||
        pipelineId.length > 256 ||
        pipelineId.contains('\u0000') ||
        revision < 0 ||
        schemaVersion != 2) {
      throw ArgumentError('Invalid immutable transformation-plan identity.');
    }
  }

  final String pipelineId;
  final int revision;
  final int schemaVersion;
}

/// A source ID here is a declared input binding, not an endpoint or a rowset.
final class TransformInputRef {
  const TransformInputRef({required this.kind, required this.id});
  final TransformInputKind kind;
  final String id;
}

const int maxTransformSteps = 256;
const int maxTransformInputs = 64;
const int maxTransformArgumentFields = 128;
const int maxTransformArgumentDepth = 8;
const int maxTransformArgumentNodes = 4096;
const int maxTransformArgumentBytes = 256 * 1024;

Iterable<TransformArgument> _boundedArguments(
  Iterable<TransformArgument> values,
) {
  final result = values.take(maxTransformArgumentFields + 1).toList();
  if (result.length > maxTransformArgumentFields) {
    throw ArgumentError('Too many transform arguments.');
  }
  return result;
}

Map<String, TransformArgument> _boundedFields(
  Map<String, TransformArgument> fields,
) {
  if (fields.length > maxTransformArgumentFields ||
      fields.keys.any((key) => !_validTransformIdentifier(key))) {
    throw ArgumentError('Invalid transform argument fields.');
  }
  return fields;
}

bool _validTransformIdentifier(String id) =>
    id.isNotEmpty && id.length <= 256 && !id.contains('\u0000');

final class _TransformArgumentBudget {
  int _nodes = 0;
  int _bytes = 0;

  void addText(String text) {
    // Conservative upper bound on UTF-8 bytes, before allocating encoding.
    _bytes += text.length * 3 + 8;
    if (_bytes > maxTransformArgumentBytes) {
      throw ArgumentError('Transform argument byte budget exceeded.');
    }
  }

  void add(TransformArgument argument, int depth) {
    if (++_nodes > maxTransformArgumentNodes ||
        depth > maxTransformArgumentDepth) {
      throw ArgumentError('Transform argument tree budget exceeded.');
    }
    addText('');
    switch (argument) {
      case ScalarTransformArgument(:final value):
        switch (value) {
          case NullValue():
          case BooleanValue():
            break;
          case IntegerValue(:final value):
            addText(value.toString());
          case DecimalValue(:final value):
            if (value.length > 512 ||
                !RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(value)) {
              throw ArgumentError('Invalid canonical decimal argument.');
            }
            addText(value);
          case TextValue(:final value):
            addText(value);
          case DateTimeValue(:final value):
            addText(value.toUtc().toIso8601String());
          case DateOnlyValue(:final value):
            addText(value);
          case TimeOnlyValue(:final value):
            addText(value);
          case BinaryValue():
            throw ArgumentError(
              'Binary transform arguments are not supported.',
            );
        }
      case ListTransformArgument(:final values):
        for (final value in values) {
          add(value, depth + 1);
        }
      case RecordTransformArgument(:final fields):
        addFields(fields, depth + 1);
    }
  }

  void addFields(Map<String, TransformArgument> fields, int depth) {
    for (final entry in fields.entries) {
      addText(entry.key);
      add(entry.value, depth);
    }
  }
}

List<TransformInputRef> _boundedInputRefs(
  Iterable<TransformInputRef> inputRefs,
) {
  final result = inputRefs.take(maxTransformInputs + 1).toList();
  if (result.length > maxTransformInputs ||
      result.any((ref) => !_validTransformIdentifier(ref.id))) {
    throw ArgumentError('Invalid transform input references.');
  }
  return List<TransformInputRef>.unmodifiable(result);
}

List<TransformStep> _boundedSteps(List<TransformStep> steps) {
  if (steps.length > maxTransformSteps) {
    throw ArgumentError('Too many transform steps.');
  }
  return List<TransformStep>.unmodifiable(steps);
}

List<String> _boundedSourceInputs(List<String> inputs) {
  if (inputs.length > maxTransformInputs ||
      inputs.toSet().length != inputs.length ||
      inputs.any((id) => !_validTransformIdentifier(id))) {
    throw ArgumentError('Invalid declared transform source inputs.');
  }
  return List<String>.unmodifiable(inputs);
}

void _validateStructuredPlan(TransformPlan plan) {
  final knownSteps = <String>{};
  final sourceInputs = plan.declaredInputs.toSet();
  final budget = _TransformArgumentBudget();
  for (final input in plan.declaredInputs) {
    budget.addText(input);
  }
  for (final step in plan.steps) {
    if (!step.isStructured ||
        !_validTransformIdentifier(step.id) ||
        !_validTransformIdentifier(step.operator) ||
        knownSteps.contains(step.id)) {
      throw ArgumentError('Invalid structured transform step.');
    }
    budget.addText(step.id);
    budget.addText(step.operator);
    for (final ref in step.inputRefs) {
      final known = switch (ref.kind) {
        TransformInputKind.source => sourceInputs.contains(ref.id),
        TransformInputKind.step => knownSteps.contains(ref.id),
      };
      if (!known) {
        throw ArgumentError('Unknown or forward transform input reference.');
      }
      budget.addText(ref.id);
    }
    budget.addFields(step.structuredArgs, 1);
    knownSteps.add(step.id);
  }
}
