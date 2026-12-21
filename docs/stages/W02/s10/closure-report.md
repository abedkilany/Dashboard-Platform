# W02 S10 remediation checkpoint

## Scope and result

S10 starts from the S09 branch head `5ed91b68b830fcce928a671a134672f02cebe7ed` on `codex/w02-s09`. The isolated branch is `codex/w02-s10`. The baseline was checked against the remote branch and PR #33. S10 retains the S09 history and adds security, preview, decomposition-tree, and evidence changes.

The source review of all 66 G0 feature rows now records **58 SOURCE_COMPLETE and 8 PARTIAL**. There are no BLOCKED or NOT_IMPLEMENTED rows. This is a source assessment only: all 66 functional decisions remain NOT ACCEPTED and no tests were executed. W02 is not ready for programming closure because the eight PARTIAL features retain production integration or semantics gaps listed below.

## Implemented remediation

### F007 and registered preview execution

The catalog preview path now issues an opaque, single-use app cursor bound to project, principal, role, source, session generation, table, projection, query plan, current grants, privacy evidence, expiry, and page ordinal. Provider cursors remain inside the trusted executor. A continuation is consumed before provider use, rejected on replay or scope drift, and invalidated if page registration fails, the caller cancels, the deadline expires, or row/byte limits fail. Result leases preserve page lineage and cannot outlive their preview grant. App page size is capped by the current row budget. Tests were added for continuation scope/replay, result order, cancellation before and during provider work, timeout, bounds, and registration rollback.

### F142 authorization invalidation

Permission adapter coverage now checks that a failed invalidation fan-out retries the same grant transition and blocks a new grant until revocation propagation succeeds. Registered query execution coverage checks provider failure, cooperative cancellation, deadline expiry, changed privacy, revoked authority before registration, and rollback when registration fails after a reference was minted. The existing fan-out continues to invalidate session state, query plans, previews, result descendants, quality reports, and cache entries.

### F030, F087, and F089 evidence

M join coverage was expanded for NULL join keys, duplicate keys, fanout, row limits, and merge semantics. The map test now binds a known Natural Earth v5.1.1 region to the generated closed geometry; source version, licensing, and hashes remain in [the provenance record](../s06/natural-earth.md). Custom visual registry tests cover authorized declarative registration and reject executable, external, or malformed content.

### F088 decomposition tree

Node selection now validates a bounded `FilterIntent`, retains a local tree context, limits visible nodes to the selected subtree, exposes an accessible context label and Clear context action, and forwards both the intent and registered node selection. Context clears when the visual identity, revision, or data changes. This remains local to the W02 visual; applying page/report filters remains at the caller's existing authorization boundary.

## Source status review

The [66-row matrix](f-id-status-matrix.md) links each feature to authored test evidence. S10 upgrades F007, F049, F081, F082, F088, and F142 after reviewing their implementation and coverage. F049's typed formatter and tabular projection preserve typed values; F081/F082 use the registered chart projector and validate combo axes, gauge ranges, and targets. F087 and F089 remain SOURCE_COMPLETE based on the verified pinned geometry/renderer path and registered declarative visual path.

F008 and F125 are changed from SOURCE_COMPLETE to PARTIAL after review. A production DirectQuery path and a scoped cache exist, but the current application bootstrap does not demonstrate a complete user-facing DirectQuery refresh route or a production consumer of cache lookups. The earlier source labels overstated end-to-end integration.

The remaining PARTIAL IDs are **F003, F008, F010, F012, F035, F113, F124, and F125**:

- F003: the application start route owns one SQL Server session or a local import workspace. `ProjectSourceBundle` composes adapters, but is not bound into an authenticated multi-source application session.
- F008: production execution and authority checks exist in the query engine, but a complete app route that exercises DirectQuery against current source state is not established in this branch. Synthetic callback coverage is not production connector evidence.
- F010: `QueryModePolicy` explicitly denies composite execution. No source coordinator safely combines separately authorized Import and DirectQuery data.
- F012: PostgreSQL/MySQL/MariaDB/Oracle and SQLite adapters have source implementations and focused tests, but they are not registered and routed through the production dashboard bootstrap alongside SQL Server.
- F035: the bounded M parser/compiler and replay route are present, but the editable production experience and complete approved F018–F034 conformance corpus are not established.
- F113: current privacy checks fail closed for individual source operations and materialization. Cross-source composition has no production coordinator that applies the mixed-source privacy rules.
- F124: folding is wired into the structured transformation engine and safely supports single-source projection and a limited integer/null predicate subset. Aggregate folding and broader operator-specific semantic parity are not implemented.
- F125: scoped authorization and invalidation are implemented, but no production result path consumes cache hits and stores current results. Cache coverage therefore does not prove runtime cache association and revocation behavior.

No F-ID was declared complete solely from a prior status. The eight remaining items require implementation and integration work before 66/66 source completion can be claimed.

## Test and analysis evidence

Eight existing or new test files contain **26 added test invocations**. They are authored but **NOT RUN** under the Part A restriction. No application build, launch, live database connection, or GitHub Actions run was performed.

Static analysis completed on the final Dart workspace:

```text
flutter analyze --no-pub --fatal-infos
No issues found!
```

`git diff --check` also passed. Locked dependency resolution with `flutter pub get --enforce-lockfile` succeeded without lockfile changes. Dependency resolution is not test or application execution.

## Handoff

The final source status is an incomplete remediation checkpoint, not W02 closure. The branch must be pushed and reviewed in a unified draft PR targeting `main`; it must not be merged as part of Part A. Issue #1 records this handoff. Independent engineering review should focus on the exact final commit and the eight partial production gaps. Functional acceptance and test execution remain for Part B.
