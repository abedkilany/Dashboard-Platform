# D01 GEN-01A — architect source repair

Pinned parent: `6f152f351cc27e2809283e8e6cf49b86eca9b389`. Owner authorized a narrow direct architect repair.

Profile replace through the lifecycle now requires the caller's expected incarnation and revision. The storage replace port uses the incarnation carried by the replacement profile; the caller must preserve the original observed identity. Delete and the future-facing ConnectionPort.changeProfile require both values explicitly. Conditional SQL update/delete predicates bind the incarnation and revision, not just the profile ID. Credential revocation already carries the owner incarnation and uses the same conditional replacement.

Schema creation and legacy backfill are transactional. Backfill happens only when adding the legacy incarnation column; a missing/malformed value in a current row fails closed during decode rather than silently creating a fresh identity. Authored regressions cover stale mutations after recreation, and a real Drift/SQLite legacy row migration, file reopen and direct stale SQL predicate assertions. All tests NOT RUN.

Existing downstream generation checks and import/restore requirements remain mandatory. No scope change, dependency change, build, test execution, or main merge. Fresh pinned-SDK analysis/format and diff/ownership review are still required before acceptance.
