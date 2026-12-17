import 'dart:convert';

import 'package:dashboard_storage_engine/src/project/pbids_exporter.dart';
import 'package:test/test.dart';

void main() {
  test(
    'exports a single registered profile in PBIDS 0.1 without credentials',
    () {
      final exporter = PbidsExporter.forSqlServer();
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
      final details = connection['details']! as Map<String, Object?>;
      expect(details['protocol'], 'tds');
      expect(details['address'], {
        'server': 'analytics.example',
        'database': 'sales',
      });
      expect(connection['mode'], 'DirectQuery');
      expect(connection['options'], isEmpty);
      expect(connection.containsKey('password'), isFalse);
      expect(jsonEncode(document).contains('secret'), isFalse);
      expect(
        jsonEncode(document),
        '{"version":"0.1","connections":[{"details":{"protocol":"tds","address":{"server":"analytics.example","database":"sales"}},"options":{},"mode":"DirectQuery"}]}',
      );
    },
  );

  test('rejects unsupported provider and multi-source projects', () {
    final exporter = PbidsExporter.forSqlServer();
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

  test('maps import mode and omits an unselected database', () {
    final source = jsonDecode(
      PbidsExporter.forSqlServer().exportSingleSource([
        const PbidsProfile(
          providerId: 'sql-server',
          server: 'analytics.example',
          database: null,
          mode: PbidsMode.import,
        ),
      ]),
    ) as Map<String, Object?>;
    final connection =
        (source['connections']! as List<Object?>).single!
            as Map<String, Object?>;
    final details = connection['details']! as Map<String, Object?>;
    expect(connection['mode'], 'Import');
    expect(details['address'], {'server': 'analytics.example'});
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

  test('rejects connection-string secrets smuggled into server values', () {
    expect(
      () => PbidsExporter.forSqlServer().exportSingleSource([
        const PbidsProfile(
          providerId: 'sql-server',
          server: 'analytics.example;Password=hunter2',
          database: 'sales',
          mode: PbidsMode.import,
        ),
      ]),
      throwsA(isA<UnsupportedPbidsProfileException>()),
    );
  });

  test('rejects arbitrary address fields and non-string values', () {
    final profile = const PbidsProfile(
      providerId: 'sql-server',
      server: 'analytics.example',
      database: 'sales',
      mode: PbidsMode.import,
    );
    expect(
      () =>
          PbidsExporter([_ExtraAddressFieldAdapter()])
              .exportSingleSource([profile]),
      throwsA(isA<UnsupportedPbidsProfileException>()),
    );
    expect(
      () =>
          PbidsExporter([_NonStringAddressAdapter()])
              .exportSingleSource([profile]),
      throwsA(isA<UnsupportedPbidsProfileException>()),
    );
  });
}

class _SqlProfileAdapter implements PbidsProtocolAdapter {
  @override
  String get providerId => 'sql-server';
  @override
  String get pbidsProtocol => 'tds';
  @override
  Map<String, Object?> address(PbidsProfile profile) => {
    'server': profile.server,
    if (profile.database != null) 'database': profile.database,
  };
}

final class _ExtraAddressFieldAdapter extends _SqlProfileAdapter {
  @override
  Map<String, Object?> address(PbidsProfile profile) => {
    'server': profile.server,
    if (profile.database != null) 'database': profile.database,
    'arbitrary': 'not-approved',
  };
}

final class _NonStringAddressAdapter extends _SqlProfileAdapter {
  @override
  Map<String, Object?> address(PbidsProfile profile) => {
    'server': profile.server,
    if (profile.database != null) 'database': 42,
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
