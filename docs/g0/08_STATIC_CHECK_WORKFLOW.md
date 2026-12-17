# Owner-requested static verification

Use a top-level Conversation comment on an open same-repository PR targeting main:

    /static-check

For precise evidence, prefer:

    /static-check FULL_40_CHARACTER_PR_HEAD_SHA

Only the repository owner's numeric GitHub account ID and OWNER association are authorized. The workflow exists on main solely because issue_comment events use the default branch workflow. There is no push, pull_request, schedule or test trigger. Invalid comments are skipped/rejected; fork PRs and changed pinned heads are rejected. A bare command pins the current head at authorization time, not the default branch. Jobs are serialized per PR.

The analyzer job has no GitHub token permissions and fetches the public repository without credentials; only the separate report job can post PR comments. It never checks out or executes PR source. No user secrets, source DB access, test, build, app launch, auto merge or auto fix. Standard public-repository hosted Linux runner is a developer verification environment, not a client runtime. SDK pinned to the approved version and archive hash. Lockfile changes fail the run. Reports include actual checked SHA, base and run link; successful analysis is not runtime or architect stage acceptance. Advisory scans and full ownership review remain separate. The engine graph check covers direct inter-engine dependencies and imports, not full arbitrary application DAG proof.

Infrastructure-only main change: the D01 PR remains draft and unchanged; use its exact head and explicitly re-pin main in the architect checkpoint. Future stage source work remains governed by the prior decisions. No automatic paid runner or larger runner is requested.
