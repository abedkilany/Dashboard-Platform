import '../operation/operation_context.dart';
import 'authorized_result_contracts.dart';
import 'engine_contract.dart';
import 'engine_port_types.dart';
import 'read_authority_contracts.dart';

/// An opaque lookup key, never a bearer permission or persisted data.
final class RegisteredVisualRef {
  RegisteredVisualRef(this.value) {
    validateAuthorityReference(value);
  }

  final String value;
}

final class VisualSelectionRef {
  VisualSelectionRef(this.value) {
    validateAuthorityReference(value);
  }

  final String value;
}

/// A render element's locator is not authority. The registered selection
/// reference is resolved against trusted bound typed values, not UI labels.
final class VisualSelectionHandle {
  VisualSelectionHandle({required this.elementKey, required this.ref}) {
    if (elementKey.isEmpty ||
        elementKey.length > 512 ||
        elementKey.contains('\u0000')) {
      throw ArgumentError('Invalid visual element locator.');
    }
  }

  final String elementKey;
  final VisualSelectionRef ref;
}

/// Only trusted registry resolution can return an authoritative lease.
/// Consumers must not accept this shape from UI, fixture or storage.
final class RegisteredVisualLease {
  RegisteredVisualLease({
    required this.ref,
    required this.visualId,
    required this.visualRevision,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required List<QueryResultRef> results,
    required VisualData data,
    required List<VisualSelectionHandle> selections,
    required this.expiresAt,
  }) : results = List<QueryResultRef>.unmodifiable(results.take(257)),
       data = _VisualPayloadFreezer().freeze(data),
       selections = List<VisualSelectionHandle>.unmodifiable(
         selections.take(2001),
       ) {
    if (visualId.isEmpty ||
        visualRevision < 1 ||
        projectId.isEmpty ||
        principalId.isEmpty ||
        (roleId?.isEmpty ?? false) ||
        modelRevision < 0 ||
        this.results.isEmpty ||
        this.results.length > 256 ||
        this.results.map((item) => item.value).toSet().length !=
            this.results.length ||
        this.selections.length > 2000 ||
        this.selections.map((item) => item.elementKey).toSet().length !=
            this.selections.length ||
        this.selections.map((item) => item.ref.value).toSet().length !=
            this.selections.length) {
      throw ArgumentError('Invalid registered visual lease shape.');
    }
  }

  final RegisteredVisualRef ref;
  final VisualId visualId;
  final int visualRevision;
  final ProjectId projectId;
  final String principalId;
  final RoleId? roleId;
  final int modelRevision;
  final List<QueryResultRef> results;
  final VisualData data;
  final List<VisualSelectionHandle> selections;
  final DateTime expiresAt;
}

/// D08 registry at the trusted projection boundary. It must resolve D03
/// refs, bind the exact current spec, and retain immutable trusted output and
/// selection provenance. D09 independently reauthorizes selection application.
abstract interface class RegisteredVisualizationPort {
  Future<EngineResult<RegisteredVisualRef>> prepareRegistered(
    VisualSpec spec,
    Stream<QueryResultRef> results,
    OperationContext context,
  );

  Future<EngineResult<RegisteredVisualLease>> resolveCurrentVisual(
    RegisteredVisualRef ref,
    OperationContext context,
  );

  Future<EngineResult<FilterIntent>> resolveSelection(
    RegisteredVisualRef visual,
    VisualSelectionRef selection,
    OperationContext context,
  );

  Future<EngineResult<void>> releaseVisual(
    RegisteredVisualRef ref,
    OperationContext context,
  );
}

/// Bound the immutable in-process render snapshot. This is a shape/size gate,
/// not a renderer-specific payload grammar or evidence of authorization.
final class _VisualPayloadFreezer {
  int _nodes = 0;
  int _bytes = 0;

  VisualData freeze(VisualData source) {
    if (source.schemaVersion != 1) {
      throw ArgumentError('Unsupported visual payload version.');
    }
    final fields = _value(source.fields, 0) as Map<String, Object?>;
    final state = fields['state'];
    if (fields['kind'] is! String ||
        (state != 'ready' && state != 'partial' && state != 'empty')) {
      throw ArgumentError('Invalid live visual state.');
    }
    return VisualData(schemaVersion: source.schemaVersion, fields: fields);
  }

  void _add(int bytes) {
    _bytes += bytes;
    if (_bytes > 2 * 1024 * 1024) {
      throw ArgumentError('Visual payload byte limit exceeded.');
    }
  }

  Object? _value(Object? value, int depth) {
    if (++_nodes > 50000 || depth > 16) {
      throw ArgumentError('Visual payload tree limit exceeded.');
    }
    _add(8);
    if (value == null || value is bool || value is int) return value;
    if (value is double) {
      if (!value.isFinite) throw ArgumentError('Nonfinite visual number.');
      return value;
    }
    if (value is String) {
      _add(value.length * 3);
      return value;
    }
    if (value is TypedValue) {
      switch (value) {
        case NullValue():
        case BooleanValue():
        case IntegerValue():
          return value;
        case DecimalValue(:final value):
          _add(value.length * 3);
        case TextValue(:final value):
          _add(value.length * 3);
        case DateTimeValue():
          _add(32);
        case DateOnlyValue(:final value):
          _add(value.length * 3);
        case TimeOnlyValue(:final value):
          _add(value.length * 3);
        case BinaryValue():
          throw ArgumentError('Binary values cannot enter visual snapshots.');
      }
      return value;
    }
    if (value is List<Object?>) {
      if (value.length > 20000) throw ArgumentError('Visual list too large.');
      return List<Object?>.unmodifiable(
        value.map((item) => _value(item, depth + 1)),
      );
    }
    if (value is Map<Object?, Object?>) {
      if (value.length > 256) throw ArgumentError('Visual map too large.');
      final copy = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String ||
            key.isEmpty ||
            key.length > 512 ||
            key.contains('\u0000')) {
          throw ArgumentError('Invalid visual payload key.');
        }
        _add(key.length * 3 + 8);
        copy[key] = _value(entry.value, depth + 1);
      }
      return Map<String, Object?>.unmodifiable(copy);
    }
    throw ArgumentError('Unsupported visual payload value.');
  }
}
