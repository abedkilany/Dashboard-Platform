using System.IO;
using DashboardPlatform.Connectors.SqlServer.Host;
using Xunit;

namespace DashboardPlatform.Connectors.SqlServer.HostTests.Catalog;

public sealed class SqlServerCatalogIdentityCases
{
    [Fact]
    public void DatabaseIdentityIsSourceScopedAndRoundTripsNames()
    {
        const string source = "source/one";
        const string database = "North]wind 2026";
        var id = SqlServerCatalogIdentity.DatabaseId(source, database);

        Assert.Equal(database, SqlServerCatalogIdentity.ParseDatabaseId(id, source));
        Assert.Throws<InvalidDataException>(() =>
            SqlServerCatalogIdentity.ParseDatabaseId(id, "another-source"));
    }

    [Fact]
    public void IdentifierQuotingEscapesClosingBrackets()
    {
        Assert.Equal("[sales].[Order]]Items]", string.Join(".", new[]
        {
            SqlServerCatalogIdentity.QuoteIdentifier("sales"),
            SqlServerCatalogIdentity.QuoteIdentifier("Order]Items"),
        }));
    }

    [Fact]
    public void CursorIsBoundedAndRejectsMalformedValues()
    {
        var encoded = SqlServerCatalogIdentity.Cursor(250);

        Assert.Equal(250, SqlServerCatalogIdentity.ParseCursor(encoded));
        Assert.Throws<InvalidDataException>(() =>
            SqlServerCatalogIdentity.ParseCursor("../../"));
    }
}
