# SQL Server Windows provider dependency evidence

The SQL Server host targets self-contained Windows x64 on .NET 10. The SDK
is pinned to 10.0.405 and the application runtime is pinned to 10.0.16.
The official Linux x64 SDK archive passed its published SHA-512 check before
dependency resolution. The resolved host graph is stored in
`connectors/sql_server/host/packages.lock.json`.

## Resolution and advisory checks

From `connectors/sql_server/host`, the following dependency-only commands succeeded.

    dotnet restore SqlServerHost.csproj --runtime win-x64 --force-evaluate
    dotnet restore SqlServerHost.csproj --runtime win-x64 --locked-mode
    dotnet list SqlServerHost.csproj package --include-transitive --vulnerable --format json

The initial restore identified transitive `Microsoft.Bcl.Cryptography` 10.0.15
under [GHSA-jhxf-6qff-p2jg](https://github.com/advisories/GHSA-jhxf-6qff-p2jg).
The host now requests its first patched .NET 10 version, 10.0.16, explicitly.
The locked restore emitted no advisory warnings. The NuGet report returned no
affected packages for the locked host project on 2026-12-20.

## Runtime, native assets, and notices

| Package | Resolved version | Recorded license or asset |
| --- | --- | --- |
| Microsoft.Data.SqlClient | 8.0.0 | MIT; managed SQL Server provider |
| Microsoft.Bcl.Cryptography | 10.0.16 | MIT; patched host dependency |
| Microsoft.Data.SqlClient.SNI.runtime | 8.0.0 | Microsoft Software License Terms; archive contains win-x64 native SNI library |
| Microsoft.NETCore.App.Runtime.win-x64 | 10.0.16 | MIT metadata; runtime pack |
| Microsoft.NETCore.App.Host.win-x64 | 10.0.16 | MIT metadata; Windows app host pack |
| Microsoft.AspNetCore.App.Runtime.win-x64 | 10.0.16 | MIT metadata; SDK-resolved runtime pack |

The remaining resolved NuGet package manifests declare MIT. Third-party notice
files inside SDK/runtime/provider packages still apply to the eventual
distribution, and the SNI license conditions must be handled in the Windows
installer notice set. Package hashes for the managed resolved graph appear in
the lockfile. The three Windows SDK pack versions are pinned by the project and
were observed in the restore asset manifest.

Restore verified the dependency inputs. Windows publish output, install
layout, executable signing, Visual C++ prerequisites, license notice
assembly, and clean-machine launch still require a built Windows artifact and
Part B validation. This session did not publish, build, or launch the host.

## Relational snapshot host

The separate Windows x64 snapshot host pins the same SDK and runtime. Its
resolved dependency graph is stored in
`connectors/relational_host/host/packages.lock.json`. Windows RID locked
restore and package advisory listing succeeded. The advisory report returned
no affected packages on 2026-12-20.

| Package | Resolved version | Distribution evidence |
| --- | --- | --- |
| Npgsql | 11.0.0 | PostgreSQL License in NuGet metadata |
| MySqlConnector | 3.0.0 | MIT in NuGet metadata. The host also uses this driver for MariaDB. |
| Oracle.ManagedDataAccess.Core | 23.26.401 | Oracle terms in the package's `LICENSE.txt`. Review applicable redistribution terms and assemble notices before including this driver in a release. |

Static analyzer commands for both native projects used
`dotnet format analyzers <project> --no-restore --verify-no-changes --severity warn`.
Package resolution and source analysis took place on Linux. Clean Windows
distribution and connection behavior remain to be verified in Part B.

The Oracle 23.26.401 package includes the Oracle Free Distribution, Hosting,
and Use Terms and Conditions. The package text permits redistribution of the
unmodified program under its terms. It requires the license copy with the
distribution, preservation of markings and notices, and no separate fee for
the Oracle program. Document the packaging method and confirm each condition
against the actual distribution. Keep the unmodified Oracle assembly and its
required notices together in the proposed installer for the distribution
review. The source lock and Linux restore establish the version for this
review without any claim of Windows installer approval.
