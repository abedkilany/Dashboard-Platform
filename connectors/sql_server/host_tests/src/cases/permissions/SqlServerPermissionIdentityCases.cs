using System.IO;
using DashboardPlatform.Connectors.SqlServer.Host;
using Xunit;

namespace DashboardPlatform.Connectors.SqlServer.HostTests.Permissions;

public sealed class SqlServerPermissionIdentityCases
{
    [Fact]
    public void TableIdentityIsDecodedOnlyForItsOwningSource()
    {
        const string source = "source/one";
        var table = SqlServerCatalogIdentity.ObjectId(
            source, "Sales]Archive", "regional west", "Orders:2026");

        Assert.Equal(new[] { "Sales]Archive", "regional west", "Orders:2026" },
            SqlServerPermissionHostHandler.ParseObjectId(table, source));
        Assert.Throws<InvalidDataException>(() =>
            SqlServerPermissionHostHandler.ParseObjectId(table, "other-source"));
    }

    [Theory]
    [InlineData("sqlserver:v1:object:bogus:bm90LWRhdGFiYXNl:c2FsZXM:b3JkZXJz")]
    [InlineData("sqlserver:v1:object:c291cmNl:bWQ:c2FsZXM:b3JkZXJz:extra")]
    [InlineData("sqlserver:v1:object:c291cmNl:../:c2FsZXM:b3JkZXJz")]
    public void MalformedOrCrossScopeTableIdsAreRejected(string tableId)
    {
        Assert.Throws<InvalidDataException>(() =>
            SqlServerPermissionHostHandler.ParseObjectId(tableId, "source"));
    }
}
