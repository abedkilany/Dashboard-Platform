import 'package:dashboard_connection_engine/src/modes/query_mode_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const policy = QueryModePolicy();
  ModeRequest request({QueryExecutionMode mode = QueryExecutionMode.directQuery,
    bool grant = true, bool generation = true, bool privacy = true,
    int sources = 1, bool readOnly = true}) => ModeRequest(mode: mode,
      readOnly: readOnly, grantActive: grant, generationCurrent: generation,
      privacyApproved: privacy, sourceCount: sources);

  test('denies import/direct query with expired grant or stale generation', () {
    for (final mode in [QueryExecutionMode.import, QueryExecutionMode.directQuery]) {
      expect(() => policy.validate(request(mode: mode, grant: false)), throwsA(isA<ModeDenied>()));
      expect(() => policy.validate(request(mode: mode, generation: false)), throwsA(isA<ModeDenied>()));
    }
  });

  test('composite requires explicit privacy approval and multiple sources', () {
    expect(() => policy.validate(request(mode: QueryExecutionMode.composite,
      sources: 2, privacy: false)), throwsA(isA<ModeDenied>()));
    expect(() => policy.validate(request(mode: QueryExecutionMode.composite,
      sources: 1)), throwsA(isA<ModeDenied>()));
    expect(() => policy.validate(request(mode: QueryExecutionMode.composite,
      sources: 2)), returnsNormally);
  });
}
