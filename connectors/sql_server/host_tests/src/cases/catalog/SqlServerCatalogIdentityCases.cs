using DashboardPlatform.Connectors.SqlServer.Host;
using System.Text.Json;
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
    public void CatalogCursorIsOpaqueAndBoundToSessionGenerationScopeAndSnapshot()
    {
        using var document = JsonDocument.Parse("""
            {"projectId":"project-1","profileId":"profile-1",
             "incarnationId":"0123456789abcdef0123456789abcdef",
             "profileRevision":3,"sourceId":"source-1"}
            """);
        var generation = document.RootElement;
        var cursor = SqlServerCatalogCursorRegistry.Create(
            "session-1", generation, "schema", "database-1", "sha256:catalog", 25, 50);

        Assert.NotEqual("MjU", cursor);
        Assert.True(SqlServerCatalogCursorRegistry.TryResolve(
            cursor, "session-1", generation, "schema", "database-1",
            "sha256:catalog", 50, out var offset));
        Assert.Equal(25, offset);
        Assert.False(SqlServerCatalogCursorRegistry.TryResolve(
            cursor, "session-2", generation, "schema", "database-1",
            "sha256:catalog", 50, out _));
        Assert.False(SqlServerCatalogCursorRegistry.TryResolve(
            cursor, "session-1", generation, "schema", "database-2",
            "sha256:catalog", 50, out _));
        Assert.False(SqlServerCatalogCursorRegistry.TryResolve(
            cursor, "session-1", generation, "schema", "database-1",
            "sha256:changed", 50, out _));
        Assert.False(SqlServerCatalogCursorRegistry.TryResolve(
            cursor, "session-1", generation, "listDatabases", "database-1",
            "sha256:catalog", 50, out _));
        Assert.False(SqlServerCatalogCursorRegistry.TryResolve(
            cursor, "session-1", generation, "schema", "database-1",
            "sha256:catalog", 25, out _));
        using var changedGenerationDocument = JsonDocument.Parse("""
            {"projectId":"project-1","profileId":"profile-1",
             "incarnationId":"0123456789abcdef0123456789abcdef",
             "profileRevision":4,"sourceId":"source-1"}
            """);
        Assert.False(SqlServerCatalogCursorRegistry.TryResolve(
            cursor, "session-1", changedGenerationDocument.RootElement,
            "schema", "database-1", "sha256:catalog", 50, out _));
        Assert.False(SqlServerCatalogCursorRegistry.TryResolve(
            "MjU", "session-1", generation, "schema", "database-1",
            "sha256:catalog", 50, out _));
    }

    [Fact]
    public void CatalogTypeMappingPreservesUnsupportedProviderTypes()
    {
        Assert.Equal("integer", SqlServerCatalogReader.LogicalType("INT"));
        Assert.Equal("decimal", SqlServerCatalogReader.LogicalType("numeric"));
        Assert.Equal("decimal", SqlServerCatalogReader.LogicalType("money"));
        Assert.Equal("date", SqlServerCatalogReader.LogicalType("date"));
        Assert.Equal("time", SqlServerCatalogReader.LogicalType("time"));
        Assert.Equal("text", SqlServerCatalogReader.LogicalType(" uniqueidentifier "));
        Assert.Equal("binary", SqlServerCatalogReader.LogicalType("rowversion"));
        Assert.Equal("unsupported:float", SqlServerCatalogReader.LogicalType("float"));
        Assert.Equal("unsupported:real", SqlServerCatalogReader.LogicalType("real"));
        Assert.Equal("unsupported:hierarchyid", SqlServerCatalogReader.LogicalType("hierarchyid"));
    }
}
