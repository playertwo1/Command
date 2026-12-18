using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Threading.Tasks;
using Command.Auth;
using Command.Controllers;
using Command.Lib;
using Command.Services;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using Moq;
using Xunit;

namespace Command.Tests
{
    public sealed class ControlPairingSecurityTests
    {
        [Fact]
        public void Ticket_ExpiraEmDoisMinutos()
        {
            var clock = new TestClock(DateTimeOffset.UtcNow);
            var tickets = new ControlPairingTicketStore(clock);
            var ticket = tickets.Issue();

            clock.Advance(TimeSpan.FromMinutes(2));

            Assert.False(tickets.TryConsume(ticket));
            Assert.False(tickets.TryConsume(ticket));
        }

        [Fact]
        public void Ticket_SoPodeSerConsumidoUmaVez()
        {
            var tickets = new ControlPairingTicketStore();
            var ticket = tickets.Issue();

            Assert.True(tickets.TryConsume(ticket));
            Assert.False(tickets.TryConsume(ticket));
            Assert.False(tickets.TryConsume("ticket-desconhecido"));
            Assert.False(tickets.TryConsume(new string('x', 129)));
        }

        [Fact]
        public void Credencial_AutenticaPorHash_eRevogacaoFalhaFechado()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var store = new PairedDeviceCredentialStore(path);
                var issued = store.Create();

                Assert.True(store.TryAuthenticate(issued.Credential, out var device));
                Assert.Equal(issued.DeviceId, device!.DeviceId);
                Assert.Equal("FullControl", device.Role);
                Assert.False(store.TryAuthenticate("unknown", out _));
                Assert.False(store.TryAuthenticate(new string('x', 129), out _));
                Assert.False(File.ReadAllText(path).Contains(issued.Credential, StringComparison.Ordinal));

                Assert.True(store.Revoke(issued.DeviceId));
                Assert.False(store.TryAuthenticate(issued.Credential, out _));
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void PersistenciaProtegidaContemHashEmVezDaCredencial()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var issued = new PairedDeviceCredentialStore(path).Create();
                var wrapped = File.ReadAllText(path);
                Assert.True(SecretFile.TryUnwrap(wrapped, out var plain));
                Assert.DoesNotContain(issued.Credential, plain, StringComparison.Ordinal);
                Assert.Contains(Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
                    System.Text.Encoding.UTF8.GetBytes(issued.Credential))).ToLowerInvariant(), plain);
                Assert.NotNull(JsonSerializer.Deserialize<DeviceCredentialRecord[]>(plain));
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void UnifiedPairingUri_ContemPortasHttpEHttpsSemApiKey()
        {
            var pin = new string('a', 64);
            var uri = PairingInfo.BuildControlUri("192.168.1.42", "ticket-abc-1234567890123456", pin);

            Assert.StartsWith("command://control-pair?", uri);
            Assert.Contains("ip=192.168.1.42", uri);
            Assert.Contains($"httpPort={PairingInfo.Port}", uri);
            Assert.Contains($"port={PairingInfo.ControlPort}", uri);
            Assert.Contains("ticket=ticket-abc-1234567890123456", uri);
            Assert.Contains($"pin={pin}", uri);
            Assert.DoesNotContain("key=", uri, StringComparison.OrdinalIgnoreCase);
            Assert.DoesNotContain(ApiKeyProvider.GetKey(), uri, StringComparison.Ordinal);
        }

        [Fact]
        public void PairingController_ExchangeSobreHttpsDevolveApiKeyDeviceIdECredencial()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var clock = new TestClock(DateTimeOffset.UtcNow);
                var tickets = new ControlPairingTicketStore(clock);
                var credentials = new PairedDeviceCredentialStore(path);
                var controller = new PairingController(tickets, credentials, () => "expected-api-key-123")
                {
                    ControllerContext = new ControllerContext
                    {
                        HttpContext = new DefaultHttpContext
                        {
                            Request = { Scheme = "https" }
                        }
                    }
                };

                var ticket = tickets.Issue();
                var result = controller.Exchange(new ExchangeControlTicketRequest(ticket));

                var ok = Assert.IsType<OkObjectResult>(result.Result);
                var payload = Assert.IsType<ExchangeControlTicketResponse>(ok.Value);
                Assert.False(string.IsNullOrWhiteSpace(payload.DeviceId));
                Assert.False(string.IsNullOrWhiteSpace(payload.Credential));
                Assert.Equal("expected-api-key-123", payload.ApiKey);
                Assert.True(credentials.HasPairedDevices());

                // Ticket de uso único falha fechado na segunda tentativa.
                var replay = controller.Exchange(new ExchangeControlTicketRequest(ticket));
                Assert.IsType<UnauthorizedResult>(replay.Result);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void PairingController_ExchangeSobreHttpRetorna403()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var tickets = new ControlPairingTicketStore();
                var credentials = new PairedDeviceCredentialStore(path);
                var controller = new PairingController(tickets, credentials, () => "expected-api-key-123")
                {
                    ControllerContext = new ControllerContext
                    {
                        HttpContext = new DefaultHttpContext
                        {
                            Request = { Scheme = "http" }
                        }
                    }
                };

                var ticket = tickets.Issue();
                var result = controller.Exchange(new ExchangeControlTicketRequest(ticket));

                var status = Assert.IsType<StatusCodeResult>(result.Result);
                Assert.Equal(403, status.StatusCode);
                Assert.False(credentials.HasPairedDevices());
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void FirstRunAutoOpen_AbreSomenteNoPrimeiroUsoSemDispositivosPareados()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var store = new PairedDeviceCredentialStore(path);
                Assert.False(store.HasPairedDevices());
                Assert.True(frmPrincipal.ShouldAutoOpenPairing(firstRunAfterInstall: true, store));
                Assert.False(frmPrincipal.ShouldAutoOpenPairing(firstRunAfterInstall: false, store));

                var created = store.Create();
                Assert.True(store.HasPairedDevices());
                Assert.False(frmPrincipal.ShouldAutoOpenPairing(firstRunAfterInstall: true, store));

                Assert.True(store.Revoke(created.DeviceId));
                Assert.False(store.HasPairedDevices());
                Assert.True(frmPrincipal.ShouldAutoOpenPairing(firstRunAfterInstall: true, store));
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void CountdownStatus_FormataTempoRestanteEExpiracao()
        {
            var originalCulture = CultureInfo.CurrentUICulture;
            try
            {
                CultureInfo.CurrentUICulture = new CultureInfo("pt-BR");
                var (activeText, activeExpired) = frmPairing.FormatCountdownStatus(TimeSpan.FromSeconds(120));
                Assert.False(activeExpired);
                Assert.Contains("02:00", activeText);

                var (tickText, tickExpired) = frmPairing.FormatCountdownStatus(TimeSpan.FromSeconds(65));
                Assert.False(tickExpired);
                Assert.Contains("01:05", tickText);

                var (expiredPt, isExpiredPt) = frmPairing.FormatCountdownStatus(TimeSpan.Zero);
                Assert.True(isExpiredPt);
                Assert.Contains("expirado", expiredPt, StringComparison.OrdinalIgnoreCase);

                CultureInfo.CurrentUICulture = new CultureInfo("en-US");
                var (expiredEn, isExpiredEn) = frmPairing.FormatCountdownStatus(TimeSpan.Zero);
                Assert.True(isExpiredEn);
                Assert.Contains("expired", expiredEn, StringComparison.OrdinalIgnoreCase);
            }
            finally
            {
                CultureInfo.CurrentUICulture = originalCulture;
            }
        }

        [Fact]
        public async Task PairedDeviceAuth_AceitaBearerEHttpsDeckHubAccessToken_ERejeitaHttpOuPathInvalido()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var store = new PairedDeviceCredentialStore(path, File.ReadAllText, File.WriteAllText);
                var phone1 = store.Create();
                var phone2 = store.Create();

                // 1. HTTPS with Authorization: Bearer succeeds
                var bearerCtx = new DefaultHttpContext();
                bearerCtx.Request.Scheme = "https";
                bearerCtx.Request.Path = "/api/metrics";
                bearerCtx.Request.Headers["Authorization"] = $"Bearer {phone1.Credential}";
                var bearerResult = await AuthenticatePairedDeviceAsync(store, bearerCtx);
                Assert.True(bearerResult.Succeeded);
                Assert.Equal(phone1.DeviceId, bearerResult.Principal!.FindFirst("device_id")?.Value);

                // 2. HTTPS /deckHub with ?access_token= succeeds
                var hubCtx = new DefaultHttpContext();
                hubCtx.Request.Scheme = "https";
                hubCtx.Request.Path = "/deckHub";
                hubCtx.Request.QueryString = new QueryString($"?access_token={Uri.EscapeDataString(phone1.Credential)}");
                var hubResult = await AuthenticatePairedDeviceAsync(store, hubCtx);
                Assert.True(hubResult.Succeeded);
                Assert.Equal(phone1.DeviceId, hubResult.Principal!.FindFirst("device_id")?.Value);

                // 3. Plaintext HTTP /deckHub with ?access_token= fails
                var httpHubCtx = new DefaultHttpContext();
                httpHubCtx.Request.Scheme = "http";
                httpHubCtx.Request.Path = "/deckHub";
                httpHubCtx.Request.QueryString = new QueryString($"?access_token={Uri.EscapeDataString(phone1.Credential)}");
                var httpHubResult = await AuthenticatePairedDeviceAsync(store, httpHubCtx);
                Assert.False(httpHubResult.Succeeded);

                // 4. HTTPS non-/deckHub path with ?access_token= fails (query token restricted to /deckHub)
                var restQueryCtx = new DefaultHttpContext();
                restQueryCtx.Request.Scheme = "https";
                restQueryCtx.Request.Path = "/api/metrics";
                restQueryCtx.Request.QueryString = new QueryString($"?access_token={Uri.EscapeDataString(phone1.Credential)}");
                var restQueryResult = await AuthenticatePairedDeviceAsync(store, restQueryCtx);
                Assert.False(restQueryResult.Succeeded);

                // 5. Revoking phone1 immediately blocks phone1 (REST & SignalR) while phone2 stays authenticated
                Assert.True(store.Revoke(phone1.DeviceId));
                Assert.False((await AuthenticatePairedDeviceAsync(store, bearerCtx)).Succeeded);
                Assert.False((await AuthenticatePairedDeviceAsync(store, hubCtx)).Succeeded);

                var phone2Ctx = new DefaultHttpContext();
                phone2Ctx.Request.Scheme = "https";
                phone2Ctx.Request.Path = "/deckHub";
                phone2Ctx.Request.QueryString = new QueryString($"?access_token={Uri.EscapeDataString(phone2.Credential)}");
                var phone2Result = await AuthenticatePairedDeviceAsync(store, phone2Ctx);
                Assert.True(phone2Result.Succeeded);
                Assert.Equal(phone2.DeviceId, phone2Result.Principal!.FindFirst("device_id")?.Value);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public async Task ApiKeyAuth_AceitaLoopbackHttpERejeitaLanHttpSemHttps()
        {
            var key = ApiKeyProvider.GetKey();

            // 1. Loopback IPv4 over HTTP succeeds
            var loopbackV4 = new DefaultHttpContext();
            loopbackV4.Request.Scheme = "http";
            loopbackV4.Connection.RemoteIpAddress = IPAddress.Loopback;
            loopbackV4.Request.Headers["X-API-KEY"] = key;
            Assert.True((await AuthenticateApiKeyAsync(loopbackV4)).Succeeded);

            // 2. Loopback IPv6 over HTTP succeeds
            var loopbackV6 = new DefaultHttpContext();
            loopbackV6.Request.Scheme = "http";
            loopbackV6.Connection.RemoteIpAddress = IPAddress.IPv6Loopback;
            loopbackV6.Request.Headers["X-API-KEY"] = key;
            Assert.True((await AuthenticateApiKeyAsync(loopbackV6)).Succeeded);

            // 3. IPv4-mapped IPv6 loopback (::ffff:127.0.0.1) over HTTP succeeds
            var mappedLoopback = new DefaultHttpContext();
            mappedLoopback.Request.Scheme = "http";
            mappedLoopback.Connection.RemoteIpAddress = IPAddress.Loopback.MapToIPv6();
            mappedLoopback.Request.Headers["X-API-KEY"] = key;
            Assert.True((await AuthenticateApiKeyAsync(mappedLoopback)).Succeeded);

            // 4. Non-loopback LAN over plaintext HTTP fails even with valid X-API-KEY and spoofed Host
            var lanHttp = new DefaultHttpContext();
            lanHttp.Request.Scheme = "http";
            lanHttp.Request.Host = new HostString("localhost", 4787);
            lanHttp.Connection.RemoteIpAddress = IPAddress.Parse("192.168.1.50");
            lanHttp.Request.Headers["X-API-KEY"] = key;
            Assert.False((await AuthenticateApiKeyAsync(lanHttp)).Succeeded);

            // 5. Non-loopback LAN over HTTPS succeeds
            var lanHttps = new DefaultHttpContext();
            lanHttps.Request.Scheme = "https";
            lanHttps.Connection.RemoteIpAddress = IPAddress.Parse("192.168.1.50");
            lanHttps.Request.Headers["X-API-KEY"] = key;
            Assert.True((await AuthenticateApiKeyAsync(lanHttps)).Succeeded);
        }

        [Fact]
        public void PairedDeviceStore_LegacyRecordsDeserializeCleanly_AndDisplayFallbackLabel()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-legacy-{Guid.NewGuid():N}");
            try
            {
                // Formato antigo sem DeviceName, Platform e LastSeenAtUtc
                const string legacyJson = """
                    [
                      {
                        "DeviceId": "11111111-2222-3333-4444-555555555555",
                        "CredentialHash": "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789",
                        "Role": "FullControl",
                        "CreatedAtUtc": "2026-01-15T10:30:00+00:00"
                      }
                    ]
                    """;
                SecretFile.WriteAllText(path, legacyJson);

                var store = new PairedDeviceCredentialStore(path);
                var list = store.List();
                var legacy = Assert.Single(list);
                Assert.Equal("11111111-2222-3333-4444-555555555555", legacy.DeviceId);
                Assert.Null(legacy.DeviceName);
                Assert.Null(legacy.Platform);
                Assert.Null(legacy.LastSeenAtUtc);

                var fallbackName = PairedDeviceCredentialStore.FormatDisplayName(legacy);
                Assert.Contains("11111111", fallbackName, StringComparison.Ordinal);
                Assert.Contains("2026-01-15", fallbackName, StringComparison.Ordinal);

                var formattedRow = frmPairedDevices.FormatDeviceListItem(legacy, isSessionActive: false);
                Assert.Contains("11111111", formattedRow, StringComparison.Ordinal);
                Assert.DoesNotContain(legacy.CredentialHash, formattedRow, StringComparison.Ordinal);

                Assert.True(store.Revoke(legacy.DeviceId));
                Assert.Empty(store.List());
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void PairedDeviceStore_TouchLastSeen_ThrottlesDiskWrites()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-throttle-{Guid.NewGuid():N}");
            try
            {
                var start = new DateTimeOffset(2026, 5, 1, 12, 0, 0, TimeSpan.Zero);
                var clock = new TestClock(start);
                var store = new PairedDeviceCredentialStore(path, clock, TimeSpan.FromMinutes(5));
                var created = store.Create("Pixel 9", "Android");

                // Primeiro toque persiste imediatamente
                clock.Advance(TimeSpan.FromSeconds(10));
                var firstSeen = clock.GetUtcNow();
                Assert.True(store.TouchLastSeen(created.DeviceId));
                var persisted1 = new PairedDeviceCredentialStore(path).List().Single();
                Assert.Equal(firstSeen, persisted1.LastSeenAtUtc);

                // Toque dentro da janela de 5 min atualiza em memória, mas não reescreve disco
                clock.Advance(TimeSpan.FromMinutes(2));
                var inMemorySeen = clock.GetUtcNow();
                Assert.True(store.TouchLastSeen(created.DeviceId));
                Assert.Equal(inMemorySeen, store.List().Single().LastSeenAtUtc);
                var persisted2 = new PairedDeviceCredentialStore(path).List().Single();
                Assert.Equal(firstSeen, persisted2.LastSeenAtUtc);

                // Após 5 min desde a última persistência, grava no disco
                clock.Advance(TimeSpan.FromMinutes(3));
                var secondPersistedSeen = clock.GetUtcNow();
                Assert.True(store.TouchLastSeen(created.DeviceId));
                var persisted3 = new PairedDeviceCredentialStore(path).List().Single();
                Assert.Equal(secondPersistedSeen, persisted3.LastSeenAtUtc);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void PairingController_ListAndRevoke_ExposeMetadataExcludeHashAndEndActiveSession()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-ctrl-{Guid.NewGuid():N}");
            try
            {
                var tickets = new ControlPairingTicketStore();
                var credentials = new PairedDeviceCredentialStore(path);
                var sessionMock = new Mock<IRemoteControlSessionService>();

                var controller = new PairingController(tickets, credentials, () => "api-key", sessionMock.Object)
                {
                    ControllerContext = new ControllerContext
                    {
                        HttpContext = new DefaultHttpContext
                        {
                            Request = { Scheme = "https" }
                        }
                    }
                };

                var ticket = tickets.Issue();
                var exchangeResult = controller.Exchange(
                    new ExchangeControlTicketRequest(ticket, "Galaxy S25", "Android"));
                var okExchange = Assert.IsType<OkObjectResult>(exchangeResult.Result);
                var exchanged = Assert.IsType<ExchangeControlTicketResponse>(okExchange.Value);

                sessionMock.SetupGet(s => s.ActiveSession)
                    .Returns(new RemoteControlSession("sess-1", exchanged.DeviceId, DateTimeOffset.UtcNow, DateTimeOffset.UtcNow));

                var listResult = controller.ListDevices();
                var okList = Assert.IsType<OkObjectResult>(listResult.Result);
                var devices = Assert.IsAssignableFrom<IReadOnlyList<PairedDeviceDto>>(okList.Value);
                var item = Assert.Single(devices);
                Assert.Equal(exchanged.DeviceId, item.DeviceId);
                Assert.Equal("Galaxy S25", item.DeviceName);
                Assert.Equal("Android", item.Platform);
                Assert.Equal("FullControl", item.Role);
                Assert.True(item.IsSessionActive);

                // Garante que o DTO serializado nunca contém CredentialHash
                var json = JsonSerializer.Serialize(devices);
                Assert.DoesNotContain("CredentialHash", json, StringComparison.OrdinalIgnoreCase);

                var revokeResult = controller.Revoke(exchanged.DeviceId);
                Assert.IsType<NoContentResult>(revokeResult);
                sessionMock.Verify(s => s.TryEndSession(exchanged.DeviceId, "DeviceRevoked"), Times.Once);
                Assert.False(credentials.TryAuthenticate(exchanged.Credential, out _));

                var missingRevoke = controller.Revoke(exchanged.DeviceId);
                Assert.IsType<NotFoundResult>(missingRevoke);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        private static async Task<AuthenticateResult> AuthenticatePairedDeviceAsync(
            PairedDeviceCredentialStore store,
            HttpContext context)
        {
            var handler = new PairedDeviceAuthenticationHandler(
                new StaticOptionsMonitor(),
                NullLoggerFactory.Instance,
                UrlEncoder.Default,
                store);
            await handler.InitializeAsync(
                new AuthenticationScheme("PairedDevice", null, typeof(PairedDeviceAuthenticationHandler)),
                context);
            return await handler.AuthenticateAsync();
        }

        private static async Task<AuthenticateResult> AuthenticateApiKeyAsync(HttpContext context)
        {
            var handler = new ApiKeyAuthenticationHandler(
                new StaticOptionsMonitor(),
                NullLoggerFactory.Instance,
                UrlEncoder.Default);
            await handler.InitializeAsync(
                new AuthenticationScheme("ApiKey", null, typeof(ApiKeyAuthenticationHandler)),
                context);
            return await handler.AuthenticateAsync();
        }

        private sealed class StaticOptionsMonitor : IOptionsMonitor<AuthenticationSchemeOptions>
        {
            private readonly AuthenticationSchemeOptions _options = new();
            public AuthenticationSchemeOptions CurrentValue => _options;
            public AuthenticationSchemeOptions Get(string? name) => _options;
            public IDisposable? OnChange(Action<AuthenticationSchemeOptions, string?> listener) => null;
        }

        private sealed class TestClock : TimeProvider
        {
            private DateTimeOffset _now;
            public TestClock(DateTimeOffset now) => _now = now;
            public override DateTimeOffset GetUtcNow() => _now;
            public void Advance(TimeSpan amount) => _now += amount;
        }
    }
}
