import 'package:dashboard_connector_sql_server/src/transport/framed_host_transport.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_connector_sql_server/src/transport/sql_server_execute_codec.dart';
import 'package:test/test.dart';

void main() {
  test('decodes SQL Server date and time as civil typed values', () {
    expect(
      SqlServerExecuteCodec.parseTypedValue(const <String, Object?>{
        'kind': 'date',
        'value': '2026-01-02',
      }),
      DateOnlyValue('2026-01-02'),
    );
    expect(
      SqlServerExecuteCodec.parseTypedValue(const <String, Object?>{
        'kind': 'time',
        'value': '12:30:00.1234567',
      }),
      TimeOnlyValue('12:30:00.1234567'),
    );
  });

  test('rejects timezone-bearing or over-precision provider time values', () {
    for (final value in const <String>[
      '12:30:00Z',
      '12:30:00+02:00',
      '12:30:00.1234567890',
    ]) {
      expect(
        () => SqlServerExecuteCodec.parseTypedValue(<String, Object?>{
          'kind': 'time',
          'value': value,
        }),
        throwsA(isA<HostTransportException>()),
      );
    }
  });
}
