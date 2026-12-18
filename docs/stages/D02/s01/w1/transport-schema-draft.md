# SQL Server host transport — W1 draft v1

Status: draft for W02 architect freeze. Intended to map the frozen D01 `ConnectorPort` contract without adding to its public barrel or inventing SQL grammar.

## Channel and framing

- Start only the installed/bundled host executable at the fixed application path, with an empty argument list. No shell. Do not put server, database, user, password, credential reference, or token in argv or environment variables.
- Use child stdin/stdout as the private local IPC channel. stdout carries protocol frames only; stderr is discarded or sent to a redacting bounded diagnostic sink. No network listener.
- Each frame is a 4-byte unsigned little-endian length followed by UTF-8 JSON. Maximum frame is 1,048,576 bytes; reject zero, oversized, truncated, malformed, or trailing bytes. One request or response per frame.
- Envelope: `{ "protocolVersion": 1, "requestId": "...", "operation": "...", "generation": { "projectId": "...", "profileId": "...", "incarnationId": "32 lowercase hex", "profileRevision": 1, "sourceId": "..." }, "payload": { ... } }`.
- Success: `{ "protocolVersion": 1, "requestId": "...", "ok": true, "payload": { ... } }`. Failure: `{ "protocolVersion": 1, "requestId": "...", "ok": false, "error": { "code": "...", "retryable": false } }`. No provider exception or connection string in error text.
- Unknown version/operation, malformed generation, unknown identity, missing authorization evidence, or missing payload fields fail closed. Request IDs are unique per host lifetime. Correlation IDs may be diagnostic metadata but no secret is logged.

## Operations mapped to D01 ports

- `connect`: profile endpoint/database, typed non-secret parameters, auth mode, TLS policy and (for SQL/password only) one ephemeral credential payload. Returns opaque session and source IDs plus supported capabilities. `windowsIntegrated` carries no secret and is advertised only when the bundled host runs on Windows.
- `listDatabases`: bounded `PageRequest` (`limit`, opaque cursor); returns typed database IDs/names and opaque continuation.
- `schema`: stable database ID and bounded page; returns typed, fully qualified schema fields and fingerprint.
- `grants`: typed `SecurityResource` scope; returns observed operation states and redacted evidence only.
- `execute`: versioned `AuthorizedPlan` payload only. It contains the D03 authorized relational AST and typed parameter values; there is no raw SQL field. Return bounded typed result batches.
- `cancel`: request ID scoped to session. `close`: closes the session and clears provider state.

## Secret and TLS handling

Credential material is sent only in the connect frame over stdin/stdout. It is never written to disk, logs, response payloads, command line or environment. Host copies are short lived and cleared where APIs permit. The credential vault reference itself is never sent. The current connection source interprets existing `SecretMaterial` bytes as one UTF-8 password and sends them base64 only in the private connect frame; username is a non-secret profile parameter. This encoding must be frozen by the architect because D01 `SecretMaterial` remains opaque.

TLS defaults to encryption enabled and certificate validation enabled. `TrustServerCertificate` is false unless a separate, explicit consent value is provided for the exact project/profile incarnation and revision; a saved profile flag alone is not consent. Consent audit hook is pending architect confirmation. Current worker code rejects any exception request and always sends `trustServerCertificate: false`; invalid or expired consent also fails closed.

## Generation and cancellation

Before provider I/O, before/after each frame, before returning a result, and before session handoff, compare the captured stamp with authoritative `ConnectionProfilePort.getById` (project, profile ID, provider, incarnation, revision, credential reference/provider) and reject unknown or changed state. Session and pending request IDs are bound to this stamp. Context deadline and cancellation stop waiting, send a bounded cancel where possible, and close the host/session on protocol desynchronization or timeout.

## Open integration decisions (not worker permission to improvise)

1. Freeze credential payload encoding for SQL/password credentials; the D01 API only provides opaque `SecretMaterial` bytes.
2. Confirm the serial app entry/host registry changes needed to connect the worker-owned implementation subdirectories to the registered package.
3. Confirm the approved audit port for scoped TLS exception consent.

No host project, public barrel, package manifest, route registry, project reference, or query AST was changed by W1.
