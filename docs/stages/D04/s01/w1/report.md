# D04/S01 W1 handoff

**Status:** source and authored test cases are present in the W1 grant. All
tests are **NOT RUN**; Dart/Flutter analysis is **NOT RUN**. This report does
not claim stage acceptance, M binding, provider pushdown, or runtime support.

## F-ID and AC inventory

| F-ID / AC | Authored source | Authored case |
| --- | --- | --- |
| F018 / AC-F018 | Stable-ID column projection; missing/duplicate IDs fail closed. | `projection_filter_test.dart`: selected order, unchanged input, missing column. |
| F019 / AC-F019 | Stable-ID rename; exact alias uniqueness. | `projection_filter_test.dart`: stable ID, original unchanged, duplicate alias rejected. |
| F020 / AC-F020 | Typed comparisons, explicit null tests, ordinal text operations. | `projection_filter_test.dart`: null does not match equality, zero remains distinct, unsupported operator rejected. |
| F021 / AC-F021 | Stable lexicographic multi-key sort with per-key null order. | `sort_null_conversion_test.dart`: null placement, stable ties, boolean sort rejection. |
| F022 / AC-F022 | Null replacement or row removal; exact typed replacement only. | `sort_null_conversion_test.dart`: null versus zero/empty text and row removal. |
| F023 / AC-F023 | Strict exact integer/decimal/boolean/datetime conversion; row and column error; no partial batch on failure. | `sort_null_conversion_test.dart`: decimal precision preservation, invalid row, no rounding. |
| F024 / AC-F024 | Key-only deterministic distinct, retaining the first complete row. | `distinct_quality_test.dart`: selected-key distinct and first-row rule. |
| F025 / AC-F025 | Data quality reports invalid typed cells with reason and count. | `distinct_quality_test.dart`: type mismatch row index and count. |
| F033 / AC-F033 | Null/distinct/error metrics; partial input explicitly marked sampled. | `distinct_quality_test.dart`: sampled report, bounded issue examples, distinct-cap failure. |

## Implementation and constraints

All operators use bounded immutable `QueryBatch` input, require a positive
`OperationContext` row/byte budget, check cancellation/deadline, and avoid
provider, filesystem, network, SQL, and source writes. Diagnostics include only
stable codes, row indexes and column IDs, never raw values. Handwritten source
and tests stay within the 250-line target per file.

The basic-operator argument schema is documented in
`basic-operator-schema.md`, revision `a2220ee3fbe17dc749e49aeabac1858cdf3d50f7`.
Its numbered-key encoding remains provisional because D01 exposes only
`Map<String, TypedValue>` scalar values and no list/record type. No claim is made
that this encoding is persistable until architect freeze. Engine public barrel,
package manifest, shared operator protocol, W3 pipeline binding, D03 AST
mapping, app registration and pushdown remain reserved for serial integration.
No app UI/route was authored in this worker task; dashboard composition and
package registration remain reserved. UI acceptance for these F-IDs is still
open and must not be counted complete from pure operator source.

The transformation engine package manifest currently has no direct test
dependency. W1 did not modify it; architect serial integration is required
before package-level test resolution/analyzer coverage can be claimed.

## Verification status

- Anchored ownership checker: schema-only checkpoint and source range to be
  reported by exact commit SHA in the manager checkpoint.
- `git diff --check`: performed by the worker before final commit.
- Unit/widget/integration tests, builds, app launch and provider access: **NOT
  RUN**.
- Worker formatter/analyzer: **NOT RUN**. The manager later verified the
  approved Flutter 3.50.3 / Dart 3.14.3 SDK centrally; integrated analysis is
  pending manager coordination. W1 did not resolve package dependencies or
  claim `package:test` availability because the transformation package's
  manifest is reserved for architect serial integration.
