# D08/S03 W3 handoff — registered visuals and bounded interaction

Worker: W3, Luna 6 High. Frozen baseline C: `566844e6f246d2d80ce32fa9de7c2bc3e5730679`. Ownership manifest M: `f4119c17ab7c96d31aca96bf3a6a527dae0ef835`; manifest digest: `211f3855a9bfe0c9a6a7614723f9ff9dda5b2443f22cfde556975c3df38ac992`.

## D08 scope evidence

| F-ID lane | Existing S02 evidence | S03 evidence |
| --- | --- | --- |
| F083–F084 | `engines/visualization_engine/lib/src/registry/advanced_visual_registry.dart`, `authorized_visualization_adapter.dart` | `registered_visual_registry.dart` requires a D03 `ErrorAwareQueryResultsPort` plus an authoritative current visual spec resolver; query-only result intent, exact context/ref/binding checks, clean-page policy and current-spec/result revalidation before publish/resolve. |
| F085–F086 | `engines/visualization_engine/lib/src/advanced/**`, `apps/dashboard/lib/features/visuals/advanced/**` | R2 lease-only renderer in `apps/dashboard/lib/features/visuals/registry/registered_authorized_visual_view.dart`; it blanks during async rechecks, caps each check below one second, observes input revocations and releases the visual on dispose. Existing tooltip/projector bounds remain. |
| F087 | `engines/visualization_engine/lib/src/advanced/advanced_spatial_visual_projector.dart` | Region map projection still returns `offlineGeometryUnavailable`. No approved Natural Earth artifact SHA/version/license/geometry was available, so no geometry asset was added. Coordinate maps retain latitude/longitude bounds. |
| F088, F104 | `engines/visualization_engine/lib/src/interaction/decomposition_tree_intent.dart` | Registry issues opaque selection refs only for bound typed decomposition filters and chart category points. Chart locators use W02 X04 canonical `['chart', seriesId, pointIndex]`; gauge, null/binary values, unsupported bindings and forged/cross-visual refs fail closed. Returned FilterIntent remains subject to D09 reauthorization. |
| F089 | `engines/visualization_engine/lib/src/registry/declarative_visual_validator.dart`, `declarative_visual_mark_validator.dart` | Registered projection routes custom declarative visuals through the existing constrained validator; no executable/custom downloaded code is accepted. |
| F071–F074 registration seam | W1 S03 `ErrorAwareTabularProjectors` | The R2 registry dispatches table/matrix through the page-aware error-preserving helpers. It does not route table/matrix through the raw `QueryBatch` projector map. Table issues retain only safe code/coordinate evidence; matrix stays blank/partial on masked issues. |

## Changed files

- `engines/visualization_engine/lib/src/registry/registered_visual_registry.dart`
- `engines/visualization_engine/lib/visualization_engine.dart`
- `engines/visualization_engine/test/registry/registered_visual_registry_test.dart`
- `apps/dashboard/lib/features/visuals/registry/registered_authorized_visual_view.dart`

## Limits and blockers

- D03's production R2 result registry and the app/bootstrap composition are architect-owned or upstream; this worker supplies the injected seam and makes no live integration claim. The current-spec resolver must be wired to the persisted visual store by serial composition.
- Only one result page is currently accepted per visual. Table paging is explicitly marked incomplete when that page has a continuation; no page is silently dropped. Multi-page publication remains unfinished.
- Error-bearing chart and advanced projections fail closed. Table shows bounded safe issue codes; matrix returns blank partial output when masked issues exist.
- `releaseVisual` revokes this registry's visual and selection handles; it does not release an input result reference that may still be independently owned. Ownership-aware result lease release needs the eventual D03 integration contract.
- Natural Earth geometry provenance/asset verification and dashboard `flutter_test` accessibility coverage remain pending. No assets or dependency files changed.

Accessibility case preparation: on expiry/revocation, assert the live-region lock status replaces the prior canvas; during revalidation, assert the prior payload is absent; partial/incomplete outputs announce their warning; decomposition and chart selection controls expose the registered typed-selection label without exposing raw provider values. These widget assertions await the authorized Flutter widget test dependency/lockfile work.

## Verification

Authored `registered_visual_registry_test.dart` covers forged/stale visual input, masked table issue preservation, and revocation invalidation. **NOT RUN**, as directed. No tests, builds, app, database/provider activity, dependency restore, Actions, or static verification were performed. No dependency or lockfile changes.
