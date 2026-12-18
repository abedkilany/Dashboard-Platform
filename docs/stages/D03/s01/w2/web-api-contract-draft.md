# Web/API frozen-input requirements (draft for architect disposition)

No HTTP transport or gateway wire schema is implemented in this slice. The pure request policy validates only trusted, server-owned configuration and request metadata.

## Frozen inputs required before transport work

1. Source aliases are opaque, project-scoped IDs resolved server-side to HTTPS origins. Browser callers cannot submit URL, host, port, scheme, DNS name, SQL, or arbitrary path.
2. Alias registry entries bind exact canonical DNS hostname, optional fixed base path, allowed route IDs/templates, auth mode and secret reference. Reject URI userinfo, fragments, query in base URI, IP literals, localhost/local names, non-HTTPS, redirects to unapproved origins, and route traversal. Transport must resolve DNS and reject loopback, private, link-local, multicast, unspecified and reserved addresses; pin/verify the resolved address per connection to prevent DNS rebinding. Disable automatic redirects and validate every hop against the exact approved HTTPS origin and normalized base-path subtree. Reject URL normalization/path-prefix escape after percent decoding. These controls are required at transport time.
3. Requests carry request/correlation ID, project/principal/source scope, protocol version, bounded page size/cursor and deadline/cancellation. Gateway obtains profile from authoritative project-scoped `ConnectionProfilePort.getById`; source generation is validated at request admission and before result publication.
4. Authentication credentials stay server-side; browser gets only opaque aliases. Define accepted auth modes, credential reference lifecycle, rotation, and rejection behavior without logging header/token values.
5. Freeze response byte and row limits, pagination termination semantics, timeout/concurrency defaults, redirect/compression policy and version mismatch behavior. Current helper assumes 1,000 rows/page and 2 MiB body based on D03 controls, subject to architect approval where not already frozen.
6. Diagnostics expose only fixed event/code plus approved correlation metadata. No URLs, credentials, cursor, headers, response bodies or provider error text.
7. Privacy labels and allowed source combinations must be frozen with fail-closed policy semantics before execution. Every request and batch carries the same authorized source scope; cross-project or incompatible privacy mixing is rejected before data access.

## Implemented proposal

`connectors/web_api/lib/src/api_request_policy.dart` builds a URL only from a configured alias and route ID, requires HTTPS, rejects userinfo/query/fragment/IP/local base hosts, blocks route traversal, bounds cursor/page size/response bytes, and returns fixed diagnostics. Pure helpers also test redirect origin and normalized base-path containment. It makes no DNS lookup or network request and is not SSRF-complete without transport IP filtering, connection pinning and redirect enforcement.


The file import JSON decoder currently materializes the complete object graph after its pre-scan. A document near the approved 250 MiB encoded cap may consume substantially more memory. Architect disposition is required for a streaming parser or separate runtime-memory budget; this draft does not lower the approved byte cap.
