# W02 S09 integration review

The baseline is [S08 at 4838a03](https://github.com/abedkilany/Dashboard-Platform/commit/4838a037da04b1067ad56945968ea47b093d6188). See the [owner decision and earlier branch reconciliation](decisions.md) and the [per-feature source evidence](f-id-status-matrix.md). The matrix uses G0 acceptance criteria to assess source coverage. Functional acceptance requires separate execution in Part B.

## D02

- F001, F002 and F110 use the authenticated host interface. The durable factory opens private Drift project and profile storage, uses that profile store to resolve the credential owner and creates platform-backed vault and import storage. Identity selection belongs to D10. The host supplies current principal, role, source scope and policy callbacks.
- F006, F007, F016 and F138 use the SQL catalog, session-bound schema lookup and preview services. F017 keeps exact precision and scale, rejects missing or inconsistent decimal metadata and explicitly labels approximate and unknown types unsupported. It never relabels approximate values as exact decimals.
- F111 uses a policy provisioner with an explicit write decision and project, profile, generation and revision checks. F112 takes explicit consent for one connection attempt through a trusted callback. Default TLS validation remains in effect without an approved exception.
- F139–F142 use provider evidence, a comparison with required operations and invalidation of dependent query state. Malformed or unavailable evidence cannot count as a grant. Permission detection does not require write probes.

## D03

The relational host reads base tables through parameterized metadata queries for PostgreSQL, MySQL, MariaDB and Oracle. The Dart adapter and native host use the existing schema operation. Catalog pages are limited to 100 objects within a maximum inventory of 1,000. Continuations are single-use, expire, recheck current authority and reject catalog changes. These limits describe metadata, not database row pagination.

The import workspace registers dataset references, narrows scope for an authorized read and renders typed values from a bounded first page. Raw batches cannot be converted to trusted references by the UI. The query validator rejects references to projected-out columns. Predicate folding is restricted to supported null tests and parameterized integer comparisons. The project source bundle composes relational, API and SQLite adapters with current project services.

## D04

The M corpus includes expanded inner, left, right and full join cases and typed temporal values. The saved pipeline route obtains registered inputs through the authenticated host and replays the stored revision. The output viewer resolves masked result leases, checks pipeline identity, limits displayed data, watches revocations and releases results on expiry, replacement or disposal.

## D08

The visual editor operates on a host-selected visual ID and catalog field choices. The project store compares revisions. The page reloads specifications and registered results after a successful write. Charts expose accessible point descriptions. Designer orchestration in D09 is separate from the W02 renderer and authorization requirements.

## Review checkpoint

This is a draft. The [inventory](f-id-status-matrix.md) is a source assessment, not architect acceptance. Outstanding review includes SQL preview pagination and revocation, mixed source execution and privacy, host registration of the provider bundle, aggregate folding, M editing and specific chart configuration and decomposition interactions. Independent review must refer to the final integrated commit. No tests, builds, app launches or live provider connections were performed.
