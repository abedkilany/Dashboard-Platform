part of 'project_visual_spec_store.dart';

mixin _ProjectVisualSpecStoreCodec {
  List<Map<String, Object?>> _items(Map<String, Object?> data) {
    final raw = data[ProjectVisualSpecStore.dataKey];
    if (raw == null) return <Map<String, Object?>>[];
    if (raw is! Map || raw['schemaVersion'] != 1 || raw['items'] is! List) {
      throw const _VisualSpecStoreException('visualSpec.storageInvalid');
    }
    final source = raw['items'] as List;
    if (source.length > 1000 ||
        source.any(
          (item) => item is! Map || item.keys.any((key) => key is! String),
        )) {
      throw const _VisualSpecStoreException('visualSpec.storageInvalid');
    }
    final items = source
        .map((item) => Map<String, Object?>.from(item as Map))
        .toList();
    final identities = <String>{};
    for (final item in items) {
      if (!_validStoredRecord(item) || !identities.add(item['id'] as String)) {
        throw const _VisualSpecStoreException('visualSpec.storageInvalid');
      }
    }
    if (utf8.encode(jsonEncode(raw)).length > 1024 * 1024) {
      throw const _VisualSpecStoreException('visualSpec.byteLimit');
    }
    return items;
  }

  bool _validStoredRecord(Map<String, Object?> item) {
    try {
      const keys = <String>{
        'id',
        'type',
        'revision',
        'deleted',
        'bindings',
        'format',
        'style',
        'interaction',
      };
      if (item.length != keys.length || !item.keys.toSet().containsAll(keys)) {
        return false;
      }
      _string(item['id']);
      _integer(item['revision']);
      return item['deleted'] is bool;
    } on FormatException {
      return false;
    }
  }

  void _validateStoreSize(Object? value) {
    if (utf8.encode(jsonEncode(value)).length > 1024 * 1024) {
      throw const _VisualSpecStoreException('visualSpec.byteLimit');
    }
  }

  Map<String, Object?> _encode(VisualSpec spec) {
    if (spec.id.isEmpty ||
        spec.type.isEmpty ||
        spec.type.length > 128 ||
        spec.revision < 1 ||
        spec.bindings.length > 256) {
      throw const _VisualSpecStoreException('visualSpec.invalid');
    }
    _string(spec.id);
    _string(spec.type);
    for (final binding in spec.bindings) {
      _string(binding.role);
      _string(binding.columnId);
    }
    final item = <String, Object?>{
      'id': spec.id,
      'type': spec.type,
      'revision': spec.revision,
      'deleted': false,
      'bindings': <Object?>[
        for (final binding in spec.bindings)
          <String, Object?>{'role': binding.role, 'columnId': binding.columnId},
      ],
      'format': _payload(spec.format),
      'style': _payload(spec.style),
      'interaction': _payload(spec.interaction),
    };
    if (utf8.encode(jsonEncode(item)).length > 65536) {
      throw const _VisualSpecStoreException('visualSpec.byteLimit');
    }
    return item;
  }

  VisualSpec _decode(Map<String, Object?> item) {
    try {
      if (item['deleted'] != false) throw const FormatException();
      final bindings = item['bindings'];
      if (bindings is! List || bindings.length > 256)
        throw const FormatException();
      final format = _readPayload(item['format']);
      final style = _readPayload(item['style']);
      final interaction = _readPayload(item['interaction']);
      return VisualSpec(
        id: _string(item['id']),
        type: _string(item['type']),
        revision: _integer(item['revision']),
        bindings: <VisualBinding>[
          for (final binding in bindings)
            if (binding is Map)
              VisualBinding(
                role: _string(binding['role']),
                columnId: _string(binding['columnId']),
              )
            else
              throw const FormatException(),
        ],
        format: FormatSpec(schemaVersion: format.$1, fields: format.$2),
        style: VisualStyle(schemaVersion: style.$1, fields: style.$2),
        interaction: VisualInteraction(
          schemaVersion: interaction.$1,
          fields: interaction.$2,
        ),
      );
    } on Object {
      throw const _VisualSpecStoreException('visualSpec.storageInvalid');
    }
  }

  Map<String, Object?> _payload(ContractPayload payload) => <String, Object?>{
    'schemaVersion': payload.schemaVersion,
    'fields': _jsonValue(payload.fields),
  };

  (int, Map<String, Object?>) _readPayload(Object? value) {
    if (value is! Map ||
        value['schemaVersion'] != 1 ||
        value['fields'] is! Map) {
      throw const FormatException();
    }
    final fields = value['fields'] as Map;
    if (fields.keys.any((key) => key is! String)) throw const FormatException();
    final copied = <String, Object?>{
      for (final entry in fields.entries)
        entry.key as String: _freezeJson(entry.value),
    };
    return (
      value['schemaVersion'] as int,
      Map<String, Object?>.unmodifiable(copied),
    );
  }

  Object? _freezeJson(Object? value) {
    if (value == null ||
        value is bool ||
        value is String ||
        value is int ||
        value is double && value.isFinite)
      return value;
    if (value is List)
      return List<Object?>.unmodifiable(value.map(_freezeJson));
    if (value is Map && value.keys.every((key) => key is String)) {
      return Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          entry.key as String: _freezeJson(entry.value),
      });
    }
    throw const FormatException();
  }

  Object? _jsonValue(Object? value, [int depth = 0]) {
    if (depth > 12)
      throw const _VisualSpecStoreException('visualSpec.depthLimit');
    if (value == null || value is bool || value is String || value is int)
      return value;
    if (value is double && value.isFinite) return value;
    if (value is List && value.length <= 4096)
      return <Object?>[for (final item in value) _jsonValue(item, depth + 1)];
    if (value is Map &&
        value.length <= 4096 &&
        value.keys.every((key) => key is String)) {
      return <String, Object?>{
        for (final entry in value.entries)
          entry.key as String: _jsonValue(entry.value, depth + 1),
      };
    }
    throw const _VisualSpecStoreException('visualSpec.nonJsonValue');
  }

  String _string(Object? value) =>
      value is String &&
          value.isNotEmpty &&
          value.length <= 4096 &&
          !value.contains('\u0000')
      ? value
      : throw const FormatException();
  int _integer(Object? value) =>
      value is int && value > 0 ? value : throw const FormatException();
}

final class _VisualSpecStoreException implements Exception {
  const _VisualSpecStoreException(this.code);
  final String code;
}
