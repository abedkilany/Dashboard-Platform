# D02/S03 W3 — TLS authority and native dependency evidence

Checked 2026-12-18 UTC from the S03 composite baseline. This is source and
metadata evidence only. Tests were authored but **NOT RUN**; no dependency was
restored, resolved, installed, built, or executed.

## TLS consent/audit seam

`SqlServerTlsConsentAuthority` implements the existing public
`TlsCertificateConsentPort` unchanged. It accepts a one-use decision only from
an injected trusted `SqlServerTlsConsentDecisionPort`, verifies the exact
project/profile/incarnation/revision, SQL Server source generation, endpoint,
SQL login, expiry, reason-code shape, and one-attempt consent ID, then awaits
`SqlServerTlsConsentAuditPort.recordUse` before returning the pin. Audit failure,
unknown consent, replay, mismatch, expiry, cancellation, or exceptions return a
generic denied result. A bounded replay set fails closed at capacity. Audit
events omit certificate DER and credentials; they include the fingerprint and
scoped connection metadata. The host remains responsible for comparing the
presented certificate to the approved DER/fingerprint and retaining
`TrustServerCertificate=false`.

The W3 grant does not contain a production consent source, durable audit sink,
UI, or app/bootstrap files. No such implementation is claimed here. Until an
architect-owned composition injects trusted implementations, certificate
exceptions remain disabled. No blanket trust, trust-on-first-use, or persistent
consent was added.

Authored source cases cover an audited valid pin, audit false/throw,
expired/stale generation, endpoint/principal mismatch, replay, cancellation
before decision, and cancellation during audit. They remain **NOT RUN**.

## Microsoft.Data.SqlClient 8.0.0

Read-only official metadata retrieval on 2026-12-18 UTC:

| Item | Evidence | Status |
|---|---|---|
| Direct package | `Microsoft.Data.SqlClient` **8.0.0** in `connectors/sql_server/host/SqlServerHost.csproj`. Official NuGet nuspec: https://api.nuget.org/v3-flatcontainer/microsoft.data.sqlclient/8.0.0/microsoft.data.sqlclient.nuspec ; package page: https://www.nuget.org/packages/Microsoft.Data.SqlClient/8.0.0 | Nuspec identifies Microsoft as author, MIT license expression and license acceptance requirement; repository commit `4523605a9eaebd1f21ba222df5fd2a172e86ee89`. Candidate only; no legal/redistribution clearance claimed. |
| .NET 10 dependency declarations | Same nuspec's `net10.0` group declares Microsoft.Bcl.Cryptography 10.0.15; SqlClient Extensions.Abstractions and Internal.Logging `[8.0.0,9.0.0)`; SqlClient.SNI.runtime `[8.0.0,9.0.0)`; Microsoft.Extensions.Caching.Memory 10.0.15 (compile excluded); Microsoft.SqlServer.Server `[1.0.0,2.0.0)`; ConfigurationManager, Cryptography.Pkcs, and RateLimiting 10.0.15. | Declared metadata only. Exact transitive versions, package hashes, notices, and licenses are **UNRESOLVED** because no restore/lock generation was authorized. |
| Advisory feed | Official NuGet vulnerability index: https://api.nuget.org/v3/vulnerabilities/index.json . At retrieval it pointed to base `2026.12.12.05.31.20` and update `2026.12.18.09.23.42`; official base: https://api.nuget.org/v3-vulnerabilities/2026.12.12.05.31.20/vulnerability.base.json ; update: https://api.nuget.org/v3-vulnerabilities/2026.12.12.05.31.20/2026.12.18.09.23.42/vulnerability.update.json | Base metadata lists SqlClient advisories only for ranges ending below 5.1.3; the current update document was empty. No listed direct-version advisory for 8.0.0 in this snapshot. This is not a transitive-graph scan, a future guarantee, or a security clearance. |
| Windows RID | Current host project declares `TargetFramework=net10.0`, `RuntimeIdentifier=win-x64`, `SelfContained=true`, single-file publish and native-library extraction. SqlClient's `net10.0` metadata declares the RID-bearing `Microsoft.Data.SqlClient.SNI.runtime` dependency. | Configuration intent only. There is no restored asset graph, RID asset inventory, publish, binary hash, clean Windows launch, or architecture/package closure. **RID closure UNRESOLVED.** |

No project/package reference, version, manifest, or lockfile was changed. Further
work requires the authorized dependency-resolution and static/native review
gate; no package substitution is proposed.
