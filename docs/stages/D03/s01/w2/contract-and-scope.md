# D03/S01 W2 contract and scope note

## Frozen contract use

- `OperationContext` carries project, principal, source scope, deadline and cancellation; each operation must call `checkActive()` before admission and before publishing batches.
- `ConnectionProfilePort.getById(id, context)` is the authoritative project-scoped profile lookup. Gateway requests must resolve profile identity through it; browser clients receive only opaque source aliases and never database credential material.
- `SourceGenerationStamp` scopes work to project/profile/incarnation/revision and optional provider source ID. Revalidate current generation at admission and before result delivery.
- `ConnectorPort` and `QueryBatch` from `core/contracts/lib/src/engine/engine_ports.dart` and `engine_port_types.dart` are frozen operation/result seams. No AST grammar is assumed in this slice.

## F-ID acceptance mapping

| F-ID | AC | Implemented/proposed evidence |
|---|---|---|
| F003 | AC-F003 | Multiple sources retain separate source identity and project-scoped profile generation; gateway work must reject cross-scope identity. |
| F011 | AC-F011 | CSV strict UTF-8 and CSV quoting parser plus JSON array-of-objects parser; byte and row caps. XLSX remains blocked on archive/dependency and provider contract approval. |
| F013 | AC-F013 | Gateway/API design requires allowlisted aliases, authenticated HTTPS, bounded versioned requests and pagination; never accepts arbitrary URLs. Implementation pending gateway/provider contract freeze. |
| F113 | AC-F113 | Privacy classification/policy design must deny incompatible cross-source composition before dispatch; detailed policy vocabulary awaits freeze. |

## Proposed limits and pending contract freeze

Use the approved configurable import ceiling of 250 MiB. Parsers enforce byte, decoded-character, field, column and nesting limits before constructing full row results. A proposed 100,000-row default replaces the earlier 1,000,000-row proposal to bound decoded object overhead; this lower default is not frozen and requires architect approval. Caller-lowered limits remain supported. Query batching defaults to at most 1,000 rows or 2 MiB and two concurrent source operations. Gateway additionally needs frozen schemas for alias grammar, auth context, pagination cursor, API version negotiation, timeouts, HTTPS host binding, and privacy levels/mixing rules. These are proposals, not shared contract changes.

## Dependencies and blocked parts

CSV and JSON parsers are pure Dart and introduce no package dependency or manifest change. CSV rows/fields are admitted incrementally. JSON rejects non-object root elements and counts each object during a bounded structural scan before `jsonDecode`; the 250 MiB byte cap remains the approved maximum and the 100,000-row default is a conservative proposal requiring architect approval. `jsonDecode` still materializes the complete parsed object graph, so a near-cap document can use substantially more memory than its encoded size. A streaming parser or a separate conservative runtime-memory budget needs architect disposition; the approved import byte ceiling is not silently reduced. XLSX archive safety, macro rejection, MIME/magic validation, Web API transport/auth, gateway routing, and source-privacy enforcement need package/provider and D03-specific contract review. This slice does not edit package manifests, public barrels, shared contracts, or registries. Tests are authored but not run under Part A policy.

## F003 profile resolution slice

`ProfileSourceResolver` reads every requested ID through frozen, authoritative `ConnectionProfilePort.getById(id, OperationContext)`; requires nonempty project scope, unique requested IDs, matching returned ID/project, valid incarnation, positive revision, allowlisted provider, and provider-matched required opaque credential reference. It emits only profile/source identity and opaque reference, never secret material; its diagnostic string omits IDs and credential details. This is a profile/session seam only. Provider connection capability remains unverified until provider registrations and adapters exist.

The resolver exposes `validateCurrent` to re-read the profile immediately before later provider I/O and compare project, ID, provider, incarnation, revision, and credential reference. This closes the resolve/connect gap and rejects delete/recreate ABA. Callers must invoke it at the connection boundary; the resolver itself never performs provider I/O or caches profile state.
