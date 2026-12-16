# G0.3 — Storage, security and performance specification
Design baseline; migrations, encryption and performance must be verified later. The source databases remain read-only. The following is the application's private project store, never a change to a customer's source schema.

## Physical storage V1
SQLite/Drift; browser WASM equivalent through same repository interface. Primary IDs TEXT UUID; timestamps UTC ISO-8601; revision INTEGER NOT NULL; JSON fields versioned/validated. Enable foreign keys on each connection. Model entities owned by project; delete cascades only within internal project store. Unique names scoped to parent where specified, not substituted for stable IDs. Each transaction updates project revision atomically; optimistic conflict returns typed error.

| Table | Key / principal fields | Relationships and indexes |
|---|---|---|
| projects | id PK, name, schema_version, revision, created_at, updated_at | unique id, index updated_at |
| source_profiles | id PK, project_id, provider, endpoint_json, credential_ref, options_json, revision | FK project; unique project/name; no secret |
| selected_databases | id PK, source_id, native_key, qualified_name, revision | FK source; unique source/native_key |
| schema_snapshots | id PK, database_id, fingerprint, captured_at, schema_json | FK database; index database/captured_at; immutable |
| permission_snapshots | id PK, source_id, scope_key, checked_at, report_json | FK source; index source/scope/checked_at; never credential |
| models | id PK, project_id, name, revision, calendar_json | FK project; index project |
| model_tables | id PK, model_id, database_id nullable, native_key, kind, visible, revision | FK model/database; index model |
| model_columns | id PK, table_id, native_key, type_json, format_json, expression_json nullable, visible | FK table; unique table/native_key |
| relationships | id PK, model_id, from_column_id, to_column_id, cardinality, direction, active | FK model/columns; unique edge; same model invariant |
| model_roles | id PK, model_id, name, policy_json, revision | FK model; unique model/name |
| transform_pipelines | id PK, model_id, output_table_id, steps_json, revision | FK model/table |
| metrics | id PK, model_id, name, expression_json, grain_json, required_inputs_json, unit, revision | FK model; unique model/name |
| metric_bindings | id PK, metric_id, binding_json, state, evidence_json, schema_fingerprint, revision | FK metric; unique metric/revision |
| dashboards | id PK, project_id, name, theme_json, revision | FK project |
| dashboard_pages | id PK, dashboard_id, name, sort_order, layout_json | FK dashboard; unique dashboard/order |
| dashboard_visuals | id PK, page_id, type, spec_json, layout_json, sort_order | FK page; index page/order |
| dashboard_filters | id PK, dashboard_id, page_id nullable, visual_id nullable, filter_json | scope validation; FK dashboard/page/visual |
| bookmarks | id PK, dashboard_id, name, state_json | FK dashboard |
| refresh_policies | id PK, project_id, target_ref, mode, policy_json, revision | FK project; unique project/target |
| refresh_jobs | id PK, policy_id, state, started_at, finished_at, safe_error, watermark_json | FK policy; index state; restart running jobs as interrupted |
| cache_entries | scoped_key PK, project_id, source_revision, model_revision, principal_scope, size_bytes, expires_at, blob_ref | FK project; indexes expiry/project/scope; no plaintext disk cache by default |
| project_revisions | id PK, project_id, revision, changed_at, change_summary_json | unique project/revision; bounded history |
| migrations | version PK, applied_at, checksum | monotonic version |
| app_settings | key PK, value_json, revision | locale/theme/preferences only |

Store source rows only for explicit import mode with authorization and per-source privacy policy. Imported datasets and any persisted cache use project-scoped authenticated encryption at rest (AES-256-GCM with unique nonce per record or encrypted store proven compatible), key in native vault. Metadata may reveal schema names; protect project directory with OS access permissions, provide encrypted export and document residual risk. Web session-only result caches by default; persistent imported datasets disabled until browser storage threat model/key handling is verified and user authorizes. Do not store DB passwords in project database, logs, templates or PBIDS. Keys never hardcoded. Secure deletion claims limited to logical invalidation, not guaranteed physical erasure on SSD/browser.

Migration rules: one registered owner for migration sequence; checksum immutable after release; backup before schema migration; transaction or copy-and-atomic-replace; rollback and recover original if failure; reject unknown newer schema without mutation; versioned JSON serializers, explicit upgrade paths. Template import validates size, schema and safe names; no executable content. Export project/template excludes credentials, runtime cache and sensitive diagnostics by default. Backup/restore verifies revision, checksum, references; never modifies source data.

## Threat model and controls
Threats: excessive DB privilege, SQL injection, unsafe functions, credential theft, cross-project/role leakage, malicious files/visuals, SSRF, stale permissions, unsafe export, oversized queries, compromised updates.
- Require source account least privilege and read-only intent. Effective-permission report evidence includes actual metadata query, scope, timestamp and unknown states. No INSERT/UPDATE/DELETE/DDL/EXEC probes; no elevated account assumed. Excess flagged and deny unsafe operations regardless of account grant.
- Query compiler accepts typed AST; identifiers resolved from snapshot and dialect-quoted, values parameterized. No multiple statements, DDL/DML, procedure execution, SELECT INTO, locking modifiers, external access, unsafe/volatile functions or unapproved user functions. Provider revalidates AST/authorized plan independently; bounded SELECT/metadata allowlists per dialect. Read-only transactions where supported; enforce source account permissions as separate layer. Reject unsupported operations instead of raw SQL fallback.
- TLS validation mandatory by default; no implicit trust-server-certificate; any exception explicit, scoped, visible and audited, never default. Local DB transport according to approved capability. Auth secrets via native vault or server-side gateway vault. Web uses secure HttpOnly SameSite session cookie or short-lived scoped token in memory, CSRF/origin controls, no DB credentials in browser. Gateway source aliases preapproved; no arbitrary hosts/URLs, no client-supplied SQL, auth per request, rate and payload limits.
- Policy evaluated at query planning, provider execution, cache retrieval, preview, drill, export and refresh. RLS predicates enforced before protected rows leave provider or trusted bounded local engine; deny when enforcement cannot be proven. Cache key includes principal, role, source, schema/model revisions, query and effective filters. On role/grant/profile revocation invalidate cache, cancel jobs and hide prior data; never present stale data as current. Imported data is isolated and access rechecked.
- Files: validate MIME/magic, archive entry count and inflated size, prevent path traversal, no macros/formulas executed, explicit formula cached-value policy; CSV export escapes delimiter/newline and mitigates spreadsheet formula injection. Custom visuals declarative allowlisted renderer only. PDF fonts licensed; no secret metadata. Export policy checked before file creation and again before publication if permission changed.
- Diagnostic logs redact secrets, SQL literals and sensitive rows; correlation ID and safe counts/timing only. Rotate bounded logs; user review before sharing. Signed update manifest/artifact with pinned verification public key; refuse unknown/tampered/downgrade package, no auto-update without policy. Signing/deployment cost decision before release; no secrets in public GitHub.
- Security tests include deny cases, injection identifiers and values, revoked roles, cross-user cache, export bypass, malicious zip, unsupported query function, gateway SSRF, TLS failure, migration rollback, tampered update. Tests authored Part A; executed Part B only.

## Performance budgets (design targets, not measured)
Reference desktop: Windows x64, 4 logical cores, 8 GB RAM, SSD; fixture 1M fact rows, 100k dimensions, 20 metrics, 12 visuals and realistic cardinality; record OS/CPU/RAM/source/network. Reference cloud fixture same schema deterministic. Web/mobile separate recorded device profile. Default preview 100 rows, cap 1,000; batch max 1,000 rows or 2 MiB; query 30 s deadline; source concurrency 2; cancel acknowledgement target 2 s when supported (otherwise close session); local working set target <=512 MiB analytics, spill encrypted or reject; import cap configurable, default 250 MiB; cache 128 MiB memory, TTL 5 min, no disk by default. Limits configurable within policy, not silent truncation. Preview/visual p95 <=2 s on controlled indexed fixture (network/source latency reported separately); UI interactions p95 <=100 ms excluding query, frame target 16.7 ms at 60Hz. Startup target <=5 s on reference clean machine. 12 visuals use query deduplication, bounded scheduler, cancellation and no overlapping refresh. Record p50/p95, error rate, rows/bytes, memory and source calls; minimum 30 representative measurements per scenario later. No production load tests. If source latency exceeds budget, show progress/cancel/stale timestamp, never fabricated totals. Approve deviations explicitly. 
