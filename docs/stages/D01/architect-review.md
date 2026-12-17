# D01 independent architect review — 2026-12-17

Reviewed S02 head `546b485d1d04f1f95dc184437ef98f94ec1bff3c` and the original acceptance matrix. Source repairs through `e9e3e7b6d9f70495abb5c94e11edc142aa7a4d8a` are on draft PR #2; not on main. S02's analyzer exit 0 applies to S02's head only, not the new repairs.

## Direct architect repairs
- F004/F014: preserve selected database on profile create and replace. S01's existing test already asserts persistence; replacement test now also checks reopened changed database.
- F005/F118: key protected secret storage by provider AND project, not provider alone. A copied opaque reference in another project cannot read or delete the original project's secret. New v2 key namespace; deliberately no fallback to pre-release v1 unscoped keys. No deployed data migration is authorized; pre-release users must re-enter credentials if any old vault entries exist.
- F005/F014/F118: recheck persisted profile identity/revision/credential after vault read and after successful connect. Reject changed/removed/cancelled profile results; attempt bounded best-effort close of rejected session. New authored regression covers profile removal during connect. This is not a substitute for generation checks on every provider/query/cache use.
- Correct M transform grammar ownership to D04; D03 owns query serialization.
- F137: independent source review confirms SQL Server PBIDS 0.1 protocol/address/mode against Microsoft Learn: https://learn.microsoft.com/en-us/power-bi/connect-data/desktop-data-sources#pbids-files . Actual Desktop open validation remains Part B.

## Mandatory carry-forward gates (not scope reductions)
| Requirement | Owner | Required closure before acceptance of consuming stage |
| --- | --- | --- |
| F014/F118 session generation | D02 | Bind each live session and metadata request to project/profile/revision, check authoritative generation before and after provider work; reject stale/unknown generation even when notification or cleanup fails; expire/revoke sessions. Write race, cancellation, cross-project and reconnect tests. |
| F014/F118 query/cache | D03 | Enforce authoritative generation at query admission, each batch publication, cache key/read/write and invalidation; no stale result treated as live. Fail closed on unavailable current generation; test old session/result/cache and credential removal. |
| F014/F118 integration | D10 | Wire real invalidation and generation checks across connection, discovery, query, cache, refresh and UI; no bypass or placeholder success. Address durable orphaned-secret cleanup/retry and verify cancellation/error behavior. |
| F137 | Part B | Open generated SQL Server PBIDS in Power BI Desktop; confirm supported format and credential prompt; no credentials exported. |
| Dependency advisories | D01 gate / architect | 85 hosted locked dependencies. S02 reported scanner unavailable and OSV network blocked. Full resolved graph advisory check remains NOT CHECKED. Record exact scanner/feed and dated outcomes before release; do not claim cleared. |
| Shared contract extensions | D02/D03/D04/D08 | Freeze owner-specific schemas and versioned validation before runtime binding; coordinate shared API changes with architect, no direct inter-engine private imports. D04 owns M grammar. |

D01 is not accepted and W02 is not authorized by this note. Recheck current branch head, obtain fresh analyzer/format/diff evidence for the architect repair head without running tests/builds, independently review remaining security and contract gaps, then make an explicit stage decision. All authored tests remain NOT RUN. No main writes, no runtime/build/test execution performed in architect chat.
