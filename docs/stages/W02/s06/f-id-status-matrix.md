# W02 / S06 source status matrix

This matrix is the 66-item source inventory carried into PR #32. Source status
describes implementation evidence only. **Every F-ID remains NOT ACCEPTED and
every test remains NOT RUN.** S06 adds source to four formerly blocked or
unimplemented rows, but does not establish functional acceptance.

| F-ID | Stage | Source status | Source evidence / outstanding source gap | Functional acceptance | Tests |
|---|---|---|---|---|---|
| F009 | D03 | PARTIAL | Dedicated local SQLite import store, atomic imports and typed datasets are authored. Host key provisioning, production import registration and unified authorized query binding remain. | NOT ACCEPTED | NOT RUN |
| F011 | D03 | PARTIAL | Native picker and bounded CSV/JSON/XLSX readers are authored. Production import binding and full controlled compatibility evidence remain. | NOT ACCEPTED | NOT RUN |
| F012 | D03 | PARTIAL | Source-only bounded provider sampling for PostgreSQL, MySQL, MariaDB and Oracle is authored with locked dependencies. Provider catalog/continuation, installation, permissions, Oracle redistribution approval and runtime evidence remain. | NOT ACCEPTED | NOT RUN |
| F087 | D08 | PARTIAL | Natural Earth 5.1.1 geometry, checksum, attribution and reproducible generation are recorded. Production host loading and controlled render fixtures remain. | NOT ACCEPTED | NOT RUN |

All other IDs retain their S05 source assessment and evidence. See the [S04
matrix](../s04/f-id-status-matrix.md) for the complete unchanged row inventory
and authored test-file list, and the [S05 source checkpoint](../s05/architect-source-checkpoint.md)
for the carried assessment. Together with the four updates above, the S06
source totals are **17 SOURCE_COMPLETE and 49 PARTIAL**. These counts do not
change the functional status or test status of any row.

## Verification carried forward

At source-and-fixture SHA `9ce1babbc683f3cb35ea4a03bef35a5e9d35dd0b`, Flutter
3.50.3 / Dart 3.14.3 analysis, formatting, dependency resolution and the
engine-boundary guard passed as recorded in the [S06 report](closure-report.md).
On the current report head `ae77e8876ad5b3826be71165360b37da0d842dc5`, Flutter
analysis returned no issues, formatting checked 435 files with zero changes,
and `git diff --check` passed. No tests, builds, application launches, provider
connections or workflows were run.

## Acceptance and closure gates

Independent architect acceptance of the integrated source, a protected merge,
and architect-authorized branch cleanup remain pending. Part B functional
regression and clean Windows/provider validation remain separately gated. W03
remains on hold.
