using System;
using System.Globalization;
using System.IO;
using System.Text.Json;
using Command.Auth;
using Command.Controllers;
using Command.Lib;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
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

        private sealed class TestClock : TimeProvider
        {
            private DateTimeOffset _now;
            public TestClock(DateTimeOffset now) => _now = now;
            public override DateTimeOffset GetUtcNow() => _now;
            public void Advance(TimeSpan amount) => _now += amount;
        }
    }
}
