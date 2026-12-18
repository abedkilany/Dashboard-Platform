import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Keeps host cursors private and binds caller cursors to current grants and
/// stable schema identity.
final class CatalogCursorRegistry {
  static const _lifetime = Duration(minutes: 2);
  static const _maximumEntries = 10000;
  final Random _random = Random.secure();
  final Map<String, CatalogCursorEntry> _entries = {};

  CatalogCursorEntry? resolve(
    String? cursor, {
    required SourceGenerationStamp generation,
    required String scope,
    required String grantRevision,
  }) {
    if (cursor == null || cursor.isEmpty || cursor.length > 2048) return null;
    _pruneExpired();
    final entry = _entries[cursor];
    if (entry == null ||
        !DateTime.now().toUtc().isBefore(entry.expiresAt) ||
        entry.generation != _generationKey(generation) ||
        entry.scope != scope ||
        entry.grantRevision != grantRevision) {
      return null;
    }
    return entry;
  }

  String issue({
    required String providerCursor,
    required SourceGenerationStamp generation,
    required String scope,
    required String grantRevision,
    String? fingerprint,
    int? schemaRevision,
  }) {
    if (providerCursor.isEmpty ||
        providerCursor.length > 2048 ||
        providerCursor.contains('\u0000') ||
        scope.isEmpty ||
        grantRevision.isEmpty ||
        ((fingerprint == null) != (schemaRevision == null)) ||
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
      generation: _generationKey(generation),
      scope: scope,
      grantRevision: grantRevision,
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

  String _generationKey(SourceGenerationStamp generation) =>
      jsonEncode(<Object?>[
        generation.projectId,
        generation.profileId,
        generation.incarnationId,
        generation.profileRevision,
        generation.sourceId,
      ]);
}

final class CatalogCursorEntry {
  const CatalogCursorEntry({
    required this.providerCursor,
    required this.generation,
    required this.scope,
    required this.grantRevision,
    required this.fingerprint,
    required this.schemaRevision,
    required this.expiresAt,
  });

  final String providerCursor;
  final String generation;
  final String scope;
  final String grantRevision;
  final String? fingerprint;
  final int? schemaRevision;
  final DateTime expiresAt;
}
