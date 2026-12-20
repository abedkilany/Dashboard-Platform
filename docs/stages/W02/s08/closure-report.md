# W02 S08 application integration

**Open.** S08 continues [S07](../s07/closure-report.md) on branch `codex/w02-s08` from PR #32 at `34c9f019a2631f91415baf96f0935a8aa9f1a4d9`. It does not change main, request W03 admission or claim functional acceptance. The [66-item inventory](f-id-status-matrix.md) retains 17 source-complete and 49 partial items.

## D02

`AuthenticatedW02Host.start` binds an already authenticated project session to Flutter startup. It connects the native protected credential vault, current user and role checks, visual and privacy policy callbacks, and the runtime used by the SQL Server catalog. The runtime exposes the existing project pipeline repository to the app. Result resolvers receive the active session, runtime and generation so that references can come from the same registry.

A host must still supply real identity, project and profile services, authorization decisions and the query selections. There is no standalone sign-in or executable launcher in this change. Remaining work includes durable SQL policy provisioning, provider type and grant coverage and TLS audit integration.

## D03

`LocalImportRegistration` replaces the optional memory fallback at the application boundary. Supply the native protected store and the current dataset authorization policy. Key provisioning uses a project-specific slot, serialized access, a file lock and a verified 32-byte secret. A missing key for an existing database is an error. The app must retain the same private directory and protected store. Key recovery and migration are outside this change.

Imports still need unified authorized query registration. Provider catalog and continuation, mixed-source execution, HTTP integration, cache invalidation and further folding remain open.

## D04

The catalog can open `ProjectTransformWorkspace` when an input resolver is configured. The user enters a saved pipeline ID. The host selects authorized inputs and the registry rechecks the plan when replaying it. The workspace tracks derived pages and releases references. Full application input selection and downstream use of derived results remain open along with join and M conformance gaps.

## D08

`ProjectVisualLoader` resolves the saved specification before and after obtaining result references. It rejects changed revisions, mismatched scope, empty, duplicate or oversized reference sets. The existing page delegates authorization and lineage checks to the registry. The host must still bind visual IDs to actual query selections. Editing, extensions and later designer integration remain open.

## Delivery

Four GPT-6 Luna High workers used the same S07 baseline. The assignments were sent as explicit path lists. Isolated worktrees and machine-readable manifests were set up after dispatch. An initial D03 edit was copied to its worktree and the identical shared copy cleared. The D02 grant was extended to the app dependency manifest. Ownership checks are retrospective and do not establish pre-dispatch manifest approval.

Integrated source commit `b0864d0aa99a59cac2ec9c82c1371226f4d47152`.

| Lane | Worker commit |
|---|---|
| D02 | `3715b5ddd41fca9e75659a711905471e4cff02f6` |
| D03 | `abf2fd101473c1ae6895fb0d7225cdefc88fe169` |
| D04 | `c7daf2968abe1117cf5b0aa0d936d22478f4666d` |
| D08 | `254753242ad4b29b7c8044a61b67bb933d23e54a` |

## Static verification

On the integrated source commit, Flutter 3.50.3 and Dart 3.14.3 resolved dependencies offline with the enforced lockfile unchanged. Repository analysis with fatal infos found no issues. The workflow formatting scope covered 443 files with zero changes. The dependency and import check found no direct cross-engine edges among 21 engines. All four worker ranges passed the ownership guard. Git whitespace checks and the 66-row inventory check passed.

Test sources were authored for all four lanes. Tests, builds, app launches and live providers were not run in Part A. Independent architectural acceptance, protected merge and authorized cleanup remain pending. Part B requires separate approval.
