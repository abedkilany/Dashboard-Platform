import 'dart:convert';

import 'package:dashboard_storage_engine/src/project/pbids_exporter.dart';
import 'package:test/test.dart';

void main() {
  test(
    'exports a single registered profile in PBIDS 0.1 without credentials',
    () {
      final exporter = PbidsExporter([_SqlProfileAdapter()]);
      final source = PbidsProfile(
        providerId: 'sql-server',
        server: 'analytics.example',
        database: 'sales',
        mode: PbidsMode.directQuery,
      );

      final document = jsonDecode(
        exporter.exportSingleSource([source]),
      ) as Map<String, Object?>;
      expect(document['version'], '0.1');
      final connections = document['connections']! as List<Object?>;
      final connection = connections.single! as Map<String, Object?>;
      expect(connection['mode'], 'DirectQuery');
      expect(connection.containsKey('password'), isFalse);
      expect(jsonEncode(document).contains('secret'), isFalse);
    },
  );

  test('rejects unsupported provider and multi-source projects', () {
    final exporter = PbidsExporter([_SqlProfileAdapter()]);
    const sql = PbidsProfile(
      providerId: 'sql-server',
      server: 'host',
      database: null,
      mode: PbidsMode.import,
    );
    const unsupported = PbidsProfile(
      providerId: 'unreviewed-provider',
      server: 'host',
      database: null,
      mode: PbidsMode.import,
    );

    expect(
      () => exporter.exportSingleSource([unsupported]),
      throwsA(isA<UnsupportedPbidsProfileException>()),
    );
    expect(
      () => exporter.exportSingleSource([sql, sql]),
      throwsA(isA<UnsupportedPbidsProfileException>()),
    );
  });

  test('rejects secret fields returned by an adapter', () {
    expect(
      () => PbidsExporter([_SecretAdapter()]).exportSingleSource([
        const PbidsProfile(
          providerId: 'unsafe',
          server: 'host',
          database: null,
          mode: PbidsMode.import,
        ),
      ]),
      throwsA(isA<UnsupportedPbidsProfileException>()),
    );
  });
}

class _SqlProfileAdapter implements PbidsProtocolAdapter {
  @override
  String get providerId => 'sql-server';
  @override
  String get pbidsProtocol => 'sql';
  @override
  Map<String, Object?> address(PbidsProfile profile) => {
    'server': profile.server,
    if (profile.database != null) 'database': profile.database,
  };
}

final class _SecretAdapter extends _SqlProfileAdapter {
  @override
  String get providerId => 'unsafe';
  @override
  Map<String, Object?> address(PbidsProfile profile) => {
    'server': profile.server,
    'password': 'not-exported',
  };
}
