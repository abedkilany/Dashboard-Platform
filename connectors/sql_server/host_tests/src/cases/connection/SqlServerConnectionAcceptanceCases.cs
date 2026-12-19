using System.Text;
using System.Text.Json;
using DashboardPlatform.Connectors.SqlServer.Host;

namespace DashboardPlatform.Connectors.SqlServer.HostTests.Cases.Connection;

/// <summary>
/// AC-F001/F002 test cases for a future controlled SQL Server fixture runner.
/// The host test project/entry point are architect-reserved; these cases are
/// deliberately source-only until that runner and fixture matrix are frozen.
/// </summary>
internal static class SqlServerConnectionAcceptanceCases
{
    internal static void ExecuteV2_ScanProject_FrameIsAcceptedBeforeProviderIo()
    {
        using var request = ExecuteRequest();
        HostPayloadValidator.ValidateRequest(request.RootElement);
    }

    internal static void ExecuteV2_MissingConnectorSessionId_IsRejected()
    {
        using var request = ExecuteRequest(includeSessionId: false);
        RequireThrows(() => HostPayloadValidator.ValidateRequest(request.RootElement));
    }

    internal static void ExecuteV2_NullFilterCompilesToParameterizedRead()
    {
        using var request = ExecuteRequest(filterAst: true);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", new[] { column }, new[] { column });
        Require(compiled.CommandText.Contains("[Amount] IS NULL", StringComparison.Ordinal));
        Require(compiled.Parameters.Count == 0);
    }

    internal static void ExecuteV2_EqualityFilterUsesTypedBoundParameter()
    {
        using var request = ExecuteRequest(filterAst: true, parameterFilter: true);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", new[] { column }, new[] { column });
        Require(compiled.CommandText.Contains("[Amount] = @p0", StringComparison.Ordinal));
        Require(compiled.Parameters.Count == 1 && Convert.ToInt32(compiled.Parameters[0].Value) == 42);
    }

    internal static void ExecuteV2_CountRowsAggregateHasIntegerOutput()
    {
        using var request = ExecuteRequest(aggregateAst: true);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.CommandText.Contains("COUNT_BIG(*)", StringComparison.Ordinal));
        Require(compiled.Outputs.Count == 1 && compiled.Outputs[0].LogicalType == "integer");
        Require(!compiled.Outputs[0].Nullable);
    }

    internal static void ExecuteV2_GroupedAggregatePreservesGroupAndMeasureOutputs()
    {
        using var request = ExecuteRequest(aggregateAst: true, groupedAggregate: true);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.CommandText.Contains("GROUP BY [Amount]", StringComparison.Ordinal));
        var expectedGroup = request.RootElement.GetProperty("payload").GetProperty("ast")
            .GetProperty("groups")[0].GetString();
        Require(compiled.Outputs.Count == 2 && compiled.Outputs[0].Id == expectedGroup);
        Require(compiled.Outputs[1].LogicalType == "integer" && !compiled.Outputs[1].Nullable);
    }

    internal static void ExecuteV2_SumAggregatePreservesNullableOutput()
    {
        using var request = ExecuteRequest(aggregateAst: true, aggregateFunction: "sum");
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.CommandText.Contains("SUM(CONVERT(bigint, [Amount]))", StringComparison.Ordinal));
        Require(compiled.Outputs.Single().LogicalType == "integer" && compiled.Outputs.Single().Nullable);
    }

    internal static void ExecuteV2_IntegerAverageWidensToExactDecimal()
    {
        using var request = ExecuteRequest(aggregateAst: true, aggregateFunction: "average");
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.CommandText.Contains("AVG(CONVERT(decimal(38,0), [Amount]))", StringComparison.Ordinal));
        Require(compiled.Outputs.Single().LogicalType == "decimal" && compiled.Outputs.Single().Nullable);
    }

    internal static void ExecuteV2_AggregateSupportsExplicitOutputSortAndLimit()
    {
        using var request = ExecuteRequest(aggregateAst: true, aggregateOuterSort: true);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.CommandText.Contains("ORDER BY CASE WHEN COUNT_BIG(*) IS NULL THEN 1 ELSE 0 END ASC, COUNT_BIG(*) ASC", StringComparison.Ordinal));
    }

    internal static void ExecuteV2_UngroupedAggregateAndExplicitLimitAreComplete()
    {
        using var request = ExecuteRequest(aggregateAst: true, aggregateOuterLimit: true);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.Limit == 5 && !compiled.LimitIsPlanCap);
    }

    internal static void ExecuteV2_ExplicitLimitAbovePlanCapDoesNotProveCompleteness()
    {
        using var request = ExecuteRequest(aggregateAst: true, groupedAggregate: true,
            aggregateOuterLimit: true, aggregateOuterLimitCount: 20, planLimit: 5, pageLimit: 5);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.Limit == 5 && compiled.LimitIsPlanCap);
    }

    internal static void ExecuteV2_ExplicitLimitAtPlanCapProvesCompleteness()
    {
        using var request = ExecuteRequest(aggregateAst: true, groupedAggregate: true,
            aggregateOuterLimit: true, aggregateOuterLimitCount: 5, planLimit: 5, pageLimit: 5);
        var parsed = SqlServerExecuteRequestParser.ReadRequest("execute-request", request.RootElement);
        var column = new SqlServerCatalogColumn("Amount", "int", true, 10, 0, 0);
        var compiled = SqlServerQuerySqlBuilder.Compile(
            parsed, "FixtureDb", "dbo", "Orders", Array.Empty<SqlServerCatalogColumn>(), new[] { column });
        Require(compiled.Limit == 5 && !compiled.LimitIsPlanCap);
    }

    internal static void ExecuteV2_ProjectionMustMatchAst()
    {
        using var request = ExecuteRequest(mismatchProjection: true);
        RequireThrows(() => HostPayloadValidator.ValidateRequest(request.RootElement));
    }

    internal static void ExecuteV2_PreviewCannotExceedAuthorizedPage()
    {
        using var request = ExecuteRequest(operation: "preview.read", planLimit: 10, pageLimit: 5);
        RequireThrows(() => HostPayloadValidator.ValidateRequest(request.RootElement));
    }

    internal static void ExecuteV2_RequestCorrelationMustMatchDispatcher()
    {
        using var request = ExecuteRequest();
        RequireThrows(() => SqlServerExecuteRequestParser.ReadRequest(
            "different-request", request.RootElement));
    }

    internal static async Task ExecuteV2_UnboundCursorGetsTypedFailure()
    {
        using var request = ExecuteRequest(cursor: "caller-cursor");
        var result = await new SqlServerExecuteHostHandler().ExecuteAsync(
            "execute-request", request.RootElement, CancellationToken.None);
        using var response = JsonDocument.Parse(JsonSerializer.Serialize(result));
        Require(!response.RootElement.GetProperty("ok").GetBoolean());
        Require(response.RootElement.GetProperty("error").GetProperty("code").GetString()
            == "session_unknown");
    }

    internal static void ExecuteV2_CursorIsOneUseAndBoundToGenerationAndPlan()
    {
        var generation = new SqlServerHostGeneration("p", "profile", new string('a', 32), 1, "source");
        IReadOnlyList<IReadOnlyList<object?>> rows = new[]
        {
            (IReadOnlyList<object?>)new object?[] { new Dictionary<string, object?> { ["kind"] = "null" } },
        };
        var token = SqlServerQueryCursorRegistry.Issue("session", generation, "plan", "scope", rows, 0, true);
        Require(token is not null);
        Require(!SqlServerQueryCursorRegistry.TryConsume(token!, "session", generation, "other-plan", "scope", out _, out _, out _));
        Require(SqlServerQueryCursorRegistry.TryConsume(token!, "session", generation, "plan", "scope", out var restored, out var offset, out var limitReached));
        Require(restored.Count == 1 && offset == 0 && limitReached);
        Require(!SqlServerQueryCursorRegistry.TryConsume(token!, "session", generation, "plan", "scope", out _, out _, out _));
    }

    internal static async Task F001_LocalSqlPasswordValid_ReturnsScopedIdentity(
        SqlServerConnectionHostHandler handler,
        IControlledSqlServerFixture fixture,
        CancellationToken cancellationToken)
    {
        var response = await Connect(handler, fixture.LocalSqlPasswordRequest(), cancellationToken);
        RequireSuccess(response);
        var identity = response.GetProperty("payload").GetProperty("identityScope");
        Require(identity.GetProperty("kind").GetString() == "sql_server_login");
        Require(identity.GetProperty("principal").GetString() == fixture.ExpectedPrincipal);
        await Close(handler, response, fixture.LocalSqlPasswordRequest().GetProperty("generation"));
    }

    internal static async Task F001_InvalidPassword_ReturnsRedactedDenial(
        SqlServerConnectionHostHandler handler,
        IControlledSqlServerFixture fixture,
        CancellationToken cancellationToken)
    {
        var request = fixture.LocalInvalidPasswordRequest();
        var response = await Connect(handler, request, cancellationToken);
        Require(response.GetProperty("ok").GetBoolean() == false);
        Require(response.GetProperty("error").GetProperty("code").GetString() == "authentication_denied");
        Require(!response.GetRawText().Contains(fixture.InvalidPassword, StringComparison.Ordinal));
    }

    internal static async Task F002_RemoteTrustedTls_ReturnsSession(
        SqlServerConnectionHostHandler handler,
        IControlledSqlServerFixture fixture,
        CancellationToken cancellationToken)
    {
        var request = fixture.RemoteTrustedTlsRequest();
        var response = await Connect(handler, request, cancellationToken);
        RequireSuccess(response);
        await Close(handler, response, request.GetProperty("generation"));
    }

    internal static async Task F002_RemoteInvalidCertificate_FailsClosed(
        SqlServerConnectionHostHandler handler,
        IControlledSqlServerFixture fixture,
        CancellationToken cancellationToken)
    {
        var request = fixture.RemoteInvalidCertificateRequest();
        var response = await Connect(handler, request, cancellationToken);
        Require(response.GetProperty("ok").GetBoolean() == false);
        var error = response.GetProperty("error");
        Require(error.GetProperty("code").GetString() is "provider_unavailable" or "tls_validation_failed");
        Require(!error.TryGetProperty("message", out _));
        Require(!response.GetRawText().Contains(fixture.Password, StringComparison.Ordinal));
    }

    internal static async Task F112_MalformedScopedPin_FailsBeforeNetworkIo(
        SqlServerConnectionHostHandler handler,
        IControlledSqlServerFixture fixture,
        CancellationToken cancellationToken)
    {
        var trustedRequest = fixture.RemoteTrustedTlsRequest();
        var generation = trustedRequest.GetProperty("generation").Clone();
        var request = JsonDocument.Parse(JsonSerializer.Serialize(new
        {
            protocolVersion = 1,
            requestId = "tls-pin-invalid-fixture",
            operation = "connect",
            generation,
            payload = new
            {
                host = "localhost",
                port = 1433,
                database = (string?)null,
                authMode = "sqlPassword",
                username = fixture.ExpectedPrincipal,
                credentialBytesBase64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(fixture.Password)),
                encrypt = true,
                trustServerCertificate = false,
                certificatePin = new
                {
                    consentId = "fixture-consent",
                    sha256 = new string('0', 64),
                    certificateDerBase64 = Convert.ToBase64String(new byte[] { 0x30, 0x00 }),
                    expiresAt = DateTimeOffset.UtcNow.AddMinutes(1).ToString("O"),
                },
            },
        }));
        using (request)
        {
            var response = await Connect(handler, request.RootElement, cancellationToken);
            Require(!response.GetProperty("ok").GetBoolean());
            Require(response.GetProperty("error").GetProperty("code").GetString() == "tls_consent_invalid");
            Require(!response.GetRawText().Contains(fixture.Password, StringComparison.Ordinal));
        }
    }

    private static async Task<JsonElement> Connect(
        SqlServerConnectionHostHandler handler,
        JsonElement request,
        CancellationToken cancellationToken)
    {
        var requestId = request.GetProperty("requestId").GetString()!;
        var response = await handler.ConnectAsync(requestId, request, cancellationToken);
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(response));
        return document.RootElement.Clone();
    }

    private static async Task Close(
        SqlServerConnectionHostHandler handler,
        JsonElement connectResponse,
        JsonElement generation)
    {
        var requestId = "close-fixture-session";
        using var envelope = JsonDocument.Parse(JsonSerializer.Serialize(new
        {
            protocolVersion = 1,
            requestId,
            operation = "close",
            generation,
            payload = new { sessionId = connectResponse.GetProperty("payload").GetProperty("sessionId").GetString() },
        }));
        var result = await handler.CloseAsync(requestId, envelope.RootElement);
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(result));
        Require(document.RootElement.GetProperty("ok").GetBoolean());
    }

    private static void RequireSuccess(JsonElement response) =>
        Require(response.GetProperty("ok").GetBoolean());

    private static void Require(bool condition)
    {
        if (!condition) throw new InvalidOperationException("SQL Server connection acceptance assertion failed.");
    }

    private static JsonDocument ExecuteRequest(
        bool includeSessionId = true,
        bool filterAst = false,
        bool mismatchProjection = false,
        string? cursor = null,
        string operation = "query.read",
        int planLimit = 10,
        int pageLimit = 10,
        bool parameterFilter = false,
        bool aggregateAst = false,
        string aggregateFunction = "countRows",
        bool groupedAggregate = false,
        bool aggregateOuterSort = false,
        bool aggregateOuterLimit = false,
        int aggregateOuterLimitCount = 5)
    {
        const string sourceId = "sql_server:fixture-project:fixture-profile:0123456789abcdef0123456789abcdef";
        var tableId = ObjectId(sourceId, "FixtureDb", "dbo", "Orders");
        var columnId = ColumnId(tableId, "Amount");
        var now = DateTimeOffset.UtcNow;
        var fields = aggregateAst
            ? new Dictionary<string, object?>
            {
                ["op"] = "aggregate",
                ["input"] = new { op = "scan", tableId },
                ["groups"] = groupedAggregate ? new[] { columnId } : Array.Empty<string>(),
                ["measures"] = new object[] { aggregateFunction == "countRows"
                    ? (object)new { fn = "countRows", alias = "RowCount" }
                    : new { fn = aggregateFunction, columnId, alias = "RowCount" } },
            }
            : filterAst
            ? new Dictionary<string, object?>
            {
                ["op"] = "filter",
                ["input"] = new { op = "scan", tableId },
                ["predicate"] = parameterFilter
                    ? new Dictionary<string, object?> { ["op"] = "eq", ["columnId"] = columnId, ["parameter"] = "p1" }
                    : new Dictionary<string, object?> { ["op"] = "isNull", ["columnId"] = columnId },
            }
            : new Dictionary<string, object?>
            {
                ["op"] = "project",
                ["input"] = new { op = "scan", tableId },
                ["columns"] = new[] { columnId },
            };
        if (aggregateAst && aggregateOuterSort)
            fields = new Dictionary<string, object?>
            {
                ["op"] = "sort",
                ["input"] = fields,
                ["keys"] = new[] { new { columnId = "RowCount", ascending = true, nullsFirst = false } },
            };
        if (aggregateAst && aggregateOuterLimit)
            fields = new Dictionary<string, object?>
            {
                ["op"] = "limit",
                ["input"] = fields,
                ["count"] = aggregateOuterLimitCount,
            };
        var payload = new Dictionary<string, object?>
        {
            ["planVersion"] = 2,
            ["planId"] = "fixture-plan",
            ["modelRevision"] = 1,
            ["schema"] = new
            {
                databaseId = DatabaseId(sourceId, "FixtureDb"),
                revision = 1,
                fingerprint = "sha256:" + new string('a', 64),
            },
            ["ast"] = fields,
            ["parameters"] = parameterFilter
                ? new object[] { new { name = "p1", value = new { kind = "integer", value = "42" } } }
                : Array.Empty<object>(),
            ["projection"] = aggregateAst
                ? groupedAggregate ? new[] { columnId, "RowCount" } : new[] { "RowCount" }
                : mismatchProjection ? new[] { ColumnId(tableId, "Other") } : new[] { columnId },
            ["order"] = aggregateOuterSort
                ? new object[] { new { columnId = "RowCount", ascending = true } }
                : Array.Empty<object>(),
            ["limit"] = planLimit,
            ["budget"] = new { maxRows = 10, maxBytes = 900_000, timeoutMs = 30_000 },
            ["deadlineUtc"] = now.AddSeconds(20).ToString("O"),
            ["grantScopes"] = new[]
            {
                new
                {
                    resource = new { kind = "table", id = tableId },
                    operations = new[] { operation },
                    policyRevision = 1,
                    grantRevision = 1,
                },
            },
            ["page"] = new { limit = pageLimit, cursor },
        };
        if (includeSessionId) payload["sessionId"] = "fixture-session";
        return JsonDocument.Parse(JsonSerializer.Serialize(new
        {
            protocolVersion = 1,
            requestId = "execute-request",
            operation = "execute",
            generation = new
            {
                projectId = "fixture-project",
                profileId = "fixture-profile",
                incarnationId = "0123456789abcdef0123456789abcdef",
                profileRevision = 1,
                sourceId,
            },
            payload,
        }));
    }

    private static string DatabaseId(string source, string database) =>
        $"sqlserver:v1:database:{Part(source)}:{Part(database)}";

    private static string ObjectId(string source, string database, string schema, string name) =>
        $"sqlserver:v1:object:{Part(source)}:{Part(database)}:{Part(schema)}:{Part(name)}";

    private static string ColumnId(string table, string name) =>
        $"sqlserver:v1:column:{Part(table)}:{Part(name)}";

    private static string Part(string value) =>
        Convert.ToBase64String(Encoding.UTF8.GetBytes(value)).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    private static void RequireThrows(Action action)
    {
        try
        {
            action();
        }
        catch (Exception)
        {
            return;
        }
        throw new InvalidOperationException("SQL Server execute validation assertion failed.");
    }
}

/// <summary>Fixture port populated only by an isolated, controlled test server.</summary>
internal interface IControlledSqlServerFixture
{
    string ExpectedPrincipal { get; }
    string Password { get; }
    string InvalidPassword { get; }
    JsonElement LocalSqlPasswordRequest();
    JsonElement LocalInvalidPasswordRequest();
    JsonElement RemoteTrustedTlsRequest();
    JsonElement RemoteInvalidCertificateRequest();
}
