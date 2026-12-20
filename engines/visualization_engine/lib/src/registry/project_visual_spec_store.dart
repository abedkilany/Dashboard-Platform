import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

part 'project_visual_spec_store_codec.dart';

typedef AuthorizeVisualSpecAccess = Future<bool> Function({
  required String operation,
  required String visualId,
  required OperationContext context,
});

/// Durable project document adapter for current visual specifications.
/// Identity is (projectId, visualId); updates increment a per-visual revision
/// and also compare-and-swap the enclosing project document revision.
final class ProjectVisualSpecStore with _ProjectVisualSpecStoreCodec {
  const ProjectVisualSpecStore({
    required this.storage,
    required this.authorize,
  });

  static const dataKey = 'visualSpecs.v1';
  final StoragePort storage;
  final AuthorizeVisualSpecAccess authorize;

  Future<VisualSpec?> resolve(
    VisualId visualId,
    OperationContext context,
  ) async {
    if (!_validScope(visualId, context) ||
        !await _allowed('read', visualId, context))
      return null;
    final document = await storage.readProject(context.projectId!, context);
    context.checkActive();
    if (document == null ||
        document.id != context.projectId ||
        !await _allowed('read', visualId, context))
      return null;
    final item = _items(document.data)
        .where((item) => item['id'] == visualId)
        .toList();
    if (item.length != 1) return null;
    if (item.single['deleted'] == true) return null;
    return _decode(item.single);
  }

  Future<VisualSpec> save({
    required VisualSpec spec,
    required int? expectedRevision,
    required OperationContext context,
  }) async {
    final visualId = spec.id;
    if (!_validScope(visualId, context) ||
        !await _allowed('write', visualId, context)) {
      throw const _VisualSpecStoreException('visualSpec.writeDenied');
    }
    final document = await storage.readProject(context.projectId!, context);
    if (document == null ||
        document.id != context.projectId ||
        document.schemaVersion != 1) {
      throw const _VisualSpecStoreException('visualSpec.projectUnavailable');
    }
    final items = _items(document.data).map(Map<String, Object?>.from).toList();
    final matches = <int>[
      for (var i = 0; i < items.length; i++)
        if (items[i]['id'] == visualId) i,
    ];
    if (matches.length > 1)
      throw const _VisualSpecStoreException('visualSpec.ambiguous');
    final currentRevision = matches.isEmpty
        ? null
        : _integer(items[matches.single]['revision']);
    if (currentRevision != expectedRevision ||
        (expectedRevision == null && spec.revision != 1) ||
        (expectedRevision != null && spec.revision != expectedRevision + 1)) {
      throw const _VisualSpecStoreException('visualSpec.revisionConflict');
    }
    final item = _encode(spec);
    if (matches.isEmpty) {
      items.add(item);
    } else {
      items[matches.single] = item;
    }
    final data = Map<String, Object?>.from(document.data)
      ..[dataKey] = <String, Object?>{'schemaVersion': 1, 'items': items};
    _validateStoreSize(data[dataKey]);
    context.checkActive();
    if (!await _allowed('write', visualId, context)) {
      throw const _VisualSpecStoreException(
        'visualSpec.writeAuthorizationChanged',
      );
    }
    await storage.saveProject(
      ProjectWrite(
        id: document.id,
        name: document.name,
        schemaVersion: document.schemaVersion,
        expectedRevision: document.revision,
        data: data,
        modelRevision: document.modelRevision,
        refs: document.refs,
      ),
      context,
    );
    context.checkActive();
    if (!await _allowed('write', visualId, context)) {
      throw const _VisualSpecStoreException(
        'visualSpec.writeAuthorizationChanged',
      );
    }
    return spec;
  }

  Future<void> delete({
    required VisualId visualId,
    required int expectedRevision,
    required OperationContext context,
  }) async {
    if (!_validScope(visualId, context) ||
        !await _allowed('delete', visualId, context)) {
      throw const _VisualSpecStoreException('visualSpec.deleteDenied');
    }
    final document = await storage.readProject(context.projectId!, context);
    if (document == null || document.id != context.projectId) {
      throw const _VisualSpecStoreException('visualSpec.projectUnavailable');
    }
    final items = _items(document.data).map(Map<String, Object?>.from).toList();
    final matches = <int>[
      for (var i = 0; i < items.length; i++)
        if (items[i]['id'] == visualId) i,
    ];
    if (matches.length != 1 ||
        items[matches.single]['deleted'] == true ||
        _integer(items[matches.single]['revision']) != expectedRevision) {
      throw const _VisualSpecStoreException('visualSpec.revisionConflict');
    }
    items[matches.single] = <String, Object?>{
      ...items[matches.single],
      'revision': expectedRevision + 1,
      'deleted': true,
    };
    final data = Map<String, Object?>.from(document.data)
      ..[dataKey] = <String, Object?>{'schemaVersion': 1, 'items': items};
    _validateStoreSize(data[dataKey]);
    context.checkActive();
    if (!await _allowed('delete', visualId, context)) {
      throw const _VisualSpecStoreException(
        'visualSpec.deleteAuthorizationChanged',
      );
    }
    await storage.saveProject(
      ProjectWrite(
        id: document.id,
        name: document.name,
        schemaVersion: document.schemaVersion,
        expectedRevision: document.revision,
        data: data,
        modelRevision: document.modelRevision,
        refs: document.refs,
      ),
      context,
    );
    context.checkActive();
    if (!await _allowed('delete', visualId, context)) {
      throw const _VisualSpecStoreException(
        'visualSpec.deleteAuthorizationChanged',
      );
    }
  }

  bool _validScope(String id, OperationContext context) =>
      id.isNotEmpty &&
      id.length <= 4096 &&
      !id.contains('\u0000') &&
      (context.projectId?.isNotEmpty ?? false) &&
      (context.principalId?.isNotEmpty ?? false) &&
      (context.roleId?.isNotEmpty ?? false);

  Future<bool> _allowed(
    String operation,
    String id,
    OperationContext context,
  ) async {
    context.checkActive();
    try {
      return await authorize(
        operation: operation,
        visualId: id,
        context: context,
      );
    } on Object {
      return false;
    }
  }
}
