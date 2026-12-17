---
name: Manager mission
about: Authorized bounded development or repair session
title: "[Dnn/Snn] "
labels: ""
assignees: ""
---
## Authorization and repository lock
- Stage/session:
- Exact accepted base SHA:
- Stage integration branch:
- Required accepted dependencies / contract version:
- Start UTC / stop new work UTC (+165m) / hard stop UTC (+180m):
- Model: Luna 6 High (verify availability)
- Manager: coordinator only; no coding. Cloud isolation verified:
- Worker count: 1–3; global active manager cap: 4.

## Scope
- Required F-IDs / AC test suites:
- Deliverables and acceptance:
- Explicit allowed paths per worker (including new files):
- Reserved shared files / serial integration owner:
- Frozen interfaces / input/output contracts:
- Worker W1:
- Worker W2 (if needed):
- Worker W3 (if needed):

## Mandatory rules
Part A: write source and tests, no test execution, no builds or application execution; static analysis only. Part B: only explicitly authorized commands/test IDs. No source writes, no old code, no production credentials, no scope or acceptance weakening. Manager integrates worker changes only in stage branch; architect controls main. Stop at deadline, publish checkpoint and report even if incomplete. No dependent stage begins before architect acceptance.

## Required report
Use stage report template. Include exact final SHA, changed paths, tests written/NOT RUN, analysis evidence, gaps, worker ownership and continuation instructions.

## Mandatory closure gate (ADR-004)
Before submission, freeze work and list every stage-owned remote branch with its exact tip SHA, integration ancestry, associated PR and any unmerged work or active dependency. Preserve all worker/manager reports and ownership evidence. Do not delete branches before architect acceptance and verified squash merge. Architect controls cleanup through the owner-only protocol; unresolved refs leave CLEANUP_PENDING and block dependent stage admission.
