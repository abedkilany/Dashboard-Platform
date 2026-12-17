# Owner-command Branch Cleanup Gate (ADR-004)
Decision: Issue #1 comment 7822477036. Scope: administrative closure, not runtime acceptance.

Only the owner's GitHub numeric account ID and OWNER association can invoke the workflow on Issue #1. After architect acceptance, freeze all stage work and PR creation/retargeting for the cleanup targets. Record merged PR, accepted head, merge SHA, worker heads, ownership records, and current main SHA. Review and explicitly authorize the exact live refs and tips. No wildcards or bulk delete across stages.

Command format (one top-level Issue #1 comment, no Markdown fences):
```
/cleanup D02 PR_NUMBER ACCEPTED_HEAD_SHA CURRENT_MAIN_SHA
dev/D02/s01/integration BRANCH_TIP_SHA
dev/D02/s01/w1 BRANCH_TIP_SHA
```
Use real 40-lowercase-hex SHAs and every remaining stage ref. The integration branch must be the merged PR head and present. For a merged infrastructure PR only, use `/cleanup infra PR_NUMBER ACCEPTED_HEAD_SHA CURRENT_MAIN_SHA` and exactly its `infra/...` head branch plus SHA. No deletion until PR is merged and source preservation verified. The command is owner authorization; the architect still records acceptance independently.

The trusted default-branch workflow reads the event JSON, checks exact command and repo/PR identity, main pin/protection, merged squash commit ancestry and exact changed-path tree entries, complete stage ref inventory, expected tips and ancestor-of-accepted-head proof for every branch, then rejects any open PR using the targets as head or base. No checkout or execution of candidate source. It uses a single atomic deletion-only Git push with per-ref expected-SHA leases. If atomic push is unsupported or a ref changed, stop; no non-atomic fallback. No arbitrary force updates, no main refspec, no protection bypass. GitHub's main protection remains independent. Freeze stage work and PR creation during cleanup because PR dependency checks are not atomic with Git ref deletion.

It publishes the result and run link to Issue #1; on any failure re-list refs, inspect evidence, keep CLEANUP_PENDING and do not blindly retry. If worker work was cherry-picked and ancestor proof fails, the architect must separately reconcile and obtain explicit authorization through an appropriate manual path. Do not weaken the guard. If main advanced, repin after review. For future stages, preserve worker ancestry when integrating or plan manual proof before cleanup. No application tests, builds or paid runner requests. D01 cleanup already verified at 3ae17c598afdb6b373a82f2cccfebaf6137f7f70.
