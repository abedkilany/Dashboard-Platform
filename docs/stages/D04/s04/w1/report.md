# D04/W02/S04 W1 worker report

**Status: PARTIAL — source coverage exists; tests are authored and NOT RUN.**

## Anchor and ownership

- Branch: `d04/W02/s04/w1`; pinned parent: `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6`.
- Initial corrected ownership manifest SHA-256: `bf3a0aca466b61cc05fb5bf3af101644a4d010728067dc9384cf1ab72c8ea913`, anchored in Issue #1 comments `7866767332` and `7866791438`; this governed initial S04 work through commit `6ecc8748c1982ca973c421d6d138e6de84dfdcf9`.
- The later AC-F023 review commit `93bcd349b921dd8e932fa19669d8c849771d9da8` used the re-anchored manifest SHA-256 `b820bc9b1793ee30a0ef5761dbd07dcfb732ccbaa9125258d4a3751501c2c568`, anchored in Issue #1 comment `7867331779`.
- Initial worktree was clean at the pinned parent. The assignment covers the basic transformation sources, basic tests, transformation barrel, and this report only.

## F018–F025 and F033

The existing basic operators and error-aware adapters were reviewed against the
S01–S03 contracts. F018–F024 retain stable-ID projection/rename, typed
predicates, deterministic sorting, exact null handling/conversion and bounded
distinct behavior. F025 discovers invalid typed cells and preserves supplied
cell error markers in a safe side channel. This pass found no justified source
rewrite for these implementations.

F033's existing `ErrorAwareTransformationAdapter.profileErrorAware` implements
the shared `QualityReportTransformationPort` and returns
`EngineResult<QualityReportResult>`, with complete input mapped to `sampled =
false` and partial/continued input mapped to `sampled = true`. It keeps the
quality report as its own typed result; it is not converted to `QueryBatch`.
The basic structured handler factory intentionally has no page-producing
`profile` binding. D03's S04 checkpoint independently states that typed
quality-report output has no D03 registration path. Therefore F033 has a D04
typed operation but remains integration-partial.

S04 boundary cases live in focused companion test files. The S01–S03 baseline
files `projection_filter_test.dart`, `sort_null_conversion_test.dart`, and
`distinct_quality_test.dart` are restored byte-for-byte to the pinned parent.
The companion inventory is:

- `predicate_boundary_test.dart`: nested/ordinal predicates and malformed
  groups (F020).
- `sort_null_order_boundary_test.dart`: null placement independent of sort
  direction (F021).
- `type_conversion_boundary_test.dart`: strict boolean/datetime conversion,
  null preservation, and typed fail-closed `date`/`time` rejection in direct
  and error-aware paths with unchanged input (F023).
- `distinct_key_boundary_test.dart`: null keys, zero/empty values, exact
  distinct cap, and key/non-key error marker rejection (F024).
- `quality_profile_boundary_test.dart`: complete/empty reports, invalid
  selections/caps, nullability, zero issue examples and exact error-discovery
  caps (F025/F033).
- `quality_report_result_test.dart`: full-scope and missing-column typed
  reports. The existing S03 sampled/error-redaction contract test remains
  authoritative for those cases.

All added tests are authored and **NOT RUN**. No implementation, analyzer,
formatter, build, application, database/provider or Actions command was run.

## AC-F023 date/time gap

The approved R1 contract names `date` and `time` alongside decimal, integer,
text and boolean for F023, but the public `TypedValue` union has only
`DateTimeValue` for temporal data. That value is a complete UTC instant; it has
no date-only or time-only tag. `QueryColumn.logicalType` can label a column as
`date`, but R1 does not define a canonical date encoding. Using midnight UTC
would require a rule that every date-to-text conversion strips the time and
that consumers interpret that value only through the column's `date` type;
the current converter instead serializes every `DateTimeValue` as a full UTC
timestamp. A time encoded using an arbitrary anchor date would invent a date
and treat a time-of-day as a UTC instant.

R1 also does not specify date/time fractional precision, overflow/truncation
rules, or timezone/offset handling for time values. Existing `BasicDateTime`
parses full ISO-8601 timestamps with explicit offsets and normalizes them to
UTC, which is appropriate for `datetime` but cannot supply missing date/time
semantics. `BasicTypeConversion` therefore continues to reject `date` and
`time` targets as unsupported (`invalid_argument`) rather than converting them
to misleading instants. No shared-contract changes are authorized in this W1
grant.

To close this gap, the contract must define serializable date-only and
time-only typed values (or an equally unambiguous canonical encoding), date
calendar rules, time precision and overflow behavior, offset/time-zone policy,
and the corresponding M lowering. Until then AC-F023 date/time conversion is
blocked; the existing datetime, decimal, integer, text, and boolean conversions
remain implemented.

## D03 integration requirement

D03 should accept the D04 `QualityReportTransformationPort` operation on an
already-authorized `ErrorAwareResultPage` and register its
`QualityReportResult` through a typed derived-result path. The registration
must bind the report to the authorized parent result reference and stored
transformation plan/revision, preserve current authority and lineage checks,
and return a typed report reference/result to the caller. It must not encode
the report as a `QueryBatch`, issue a result reference from this worker, or
weaken existing page/result validation. D03's current S04 report records that
this registration path is absent; no D03 files were changed here.

## Verification and limits

- S04 authored tests are the six companion files above; all are **NOT RUN**.
- Final ownership guard used the re-anchored manifest digest and reported `OWNERSHIP OK`, 5 changed paths, at the documented W1 head. `git diff --check` passed for the pinned-parent-to-head range. Tests remain **NOT RUN**.
- No stage acceptance or runtime behavior is claimed. D03 typed report registration and architect review remain outstanding.
