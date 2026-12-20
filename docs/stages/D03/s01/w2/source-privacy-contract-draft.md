# F113 source privacy contract (draft for architect freeze)

This is a candidate product policy, not a frozen shared contract and not an implementation of F113. No labels are added to `core/contracts` in this worker lane.

## Frozen D01 facts

`OperationContext` carries project, principal, source scope, deadline and cancellation. `ConnectionProfilePort.getById` is authoritative and project-scoped. `SourceGenerationStamp` identifies project/profile/incarnation/revision and optional resolved source ID. These facts provide scoping and freshness, but define no sensitivity labels, evidence schema, or mixing semantics.

## Candidate labels

- **Public** — approved for unrestricted sharing.
- **Internal** — business data intended for authorized project users.
- **Confidential** — sensitive business data restricted to an explicitly authorized audience.
- **Restricted** — highly sensitive data requiring an explicit approved purpose and narrower access policy.
- **Unknown** — missing, stale, conflicting, or unsupported classification; deny composition.

## Candidate compatibility matrix

A composite operation is permitted only when every participating source pair is compatible under the exact policy version. Initial conservative proposal: only equal known labels mix; cross-label and Unknown combinations deny. This avoids implicit downgrades until product/architect review defines any safe cross-level flows.

| Source A × Source B | Public | Internal | Confidential | Restricted | Unknown |
|---|---:|---:|---:|---:|---:|
| Public | Allow | Deny | Deny | Deny | Deny |
| Internal | Deny | Allow | Deny | Deny | Deny |
| Confidential | Deny | Deny | Allow | Deny | Deny |
| Restricted | Deny | Deny | Deny | Allow | Deny |
| Unknown | Deny | Deny | Deny | Deny | Deny |

Default is deny if a pair, label, policy version, or evidence item is absent. A future policy may define narrowly authorized cross-label flows, but must preserve explicit purpose, access, and non-downgrade rules.

## Candidate operation rules

- **Import:** classify before materialization; imported values inherit the source label and cannot be downgraded by a transform or export setting. Failed/partial import does not produce an unlabeled dataset.
- **Direct query:** authorize source label, user/role, project, purpose, and policy before dispatch; recheck source generation and policy version before publishing each result batch.
- **Composite:** check every source pair and every join/filter lineage before execution; fail the whole operation on an incompatible/unknown source. Derived output inherits the most restrictive participating label and its evidence lineage.
- **Privacy context:** credentials are never classification evidence. No label or policy decision is inferred from provider name, URL, table name, or absence of a label.

## Candidate decision evidence and version fields

A decision record should include `schemaVersion`, `policyVersion`, `decisionId`, project/principal/role, operation kind, source IDs, source profile IDs and `SourceGenerationStamp`s, label and label-version per source, compatibility result per source pair, purpose, evidence reference(s), classified-at UTC time, evaluated-at UTC time, and safe reason code. Evidence references are opaque IDs to approved metadata and must not contain source rows, credentials, or raw query literals. Logs carry only decision ID, policy version, outcome and redacted reason.

Architect/product freeze needed: label definitions and authority, label assignment/update workflow, pairwise matrix (including authorized cross-label use if any), import/direct/composite propagation, purpose and role semantics, evidence trust/freshness, revocation/recheck behavior, version migration, export interaction, and safe diagnostic vocabulary. F113 remains unimplemented pending this disposition.
