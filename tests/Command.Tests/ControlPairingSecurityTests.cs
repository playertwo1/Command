using System;
using System.Globalization;
using System.IO;
using System.Net;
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

        [Fact]
        public void PairingSession_TransicoesPendingPairedExpired_EEventoDeConclusao()
        {
            var clock = new TestClock(new DateTimeOffset(2026, 12, 18, 12, 0, 0, TimeSpan.Zero));
            var tickets = new ControlPairingTicketStore(clock);

            PairingCompletedEvent? received = null;
            tickets.PairingCompleted += evt => received = evt;

            var issued = tickets.IssueSession();
            Assert.False(string.IsNullOrWhiteSpace(issued.SessionId));
            Assert.NotEqual(issued.Ticket, issued.SessionId);

            var pending = tickets.GetSession(issued.SessionId);
            Assert.NotNull(pending);
            Assert.Equal(PairingSessionStatus.Pending, pending!.Status);
            Assert.Null(pending.DeviceId);

            Assert.True(tickets.TryConsume(issued.Ticket, out var consumedSessionId));
            Assert.Equal(issued.SessionId, consumedSessionId);

            tickets.MarkPaired(consumedSessionId!, "dev-42");

            Assert.NotNull(received);
            Assert.Equal(issued.SessionId, received!.SessionId);
            Assert.Equal("dev-42", received.DeviceId);

            var paired = tickets.GetSession(issued.SessionId);
            Assert.NotNull(paired);
            Assert.Equal(PairingSessionStatus.Paired, paired!.Status);
            Assert.Equal("dev-42", paired.DeviceId);
            Assert.NotNull(paired.PairedAtUtc);

            // Second session expires after 2 minutes without being paired.
            var expiring = tickets.IssueSession();
            clock.Advance(TimeSpan.FromMinutes(2));

            var expired = tickets.GetSession(expiring.SessionId);
            Assert.NotNull(expired);
            Assert.Equal(PairingSessionStatus.Expired, expired!.Status);
            Assert.False(tickets.TryConsume(expiring.Ticket, out _));
        }

        [Fact]
        public void PairingController_CreateSessionEStatus_RetornaQrPngETransicionaEstados()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var clock = new TestClock(new DateTimeOffset(2026, 12, 18, 12, 0, 0, TimeSpan.Zero));
                var tickets = new ControlPairingTicketStore(clock);
                var credentials = new PairedDeviceCredentialStore(path);
                var pin = new string('b', 64);

                var controller = CreatePairingController(
                    tickets,
                    credentials,
                    remoteIp: IPAddress.Loopback,
                    scheme: "http",
                    lanIp: "192.168.1.77",
                    pin: pin);

                var createResult = controller.CreateSession();
                var createOk = Assert.IsType<OkObjectResult>(createResult.Result);
                var session = Assert.IsType<CreatePairingSessionResponse>(createOk.Value);

                Assert.False(string.IsNullOrWhiteSpace(session.SessionId));
                Assert.Equal("192.168.1.77", session.LanIp);
                Assert.Equal(PairingInfo.Port, session.HttpPort);
                Assert.Equal(PairingInfo.ControlPort, session.HttpsPort);
                Assert.Equal(clock.GetUtcNow().Add(ControlPairingTicketStore.TicketLifetime), session.ExpiresAtUtc);

                var pngBytes = Convert.FromBase64String(session.QrPngBase64);
                Assert.True(pngBytes.Length > 8);
                Assert.Equal(0x89, pngBytes[0]);
                Assert.Equal((byte)'P', pngBytes[1]);
                Assert.Equal((byte)'N', pngBytes[2]);
                Assert.Equal((byte)'G', pngBytes[3]);

                // Pending status initially
                var pendingResult = controller.GetSessionStatus(session.SessionId);
                var pendingOk = Assert.IsType<OkObjectResult>(pendingResult.Result);
                var pendingPayload = Assert.IsType<PairingSessionStatusResponse>(pendingOk.Value);
                Assert.Equal("pending", pendingPayload.Status);
                Assert.Null(pendingPayload.DeviceId);

                // Unknown session returns 404
                Assert.IsType<NotFoundResult>(controller.GetSessionStatus("nonexistent-session").Result);

                // Marking a second session paired reflects immediately in GetSessionStatus
                var secondSession = tickets.IssueSession();
                tickets.MarkPaired(secondSession.SessionId, "dev-99");
                var pairedResult = controller.GetSessionStatus(secondSession.SessionId);
                var pairedOk = Assert.IsType<OkObjectResult>(pairedResult.Result);
                var pairedPayload = Assert.IsType<PairingSessionStatusResponse>(pairedOk.Value);
                Assert.Equal("paired", pairedPayload.Status);
                Assert.Equal("dev-99", pairedPayload.DeviceId);
                Assert.NotNull(pairedPayload.PairedAtUtc);

                // Original session transitions to expired after 2 minutes
                clock.Advance(TimeSpan.FromMinutes(2));
                var expiredResult = controller.GetSessionStatus(session.SessionId);
                var expiredOk = Assert.IsType<OkObjectResult>(expiredResult.Result);
                var expiredPayload = Assert.IsType<PairingSessionStatusResponse>(expiredOk.Value);
                Assert.Equal("expired", expiredPayload.Status);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void PairingController_Exchange_NotificaConclusaoEAtualizaStatusDaSessao()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var clock = new TestClock(new DateTimeOffset(2026, 12, 18, 12, 0, 0, TimeSpan.Zero));
                var tickets = new ControlPairingTicketStore(clock);
                var credentials = new PairedDeviceCredentialStore(path);
                var pin = new string('b', 64);

                PairingCompletedEvent? completed = null;
                tickets.PairingCompleted += evt => completed = evt;

                var issued = tickets.IssueSession();
                var httpsController = CreatePairingController(
                    tickets,
                    credentials,
                    remoteIp: IPAddress.Parse("192.168.1.99"),
                    scheme: "https",
                    lanIp: "192.168.1.77",
                    pin: pin);

                var exchangeResult = httpsController.Exchange(new ExchangeControlTicketRequest(issued.Ticket));
                var exchangeOk = Assert.IsType<OkObjectResult>(exchangeResult.Result);
                var exchanged = Assert.IsType<ExchangeControlTicketResponse>(exchangeOk.Value);

                Assert.NotNull(completed);
                Assert.Equal(issued.SessionId, completed!.SessionId);
                Assert.Equal(exchanged.DeviceId, completed.DeviceId);

                var loopbackController = CreatePairingController(
                    tickets,
                    credentials,
                    remoteIp: IPAddress.Loopback,
                    scheme: "http",
                    lanIp: "192.168.1.77",
                    pin: pin);

                var pairedResult = loopbackController.GetSessionStatus(issued.SessionId);
                var pairedOk = Assert.IsType<OkObjectResult>(pairedResult.Result);
                var pairedPayload = Assert.IsType<PairingSessionStatusResponse>(pairedOk.Value);
                Assert.Equal("paired", pairedPayload.Status);
                Assert.Equal(exchanged.DeviceId, pairedPayload.DeviceId);
                Assert.NotNull(pairedPayload.PairedAtUtc);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void PairingController_RejeitaNaoLoopbackECrossSiteCom403()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var tickets = new ControlPairingTicketStore();
                var credentials = new PairedDeviceCredentialStore(path);
                var existing = tickets.IssueSession();

                // Non-loopback LAN client
                var lanController = CreatePairingController(tickets, credentials, remoteIp: IPAddress.Parse("192.168.1.50"));
                Assert.Equal(403, Assert.IsType<StatusCodeResult>(lanController.CreateSession().Result).StatusCode);
                Assert.Equal(403, Assert.IsType<StatusCodeResult>(lanController.GetSessionStatus(existing.SessionId).Result).StatusCode);

                // Null remote IP
                var nullIpController = CreatePairingController(tickets, credentials, remoteIp: null);
                Assert.Equal(403, Assert.IsType<StatusCodeResult>(nullIpController.CreateSession().Result).StatusCode);
                Assert.Equal(403, Assert.IsType<StatusCodeResult>(nullIpController.GetSessionStatus(existing.SessionId).Result).StatusCode);

                // Cross-site Sec-Fetch-Site from loopback
                var crossSiteController = CreatePairingController(
                    tickets, credentials, remoteIp: IPAddress.Loopback, secFetchSite: "cross-site");
                Assert.Equal(403, Assert.IsType<StatusCodeResult>(crossSiteController.CreateSession().Result).StatusCode);

                // Non-loopback Origin header from loopback
                var badOriginController = CreatePairingController(
                    tickets, credentials, remoteIp: IPAddress.Loopback, origin: "https://evil.example");
                Assert.Equal(403, Assert.IsType<StatusCodeResult>(badOriginController.CreateSession().Result).StatusCode);

                // IPv6 loopback with same-origin succeeds
                var ipv6Controller = CreatePairingController(
                    tickets, credentials, remoteIp: IPAddress.IPv6Loopback, secFetchSite: "same-origin", origin: "http://localhost:4787");
                Assert.IsType<OkObjectResult>(ipv6Controller.CreateSession().Result);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void FrmPairingState_ConfirmaPareamentoAoVivoEIgnoraEventosAntigos()
        {
            var originalCulture = CultureInfo.CurrentUICulture;
            try
            {
                CultureInfo.CurrentUICulture = new CultureInfo("pt-BR");
                var now = new DateTimeOffset(2026, 12, 18, 12, 0, 0, TimeSpan.Zero);
                var state = new PairingDialogState();

                state.StartSession("session-1", now.AddMinutes(2));
                var initial = state.EvaluateCountdown(now);
                Assert.Equal(PairingSessionStatus.Pending, initial.Kind);
                Assert.False(initial.StopTimer);

                // Stale completion for another session is ignored.
                Assert.Null(state.TryHandleCompleted(new PairingCompletedEvent("other-session", "dev-0", now)));
                Assert.False(state.IsPaired);

                // Matching completion confirms pairing and stops countdown.
                var confirmed = state.TryHandleCompleted(new PairingCompletedEvent("session-1", "dev-1", now.AddSeconds(10)));
                Assert.NotNull(confirmed);
                Assert.Equal(PairingSessionStatus.Paired, confirmed!.Value.Kind);
                Assert.True(confirmed.Value.StopTimer);
                Assert.Contains("pareado", confirmed.Value.Text, StringComparison.OrdinalIgnoreCase);
                Assert.True(state.IsPaired);

                // Even after 2+ minutes pass, countdown never falls through to expired.
                var afterExpiry = state.EvaluateCountdown(now.AddMinutes(5));
                Assert.Equal(PairingSessionStatus.Paired, afterExpiry.Kind);
                Assert.True(afterExpiry.StopTimer);

                // Refreshing QR starts a fresh pending session and ignores stale events from session-1.
                state.StartSession("session-2", now.AddMinutes(7));
                Assert.False(state.IsPaired);
                Assert.Null(state.TryHandleCompleted(new PairingCompletedEvent("session-1", "dev-1", now.AddMinutes(5))));
                var refreshedStatus = state.EvaluateCountdown(now.AddMinutes(5));
                Assert.Equal(PairingSessionStatus.Pending, refreshedStatus.Kind);
                Assert.False(refreshedStatus.StopTimer);

                CultureInfo.CurrentUICulture = new CultureInfo("en-US");
                Assert.Contains("paired", PairingDialogState.FormatPairedStatus(), StringComparison.OrdinalIgnoreCase);
            }
            finally
            {
                CultureInfo.CurrentUICulture = originalCulture;
            }
        }

        private static PairingController CreatePairingController(
            ControlPairingTicketStore tickets,
            PairedDeviceCredentialStore credentials,
            IPAddress? remoteIp,
            string scheme = "http",
            string? secFetchSite = null,
            string? origin = null,
            string lanIp = "192.168.1.42",
            string? pin = null)
        {
            var httpContext = new DefaultHttpContext
            {
                Request = { Scheme = scheme },
            };
            httpContext.Connection.RemoteIpAddress = remoteIp;
            if (!string.IsNullOrEmpty(secFetchSite))
            {
                httpContext.Request.Headers["Sec-Fetch-Site"] = secFetchSite;
            }
            if (!string.IsNullOrEmpty(origin))
            {
                httpContext.Request.Headers["Origin"] = origin;
            }

            return new PairingController(
                tickets,
                credentials,
                () => "expected-api-key-123",
                () => lanIp,
                () => pin ?? new string('a', 64))
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = httpContext,
                },
            };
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
