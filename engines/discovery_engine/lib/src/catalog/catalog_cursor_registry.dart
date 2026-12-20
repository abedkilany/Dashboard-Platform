import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// A caller and operation binding for one opaque catalog continuation.
///
/// The identity is encoded as an ordered JSON array. This preserves null role
/// identity and avoids delimiter collisions in caller supplied identifiers.
final class CatalogCursorBinding {
  CatalogCursorBinding({
    required this.session,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.generation,
    required List<SecurityResource> resources,
    required this.operation,
    required this.purpose,
    required this.pageLimit,
    required List<String> grantRevisions,
  }) : resources = List<SecurityResource>.unmodifiable(resources),
       grantRevisions = List<String>.unmodifiable(grantRevisions) {
    if (session.value.isEmpty ||
        projectId.isEmpty ||
        principalId.isEmpty ||
        (roleId?.isEmpty ?? false) ||
        projectId != generation.projectId ||
        generation.profileId.isEmpty ||
        generation.incarnationId.isEmpty ||
        generation.profileRevision < 1 ||
        (generation.sourceId?.isEmpty ?? true) ||
        this.resources.isEmpty ||
        this.resources.any(
          (resource) => resource.kind.isEmpty || resource.id.isEmpty,
        ) ||
        operation.isEmpty ||
        purpose.isEmpty ||
        pageLimit < 1 ||
        this.resources.length != this.grantRevisions.length ||
        this.grantRevisions.any((revision) => revision.isEmpty)) {
      throw ArgumentError('Invalid catalog cursor identity.');
    }
  }

  final SessionRef session;
  final ProjectId projectId;
  final String principalId;
  final RoleId? roleId;
  final SourceGenerationStamp generation;
  final List<SecurityResource> resources;
  final String operation;
  final String purpose;
  final int pageLimit;
  final List<String> grantRevisions;

  String get key => jsonEncode(<Object?>[
    'catalog-cursor-v2',
    session.value,
    projectId,
    principalId,
    roleId,
    <Object?>[
      generation.projectId,
      generation.profileId,
      generation.incarnationId,
      generation.profileRevision,
      generation.sourceId,
    ],
    resources
        .map((resource) => <String>[resource.kind, resource.id])
        .toList(growable: false),
    operation,
    purpose,
    pageLimit,
    grantRevisions,
  ]);
}

/// Keeps host cursors private and binds caller cursors to current grants and
/// stable schema identity.
final class CatalogCursorRegistry {
  static const _lifetime = Duration(minutes: 2);
  static const _maximumEntries = 10000;
  final Random _random = Random.secure();
  final Map<String, CatalogCursorEntry> _entries = {};

  CatalogCursorEntry? resolve(
    String? cursor, {
    required CatalogCursorBinding binding,
  }) {
    if (cursor == null || cursor.isEmpty || cursor.length > 2048) return null;
    _pruneExpired();
    final entry = _entries[cursor];
    if (entry == null ||
        !DateTime.now().toUtc().isBefore(entry.expiresAt) ||
        entry.bindingKey != binding.key) {
      return null;
    }
    return entry;
  }

  String issue({
    required String providerCursor,
    required CatalogCursorBinding binding,
    String? fingerprint,
    int? schemaRevision,
  }) {
    if (providerCursor.isEmpty ||
        providerCursor.length > 2048 ||
        providerCursor.contains('\u0000') ||
        ((fingerprint == null) != (schemaRevision == null)) ||
        (fingerprint != null && fingerprint.isEmpty) ||
        (schemaRevision != null && schemaRevision < 1)) {
      throw ArgumentError('Invalid catalog cursor binding.');
    }
    _pruneExpired();
    if (_entries.length >= _maximumEntries) {
      throw StateError('Catalog cursor capacity exceeded.');
    }
    String token;
    do {
      final bytes = List<int>.generate(
        32,
        (_) => _random.nextInt(256),
        growable: false,
      );
      token = base64Url.encode(bytes).replaceAll('=', '');
    } while (_entries.containsKey(token));
    _entries[token] = CatalogCursorEntry(
      providerCursor: providerCursor,
      bindingKey: binding.key,
      fingerprint: fingerprint,
      schemaRevision: schemaRevision,
      expiresAt: DateTime.now().toUtc().add(_lifetime),
    );
    return token;
  }

  void _pruneExpired() {
    final now = DateTime.now().toUtc();
    _entries.removeWhere((_, entry) => !now.isBefore(entry.expiresAt));
  }
}

final class CatalogCursorEntry {
  const CatalogCursorEntry({
    required this.providerCursor,
    required this.bindingKey,
    required this.fingerprint,
    required this.schemaRevision,
    required this.expiresAt,
  });

  final String providerCursor;
  final String bindingKey;
  final String? fingerprint;
  final int? schemaRevision;
  final DateTime expiresAt;
}
