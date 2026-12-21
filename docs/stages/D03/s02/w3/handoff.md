# D03/S02 W3 handoff — source checkpoint

Status: **PARTIAL; no D03/S02 acceptance claim.** Work continues only on the
W3-owned paths and is based on reservation commit
`ad36600195c9c0e3c7e242f94f878c18ae0043fd`.

## Authored source and cases

- Query planning and execution bounds (F008–F010):
  `engines/query_engine/lib/src/relational_plan_validator.dart` adds a
  schemaVersion 2 entry, rejects redundant outer filters/aggregates, binds the
  model revision separately from the source schema revision, requires a
  catalog fingerprint, and recursively freezes the checked AST.
  `engines/query_engine/lib/src/parameterized_sql_compiler.dart` adds the V2
  compilation boundary, requires unchanged fingerprints and component-wise
  trusted table identifiers, and preserves child limits without treating
  them as the global post-join result limit. The bounded stream collector
  enforces row/byte/deadline limits; W3 also caps a stalled cancellation wait
  and makes queued cancellation/deadline callbacks idempotent in
  `engines/query_engine/lib/src/bounded_query_helper.dart`.
  New source cases in `engines/query_engine/test/relational_plan_v2_test.dart`
  cover V2 immutability, rejected redundant fields, join fanout limits and
  component quoting. The bounded collector test source includes a stalled
  cancellation case. Existing pure engine test sources now import
  `package:test` per S02 registration.
- Cache authorization and bounds (F122–F124):
  `engines/cache_engine/lib/src/scoped_query_cache.dart` keys entries on the
  source generation, schema fingerprint/revision, model/policy/grant
  revisions, principal/role, query parameters, filters and mode. Its
  authorized methods re-resolve exact per-table D02 grant references and
  check project, principal, role, model, source, table scope and expiry before
  each cache read/write. Incomplete pages are refused; each cached batch is
  limited to 1,000 rows and 2 MiB, with a 128 MiB aggregate cache cap and a
  maximum five-minute TTL. Test sources cover grant revisions, byte bounds,
  incomplete pages and current grant resolution.
- Execution mode gate (F122/F123):
  `engines/connection_engine/lib/src/modes/query_mode_policy.dart` adds an
  S02 path that resolves each exact table grant through D02 and checks its
  operation, principal/role, session, source generation and expiry. It denies
  the legacy boolean-only path and denies composite mode until an authoritative
  current privacy lookup is available.
  Source cases cover a current single-source grant and the fail-closed
  composite gate.
- Diagnostics (F125):
  `engines/diagnostics_engine/lib/src/query/query_diagnostic.dart` adds a
  monotonic stopwatch timer; existing event output keeps bounded labels and
  redacted identifiers. A source case covers stable timer stop behavior.

## Not verified or still blocked

- Authenticated plan/result reference registration and
  `AuthorizedQueryResultsPort` execution remain **PARTIAL**; D02 current grants
  exist, but the frozen contracts do not supply a D03 session resolver,
  authoritative per-source model/schema registry or source-privacy current
  evidence/materialization lookup.
- Query snapshots in the existing contract model one `sourceId`; trusted
  multi-source fingerprint/relationship activity and privacy lineage are not
  represented. Composite execution/cache remains blocked pending an exact
  architect contract. W3 does not guess those semantics.
- `QuerySort` has no `nullsFirst` member, so the public plan cannot duplicate
  the provider wire's final sort ordering exactly. The compiler reads the
  frozen AST sort keys; this contract mismatch remains for architect review.
- No provider adapter interface is frozen for W1/W3 injection. The wire
  annex is normative, but no provider implementation is claimed by W3.
- Flutter, Dart and .NET SDKs were absent on PATH. Under W02-R1, source and
  test authoring continued; Dart format/analyzer status is **NOT RUN**.
  Authored tests are **NOT RUN**. No dependency restore, build, app launch,
  provider/database access or Actions run occurred.
