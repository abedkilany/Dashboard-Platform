# D03/S03 W2 checkpoint — partial

This lane continues only the W2 gaps carried in D03/S02. Tests are authored,
not run. No dependency, manifest, lockfile, gateway project, package barrel,
application, or shared contract was changed.

## Source and test evidence

| F-ID | S03 source | Authored cases | Status |
| --- | --- | --- | --- |
| F003 | No XLSX reader added. The existing archive inventory remains a ZIP bounds/policy check only. | Existing S02 archive-policy cases retained. | Partial. The lock has no approved ZIP/OOXML reader; raw DEFLATE and XML are not implemented. No dependency/license/version may be chosen in this lane. |
| F011 | `connectors/web_api/lib/src/api_authenticated_executor.dart` adds bounded, streaming response collection around a trusted injected transport. It starts from a configured alias and route, rejects path-changing/cross-origin redirects, revalidates source authority before and after each hop, applies cancellation/deadline and byte limits, and passes only opaque credential reference plus current generation to the transport boundary. | `api_authenticated_executor_test.dart`: configured GET + same-path redirect and repeated authority checks; external redirect denial before second send; response byte ceiling; stale authority denial before I/O. **NOT RUN.** | Partial. No concrete authenticated transport adapter is registered. The gateway directory has no project/entry point, its project/entry/manifest paths are reserved, and there is no approved HTTP dependency or gateway runtime contract to implement a live transport safely here. The injected authority must be composed with current profile, permissions and privacy evidence. |
| F013 | The executor binds each request to a single profile ID, exact project/source generation and opaque credential reference; rejects missing principal/source scope and provider mismatch. Existing `ProfileSourceResolver` remains the current project/profile/incarnation/revision resolver. | Executor cases cover generation/credential binding and stale authority rejection. **NOT RUN.** | Partial. No credential material is exposed or network request sent. Live profile/vault/transport composition remains unimplemented. |
| F113 | Each request and redirect calls the injected authority again; the port contract requires fresh privacy/purpose/audience/permission resolution. Existing `SourcePrivacyPolicy` remains separate and no direct cross-engine dependency was added. | Same-origin redirect and reauthorization-count case; stale authority denial. **NOT RUN.** | Partial. Production authority implementation and cache/query handoff composition remain absent. |

## Explicit blockers

- `pubspec.lock` has no archive or XML parser package. A custom ZIP inflate/XML parser would introduce a new security-critical implementation without approved dependency and parser evidence. F003 remains blocked rather than claiming that the existing ZIP inventory is an OOXML reader.
- S02 did not create `gateway/` source, project, or executable host. Project files and entry points are reserved, and no approved gateway runtime or package set is available. The transport interface and policy orchestration do not claim that a live HTTP/gateway adapter exists.
- The source executor accepts an injected `ApiExecutionAuthorityPort`; only an independently composed implementation can make its current profile, credential, permission, privacy, purpose, and audience checks authoritative. The port shape is not itself evidence or authorization.
- No `flutter test`, `dart test`, build, app, gateway, provider, database, dependency restore, or GitHub Actions command was run. Static analysis was not run.
