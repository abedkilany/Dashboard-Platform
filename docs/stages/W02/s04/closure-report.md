# W02/S04 Architect Integration and Closure Review

> Historical S04 integration snapshot. Current source remediation and superseding W02 closure recommendation are in [remediation-report.md](remediation-report.md); this original checkpoint review remains preserved as the pre-owner-remediation record.

## Disposition

The three approved source checkpoints are integrated on `architect/W02/s04/closure`. This is a source integration review, not acceptance of any F-ID or runtime behavior. W02 is **not ready to close** and W03 must remain gated. The exact final commit is recorded in the PR and Issue #1 after this report is committed.

| Input | Exact checkpoint | Draft PR |
|---|---|---|
| Architect S04 | `106ec2e694ef20c6d9e50449b5062eb1af9b0ab6` | #26 |
| D04/S04 | `7290c5f29f9f51d2179079122fd4819e84ccb5e8` | #27 |
| D08/S04 | `f67dd0690df40ff55b540108f35b299d784a9219` | #28 |

The branch starts at Architect S04 and contains separate no-fast-forward merges for the exact D04 and D08 commits. Both delivery commits are ancestors. Their earlier worker and stage checkpoints remain in history. The S04 D04 and D08 merge adds 112 files (8,975 insertions and 781 deletions) to Architect S04. D04 and D08 source path sets are disjoint.

## Source review and changes integrated

- D04 adds bounded M parsing/evaluation and plan lowering for the reported F018–F034 subset, nested joins with immediate expansion, page folding integration, and boundary coverage for grouping, pivot/unpivot, split/combine, error-aware quality profiling, cancellation, failure and page-chain limits. It retains typed `QualityReportResult` output.
- D08 hardens chart/tabular/advanced projections, accessibility and explicit partial/empty/error states, preserves page lineage and selection identity, and adds bounded typed selection intents for later D09 reauthorization. Region-map rendering stays fail-closed when geometry provenance is absent.
- D02/D03 S04 source was reviewed through the reports and current implementation: the B01 frame binder and root/derived result registry are present, but provider/app composition is incomplete. SQL Server catalog preview authority and its current host acceptance do not match end to end. Several provider families and Excel OOXML remain unavailable.
- No test, build, restore, application, database or GitHub Actions command was run. No external dependency or source/test code was added in this closure commit.

## Required gaps and disposition

### F033 — typed quality report registration

D04's `ErrorAwareTransformationAdapter` implements `QualityReportTransformationPort` and returns `QualityReportResult`; it does not convert the report into `QueryBatch`. D03 does not store/register this type. The current result registry only registers `ResultPageLease` values, and the saved transform plan must be re-resolved at its current revision before computation. The shared quality column contract has counts/errors but no numeric min/max/average fields. `docs/g0/05_ACCEPTANCE_MATRIX.md` specifies null/distinct/error distribution, not the additional numeric summary semantics or average precision. No placeholder or `QueryBatch` encoding was introduced. F033 remains BLOCKED pending a typed D03 registration/ownership path and an approved numeric-statistics representation. The registration must reauthorize caller, project, role, source grants, privacy and current plan revision, retain parent lineage, publish only after a second current-plan check, and revoke on parent/plan/permission invalidation.

### Trusted visual-spec store

`RegisteredVisualRegistry` re-resolves `CurrentVisualSpecResolver` and fails closed when the supplied spec is stale, but the application still supplies that callback and there is no persisted typed visual-spec repository or production binding. The generic `StoragePort` does not define visual record identity, revision/CAS behavior, or per-project read authorization. Adding an in-memory map, fixture store, or unbound callback would not meet the requirement. A persisted adapter can be authored once the project-owned visual schema and its authorization boundary are defined. D08 source remains PARTIAL; its dependent visuals do not reach SOURCE_COMPLETE.

### F023 — Date-only and time-only values

The public typed value union currently represents instants with `DateTimeValue` and serializes UTC timestamps. D04 rejects `date` and `time` conversions rather than misrepresenting them. SQL Server's D02 mapping has date/time behavior, but this does not supply a cross-connector canonical contract. The acceptance matrix requires type conversion and precision preservation but does not specify date-only/time-only encodings, timezone interpretation, comparison rules, or time precision. F023 remains PARTIAL. No incompatible type coercion was added.

### F018–F035 and folding

D04 has a real bounded M subset, with source-located failures for unsupported syntax. It is not complete against an approved M conformance corpus. Folding is currently limited to projection (`selectColumns`) because this is the only exposed folding implementation whose equivalence is established. No wider fold is safe to claim without matching provider semantics, null/collation rules, error side channels, budget/cancellation behavior and tests. The D04 evaluator has authored page-chain boundary cases through 256 pages; these tests remain NOT RUN and do not establish D03 provider continuation support. F018–F032 source operators are mostly implemented; F023 is partial, F033 blocked, F034 partial, and F035 partial.

### D08 visual gaps and F087

The D08 interaction contract emits bounded intents for independent D09 authorization, but end-to-end composition/redelegation is not present in W02. The geometry source, exact license, dataset version and SHA-256 for an approved geographic asset are absent. No geographic asset was added; F087 is BLOCKED and region maps fail closed.

### Composition, privacy, dependency and distribution

Application/bootstrap composition, current SQL Server host integration with D03 query/preview contracts, persistent policy wiring, complete invalidation into D03 cache/results/D08 leases, public export/dependency review, and full acyclic graph proof remain incomplete. `SqlClient` package/native-host provenance and Windows RID/license/redistribution approval are still open in the D02 report. No dependency was added. The required Dart/Flutter SDK and analyzer are not installed, so analyzer and full static DAG checks could not run.

## Verification evidence

- `git diff --check` is the available whitespace/conflict-marker check for the integration and closure diff; it is not compilation or semantic analysis.
- Dart and Flutter are absent from `PATH`. No approved analyzer result is available.
- All authored tests remain NOT RUN. See `f-id-status-matrix.md` and the stage reports for suites and source inventories.
- No F-ID is functionally accepted. Source status, acceptance status, and test execution state are kept separate.

## Owner decisions required

1. Approve canonical date-only and time-only typed values, storage/wire encoding, comparison and conversion behavior, fractional precision, and timezone/offset rules for F023 across all connectors.
2. Approve the required numeric quality-report fields and average representation/precision, including null/error handling, for F033. The current acceptance matrix does not settle these.
3. Approve a visual-spec persisted schema/identity revision model and the principal/role authorization boundary for reading and changing project visuals. The project JSON store has optimistic project revision, but no visual-specific contract.
4. Provide/approve the geographic dataset/source and exact license/version/SHA-256 for F087, or explicitly defer the feature.
5. Resolve SQL client/provider package and native host licensing/redistribution evidence for Windows RID, and approve any acquisition if required.

## Recommendation

Do not close W02 programming and do not admit W03. Close requires the typed F033 path and agreed numeric semantics, persisted visual-spec binding and authorization, F023 owner semantics (or a formally approved deferral), resolved D02/D03 integration obligations, static analysis on the integrated head, and architect re-review. Even after source closure, tests remain unexecuted and therefore functional acceptance remains separate under Part B.
