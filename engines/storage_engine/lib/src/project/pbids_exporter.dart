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
  /// The D01-supported provider mapping documented by Microsoft for SQL
  /// Server. Other providers remain unregistered until their PBIDS encodings
  /// have been reviewed and implemented by their owning stage.
  factory PbidsExporter.forSqlServer() =>
      PbidsExporter(const [SqlServerPbidsProtocolAdapter()]);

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
        address.keys.any(
          (key) => !const {'server', 'database'}.contains(key),
        ) ||
        address['server'] != profile.server.trim() ||
        (profile.database == null
            ? address.containsKey('database')
            : address['database'] != profile.database!.trim()) ||
        address.values.any((value) => value is! String) ||
        address.values.any(
          (value) => _containsConnectionSecret(value as String),
        ) ||
        _containsSecretKey(address)) {
      throw const UnsupportedPbidsProfileException(
        'PBIDS address is invalid, unapproved, or contains a secret.',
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

  bool _containsConnectionSecret(String value) {
    // PBIDS address values are host/database identifiers, never connection
    // strings. Reject common credential-bearing connection-string attributes
    // and URL user-info even when they are smuggled into an allowlisted field.
    final lower = value.toLowerCase();
    return RegExp(
          r'(?:^|[;?&\s])(?:password|pwd|user|user\s*id|uid|token|access[_-]?token|refresh[_-]?token|client[_-]?secret|authentication)\s*=',
        ).hasMatch(lower) ||
        value.contains(';') ||
        RegExp(r'^[a-z][a-z0-9+.-]*://[^/@:]+:[^/@]+@').hasMatch(value);
  }
}

/// Microsoft PBIDS 0.1 mapping for a single SQL Server source.
///
/// The PBIDS protocol is `tds`; its address allows only `server` and optional
/// `database`. This adapter intentionally does not accept a connection string,
/// credentials, tokens, or arbitrary provider-specific address properties.
final class SqlServerPbidsProtocolAdapter implements PbidsProtocolAdapter {
  const SqlServerPbidsProtocolAdapter();

  static const provider = 'sql-server';

  @override
  String get providerId => provider;

  @override
  String get pbidsProtocol => 'tds';

  @override
  Map<String, Object?> address(PbidsProfile profile) => {
    'server': profile.server.trim(),
    if (profile.database != null) 'database': profile.database!.trim(),
  };
}

final class UnsupportedPbidsProfileException implements Exception {
  const UnsupportedPbidsProfileException(this.message);
  final String message;
  @override
  String toString() => 'UnsupportedPbidsProfileException: $message';
}
