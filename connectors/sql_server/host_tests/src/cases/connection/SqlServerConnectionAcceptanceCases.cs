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
