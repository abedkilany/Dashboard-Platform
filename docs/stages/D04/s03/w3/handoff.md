# D04/S03 W3 handoff — F034/F035

**Disposition: PARTIAL source checkpoint.** This worker authored pipeline/error-aware integration and retention controls against the frozen W02 R2 contracts. This is not stage acceptance or runtime verification.

## Assignment and ancestry

- Worker: W3, D04/W02/S03; model dispatch: `gpt-6-luna` / high.
- Worker branch: `dev/D04/s03/w3`, based on corrected M3 `573809aebd518e12f8ff2cc95618fb89c74e7e64`.
- Composite C retained unchanged: `4f659e37ea060d98a1275ec36c053050299c2991`.
- Ownership manifest: `docs/ownership/D04-S03.json`; anchored SHA-256 `590f09cad7c4dfa14a78e9eb370e9de33aa955d720f62e62c0e5cac1ccf8487c`; expiry `2026-12-18T18:24:04Z`.
- Allowed edits were confined to W3's pipeline source/test paths and `docs/stages/D04/s03/w3/**`.

## Authored changes

- Added `ErrorAwareTransformationAdapter` to bridge R2 error-aware pages into the D04-local page type while preserving masked cells and issue codes on output.
- Added `TransformPlanFoldingAdapter` as a D04-owned folding delegate seam. It validates plan/schema bindings and returns `transform.foldingUnavailable` when no D03 adapter is supplied. No D03 folding implementation is claimed; bounded local execution remains the only available path at this checkpoint.
- Added exact source/step reference validation, including missing source IDs and forward/self step references.
- Added cumulative retained-page byte accounting and last-use release of declared inputs and intermediate steps. Over-budget retained pipelines fail closed.
- Added default composition for the nine W1 page-producing basic handlers plus the eight W2 advanced handlers. `profile` intentionally remains unbound because the current transform page output cannot represent the `BasicQualityReport` result; it fails closed pending a reviewed result contract.
- Split the new guardrail test sources into `test/pipeline/structured_pipeline_guardrails_test.dart`; the pre-existing 460-line pipeline test file is restored unchanged to the M3 baseline.
- Split source additions into focused pipeline adapter, folding, retention, schema-validation, and default-handler files. The original executor file is now 337 lines.
- Exported the error-aware adapter, folding adapter, executor, and handler typedefs through the transformation engine's public barrel.
- Added authored test sources for error-aware issue preservation, cumulative peak memory rejection, dead-intermediate release, default handler registration, unavailable folding, and malformed references.

## Gaps and evidence status

- F034 persistence remains based on the existing project StoragePort CAS repository. Durable concurrent edits are still governed by the existing project revision check; no additional database or source write path was added.
- F035 remains the previously implemented bounded M subset. This worker did not claim full M language parity. `Table.Profile` cannot execute through the page-only pipeline output and remains explicitly unbound.
- D03's public query-plan folding adapter is absent from this revision. The new seam is not itself a folding implementation or evidence of provider pushdown.
- Test files are authored but **NOT RUN**. No analyzer, formatter, build, application, database/provider access, or Actions were run by W3.
- No static verification or runtime acceptance is claimed.

## Continuation

Integrate W1's basic factory and W2's advanced adapter with this pipeline composition; recheck worker ranges against the corrected manifest. D03/architect must supply and review a folding binding before any pushdown claim. Keep `profile` blocked until a typed quality-result contract can be carried safely through the pipeline and UI.
