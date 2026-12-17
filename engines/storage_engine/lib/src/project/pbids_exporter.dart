import 'dart:convert';

/// The documented PBIDS v0.1 subset handled by this exporter. It deliberately
/// contains no credential field; credentials stay in the platform vault.
final class PbidsProfile {
  const PbidsProfile({
    required this.providerId,
    required this.server,
    required this.database,
    required this.mode,
  });

  final String providerId;
  final String server;
  final String? database;
  final PbidsMode mode;
}

enum PbidsMode { import, directQuery }

/// A provider-owned mapping to PBIDS protocol/address details. Provider
/// packages register only encodings that have been approved and documented.
abstract interface class PbidsProtocolAdapter {
  String get providerId;
  String get pbidsProtocol;
  Map<String, Object?> address(PbidsProfile profile);
}

final class PbidsExporter {
  factory PbidsExporter(Iterable<PbidsProtocolAdapter> adapters) {
    final entries = adapters.toList(growable: false);
    final byProvider = <String, PbidsProtocolAdapter>{
      for (final adapter in entries) adapter.providerId: adapter,
    };
    if (byProvider.length != entries.length) {
      throw ArgumentError('PBIDS provider IDs must be unique.');
    }
    return PbidsExporter._(
      Map<String, PbidsProtocolAdapter>.unmodifiable(byProvider),
    );
  }

  const PbidsExporter._(this._adapters);

  final Map<String, PbidsProtocolAdapter> _adapters;

  /// Returns a PBIDS 0.1 JSON document for one supported profile.
  ///
  /// The registry is intentionally injected and empty by default at the
  /// storage boundary: unsupported or unreviewed protocols fail closed.
  String exportSingleSource(Iterable<PbidsProfile> profiles) {
    final selected = profiles.toList(growable: false);
    if (selected.length != 1) {
      throw const UnsupportedPbidsProfileException(
        'PBIDS export supports exactly one source profile.',
      );
    }
    final profile = selected.single;
    final adapter = _adapters[profile.providerId];
    if (adapter == null) {
      throw UnsupportedPbidsProfileException(
        'PBIDS protocol is not registered for ${profile.providerId}.',
      );
    }
    if (profile.server.trim().isEmpty ||
        (profile.database != null && profile.database!.trim().isEmpty)) {
      throw const UnsupportedPbidsProfileException(
        'PBIDS server and optional database must be non-empty.',
      );
    }
    final address = Map<String, Object?>.unmodifiable(adapter.address(profile));
    if (adapter.pbidsProtocol.trim().isEmpty ||
        address.isEmpty ||
        _containsSecretKey(address)) {
      throw const UnsupportedPbidsProfileException(
        'PBIDS address is empty or contains a secret-bearing field.',
      );
    }
    return jsonEncode(<String, Object?>{
      'version': '0.1',
      'connections': <Object?>[
        <String, Object?>{
          'details': <String, Object?>{
            'protocol': adapter.pbidsProtocol,
            'address': address,
          },
          'options': <String, Object?>{},
          'mode': switch (profile.mode) {
            PbidsMode.import => 'Import',
            PbidsMode.directQuery => 'DirectQuery',
          },
        },
      ],
    });
  }

  bool _containsSecretKey(Object? value) {
    if (value is Map) {
      for (final entry in value.entries) {
        if (entry.key is String &&
            const {
              'password',
              'secret',
              'clientsecret',
              'accesstoken',
              'refreshtoken',
            }.contains((entry.key as String).toLowerCase())) {
          return true;
        }
        if (_containsSecretKey(entry.value)) return true;
      }
    } else if (value is Iterable) {
      return value.any(_containsSecretKey);
    }
    return false;
  }
}

final class UnsupportedPbidsProfileException implements Exception {
  const UnsupportedPbidsProfileException(this.message);
  final String message;
  @override
  String toString() => 'UnsupportedPbidsProfileException: $message';
}
