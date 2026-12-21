# S09 closure decisions and review history

## Identity

On 2026-12-20 the owner accepted the authenticated host interface for W02 and deferred choosing the actual user identity service to D10. A W02 host still has to supply a live project, principal, role and source scope. Missing or revoked authority must prevent access. This decision does not supply a default user, grant database privileges or defer W02 SQL authentication, consent or policy enforcement.

## Relationship to S02 reviews

The branch inventory preceding S09 contained two W02 review tips outside S08 ancestry. They are retained.

- [Architect addendum 7ad64b8](https://github.com/abedkilany/Dashboard-Platform/blob/7ad64b814b636bc48314e6923e3ffdc6137ef35d/docs/stages/W02/architect/S02/engineering-review-r2.md) records historical decisions on the S02 proposals. Its launch restrictions and evidence describe that earlier checkpoint.
- [D03 candidate e90499c](https://github.com/abedkilany/Dashboard-Platform/commit/e90499c4a99ba75fd9e50b5e47a947e15beb5d10) was outside S08 ancestry. The current validator already checked final-sort placement but several operators still resolved columns from the original table after projection. S09 ported the current-output checks and seven source cases in [7c3a734](https://github.com/abedkilany/Dashboard-Platform/commit/7c3a734e4e2fdd26f832f4de16902f68245381a5). This port does not make the candidate an ancestor. Preserve the branch for independent comparison.

## Administrative closure

The protected main baseline is `eeb032affb1cc818d95aab9183bae68bcf8dff55`. The existing cleanup workflow expects the merged PR head among its target refs and accepts stage names of the form `dev/Dnn/sNN/integration` or `dev/Dnn/sNN/w1` through `w3`. The combined wave and review refs do not fit that pattern. Follow [ADR-004](../../../g0/09_BRANCH_CLEANUP.md) for exact ref review and separate owner authorization where the automated path cannot prove preservation. Do not delete a stacked PR base or an unreviewed branch.
